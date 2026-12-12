# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Automatic key for the node roles and edge types a diagram uses (publication figures need one).
## Entries are drawn with the very same painters as the diagram, so the swatches can never drift from it.
import std/tables
import ../engine/gfx except Node
import ../engine/color
import geometry, ir, names, themes, shapes, painter, richtext

type
  EntryKind = enum ekRole, ekEdge, ekExtra
  Entry = object
    kind: EntryKind
    role: NodeRole
    edgeType: EdgeType
    shape: NodeShape
    solid: bool
    line: LineStyle
    label: string
    width: float
    extra: LegendExtra

const
  SwatchW = 34.0
  SwatchH = 20.0
  Gap = 8.0
  EntryGap = 24.0
  Pad = 12.0

proc roleLabel(r: NodeRole): string =
  case r
  of nrLatent: "Latent variable"
  of nrObserved: "Observed variable"
  of nrConstant: "Constant"
  of nrExposure: "Exposure"
  of nrOutcome: "Outcome"
  of nrConfounder: "Confounder"
  of nrAdjusted: "Adjusted / conditioned"
  of nrProcess: "Process"
  of nrDecision: "Decision"
  else: ""

proc roleKey(r: NodeRole): string =
  for (n, v) in roleNames:
    if v == r: return n

proc addExtras(res: var seq[Entry], g: GraphIR, sz: float) =
  for x in g.legendExtras:
    let w = if x.kind == lxNote: textW(x.label, sz) else: SwatchW + Gap + textW(x.label, sz)
    res.add Entry(kind: ekExtra, extra: x, label: x.label, width: w)

proc entries(g: GraphIR, th: Theme): seq[Entry] =
  let sz = th.fontSize * 0.86
  var rolesUsed: set[NodeRole]
  for n in g.nodes: rolesUsed.incl n.role
  for r in NodeRole:
    if r in {nrDefault, nrAnnotation} or r notin rolesUsed: continue
    let lab = g.legendLabels.getOrDefault(roleKey(r), roleLabel(r))
    var shp = defaultShapeFor(r)
    var solid = false
    for n in g.nodes:                                  # the swatch shows the shape the diagram really uses for this role
      if n.role == r:
        shp = n.effectiveShape; solid = n.style.solid; break
    result.add Entry(kind: ekRole, role: r, shape: shp, solid: solid, label: lab, width: 0)
    result[^1].width = SwatchW + Gap + textW(lab, sz)
  var kinds: set[EdgeType]
  var styles: set[LineStyle]
  for e in g.edges:
    kinds.incl e.kind; styles.incl e.line
  proc edgeEntry(res: var seq[Entry], t: EdgeType, key, dflt: string) =
    if t notin kinds and not (key in ["dashed", "dotted"]): return
    let lab = g.legendLabels.getOrDefault(key, dflt)
    if lab.len == 0: return
    var e = Entry(kind: ekEdge, edgeType: t, label: lab, line: lsSolid)
    if key == "dashed": e.line = lsDashed
    if key == "dotted": e.line = lsDotted
    e.width = SwatchW + Gap + textW(lab, sz)
    res.add e
  result.edgeEntry(etBidirectional, "bidirectional", "Covariance / association")
  result.edgeEntry(etInhibition, "inhibition", "Inhibition")
  result.edgeEntry(etUndirected, "undirected", "Association")
  result.edgeEntry(etSelfLoop, "selfloop", "")             # only when the author names it
  if "dashed" in g.legendLabels and lsDashed in styles: result.edgeEntry(etDirected, "dashed", "")
  if "dotted" in g.legendLabels and lsDotted in styles: result.edgeEntry(etDirected, "dotted", "")
  result.addExtras(g, sz)

proc paintSwatch(scene: Pvg_Paint, en: Entry, x, cy: float, th: Theme) =
  case en.kind
  of ekRole:
    var n = newNode("legend", "", en.role)
    n.title = ""
    let shape = if en.shape in {nsCard, nsNone}: nsRoundedRect else: en.shape       # a card is shown as a plain rounded box
    n.shape = shape; n.shapeExplicit = true; n.style.solid = en.solid
    let w = if shape in {nsTriangle, nsCircle}: SwatchH + 4 else: SwatchW - 6
    n.box = rect(x + SwatchW / 2, cy, w, SwatchH)
    if shape == nsTriangle: n.box = rect(x + SwatchW / 2, cy, SwatchH + 4, SwatchH + 2)
    paintNode(scene, n, th)
  of ekEdge:
    var e = newEdge("a", "b", en.edgeType)
    e.line = en.line
    e.path = @[lineCubic(pt(x, cy), pt(x + SwatchW, cy))]
    paintEdge(scene, e, th)
  of ekExtra:
    let xr = en.extra
    case xr.kind
    of lxEdge:
      var e = newEdge("a", "b", etDirected)
      e.line = xr.line
      e.color = xr.color
      e.width = xr.width
      e.path = @[lineCubic(pt(x, cy), pt(x + SwatchW, cy))]
      paintEdge(scene, e, th)
    of lxNode:
      var n = newNode("legend", "", nrDefault)
      n.title = ""
      n.shape = nsRoundedRect; n.shapeExplicit = true
      n.style.stroke = xr.color
      n.style.doubleBorder = xr.doubleBorder
      n.style.strokeWidth = xr.width
      n.box = rect(x + SwatchW / 2, cy, SwatchW - 6, SwatchH)
      paintNode(scene, n, th)
    of lxNote: discard

proc paintLegend*(scene: Pvg_Paint, g: GraphIR, th: Theme, bounds: Rect): Rect =
  ## Paints the key under the diagram; returns the enlarged bounds.
  let es = g.entries(th)
  if es.len == 0 and g.legendTitle.len == 0: return bounds
  let sz = th.fontSize * 0.86
  let maxW = max(bounds.w, 360.0) - 2 * Pad
  # flow entries into rows
  var rows: seq[seq[Entry]]
  var cur: seq[Entry]
  var curW = 0.0
  proc isNote(e: Entry): bool = e.kind == ekExtra and e.extra.kind == lxNote
  for e in es:
    if cur.len > 0 and (curW + EntryGap + e.width > maxW or e.isNote or cur[^1].isNote):   # notes get a row of their own
      rows.add cur; cur = @[]; curW = 0
    curW += (if cur.len > 0: EntryGap else: 0.0) + e.width
    cur.add e
  if cur.len > 0: rows.add cur
  var rowW = 0.0
  for r in rows:
    var w = 0.0
    for i, e in r: w += e.width + (if i > 0: EntryGap else: 0.0)
    rowW = max(rowW, w)
  let titleH = if g.legendTitle.len > 0: sz * LineK + 4 else: 0.0
  let rowH = SwatchH + 10
  let boxW = max(rowW, (if g.legendTitle.len > 0: textWBold(g.legendTitle, sz) else: 0.0)) + 2 * Pad
  let boxH = titleH + float(rows.len) * rowH + Pad + 2
  let bx = bounds.cx - boxW / 2
  let by = bounds.bottom + 26
  let frame = pvg_shape_new()
  discard pvg_shape_append_rect(frame, cfloat(bx), cfloat(by), cfloat(boxW), cfloat(boxH), 6, 6, true)
  discard pvg_shape_set_fill_color(frame, th.background.r, th.background.g, th.background.b, 255)
  discard pvg_shape_set_stroke_width(frame, 1.0)
  discard pvg_shape_set_stroke_color(frame, th.containerStroke.r, th.containerStroke.g, th.containerStroke.b, 255)
  discard pvg_scene_add(scene, frame)
  var y = by + Pad / 2 + 2
  if g.legendTitle.len > 0:
    drawHeavy(scene, g.legendTitle, bx + Pad, y + sz * LineK / 2, sz, th.text, alignLeft = true)
    y += titleH
  for r in rows:
    var x = bx + Pad
    for e in r:
      let cy = y + rowH / 2
      if e.isNote:
        drawRich(scene, e.label, x, cy, sz, th.text, alignLeft = true)
      else:
        paintSwatch(scene, e, x, cy, th)
        drawRich(scene, e.label, x + SwatchW + Gap, cy, sz, th.text, alignLeft = true)
      x += e.width + EntryGap
    y += rowH
  union(bounds, Rect(x: bx, y: by, w: boxW, h: boxH))
