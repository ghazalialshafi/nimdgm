## Regression tests for the nimdgm additions: rank anchors, nested clusters inside clusters with their own
## rankdir, and cluster padding. Run:  nim c -r dagre_nim/tests/test_additions.nim
import std/[unittest, math]
import ../src/dagre

suite "rank anchors":
  test "anchors force ranks and leave no trace":
    let g = newGraph(multigraph = true, compound = true)
    for id in ["a", "b", "c", "x"]: g.setNode(id, newNodeLabel(40, 20))
    for t in 0 .. 2:
      let n = newNodeLabel(1, 1)
      n.rankAnchor = true
      g.setNode("T" & $t, n)
    g.setEdge("T0", "T1", newEdgeLabel(minlen = 1, weight = 1000), "c0")
    g.setEdge("T1", "T2", newEdgeLabel(minlen = 1, weight = 1000), "c1")
    g.setEdge("T0", "x", newEdgeLabel(minlen = 0, weight = 400), "a")
    g.setEdge("x", "T1", newEdgeLabel(minlen = 1, weight = 100), "b")
    g.setEdge("a", "b", newEdgeLabel()); g.setEdge("b", "c", newEdgeLabel())
    layout(g)
    check abs(g.node("x").y - g.node("a").y) < 1e-9          # x was clamped to rank 0
    check g.label.height < 200                                 # anchors do not enlarge the drawing
    check g.node("T0").x == 0 and g.node("T0").y == 0          # anchors were never positioned

suite "clusters with their own rankdir":
  test "nested clusters keep their members (they used to collapse onto the origin)":
    let g = newGraph(multigraph = true, compound = true)
    g.setNode("outer", newNodeLabel()); g.setNode("inner", newNodeLabel())
    g.node("outer").rankdir = "TB"
    for id in ["m1", "m2", "top", "side"]: g.setNode(id, newNodeLabel(60, 30))
    g.setParent("inner", "outer"); g.setParent("m1", "inner"); g.setParent("m2", "inner"); g.setParent("top", "outer")
    g.setEdge("m1", "top", newEdgeLabel()); g.setEdge("m2", "top", newEdgeLabel())
    g.setEdge("side", "top", newEdgeLabel())
    g.label.rankdir = "LR"
    layout(g)
    let p1 = (g.node("m1").x, g.node("m1").y)
    let p2 = (g.node("m2").x, g.node("m2").y)
    check (abs(p1[0] - p2[0]) > 30 or abs(p1[1] - p2[1]) > 20)       # not stacked
    check g.node("top").y > g.node("m1").y                           # TB inside: top is below its inputs
    check g.node("side").x < g.node("m1").x                          # LR outside: side comes first
  test "cluster padding and header enlarge the isolated block":
    proc blockHeight(pad, header: float): float =
      let g = newGraph(multigraph = true, compound = true)
      g.setNode("c", newNodeLabel()); g.node("c").rankdir = "TB"
      g.node("c").clusterPad = pad; g.node("c").clusterHeader = header
      g.setNode("a", newNodeLabel(40, 20)); g.setParent("a", "c")
      g.setNode("z", newNodeLabel(40, 20)); g.setEdge("z", "a", newEdgeLabel())
      layout(g)
      g.node("c").height
    check abs(blockHeight(10, 20) - blockHeight(0, 0) - 40) < 1e-6
