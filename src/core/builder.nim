# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Fluent Nim API. Nodes, edges and groups are ref objects, so every setter returns its receiver:
##
##   var d = newDiagram("Causal model").direction(dirLR).theme("okabe_ito")
##   d.node("Z", "Age").role(nrConfounder).badge("Z")
##   d.node("X", "Smoking").role(nrExposure)
##   d.node("Y", "Lung cancer").role(nrOutcome)
##   d.edge("Z", "X"); d.edge("X", "Y").label("causal effect").dashed
##   d.edge("Z", "Y").curved
##   let g = d.build()                # validated GraphIR
import std/options
import ../engine/color
import geometry, ir

type Diagram* = ref object
  g*: GraphIR

proc newDiagram*(title = ""): Diagram = Diagram(g: newGraph(title))

proc build*(d: Diagram): GraphIR =
  result = d.g
  result.validate()

# ---- diagram ------------------------------------------------------------------------------------------
proc title*(d: Diagram, t: string): Diagram = d.g.title = t; d
proc direction*(d: Diagram, dir: Direction): Diagram = d.g.direction = dir; d
proc theme*(d: Diagram, name: string): Diagram = d.g.themeName = name; d
proc spacing*(d: Diagram, nodes = 0.0, ranks = 0.0): Diagram = d.g.nodeSep = nodes; d.g.rankSep = ranks; d

# ---- nodes --------------------------------------------------------------------------------------------
proc node*(d: Diagram, id: string, title = "", role = nrDefault): Node =
  result = d.g.findNode(id)
  if result.isNil:
    result = newNode(id, title, role)
    d.g.nodes.add result
  else:
    if title.len > 0: result.title = title
    if role != nrDefault: result.role = role

proc role*(n: Node, r: NodeRole): Node = n.role = r; n
proc shape*(n: Node, s: NodeShape): Node = n.shape = s; n.shapeExplicit = true; n
proc subtitle*(n: Node, s: string): Node = n.subtitle = s; n
proc metric*(n: Node, key, value: string): Node = n.metrics.add (key, value); n
proc fill*(n: Node, c: Color): Node = n.style.fill = some(c); n
proc stroke*(n: Node, c: Color): Node = n.style.stroke = some(c); n
proc textColor*(n: Node, c: Color): Node = n.style.text = some(c); n
proc badge*(n: Node, b: string): Node = n.style.badge = b; n
proc doubleBorder*(n: Node, on = true): Node = n.style.doubleBorder = on; n
proc dashedBorder*(n: Node, on = true): Node = n.style.dashed = on; n
proc at*(n: Node, x, y: float): Node = n.fixed = some(pt(x, y)); n
proc tier*(n: Node, t: int): Node = n.tier = some(t); n
proc size*(n: Node, w, h: float): Node = n.size = some((w, h)); n
proc inGroup*(n: Node, groupId: string): Node = n.parent = groupId; n
proc section*(n: Node, heading: string): Node = n.sections.add CardSection(heading: heading); n
proc row*(n: Node, label, value: string): Node =
  if n.sections.len == 0: n.sections.add CardSection()
  n.sections[^1].rows.add CardRow(label: label, value: value)
  n

# ---- groups ---------------------------------------------------------------------------------------------
proc group*(d: Diagram, id: string, title = ""): Container =
  result = d.g.findContainer(id)
  if result.isNil:
    result = newContainer(id, if title.len > 0: title else: id)
    d.g.containers.add result

proc dashed*(c: Container, on = true): Container = c.dashed = on; c
proc padding*(c: Container, p: float): Container = c.padding = p; c
proc inGroup*(c: Container, parentId: string): Container = c.parent = parentId; c
proc fill*(c: Container, col: Color): Container = c.fill = some(col); c
proc stroke*(c: Container, col: Color): Container = c.stroke = some(col); c
proc add*(c: Container, d: Diagram, nodeIds: varargs[string]): Container =
  for id in nodeIds:
    let n = d.g.findNode(id)
    if n.isNil: raise newException(ValueError, "group '" & c.id & "': unknown node '" & id & "'")
    n.parent = c.id
  c

# ---- edges ----------------------------------------------------------------------------------------------
proc edge*(d: Diagram, source, target: string, kind = etDirected): Edge =
  for id in [source, target]:
    if d.g.findNode(id).isNil: d.g.nodes.add newNode(id)
  result = newEdge(source, target, kind)
  d.g.edges.add result

proc covariance*(d: Diagram, a, b: string): Edge = d.edge(a, b, etBidirectional)
proc inhibits*(d: Diagram, a, b: string): Edge = d.edge(a, b, etInhibition)
proc association*(d: Diagram, a, b: string): Edge = d.edge(a, b, etUndirected)

proc label*(e: Edge, text: string, placement = lpCenter): Edge = e.label = text; e.labelPlacement = placement; e
proc labelOffset*(e: Edge, dx, dy: float): Edge = e.labelOffset = pt(dx, dy); e.labelPlacement = lpOffset; e
proc style*(e: Edge, s: LineStyle): Edge = e.line = s; e
proc dashed*(e: Edge): Edge = e.line = lsDashed; e
proc dotted*(e: Edge): Edge = e.line = lsDotted; e
proc route*(e: Edge, m: RoutingMode): Edge = e.routing = m; e.routingExplicit = true; e
proc curved*(e: Edge): Edge = e.route(rmCurvedBezier)
proc orthogonal*(e: Edge): Edge = e.route(rmOrthogonal)
proc head*(e: Edge, m: Marker): Edge = e.fixMarkers(); e.headMarker = m; e
proc tail*(e: Edge, m: Marker): Edge = e.fixMarkers(); e.tailMarker = m; e
proc bend*(e: Edge, px: float): Edge = e.bend = px; e
proc color*(e: Edge, c: Color): Edge = e.color = some(c); e
proc width*(e: Edge, w: float): Edge = e.width = w; e
proc weight*(e: Edge, w: float): Edge = e.weight = w; e
proc minlen*(e: Edge, n: int): Edge = e.minlen = n; e
proc loopSide*(e: Edge, s: Side): Edge = e.loopSide = s; e
proc bulge*(e: Edge, h: float): Edge = e.bulge = h; e
