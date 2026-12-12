## Unit tests for the PureVG engine (math, rasteriser, stroker, TrueType, canvas, SVG loader, gradients).
## Run from the project root:   nim c -r tests/test_purevg.nim
import std/[unittest, strutils, math, os, json, options]
import engine/purevg/[core, raster, stroke, ttf, svgload]
import engine/purevg as vg

const fontPath = "fonts/DejaVuSans.ttf"
const emojiPath = "fonts/NotoColorEmoji-Regular.ttf"

proc rect(x0, y0, x1, y1: float): Poly =
  Poly(pts: @[pt(x0, y0), pt(x1, y0), pt(x1, y1), pt(x0, y1)], closed: true)

proc total(m: Mask): float =
  for c in m.cov: result += c.float

suite "math":
  test "matrix multiply and inverse round-trip":
    let m = translateM(10, 5) * scaleM(2)
    let p = m.apply(3, 4)
    check p.x == 16 and p.y == 13
    let q = inverse(m).apply(p.x, p.y)
    check abs(q.x - 3) < 1e-9 and abs(q.y - 4) < 1e-9
  test "cubic flattening stays on the curve":
    let polys = flatten(@[Seg(op: 'M', v: [0.0, 0, 0, 0, 0, 0]), Seg(op: 'C', v: [0.0, 10, 10, 10, 10, 0])], Ident)
    check polys.len == 1 and polys[0].pts.len > 4
    check abs(polys[0].pts[^1].x - 10) < 1e-9

suite "rasteriser":
  test "pixel-aligned rect has exact coverage":
    check abs(total(rasterize(@[rect(2, 2, 6, 5)], false, 20, 20)) - 12.0) < 1e-3
  test "fractional edges give proportional coverage":
    check abs(total(rasterize(@[rect(1.5, 1, 3.5, 3)], false, 10, 10)) - 4.0) < 1e-2
  test "nonzero fills a nested same-direction ring, even-odd leaves a hole":
    let polys = @[rect(0, 0, 10, 10), rect(3, 3, 7, 7)]
    check abs(total(rasterize(polys, false, 12, 12)) - 100.0) < 1e-2
    check abs(total(rasterize(polys, true, 12, 12)) - 84.0) < 1e-2
  test "geometry outside the canvas is clipped, not crashed":
    check total(rasterize(@[rect(-50, -50, -10, -10)], false, 10, 10)) == 0
    check total(rasterize(@[rect(-5, -5, 5, 5)], false, 10, 10)) > 24

suite "stroker":
  let line = @[Poly(pts: @[pt(10, 10), pt(50, 10)], closed: false)]
  test "butt-capped line covers length x width":
    let s = strokePolys(line, 4, cButt, jMiter)
    check abs(total(rasterize(s, false, 80, 30)) - 160.0) < 0.5
  test "square caps extend by half the width":
    let s = strokePolys(line, 4, cSquare, jMiter)
    check abs(total(rasterize(s, false, 80, 30)) - 176.0) < 0.5
  test "dashes remove roughly half of a 50/50 pattern":
    let s = strokePolys(line, 4, cButt, jMiter, dash = @[5.0, 5.0])
    let t = total(rasterize(s, false, 80, 30))
    check t > 70 and t < 90

suite "truetype":
  let f = parseFont(readFile(fontPath))
  test "font parses and exposes metrics":
    check f != nil and f.unitsPerEm == 2048 and f.ascent > 0 and f.descent < 0
  test "kerning pairs are applied (A,V tighten)":
    check f.kernPair(f.gidOf(ord('A')), f.gidOf(ord('V'))) < 0
    check f.kernPair(f.gidOf(ord('A')), f.gidOf(ord('B'))) == 0
  test "unmapped codepoints resolve to glyph 0":
    check f.gidOf(0x65E5) == 0           # CJK is not in DejaVu Sans
    check f.gidOf(ord('a')) != 0
  test "glyph outlines are non-empty for letters and empty for space":
    check f.glyph(ord('g')).segs.len > 10
    check f.glyph(ord(' ')).segs.len == 0
  test "text layout through the C-style API":
    check vg.pvg_font_load(fontPath) == vg.PVG_RESULT_SUCCESS
    let t = vg.pvg_text_new()
    discard vg.pvg_text_set_font(t, "DejaVuSans"); discard vg.pvg_text_set_size(t, 16); discard vg.pvg_text_set_text(t, "AV")
    var x, y, w, h: cfloat
    check vg.pvg_paint_get_aabb(t, addr x, addr y, addr w, addr h) == vg.PVG_RESULT_SUCCESS
    check w > 10 and h > 10
    var m: vg.Pvg_Text_Metrics
    check vg.pvg_text_get_text_metrics(t, addr m) == vg.PVG_RESULT_SUCCESS
    check m.advance > m.ascent

suite "canvas":
  test "draw(clear=false) composites over existing pixels; clear=true resets":
    var buf = newSeq[uint32](16 * 16)
    let cv = vg.pvg_swcanvas_create(vg.PVG_ENGINE_OPTION_DEFAULT)
    discard vg.pvg_swcanvas_set_target(cv, addr buf[0], 16, 16, 16, vg.PVG_COLORSPACE_ABGR8888S)
    let sq = vg.pvg_shape_new()
    discard vg.pvg_shape_append_rect(sq, 0, 0, 8, 8, 0, 0, true)
    discard vg.pvg_shape_set_fill_color(sq, 255, 0, 0, 255)
    discard vg.pvg_canvas_add(cv, sq)
    discard vg.pvg_canvas_draw(cv, true)
    check buf[0] == 0xFF0000FF'u32 and buf[15 * 16 + 15] == 0   # opaque red (R in low byte); rest transparent
    let sq2 = vg.pvg_shape_new()
    discard vg.pvg_shape_append_rect(sq2, 8, 8, 8, 8, 0, 0, true)
    discard vg.pvg_shape_set_fill_color(sq2, 0, 0, 255, 255)
    discard vg.pvg_canvas_remove(cv, sq); discard vg.pvg_canvas_add(cv, sq2)
    discard vg.pvg_canvas_draw(cv, false)
    check buf[0] == 0xFF0000FF'u32 and buf[15 * 16 + 15] == 0xFFFF0000'u32
    discard vg.pvg_canvas_draw(cv, true)
    check buf[0] == 0

suite "svg loader":
  const svg = """<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="20" height="20" viewBox="0 0 20 20">
    <defs><path id="p" d="M0 0 L10 0 L10 10 Z" fill="#f00"/>
    <linearGradient id="g" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#000"/><stop offset="1" stop-color="#fff"/></linearGradient></defs>
    <use xlink:href="#p" x="5" y="5"/><rect width="4" height="4" fill="url(#g)"/></svg>"""
  test "<use> is inlined":
    let s = inlineUse(svg)
    check "<use" notin s
  test "shapes, colours and gradients are parsed":
    let pic = loadSvg(svg)
    check pic != nil and pic.w == 20 and pic.shapes.len == 2
    check pic.shapes[0].fill.kind == 1
    check pic.shapes[1].fill.kind == 2 and pic.shapes[1].fill.stops.len == 2
suite "gradient fills (engine)":
  test "linear gradient fill interpolates across the shape":
    var buf = newSeq[uint32](40 * 10)
    let cv = vg.pvg_swcanvas_create(vg.PVG_ENGINE_OPTION_DEFAULT)
    discard vg.pvg_swcanvas_set_target(cv, addr buf[0], 40, 40, 10, vg.PVG_COLORSPACE_ABGR8888S)
    let sq = vg.pvg_shape_new()
    discard vg.pvg_shape_append_rect(sq, 0, 0, 40, 10, 0, 0, true)
    let g = vg.pvg_linear_gradient_new(0, 0, 40, 0)
    discard vg.pvg_gradient_add_stop(g, 0, 255, 0, 0, 255)
    discard vg.pvg_gradient_add_stop(g, 1, 0, 0, 255, 255)
    discard vg.pvg_shape_set_fill_gradient(sq, g)
    discard vg.pvg_canvas_add(cv, sq)
    discard vg.pvg_canvas_draw(cv, true)
    let left = buf[5 * 40 + 1]
    let right = buf[5 * 40 + 38]
    check (left and 255) > 230 and ((left shr 16) and 255) < 25          # red end (R low byte, B high)
