## Tests for causal analysis (core/causal), its diagram bridge (core/causal_apply), the `analyze` DSL statement and the
## dagitty importer.   Run from the project root:   nim c -r tests/test_causal.nim
import std/[unittest, json, strutils, sequtils, algorithm, options]
import nimdgm

const fontPath = "fonts/DejaVuSans.ttf"

proc E(a, b: int, k = ekDirected): CEdge = CEdge(a: a, b: b, kind: k)

proc mk(names: seq[string], edges: seq[CEdge], latent: seq[string] = @[]): CausalGraph =
  var lat = newSeq[bool](names.len)
  for l in latent: lat[names.find(l)] = true
  initCausalGraph(names, edges, lat)

proc nm(cg: CausalGraph, ids: seq[int]): seq[string] =
  for i in ids: result.add cg.names[i]
  result.sort()

proc setsOf(cg: CausalGraph, x, y: string): seq[seq[string]] =
  var r: seq[seq[string]]
  for s in cg.minimalAdjustmentSets([cg.nodeId(x)], [cg.nodeId(y)]).sets: r.add cg.nm(s)
  r.sort(proc(a, b: seq[string]): int = (if a.len != b.len: cmp(a.len, b.len) else: cmp(a.join(","), b.join(","))))
  r

proc ids(cg: CausalGraph, names: varargs[string]): seq[int] =
  for n in names: result.add cg.nodeId(n)

suite "d-separation (textbook structures)":
  test "chain, fork and collider":
    let chain = mk(@["A", "B", "C"], @[E(0, 1), E(1, 2)])
    check not chain.dSeparated(chain.ids("A"), chain.ids("C"), [])
    check chain.dSeparated(chain.ids("A"), chain.ids("C"), chain.ids("B"))
    let fork = mk(@["A", "B", "C"], @[E(1, 0), E(1, 2)])
    check not fork.dSeparated(fork.ids("A"), fork.ids("C"), [])
    check fork.dSeparated(fork.ids("A"), fork.ids("C"), fork.ids("B"))
    let col = mk(@["A", "B", "C", "D"], @[E(0, 1), E(2, 1), E(1, 3)])
    check col.dSeparated(col.ids("A"), col.ids("C"), [])
    check not col.dSeparated(col.ids("A"), col.ids("C"), col.ids("B"))      # conditioning on a collider opens it
    check not col.dSeparated(col.ids("A"), col.ids("C"), col.ids("D"))      # ... or on its descendant

  test "a bidirected edge is a latent common cause: never separable":
    let cg = mk(@["A", "B", "C"], @[E(0, 1, ekBidirected), E(1, 2)])
    check not cg.dSeparated(cg.ids("A"), cg.ids("B"), cg.ids("C"))          # A <-> B can never be blocked
    check not cg.dSeparated(cg.ids("A"), cg.ids("C"), [])                   # A <-> B -> C is open ...
    check cg.dSeparated(cg.ids("A"), cg.ids("C"), cg.ids("B"))              # ... and B (arrowhead from A, tail towards C) is a non-collider

suite "adjustment sets":
  test "one confounder":
    let cg = mk(@["X", "Y", "Z"], @[E(2, 0), E(2, 1), E(0, 1)])
    check cg.setsOf("X", "Y") == @[@["Z"]]
    check cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), cg.ids("Z"))
    check not cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), [])

  test "a mediator must not be adjusted for; its descendants neither":
    let cg = mk(@["X", "M", "Y", "D", "Z"], @[E(0, 1), E(1, 2), E(1, 3), E(4, 0), E(4, 2)])
    check cg.setsOf("X", "Y") == @[@["Z"]]
    check not cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), cg.ids("Z", "M"))
    check not cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), cg.ids("Z", "D"))
    check cg.forbiddenForAdjustment(cg.ids("X"), cg.ids("Y")).len > 0

  test "adjustment criterion: a descendant of X that is NOT on a causal path to Y is allowed (weaker than the backdoor criterion)":
    let cg = mk(@["X", "Y", "D"], @[E(0, 1), E(0, 2)])
    check cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), cg.ids("D"))
    check cg.setsOf("X", "Y") == @[newSeq[string]()]

  test "M-bias: nothing to adjust, and adjusting for M is wrong":
    let cg = mk(@["X", "Y", "M", "U1", "U2"], @[E(3, 0), E(3, 2), E(4, 2), E(4, 1), E(0, 1)], @["U1", "U2"])
    check cg.setsOf("X", "Y") == @[newSeq[string]()]
    check not cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), cg.ids("M"))

  test "butterfly: the backdoor path is closed at the collider M, so {} suffices; once M is conditioned, A or B is needed too":
    let cg = mk(@["X", "Y", "M", "A", "B"], @[E(3, 0), E(3, 2), E(4, 2), E(4, 1), E(0, 1)])
    check cg.setsOf("X", "Y") == @[newSeq[string]()]
    check not cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), cg.ids("M"))
    check cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), cg.ids("M", "A"))
    check cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), cg.ids("M", "B"))

  test "alternative blocking points of one confounding chain give separate minimal sets":
    let cg = mk(@["X", "Y", "A", "B"], @[E(2, 0), E(3, 2), E(3, 1), E(0, 1)])      # X <- A <- B -> Y
    check cg.setsOf("X", "Y") == @[@["A"], @["B"]]

  test "latent confounder: no adjustment set exists":
    let cg = mk(@["X", "Y", "U"], @[E(2, 0), E(2, 1), E(0, 1)], @["U"])
    check cg.setsOf("X", "Y").len == 0
    check not cg.canonicalAdjustmentSet(cg.ids("X"), cg.ids("Y")).exists
    let cg2 = mk(@["X", "Y"], @[E(0, 1), E(0, 1, ekBidirected)])
    check cg2.setsOf("X", "Y").len == 0

  test "latent nodes can never be conditioned on":
    let cg = mk(@["X", "Y", "U"], @[E(2, 0), E(2, 1)], @["U"])
    check not cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), cg.ids("U"))

  test "no causal path at all: nothing to adjust, adjusting for a collider is still reported valid or not consistently":
    let cg = mk(@["X", "Y", "C"], @[E(0, 2), E(1, 2)])
    check cg.setsOf("X", "Y") == @[newSeq[string]()]
    check not cg.isAdjustmentSet(cg.ids("X"), cg.ids("Y"), cg.ids("C"))

  test "multiple exposures":
    let cg = mk(@["X1", "X2", "Y", "Z"], @[E(3, 0), E(3, 2), E(0, 2), E(1, 2)])
    let r = cg.minimalAdjustmentSets(cg.ids("X1", "X2"), cg.ids("Y"))
    check r.sets.len == 1 and cg.nm(r.sets[0]) == @["Z"]

suite "paths":
  test "enumeration, classification and text":
    let cg = mk(@["X", "Y", "Z", "M"], @[E(2, 0), E(2, 1), E(0, 3), E(3, 1)])
    let (ps, trunc) = cg.enumeratePaths(cg.ids("X"), cg.ids("Y"))
    check not trunc and ps.len == 2
    var texts: seq[string]
    for p in ps: texts.add cg.pathText(p) & ":" & $cg.kindOf(p)
    texts.sort()
    check texts == @["X -> M -> Y:pkCausal", "X <- Z -> Y:pkBackdoor"]

  test "colliders are reported on the path":
    let cg = mk(@["X", "Y", "C"], @[E(0, 2), E(1, 2)])
    let (ps, _) = cg.enumeratePaths(cg.ids("X"), cg.ids("Y"))
    check ps.len == 1 and cg.collidersOf(ps[0]) == cg.ids("C")
    check cg.enumeratePaths(cg.ids("X"), cg.ids("Y"), [], onlyOpen = true).paths.len == 0
    check cg.enumeratePaths(cg.ids("X"), cg.ids("Y"), cg.ids("C"), onlyOpen = true).paths.len == 1

  test "paths through a bidirected edge are marked with <->":
    let cg = mk(@["X", "Y"], @[E(0, 1, ekBidirected)])
    let (ps, _) = cg.enumeratePaths(cg.ids("X"), cg.ids("Y"))
    check cg.pathText(ps[0]) == "X <-> Y" and cg.kindOf(ps[0]) == pkBackdoor

  test "the path limit is honoured and reported":
    var edges: seq[CEdge]
    var names = @["X", "Y"]
    for i in 0 ..< 12:
      names.add "M" & $i
      edges.add E(0, names.high); edges.add E(names.high, 1)
    let cg = mk(names, edges)
    let (ps, trunc) = cg.enumeratePaths(cg.ids("X"), cg.ids("Y"), limit = 5)
    check ps.len == 5 and trunc

suite "instruments and implications":
  test "classic instrument":
    let cg = mk(@["Z", "X", "Y"], @[E(0, 1), E(1, 2), E(1, 2, ekBidirected)])
    let r = cg.instruments(cg.nodeId("X"), cg.nodeId("Y"))
    check r.items.len == 1 and r.items[0].z == 0 and r.items[0].w.len == 0

  test "a direct effect on Y, or a shared cause with Y, disqualifies":
    let direct = mk(@["Z", "X", "Y"], @[E(0, 1), E(1, 2), E(0, 2), E(1, 2, ekBidirected)])
    check direct.instruments(1, 2).items.len == 0
    let shared = mk(@["Z", "X", "Y", "U"], @[E(0, 1), E(1, 2), E(3, 0), E(3, 2)], @["U"])
    check shared.instruments(1, 2).items.len == 0

  test "conditional instrument: valid only given W":
    let cg = mk(@["Z", "X", "Y", "W"], @[E(0, 1), E(1, 2), E(3, 0), E(3, 2), E(1, 2, ekBidirected)])
    let r = cg.instruments(1, 2)
    check r.items.len == 1 and cg.names[r.items[0].z] == "Z" and cg.nm(r.items[0].w) == @["W"]
    check cg.isInstrument(1, 2, 0, cg.ids("W"))
    check not cg.isInstrument(1, 2, 0, [])

  test "implied independencies of a chain":
    let cg = mk(@["A", "B", "C"], @[E(0, 1), E(1, 2)])
    let r = cg.impliedIndependencies()
    check r.items.len == 1 and cg.names[r.items[0].a] == "A" and cg.names[r.items[0].b] == "C"
    check cg.nm(r.items[0].sets[0]) == @["B"]

  test "pairs joined through a latent cause have no implication":
    let cg = mk(@["A", "B", "U"], @[E(2, 0), E(2, 1)], @["U"])
    check cg.impliedIndependencies().items.len == 0

suite "construction errors":
  test "a directed cycle is rejected and named":
    expect CausalError: discard mk(@["A", "B", "C"], @[E(0, 1), E(1, 2), E(2, 0)])
    try: discard mk(@["A", "B", "C"], @[E(0, 1), E(1, 2), E(2, 0)])
    except CausalError as e: check "A -> B -> C -> A" in e.msg or "B -> C -> A -> B" in e.msg or "C -> A -> B -> C" in e.msg

  test "self-loops and bad ids are rejected":
    expect CausalError: discard mk(@["A"], @[E(0, 0)])
    expect CausalError: discard mk(@["A"], @[E(0, 3)])

suite "agreement with the reference implementation (dagitty), frozen answers":
  test "70 random graphs: adjustment sets, canonical set, validity, d-separation, implications, instruments":
    let golden = parseJson(readFile("tests/data/causal_golden.json"))
    check golden.len == 70
    var multi, none, condIv = 0
    for c in golden:
      let g = parseDagitty(c["dag"].getStr)
      let m = buildCausalModel(g)
      let cg = m.cg
      let ref0 = c["ref"]
      proc idsOf(js: JsonNode): seq[int] =
        for n in js: result.add cg.nodeId(n.getStr)
      # adjustment sets
      var mine: seq[seq[string]]
      for s in cg.minimalAdjustmentSets(m.exposure, m.outcome, 10_000, 5_000_000).sets: mine.add cg.nm(s)
      mine.sort(proc(a, b: seq[string]): int = (if a.len != b.len: cmp(a.len, b.len) else: cmp(a.join(","), b.join(","))))
      var theirs: seq[seq[string]]
      for s in ref0["adjustment"]: theirs.add s.mapIt(it.getStr)
      theirs.sort(proc(a, b: seq[string]): int = (if a.len != b.len: cmp(a.len, b.len) else: cmp(a.join(","), b.join(","))))
      check mine == theirs
      if theirs.len > 1: inc multi
      if theirs.len == 0: inc none
      # canonical
      let can = cg.canonicalAdjustmentSet(m.exposure, m.outcome)
      check can.exists == ref0["canonical"]["exists"].getBool
      if can.exists: check cg.nm(can.set) == ref0["canonical"]["set"].mapIt(it.getStr)
      # validity of random sets
      for i, z in c["zsets"].getElems:
        check cg.isAdjustmentSet(m.exposure, m.outcome, idsOf(z)) == ref0["isAdj"][i].getBool
      # d-separation
      for i, q in c["queries"].getElems:
        check cg.dSeparated(idsOf(q["x"]), idsOf(q["y"]), idsOf(q["z"])) == ref0["dsep"][i].getBool
      # implications
      var mineImp: seq[string]
      for it in cg.impliedIndependencies(10_000, 5_000_000).items:
        var pair = @[cg.names[it.a], cg.names[it.b]]
        pair.sort()
        var ss: seq[string]
        for s in it.sets: ss.add cg.nm(s).join(",")
        ss.sort()
        mineImp.add pair.join("|") & ":" & ss.join(";")
      mineImp.sort()
      var theirImp: seq[string]
      for it in ref0["implications"]:
        var pair = @[it[0].getStr, it[1].getStr]
        pair.sort()
        var ss: seq[string]
        for s in it[2]: ss.add s.mapIt(it.getStr).join(",")
        ss.sort()
        theirImp.add pair.join("|") & ":" & ss.join(";")
      theirImp.sort()
      check mineImp == theirImp
      # instruments (the set of instrumental nodes)
      var mineIv: seq[string]
      var anyCond = false
      if m.exposure.len == 1 and m.outcome.len == 1:
        for it in cg.instruments(m.exposure[0], m.outcome[0], 6, 10_000, 5_000_000).items:
          mineIv.add cg.names[it.z]
          if it.w.len > 0: anyCond = true
      mineIv.sort()
      check mineIv == ref0["instruments"].mapIt(it.getStr)
      if anyCond: inc condIv
    check multi >= 10 and none >= 10 and condIv >= 5          # the frozen sample really contains the hard cases

suite "dagitty importer":
  test "nodes, roles, labels, edges, groups, comments":
    let g = parseDagitty("""# a comment
dag G {
  X [exposure]  Y [outcome]
  U [latent, label="Unmeasured"]
  A [adjusted]  S [selected]
  Z
  X -> Y   // trailing comment
  U -> {X Y}
  Z <- X
  A <-> Y
}""")
    check g.title == "G"
    check g.findNode("X").role == nrExposure and g.findNode("Y").role == nrOutcome
    check g.findNode("U").role == nrLatent and g.findNode("U").title == "Unmeasured"
    check g.findNode("A").role == nrAdjusted
    check g.findNode("S").role == nrAdjusted and g.findNode("S").style.badge == "S"
    check g.findNode("Z").role == nrObserved
    var ops: seq[string]
    for e in g.edges: ops.add e.source & ($e.kind).replace("et", "") & e.target
    check ops == @["XDirectedY", "UDirectedX", "UDirectedY", "XDirectedZ", "ABidirectionalY"]

  test "chains, quoted names, one-letter attributes and semicolons":
    let g = parseDagitty("dag { \"Blood pressure\" [e]; Outcome [o]; \"Blood pressure\" -> M -> Outcome }")
    check g.findNode("Blood pressure").role == nrExposure and g.findNode("Outcome").role == nrOutcome
    check g.edges.len == 2

  test "every node positioned: the author's layout is used (y points down); otherwise the layered layout":
    let g = parseDagitty("dag { A [pos=\"0,0\"] B [pos=\"1,0\"] C [pos=\"0.5,1\"] A -> C B -> C }")
    check g.findNode("A").fixed.isSome and g.findNode("C").fixed.get.y > g.findNode("A").fixed.get.y
    check g.findNode("B").fixed.get.x > g.findNode("A").fixed.get.x
    let h = parseDagitty("dag { A [pos=\"0,0\"] B A -> B }")
    check h.findNode("A").fixed.isNone

  test "detection: dag/pdag/mag/pag, optional name; native diagrams are left alone":
    check findPlugin("dag { A -> B }").name == "dagitty"
    check findPlugin("  dag mymodel { A -> B }").name == "dagitty"
    check findPlugin("# header\ndag \"my model\" {\n A -> B\n}").name == "dagitty"
    check findPlugin("diagram \"t\" { node a }").name == "native"
    check findPlugin("graph { node a }").name == "native"

  test "errors name the line and the reason":
    template msgOf(src: string): string =
      var m = ""
      try: discard parseDagitty(src)
      except ValueError as e: m = e.msg
      m
    check "line 2" in msgOf("dag {\n A @-> B\n}")
    check "partially directed" in msgOf("dag {\n A @-> B\n}")
    check "only 'dag'" in msgOf("pdag { A -> B }")
    check "missing closing" in msgOf("dag { A -> B")
    check "unterminated string" in msgOf("dag { \"A -> B }")
    check "bad pos" in msgOf("dag { A [pos=\"x,y\"] B [pos=\"1,1\"] A -> B }")
    check "unexpected character" in msgOf("dag { A -> B $ }")

suite "analyze statement (native DSL)":
  const base = "diagram \"t\" {\n node X role=exposure\n node Y role=outcome\n node Z\n Z -> X, Y\n X -> Y\n"
  test "forms":
    let g = parseDiagramText(base & " analyze paths adjustment set=2 instruments\n analyze dsep X, Z vs Y given Z\n analyze implications\n analyze all\n}")
    var kinds: seq[AnalysisKind]
    for r in g.analyses: kinds.add r.kind
    check kinds == @[akPaths, akAdjustment, akInstruments, akDsep, akImplications, akPaths, akAdjustment, akInstruments]
    check g.analyses[1].index == 2
    check g.analyses[3].xs == @["X", "Z"] and g.analyses[3].ys == @["Y"] and g.analyses[3].zs == @["Z"]

  test "errors carry the line number and say what is wrong":
    template msgOf(src: string): string =
      var m = ""
      try: discard parseDiagramText(src)
      except ValueError as e: m = e.msg
      m
    check "line 7" in msgOf(base & " analyze nonsense\n}") and "unknown analysis" in msgOf(base & " analyze nonsense\n}")
    check "set=N belongs after" in msgOf(base & " analyze set=2\n}")
    check "unknown node 'Q'" in msgOf(base & " analyze dsep Q vs Y\n}")
    check "role=exposure" in msgOf("diagram { node A\n node B\n A -> B\n analyze paths\n}")
    check "cycle" in msgOf("diagram { node A role=exposure\n node B role=outcome\n A -> B\n B -> A\n analyze paths\n}")
    check "undirected" in msgOf("diagram { node A role=exposure\n node B role=outcome\n A -- B\n analyze paths\n}")
    check "exactly one exposure" in msgOf("diagram { node A role=exposure\n node C role=exposure\n node B role=outcome\n A -> B\n analyze instruments\n}")

suite "analyses on the diagram":
  proc run(src: string, gray = false): GraphIR =
    var (g, _) = parseToGraph(src)
    g.applyAnalyses(gray)
    g

  const confounded = "diagram \"c\" {\n node X role=exposure\n node Y role=outcome\n node Z\n node M\n Z -> X, Y\n X -> M -> Y\n analyze paths adjustment\n}"

  test "causal paths turn green and solid, biasing paths vermillion and dashed":
    let g = run(confounded)
    var causalEdges, biasEdges = 0
    for e in g.edges:
      if e.color.isSome and e.color.get == parseColor("#009E73"):
        inc causalEdges
        check e.line == lsSolid and e.width > 2
      if e.color.isSome and e.color.get == parseColor("#D55E00"):
        inc biasEdges
        check e.line == lsDashed
    check causalEdges == 2 and biasEdges == 2

  test "the chosen adjustment set is marked with a double blue border and a tag":
    let g = run(confounded)
    check g.findNode("Z").style.doubleBorder and g.findNode("Z").style.badge == "adj"
    check g.findNode("Z").style.stroke.get == parseColor("#0072B2")
    check not g.findNode("M").style.doubleBorder

  test "the legend gets the matching entries":
    let g = run(confounded)
    var labels: seq[string]
    for x in g.legendExtras: labels.add x.label
    check labels == @["Causal path", "Open biasing path", "Adjustment set"]
    check g.legend

  test "the report states the facts":
    let rep = run(confounded).analysisReport
    check "exposure: X   outcome: Y" in rep
    check "X -> M -> Y" in rep
    check "X <- Z -> Y    [backdoor]" in rep
    check "1. {Z}" in rep

  test "grayscale themes keep the distinction by line style, not hue":
    let g = run(confounded, gray = true)
    for e in g.edges:
      if e.color.isSome:
        check e.color.get.r == e.color.get.g and e.color.get.g == e.color.get.b
    check g.edges.anyIt(it.line == lsDashed)

  test "analyses run once; a second call changes nothing":
    var g = run(confounded)
    let rep = g.analysisReport
    let n = g.legendExtras.len
    g.applyAnalyses()
    check g.analysisReport == rep and g.legendExtras.len == n

  test "M-bias: conditioned collider is explained":
    check parseDagitty("dag m { X -> Y }").analyses.len == 0     # a dagitty graph carries no analyses of its own
    var h = parseDagitty("dag m { U1 [latent] U2 [latent] M [adjusted] X [exposure] Y [outcome] U1 -> X U1 -> M U2 -> M U2 -> Y X -> Y }")
    h.addAnalyses(["paths", "adjustment"])
    h.applyAnalyses()
    check "collider M is open" in h.analysisReport
    check "NOT a valid adjustment set" in h.analysisReport
    check "(no adjustment needed" in h.analysisReport

  test "mediator conditioned: the report explains why the set is invalid":
    var h = parseDagitty("dag m { X [exposure] Y [outcome] M [adjusted] X -> M -> Y }")
    h.addAnalyses(["adjustment"])
    h.applyAnalyses()
    check "lies on a causal path (mediator)" in h.analysisReport

  test "unblockable path is shown when no adjustment set exists":
    let rep = run("diagram \"u\" {\n node X role=exposure\n node Y role=outcome\n node U role=latent\n U -> X, Y\n X -> Y\n analyze adjustment\n}").analysisReport
    check "none: no set of observed variables" in rep and "X <- U -> Y" in rep

  test "instruments are tagged IV":
    let g = run("diagram \"i\" {\n node Z\n node X role=exposure\n node Y role=outcome\n Z -> X -> Y\n X <-> Y\n analyze instruments\n}")
    check g.findNode("Z").style.badge == "IV" and g.findNode("Z").style.doubleBorder
    check "Z  (unconditional)" in g.analysisReport

  test "dsep report lists an open path when connected":
    let rep = run("diagram \"d\" {\n node A\n node B\n node C\n A -> B -> C\n analyze dsep A vs C\n analyze dsep A vs C given B\n}").analysisReport
    check "FALSE (d-connected)" in rep and "open path: A -> B -> C" in rep
    check "TRUE (d-separated" in rep

  test "self-loops are ignored with a note":
    let rep = run("diagram \"s\" {\n node X role=exposure\n node Y role=outcome\n X -> Y\n X -> X\n analyze paths\n}").analysisReport
    check "self-loop on 'X' ignored" in rep

suite "end to end":
  test "analyzeDiagram works on dagitty text and on native text without rendering":
    let rep = analyzeDiagram("dag { X [exposure] Y [outcome] Z Z -> X Z -> Y X -> Y }", ["adjustment"])
    check "1. {Z}" in rep
    expect ValueError: discard analyzeDiagram("dag { X -> Y }")                 # nothing requested
    expect ValueError: discard analyzeDiagram("dag { X -> Y }", ["bogus"])

  test "analysed diagrams render to PNG, SVG and PDF; highlight colours reach the output":
    let src = "diagram \"c\" {\n node X role=exposure\n node Y role=outcome\n node Z\n Z -> X, Y\n X -> Y\n analyze paths adjustment\n}"
    let svg = renderDiagramToSvg(src, fontPath)
    check "rgb(213,94,0)" in svg and "rgb(0,158,115)" in svg          # vermillion biasing path, green causal path
    let img = renderDiagramToImage(src, fontPath)
    check img.width > 100 and img.height > 100
    check renderDiagramToPdf(src, fontPath).startsWith("%PDF-1.4")

  test "a dagitty graph with analyses renders (author layout + highlights + legend)":
    var (g, post) = parseToGraph("dag { X [exposure,pos=\"0,0\"] Y [outcome,pos=\"2,0\"] Z [pos=\"1,-1\"] Z -> X Z -> Y X -> Y }")
    g.addAnalyses(["all"])
    var o = defaultOptions()
    o.fontPath = fontPath
    let svg = renderGraphToSvg(g, o, post)
    check "rgb(213,94,0)" in svg
    check g.legendExtras.len >= 2

  test "causal analysis does not disturb diagrams without it":
    var (g, post) = parseToGraph("diagram \"plain\" {\n node A\n node B\n A -> B\n}")
    var o = defaultOptions()
    o.fontPath = fontPath
    check "rgb(213,94,0)" notin renderGraphToSvg(g, o, post)
    check g.analysisReport.len == 0
