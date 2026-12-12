# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Unified graph & layout IR. Parsers (diagram plugins) and the fluent builder produce a `GraphIR`;
## the layout driver fills in the `placed` geometry; the painter turns the result into a PureVG scene.
import std/[options, tables]
import ../engine/color
import geometry

type
  NodeRole* = enum
    nrDefault, nrLatent, nrObserved, nrConstant, nrExposure, nrOutcome,
    nrConfounder, nrAdjusted, nrProcess, nrDecision, nrAnnotation

  NodeShape* = enum
    nsRectangle, nsRoundedRect, nsOval, nsCircle, nsDiamond, nsTriangle, nsHexagon, nsCard,
    nsNone              ## plain text, no outline (objects of a commutative diagram)

  EdgeType* = enum
    etDirected, etBidirectional, etUndirected, etInhibition, etSelfLoop

  LineStyle* = enum lsSolid, lsDashed, lsDotted, lsDouble   ## lsDouble: two parallel strokes (equality, ═)

  RoutingMode* = enum
    rmDagreSpline,      ## smooth spline through dagre's waypoints
    rmCurvedBezier,     ## custom bowed cubic (covariance arcs); clears intermediate nodes
    rmOrthogonal,       ## axis-aligned elbows with rounded corners
    rmSelfLoopArc       ## teardrop on the outer perimeter

  Marker* = enum
    mkArrow, mkFlatBar, mkHollowDiamond, mkCircle, mkNone,
    mkTwoHead,          ## ↠ (surjection)
    mkHook,             ## ↪ tail (injection)
    mkMapsTo            ## ↦ tail bar

  LabelPlacement* = enum lpCenter, lpNearSource, lpNearTarget, lpOffset

  Side* = enum sideAuto, sideTop, sideRight, sideBottom, sideLeft

  Direction* = enum dirTB, dirBT, dirLR, dirRL

  LayoutMode* = enum
    lmLayered,          ## dagre: ranks, ordering, spline routing
    lmGrid              ## every node sits in a (column, row) cell: commutative diagrams, matrices of objects

  NodeStyle* = object
    fill*, stroke*, text*: Option[Color]
    strokeWidth*: float                 ## 0 = theme default
    dashed*: bool
    doubleBorder*: bool                 ## inner second outline (adjusted / conditioned variables)
    solid*: bool                        ## force a plain solid single outline (drops the role's dashed / double style)
    badge*: string                      ## small tag drawn on the top-right corner

  CardRow* = object
    label*, value*: string              ## value is right-aligned (counts, units, shapes)

  CardSection* = object
    heading*: string
    rows*: seq[CardRow]

  Node* = ref object
    id*: string
    title*: string                      ## first (largest) line
    subtitle*: string
    metrics*: seq[(string, string)]     ## "key: value" lines (or the rows of a card's body)
    sections*: seq[CardSection]         ## extra card sections (PRISMA phases, layer specs)
    role*: NodeRole
    shape*: NodeShape
    shapeExplicit*: bool                ## false -> shape follows the role's default
    style*: NodeStyle
    start*: bool                        ## automaton start state: draws an incoming arrow from outside
    cell*: Option[(float, float)]       ## grid layout: (column, row); fractions interpolate between cells
    fixed*: Option[Pt]                  ## pin the node centre after layout
    tier*: Option[int]                  ## force a rank (0 = first)
    parent*: string                     ## container id ("" = top level)
    size*: Option[(float, float)]       ## explicit width/height override
    # --- filled in by the layout driver
    box*: Rect
    placed*: bool

  Edge* = ref object
    id*: string
    source*, target*: string
    kind*: EdgeType
    line*: LineStyle
    routing*: RoutingMode
    routingExplicit*: bool
    headMarker*, tailMarker*: Marker
    markerExplicit*: bool
    label*: string
    labelPlacement*: LabelPlacement
    labelOffset*: Pt
    color*: Option[Color]
    width*: float                       ## 0 = theme default
    weight*: float                      ## dagre weight (default 1)
    minlen*: int                        ## dagre minimum rank span (default 1)
    loopSide*: Side
    bulge*: float                       ## 0 = automatic arc height
    fixedValue*: Option[float]          ## SEM: this path / variance / covariance is fixed at this value (else it is free)
    eqLabel*: string                    ## SEM: parameters with the same label are constrained equal
    bend*: float                        ## grid layout: curve the arrow by this many px (positive = to the left of travel)
    # --- filled in by the layout driver
    path*: Path
    labelBox*: Rect
    hasLabelBox*: bool

  Container* = ref object
    id*: string
    title*: string
    parent*: string
    padding*: float
    dashed*: bool
    direction*: Option[Direction]       ## lay this container's members out in their own direction
    fill*, stroke*: Option[Color]
    # --- filled in by the layout driver
    box*: Rect
    placed*: bool

  AnalysisKind* = enum
    akPaths,            ## causal paths and open biasing paths (highlighted)
    akAdjustment,       ## minimal adjustment sets for exposure -> outcome (one is highlighted)
    akInstruments,      ## instrumental variables (highlighted)
    akImplications,     ## testable conditional independencies (report only)
    akSem,              ## SEM: degrees of freedom and (local) identification, unidentified parameters highlighted
    akDsep              ## one d-separation query (report only)

  AnalysisRequest* = object
    kind*: AnalysisKind
    xs*, ys*, zs*: seq[string]          ## akDsep: X _||_ Y | Z
    index*: int                         ## akAdjustment: which minimal set to highlight (1 = first)
    line*: int                          ## source line (0 = not from a file), for error messages

  LegendExtraKind* = enum lxEdge, lxNode, lxNote   ## lxNote: a line of text without a swatch

  LegendExtra* = object                 ## an extra key entry added by an analysis
    kind*: LegendExtraKind
    label*: string
    color*: Option[Color]
    width*: float
    line*: LineStyle
    doubleBorder*: bool

  GraphIR* = object
    title*: string
    direction*: Direction
    layoutMode*: LayoutMode
    themeName*: string
    nodes*: seq[Node]
    edges*: seq[Edge]
    containers*: seq[Container]
    nodeSep*, rankSep*: float           ## 0 = layout default
    wrapWidth*: float                   ## max text width in px before titles wrap (0 = theme default)
    legend*: bool                       ## draw a key for the roles / edge types in use
    legendTitle*: string
    legendLabels*: Table[string, string] ## role / edge-type name (lower case) -> label
    meta*: Table[string, string]        ## free-form per-plugin data
    analyses*: seq[AnalysisRequest]     ## causal analyses to run before layout (see core/causal_apply)
    legendExtras*: seq[LegendExtra]     ## key entries for analysis highlights (filled by the analyses)
    analysisReport*: string             ## text report of the analyses (filled by `applyAnalyses`)
    analysesApplied*: bool
    bounds*: Rect                       ## filled in by the layout driver (content bounds)

const
  defaultPadding* = 14.0

proc defaultShapeFor*(role: NodeRole): NodeShape =
  case role
  of nrLatent: nsOval
  of nrConstant: nsTriangle
  of nrDecision: nsDiamond
  of nrProcess: nsRoundedRect
  of nrAnnotation: nsRoundedRect
  of nrConfounder: nsOval
  else: nsRectangle

proc effectiveShape*(n: Node): NodeShape =
  if n.shapeExplicit: n.shape else: defaultShapeFor(n.role)

proc newNode*(id: string, title = "", role = nrDefault): Node =
  Node(id: id, title: if title.len > 0: title else: id, role: role)

proc isLoop*(e: Edge): bool = e.source == e.target

proc newEdge*(source, target: string, kind = etDirected): Edge =
  ## A plain directed edge from a node to itself becomes a `SelfLoop`; inhibition, undirected and
  ## bidirectional loops keep their meaning (and their markers) and are merely routed as loops.
  result = Edge(source: source, target: target, kind: kind, weight: 1.0, minlen: 1,
                labelPlacement: lpCenter)
  if source == target and kind == etDirected: result.kind = etSelfLoop

proc newContainer*(id: string, title = ""): Container =
  Container(id: id, title: title, padding: defaultPadding)

proc newGraph*(title = ""): GraphIR =
  GraphIR(title: title, direction: dirTB)

proc findNode*(g: GraphIR, id: string): Node =
  for n in g.nodes:
    if n.id == id: return n

proc findContainer*(g: GraphIR, id: string): Container =
  for c in g.containers:
    if c.id == id: return c

proc effectiveRouting*(e: Edge): RoutingMode =
  ## Resolved routing mode, honouring the type-specific defaults.
  if e.isLoop: return rmSelfLoopArc
  if e.routingExplicit: return e.routing
  case e.kind
  of etBidirectional: rmCurvedBezier
  else: rmDagreSpline

proc effectiveMarkers*(e: Edge): tuple[head, tail: Marker] =
  if e.markerExplicit: return (e.headMarker, e.tailMarker)
  case e.kind
  of etDirected, etSelfLoop: (mkArrow, mkNone)
  of etBidirectional: (mkArrow, mkArrow)
  of etUndirected: (mkNone, mkNone)
  of etInhibition: (mkFlatBar, mkNone)

proc validate*(g: GraphIR) =
  ## Raises ValueError for dangling references and duplicate ids.
  var seen = initTable[string, bool]()
  for n in g.nodes:
    if n.id.len == 0: raise newException(ValueError, "node with empty id")
    if n.id in seen: raise newException(ValueError, "duplicate node id '" & n.id & "'")
    seen[n.id] = true
  for c in g.containers:
    if c.id in seen: raise newException(ValueError, "container id '" & c.id & "' clashes with another id")
    seen[c.id] = true
  for n in g.nodes:
    if n.parent.len > 0 and g.findContainer(n.parent).isNil:
      raise newException(ValueError, "node '" & n.id & "' refers to unknown container '" & n.parent & "'")
  for c in g.containers:
    if c.parent.len > 0 and g.findContainer(c.parent).isNil:
      raise newException(ValueError, "container '" & c.id & "' refers to unknown parent '" & c.parent & "'")
  for e in g.edges:
    if g.findNode(e.source).isNil: raise newException(ValueError, "edge refers to unknown node '" & e.source & "'")
    if g.findNode(e.target).isNil: raise newException(ValueError, "edge refers to unknown node '" & e.target & "'")

proc fixMarkers*(e: Edge) =
  ## Called before overriding one end: freezes the kind's default markers so the other end keeps them.
  if not e.markerExplicit:
    let m = e.effectiveMarkers
    e.headMarker = m.head; e.tailMarker = m.tail
    e.markerExplicit = true
