# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## PureVG painters for the scientific diagram vocabulary: all node shapes (incl. triangles for SEM constants),
## double-bordered and badge-tagged nodes, multi-section cards, edge markers (arrow, flat-bar inhibition ⊣,
## hollow diamond, circle), dashed/dotted lines, containers and labels. Draws into a `gfx` recording scene,
## so the same pass produces PNG/GIF (rasterised) and SVG.
import std/[options, math, algorithm, strutils]
import ../engine/gfx except Node
import ../engine/color
import geometry, ir, themes, shapes, layout_driver, richtext

const
  ArrowLen = 10.5
  ArrowHalf = 4.6
  DiamondLen = 15.0
  DiamondHalf = 5.2
  CircleR = 4.6
  TwoHeadGap = 6.5
  BarGap = 3.0               ## the inhibition bar stands this far off the node outline
  BarHalf = 9.5

proc cf(x: float): cfloat {.inline.} = cfloat(x)

proc setFill(sh: Pvg_Paint, c: Color) = discard pvg_shape_set_fill_color(sh, c.r, c.g, c.b, c.a)

proc setStroke(sh: Pvg_Paint, c: Color, w: float, dash: seq[float] = @[], cap = PVG_STROKE_CAP_BUTT,
               join = PVG_STROKE_JOIN_ROUND) =
  discard pvg_shape_set_stroke_width(sh, cf(w))
  discard pvg_shape_set_stroke_color(sh, c.r, c.g, c.b, c.a)
  discard pvg_shape_set_stroke_join(sh, join)
  discard pvg_shape_set_stroke_cap(sh, cap)
  if dash.len > 0:
    var d = newSeq[cfloat](dash.len)
    for i, v in dash: d[i] = cf(v)
    discard pvg_shape_set_stroke_dash(sh, addr d[0], uint32(d.len), 0.0)

proc polyPath(sh: Pvg_Paint, pts: seq[Pt]) =
  if pts.len < 3: return
  discard pvg_shape_move_to(sh, cf(pts[0].x), cf(pts[0].y))
  for i in 1 ..< pts.len: discard pvg_shape_line_to(sh, cf(pts[i].x), cf(pts[i].y))
  discard pvg_shape_close(sh)

proc cubicPath(sh: Pvg_Paint, p: Path) =
  if p.len == 0: return
  discard pvg_shape_move_to(sh, cf(p[0].p0.x), cf(p[0].p0.y))
  for c in p:
    discard pvg_shape_cubic_to(sh, cf(c.p1.x), cf(c.p1.y), cf(c.p2.x), cf(c.p2.y), cf(c.p3.x), cf(c.p3.y))

proc dashFor*(style: LineStyle, w: float): seq[float] =
  case style
  of lsSolid, lsDouble: @[]
  of lsDashed: @[max(6.0, 4.5 * w), max(4.0, 2.8 * w)]
  of lsDotted: @[1.2, max(3.4, 2.4 * w)]

proc strokeW(n: Node, th: Theme): float = (if n.style.strokeWidth > 0: n.style.strokeWidth else: th.strokeWidth)

proc scaledAbout(pts: seq[Pt], c: Pt, sx, sy: float): seq[Pt] =
  for p in pts: result.add pt(c.x + (p.x - c.x) * sx, c.y + (p.y - c.y) * sy)

# ---- node outlines ----------------------------------------------------------------------------------

proc outlinePath(sh: Pvg_Paint, shape: NodeShape, r: Rect, radius: float) =
  case shape
  of nsRectangle: discard pvg_shape_append_rect(sh, cf(r.x), cf(r.y), cf(r.w), cf(r.h), 0, 0, true)
  of nsRoundedRect, nsCard: discard pvg_shape_append_rect(sh, cf(r.x), cf(r.y), cf(r.w), cf(r.h), cf(radius), cf(radius), true)
  of nsOval, nsCircle: discard pvg_shape_append_circle(sh, cf(r.cx), cf(r.cy), cf(r.w / 2), cf(r.h / 2), true)
  else: polyPath(sh, outline(shape, r))

proc insetPath(sh: Pvg_Paint, shape: NodeShape, r: Rect, radius, d: float) =
  ## Second, inner outline `d` px inside (double border).
  let ri = Rect(x: r.x + d, y: r.y + d, w: r.w - 2 * d, h: r.h - 2 * d)
  case shape
  of nsDiamond, nsTriangle, nsHexagon:
    polyPath(sh, scaledAbout(outline(shape, r), r.center, (r.w - 2 * d * 1.6) / r.w, (r.h - 2 * d * 1.6) / r.h))
  else: outlinePath(sh, shape, ri, max(0.0, radius - d))

proc roundedTopRect(sh: Pvg_Paint, x, y, w, h, r: float) =
  let k = r * 0.5522847498
  discard pvg_shape_move_to(sh, cf(x), cf(y + h))
  discard pvg_shape_line_to(sh, cf(x), cf(y + r))
  discard pvg_shape_cubic_to(sh, cf(x), cf(y + r - k), cf(x + r - k), cf(y), cf(x + r), cf(y))
  discard pvg_shape_line_to(sh, cf(x + w - r), cf(y))
  discard pvg_shape_cubic_to(sh, cf(x + w - r + k), cf(y), cf(x + w), cf(y + r - k), cf(x + w), cf(y + r))
  discard pvg_shape_line_to(sh, cf(x + w), cf(y + h))
  discard pvg_shape_close(sh)

# ---- text -------------------------------------------------------------------------------------------

proc drawHeavy*(scene: Pvg_Paint, text: string, cx, cy, size: float, color: Color, alignLeft = false) =
  ## Bold text (the real bold face when bundled, else a hair of overprint). Math is supported.
  drawRich(scene, text, cx, cy, size, color, alignLeft = alignLeft, bold = true)

proc drawRows(scene: Pvg_Paint, rows: seq[TextRow], center: Pt, th: Theme, text, muted: Color) =
  var y = center.y - rows.rowsHeight / 2
  for r in rows:
    let h = rowH(r)
    drawRich(scene, r.text, center.x, y + h / 2, r.size, (if r.muted and not r.bold: muted else: text), bold = r.bold)
    y += h

proc drawBadge(scene: Pvg_Paint, n: Node, th: Theme) =
  if n.style.badge.len == 0: return
  let shape = n.effectiveShape
  let corner = boundaryPoint(shape, n.box, pt(n.box.right, n.box.y))
  let sz = th.fontSize * 0.68
  let w = max(sz * 1.9, textW(n.style.badge, sz) + 9)
  let h = sz * 1.9
  let sh = pvg_shape_new()
  discard pvg_shape_append_rect(sh, cf(corner.x - w / 2), cf(corner.y - h / 2), cf(w), cf(h), cf(h / 2), cf(h / 2), true)
  setFill(sh, th.badgeFill)
  setStroke(sh, th.background, 1.4)
  discard pvg_scene_add(scene, sh)
  drawRich(scene, n.style.badge, corner.x, corner.y, sz, th.badgeText)

proc paintCard(scene: Pvg_Paint, n: Node, th: Theme, rs: RoleStyle) =
  let r = n.box
  let cl = cardLayout(n, th)
  let sw = strokeW(n, th)
  let body = pvg_shape_new()
  outlinePath(body, nsCard, r, 6)
  setFill(body, rs.fill)
  discard pvg_scene_add(scene, body)
  let headFill = if n.role == nrDefault and n.style.fill.isNone: th.cardHeaderFill else: rs.stroke
  let head = pvg_shape_new()
  roundedTopRect(head, r.x, r.y, r.w, cl.headerH, 6)
  setFill(head, headFill)
  discard pvg_scene_add(scene, head)
  let headText = if luminance(headFill) > 0.55: rgba(20, 20, 20) else: th.cardHeaderText
  var rows: seq[TextRow]
  for l in n.title.splitLines: rows.add TextRow(text: l, size: th.fontSize, bold: true)
  for l in n.subtitle.splitLines:
    if l.len > 0: rows.add TextRow(text: l, size: th.fontSize * 0.82, muted: true)
  drawRows(scene, rows, pt(r.cx, r.y + cl.headerH / 2), th, headText, mix(headText, headFill, 0.25))
  let sz = th.fontSize * 0.9
  for row in cl.rows:
    case row.kind
    of 'd':
      let ln = pvg_shape_new()
      discard pvg_shape_move_to(ln, cf(r.x + 8), cf(r.y + row.y))
      discard pvg_shape_line_to(ln, cf(r.right - 8), cf(r.y + row.y))
      setStroke(ln, th.cardDivider, 1.0)
      discard pvg_scene_add(scene, ln)
    of 'h':
      drawRich(scene, row.label, r.x + PadX, r.y + row.y, sz, mix(rs.text, rs.fill, 0.2), alignLeft = true, bold = true)
    else:
      drawRich(scene, row.label, r.x + PadX, r.y + row.y, sz, rs.text, alignLeft = true)
      if row.value.len > 0:
        drawRich(scene, row.value, r.right - PadX - textW(row.value, sz), r.y + row.y, sz, rs.text, alignLeft = true)
  let frame = pvg_shape_new()
  outlinePath(frame, nsCard, r, 6)
  setStroke(frame, rs.stroke, sw, (if rs.dashed: dashFor(lsDashed, sw) else: @[]))
  discard pvg_scene_add(scene, frame)
  if rs.doubleBorder:
    let inner = pvg_shape_new()
    insetPath(inner, nsCard, r, 6, 3.5)
    setStroke(inner, rs.stroke, sw * 0.7)
    discard pvg_scene_add(scene, inner)

proc paintNode*(scene: Pvg_Paint, n: Node, th: Theme) =
  let rs = th.roleStyle(n)
  let shape = n.effectiveShape
  if shape == nsCard:
    paintCard(scene, n, th, rs); drawBadge(scene, n, th); return
  let sw = strokeW(n, th)
  let rows = nodeRows(n, th)
  if not rs.noBorder and shape != nsNone:
    let sh = pvg_shape_new()
    outlinePath(sh, shape, n.box, th.radius)
    setFill(sh, rs.fill)
    setStroke(sh, rs.stroke, sw, (if rs.dashed: dashFor(lsDashed, sw) else: @[]))
    discard pvg_scene_add(scene, sh)
    if rs.doubleBorder:
      let inner = pvg_shape_new()
      insetPath(inner, shape, n.box, th.radius, 3.6)
      setStroke(inner, rs.stroke, sw * 0.75)
      discard pvg_scene_add(scene, inner)
  drawRows(scene, rows, textCentre(n), th, rs.text, mix(rs.text, rs.fill, 0.3))
  drawBadge(scene, n, th)

# ---- containers -------------------------------------------------------------------------------------

proc paintContainer*(scene: Pvg_Paint, c: Container, th: Theme) =
  let sh = pvg_shape_new()
  discard pvg_shape_append_rect(sh, cf(c.box.x), cf(c.box.y), cf(c.box.w), cf(c.box.h), cf(th.radius), cf(th.radius), true)
  setFill(sh, if c.fill.isSome: c.fill.get else: th.containerFill)
  setStroke(sh, (if c.stroke.isSome: c.stroke.get else: th.containerStroke), 1.4,
            (if c.dashed: dashFor(lsDashed, 1.4) else: @[]))
  discard pvg_scene_add(scene, sh)
  if c.title.len > 0:
    drawHeavy(scene, c.title, c.box.x + 10, c.box.y + HeaderH / 2 + 2, th.fontSize * 0.9, th.containerText, alignLeft = true)

# ---- edges ------------------------------------------------------------------------------------------

proc markerTrim(m: Marker): float =
  case m
  of mkArrow: ArrowLen - 1.2
  of mkHollowDiamond: DiamondLen - 0.8
  of mkCircle: CircleR * 2 - 0.6
  of mkFlatBar: BarGap
  of mkTwoHead: ArrowLen + TwoHeadGap - 1.2
  else: 0.0

proc drawMarker(scene: Pvg_Paint, m: Marker, tip, dir: Pt, color: Color, lw: float, bg: Color) =
  ## `dir` is the unit direction of travel at the tip (pointing into the node).
  let nrm = perp(dir)
  let k = max(1.0, lw / 1.6)
  case m
  of mkNone: discard
  of mkArrow:
    let sh = pvg_shape_new()
    let L = ArrowLen * k.sqrt; let W = ArrowHalf * k.sqrt
    polyPath(sh, @[tip, tip - dir * L + nrm * W, tip - dir * L - nrm * W])
    setFill(sh, color)
    setStroke(sh, color, 0.6)
    discard pvg_scene_add(scene, sh)
  of mkFlatBar:
    let sh = pvg_shape_new()
    let a = tip - dir * BarGap
    discard pvg_shape_move_to(sh, cf(a.x + nrm.x * BarHalf), cf(a.y + nrm.y * BarHalf))
    discard pvg_shape_line_to(sh, cf(a.x - nrm.x * BarHalf), cf(a.y - nrm.y * BarHalf))
    setStroke(sh, color, max(3.0, lw * 1.9))
    discard pvg_scene_add(scene, sh)
  of mkHollowDiamond:
    let sh = pvg_shape_new()
    polyPath(sh, @[tip, tip - dir * (DiamondLen / 2) + nrm * DiamondHalf, tip - dir * DiamondLen,
                   tip - dir * (DiamondLen / 2) - nrm * DiamondHalf])
    setFill(sh, bg)
    setStroke(sh, color, max(1.2, lw * 0.9))
    discard pvg_scene_add(scene, sh)
  of mkTwoHead:
    drawMarker(scene, mkArrow, tip, dir, color, lw, bg)
    drawMarker(scene, mkArrow, tip - dir * TwoHeadGap, dir, color, lw, bg)
  of mkHook:
    # tail of an injection: the shaft ends in a small curl (a half circle bulging away from the shaft)
    let r = 3.8
    let sh = pvg_shape_new()
    discard pvg_shape_move_to(sh, cf(tip.x), cf(tip.y))
    let c1 = tip + dir * (r * 1.33)
    let c2 = tip + nrm * (2 * r) + dir * (r * 1.33)
    let e2 = tip + nrm * (2 * r)
    discard pvg_shape_cubic_to(sh, cf(c1.x), cf(c1.y), cf(c2.x), cf(c2.y), cf(e2.x), cf(e2.y))
    setStroke(sh, color, max(1.2, lw), cap = PVG_STROKE_CAP_ROUND)
    discard pvg_scene_add(scene, sh)
  of mkMapsTo:
    let sh = pvg_shape_new()
    let a = tip + nrm * 4.4; let b = tip - nrm * 4.4
    discard pvg_shape_move_to(sh, cf(a.x), cf(a.y))
    discard pvg_shape_line_to(sh, cf(b.x), cf(b.y))
    setStroke(sh, color, max(1.2, lw))
    discard pvg_scene_add(scene, sh)
  of mkCircle:
    let sh = pvg_shape_new()
    let c = tip - dir * CircleR
    discard pvg_shape_append_circle(sh, cf(c.x), cf(c.y), cf(CircleR), cf(CircleR), true)
    setFill(sh, bg)
    setStroke(sh, color, max(1.2, lw * 0.9))
    discard pvg_scene_add(scene, sh)

proc endDirs(p: Path): tuple[head, tail: Pt] =
  ## Direction of travel into the head (end of the path) and out of the tail (reversed start).
  let last = p[^1]
  var h = norm(last.p3 - last.p2)
  if h.len < 1e-6: h = last.tangent(1.0)
  var t = norm(p[0].p1 - p[0].p0)
  if t.len < 1e-6: t = p[0].tangent(0.0)
  (h, t * -1.0)

proc paintEdge*(scene: Pvg_Paint, e: Edge, th: Theme, bgOverride = none(Color)) =
  if e.path.len == 0: return
  let color = if e.color.isSome: e.color.get else: th.line
  let lw = if e.width > 0: e.width else: th.lineWidth
  let (head, tail) = e.effectiveMarkers
  let dirs = endDirs(e.path)
  let tipEnd = e.path[^1].p3
  let tipStart = e.path[0].p0
  var p = e.path
  p = p.trimEnd(markerTrim(head))
  p = p.trimStart(markerTrim(tail))
  let bg = if bgOverride.isSome: bgOverride.get else: th.background
  if e.line == lsDouble:
    # two parallel strokes: a wide stroke with a background-coloured core
    let outer = pvg_shape_new()
    cubicPath(outer, p)
    setStroke(outer, color, lw * 3.4)
    discard pvg_scene_add(scene, outer)
    let core = pvg_shape_new()
    cubicPath(core, p)
    setStroke(core, bg, lw * 1.3)
    core.tag = "mask"                                   # not content: it only hollows out the wide stroke
    discard pvg_scene_add(scene, core)
  else:
    let sh = pvg_shape_new()
    cubicPath(sh, p)
    setStroke(sh, color, lw, dashFor(e.line, lw), (if e.line == lsDotted: PVG_STROKE_CAP_ROUND else: PVG_STROKE_CAP_BUTT))
    discard pvg_scene_add(scene, sh)
  drawMarker(scene, head, tipEnd, dirs.head, color, lw, bg)
  drawMarker(scene, tail, tipStart, dirs.tail, color, lw, bg)

proc labelBackground(g: GraphIR, th: Theme, at: Pt): Color =
  ## The label's backing matches whatever it sits on: the innermost container's fill, else the page.
  var bestDepth = 0
  result = th.edgeLabelBg
  for c in g.containers:
    if not c.box.contains(at): continue
    var d = 0
    var cur = c.id
    while cur.len > 0:
      inc d
      let o = g.findContainer(cur)
      cur = if o.isNil: "" else: o.parent
    if d > bestDepth:
      bestDepth = d
      result = if c.fill.isSome: c.fill.get else: th.containerFill

proc paintEdgeLabel*(scene: Pvg_Paint, g: GraphIR, e: Edge, th: Theme) =
  if not e.hasLabelBox or e.label.len == 0: return
  let b = e.labelBox
  let sh = pvg_shape_new()
  discard pvg_shape_append_rect(sh, cf(b.x), cf(b.y), cf(b.w), cf(b.h), 3, 3, true)
  setFill(sh, withAlpha(labelBackground(g, th, b.center), 240))
  discard pvg_scene_add(scene, sh)
  drawRich(scene, e.label, b.cx, b.cy, th.fontSize * 0.86, th.text)

# ---- whole graph ------------------------------------------------------------------------------------

const TitleBand* = 38.0

proc tagNew*(scene: Pvg_Paint, first: int, tag: string) =
  ## Names the elements added to `scene` since index `first` (diagnostics only; used by the figure lints).
  for i in first ..< scene.kids.len:
    if scene.kids[i].tag.len == 0: scene.kids[i].tag = tag

proc paintGraph*(g: GraphIR, th: Theme): tuple[scene: Pvg_Paint, bounds: Rect] =
  ## Paints a laid-out graph in graph coordinates; `bounds` includes the title band.
  let scene = pvg_scene_new()
  # containers: outermost first
  var depth: seq[(int, Container)]
  for c in g.containers:
    var d = 0
    var cur = c.id
    while cur.len > 0:
      inc d
      let o = g.findContainer(cur)
      cur = if o.isNil: "" else: o.parent
    depth.add (d, c)
  depth.sort(proc(a, b: (int, Container)): int = cmp(a[0], b[0]))
  for (_, c) in depth:
    let first = scene.kids.len
    paintContainer(scene, c, th)
    tagNew(scene, first, "container " & c.id)
  for n in g.nodes:
    var first = scene.kids.len
    paintNode(scene, n, th)
    tagNew(scene, first, "node " & n.id)
    if n.start:
      var e = newEdge("start", n.id)
      e.path = startArrow(n, g.direction)
      first = scene.kids.len
      paintEdge(scene, e, th)
      tagNew(scene, first, "start arrow of " & n.id)
  for e in g.edges:
    let first = scene.kids.len
    paintEdge(scene, e, th, (if e.path.len > 0: some(labelBackground(g, th, e.path.pathPointAt(0.5).pos)) else: none(Color)))
    tagNew(scene, first, "edge " & e.source & " -> " & e.target)
  for e in g.edges:
    let first = scene.kids.len
    paintEdgeLabel(scene, g, e, th)
    tagNew(scene, first, "label of " & e.source & " -> " & e.target)
  var b = g.bounds
  let titleFirst = scene.kids.len
  defer: tagNew(scene, titleFirst, "title")
  if g.title.len > 0:
    let sz = th.fontSize * 1.3
    var tw = 0.0
    var th1 = 0.0
    let tlines = g.title.splitLines
    for i, l in tlines:                                   # first line is the heading; later lines are a lighter summary
      let s1 = if i == 0: sz else: sz * 0.78
      tw = max(tw, richWidth(l, s1, i == 0))
      th1 += richHeight(l, s1)
    let band = max(TitleBand, th1 + 14)
    let cx = b.cx
    var y = b.y - band + 7
    for i, l in tlines:
      let s1 = if i == 0: sz else: sz * 0.78
      let h = richHeight(l, s1)
      drawRich(scene, l, cx, y + h / 2, s1, (if i == 0: th.text else: th.mutedText), bold = i == 0)
      y += h
    let x0 = min(b.x, cx - tw / 2)
    let x1 = max(b.right, cx + tw / 2)
    b = Rect(x: x0, y: b.y - band, w: x1 - x0, h: b.h + band)
  (scene, b)
