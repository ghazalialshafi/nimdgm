# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## The only module that imports `dagre_nim`. Takes a plain-data layout request and returns plain-data
## results, so dagre's `Graph`/`Edge`/`Point` names never leak into the IR.
import std/tables
import dagre
import geometry

type
  BridgeNode* = object
    id*: string
    w*, h*: float
    parent*: string
  BridgeContainer* = object
    id*, parent*: string
    rankdir*: string                       ## "" = inherit; else TB|BT|LR|RL for this cluster only
    padding*, header*: float               ## room drawn around the members (used by isolated clusters)
  BridgeEdge* = object
    name*, source*, target*: string
    minlen*: int
    weight*: float
    labelW*, labelH*: float
  BridgeRequest* = object
    rankdir*: string                       ## TB | BT | LR | RL
    nodesep*, ranksep*, edgesep*: float
    nodes*: seq[BridgeNode]
    containers*: seq[BridgeContainer]
    edges*: seq[BridgeEdge]
    tiers*: seq[(string, int)]             ## node id -> forced rank index
  BridgeEdgeResult* = object
    points*: seq[Pt]
    labelPos*: Pt
    hasLabelPos*: bool
  BridgeResult* = object
    nodePos*: Table[string, Pt]            ## centres
    edges*: Table[string, BridgeEdgeResult]

const TierPrefix = "\x01tier"

proc runDagre*(req: BridgeRequest): BridgeResult =
  let dg = newGraph(multigraph = true, compound = true)
  dg.label.rankdir = req.rankdir
  dg.label.marginx = 0; dg.label.marginy = 0
  dg.label.nodesep = req.nodesep; dg.label.ranksep = req.ranksep; dg.label.edgesep = req.edgesep

  for c in req.containers: dg.setNode(c.id, newNodeLabel())
  for c in req.containers:
    if c.parent.len > 0: dg.setParent(c.id, c.parent)
    if c.rankdir.len > 0:
      let cn = dg.node(c.id)
      cn.rankdir = c.rankdir
      cn.clusterPad = c.padding; cn.clusterHeader = c.header
  for n in req.nodes:
    dg.setNode(n.id, newNodeLabel(n.w, n.h))
    if n.parent.len > 0: dg.setParent(n.id, n.parent)

  # Tier overrides: a chain of ranking-only anchors, one per rank (dagre deletes them right after ranking, so
  # they never touch ordering or positions). A pinned node is held between the anchors of its own and the next
  # tier; the heavier pull towards its own anchor makes it sit exactly on that rank.
  var maxTier = -1
  for (_, t) in req.tiers: maxTier = max(maxTier, t)
  if maxTier >= 0:
    for t in 0 .. maxTier + 1:
      let a = newNodeLabel(1, 1)
      a.rankAnchor = true
      dg.setNode(TierPrefix & $t, a)
    for t in 0 .. maxTier:
      dg.setEdge(TierPrefix & $t, TierPrefix & $(t + 1), newEdgeLabel(minlen = 1, weight = 1000), "\x01c" & $t)
    for (id, t0) in req.tiers:
      let t = max(0, t0)
      dg.setEdge(TierPrefix & $t, id, newEdgeLabel(minlen = 0, weight = 400), "\x01a" & id)
      dg.setEdge(id, TierPrefix & $(t + 1), newEdgeLabel(minlen = 1, weight = 100), "\x01b" & id)

  for e in req.edges:
    dg.setEdge(e.source, e.target,
               newEdgeLabel(minlen = e.minlen, weight = e.weight, width = e.labelW, height = e.labelH, labelpos = "c"),
               e.name)
  layout(dg)

  for n in req.nodes:
    let l = dg.node(n.id)
    result.nodePos[n.id] = pt(l.x, l.y)
  for e in req.edges:
    let el = dg.edge(e.source, e.target, e.name)
    var r = BridgeEdgeResult(hasLabelPos: el.hasPos, labelPos: pt(el.x, el.y))
    for p in el.points: r.points.add pt(p.x, p.y)
    result.edges[e.name] = r
