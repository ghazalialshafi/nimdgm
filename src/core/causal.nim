# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Causal-graph analysis: d-separation, path classification, adjustment sets, instruments, testable implications.
## Pure algorithms on integer node ids; this module knows nothing about diagrams, themes or the DSL.
##
## Model: nodes, directed edges (a -> b) and bidirected edges (a <-> b, a latent common cause). Internally every
## bidirected edge becomes an explicit latent node (a <- L -> b) in an *expanded DAG*, so all d-separation queries are the
## textbook DAG ones. Nodes flagged `latent` are unobserved: they can never be conditioned on.
##
## Adjustment sets use the **adjustment criterion** (Shpitser, VanderWeele & Robins 2010; Perkovic et al. 2018), the
## criterion dagitty implements: a set Z is valid for X -> Y iff (1) Z contains no descendant of a node on a proper causal
## path from X to Y, and (2) Z blocks every proper non-causal path from X to Y. It is sound and complete, and weaker than
## the classic backdoor criterion (non-mediator descendants of X are allowed).
##
## Minimal sets are listed from separators of the moralised ancestral graph: restricting Z to the ancestors of X u Y turns
## "Z is valid" into plain vertex separation, which is monotone and can be enumerated with pruning.
import std/[algorithm, strutils]

type
  CausalError* = object of ValueError

  EdgeKind* = enum ekDirected, ekBidirected

  CEdge* = object
    a*, b*: int                 ## directed: a -> b.  bidirected: a <-> b
    kind*: EdgeKind
    tag*: int                   ## caller's reference (e.g. the index of the diagram edge)

  Dag = object
    par, chi: seq[seq[int]]

  CausalGraph* = object
    n*: int                     ## number of real nodes (ids 0 ..< n)
    names*: seq[string]
    latent*: seq[bool]
    edges*: seq[CEdge]
    m: int                      ## n + one latent node per bidirected edge
    dag: Dag                    ## the expanded DAG
    inc: seq[seq[int]]          ## incident edge indices per real node

  CPath* = object
    nodes*: seq[int]
    edges*: seq[int]            ## edges[i] joins nodes[i] and nodes[i+1]

  PathKind* = enum pkCausal, pkBackdoor, pkOther

  Instrument* = object
    z*: int
    w*: seq[int]                ## conditioning set (empty: unconditional instrument)

  SetsResult* = object
    sets*: seq[seq[int]]
    truncated*: bool            ## the search budget or the result cap was hit

  Implication* = object
    a*, b*: int
    sets*: seq[seq[int]]        ## minimal separating sets (a _||_ b | set)

# ------------------------------------------------------------------ node sets
type NodeSet = seq[bool]

proc cmpSets*(a, b: seq[int]): int =
  ## order by size, then lexicographically (stable, deterministic output)
  if a.len != b.len: return cmp(a.len, b.len)
  for i in 0 ..< a.len:
    if a[i] != b[i]: return cmp(a[i], b[i])

proc mkSet(m: int, ids: openArray[int]): NodeSet =
  result = newSeq[bool](m)
  for i in ids: result[i] = true

proc members(s: NodeSet, upto: int): seq[int] =
  for i in 0 ..< min(upto, s.len):
    if s[i]: result.add i

proc ancestorsOf(d: Dag, s: NodeSet): NodeSet =
  result = s
  var stack: seq[int]
  for i, b in s:
    if b: stack.add i
  while stack.len > 0:
    let v = stack.pop()
    for p in d.par[v]:
      if not result[p]: result[p] = true; stack.add p

proc descendantsOf(d: Dag, s: NodeSet): NodeSet =
  result = s
  var stack: seq[int]
  for i, b in s:
    if b: stack.add i
  while stack.len > 0:
    let v = stack.pop()
    for c in d.chi[v]:
      if not result[c]: result[c] = true; stack.add c

proc withoutEdges(d: Dag, pairs: seq[(int, int)]): Dag =
  result = d
  for (a, b) in pairs:
    var k = result.chi[a].find(b)
    if k >= 0: result.chi[a].delete(k)
    k = result.par[b].find(a)
    if k >= 0: result.par[b].delete(k)

proc reachable(d: Dag, x, z: NodeSet): NodeSet =
  ## Nodes connected to X by a trail that is active given Z (Koller & Friedman, algorithm 3.1).
  let m = d.par.len
  let anc = ancestorsOf(d, z)
  var vis = newSeq[bool](2 * m)               # state 2v: arrived from a child (going up), 2v+1: from a parent
  result = newSeq[bool](m)
  var stack: seq[(int, int)]
  for i, b in x:
    if b: stack.add (i, 0)
  while stack.len > 0:
    let (v, dir) = stack.pop()
    if vis[2 * v + dir]: continue
    vis[2 * v + dir] = true
    if not z[v]: result[v] = true
    if dir == 0:
      if not z[v]:
        for p in d.par[v]: stack.add (p, 0)
        for c in d.chi[v]: stack.add (c, 1)
    else:
      if not z[v]:
        for c in d.chi[v]: stack.add (c, 1)
      if anc[v]:
        for p in d.par[v]: stack.add (p, 0)

proc dConnectedIn(d: Dag, x, y, z: NodeSet): bool =
  let r = reachable(d, x, z)
  for i, b in y:
    if b and r[i]: return true

# ------------------------------------------------------------------ construction
proc initCausalGraph*(names: seq[string], edges: seq[CEdge], latent: seq[bool] = @[]): CausalGraph =
  ## Raises CausalError for out-of-range ids, self-loops, or a directed cycle (the message names the cycle).
  let n = names.len
  result.n = n
  result.names = names
  result.latent = if latent.len == n: latent else: newSeq[bool](n)
  result.inc = newSeq[seq[int]](n)
  var nb = 0
  for e in edges:
    if e.a < 0 or e.a >= n or e.b < 0 or e.b >= n: raise newException(CausalError, "edge endpoint out of range")
    if e.a == e.b: raise newException(CausalError, "self-loop on '" & names[e.a] & "'")
    if e.kind == ekBidirected: inc nb
  result.m = n + nb
  result.dag = Dag(par: newSeq[seq[int]](result.m), chi: newSeq[seq[int]](result.m))
  var k = n
  for e in edges:
    var e2 = e
    if e.kind == ekDirected:
      if result.dag.chi[e.a].find(e.b) >= 0: continue          # duplicate
      result.dag.chi[e.a].add e.b
      result.dag.par[e.b].add e.a
    else:
      result.dag.chi[k].add e.a; result.dag.chi[k].add e.b
      result.dag.par[e.a].add k; result.dag.par[e.b].add k
      inc k
    result.edges.add e2
    result.inc[e.a].add result.edges.high
    result.inc[e.b].add result.edges.high
  # cycle check (iterative DFS with colours)
  var colour = newSeq[int](result.m)               # 0 white, 1 grey, 2 black
  var parent = newSeq[int](result.m)
  for s in 0 ..< result.m:
    if colour[s] != 0: continue
    var stack: seq[(int, int)] = @[(s, 0)]
    colour[s] = 1; parent[s] = -1
    while stack.len > 0:
      let (v, i) = stack[^1]
      if i < result.dag.chi[v].len:
        stack[^1] = (v, i + 1)
        let c = result.dag.chi[v][i]
        if colour[c] == 1:
          var cyc = @[names[c]]
          var u = v
          while u != c:
            cyc.add names[u]; u = parent[u]
          cyc.add names[c]
          cyc.reverse()
          raise newException(CausalError, "the directed edges contain a cycle: " & cyc.join(" -> "))
        if colour[c] == 0:
          colour[c] = 1; parent[c] = v; stack.add (c, 0)
      else:
        colour[v] = 2; stack.setLen(stack.len - 1)

proc nodeId*(cg: CausalGraph, name: string): int =
  for i, s in cg.names:
    if s == name: return i
  -1

# ------------------------------------------------------------------ basic queries
proc realIds(cg: CausalGraph, s: NodeSet): seq[int] = members(s, cg.n)

proc ancestors*(cg: CausalGraph, ids: openArray[int]): seq[int] =
  ## ancestors via directed edges, including the nodes themselves (never crosses a bidirected edge)
  cg.realIds(ancestorsOf(cg.dag, mkSet(cg.m, ids)))

proc descendants*(cg: CausalGraph, ids: openArray[int]): seq[int] =
  cg.realIds(descendantsOf(cg.dag, mkSet(cg.m, ids)))

proc parents*(cg: CausalGraph, v: int): seq[int] =
  for p in cg.dag.par[v]:
    if p < cg.n: result.add p

proc children*(cg: CausalGraph, v: int): seq[int] = cg.dag.chi[v]

proc adjacent*(cg: CausalGraph, a, b: int): bool =
  for ei in cg.inc[a]:
    let e = cg.edges[ei]
    if (e.a == a and e.b == b) or (e.a == b and e.b == a): return true

proc dSeparated*(cg: CausalGraph, x, y, z: openArray[int]): bool =
  ## X _||_ Y | Z in the causal graph (latent nodes may appear in Z; it is the caller's modelling decision).
  not dConnectedIn(cg.dag, mkSet(cg.m, x), mkSet(cg.m, y), mkSet(cg.m, z))

# ------------------------------------------------------------------ proper causal paths / adjustment criterion
proc properCausal(cg: CausalGraph, x, y: openArray[int]): tuple[pcp, dpcp: NodeSet] =
  ## pcp: nodes on a proper causal path from X to Y (a directed path that meets X only at its start),
  ## dpcp: their descendants, excluding X as starting points (the nodes that may never be adjusted for).
  let m = cg.m
  let xs = mkSet(m, x)
  var back = newSeq[bool](m)
  var stack: seq[int]
  for v in y: stack.add v
  while stack.len > 0:
    let v = stack.pop()
    if back[v]: continue
    back[v] = true
    if not xs[v]:
      for p in cg.dag.par[v]: stack.add p
  let dx = descendantsOf(cg.dag, xs)
  result.pcp = newSeq[bool](m)
  var seeds = newSeq[bool](m)
  for v in 0 ..< m:
    result.pcp[v] = back[v] and dx[v]
    seeds[v] = result.pcp[v] and not xs[v]
  result.dpcp = descendantsOf(cg.dag, seeds)

proc backdoorDag(cg: CausalGraph, x: openArray[int], pcp: NodeSet): Dag =
  ## the graph without the first edge of every proper causal path
  var cut: seq[(int, int)]
  for xi in x:
    for c in cg.dag.chi[xi]:
      if pcp[c]: cut.add (xi, c)
  withoutEdges(cg.dag, cut)

proc forbiddenForAdjustment*(cg: CausalGraph, x, y: openArray[int]): seq[int] =
  ## descendants of nodes on proper causal paths (includes the mediators and Y)
  cg.realIds(properCausal(cg, x, y).dpcp)

proc isAdjustmentSet*(cg: CausalGraph, x, y, z: openArray[int]): bool =
  if x.len == 0 or y.len == 0: return false
  for v in z:
    if cg.latent[v] or v in x or v in y: return false
  let (pcp, dpcp) = properCausal(cg, x, y)
  for v in z:
    if dpcp[v]: return false
  let bd = backdoorDag(cg, x, pcp)
  not dConnectedIn(bd, mkSet(cg.m, x), mkSet(cg.m, y), mkSet(cg.m, z))

proc canonicalAdjustmentSet*(cg: CausalGraph, x, y: openArray[int]): tuple[exists: bool, set: seq[int]] =
  ## All observed ancestors of X u Y that are allowed; valid iff any adjustment set exists.
  if x.len == 0 or y.len == 0: return
  var xy: seq[int]
  for v in x: xy.add v
  for v in y: xy.add v
  let (_, dpcp) = properCausal(cg, x, y)
  let anc = ancestorsOf(cg.dag, mkSet(cg.m, xy))
  for v in 0 ..< cg.n:
    if anc[v] and not cg.latent[v] and not dpcp[v] and v notin x and v notin y: result.set.add v
  result.exists = isAdjustmentSet(cg, x, y, result.set)

# ------------------------------------------------------------------ minimal separators (moralised ancestral graph)
proc listMinimalSeparators(d: Dag, x, y: seq[int], allowed: NodeSet, maxSets, budget: int): SetsResult =
  ## All inclusion-minimal Z, Z within `allowed`, that d-separate X and Y in the DAG `d`.
  ## Valid because Z within An(X u Y) makes d-separation equal to separation in the moral graph of An(X u Y).
  let m = d.par.len
  let xs = mkSet(m, x)
  let ys = mkSet(m, y)
  var xy = newSeq[bool](m)
  for i in 0 ..< m: xy[i] = xs[i] or ys[i]
  let anc = ancestorsOf(d, xy)
  # moral graph of the ancestral subgraph
  var h = newSeq[seq[int]](m)
  proc link(a, b: int) =
    if a != b and h[a].find(b) < 0:
      h[a].add b; h[b].add a
  for v in 0 ..< m:
    if not anc[v]: continue
    for i, p in d.par[v]:
      link(v, p)
      for j in i + 1 ..< d.par[v].len: link(p, d.par[v][j])
  var cand: seq[int]
  for v in 0 ..< m:
    if anc[v] and allowed[v] and not xy[v]: cand.add v
  var calls = 0

  proc separated(blocked: NodeSet): bool =
    inc calls
    var seen = newSeq[bool](m)
    var st: seq[int]
    for v in x:
      seen[v] = true; st.add v
    while st.len > 0:
      let v = st.pop()
      for w in h[v]:
        if seen[w] or blocked[w]: continue
        if ys[w]: return false
        seen[w] = true; st.add w
    true

  proc reach(src: NodeSet, blocked: NodeSet): NodeSet =
    var seen = newSeq[bool](m)
    var st: seq[int]
    for v in 0 ..< m:
      if src[v]: seen[v] = true; st.add v
    while st.len > 0:
      let v = st.pop()
      for w in h[v]:
        if seen[w] or blocked[w]: continue
        seen[w] = true; st.add w
    seen

  var allowAll = newSeq[bool](m)
  for v in cand: allowAll[v] = true
  if not separated(allowAll): return           # even everything allowed does not separate: no set exists

  proc needed(inc0: NodeSet, z: int): bool =
    ## z can still be necessary: a walk X .. z .. Y exists that avoids the other included nodes
    var blocked = inc0
    blocked[z] = false
    let fromX = reach(xs, blocked)
    if not fromX[z]: return false
    let fromY = reach(ys, blocked)
    fromY[z]

  var order = cand
  order.sort()
  var found: seq[seq[int]]
  var stopped = false
  var trunc = false

  proc rec(i: int, included, allow: NodeSet) =
    if stopped: return
    if calls > budget or found.len >= maxSets:
      trunc = true; stopped = true; return
    if i == order.len:
      var zs: seq[int]
      for v in order:
        if included[v]: zs.add v
      var minimal = true
      for z in zs:
        var t = included
        t[z] = false
        if separated(t): minimal = false; break
      if minimal: found.add zs
      return
    let v = order[i]
    # branch 1: exclude v
    var allow2 = allow
    allow2[v] = false
    if separated(allow2): rec(i + 1, included, allow2)
    # branch 2: include v (it must still be necessary, and so must everything already included)
    var inc2 = included
    inc2[v] = true
    var ok = needed(inc2, v)
    if ok:
      for u in order[0 ..< i]:
        if inc2[u] and not needed(inc2, u): ok = false; break
    if ok: rec(i + 1, inc2, allow)

  rec(0, newSeq[bool](m), allowAll)
  found.sort(cmpSets)
  result.sets = found
  result.truncated = trunc

proc minimalAdjustmentSets*(cg: CausalGraph, x, y: openArray[int], maxSets = 50, budget = 400_000): SetsResult =
  ## All inclusion-minimal adjustment sets for the total effect of X on Y (observed nodes only).
  if x.len == 0 or y.len == 0: return
  let (pcp, dpcp) = properCausal(cg, x, y)
  let bd = backdoorDag(cg, x, pcp)
  var allowed = newSeq[bool](cg.m)
  for v in 0 ..< cg.n:
    allowed[v] = not cg.latent[v] and not dpcp[v] and v notin x and v notin y
  listMinimalSeparators(bd, @x, @y, allowed, maxSets, budget)

# ------------------------------------------------------------------ paths
proc headAt(cg: CausalGraph, ei, node: int): bool =
  ## does edge `ei` have an arrowhead at `node`?
  let e = cg.edges[ei]
  case e.kind
  of ekDirected: e.b == node
  of ekBidirected: true

proc other(cg: CausalGraph, ei, node: int): int =
  let e = cg.edges[ei]
  if e.a == node: e.b else: e.a

proc isCollider*(cg: CausalGraph, p: CPath, i: int): bool =
  ## interior position i of the path
  i > 0 and i < p.nodes.high and cg.headAt(p.edges[i - 1], p.nodes[i]) and cg.headAt(p.edges[i], p.nodes[i])

proc kindOf*(cg: CausalGraph, p: CPath): PathKind =
  var causal = p.edges.len > 0
  for i, ei in p.edges:
    let e = cg.edges[ei]
    if not (e.kind == ekDirected and e.a == p.nodes[i] and e.b == p.nodes[i + 1]): causal = false
  if causal: return pkCausal
  if p.edges.len > 0 and cg.headAt(p.edges[0], p.nodes[0]): return pkBackdoor
  pkOther

proc collidersOf*(cg: CausalGraph, p: CPath): seq[int] =
  for i in 1 ..< p.nodes.high:
    if cg.isCollider(p, i): result.add p.nodes[i]

proc pathText*(cg: CausalGraph, p: CPath): string =
  result = cg.names[p.nodes[0]]
  for i, ei in p.edges:
    let e = cg.edges[ei]
    let fwd = (e.a == p.nodes[i])
    let op = if e.kind == ekBidirected: " <-> " elif fwd: " -> " else: " <- "
    result.add op & cg.names[p.nodes[i + 1]]

proc enumeratePaths*(cg: CausalGraph, x, y: openArray[int], z: openArray[int] = [], onlyOpen = false,
                     limit = 2000, budget = 3_000_000): tuple[paths: seq[CPath], truncated: bool] =
  ## Simple paths from every node of X to every node of Y (other X / Y nodes may lie on the way).
  ## With `onlyOpen` only paths that are open given Z are produced; they are pruned while walking, which keeps
  ## the enumeration small on sparse graphs.
  let zs = mkSet(cg.m, z)
  let anc = ancestorsOf(cg.dag, zs)
  var visits = 0
  var found: seq[CPath]
  var trunc = false
  var onPath = newSeq[bool](cg.n)
  var nodes: seq[int]
  var edges: seq[int]
  var done = false
  let ys = mkSet(cg.n, y)
  proc dfs(v: int) =
    if done: return
    inc visits
    if visits > budget:
      trunc = true; done = true; return
    if ys[v] and nodes.len > 1:
      found.add CPath(nodes: nodes, edges: edges)
      if found.len >= limit: trunc = true; done = true
      return                                # a path ends at the first outcome node it reaches
    for ei in cg.inc[v]:
      let w = cg.other(ei, v)
      if onPath[w]: continue
      if onlyOpen and edges.len > 0:
        # decide whether v (an interior node) lets the trail through
        let collider = cg.headAt(edges[^1], v) and cg.headAt(ei, v)
        if collider:
          if not anc[v]: continue
        elif zs[v]: continue
      onPath[w] = true; nodes.add w; edges.add ei
      dfs(w)
      onPath[w] = false; nodes.setLen(nodes.len - 1); edges.setLen(edges.len - 1)
      if done: return
  for s in x:
    if done: break
    onPath[s] = true; nodes = @[s]; edges = @[]
    dfs(s)
    onPath[s] = false
  result.paths = found
  result.truncated = trunc

# ------------------------------------------------------------------ implications
proc impliedIndependencies*(cg: CausalGraph, maxSets = 20, budget = 200_000): tuple[items: seq[Implication], truncated: bool] =
  ## For every non-adjacent pair of observed nodes the minimal observed sets that d-separate them
  ## (testable implications of the model). Pairs connected through a latent common cause have none.
  for a in 0 ..< cg.n:
    if cg.latent[a]: continue
    for b in a + 1 ..< cg.n:
      if cg.latent[b] or cg.adjacent(a, b): continue
      var allowed = newSeq[bool](cg.m)
      for v in 0 ..< cg.n: allowed[v] = not cg.latent[v]
      let r = listMinimalSeparators(cg.dag, @[a], @[b], allowed, maxSets, budget)
      if r.truncated: result.truncated = true
      if r.sets.len > 0: result.items.add Implication(a: a, b: b, sets: r.sets)

# ------------------------------------------------------------------ instruments
proc isInstrument*(cg: CausalGraph, x, y, z: int, w: openArray[int] = []): bool =
  ## Is Z a valid instrument for X -> Y given W? (conditions 1-3 of `instruments`)
  if z == x or z == y or cg.latent[z]: return false
  let xs = @[x]
  let ys = @[y]
  let (pcp, _) = properCausal(cg, xs, ys)
  let bd = backdoorDag(cg, xs, pcp)
  let dy = descendantsOf(cg.dag, mkSet(cg.m, ys))
  let dxs = descendantsOf(cg.dag, mkSet(cg.m, xs))
  let anc = ancestorsOf(cg.dag, mkSet(cg.m, ys))
  for v in w:
    if cg.latent[v] or v == x or v == y or v == z or dy[v] or (dxs[v] and anc[v]): return false
  let ws = mkSet(cg.m, w)
  not dConnectedIn(bd, mkSet(cg.m, [z]), mkSet(cg.m, ys), ws) and dConnectedIn(bd, mkSet(cg.m, xs), mkSet(cg.m, [z]), ws)

proc instruments*(cg: CausalGraph, x, y: int, maxW = 3, maxSets = 20, budget = 100_000): tuple[items: seq[Instrument], truncated: bool] =
  ## Instrumental variables for the effect of X on Y, unconditional or conditional on a small observed set W.
  ## Z is valid given W if (1) W has no descendant of Y, no node on a causal path from X to Y, and neither X nor Z;
  ## (2) Z _||_ Y | W in the graph without the first edges of proper causal paths (so Z reaches Y only through X);
  ## (3) Z and X are d-connected given W in that graph. Conditioning sets are searched among the minimal
  ## separators of Z and Y (up to size `maxW`).
  let xs = @[x]
  let ys = @[y]
  let (pcp, _) = properCausal(cg, xs, ys)
  let bd = backdoorDag(cg, xs, pcp)
  let dy = descendantsOf(cg.dag, mkSet(cg.m, ys))
  let dxs = descendantsOf(cg.dag, mkSet(cg.m, xs))
  let any = ancestorsOf(cg.dag, mkSet(cg.m, ys))
  var inter = newSeq[bool](cg.m)                   # nodes strictly between X and Y on causal paths
  for v in 0 ..< cg.m: inter[v] = dxs[v] and any[v] and v != x and v != y
  let xset = mkSet(cg.m, xs)
  let yset = mkSet(cg.m, ys)
  for z in 0 ..< cg.n:
    if z == x or z == y or cg.latent[z]: continue
    let zset = mkSet(cg.m, [z])
    # (3) must hold for the chosen W; try W = {} first
    if not dConnectedIn(bd, zset, yset, newSeq[bool](cg.m)):
      if dConnectedIn(bd, xset, zset, newSeq[bool](cg.m)): result.items.add Instrument(z: z)
      continue
    var allowed = newSeq[bool](cg.m)
    for v in 0 ..< cg.n:
      allowed[v] = not cg.latent[v] and not dy[v] and not inter[v] and v != x and v != y and v != z
    let r = listMinimalSeparators(bd, @[z], ys, allowed, maxSets, budget)
    if r.truncated: result.truncated = true
    for w in r.sets:
      if w.len > maxW: continue
      if dConnectedIn(bd, xset, zset, mkSet(cg.m, w)):
        result.items.add Instrument(z: z, w: w)
        break
