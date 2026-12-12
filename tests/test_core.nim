## Tests for the IR, native DSL, layout/routing driver, painters and IR -> SVG/PNG output.
## Run from the project root:   nim c -r tests/test_core.nim
import std/[unittest, strutils, math, options, os, tables, unicode]
import nimdgm
import core/[mathtext, richtext]
import engine/textmetrics

const fontPath = "fonts/DejaVuSans.ttf"

proc opts(theme = ""): RenderOptions =
  result = defaultOptions()
  result.fontPath = fontPath
  result.themeName = theme

proc laidOut(src: string, theme = "okabe_ito"): GraphIR =
  result = parseDiagram(src).graph
  layoutGraph(result, themeByName(theme))

proc edgeOf(g: GraphIR, s, t: string): Edge =
  for e in g.edges:
    if e.source == s and e.target == t: return e

proc inkPixels(img: RenderedImage): int =
  for i in 0 ..< img.width * img.height:
    if img.rgba[i * 4 + 3] > 0 and img.rgba[i * 4] < 140 and img.rgba[i * 4 + 1] < 140: inc result

suite "geometry":
  test "cubic arc length, split and trimming":
    let c = cubic(pt(0, 0), pt(0, 10), pt(10, 10), pt(10, 0))
    check abs(c.approxLen - 19.986) < 0.01
    check abs(pathLen(trimEnd(@[c], 3.0)) - (c.approxLen - 3.0)) < 0.01
    check abs(pathLen(trimStart(@[c], 3.0)) - (c.approxLen - 3.0)) < 0.01
    let (a, b) = c.split(0.5)
    check abs(a.p3.x - b.p0.x) < 1e-9 and abs(a.approxLen + b.approxLen - c.approxLen) < 0.1
  test "ray/outline intersections":
    let diamond = @[pt(0, -10), pt(10, 0), pt(0, 10), pt(-10, 0)]
    let p = rayPolygon(diamond, pt(0, 0), pt(5, 5))
    check abs(p.x - 5) < 1e-9 and abs(p.y - 5) < 1e-9
    check abs(rayRect(rect(0, 0, 20, 10), pt(100, 0)).x - 10) < 1e-9
    check abs(rayEllipse(rect(0, 0, 20, 10), pt(0, 50)).y - 5) < 1e-9
  test "basis spline keeps its end points and is tangent to the end segments":
    let path = basisThrough(@[pt(0, 0), pt(50, 40), pt(100, 0)])
    check path[0].p0 == pt(0, 0) and path[^1].p3 == pt(100, 0)
    check basisThrough(@[pt(0, 0), pt(10, 0)]).len == 1
  test "rounded polylines are continuous":
    let p = roundedPolyline(@[pt(0, 0), pt(0, 50), pt(40, 50)], 8)
    for i in 0 ..< p.high: check dist(p[i].p3, p[i + 1].p0) < 1e-9

suite "IR":
  test "defaults follow the edge type":
    check newEdge("a", "b").effectiveRouting == rmDagreSpline
    check newEdge("a", "b", etBidirectional).effectiveRouting == rmCurvedBezier
    check newEdge("a", "a").kind == etSelfLoop and newEdge("a", "a").effectiveRouting == rmSelfLoopArc
    check newEdge("a", "b", etInhibition).effectiveMarkers.head == mkFlatBar
    check newEdge("a", "b", etBidirectional).effectiveMarkers == (mkArrow, mkArrow)
    check newEdge("a", "b", etUndirected).effectiveMarkers == (mkNone, mkNone)
  test "role chooses the default shape unless a shape is explicit":
    check newNode("a", "", nrLatent).effectiveShape == nsOval
    check newNode("a", "", nrConstant).effectiveShape == nsTriangle
    var n = newNode("a", "", nrLatent)
    n.shape = nsHexagon; n.shapeExplicit = true
    check n.effectiveShape == nsHexagon
  test "validation catches dangling references and duplicates":
    var g = newGraph()
    g.nodes.add newNode("a"); g.edges.add newEdge("a", "zzz")
    expect ValueError: g.validate()
    g = newGraph()
    g.nodes.add newNode("a"); g.nodes.add newNode("a")
    expect ValueError: g.validate()

suite "native DSL":
  const src = """
# comment
diagram "T" {
  direction LR
  theme publication_bw
  spacing nodes=30 ranks=70
  group cell "Cell" dashed padding=20 {
    node a "Alpha" role=latent badge="Z"
    node b "Beta\nline two" role=outcome fill=#ff0000 tier=2
  }
  node c shape=card section="S" row="units|128"
  a -> b -> c "chain label" style=dashed
  a <-> c
  b -| c
  c -> c
  a --> b
  b ..> c
}
"""
  test "parses nodes, groups, attributes and all edge operators":
    let g = parseDiagram(src).graph
    check g.title == "T" and g.direction == dirLR and g.themeName == "publication_bw"
    check g.nodeSep == 30 and g.rankSep == 70
    check g.containers.len == 1 and g.containers[0].dashed and g.containers[0].padding == 20
    check g.findNode("a").parent == "cell" and g.findNode("c").parent == ""
    check g.findNode("a").style.badge == "Z" and g.findNode("b").title == "Beta\nline two"
    check g.findNode("b").style.fill.get.r == 255 and g.findNode("b").tier == some(2)
    check g.findNode("c").sections[0].rows[0] == CardRow(label: "units", value: "128")
    var kinds: seq[EdgeType]
    for e in g.edges: kinds.add e.kind
    check kinds == @[etDirected, etDirected, etBidirectional, etInhibition, etSelfLoop, etDirected, etDirected]
    check g.edges[2].label == "" and g.edges[1].label == "chain label"   # trailing label -> last edge of the chain
    check g.edges[0].label == "" and g.edges[0].line == lsDashed and g.edges[5].line == lsDashed and g.edges[6].line == lsDotted
  test "operators work without surrounding spaces":
    let g = parseDiagram("graph {\n a->b\n b<->c\n c-|d\n}").graph
    check g.edges.len == 3 and g.edges[1].kind == etBidirectional and g.edges[2].kind == etInhibition
  test "errors carry line numbers and explain the fix":
    proc msg(s: string): string =
      try:
        discard parseDiagram(s)
      except ValueError as e: return e.msg
    check "line 2" in msg("diagram {\n node a role=wizard\n}") and "expected one of" in msg("diagram {\n node a role=wizard\n}")
    check "not a colour" in msg("diagram {\n node a fill=notacolour\n}")
    check "needs both x and y" in msg("diagram {\n node a x=3\n}")
    check "unknown edge attribute" in msg("diagram {\n a -> b colour=red\n}")
    check "missing closing" in msg("diagram {\n a -> b\n")
    check "unterminated string" in msg("diagram {\n node a \"oops\n}")
    check "no diagram plugin" in msg("flowchart TD\n a --> b")
  test "plugin registry: native plugin is registered, custom plugins can shadow detection":
    check "native" in pluginNames()
    proc tinyParse(s: string): GraphIR =
      result = newGraph("tiny")
      for id in s[5 .. ^1].strip.split(','): result.nodes.add newNode(id.strip)
      for i in 1 ..< result.nodes.len: result.edges.add newEdge(result.nodes[i - 1].id, result.nodes[i].id)
    proc tinyDetect(s: string): bool = s.startsWith("tiny:")
    proc tinyPost(g: var GraphIR) = g.title = "post-layout ran"
    registerPlugin(DiagramPlugin(name: "tiny", detect: tinyDetect, parse: tinyParse, postLayout: tinyPost))
    var (g, post) = parseToGraph("tiny: a, b, c")
    check g.nodes.len == 3 and not post.isNil
    check findPlugin("diagram { node a }").name == "native"
    let svg = renderGraphToSvg(g, opts(), post)
    check g.title == "post-layout ran" and "<svg" in svg

suite "layout driver":
  test "bidirectional edges and self-loops do not distort ranks":
    let withExtra = laidOut("diagram {\n a -> b -> c\n a <-> c\n c -> c\n b -> b\n}")
    let plain = laidOut("diagram {\n a -> b -> c\n}")
    for id in ["a", "b", "c"]:
      check abs(withExtra.findNode(id).box.cy - plain.findNode(id).box.cy) < 1e-6
  test "covariance arc bows outwards and clears intermediate nodes":
    let g = laidOut("diagram {\n a -> b -> c\n a <-> c\n}")
    let arc = g.edgeOf("a", "c")
    check arc.path.len == 1
    let bb = arc.path.pathBounds
    # chain is vertical, so the arc must sit beside it, not through b
    check not arc.path.pathHitsRect(g.findNode("b").box)
    var minX = Inf; var maxX = -Inf
    for n in g.nodes:
      minX = min(minX, n.box.x); maxX = max(maxX, n.box.right)
    check bb.x < minX - 10 or bb.right > maxX + 10          # bows out beyond the node column
  test "arc passes over a node that sits between its endpoints":
    let g = laidOut("diagram {\n node one shape=triangle\n node f1 role=latent tier=1\n node f2 role=latent tier=1\n one -> f1\n one -> f2\n f1 <-> f2\n}")
    let arc = g.edgeOf("f1", "f2")
    check not arc.path.pathHitsRect(g.findNode("one").box)
  test "parallel arcs between the same pair do not share anchors":
    let g = laidOut("diagram {\n a -> b\n a <-> b route=curved\n b <-> a route=curved\n}")
    var anchors: seq[Pt]
    for e in g.edges:
      if e.kind == etBidirectional: anchors.add e.path[0].p0
    check anchors.len == 2 and dist(anchors[0], anchors[1]) > 4
  test "self-loops sit on a side without other edges":
    let g = laidOut("diagram {\n direction TB\n a -> b -> c\n b -> b\n}")
    let loop = g.edgeOf("b", "b")
    let b = g.findNode("b").box
    let tip = loop.path[0].p0
    check tip.x > b.cx or tip.x < b.cx            # left or right, never top/bottom where the chain runs
    check abs(tip.y - b.cy) < b.h / 2 + 1e-6 and (abs(tip.x - b.x) < 1 or abs(tip.x - b.right) < 1)
  test "explicit loop side is honoured":
    let g = laidOut("diagram {\n a -> a side=bottom\n}")
    let b = g.findNode("a").box
    check g.edges[0].path[0].p0.y > b.cy
  test "tier overrides force ranks":
    let g = laidOut("diagram {\n a -> b -> c\n node x tier=0\n node y tier=2\n x -> y\n}")
    check abs(g.findNode("x").box.cy - g.findNode("a").box.cy) < 1e-6
    check abs(g.findNode("y").box.cy - g.findNode("c").box.cy) < 1e-6
  test "pinned positions are respected and their edges re-routed":
    let g = laidOut("diagram {\n node a x=500 y=40\n node b\n a -> b\n}")
    check abs(g.findNode("a").box.cx - 500) < 1e-9 and abs(g.findNode("a").box.cy - 40) < 1e-9
    check g.edges[0].path.len > 0
  test "containers enclose their members, nested ones enclose children":
    let g = laidOut("diagram {\n group outer \"O\" {\n group inner \"I\" {\n node a\n node b\n }\n node c\n }\n a -> b -> c\n}")
    let outer = g.findContainer("outer").box
    let inner = g.findContainer("inner").box
    for id in ["a", "b"]:
      check inner.contains(g.findNode(id).box.center) and outer.contains(g.findNode(id).box.center)
    check outer.x < inner.x and outer.right > inner.right and outer.contains(g.findNode("c").box.center)
  test "every edge ends on its node outline":
    let g = laidOut("diagram {\n node a shape=diamond\n node b shape=hexagon\n node c shape=circle\n a -> b -> c\n}")
    for e in g.edges:
      let a = g.findNode(e.source); let b = g.findNode(e.target)
      check dist(e.path[0].p0, boundaryPoint(a, e.path[0].p0 * 1.0 + (e.path[0].p0 - a.box.center))) < 1.5
      check dist(e.path[^1].p3, boundaryPoint(b, e.path[^1].p3 + (e.path[^1].p3 - b.box.center))) < 1.5
  test "bounds cover everything drawn":
    let g = laidOut("diagram {\n a -> a\n a <-> b\n}")
    for n in g.nodes: check g.bounds.contains(n.box.center)
    for e in g.edges:
      check g.bounds.x <= e.path.pathBounds.x + 1e-6 and g.bounds.right >= e.path.pathBounds.right - 1e-6

suite "painter, themes and IR -> SVG / PNG":
  const model = """
diagram "Model" {
  direction LR
  group g "Group" dashed {
    node X "Exposure" role=exposure badge="Z"
    node Y "Outcome" role=outcome
  }
  node S "Adjusted" role=adjusted
  node K "1" role=constant
  node C "Layer" shape=card row="units|128" row="act|ReLU"
  X -> Y "effect" style=dashed
  X <-> S
  X -| C
  Y -> Y
  K -> X head=diamond
  S -> C head=circle style=dotted
}
"""
  test "SVG: well formed, outlined text, dashed lines, markers":
    var g = parseDiagram(model).graph
    let s = renderGraphToSvg(g, opts())
    check s.startsWith("<svg") and s.endsWith("</svg>\n")
    check "<text" notin s and "<use" in s and "stroke-dasharray" in s
    check s.count("<svg") == 1 and s.count("<path") > 20
    var live = parseDiagram(model).graph
    var lo = opts(); lo.svgLiveText = true
    check "<text x=" in renderGraphToSvg(live, lo)
  test "PNG: right size and visible ink":
    var g = parseDiagram(model).graph
    let img = renderGraphToImage(g, opts())
    check img.width > 200 and img.height > 100 and img.rgba.len == img.width * img.height * 4
    check img.inkPixels > 800
  test "scale multiplies the raster size, SVG stays scale-free":
    var a = parseDiagram(model).graph
    var b = parseDiagram(model).graph
    var o1 = opts(); o1.scale = 1.0
    var o2 = opts(); o2.scale = 2.0
    let i1 = renderGraphToImage(a, o1)
    let i2 = renderGraphToImage(b, o2)
    check abs(i2.width - 2 * i1.width) <= 2 and abs(i2.height - 2 * i1.height) <= 2
  test "all four themes render, and differ":
    var outs: seq[string]
    for t in themeNames:
      var g = parseDiagram(model).graph
      outs.add renderGraphToSvg(g, opts(t))
      check outs[^1].len > 2000
    for i in 0 ..< outs.len:
      for j in i + 1 ..< outs.len: check outs[i] != outs[j]
    expect ValueError: discard themeByName("neon")
  test "publication_bw uses grey only":
    let th = themeByName("publication_bw")
    for r in NodeRole:
      let s = th.roles[r]
      check s.fill.r == s.fill.g and s.fill.g == s.fill.b and s.stroke.r == s.stroke.b
  test "okabe_ito roles use the published palette":
    let th = themeByName("okabe_ito")
    check th.roles[nrExposure].stroke == parseColor("#0072B2")
    check th.roles[nrOutcome].stroke == parseColor("#D55E00")
    check th.roles[nrAdjusted].doubleBorder and th.roles[nrConfounder].dashed
  test "every shape and marker paints":
    for sh in NodeShape:
      var g = newGraph()
      var n = newNode("a", "Label"); n.shape = sh; n.shapeExplicit = true
      if sh == nsCard: n.metrics.add ("k", "v")
      g.nodes.add n
      let img = renderGraphToImage(g, opts())
      check img.inkPixels > 100
    for m in Marker:
      var d = newDiagram()
      discard d.edge("a", "b").head(m).tail(m)
      var g = d.build()
      check renderGraphToSvg(g, opts()).len > 1000
  test "double border, badge and inhibition bar add geometry":
    var plain = newDiagram()
    discard plain.node("a", "A"); discard plain.node("b", "B"); discard plain.edge("a", "b")
    var fancy = newDiagram()
    discard fancy.node("a", "A").doubleBorder.badge("Z"); discard fancy.node("b", "B"); discard fancy.inhibits("a", "b")
    var gp = plain.build(); var gf = fancy.build()
    check renderGraphToSvg(gf, opts()).count("<path") > renderGraphToSvg(gp, opts()).count("<path")
  test "files by extension: png, gif, svg":
    for ext in ["png", "gif", "svg"]:
      let p = getTempDir() / ("nimdgm_core_test." & ext)
      renderDiagramToFile(model, p, fontPath, 1.0)
      check getFileSize(p) > 500
      removeFile(p)
  test "fluent API builds the same graph as the DSL":
    var d = newDiagram("Causal").direction(dirLR).theme("okabe_ito")
    discard d.group("g", "Group").dashed
    discard d.node("Z", "Age").role(nrConfounder).badge("Z")
    discard d.node("X", "Smoking").role(nrExposure).inGroup("g")
    discard d.node("Y", "Cancer").role(nrOutcome).inGroup("g")
    discard d.edge("Z", "X"); discard d.edge("X", "Y").label("effect").dashed
    discard d.covariance("Z", "Y"); discard d.edge("Y", "Y")
    var fluent = d.build()
    var dsl = parseDiagram("""diagram "Causal" {
  direction LR
  theme okabe_ito
  group g "Group" dashed {
    node X "Smoking" role=exposure
    node Y "Cancer" role=outcome
  }
  node Z "Age" role=confounder badge="Z"
  Z -> X
  X -> Y "effect" style=dashed
  Z <-> Y
  Y -> Y
}""").graph
    check fluent.edges.len == dsl.edges.len and fluent.nodes.len == dsl.nodes.len
    check renderGraphToSvg(fluent, opts()).len > 2000
    check fluent.findNode("X").parent == "g" and fluent.edges[3].kind == etSelfLoop
  test "emoji labels render when an emoji font is supplied":
    var g = parseDiagram("diagram {\n node a \"😀 hi\"\n}").graph
    var o = opts()
    o.emojiFontPath = "fonts/NotoColorEmoji-Regular.ttf"
    let s = renderGraphToSvg(g, o)
    check "<linearGradient" in s or "<radialGradient" in s
    check s.count("<svg") == 1

suite "DSL extensions":
  test "fan-in / fan-out lists expand to every pair":
    let g = parseDiagram("diagram {\n a, b -> c, d \"w\" style=dashed\n}").graph
    check g.edges.len == 4 and g.nodes.len == 4
    for e in g.edges: check e.line == lsDashed and e.label == "w"
  test "lists chain through several hops":
    let g = parseDiagram("diagram {\n a -> b, c -> d\n}").graph
    check g.edges.len == 4
  test "classes bundle attributes for nodes and edges":
    let g = parseDiagram("diagram {\n class hot role=outcome badge=\"!\" dashed=true\n class thin style=dotted width=1\n node a class=hot\n node b\n a -> b class=thin\n}").graph
    check g.findNode("a").role == nrOutcome and g.findNode("a").style.badge == "!" and g.findNode("a").style.dashed
    check g.edges[0].line == lsDotted and g.edges[0].width == 1
  test "unknown class / legend key / bad class attribute are explained":
    proc msg(s: string): string =
      try: discard parseDiagram(s)
      except ValueError as e: return e.msg
    check "unknown class" in msg("diagram {\n node a class=nope\n}")
    check "unknown legend key" in msg("diagram {\n legend wizard=\"x\"\n}")
    check "unknown attribute" in msg("diagram {\n class c bogus=1\n}")
  test "legend, wrap and group direction":
    let g = parseDiagram("diagram {\n wrap 120\n legend title=\"Key\" exposure=\"Smoking\" inhibition=\"Blocks\"\n group g \"G\" direction=LR {\n node a\n }\n}").graph
    check g.wrapWidth == 120 and g.legend and g.legendTitle == "Key"
    check g.legendLabels["exposure"] == "Smoking" and g.legendLabels["inhibition"] == "Blocks"
    check g.containers[0].direction == some(dirLR)

suite "layout quality":
  test "mirror-image layouts follow declaration order":
    let g = laidOut("diagram {\n node r\n node a\n node b\n node c\n r -> a, b, c\n}")
    check g.findNode("a").box.cx < g.findNode("b").box.cx and g.findNode("b").box.cx < g.findNode("c").box.cx
    let lr = laidOut("diagram {\n direction LR\n node r\n node a\n node b\n r -> a, b\n}")
    check lr.findNode("a").box.cy < lr.findNode("b").box.cy
  test "tiers add no gaps: a pinned diagram is as compact as an unpinned one":
    let pinned = laidOut("diagram {\n node a tier=0\n node b tier=1\n node c tier=1\n a -> b, c\n}")
    let free = laidOut("diagram {\n a -> b, c\n}")
    check abs(pinned.bounds.w - free.bounds.w) < 1e-6 and abs(pinned.bounds.h - free.bounds.h) < 1e-6
  test "nested group inside a group with its own direction keeps all members apart":
    let g = laidOut("diagram {\n direction LR\n group o \"O\" direction=TB {\n group i \"I\" {\n node m1\n node m2\n }\n node t\n }\n node s\n m1, m2 -> t\n s -> t\n}")
    check dist(g.findNode("m1").box.center, g.findNode("m2").box.center) > 40
    let o = g.findContainer("o").box
    for id in ["m1", "m2", "t"]: check o.contains(g.findNode(id).box.center)
    check not o.contains(g.findNode("s").box.center)
  test "edges passing a container keep clear of its drawn border":
    let g = laidOut("diagram {\n direction LR\n group o \"O\" direction=TB {\n node a\n node b\n }\n node s\n node t\n a -> b\n s -> t\n s -> a\n b -> t\n}")
    let o = g.findContainer("o").box
    for e in g.edges:
      if e.source in ["a", "b"] or e.target in ["a", "b"]: continue
      check not e.path.pathHitsRect(o.inflate(-1))
  test "opposite edges between two nodes are mirrored, not overlapping":
    let g = laidOut("diagram {\n a -> b\n b -> a\n}")
    let e1 = g.edgeOf("a", "b"); let e2 = g.edgeOf("b", "a")
    let m1 = e1.path.pathPointAt(0.5).pos; let m2 = e2.path.pathPointAt(0.5).pos
    check dist(m1, m2) > 8
    let chordMid = lerp(g.findNode("a").box.center, g.findNode("b").box.center, 0.5)
    let n = norm(perp(g.findNode("b").box.center - g.findNode("a").box.center))
    check dot(n, m1 - chordMid) * dot(n, m2 - chordMid) < 0         # opposite sides of the chord
  test "same-direction parallel edges are fanned out":
    let g = laidOut("diagram {\n a -> b \"x\"\n a -> b \"y\"\n a -> b \"z\"\n}")
    var mids: seq[Pt]
    for e in g.edges: mids.add e.path.pathPointAt(0.5).pos
    for i in 0 ..< 3:
      for j in i + 1 ..< 3: check dist(mids[i], mids[j]) > 10
  test "edge labels never overlap each other or a node":
    let g = laidOut("diagram {\n direction LR\n node a\n node b\n node c\n a -> b \"0.1\" route=curved\n b -> a \"0.2\" route=curved\n a <-> b \"cov\"\n a -> c \"p\"\n c -> c \"loop\"\n}")
    var boxes: seq[Rect]
    for e in g.edges:
      if e.hasLabelBox: boxes.add e.labelBox
    for i in 0 ..< boxes.len:
      for n in g.nodes: check not (boxes[i].x < n.box.right and n.box.x < boxes[i].right and boxes[i].y < n.box.bottom and n.box.y < boxes[i].bottom)
      for j in i + 1 ..< boxes.len:
        let a = boxes[i]; let b = boxes[j]
        check not (a.x < b.right and b.x < a.right and a.y < b.bottom and b.y < a.bottom)
  test "labels sit on the smoothed edge, not at dagre's raw point":
    let g = laidOut("diagram {\n a -> b \"label\"\n}")
    let e = g.edges[0]
    check dist(e.labelBox.center, e.path.pathPointAt(e.path.nearestFrac(e.labelBox.center)).pos) < 3
  test "containers grow to hold loops of their members":
    let g = laidOut("diagram {\n group c \"C\" {\n node a\n a -> a side=top\n }\n}")
    check g.findContainer("c").box.y <= g.edges[0].path.pathBounds.y - 2
  test "long titles wrap, cards do not":
    let th = themeByName("okabe_ito")
    var n = newNode("a", "a rather long node title that must wrap into several lines")
    let (w, h) = measureNode(n, th)
    check w <= th.wrapWidth + 2 * PadX + 1 and h > measureNode(newNode("b", "short"), th)[1] * 1.9
    var th2 = th; th2.wrapWidth = 0
    check measureNode(n, th2)[0] > w

suite "legend":
  test "entries come from the roles and edge types in use":
    var g = parseDiagram("diagram {\n legend\n node x role=exposure\n node y role=outcome\n node z\n x -> y\n x <-> z\n}").graph
    var plain = parseDiagram("diagram {\n node x role=exposure\n node y role=outcome\n node z\n x -> y\n x <-> z\n}").graph
    let off = renderGraphToSvg(plain, opts())
    let on = renderGraphToSvg(g, opts())
    check on.count("<path") > off.count("<path") + 8
    check on.len > off.len
  test "legend labels can be overridden and need no extra nodes":
    var a = parseDiagram("diagram {\n legend exposure=\"Smoking\"\n node x role=exposure\n x -> x\n}").graph
    var b = parseDiagram("diagram {\n legend\n node x role=exposure\n x -> x\n}").graph
    check renderGraphToSvg(a, opts()) != renderGraphToSvg(b, opts())
  test "legend enlarges the image below the diagram":
    var a = parseDiagram("diagram {\n legend\n node x role=exposure\n}").graph
    var b = parseDiagram("diagram {\n node x role=exposure\n}").graph
    check renderGraphToImage(a, opts()).height > renderGraphToImage(b, opts()).height + 40
  test "titles use the real bold face (wider than regular)":
    let th = themeByName("okabe_ito")
    check textWBold("Hello world", 14) > textW("Hello world", 14) * 1.05

suite "self-loop semantics":
  test "inhibition, undirected and bidirectional loops keep their markers but are routed as loops":
    let g = parseDiagram("diagram {\n a -| a\n b -- b\n c -> c\n}").graph
    check g.edges[0].kind == etInhibition and g.edges[0].isLoop and g.edges[0].effectiveRouting == rmSelfLoopArc
    check g.edges[0].effectiveMarkers.head == mkFlatBar
    check g.edges[1].effectiveMarkers == (mkNone, mkNone)
    check g.edges[2].kind == etSelfLoop and g.edges[2].effectiveMarkers.head == mkArrow
  test "arcs do not run alongside another edge when a free corridor exists":
    let g = laidOut("diagram {\n direction TB\n a -> b -> c\n a -> c\n a <-> c\n}")
    let arc = g.edgeOf("a", "c")
    var shared = 0
    for e in g.edges:
      if e == arc or e.path.len == 0: continue
      for i in 1 ..< 24:
        let q = arc.path[0].at(i / 24)
        for j in 0 .. 12:
          if dist(q, e.path[0].at(j / 12)) < 5: inc shared
    check shared < 6


suite "math typesetting":
  setup:
    discard renderGraphToSvg((var g0 = newGraph(); g0.nodes.add newNode("a"); g0), opts())   # loads the fonts
  test "bad math is reported with a readable message":
    check "unknown command \\foo" in checkMath("\\foo")
    check "missing argument" in checkMath("\\frac{a}")
    check "missing }" in checkMath("{a")
    check "without matching" in checkMath("\\left( x")
    check "unsupported environment" in checkMath("\\begin{tabular} a \\end{tabular}")
    check checkMath("x^2 + \\frac{1}{2}\\sum_{i=1}^n \\alpha_i") == ""
  test "every symbol in the tables has a real glyph in a bundled face":
    for sym in allSymbolTexts():
      var found = false
      for slot in [fsSerif, fsSerifItalic, fsMath, fsSans]:
        if glyphBoxOf(faceName(slot), int(sym.runeAt(0))).known: found = true
      check found
  test "script, double-struck and fraktur letters come from the math face":
    for tex in ["\\mathcal{L}", "\\mathbb{R}", "\\mathfrak{g}", "\\mathcal{X}"]:
      let b = typesetMath(tex, 14)
      check b.items.len == 1 and b.items[0].slot == fsMath
      check glyphBoxOf(faceName(fsMath), int(b.items[0].text.runeAt(0))).known
  test "layout invariants":
    let x = typesetMath("x", 14); let x2 = typesetMath("x^2", 14); let xi = typesetMath("x_i", 14)
    check x2.w > x.w and x2.asc > x.asc and xi.desc > x.desc
    let frac = typesetMath("\\frac{a}{b}", 14)
    check frac.asc > x.asc and frac.desc > x.desc and frac.items.len >= 3          # numerator, denominator, rule
    let sum = typesetMath("\\sum_{i=1}^{n}", 14)
    check sum.asc > 20 and sum.desc > 12                                          # limits above and below
    let sq = typesetMath("\\sqrt{x}", 14)
    check sq.w > x.w + 8 and sq.asc > x.asc
    let m = typesetMath("\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}", 14)
    check m.asc + m.desc > 2 * x.asc and m.w > 3 * x.w
    check typesetMath("\\left( \\frac{1}{2} \\right)", 14).asc > typesetMath("(x)", 14).asc
  test "spacing: relations get space, unary minus does not":
    check typesetMath("a=b", 14).w > typesetMath("ab", 14).w + 6
    check typesetMath("-a", 14).w < typesetMath("c-a", 14).w - 4
  test "text and operators stay upright":
    let b = typesetMath("\\text{if } \\sin x", 14)
    check b.items.len >= 2
  test "inline math in labels: segments, escapes and literal dollars":
    check hasMath("rate $\\alpha$") and not hasMath("cost \\$5") and not hasMath("5 $ only")
    check splitSegs("a $x$ b").len == 3
    check splitSegs("price \\$5 and $y$")[0].text == "price $5 and "
  test "a label with math is taller / wider than plain text, and plain labels are unchanged":
    let th = themeByName("okabe_ito")
    var plain = newNode("p", "Loss")
    var tall = newNode("t", "Loss")
    tall.subtitle = "$\\frac{1}{n}\\sum_{i=1}^{n} x_i$"
    check measureNode(tall, th)[1] > measureNode(plain, th)[1] + 20
    check richHeight("plain", 14) == 14 * 1.45
  test "DSL keeps LaTeX backslashes inside $...$ but still handles \\n outside":
    let g = parseDiagram("diagram {\n node a \"Top\\nBottom $\\nabla f \\neq \\nu$\" row=\"$a|b$|1\"\n}").graph
    check g.nodes[0].title == "Top\nBottom $\\nabla f \\neq \\nu$"
    check g.nodes[0].sections[0].rows[0] == CardRow(label: "$a|b$", value: "1")
  test "a literal dollar survives the DSL and is not math":
    let g = parseDiagram("diagram {\n node a \"costs \\$5\"\n}").graph
    check not hasMath(g.nodes[0].title)
  test "bad math in a DSL file fails at parse time and names the element":
    try:
      discard parseDiagram("diagram {\n node a \"$\\bogus$\"\n}")
      check false
    except ValueError as e:
      check "node 'a'" in e.msg and "bogus" in e.msg
  test "math renders to SVG and PNG; fonts are real faces":
    var g = parseDiagram("diagram \"$\\alpha$\" {\n node a \"$\\frac{\\partial \\mathcal{L}}{\\partial w}$\"\n a -> a \"$\\sigma^2$\"\n}").graph
    let svg = renderGraphToSvg(g, opts())
    var plainG = parseDiagram("diagram \"t\" {\n node a \"x\"\n a -> a \"y\"\n}").graph
    check svg.count("<use") > renderGraphToSvg(plainG, opts()).count("<use") + 3
    var g2 = parseDiagram("diagram {\n node a \"$\\sum_{i}^{n}$\"\n}").graph
    check renderGraphToImage(g2, opts()).inkPixels > 300
  test "RaTeX-style backend hook: mathBackend replaces the native typesetter":
    mathBackend = proc(latex: string, size: float): Box =
      Box(w: 10, asc: 5, desc: 1)
    check typesetMath("anything", 14).w == 10
    mathBackend = nil
    check typesetMath("x", 14).w != 10

suite "automata vocabulary":
  test "accept = double circle, start = incoming arrow inside the bounds":
    let g = laidOut("diagram {\n direction LR\n node q0 shape=circle start=true\n node q1 accept=true\n q0 -> q1\n}")
    check g.findNode("q1").effectiveShape == nsCircle and g.findNode("q1").style.doubleBorder
    let arrow = startArrow(g.findNode("q0"), g.direction)
    check arrow.len == 1 and arrow[0].p0.x < g.findNode("q0").box.x - 20
    check g.bounds.x <= arrow.pathBounds.x
  test "a self-loop never sits on the start-arrow side":
    let g = laidOut("diagram {\n direction LR\n node q0 shape=circle start=true\n q0 -> q0 \"0\"\n}")
    let b = g.findNode("q0").box
    let lb = g.edges[0].path.pathBounds
    check lb.cy < b.y or lb.cy > b.bottom                # above or below the state, not on the left (start) side
  test "start arrow is painted":
    var a = parseDiagram("diagram {\n node a start=true\n}").graph
    var b = parseDiagram("diagram {\n node a\n}").graph
    check renderGraphToSvg(a, opts()).count("<path") > renderGraphToSvg(b, opts()).count("<path")

suite "grid layout and commutative-diagram vocabulary":
  const square = """
diagram {
  layout grid
  node A "$A$" cell=0,0
  node B "$B$" cell=1,0
  node C "$C$" cell=0,1
  node D "$D$" cell=1,1
  A -> B "$f$"
  C -> D "$g$"
  A -> C "$u$"
  B -> D "$v$"
}
"""
  test "cells put nodes on shared columns and rows":
    let g = laidOut(square)
    check abs(g.findNode("A").box.cx - g.findNode("C").box.cx) < 1e-6
    check abs(g.findNode("B").box.cx - g.findNode("D").box.cx) < 1e-6
    check abs(g.findNode("A").box.cy - g.findNode("B").box.cy) < 1e-6
    check abs(g.findNode("C").box.cy - g.findNode("D").box.cy) < 1e-6
    check g.findNode("B").box.cx > g.findNode("A").box.cx + 60 and g.findNode("C").box.cy > g.findNode("A").box.cy + 60
  test "cells imply the grid layout; fractions interpolate between cells":
    let g = parseDiagram("diagram {\n node a cell=0,0\n node b cell=2,0\n node m cell=1,0\n node h cell=0.5,1\n}").graph
    check g.layoutMode == lmGrid
    var l = g
    layoutGraph(l, themeByName("okabe_ito"))
    check abs(l.findNode("h").box.cx - (l.findNode("a").box.cx + l.findNode("m").box.cx) / 2) < 1e-6
  test "a node without a cell is reported by id":
    var g = parseDiagram("diagram {\n layout grid\n node a cell=0,0\n node b\n node c\n}").graph
    try:
      layoutGraph(g, themeByName("okabe_ito"))
      check false
    except LayoutError as e:
      check "b" in e.msg and "c" in e.msg and "cell=" in e.msg
  test "arrows stop short of plain-text objects but touch boxed nodes":
    let g = laidOut(square)
    let e = g.edgeOf("A", "B")
    check e.path[0].p0.x - g.findNode("A").box.right > 3
    check g.findNode("B").box.x - e.path[^1].p3.x > 3
    let boxed = laidOut("diagram {\n layout grid\n node A shape=rect cell=0,0\n node B shape=rect cell=1,0\n A -> B\n}")
    check abs(boxed.edges[0].path[0].p0.x - boxed.findNode("A").box.right) < 1.5
  test "bend > 0 curves to the left of the direction of travel, bend < 0 to the right":
    let g = laidOut("diagram {\n layout grid\n node A cell=0,0\n node B cell=2,0\n A -> B bend=30\n B -> A bend=30\n}")
    let yChord = g.findNode("A").box.cy
    check g.edges[0].path.pathPointAt(0.5).pos.y < yChord - 15         # rightward travel: left = up on screen
    check g.edges[1].path.pathPointAt(0.5).pos.y > yChord + 15         # leftward travel: left = down
  test "side= puts the label on that side of the arrow":
    for (side, up) in [("top", true), ("bottom", false)]:
      let g = laidOut("diagram {\n layout grid\n node A cell=0,0\n node B cell=2,0\n A -> B \"label\" side=" & side & "\n}")
      let yLine = g.edges[0].path[0].p0.y
      check (g.edges[0].labelBox.cy < yLine) == up
  test "labels keep clear of other arrows":
    let g = laidOut("diagram {\n layout grid\n node X cell=1,0\n node A cell=0,1\n node P cell=1,1\n node B cell=2,1\n X -> A \"f\"\n X -> B \"g\"\n X -> P \"$\\exists!\\,\\langle f,g\\rangle$\" side=left\n P -> A\n P -> B\n}")
    let lbl = g.edgeOf("X", "P").labelBox
    for e in g.edges:
      if e.source == "X" and e.target == "P": continue
      for c in e.path:
        for i in 0 .. 40: check not lbl.contains(c.at(i / 40))
  test "marker defaults: overriding one end keeps the other end's default":
    let g = parseDiagram("diagram {\n a -> b head=twohead\n c -> d tail=hook\n e -> f head=none\n}").graph
    check g.edges[0].effectiveMarkers == (mkTwoHead, mkNone)
    check g.edges[1].effectiveMarkers == (mkArrow, mkHook)
    check g.edges[2].effectiveMarkers == (mkNone, mkNone)
    var d = newDiagram()
    let e = d.edge("a", "b").tail(mkMapsTo)
    check e.effectiveMarkers == (mkArrow, mkMapsTo)
  test "== is an undirected double line":
    let g = parseDiagram("diagram {\n a == b\n}").graph
    check g.edges[0].kind == etUndirected and g.edges[0].line == lsDouble
  test "new arrow tips and double lines paint extra geometry":
    proc paths(extra: string): int =
      var g = parseDiagram("diagram {\n layout grid\n node a cell=0,0\n node b cell=1,0\n a -> b " & extra & "\n}").graph
      renderGraphToSvg(g, opts()).count("<path")
    let base = paths("")
    check paths("head=twohead") > base
    check paths("tail=hook") > base
    check paths("tail=mapsto") > base
    check paths("style=double") > base
  test "bad grid input is explained":
    proc msg(s: string): string =
      try: discard parseDiagram(s)
      except ValueError as e: return e.msg
    check "column,row" in msg("diagram {\n node a cell=3\n}")
    check "expected one of" in msg("diagram {\n a -> b head=blob\n}")
    check "expected: layout" in msg("diagram {\n layout\n}")

suite "network plugin: shape inference":
  const resnet = """
network "block" {
  input x shape=64x56x56
  conv c1 out=64 k=3 p=1 bias=false
  batchnorm bn1
  relu r1
  conv c2 out=64 k=3 p=1 bias=false
  batchnorm bn2
  add sum
  x -> c1 -> bn1 -> r1 -> c2 -> bn2 -> sum
  x -> sum
}
"""
  proc rowOf(g: GraphIR, id, key: string): string =
    for (k, v) in g.findNode(id).metrics:
      if k == key: return v
  proc errOf(src: string): string =
    try: discard parseDiagram(src)
    except ValueError as e: return e.msg
  test "the plugin is selected by the keyword and leaves the native one alone":
    check findPlugin(resnet).name == "network"
    check findPlugin("diagram { node a }").name == "native"
  test "conv output shape, parameters and skip connection":
    let g = parseDiagram(resnet).graph
    check rowOf(g, "c1", "output") == "64×56×56"
    check rowOf(g, "c1", "params") == "36,864"                    # 3*3*64*64, no bias
    check g.title.startsWith("block") and "74k parameters" in g.title and "input 64×56×56" in g.title
    var skip = 0
    for e in g.edges:
      if e.source == "x" and e.target == "sum": check e.line == lsDashed; inc skip
      elif e.line == lsDashed: check false
    check skip == 1
    check g.findNode("sum").effectiveShape == nsCircle and g.findNode("sum").title == "$+$"
  test "LeNet shapes and the known parameter total":
    let g = parseDiagram("""network "lenet" {
  style compact
  input img shape=1x28x28
  conv c1 out=6 k=5 p=2
  relu a1
  maxpool p1 k=2
  conv c2 out=16 k=5
  relu a2
  maxpool p2 k=2
  flatten fl
  linear f1 out=120
  linear f2 out=84
  linear f3 out=10
  img -> c1 -> a1 -> p1 -> c2 -> a2 -> p2 -> fl -> f1 -> f2 -> f3
}""").graph
    var labels: seq[string]
    for e in g.edges: labels.add e.label
    check labels == @["1×28×28", "6×28×28", "6×28×28", "6×14×14", "16×10×10", "16×10×10", "16×5×5", "400", "120", "84"]
    check "61.7k parameters" in g.title             # 156 + 2416 + 48120 + 10164 + 850 = 61706
  test "transformer block: embedding, attention and feed-forward counts":
    let g = parseDiagram("""network "t" {
  input tokens shape=128
  embedding emb vocab=30000 dim=512
  attention attn heads=8
  linear ff out=2048
  add res
  tokens -> emb -> attn -> ff
  emb, attn -> res
}""").graph
    check rowOf(g, "emb", "params") == "15,360,000"
    check rowOf(g, "attn", "params") == "1,050,624"             # 4*512*512 + 4*512
    check rowOf(g, "ff", "params") == "1,050,624"               # 512*2048 + 2048
    check rowOf(g, "ff", "output") == "128×2048"
  test "concat sums the chosen axis; upsample, reshape and global pooling":
    let g = parseDiagram("""network "u" {
  input a shape=16x8x8
  input b shape=32x8x8
  concat cat axis=0
  upsample up scale=2
  globalavgpool gap
  reshape rs to=48x256
  a, b -> cat -> up -> gap
  up -> rs
}""").graph
    check "→ 48×16×16" in g.findNode("up").subtitle
    check "→ 48" in g.findNode("gap").subtitle
    check "→ 48×256" in g.findNode("rs").subtitle
  test "mismatches are errors that name the layers and the line":
    check "input shapes differ" in errOf("network {\n input a shape=3x8x8\n input b shape=4x8x8\n add s\n a, b -> s\n}")
    check "'a' is 3×8×8 but 'b' is 4×8×8" in errOf("network {\n input a shape=3x8x8\n input b shape=4x8x8\n add s\n a, b -> s\n}")
    check "does not fit" in errOf("network {\n input a shape=3x4x4\n conv c out=8 k=7\n a -> c\n}")
    check "flatten layer first" in errOf("network {\n input a shape=3x4x4\n linear l out=2\n a -> l\n}")
    check "not divisible by heads" in errOf("network {\n input a shape=10x30\n attention t heads=7\n a -> t\n}")
    check "missing shape=" in errOf("network {\n input a\n}")
    check "has no input" in errOf("network {\n input a shape=3\n linear l out=2\n}")
    check "cycle" in errOf("network {\n input a shape=4\n linear l out=4\n linear m out=4\n a -> l -> m -> l\n}")
    check "unknown layer 'zz'" in errOf("network {\n input a shape=4\n a -> zz\n}")
    check "duplicate layer id" in errOf("network {\n input a shape=4\n input a shape=4\n}")
    check "cannot reshape" in errOf("network {\n input a shape=4x4\n reshape r to=3x5\n a -> r\n}")
    check "line 3" in errOf("network {\n input a shape=3x4x4\n conv c out=8 k=9\n a -> c\n}")
  test "legend names the layer families; compact and card styles both render":
    var card = parseDiagram(resnet.replace("network \"block\" {", "network \"block\" {\n legend")).graph
    check card.legend and card.legendLabels["exposure"] == "Convolution"
    check renderGraphToSvg(card, opts()).count("<path") > 40
    var compact = parseDiagram(resnet.replace("network \"block\" {", "network \"block\" {\n style compact")).graph
    check compact.findNode("c1").effectiveShape == nsRoundedRect
    check renderGraphToImage(compact, opts()).inkPixels > 500
