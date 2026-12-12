# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Developer probe: builds a scene that exercises every PDF code path (gradients, soft masks, group opacity,
## rotation, alpha, dashes, rotated text), writes probe.pdf and probe.png (PureVG raster of the same scene).
## Compare them with tools/verify_pdf.py. Run from the repo root: nim c -r tools/pdf_probe.nim
import ../src/engine/[gfx, pdf, png]
from ../src/engine/purevg import nil

proc rect(x, y, w, h: float, r, g, b, a: uint8): Node =
  let s = pvg_shape_new()
  discard pvg_shape_append_rect(s, cfloat(x), cfloat(y), cfloat(w), cfloat(h), 0, 0, true)
  discard pvg_shape_set_fill_color(s, r, g, b, a)
  s

proc circle(cx, cy, r: float, c: array[4, uint8]): Node =
  let s = pvg_shape_new()
  discard pvg_shape_append_circle(s, cfloat(cx), cfloat(cy), cfloat(r), cfloat(r), true)
  discard pvg_shape_set_fill_color(s, c[0], c[1], c[2], c[3])
  s

proc grad(x1, y1, x2, y2: float, stops: openArray[(float, array[4, uint8])]): purevg.Pvg_Gradient =
  result = purevg.pvg_linear_gradient_new(cfloat(x1), cfloat(y1), cfloat(x2), cfloat(y2))
  for (o, c) in stops: discard purevg.pvg_gradient_add_stop(result, cfloat(o), c[0], c[1], c[2], c[3])

proc text(s: string, x, y, size: float, rot = 0.0, font = "DejaVuSans"): Node =
  let t = pvg_text_new()
  discard pvg_text_set_font(t, font.cstring); discard pvg_text_set_size(t, cfloat(size))
  discard pvg_text_set_text(t, s.cstring); discard pvg_text_set_color(t, 20, 20, 120)
  discard pvg_paint_translate(t, cfloat(x), cfloat(y))
  if rot != 0: discard pvg_paint_rotate(t, cfloat(rot))
  t

when isMainModule:
  discard purevg.pvg_engine_init(0)
  discard purevg.pvg_font_load("fonts/DejaVuSans.ttf")
  discard purevg.pvg_font_load("fonts/DejaVuSerif-Italic.ttf")
  let W = 480; let H = 360
  let root = pvg_scene_new()
  discard pvg_scene_add(root, rect(0, 0, 480, 360, 255, 255, 255, 255))
  # checkerboard so translucency is visible
  for i in 0 ..< 12:
    for j in 0 ..< 9:
      if (i + j) mod 2 == 0: discard pvg_scene_add(root, rect(float(i * 40), float(j * 40), 40, 40, 225, 225, 225, 255))
  # 1. opaque 3-stop gradient with a hard stop, stroked
  let g1 = rect(20, 20, 120, 60, 0, 0, 0, 255)
  discard pvg_shape_set_fill_gradient(g1, grad(20, 0, 140, 0, [(0.0, [255'u8, 0, 0, 255]), (0.5, [255'u8, 0, 0, 255]), (0.5, [0'u8, 0, 255, 255]), (1.0, [0'u8, 200, 0, 255])]))
  discard pvg_shape_set_stroke_color(g1, 0, 0, 0, 255); discard pvg_shape_set_stroke_width(g1, 3)
  discard pvg_scene_add(root, g1)
  # 2. translucent gradient (soft mask): opaque -> transparent
  let g2 = rect(160, 20, 120, 60, 0, 0, 0, 255)
  discard pvg_shape_set_fill_gradient(g2, grad(160, 0, 280, 0, [(0.0, [200'u8, 0, 120, 255]), (1.0, [200'u8, 0, 120, 0])]))
  discard pvg_scene_add(root, g2)
  # 3. alpha fill + alpha stroke overlapping, round joins
  let a3 = rect(300, 20, 120, 60, 0, 120, 255, 128)
  discard pvg_shape_set_stroke_color(a3, 255, 0, 0, 128); discard pvg_shape_set_stroke_width(a3, 14)
  discard pvg_shape_set_stroke_join(a3, purevg.PVG_STROKE_JOIN_ROUND)
  discard pvg_scene_add(root, a3)
  # 4. dashed round-cap curve
  let d4 = pvg_shape_new()
  discard pvg_shape_move_to(d4, 20, 150); discard pvg_shape_cubic_to(d4, 80, 90, 140, 210, 200, 150)
  discard pvg_shape_set_stroke_color(d4, 10, 10, 10, 255); discard pvg_shape_set_stroke_width(d4, 4)
  discard pvg_shape_set_stroke_cap(d4, purevg.PVG_STROKE_CAP_ROUND)
  var dash = [cfloat(0.1), cfloat(9)]
  discard pvg_shape_set_stroke_dash(d4, addr dash[0], 2, 0)
  discard pvg_scene_add(root, d4)
  # 5. group opacity: overlapping circles must not show the overlap darker than a single layer
  let grp = pvg_scene_new()
  discard pvg_scene_add(grp, circle(280, 150, 40, [220'u8, 30, 30, 255]))
  discard pvg_scene_add(grp, circle(320, 150, 40, [30'u8, 30, 220, 255]))
  discard pvg_paint_set_opacity(grp, 128)
  discard pvg_scene_add(root, grp)
  # 6. nested transforms: rotated + scaled sub-scene with a gradient inside it (pattern matrix test)
  let sub = pvg_scene_new()
  let g6 = rect(0, 0, 100, 40, 0, 0, 0, 255)
  discard pvg_shape_set_fill_gradient(g6, grad(0, 0, 100, 0, [(0.0, [255'u8, 200, 0, 255]), (1.0, [0'u8, 90, 200, 255])]))
  discard pvg_scene_add(sub, g6)
  discard pvg_paint_translate(sub, 60, 250); discard pvg_paint_rotate(sub, 25); discard pvg_paint_scale(sub, 1.3)
  discard pvg_scene_add(root, sub)
  # 7. text: plain, rotated, serif italic, multi-line, kerning pair "AV To"
  discard pvg_scene_add(root, text("Hello, kerning: AV To", 20, 205, 12))
  discard pvg_scene_add(root, text("rotated 30 deg", 230, 330, 14, -30))
  discard pvg_scene_add(root, text("Serif italic ƒ(x) = α", 260, 290, 13, 0, "DejaVuSerif-Italic"))
  discard pvg_scene_add(root, text("two\nlines", 400, 230, 12))
  let rgba = renderRgba(root, W, H)
  writePng("probe.png", rgba, W, H)
  writeFile("probe.pdf", toPdf(root, W, H, "probe"))
  echo "wrote probe.png probe.pdf"
