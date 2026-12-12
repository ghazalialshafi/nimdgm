# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Layout & routing driver.
##   1. size every node (text metrics), 2. strip edges that must not influence ranking (self-loops and
##   covariance-style bidirectional edges), 3. run dagre_nim (ranks, ordering, clusters, spline waypoints),
##   4. apply pinned positions, 5. route everything dagre does not route: curved covariance arcs,
##   self-loop teardrops and orthogonal elbows, 6. place labels and compute container boxes + bounds.
import std/[tables, math, options, algorithm, strutils]
import geometry, ir, themes, shapes, dagre_bridge, richtext

const
  HeaderH* = 22.0           ## container title band
  LabelSizeK = 0.86         ## edge-label font size relative to the theme size

type
  LayoutError* = object of CatchableError

proc edgeLabelSize*(e: Edge, th: Theme): (float, float) =
  if e.label.len == 0: return (0.0, 0.0)
  let sz = th.fontSize * LabelSizeK
  (textW(e.label, sz) + 10, richHeight(e.label, sz) + 4)

func rankAxisIsY(d: Direction): bool = d in {dirTB, dirBT}

func containerDepth(g: GraphIR, id: string): int =
  var cur = id
  while cur.len > 0:
    inc result
    let c = g.findContainer(cur)
    if c.isNil: break
    cur = c.parent

proc stripsFromDagre(e: Edge): bool =
  ## Edges that are routed by the custom router and must not distort rank assignment.
  e.isLoop or (e.kind == etBidirectional and e.effectiveRouting != rmDagreSpline)

proc runLayout(g: GraphIR, labelSizes: seq[(float, float)]): BridgeResult =
  var req = BridgeRequest(rankdir: case g.direction
    of dirTB: "TB"
    of dirBT: "BT"
    of dirLR: "LR"
    of dirRL: "RL")
  var maxDepth = 0
  var maxPad = 0.0
  for c in g.containers:
    maxDepth = max(maxDepth, g.containerDepth(c.id))
    maxPad = max(maxPad, c.padding)
  # containers are drawn outside dagre's cluster box (padding + header): leave room between neighbours
  # (dagre already adds one separation per nesting level at a cluster border, so this need not grow with depth)
  let room = if maxDepth > 0: maxPad + HeaderH + 14 else: 0.0
  req.nodesep = max(if g.nodeSep > 0: g.nodeSep else: 44.0, 2 * maxPad + 14)
  req.ranksep = max(if g.rankSep > 0: g.rankSep else: 56.0, room)
  # edges routed past a container keep this clearance from its border; containers are drawn padding wider
  req.edgesep = if maxDepth > 0: max(14.0, maxPad + 10) else: 14.0
  for c in g.containers:
    var bc = BridgeContainer(id: c.id, parent: c.parent, padding: c.padding, header: HeaderH)
    if c.direction.isSome:
      bc.rankdir = case c.direction.get
        of dirTB: "TB"
        of dirBT: "BT"
        of dirLR: "LR"
        of dirRL: "RL"
    req.containers.add bc
  for n in g.nodes:
    req.nodes.add BridgeNode(id: n.id, w: n.box.w, h: n.box.h, parent: n.parent)
    if n.tier.isSome: req.tiers.add (n.id, n.tier.get)
  for i, e in g.edges:
    if e.stripsFromDagre: continue
    let (lw, lh) = labelSizes[i]
    let central = e.label.len > 0 and e.labelPlacement == lpCenter and e.effectiveRouting == rmDagreSpline
    req.edges.add BridgeEdge(name: e.id, source: e.source, target: e.target,
                             minlen: max(0, e.minlen), weight: max(0.01, e.weight),
                             labelW: (if central: lw else: 0.0), labelH: (if central: lh else: 0.0))
  runDagre(req)

# ---- custom routers ---------------------------------------------------------------------------------

proc clipPath(g: GraphIR, e: Edge, pts: seq[Pt]): seq[Pt] =
  ## Re-clip the end points of a waypoint list to the true shape outlines.
  result = pts
  if result.len < 2: return
  let a = g.findNode(e.source); let b = g.findNode(e.target)
  result[0] = boundaryPoint(a, result[1])
  result[^1] = boundaryPoint(b, result[^2])

proc spreadParallel(g: GraphIR, e: Edge, pts: seq[Pt], groups: Table[(string, string), seq[Edge]]): seq[Pt] =
  ## Edges that share the same two nodes would be drawn on top of each other: fan them out sideways.
  let key = if e.source < e.target: (e.source, e.target) else: (e.target, e.source)
  let grp = groups.getOrDefault(key)
  result = pts
  if grp.len < 2: return
  let idx = grp.find(e)
  let ca = g.findNode(key[0]).box.center
  let cb = g.findNode(key[1]).box.center
  let nrm = norm(perp(cb - ca))                       # same side for every member, whatever its direction
  let off = (float(idx) - float(grp.len - 1) / 2) * 22.0
  if result.len == 2: result.insert(lerp(result[0], result[1], 0.5), 1)
  for i in 1 ..< result.high: result[i] = result[i] + nrm * off

proc mirrorToDeclarationOrder(g: GraphIR, dr: var BridgeResult) =
  ## dagre breaks ties between mirror-image layouts arbitrarily. Mirroring changes neither crossings nor
  ## geometry, so flip the cross axis whenever that puts nodes of each rank closer to their declared order.
  let vertical = rankAxisIsY(g.direction)             # rank axis is y -> the cross axis is x
  proc cross(p: Pt): float = (if vertical: p.x else: p.y)
  var byRank = initTable[int, seq[(float, int)]]()    # rank key (rounded rank-axis coordinate) -> (cross, declared index)
  for i, n in g.nodes:
    let c = dr.nodePos[n.id]
    let key = int(round((if vertical: c.y else: c.x) / 4))
    byRank.mgetOrPut(key, @[]).add (cross(c), i)
  var inverted, ordered = 0
  for _, row in byRank:
    for a in 0 ..< row.len:
      for b in a + 1 ..< row.len:
        if row[a][0] == row[b][0]: continue
        let sameOrder = (row[a][0] < row[b][0]) == (row[a][1] < row[b][1])
        if sameOrder: inc ordered else: inc inverted
  if inverted <= ordered: return
  var lo = Inf; var hi = -Inf
  for n in g.nodes:
    let c = dr.nodePos[n.id]
    lo = min(lo, cross(c) - (if vertical: n.box.w else: n.box.h) / 2)
    hi = max(hi, cross(c) + (if vertical: n.box.w else: n.box.h) / 2)
  let axis = lo + hi
  proc flip(p: Pt): Pt = (if vertical: pt(axis - p.x, p.y) else: pt(p.x, axis - p.y))
  for id, c in dr.nodePos.mpairs: c = flip(c)
  for _, er in dr.edges.mpairs:
    for p in er.points.mitems: p = flip(p)
    er.labelPos = flip(er.labelPos)

proc reorderInterchangeableSiblings(g: GraphIR, dr: var BridgeResult) =
  ## Nodes of one rank and container with IDENTICAL neighbour sets (e.g. the indicators of one factor) are interchangeable:
  ## swapping them changes neither crossings nor spacing. dagre orders them arbitrarily (often reversed), so give them their
  ## positions in declared order and move their edge routes along with them.
  let vertical = rankAxisIsY(g.direction)
  proc cross(p: Pt): float = (if vertical: p.x else: p.y)
  var nb = initTable[string, seq[string]]()                  # node -> sorted neighbour keys ("<id" parent, ">id" child, "~id" other)
  var inc = initTable[string, seq[Edge]]()
  for e in g.edges:
    if e.source == e.target: continue
    let (ks, kt) = if e.kind in {etDirected, etInhibition}: (">" & e.target, "<" & e.source) else: ("~" & e.target, "~" & e.source)
    nb.mgetOrPut(e.source, @[]).add ks
    nb.mgetOrPut(e.target, @[]).add kt
    inc.mgetOrPut(e.source, @[]).add e
    inc.mgetOrPut(e.target, @[]).add e
  var classes = initTable[string, seq[int]]()
  for i, n in g.nodes:
    if n.fixed.isSome: continue
    var keys = nb.getOrDefault(n.id)
    keys.sort()
    let c = dr.nodePos[n.id]
    let rk = int(round((if vertical: c.y else: c.x) / 4))
    classes.mgetOrPut($rk & "|" & n.parent & "|" & keys.join(","), @[]).add i
  for _, members in classes:
    if members.len < 2: continue
    var pos: seq[(float, int)]                                  # (cross coordinate, node index)
    for i in members: pos.add (cross(dr.nodePos[g.nodes[i].id]), i)
    pos.sort(proc(a, b: (float, int)): int = cmp(a[0], b[0]))
    var want = members                                          # declared order = ascending index
    want.sort()
    var moved = false
    for k in 0 ..< pos.len:
      if pos[k][1] != want[k]: moved = true
    if not moved: continue
    # node want[k] takes the place currently held by pos[k]
    var newPos = initTable[string, Pt]()
    var edgeSrc = initTable[string, BridgeEdgeResult]()          # edge id -> route data it must adopt
    for k in 0 ..< pos.len:
      let u = g.nodes[want[k]]
      let v = g.nodes[pos[k][1]]
      newPos[u.id] = dr.nodePos[v.id]
      var eu = inc.getOrDefault(u.id)
      var ev = inc.getOrDefault(v.id)
      proc key(e: Edge, me: string): string =
        let other = if e.source == me: e.target else: e.source
        other & (if e.source == me: ">" else: "<") & e.id
      eu.sort(proc(a, b: Edge): int = cmp(key(a, u.id), key(b, u.id)))
      ev.sort(proc(a, b: Edge): int = cmp(key(a, v.id), key(b, v.id)))
      if eu.len != ev.len: continue
      for j in 0 ..< eu.len: edgeSrc[eu[j].id] = dr.edges[ev[j].id]
    for id, p in newPos: dr.nodePos[id] = p
    for id, r in edgeSrc: dr.edges[id] = r

type SpatialGrid = object
  ## Uniform hash grid: items are registered in every cell their box touches, queries visit only the cells a box touches.
  cell: float
  cells: Table[int64, seq[int32]]

proc cellKey(cx, cy: int): int64 = int64(cx + (1 shl 20)) * 4194304'i64 + int64(cy + (1 shl 20))

proc initGrid(cell: float): SpatialGrid = SpatialGrid(cell: cell, cells: initTable[int64, seq[int32]]())

proc insertBox(gr: var SpatialGrid, r: Rect, id: int) =
  let x0 = int(floor(r.x / gr.cell)); let x1 = int(floor(r.right / gr.cell))
  let y0 = int(floor(r.y / gr.cell)); let y1 = int(floor(r.bottom / gr.cell))
  for cx in x0 .. x1:
    for cy in y0 .. y1:
      gr.cells.mgetOrPut(cellKey(cx, cy), @[]).add int32(id)

iterator candidates(gr: SpatialGrid, r: Rect): int32 =
  let x0 = int(floor(r.x / gr.cell)); let x1 = int(floor(r.right / gr.cell))
  let y0 = int(floor(r.y / gr.cell)); let y1 = int(floor(r.bottom / gr.cell))
  for cx in x0 .. x1:
    for cy in y0 .. y1:
      let k = cellKey(cx, cy)
      if k in gr.cells:
        for id in gr.cells[k]: yield id

type FlatGrid = object
  ## Immutable uniform grid in compressed-row form (offsets + one id array): a few bytes per entry, no per-cell allocation.
  cell, x0, y0: float
  nx, ny: int
  start: seq[int32]
  ids: seq[int32]

proc buildFlatGrid(boxes: seq[Rect], cell0: float): FlatGrid =
  var x0, y0 = 1e300
  var x1, y1 = -1e300
  for b in boxes:
    x0 = min(x0, b.x); y0 = min(y0, b.y); x1 = max(x1, b.right); y1 = max(y1, b.bottom)
  if boxes.len == 0:
    x0 = 0; y0 = 0; x1 = 1; y1 = 1
  var cell = cell0
  while ((x1 - x0) / cell + 2) * ((y1 - y0) / cell + 2) > 8e6: cell *= 2      # bound the table for absurdly large extents
  result.cell = cell; result.x0 = x0; result.y0 = y0
  result.nx = int((x1 - x0) / cell) + 2
  result.ny = int((y1 - y0) / cell) + 2
  result.start = newSeq[int32](result.nx * result.ny + 1)
  template eachCell(b: Rect, body: untyped) =
    let cx0 = int(floor((b.x - x0) / cell))
    let cx1 = int(floor((b.right - x0) / cell))
    let cy0 = int(floor((b.y - y0) / cell))
    let cy1 = int(floor((b.bottom - y0) / cell))
    for cx {.inject.} in cx0 .. cx1:
      for cy {.inject.} in cy0 .. cy1:
        body
  for b in boxes:
    eachCell(b): inc result.start[cy * result.nx + cx + 1]
  for i in 1 ..< result.start.len: result.start[i] += result.start[i - 1]
  result.ids = newSeq[int32](result.start[^1])
  var fill = newSeq[int32](result.nx * result.ny)
  for id, b in boxes:
    eachCell(b):
      let c = cy * result.nx + cx
      result.ids[result.start[c] + fill[c]] = int32(id)
      inc fill[c]

iterator candidates(fg: FlatGrid, r: Rect): int32 =
  let cx0 = max(0, int(floor((r.x - fg.x0) / fg.cell)))
  let cx1 = min(fg.nx - 1, int(floor((r.right - fg.x0) / fg.cell)))
  let cy0 = max(0, int(floor((r.y - fg.y0) / fg.cell)))
  let cy1 = min(fg.ny - 1, int(floor((r.bottom - fg.y0) / fg.cell)))
  for cx in cx0 .. cx1:
    for cy in cy0 .. cy1:
      let c = cy * fg.nx + cx
      for k in fg.start[c] ..< fg.start[c + 1]: yield fg.ids[k]

type
  RouteCtx = ref object
    ## Spatial indexes for arc routing. `pts` holds the 13 sample points of every cubic of every edge routed SO FAR
    ## (an arc only avoids edges that already exist, so the index grows as edges are routed).
    nodeGrid: SpatialGrid
    nodes: seq[Node]
    nodeBoxes: seq[Rect]
    ptGrid: SpatialGrid
    pts: seq[Pt]
    added: seq[bool]
    nodeStamp: seq[int32]               # per-query de-duplication of grid candidates
    queryId: int32

var arcCtx: RouteCtx                       # set by layoutGraph for the duration of the routing stage

proc newRouteCtx(g: GraphIR): RouteCtx =
  result = RouteCtx(nodeGrid: initGrid(48.0), ptGrid: initGrid(16.0), added: newSeq[bool](g.edges.len),
                    nodeStamp: newSeq[int32](g.nodes.len))
  for i, n in g.nodes:
    let bx = n.box.inflate(6)
    result.nodes.add n; result.nodeBoxes.add bx
    result.nodeGrid.insertBox(bx, i)

proc sync(ctx: RouteCtx, g: GraphIR) =
  ## index the paths of edges routed since the last call
  for i, o in g.edges:
    if ctx.added[i] or o.path.len == 0: continue
    ctx.added[i] = true
    for c in o.path:
      for k in 0 .. 12:
        let q = c.at(k / 12)
        ctx.pts.add q
        ctx.ptGrid.insertBox(rect(q.x, q.y, 0, 0), ctx.pts.high)

proc routeArc(g: GraphIR, e: Edge, a, b: Node, centroid: Pt, pairIndex: int, gentleSide = 0): Path =
  ## Cubic arc between two nodes that bows away from the diagram centre and clears every other node.
  let ca = a.box.center; let cb = b.box.center
  let chord = cb - ca
  let L = max(chord.len, 1.0)
  let u = chord * (1.0 / L)
  var n1 = norm(perp(u))
  # preferred side: away from the centroid; tie-break towards the top/left so output is deterministic
  let mid = lerp(ca, cb, 0.5)
  let s1 = dot(n1, mid - centroid)
  var pref = n1
  if abs(s1) < 1.0:
    if n1.y > 1e-9 or (abs(n1.y) <= 1e-9 and n1.x > 0): pref = n1 * -1.0
  elif s1 < 0: pref = n1 * -1.0
  if gentleSide != 0: pref = n1 * float(gentleSide)       # fixed side: the two directions of a pair mirror each other
  var best: Path
  var bestCost = Inf
  # sample points of every edge routed so far: an arc should not run alongside another edge
  let fast = arcCtx != nil and e.path.len == 0         # (the index never contains `e` itself)
  var others: seq[Pt]
  if fast: arcCtx.sync(g)
  else:
    for o in g.edges:
      if o == e: continue
      for c in o.path:
        for i in 0 .. 12: others.add c.at(i / 12)
  for side in 0 .. (if gentleSide != 0: 0 else: 1):
    let nrm = if side == 0: pref else: pref * -1.0
    for step in 0 .. 5:
      # leave/arrive at an angle towards the partner, so parallel arcs and straight edges do not share anchors;
      # later attempts are boxier (steeper sides) so they pass over nodes sitting between the endpoints
      var dirA, dirB: Pt
      var s: float
      var p0, p3: Pt
      if gentleSide != 0:
        # a gentle pair leaves close to the chord with a slight tilt; collisions raise the tilt step by step
        let phi = (22.0 + 9.0 * float(step)) * PI / 180.0
        dirA = u * cos(phi) + nrm * sin(phi)
        dirB = u * (-cos(phi)) + nrm * sin(phi)
        p0 = boundaryPoint(a, ca + dirA * 1000)
        p3 = boundaryPoint(b, cb + dirB * 1000)
        s = dist(p0, p3) * (0.34 + 0.12 * float(step))
        if e.bulge > 0: s = e.bulge * 1.6
      else:
        # leave/arrive at an angle towards the partner, so parallel arcs and straight edges do not share anchors;
        # later attempts are boxier (steeper sides) so they pass over nodes sitting between the endpoints
        let th = max(7.0, 34.0 + 14.0 * float(pairIndex) - 5.5 * float(step)) * PI / 180.0
        dirA = nrm * cos(th) + u * sin(th)
        dirB = nrm * cos(th) - u * sin(th)
        p0 = boundaryPoint(a, ca + dirA * 1000)
        p3 = boundaryPoint(b, cb + dirB * 1000)
        # arc height is measured from the actual anchors on the outlines, not from the node centres,
        # so a wide node next to a small one does not force an enormous bulge
        let span = dist(p0, p3)
        let base = if e.bulge > 0: e.bulge else: clamp(0.34 * span, 30.0, 110.0)
        let peak = (base + float(pairIndex) * 24.0) * (1.0 + 0.6 * float(step))
        s = peak * 1.25
      let curve = @[cubic(p0, p0 + dirA * s, p3 + dirB * s, p3)]
      var hits = 0
      var near = 0
      if fast:
        # a node can only be hit if its box meets the bounding box of the curve's control points (convex hull property)
        let cv = curve[0]
        var x0 = min(min(cv.p0.x, cv.p1.x), min(cv.p2.x, cv.p3.x)) - 1e-6
        var x1 = max(max(cv.p0.x, cv.p1.x), max(cv.p2.x, cv.p3.x)) + 1e-6
        var y0 = min(min(cv.p0.y, cv.p1.y), min(cv.p2.y, cv.p3.y)) - 1e-6
        var y1 = max(max(cv.p0.y, cv.p1.y), max(cv.p2.y, cv.p3.y)) + 1e-6
        inc arcCtx.queryId
        for ni in arcCtx.nodeGrid.candidates(Rect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)):
          if arcCtx.nodeStamp[ni] == arcCtx.queryId: continue       # a node spanning several cells is offered once per cell
          arcCtx.nodeStamp[ni] = arcCtx.queryId
          let o = arcCtx.nodes[ni]
          if o == a or o == b: continue
          if curve.pathHitsRect(arcCtx.nodeBoxes[ni]): inc hits
      else:
        for o in g.nodes:
          if o == a or o == b: continue
          if curve.pathHitsRect(o.box.inflate(6)): inc hits
      for i in 1 ..< 24:
        let q = curve[0].at(i / 24)
        if fast:
          for pi in arcCtx.ptGrid.candidates(Rect(x: q.x - 8, y: q.y - 8, w: 16, h: 16)):
            let o = arcCtx.pts[pi]
            if abs(o.x - q.x) < 7 and abs(o.y - q.y) < 7:
              inc near
              break
        else:
          for o in others:
            if abs(o.x - q.x) < 7 and abs(o.y - q.y) < 7:
              inc near
              break
      # nodes in the way are far worse than a shared corridor; then prefer the natural side and small bulges
      let cost = float(hits) * 1000 + float(near) * 8 + float(step) * 3 + float(side) * 6
      if cost < bestCost:
        bestCost = cost; best = curve
      if cost < 1: return curve
  best

proc loadOn(side: Side): Pt =
  case side
  of sideTop: pt(0, -1)
  of sideBottom: pt(0, 1)
  of sideLeft: pt(-1, 0)
  of sideRight: pt(1, 0)
  of sideAuto: pt(0, 0)

proc routeLoop(g: GraphIR, e: Edge, v: Node, dir: Direction, used: var Table[string, seq[Side]]): Path =
  ## Teardrop on the outer perimeter, on the side least used by the node's other edges.
  var sides = @[sideTop, sideRight, sideBottom, sideLeft]
  # tie-break order: free sides first (right/left for vertical flow, top/bottom for horizontal flow)
  if rankAxisIsY(dir): sides = @[sideRight, sideLeft, sideTop, sideBottom]
  else: sides = @[sideTop, sideBottom, sideRight, sideLeft]
  var chosen = e.loopSide
  if chosen == sideAuto:
    var bestScore = Inf
    for i, s in sides:
      let nrm = loadOn(s)
      var load = 0.0
      for o in g.edges:
        if o == e or o.path.len == 0: continue
        if o.source == v.id and not o.isLoop:
          load += max(0.0, dot(nrm, norm(o.path[0].p1 - o.path[0].p0)))
        if o.target == v.id and not o.isLoop:
          load += max(0.0, dot(nrm, norm(o.path[^1].p2 - o.path[^1].p3)))
      if v.start:                       # the start arrow occupies the side the layout flows from
        let sv = case dir
          of dirLR: pt(-1, 0)
          of dirRL: pt(1, 0)
          of dirTB: pt(0, -1)
          of dirBT: pt(0, 1)
        load += 3.0 * max(0.0, dot(nrm, sv))
      # neighbours without a route yet (should not happen) still repel
      for u in used.getOrDefault(v.id): (if u == s: load += 0.8)
      let score = load + float(i) * 0.01
      if score < bestScore: bestScore = score; chosen = s
  used.mgetOrPut(v.id, @[]).add chosen
  let nrm = loadOn(chosen)
  let tan = perp(nrm)
  let c = v.box.center
  let he = halfExtent(v.box, nrm)
  let span = abs(tan.x) * v.box.w + abs(tan.y) * v.box.h
  let sp = clamp(span * 0.2, 7.0, 16.0)
  var nth = 0
  for u in used[v.id]: (if u == chosen: inc nth)            # stacked loops on the same side grow outward
  let lh = 28.0 + 12.0 * float(nth - 1)
  let a0 = boundaryPoint(v, c + nrm * he - tan * sp)
  let a1 = boundaryPoint(v, c + nrm * he + tan * sp)
  @[cubic(a0, a0 + nrm * (lh * 1.35) - tan * (sp * 2.3), a1 + nrm * (lh * 1.35) + tan * (sp * 2.3), a1)]

proc routeOrthogonal(a, b: Node, dir: Direction): Path =
  let ca = a.box.center; let cb = b.box.center
  let d = cb - ca
  var pts: seq[Pt]
  let vertical = if rankAxisIsY(dir): abs(d.y) >= abs(d.x) * 0.25 else: abs(d.y) > abs(d.x) * 4
  if vertical:
    let sy = if d.y >= 0: a.box.bottom else: a.box.y
    let ty = if d.y >= 0: b.box.y else: b.box.bottom
    if abs(d.x) < 2: pts = @[pt(ca.x, sy), pt(cb.x, ty)]
    else:
      let my = (sy + ty) / 2
      pts = @[pt(ca.x, sy), pt(ca.x, my), pt(cb.x, my), pt(cb.x, ty)]
  else:
    let sx = if d.x >= 0: a.box.right else: a.box.x
    let tx = if d.x >= 0: b.box.x else: b.box.right
    if abs(d.y) < 2: pts = @[pt(sx, ca.y), pt(tx, cb.y)]
    else:
      let mx = (sx + tx) / 2
      pts = @[pt(sx, ca.y), pt(mx, ca.y), pt(mx, cb.y), pt(tx, cb.y)]
  roundedPolyline(pts, 9)

proc inContainer(g: GraphIR, nodeId, containerId: string): bool =
  var cur = g.findNode(nodeId).parent
  while cur.len > 0:
    if cur == containerId: return true
    let c = g.findContainer(cur)
    cur = if c.isNil: "" else: c.parent
  false

proc placeContainers(g: var GraphIR) =
  ## Container box = members (nodes, child containers, and edges lying wholly inside) + padding,
  ## plus a header band on top. Membership is computed once from the parent chains (not per container).
  var order: seq[Container]
  for c in g.containers: order.add c
  var depth = initTable[string, int]()
  for c in order: depth[c.id] = g.containerDepth(c.id)
  order.sort(proc(x, y: Container): int = cmp(depth[y.id], depth[x.id]))   # deepest first
  var parentOf = initTable[string, string]()                 # container id -> parent container id ("" = top)
  for c in g.containers: parentOf[c.id] = c.parent
  var chain = initTable[string, seq[string]]()                # node id -> ids of all containers around it, innermost first
  var allNodes = initTable[string, seq[int]]()                # container id -> its direct and nested member nodes
  var direct = initTable[string, seq[int]]()                  # container id -> nodes whose parent it is
  var childBoxes = initTable[string, seq[Container]]()
  for c in g.containers:
    if c.parent.len > 0: childBoxes.mgetOrPut(c.parent, @[]).add c
  for i, n in g.nodes:
    var cur = n.parent
    var ch: seq[string]
    if cur.len > 0: direct.mgetOrPut(cur, @[]).add i
    while cur.len > 0:
      ch.add cur
      allNodes.mgetOrPut(cur, @[]).add i
      cur = parentOf.getOrDefault(cur)
    chain[n.id] = ch
  var edgesOf = initTable[string, seq[int]]()                 # container id -> edges with BOTH ends inside
  for ei, e in g.edges:
    if e.path.len == 0: continue
    let cs = chain.getOrDefault(e.source)
    let ct = chain.getOrDefault(e.target)
    for c in cs:
      if c in ct: edgesOf.mgetOrPut(c, @[]).add ei
  for c in order:
    var have = false
    var r: Rect
    proc grow(b: Rect) =
      if have: r = union(r, b) else: (r = b; have = true)
    for i in direct.getOrDefault(c.id): grow(g.nodes[i].box)
    for o in childBoxes.getOrDefault(c.id):
      if o.placed: grow(o.box)
    for i in allNodes.getOrDefault(c.id): grow(g.nodes[i].box)
    for ei in edgesOf.getOrDefault(c.id):
      let e = g.edges[ei]
      grow(e.path.pathBounds)
      if e.hasLabelBox: grow(e.labelBox)
    if not have: r = rect(0, 0, 80, 40)
    var box = r.inflate(c.padding)
    box.y -= HeaderH; box.h += HeaderH
    c.box = box
    c.placed = true

func overlaps(a, b: Rect): bool =
  a.x < b.right and b.x < a.right and a.y < b.bottom and b.y < a.bottom

proc labelAnchor(e: Edge): tuple[pos, dir: Pt] =
  let frac = case e.labelPlacement
    of lpNearSource: 0.2
    of lpNearTarget: 0.8
    else: 0.5
  e.path.pathPointAt(frac)

proc placeEdgeLabels(g: var GraphIR, labelSizes: seq[(float, float)], centroid: Pt, allSideways: bool) =
  ## Labels sit on their edge, but slide along it (and beside it) to avoid nodes and other labels.
  ## Collision tests use spatial hash grids (nodes, placed labels, sample points of every edge), so the cost per candidate
  ## depends on what is NEARBY, not on the size of the diagram; the predicates are exactly the original ones.
  var taken: seq[Rect]
  const CellSize = 48.0
  let nodeList = g.nodes
  let edgeList = g.edges
  var nodeGrid = initGrid(CellSize)
  for i, n in nodeList: nodeGrid.insertBox(n.box.inflate(2), i)
  var labelGrid = initGrid(CellSize)
  # every edge curve is cut into pieces of at most 24 samples; a piece is registered under the bounding box of its samples
  type Piece = object
    owner, curve, k0, k1, steps: int32
  var pieces: seq[Piece]
  var pieceBoxes: seq[Rect]
  for ei, o in g.edges:
    for ci, c in o.path:
      let steps = max(14, int(c.approxLen / 4))        # dense enough that a thin line cannot slip between samples
      var k = 0
      while k <= steps:
        let k1 = min(steps, k + 23)
        var x0, y0 = 1e300
        var x1, y1 = -1e300
        for j in k .. k1:
          let q = c.at(j / steps)
          x0 = min(x0, q.x); x1 = max(x1, q.x); y0 = min(y0, q.y); y1 = max(y1, q.y)
        pieces.add Piece(owner: int32(ei), curve: int32(ci), k0: int32(k), k1: int32(k1), steps: int32(steps))
        pieceBoxes.add Rect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
        k = k1 + 1
  let pieceGrid = buildFlatGrid(pieceBoxes, CellSize)
  when defined(layoutProf):
    stderr.writeLine "  label index: ", pieces.len, " pieces, ", pieceGrid.ids.len, " grid entries, ", pieceGrid.nx, " x ", pieceGrid.ny, " cells of ", pieceGrid.cell, " px"
  pieceBoxes = @[]
  var stamp = newSeq[int32](pieces.len)
  var queryId = 0'i32
  proc isFreeFast(r: Rect, ownIdx: int): bool =
    for ni in nodeGrid.candidates(r.inflate(2)):
      if overlaps(nodeList[ni].box.inflate(1), r): return false
    for ti in labelGrid.candidates(r.inflate(3)):
      if overlaps(taken[ti].inflate(2), r): return false
    let rr = r.inflate(1.5)
    inc queryId
    for pi in pieceGrid.candidates(rr):              # a label should not sit on somebody else's line
      if stamp[pi] == queryId: continue
      stamp[pi] = queryId
      let pc = pieces[pi]
      if pc.owner == int32(ownIdx): continue
      let cv = edgeList[pc.owner].path[pc.curve]
      for j in pc.k0 .. pc.k1:
        if rr.contains(cv.at(j / pc.steps)): return false
    true
  proc isFreeSlow(r: Rect, ownIdx: int): bool =
    for n in nodeList:
      if overlaps(n.box.inflate(1), r): return false
    for t in taken:
      if overlaps(t.inflate(2), r): return false
    for ei, o in edgeList:
      if ei == ownIdx: continue
      for c in o.path:
        let steps = max(14, int(c.approxLen / 4))
        for k in 0 .. steps:
          if r.inflate(1.5).contains(c.at(k / steps)): return false
    true
  proc isFree(r: Rect, ownIdx: int): bool =
    let f = isFreeFast(r, ownIdx)
    when defined(labelCheck):                         # development self-check: compare with the brute-force predicate
      let sl = isFreeSlow(r, ownIdx)
      if f != sl: stderr.writeLine "LABEL CHECK MISMATCH fast=", f, " slow=", sl, " rect=", r, " own=", ownIdx
    f
  proc addTaken(r: Rect) =
    taken.add r
    labelGrid.insertBox(r.inflate(2), taken.high)
  for i, e in g.edges:
    if e.label.len == 0 or e.path.len == 0: continue
    let (lw, lh) = labelSizes[i]
    if e.labelPlacement == lpOffset:
      let (p, _) = e.path.pathPointAt(0.5)
      let c = p + e.labelOffset
      e.labelBox = rect(c.x, c.y, lw, lh); e.hasLabelBox = true
      addTaken(e.labelBox)
      continue
    var f0 = case e.labelPlacement
      of lpNearSource: 0.2
      of lpNearTarget: 0.8
      else: 0.5
    if e.hasLabelBox and e.labelPlacement == lpCenter:
      f0 = e.path.nearestFrac(e.labelBox.center)       # dagre's label point, snapped onto the smoothed path
    let forcedSide = e.loopSide != sideAuto and not e.isLoop      # `side=` names the screen side of the edge the label goes on
    let sideways = allSideways or forcedSide or e.labelPlacement in {lpNearSource, lpNearTarget} or e.isLoop
    var chosen = rect(0, 0, 0, 0)
    var found = false
    # preference order: on the line, then slide along it, then step off to either side of it
    for lane in [0.0, 1.0, -1.0, 2.0, -2.0]:
      for k in 0 .. 10:
        let delta = (if k mod 2 == 1: 1.0 else: -1.0) * float((k + 1) div 2) * 0.07
        let f = clamp(f0 + delta, 0.1, 0.9)
        let (p, d) = e.path.pathPointAt(f)
        let nrm = perp(d)
        var c = p
        if sideways:
          # nudge off the line so the label box does not hide the path
          let off = abs(nrm.x) * lw / 2 + abs(nrm.y) * lh / 2 + 3
          let want = if forcedSide: loadOn(e.loopSide) else: c - centroid
          c = c + (if dot(nrm, want) >= 0: nrm else: nrm * -1.0) * off
        if lane != 0.0:
          c = c + nrm * (lane * (abs(nrm.x) * lw / 2 + abs(nrm.y) * lh / 2 + 4))
        let box = rect(c.x, c.y, lw, lh)
        if lane == 0.0 and k == 0: chosen = box
        if isFree(box, i):
          chosen = box; found = true
          break
      if found: break
    e.labelBox = chosen; e.hasLabelBox = true
    addTaken(chosen)


proc finishLayout(g: var GraphIR) =
  ## Containers around their members, then the content bounds.
  g.placeContainers()
  # 5) bounds
  var have = false
  var bb: Rect
  proc grow(r: Rect) =
    if have: bb = union(bb, r) else: (bb = r; have = true)
  for n in g.nodes:
    grow(n.box.inflate(4))
    if n.start: grow(startArrow(n, g.direction).pathBounds.inflate(6))
  for c in g.containers: grow(c.box)
  for e in g.edges:
    if e.path.len > 0: grow(e.path.pathBounds.inflate(8))
    if e.hasLabelBox: grow(e.labelBox)
  g.bounds = bb


# ---- grid layout (commutative diagrams) --------------------------------------------------------------

const GridArrowGap = 5.0       ## arrows stop this far from plain-text objects instead of touching them

proc gridCoord(v: float, centres: seq[float], minIdx: int): float =
  ## Position for a (possibly fractional) cell index; fractions interpolate between neighbouring cell centres.
  let lo = floor(v)
  let t = v - lo
  let i = int(lo) - minIdx
  let at = proc(k: int): float =
    if k < 0: centres[0] + float(k) * (if centres.len > 1: centres[1] - centres[0] else: 100.0)
    elif k >= centres.len:
      let pitch = if centres.len > 1: centres[^1] - centres[^2] else: 100.0
      centres[^1] + float(k - centres.high) * pitch
    else: centres[k]
  if t < 1e-9: at(i) else: at(i) + (at(i + 1) - at(i)) * t

proc routeGridEdge(g: GraphIR, e: Edge): Path =
  let a = g.findNode(e.source); let b = g.findNode(e.target)
  let ca = a.box.center; let cb = b.box.center
  let ga = if a.effectiveShape == nsNone: GridArrowGap else: 0.0
  let gb = if b.effectiveShape == nsNone: GridArrowGap else: 0.0
  if abs(e.bend) < 0.5:
    let u = norm(cb - ca)
    return @[lineCubic(boundaryPoint(a, cb) + u * ga, boundaryPoint(b, ca) - u * gb)]
  # bent arrow: a cubic bulging to the left (bend > 0) or right (bend < 0) of the direction of travel
  let u = norm(cb - ca)
  let n = if e.bend > 0: perp(u) * -1.0 else: perp(u)
  let h = abs(e.bend)
  let c1 = lerp(ca, cb, 1.0 / 3) + n * (h * 1.33)
  let c2 = lerp(ca, cb, 2.0 / 3) + n * (h * 1.33)
  let p0 = boundaryPoint(a, c1) + norm(c1 - ca) * ga
  let p3 = boundaryPoint(b, c2) + norm(c2 - cb) * gb
  @[cubic(p0, c1, c2, p3)]

proc layoutGridMode(g: var GraphIR, labelSizes: seq[(float, float)]) =
  var missing: seq[string]
  for n in g.nodes:
    if n.cell.isNone: missing.add n.id
  if missing.len > 0:
    raise newException(LayoutError, "grid layout: every node needs cell=col,row (missing: " & missing.join(", ") & ")")
  var minC, maxC, minR, maxR = 0
  var first = true
  var colW, rowH = initTable[int, float]()
  for n in g.nodes:
    let (c, r) = n.cell.get
    let c0 = int(floor(c)); let c1 = int(ceil(c)); let r0 = int(floor(r)); let r1 = int(ceil(r))
    if first: minC = c0; maxC = c1; minR = r0; maxR = r1; first = false
    minC = min(minC, c0); maxC = max(maxC, c1); minR = min(minR, r0); maxR = max(maxR, r1)
    if c == floor(c): colW[int(c)] = max(colW.getOrDefault(int(c)), n.box.w)
    if r == floor(r): rowH[int(r)] = max(rowH.getOrDefault(int(r)), n.box.h)
  let gapX = if g.nodeSep > 0: g.nodeSep else: 90.0
  let gapY = if g.rankSep > 0: g.rankSep else: 80.0
  var cx, cy: seq[float]
  var edge = 0.0
  for c in minC .. maxC:
    let w = colW.getOrDefault(c)
    cx.add edge + w / 2; edge += w + gapX
  edge = 0.0
  for r in minR .. maxR:
    let h = rowH.getOrDefault(r)
    cy.add edge + h / 2; edge += h + gapY
  for n in g.nodes:
    let (c, r) = n.cell.get
    n.box = rect(gridCoord(c, cx, minC), gridCoord(r, cy, minR), n.box.w, n.box.h)
    n.placed = true
  for e in g.edges:
    if not e.isLoop: e.path = routeGridEdge(g, e)
  var centroid = pt(0, 0)
  for n in g.nodes: centroid = centroid + n.box.center
  centroid = centroid * (1.0 / float(g.nodes.len))
  var used = initTable[string, seq[Side]]()
  for e in g.edges:
    if e.isLoop: e.path = routeLoop(g, e, g.findNode(e.source), g.direction, used)
  g.placeEdgeLabels(labelSizes, centroid, true)       # labels stand beside their arrows
  g.finishLayout()

when defined(layoutProf):
  import std/[times, strutils]
  var profT = epochTime()
  proc prof(what: string) =
    let t = epochTime()
    var rss = 0
    for l in lines("/proc/self/status"):
      if l.startsWith("VmHWM:"): rss = parseInt(l.splitWhitespace[1]) div 1024
    stderr.writeLine "  layout phase ", what, ": ", int((t - profT) * 1000), " ms   peak RSS ", rss, " MB"
    profT = t
else:
  template prof(what: string) = discard

proc layoutGraph*(g: var GraphIR, th: Theme) =
  ## Fills node/container boxes, edge paths and label boxes, and `g.bounds`.
  g.validate()
  g.validateText()
  if g.nodes.len == 0: raise newException(LayoutError, "diagram has no nodes")
  arcCtx = nil
  for i, e in g.edges:
    if e.id.len == 0: e.id = "e" & $i
    e.path = @[]; e.hasLabelBox = false
  if g.layoutMode == lmGrid:
    for n in g.nodes:                       # objects of a commutative diagram are plain text unless styled
      if not n.shapeExplicit and n.role == nrDefault: n.shape = nsNone; n.shapeExplicit = true
  for n in g.nodes:
    let (w, h) = measureNode(n, th)
    n.box = Rect(x: 0, y: 0, w: w, h: h)
    n.placed = false
  var labelSizes: seq[(float, float)]
  for e in g.edges: labelSizes.add edgeLabelSize(e, th)

  if g.layoutMode == lmGrid:
    g.layoutGridMode(labelSizes)
    return
  prof "sizing nodes"
  var dr = runLayout(g, labelSizes)
  prof "dagre (ranking, ordering, positions)"
  g.mirrorToDeclarationOrder(dr)
  g.reorderInterchangeableSiblings(dr)
  prof "mirror + sibling order"
  for n in g.nodes:
    let l = dr.nodePos[n.id]
    n.box = rect(l.x, l.y, n.box.w, n.box.h)
    if n.fixed.isSome: n.box = rect(n.fixed.get.x, n.fixed.get.y, n.box.w, n.box.h)
    n.placed = true

  var centroid = pt(0, 0)
  for n in g.nodes: centroid = centroid + n.box.center
  centroid = centroid * (1.0 / float(g.nodes.len))

  # 1) dagre-routed edges (and orthogonal / curved edges that dagre still ranked)
  var pairCount = initTable[(string, string), int]()
  arcCtx = newRouteCtx(g)                     # indexes for arc routing (nodes are final here; edges are added as they get routed)
  var parallel = initTable[(string, string), seq[Edge]]()
  for e in g.edges:
    if e.stripsFromDagre or e.effectiveRouting != rmDagreSpline: continue
    let key = if e.source < e.target: (e.source, e.target) else: (e.target, e.source)
    parallel.mgetOrPut(key, @[]).add e
  # exactly one edge each way between two nodes: draw them as two mirrored gentle curves
  var gentle = initTable[string, int]()                      # edge id -> side (+1 / -1)
  for key, grp in parallel:
    if grp.len != 2 or grp[0].source == grp[1].source: continue
    if g.findNode(key[0]).fixed.isSome or g.findNode(key[1]).fixed.isSome: continue
    gentle[grp[0].id] = 1
    gentle[grp[1].id] = 1
  for e in g.edges:
    if e.stripsFromDagre: continue
    let a = g.findNode(e.source); let b = g.findNode(e.target)
    let mode = e.effectiveRouting
    let pinned = a.fixed.isSome or b.fixed.isSome
    case mode
    of rmDagreSpline:
      if e.id in gentle:
        # always the edge's own right-hand side: the opposite edge then lands on the opposite side
        e.path = routeArc(g, e, a, b, centroid, 0, gentleSide = 1)
      elif pinned:
        e.path = @[lineCubic(boundaryPoint(a, b.box.center), boundaryPoint(b, a.box.center))]
      else:
        var el = dr.edges[e.id]
        var pts = el.points
        if pts.len < 2: pts = @[a.box.center, b.box.center]
        else:
          # Between ADJACENT real ranks there is nothing to route around. dagre's label-rank dummy can still be placed
          # outside the span of the edge's own endpoints (wide fans); such a route is just a detour, so draw it directly.
          let vertical = rankAxisIsY(g.direction)
          proc cr(p: Pt): float = (if vertical: p.x else: p.y)
          proc rk(p: Pt): float = (if vertical: p.y else: p.x)
          let ca = a.box.center
          let cb = b.box.center
          var between = false
          for n in g.nodes:
            let c = n.box.center
            if rk(c) > min(rk(ca), rk(cb)) + 4 and rk(c) < max(rk(ca), rk(cb)) - 4: between = true; break
          let key = if e.source < e.target: (e.source, e.target) else: (e.target, e.source)
          if not between and parallel.getOrDefault(key).len < 2:      # parallel pairs keep dagre's separated routes
            let lo = min(cr(ca), cr(cb))
            let hi = max(cr(ca), cr(cb))
            var stray = 0.0
            for p in pts: stray = max(stray, max(lo - cr(p), cr(p) - hi))
            if stray > 2.0:
              pts = @[ca, cb]
              el.labelPos = lerp(ca, cb, 0.5)
        pts = spreadParallel(g, e, pts, parallel)
        e.path = basisThrough(g.clipPath(e, pts))
        if e.label.len > 0 and e.labelPlacement == lpCenter and el.hasLabelPos:
          let (lw, lh) = labelSizes[g.edges.find(e)]
          e.labelBox = rect(el.labelPos.x, el.labelPos.y, lw, lh); e.hasLabelBox = true
    of rmOrthogonal:
      e.path = routeOrthogonal(a, b, g.direction)
    of rmCurvedBezier:
      let key = if e.source < e.target: (e.source, e.target) else: (e.target, e.source)
      let k = pairCount.getOrDefault(key)
      pairCount[key] = k + 1
      e.path = routeArc(g, e, a, b, centroid, k)
    of rmSelfLoopArc: discard

  # 2) stripped bidirectional edges -> curved arcs
  for e in g.edges:
    if e.isLoop: continue
    if not e.stripsFromDagre: continue
    let a = g.findNode(e.source); let b = g.findNode(e.target)
    if e.effectiveRouting == rmOrthogonal:
      e.path = routeOrthogonal(a, b, g.direction)
    else:
      let key = if e.source < e.target: (e.source, e.target) else: (e.target, e.source)
      let k = pairCount.getOrDefault(key)
      pairCount[key] = k + 1
      e.path = routeArc(g, e, a, b, centroid, k)

  # 3) self-loops last, so they can avoid the sides used by every other edge
  var used = initTable[string, seq[Side]]()
  for e in g.edges:
    if e.isLoop:
      e.path = routeLoop(g, e, g.findNode(e.source), g.direction, used)

  arcCtx = nil
  prof "routing edges"
  g.placeEdgeLabels(labelSizes, centroid, false)
  prof "placing edge labels"
  g.finishLayout()
  prof "containers + bounds"
