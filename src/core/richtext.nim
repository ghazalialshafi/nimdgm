# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Labels with inline math: plain text and `$...$` segments share one baseline. Plain-only labels keep using the
## engine's own label drawing (emoji included); a line containing math is laid out here. Titles use the real bold face.
##   "Learning rate $\alpha = 10^{-3}$"     "$\hat{y} = \sigma(Wx + b)$"      "price \$5"  (\$ is a literal dollar)
import std/[strutils, tables]
import ../engine/gfx except Node
import ../engine/[color, textmetrics]
import geometry, mathtext, ir

type
  Seg* = object
    isMath*: bool
    text*: string

  Piece = object
    x: float
    plain: string
    box: Box
    isMath: bool

  RichLine = object
    pieces: seq[Piece]
    w, asc, desc: float

const
  CapAsc = 0.729 * PtToPx        ## ink ascent / descent of plain text per unit of size (px)
  PlainDesc = 0.236 * PtToPx
  LineK = 1.45

proc splitSegs*(line: string): seq[Seg] =
  ## `$a$` -> math; `\$` -> literal dollar; an unmatched `$` is literal.
  var cur = ""
  var i = 0
  while i < line.len:
    let c = line[i]
    if c == '\\' and i + 1 < line.len and line[i + 1] == '$':
      cur.add '$'; i += 2
    elif c == '$':
      # find the closing, unescaped $
      var j = i + 1
      var close = -1
      while j < line.len:
        if line[j] == '\\' and j + 1 < line.len: j += 2; continue
        if line[j] == '$': close = j; break
        inc j
      if close > i + 1:
        if cur.len > 0: result.add Seg(text: cur); cur = ""
        result.add Seg(isMath: true, text: line.substr(i + 1, close - 1))
        i = close + 1
      else:
        cur.add c; inc i
    else:
      cur.add c; inc i
  if cur.len > 0: result.add Seg(text: cur)

proc hasMath*(s: string): bool =
  if '$' notin s: return false
  for sg in splitSegs(s):
    if sg.isMath: return true

proc checkRich*(s: string): string =
  ## "" if every math segment parses, else the first error.
  if '$' notin s: return ""
  for sg in splitSegs(s):
    if sg.isMath:
      let e = checkMath(sg.text)
      if e.len > 0: return e & "   (in $" & sg.text & "$)"

proc plainFont(bold: bool): string = faceName(if bold and hasSlot(fsSansBold): fsSansBold else: fsSans)

proc plainWidth(font, s: string, size: float): float =
  ## Advance width of a run, keeping leading / trailing spaces (the engine's measure is ink-based and drops them).
  if s.len == 0: return 0
  if s[0] != ' ' and s[^1] != ' ': return textWidthIn(font, s, size)
  textWidthIn(font, "|" & s & "|", size) - 2 * textWidthIn(font, "|", size)

proc layoutLine(line: string, size: float, bold: bool): RichLine =
  var x = 0.0
  for sg in splitSegs(line):
    if sg.isMath:
      let b = typesetMath(sg.text, size)
      result.pieces.add Piece(x: x, box: b, isMath: true)
      x += b.w
      result.asc = max(result.asc, b.asc); result.desc = max(result.desc, b.desc)
    else:
      let w = plainWidth(plainFont(bold), sg.text, size)
      result.pieces.add Piece(x: x, plain: sg.text)
      x += w
      result.asc = max(result.asc, CapAsc * size); result.desc = max(result.desc, PlainDesc * size)
  result.w = x

proc lineHeightOf(line: string, size: float): float =
  if not hasMath(line): return size * LineK
  let l = layoutLine(line, size, false)
  max(size * LineK, l.asc + l.desc + 0.45 * size)

proc richWidth*(text: string, size: float, bold = false): float =
  ## Widest line of a (possibly multi-line, possibly math) label, in px.
  for line in text.splitLines:
    let w = if hasMath(line): layoutLine(line, size, bold).w
            else: (if bold and hasSlot(fsSansBold): measureLineIn(line, size, faceName(fsSansBold)) else: measureLine(line, size))
    result = max(result, w)

proc richHeight*(text: string, size: float): float =
  ## Total height of a label: `size * 1.45` per plain line, taller for lines with tall math (fractions, sums...).
  for line in text.splitLines: result += lineHeightOf(line, size)

var offsetCache = initTable[string, float]()

proc baselineOffset(font: string): float =
  if font notin offsetCache: offsetCache[font] = baselineBelowCentre(font)
  offsetCache[font]

proc drawGlyphRun(scene: Pvg_Paint, text: string, x, baseline, size: float, slot: FontSlot, color: Color) =
  let name = faceName(slot)
  let t = pvg_text_new()
  discard pvg_text_set_font(t, name.cstring)
  discard pvg_text_set_size(t, cfloat(size))
  discard pvg_text_set_text(t, text.cstring)
  discard pvg_text_set_color(t, color.r, color.g, color.b)
  discard pvg_text_align(t, 0.0, 0.5)
  discard pvg_paint_translate(t, cfloat(x), cfloat(baseline - baselineOffset(name) * size))
  discard pvg_scene_add(scene, t)

proc paintBox*(scene: Pvg_Paint, b: Box, ox, baseline: float, color: Color) =
  ## Draw a MathBox with its origin (left edge, baseline) at (ox, baseline).
  for it in b.items:
    case it.kind
    of ikGlyph: drawGlyphRun(scene, it.text, ox + it.x, baseline + it.y, it.size, it.slot, color)
    of ikRule:
      let sh = pvg_shape_new()
      sh.glyph = true
      discard pvg_shape_append_rect(sh, cfloat(ox + it.x), cfloat(baseline + it.y), cfloat(it.w), cfloat(it.h), 0, 0, true)
      discard pvg_shape_set_fill_color(sh, color.r, color.g, color.b, 255)
      discard pvg_scene_add(scene, sh)
    of ikDot:
      let sh = pvg_shape_new()
      sh.glyph = true
      discard pvg_shape_append_circle(sh, cfloat(ox + it.x), cfloat(baseline + it.y), cfloat(it.w), cfloat(it.w), true)
      discard pvg_shape_set_fill_color(sh, color.r, color.g, color.b, 255)
      discard pvg_scene_add(scene, sh)
    of ikPath:
      if it.path.len == 0: continue
      let sh = pvg_shape_new()
      sh.glyph = true
      discard pvg_shape_move_to(sh, cfloat(ox + it.path[0].p0.x), cfloat(baseline + it.path[0].p0.y))
      var cur = it.path[0].p0
      for c in it.path:
        if dist(c.p0, cur) > 1e-6:
          discard pvg_shape_move_to(sh, cfloat(ox + c.p0.x), cfloat(baseline + c.p0.y))
        discard pvg_shape_cubic_to(sh, cfloat(ox + c.p1.x), cfloat(baseline + c.p1.y), cfloat(ox + c.p2.x),
                                   cfloat(baseline + c.p2.y), cfloat(ox + c.p3.x), cfloat(baseline + c.p3.y))
        cur = c.p3
      discard pvg_shape_set_stroke_width(sh, cfloat(it.lw))
      discard pvg_shape_set_stroke_color(sh, color.r, color.g, color.b, 255)
      discard pvg_shape_set_stroke_join(sh, PVG_STROKE_JOIN_ROUND)
      discard pvg_shape_set_stroke_cap(sh, PVG_STROKE_CAP_ROUND)
      discard pvg_scene_add(scene, sh)

proc drawRich*(scene: Pvg_Paint, text: string, cx, cy, size: float, color: Color, alignLeft = false, bold = false) =
  ## Multi-line label centred on cx / cy (or starting at cx when alignLeft). `bold` uses the bold face.
  let lines = text.splitLines
  var heights: seq[float]
  var total = 0.0
  for l in lines:
    heights.add lineHeightOf(l, size)
    total += heights[^1]
  var top = cy - total / 2
  let boldReal = bold and hasSlot(fsSansBold)
  for i, line in lines:
    let yc = top + heights[i] / 2
    top += heights[i]
    if not hasMath(line):
      if boldReal:
        drawLabel(scene, line, cx, yc, size, color, alignLeft = alignLeft, font = faceName(fsSansBold))
      else:
        drawLabel(scene, line, cx, yc, size, color, alignLeft = alignLeft)
        if bold:                                    # no bold face available: overprint
          let d = max(0.35, size * 0.032)
          drawLabel(scene, line, cx + d, yc, size, color, alignLeft = alignLeft)
      continue
    let rl = layoutLine(line, size, bold)
    let x0 = if alignLeft: cx else: cx - rl.w / 2
    let baseline = yc + (rl.asc - rl.desc) / 2           # ink centred on the row
    for pc in rl.pieces:
      if pc.isMath: paintBox(scene, pc.box, x0 + pc.x, baseline, color)
      else:
        drawGlyphRun(scene, pc.plain, x0 + pc.x, baseline, size, (if boldReal: fsSansBold else: fsSans), color)

proc validateText*(g: GraphIR) =
  ## Raises ValueError naming the element if any label contains malformed math.
  proc chk(what, text: string) =
    let e = checkRich(text)
    if e.len > 0: raise newException(ValueError, what & ": " & e)
  chk("diagram title", g.title); chk("legend title", g.legendTitle)
  for _, v in g.legendLabels: chk("legend label", v)
  for n in g.nodes:
    chk("node '" & n.id & "' title", n.title); chk("node '" & n.id & "' subtitle", n.subtitle)
    chk("node '" & n.id & "' badge", n.style.badge)
    for (k, v) in n.metrics: chk("node '" & n.id & "' metric", k & v)
    for sec in n.sections:
      chk("node '" & n.id & "' section", sec.heading)
      for r in sec.rows: chk("node '" & n.id & "' row", r.label & " " & r.value)
  for e in g.edges: chk("edge " & e.source & " -> " & e.target & " label", e.label)
  for c in g.containers: chk("group '" & c.id & "' title", c.title)

