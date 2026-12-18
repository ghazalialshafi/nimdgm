# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Figure lints: does the finished figure meet the usual print and accessibility rules at its final size?
##
## Two kinds of check, both run on the same laid-out diagram that the renderer draws:
##  * scene checks, read back from the recorded drawing (so they see exactly what is drawn, including legend, badges and
##    formula scripts): smallest / largest text in points at the final size, thinnest line in points, WCAG 2.x text contrast
##    against whatever is painted behind the text, and WCAG 1.4.11 contrast of outlines and edges against their backdrop;
##  * layout checks on the diagram: nodes overlapping, edge labels on top of nodes or of each other, nodes outside their
##    container, containers overlapping, edges that run through a node they do not connect.
##
## Sizes are physical when the figure is fitted (`--width`); otherwise 1 layout px = 1/96 in is assumed.
## The contrast of a text run is measured at the centre of its box, and the outline contrast at the middle of the outline:
## this is a screening tool that finds the clear problems, not a proof of legibility.
import std/[math, algorithm, tables, strutils]
import ../engine/gfx except Node
import ../engine/[color, textmetrics, cvd]
from ../engine/purevg import nil
import geometry, ir, themes, render

type
  Severity* = enum svInfo, svWarn

  Finding* = object
    severity*: Severity
    rule*: string
    message*: string

  LintOptions* = object
    minFontPt*: float           ## text below this size (pt, at final size) is flagged; 0 = off
    maxFontPt*: float           ## text above this size is flagged; 0 = off
    minLinePt*: float           ## lines thinner than this (pt) are flagged; 0 = off
    textContrast*: float        ## WCAG AA for normal text (4.5)
    largeTextContrast*: float   ## WCAG AA for large text (3.0): >= 18 pt, or >= 14 pt bold
    graphicContrast*: float     ## WCAG 1.4.11 non-text contrast (3.0)
    maxPerRule*: int            ## individual findings listed per rule (the rest are counted)

  LintReport* = object
    findings*: seq[Finding]
    suppressed*: Table[string, int]     ## rule -> findings not listed because of maxPerRule
    fitted*: bool
    widthMm*, heightMm*: float
    k*: float                           ## physical scale: final px (1/96 in) per layout px
    minFont*, maxFont*, minLine*: float ## measured (pt); 0 = none present
    textRuns*, lineShapes*: int
    unknownBackdrop*: int               ## text runs over a gradient: contrast not measured

proc defaultLintOptions*(): LintOptions =
  LintOptions(minFontPt: 5.0, maxFontPt: 0.0, minLinePt: 0.25, textContrast: 4.5, largeTextContrast: 3.0,
              graphicContrast: 3.0, maxPerRule: 12)

proc warnings*(r: LintReport): int =
  for f in r.findings:
    if f.severity == svWarn: inc result

proc notes*(r: LintReport): int =
  for f in r.findings:
    if f.severity == svInfo: inc result

# ---------------------------------------------------------------- scene flattening

type
  Mx = object
    a, b, c, d, e, f: float

  Shape = object
    polys: seq[seq[Pt]]
    box: Rect
    hasFill, gradient: bool
    fill: array[4, uint8]
    alpha: float                        ## group opacity 0..1
    hasStroke: bool
    stroke: array[4, uint8]
    swPx: float                         ## stroke width in scene px
    glyph: bool
    tag: string                         ## owner ("node A", "edge A -> B"), "mask" = a helper stroke that is not content
    mid: Pt                             ## middle of the outline (arc length) of the first sub-path

  TextRun = object
    text: string
    sizePt: float                       ## at scene scale 1, before the figure's physical scale
    bold: bool
    color: array[3, uint8]
    alpha: float
    centre: Pt
    order: int                          ## drawing order (shapes with a smaller index are behind)
    tag: string

const identity = Mx(a: 1, d: 1)

proc mul(p, l: Mx): Mx =
  ## world = p after l
  Mx(a: p.a * l.a + p.c * l.b, b: p.b * l.a + p.d * l.b, c: p.a * l.c + p.c * l.d, d: p.b * l.c + p.d * l.d,
     e: p.a * l.e + p.c * l.f + p.e, f: p.b * l.e + p.d * l.f + p.f)

proc apply(m: Mx, x, y: float): Pt = pt(m.a * x + m.c * y + m.e, m.b * x + m.d * y + m.f)

proc scaleOf(m: Mx): float = sqrt(abs(m.a * m.d - m.b * m.c))

proc localMx(n: gfx.Node): Mx =
  let s = if n.hasS: n.sc else: 1.0
  let th = n.rot * PI / 180.0
  Mx(a: s * cos(th), b: s * sin(th), c: -s * sin(th), d: s * cos(th), e: (if n.hasT: n.tx else: 0.0), f: (if n.hasT: n.ty else: 0.0))

proc flatten(cmds: seq[Cmd], m: Mx): seq[seq[Pt]] =
  var cur: seq[Pt]
  var last = pt(0, 0)
  template close() =
    if cur.len > 1: result.add cur
    cur = @[]
  for c in cmds:
    case c.op
    of 'M':
      close()
      last = m.apply(c.v[0], c.v[1]); cur = @[last]
    of 'L':
      last = m.apply(c.v[0], c.v[1]); cur.add last
    of 'C':
      let p0 = last
      let p1 = m.apply(c.v[0], c.v[1]); let p2 = m.apply(c.v[2], c.v[3]); let p3 = m.apply(c.v[4], c.v[5])
      for i in 1 .. 8:
        let t = float(i) / 8.0
        let u = 1.0 - t
        cur.add pt(u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x,
                   u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y)
      last = p3
    else:
      if cur.len > 0: cur.add cur[0]
      close()
  close()

proc outlineMid(poly: seq[Pt]): Pt =
  var total = 0.0
  for i in 1 ..< poly.len: total += dist(poly[i - 1], poly[i])
  var acc = 0.0
  for i in 1 ..< poly.len:
    let d = dist(poly[i - 1], poly[i])
    if acc + d >= total / 2 and d > 0: return lerp(poly[i - 1], poly[i], (total / 2 - acc) / d)
    acc += d
  poly[0]

type Scene = object
  shapes: seq[Shape]            ## in drawing order; `order` of a text = number of shapes drawn before it
  texts: seq[TextRun]

proc walk(n: gfx.Node, parent: Mx, alpha: float, tag: string, sc: var Scene) =
  let m = parent.mul(n.localMx)
  let tg = if n.tag.len > 0: n.tag else: tag
  let al = alpha * float(n.opacity) / 255.0
  case n.kind
  of nkScene:
    for k in n.kids: walk(k, m, al, tg, sc)
  of nkShape:
    var s = Shape(hasFill: n.hasFill and n.fill[3] > 0, gradient: n.fillGrad != nil, fill: n.fill, alpha: al,
                  hasStroke: n.hasStroke and n.sw > 0 and n.stroke[3] > 0, stroke: n.stroke, swPx: n.sw * scaleOf(m), glyph: n.glyph, tag: tg)
    s.polys = flatten(n.cmds, m)
    if s.polys.len == 0: return
    var x0, y0 = 1e300
    var x1, y1 = -1e300
    for poly in s.polys:
      for p in poly:
        x0 = min(x0, p.x); y0 = min(y0, p.y); x1 = max(x1, p.x); y1 = max(y1, p.y)
    s.box = Rect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    s.mid = outlineMid(s.polys[0])
    sc.shapes.add s
  of nkText:
    if n.text.len == 0: return
    let sz = n.size * scaleOf(m)
    let w = textWidthIn(n.font, n.text, n.size) * scaleOf(m)
    let h = n.size * 4.0 / 3.0 * scaleOf(m)
    let anchor = m.apply(0, 0)
    sc.texts.add TextRun(text: n.text, sizePt: sz, bold: "bold" in n.font.toLowerAscii, color: n.color, alpha: al,
                         centre: pt(anchor.x + (0.5 - n.ax) * w, anchor.y + (0.5 - n.ay) * h), order: sc.shapes.len, tag: tg)
  of nkPicture: discard

# ---------------------------------------------------------------- backdrop sampling

const cell = 64.0

type Grid = object
  cells: Table[(int, int), seq[int32]]

proc cellOf(v: float): int = int(floor(v / cell))

proc buildGrid(shapes: seq[Shape]): Grid =
  for i, s in shapes:
    if not s.hasFill or s.glyph: continue
    for cx in cellOf(s.box.x) .. cellOf(s.box.right):
      for cy in cellOf(s.box.y) .. cellOf(s.box.bottom):
        result.cells.mgetOrPut((cx, cy), @[]).add int32(i)

proc windingContains(polys: seq[seq[Pt]], p: Pt): bool =
  var wn = 0
  for poly in polys:
    let n = poly.len
    for i in 0 ..< n:
      let a = poly[i]
      let b = poly[(i + 1) mod n]
      if a.y <= p.y:
        if b.y > p.y and cross(b - a, p - a) > 0: inc wn
      elif b.y <= p.y and cross(b - a, p - a) < 0: dec wn
  wn != 0

type Backdrop = object
  known: bool
  r, g, b: float                        ## 0..255

proc sampleBackdrop(sc: Scene, grid: Grid, p: Pt, before: int, page: Color): Backdrop =
  ## Colour painted at `p` by the shapes with index < before (painter's algorithm), over the page background.
  var hits: seq[int32]
  if (cellOf(p.x), cellOf(p.y)) in grid.cells:
    for i in grid.cells[(cellOf(p.x), cellOf(p.y))]:
      if int(i) < before and sc.shapes[int(i)].box.contains(p) and windingContains(sc.shapes[int(i)].polys, p): hits.add i
  hits.sort(system.cmp[int32], order = SortOrder.Descending)
  var layers: seq[tuple[c: array[4, uint8], a: float]]
  var opaque = false
  for i in hits:
    let s = sc.shapes[int(i)]
    if s.gradient: return Backdrop(known: false)
    let a = float(s.fill[3]) / 255.0 * s.alpha
    layers.add (s.fill, a)
    if a >= 0.999: (opaque = true; break)
  var r = float(page.r); var g = float(page.g); var b = float(page.b)
  if not opaque: discard                  # the page background is opaque
  for k in countdown(layers.high, 0):
    let (c, a) = layers[k]
    r = r * (1 - a) + float(c[0]) * a
    g = g * (1 - a) + float(c[1]) * a
    b = b * (1 - a) + float(c[2]) * a
  Backdrop(known: true, r: r, g: g, b: b)

proc lumOf(r, g, b: float): float =
  proc lin(v: float): float =
    let s = min(255.0, max(0.0, v)) / 255.0
    if s <= 0.04045: s / 12.92 else: pow((s + 0.055) / 1.055, 2.4)
  0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)

# ---------------------------------------------------------------- report plumbing

proc fmt1(x: float): string = formatFloat(x, ffDecimal, 1)
proc fmt2(x: float): string = formatFloat(x, ffDecimal, 2)
proc clip(s: string, n = 28): string =
  let t = s.replace("\n", " ")
  if t.len > n: t[0 ..< n - 1] & "…" else: t

type Sink = object
  r: LintReport
  per: Table[string, int]
  seen: Table[string, bool]
  cap: int

proc addOnce(s: var Sink, sev: Severity, rule, owner, msg: string): bool

proc add(s: var Sink, sev: Severity, rule, msg: string) =
  let n = s.per.getOrDefault(rule, 0)
  s.per[rule] = n + 1
  if n < s.cap: s.r.findings.add Finding(severity: sev, rule: rule, message: msg)
  else: s.r.suppressed[rule] = s.r.suppressed.getOrDefault(rule, 0) + 1

proc addOnce(s: var Sink, sev: Severity, rule, owner, msg: string): bool =
  ## One finding per (rule, owner): an edge drawn as a line plus an arrowhead is still one edge.
  let key = rule & "|" & owner
  if key in s.seen: return false
  s.seen[key] = true
  s.add sev, rule, msg
  true

proc hex(r, g, b: float): string = toHex(rgba(uint8(min(255.0, max(0.0, r + 0.5))), uint8(min(255.0, max(0.0, g + 0.5))), uint8(min(255.0, max(0.0, b + 0.5)))))

proc where(tag: string): string = (if tag.len > 0: " in " & tag else: "")

proc nodeName(n: ir.Node): string =
  if n.title.len > 0 and n.title != n.id: n.id & " (" & clip(n.title, 20) & ")" else: n.id

# ---------------------------------------------------------------- layout checks

proc layoutChecks(g: GraphIR, s: var Sink) =
  # nodes overlapping (sweep over x)
  var order: seq[int]
  for i, n in g.nodes:
    if n.placed: order.add i
  order.sort(proc(a, b: int): int = system.cmp(g.nodes[a].box.x, g.nodes[b].box.x))
  for ii in 0 ..< order.len:
    let a = g.nodes[order[ii]]
    for jj in ii + 1 ..< order.len:
      let b = g.nodes[order[jj]]
      if b.box.x >= a.box.right - 0.5: break
      let ox = min(a.box.right, b.box.right) - max(a.box.x, b.box.x)
      let oy = min(a.box.bottom, b.box.bottom) - max(a.box.y, b.box.y)
      if ox > 0.5 and oy > 0.5:
        s.add svWarn, "node-overlap", "nodes " & nodeName(a) & " and " & nodeName(b) & " overlap by " & fmt1(ox) & " x " & fmt1(oy) & " px"
  # edge labels
  for i, e in g.edges:
    if not e.hasLabelBox or e.label.len == 0: continue
    let lb = e.labelBox
    for n in g.nodes:
      if not n.placed: continue
      let ox = min(lb.right, n.box.right) - max(lb.x, n.box.x)
      let oy = min(lb.bottom, n.box.bottom) - max(lb.y, n.box.y)
      if ox > 1 and oy > 1:
        s.add svWarn, "label-overlap", "label \"" & clip(e.label) & "\" of " & e.source & " -> " & e.target & " covers node " & nodeName(n)
    for j in i + 1 ..< g.edges.len:
      let f = g.edges[j]
      if not f.hasLabelBox or f.label.len == 0: continue
      let ox = min(lb.right, f.labelBox.right) - max(lb.x, f.labelBox.x)
      let oy = min(lb.bottom, f.labelBox.bottom) - max(lb.y, f.labelBox.y)
      if ox > 1 and oy > 1:
        s.add svWarn, "label-overlap", "labels \"" & clip(e.label) & "\" and \"" & clip(f.label) & "\" overlap"
  # containers
  for n in g.nodes:
    if n.parent.len == 0 or not n.placed: continue
    let c = g.findContainer(n.parent)
    if c.isNil or not c.placed: continue
    if n.box.x < c.box.x - 1 or n.box.y < c.box.y - 1 or n.box.right > c.box.right + 1 or n.box.bottom > c.box.bottom + 1:
      s.add svWarn, "container", "node " & nodeName(n) & " sticks out of its container \"" & clip((if c.title.len > 0: c.title else: c.id), 24) & "\""
  proc inside(a, b: Rect): bool = a.x >= b.x - 1 and a.y >= b.y - 1 and a.right <= b.right + 1 and a.bottom <= b.bottom + 1
  for i in 0 ..< g.containers.len:
    let a = g.containers[i]
    if not a.placed: continue
    for j in i + 1 ..< g.containers.len:
      let b = g.containers[j]
      if not b.placed: continue
      let ox = min(a.box.right, b.box.right) - max(a.box.x, b.box.x)
      let oy = min(a.box.bottom, b.box.bottom) - max(a.box.y, b.box.y)
      if ox > 1 and oy > 1 and not inside(a.box, b.box) and not inside(b.box, a.box):
        s.add svWarn, "container", "containers \"" & clip((if a.title.len > 0: a.title else: a.id), 20) & "\" and \"" & clip((if b.title.len > 0: b.title else: b.id), 20) & "\" overlap without one containing the other"
  # edges through nodes they do not connect
  for e in g.edges:
    if e.path.len == 0: continue
    let pb = pathBounds(e.path)
    for n in g.nodes:
      if not n.placed or n.id == e.source or n.id == e.target: continue
      if pb.x > n.box.right or pb.right < n.box.x or pb.y > n.box.bottom or pb.bottom < n.box.y: continue
      let curved = n.effectiveShape in {nsOval, nsCircle, nsDiamond, nsTriangle, nsHexagon}
      let shrink = if curved: 0.18 else: 0.04
      let core = Rect(x: n.box.x + n.box.w * shrink, y: n.box.y + n.box.h * shrink, w: n.box.w * (1 - 2 * shrink), h: n.box.h * (1 - 2 * shrink))
      if pathHitsRect(e.path, core):
        s.add svInfo, "edge-crosses-node", "edge " & e.source & " -> " & e.target & " runs through node " & nodeName(n)

# ---------------------------------------------------------------- scene checks

proc sceneChecks(sc: Scene, page: Color, k: float, lo: LintOptions, s: var Sink) =
  let grid = buildGrid(sc.shapes)
  # text: size and contrast
  var minF = 1e300
  var maxF = 0.0
  var small, large: seq[string]
  for t in sc.texts:
    let pt = t.sizePt * k
    minF = min(minF, pt); maxF = max(maxF, pt)
  for t in sc.texts:
    let pt = t.sizePt * k
    if lo.minFontPt > 0 and pt < lo.minFontPt - 1e-9:
      discard s.addOnce(svWarn, "min-font", t.tag & t.text, "text \"" & clip(t.text) & "\"" & where(t.tag) & " is " & fmt1(pt) & " pt, below the minimum of " & fmt1(lo.minFontPt) & " pt")
    if lo.maxFontPt > 0 and pt > lo.maxFontPt + 1e-9:
      discard s.addOnce(svWarn, "max-font", t.tag & t.text, "text \"" & clip(t.text) & "\"" & where(t.tag) & " is " & fmt1(pt) & " pt, above the maximum of " & fmt1(lo.maxFontPt) & " pt")
    let bd = sampleBackdrop(sc, grid, t.centre, t.order, page)
    if not bd.known:
      inc s.r.unknownBackdrop
      continue
    let tr = float(t.color[0]) * t.alpha + bd.r * (1 - t.alpha)
    let tg = float(t.color[1]) * t.alpha + bd.g * (1 - t.alpha)
    let tb = float(t.color[2]) * t.alpha + bd.b * (1 - t.alpha)
    let ratio = contrastRatio(lumOf(tr, tg, tb), lumOf(bd.r, bd.g, bd.b))
    let isLarge = pt >= 18.0 or (t.bold and pt >= 14.0)
    let need = if isLarge: lo.largeTextContrast else: lo.textContrast
    if need > 0 and ratio < need - 1e-9:
      discard s.addOnce(svWarn, "text-contrast", t.tag & t.text, "text \"" & clip(t.text) & "\"" & where(t.tag) & " has contrast " & fmt2(ratio) & ":1 (" &
        hex(tr, tg, tb) & " on " & hex(bd.r, bd.g, bd.b) & "), needs " & fmt1(need) & ":1 (WCAG AA, " & (if isLarge: "large" else: "normal") & " text)")
  s.r.textRuns = sc.texts.len
  s.r.minFont = if sc.texts.len > 0: minF else: 0.0
  s.r.maxFont = maxF
  # lines: width and contrast
  var minL = 1e300
  for i, sh in sc.shapes:
    if not sh.hasStroke or sh.glyph or sh.tag == "mask": continue
    # a filled shape whose outline has the fill's own colour (arrowheads) has no visible line of its own
    if sh.hasFill and sh.fill[0] == sh.stroke[0] and sh.fill[1] == sh.stroke[1] and sh.fill[2] == sh.stroke[2]: continue
    inc s.r.lineShapes
    let wpt = sh.swPx * k * 0.75
    minL = min(minL, wpt)
    if lo.minLinePt > 0 and wpt < lo.minLinePt - 1e-9:
      discard s.addOnce(svWarn, "min-line", sh.tag, "line of " & sh.tag & " is " & fmt2(wpt) & " pt wide, below the minimum of " & fmt2(lo.minLinePt) & " pt")
    if lo.graphicContrast > 0:
      let bd = sampleBackdrop(sc, grid, sh.mid, i, page)
      if bd.known:
        let a = float(sh.stroke[3]) / 255.0 * sh.alpha
        let lr = float(sh.stroke[0]) * a + bd.r * (1 - a)
        let lg = float(sh.stroke[1]) * a + bd.g * (1 - a)
        let lb = float(sh.stroke[2]) * a + bd.b * (1 - a)
        let ratio = contrastRatio(lumOf(lr, lg, lb), lumOf(bd.r, bd.g, bd.b))
        if ratio < lo.graphicContrast - 1e-9:
          # an edge carries meaning by its line alone; a node or container outline has its text label as well, so only a note
          let isEdge = sh.tag.startsWith("edge ") or sh.tag.startsWith("start arrow")
          discard s.addOnce((if isEdge: svWarn else: svInfo), "graphic-contrast", sh.tag, "outline of " & sh.tag & " has contrast " & fmt2(ratio) &
            ":1 (" & hex(lr, lg, lb) & " on " & hex(bd.r, bd.g, bd.b) & "), needs " & fmt1(lo.graphicContrast) & ":1 (WCAG 1.4.11)")
  s.r.minLine = if s.r.lineShapes > 0: minL else: 0.0

# ---------------------------------------------------------------- entry points

proc lintGraph*(g: var GraphIR, opts: RenderOptions, lo = defaultLintOptions(), post: PostLayoutHook = nil): LintReport =
  ## Lays the diagram out exactly as `renderGraphToPdf` would (same fit), then runs every check. Nothing is rasterised.
  discard purevg.pvg_engine_init(0)
  defer: discard purevg.pvg_engine_term()
  var o = opts
  o.simulate = vnNormal
  let c = buildScene(g, o, 1.0, post, vector = true)
  var sc: Scene
  walk(c.root, identity, 1.0, "", sc)
  var s = Sink(cap: max(1, lo.maxPerRule))
  s.r.fitted = opts.widthPx > 0
  s.r.k = c.fit.k
  s.r.widthMm = float(c.width) * c.fit.k / cssPxPerMm
  s.r.heightMm = float(c.height) * c.fit.k / cssPxPerMm
  layoutChecks(g, s)
  sceneChecks(sc, c.background, c.fit.k, lo, s)
  s.r

const hints = {
  "min-font": "make the figure wider (--width), shorten or wrap long labels, or split the diagram into panels",
  "max-font": "the diagram is small for this width: use a narrower figure, or relax the limit (--max-font=0 turns it off)",
  "min-line": "line weights scale with the figure: use a wider figure or a thicker line / stroke width in the theme",
  "text-contrast": "use a darker text colour or a lighter fill (text=... / fill=...), or a theme with stronger contrast",
  "graphic-contrast": "use a darker line or outline colour; for nodes the text label already identifies them, so this is only a note",
  "node-overlap": "a layout problem: try another direction, tiers (tier=) or fewer long edges",
  "label-overlap": "shorten the label, or let it wrap; parallel or crossing edges crowd their labels",
  "container": "a layout problem around groups: check the group membership and its direction",
  "edge-crosses-node": "edges are not yet routed around other nodes: reorder the nodes or add tiers (tier=)"}.toTable

proc render*(r: LintReport, title = ""): string =
  ## Plain-text report.
  var o = "nimdgm lint" & (if title.len > 0: ": " & title else: "") & "\n"
  o.add "figure: " & fmt1(r.widthMm) & " x " & fmt1(r.heightMm) & " mm"
  if r.fitted: o.add " (fitted, scale " & fmt2(r.k) & ")"
  else: o.add " (natural size: sizes assume 96 px per inch)"
  o.add "\n"
  if r.textRuns > 0: o.add "text: " & fmt1(r.minFont) & " - " & fmt1(r.maxFont) & " pt in " & $r.textRuns & " runs"
  else: o.add "text: none"
  if r.lineShapes > 0: o.add ", thinnest line " & fmt2(r.minLine) & " pt"
  o.add "\n"
  if r.unknownBackdrop > 0: o.add "note: contrast not measured for " & $r.unknownBackdrop & " text run(s) over a gradient\n"
  for f in r.findings:
    o.add (if f.severity == svWarn: "WARN  " else: "note  ") & alignLeft(f.rule, 19) & f.message & "\n"
  for rule, n in r.suppressed: o.add "      " & alignLeft(rule, 19) & "... and " & $n & " more\n"
  var fired: seq[string]
  for f in r.findings:
    if f.rule notin fired: fired.add f.rule
  for f in fired:
    if f in hints: o.add "hint  " & alignLeft(f, 19) & hints[f] & "\n"
  let w = r.warnings
  let n = r.notes
  var total = 0
  for _, v in r.suppressed: total += v
  o.add (if w + n + total == 0: "ok: no findings\n" else: "summary: " & $w & " warning(s), " & $n & " note(s) listed" &
         (if total > 0: ", " & $total & " more not listed" else: "") & "\n")
  o
