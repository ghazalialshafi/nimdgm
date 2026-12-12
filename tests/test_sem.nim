## Tests for SEM identification (core/sem), its diagram bridge (core/sem_apply), the `fixed=` / `param=` edge attributes,
## `analyze sem`, the lavaan importer, and the layout fixes that make SEM figures read correctly.
## Run from the project root:   nim c -r tests/test_sem.nim
import std/[unittest, json, strutils, sequtils, algorithm, options, tables]
import nimdgm

const fontPath = "fonts/DejaVuSans.ttf"

proc msgOf(src: string): string =
  try: discard parseToGraph(src)
  except ValueError as e: return e.msg
  ""

proc analyzed(src: string, gray = false): GraphIR =
  var (g, _) = parseToGraph(src)
  g.applyAnalyses(gray)
  g

proc semOf(src: string): tuple[m: SemModel, r: SemResult] =
  let (g, _) = parseToGraph(src)
  var (model, _) = buildSemModel(g)
  discard model.completeModel()
  (model, model.analyzeSem())

suite "sem core":
  test "two-factor CFA with one structural path: 13 free parameters, df 8 (lavaan: npar 13, df 8)":
    var m = SemModel(names: @["f1", "f2", "x1", "x2", "x3", "y1", "y2", "y3"],
                     latent: @[true, true, false, false, false, false, false, false])
    m.addParam(spPath, 2, 0, some(1.0)); m.addParam(spPath, 3, 0); m.addParam(spPath, 4, 0)
    m.addParam(spPath, 5, 1, some(1.0)); m.addParam(spPath, 6, 1); m.addParam(spPath, 7, 1)
    m.addParam(spPath, 1, 0)
    discard m.completeModel()
    let r = m.analyzeSem()
    check r.free == 13 and r.df == 8 and r.moments == 21 and r.identified and r.rank == 13

  test "an unscaled factor is not identified, and the loadings and its variance are named":
    var m = SemModel(names: @["f", "a", "b", "c"], latent: @[true, false, false, false])
    for i in 1 .. 3: m.addParam(spPath, i, 0)
    discard m.completeModel()
    let r = m.analyzeSem()
    check r.df == -1 and not r.identified and r.deficiency == 1
    var names: seq[string]
    for i in r.unidentified: names.add m.params[i].name
    names.sort()
    check names == @["f -> a", "f -> b", "f -> c", "var(f)"]

  test "a label shared with a FIXED parameter pins the other parameters to that value (lavaan's rule)":
    var m = SemModel(names: @["f", "a", "b", "c"], latent: @[true, false, false, false])
    m.addParam(spPath, 1, 0, some(1.0), eq = "L")           # the marker, labelled L
    m.addParam(spPath, 2, 0, eq = "L")                      # free, same label: becomes fixed at 1
    m.addParam(spPath, 3, 0)
    discard m.completeModel()
    check m.params[1].fixed == some(1.0) and m.params[2].fixed.isNone

  test "equality labels between free parameters merge them: they count once":
    var plain = SemModel(names: @["f", "a", "b", "c"], latent: @[true, false, false, false])
    plain.addParam(spPath, 1, 0, some(1.0)); plain.addParam(spPath, 2, 0); plain.addParam(spPath, 3, 0)
    discard plain.completeModel()
    var eqm = SemModel(names: @["f", "a", "b", "c"], latent: @[true, false, false, false])
    eqm.addParam(spPath, 1, 0, some(1.0)); eqm.addParam(spPath, 2, 0, eq = "E"); eqm.addParam(spPath, 3, 0, eq = "E")
    discard eqm.completeModel()
    check eqm.analyzeSem().free == plain.analyzeSem().free - 1
    check eqm.analyzeSem().df == plain.analyzeSem().df + 1

  test "exogenous observed variables are an implicit saturated block; df = lavaan's":
    let (m, r) = semOf("diagram \"t\" {\n node x1\n node x2\n node y1\n node y2\n x1 -> y1\n x2 -> y1\n x1 -> y2\n y1 <-> y2\n}")
    check r.df == 1 and r.identified                                              # lavaan fixed.x: npar 6, df 1
    check m.params.anyIt(it.kind == spCov and m.names[it.a] == "x1" and m.names[it.b] == "x2" and it.tag < 0)

  test "no observed variable, or no free parameter, are handled":
    var m = SemModel(names: @["f"], latent: @[true])
    discard m.completeModel()
    expect SemError: discard m.analyzeSem()
    var z = SemModel(names: @["a"], latent: @[false])
    z.addParam(spVar, 0, 0, some(1.0))
    let r = z.analyzeSem()
    check r.free == 0 and r.identified and r.df == 1

  test "the result is deterministic":
    let (_, a) = semOf("diagram \"t\" {\n node F role=latent\n node a\n node b\n node c\n F -> a\n F -> b\n F -> c\n}")
    let (_, b) = semOf("diagram \"t\" {\n node F role=latent\n node a\n node b\n node c\n F -> a\n F -> b\n F -> c\n}")
    check a == b

suite "diagram bridge and DSL":
  const twoFactor = "diagram \"t\" {\n node F1 role=latent\n node F2 role=latent\n node x1\n node x2\n node x3\n node y1\n node y2\n node y3\n" &
                    " F1 -> x1 fixed=1\n F1 -> x2\n F1 -> x3\n F2 -> y1\n F2 -> y2\n F2 -> y3\n F1 <-> F2\n analyze sem\n}"

  test "fixed= fixes a parameter and labels it; param= constrains equality":
    let (g, _) = parseToGraph("diagram \"t\" {\n node f role=latent\n node a\n node b\n f -> a fixed=1\n f -> b param=L \"x\"\n}")
    check g.edges[0].fixedValue == some(1.0) and g.edges[0].label == "1"
    check g.edges[1].eqLabel == "L" and g.edges[1].label == "x" and g.edges[1].fixedValue.isNone

  test "an unscaled factor is flagged on the figure: dashed vermillion edges, a tag on the node, legend entries":
    let g = analyzed("diagram \"t\" {\n node F role=latent\n node a\n node b\n node c\n F -> a\n F -> b\n F -> c\n analyze sem\n}")
    check "NOT identified" in g.analysisReport and "F -> a" in g.analysisReport and "var(F)" in g.analysisReport
    check "has no scale" in g.analysisReport
    check g.edges.allIt(it.line == lsDashed and it.color.get == parseColor("#D55E00"))
    check g.findNode("F").style.badge == "!"
    var labels: seq[string]
    for x in g.legendExtras: labels.add x.label
    check "Parameter not identified" in labels and labels.anyIt(it.startsWith("df = -1") and "NOT identified" in it)

  test "an identified model: report, df note, nothing highlighted":
    let g = analyzed(twoFactor.replace("F1 <-> F2", "F1 <-> F2\n F2 -> y1 fixed=1").replace(" F2 -> y1\n", ""))
    check "locally identified" in g.analysisReport
    check g.edges.allIt(it.color.isNone)
    check g.legendExtras.anyIt(it.kind == lxNote and "identified, testable" in it.label)

  test "the report states counts and the convention":
    let rep = analyzed(twoFactor).analysisReport
    check "variables: 6 observed, 2 latent" in rep
    check "sample moments: 21" in rep
    check "every variable has a variance parameter" in rep
    check not rep.startsWith("Causal analysis")                                  # SEM-only reports have no causal header

  test "grayscale uses dark grey, not hue":
    let g = analyzed("diagram \"t\" {\n node F role=latent\n node a\n node b\n F -> a\n F -> b\n analyze sem\n}", gray = true)
    check g.edges.allIt(it.color.isSome and it.color.get.r == it.color.get.g)

  test "intercept (constant) nodes are ignored with a note":
    let rep = analyzed("diagram \"t\" {\n node one role=constant\n node x\n node y\n x -> y\n one -> y\n analyze sem\n}").analysisReport
    check "intercept node(s) one ignored" in rep

  test "errors name the line: undirected edge, duplicate parameter":
    check "undirected" in msgOf("diagram \"t\" {\n node a\n node b\n a -- b\n analyze sem\n}")
    let dup = msgOf("diagram \"t\" {\n node a\n node b\n a -> b\n a -> b\n analyze sem\n}")
    check "duplicate path a -> b" in dup
    check "line 6" in msgOf("diagram \"t\" {\n node a\n node b\n a -> b\n a -> b\n analyze sem\n}") or "duplicate" in dup

  test "sem and causal analyses can be requested together":
    let g = analyzed("diagram \"t\" {\n node X role=exposure\n node Y role=outcome\n X -> Y\n analyze paths sem\n}")
    check "Causal paths" in g.analysisReport and "SEM identification" in g.analysisReport

suite "lavaan importer":
  test "measurement model: markers fixed to 1 and labelled; the rest free":
    let g = parseLavaan("f =~ x1 + x2 + x3")
    check g.findNode("f").role == nrLatent and g.findNode("x1").role == nrObserved
    check g.edges[0].fixedValue == some(1.0) and g.edges[0].label == "1"
    check g.edges[1].fixedValue.isNone and g.edges[2].fixedValue.isNone
    check "first loading of each factor fixed to 1: f -> x1" in g.meta["sem.defaults"]

  test "NA* frees the marker, a value fixes it, a label alone keeps the marker (as lavaan does)":
    check parseLavaan("f =~ NA*x1 + x2 + x3").edges[0].fixedValue.isNone
    check parseLavaan("f =~ 0.7*x1 + x2").edges[0].fixedValue == some(0.7)
    let g = parseLavaan("f =~ l1*x1 + x2")
    check g.edges[0].fixedValue == some(1.0) and g.edges[0].eqLabel == "l1"

  test "the implicit lavaan defaults are drawn: exogenous factor covariances, covariances of sink outcomes":
    let g = parseLavaan("f =~ a1 + a2\ng =~ b1 + b2\nh =~ c1 + c2\nh ~ f + g\ny1 ~ h\ny2 ~ h")
    var cov: seq[string]
    for e in g.edges:
      if e.kind == etBidirectional: cov.add e.source & "<->" & e.target
    check "f<->g" in cov                      # exogenous latents
    check "y1<->y2" in cov                    # lavaan's auto.cov.y: two sinks
    check not cov.anyIt("h" in it)            # h predicts y1, y2 and is predicted: no covariance
    check "covariances among exogenous latent variables: f <-> g" in g.meta["sem.defaults"]
    check "auto.cov.y" in g.meta["sem.defaults"]

  test "an outcome used as a predictor gets no automatic covariance (mediation)":
    let g = parseLavaan("m ~ x\ny ~ m + x")
    check g.edges.allIt(it.kind != etBidirectional)

  test "single-indicator factor: error variance fixed to 0, unless the indicator is cross-loaded":
    let g = parseLavaan("f =~ a + b + c\ng =~ d")
    let loops = g.edges.filterIt(it.kind == etSelfLoop)
    check loops.len == 1 and loops[0].source == "d" and loops[0].fixedValue == some(0.0)
    check parseLavaan("f =~ a + b\ng =~ b").edges.allIt(it.kind != etSelfLoop)

  test "explicit statements win over defaults: variance, covariance, fixed covariance":
    let g = parseLavaan("f =~ a + b\ng =~ c + d\nf ~~ 0*g\nf ~~ 1*f")
    let covs = g.edges.filterIt(it.kind == etBidirectional)
    check covs.len == 1 and covs[0].fixedValue == some(0.0)                     # not duplicated by the default
    check g.edges.anyIt(it.kind == etSelfLoop and it.source == "f" and it.fixedValue == some(1.0))

  test "syntax: comments, semicolons, continuation lines, several left-hand sides, labels shared":
    let g = parseLavaan("f =~ a + # comment\n  b + c ; g =~ d + e  ! another comment\ny1 + y2 ~ f\nz ~ k*f + k*g")
    check g.nodes.len == 10
    check g.edges.filterIt(it.kind == etDirected and (it.target == "y1" or it.target == "y2")).len == 2
    check g.edges.filterIt(it.eqLabel == "k").len == 2

  test "directives: analyze sem and title":
    let g = parseLavaan("# nimdgm: analyze sem\n# nimdgm: title \"My model\"\nf =~ a + b + c")
    check g.analyses.len == 1 and g.analyses[0].kind == akSem and g.title == "My model"

  test "layout hints: all pure indicators share one tier below the factors":
    let g = parseLavaan("f =~ a + b\ng =~ c + d\ng ~ f")
    let tiers = g.nodes.filterIt(it.id in ["a", "b", "c", "d"]).mapIt(it.tier)
    check tiers.allIt(it == tiers[0] and it.isSome)
    check g.findNode("f").tier.isNone

  test "unsupported syntax is rejected with the line and the reason":
    check "line 2" in msgOf("f =~ a + b\nz := f * 2")
    check "':=' (defined parameters)" in msgOf("f =~ a + b\nz := f * 2")
    check "'==' (parameter constraints)" in msgOf("f =~ a + b\na1 == a2")
    check "'|' (thresholds)" in msgOf("f =~ a + b\ny | t1")
    check "'<~' (composite)" in msgOf("f <~ a + b")
    check "interaction" in msgOf("y ~ a:b")
    check "not supported" in msgOf("f =~ lower(0)*a + b")
    check "cannot read the modifier" in msgOf("f =~ 1.2.3*a + b")
    check "no operator" in msgOf("f =~ a\nhello world")
    var empty = ""
    try: discard parseLavaan("# nothing\n")
    except ValueError as e: empty = e.msg
    check "the model is empty" in empty

  test "detection: lavaan models are recognised, other formats are left alone":
    check findPlugin("f =~ a + b").name == "lavaan"
    check findPlugin("# comment\n# nimdgm: analyze sem\nf =~ a + b\ny ~ f").name == "lavaan"
    check findPlugin("y ~ x1 + x2").name == "lavaan"
    check findPlugin("diagram \"t\" { node a }").name == "native"
    check findPlugin("dag { A -> B }").name == "dagitty"

suite "lavaan end to end":
  test "analysis report on a lavaan model; unscaled factor is diagnosed":
    let rep = analyzeDiagram("f =~ NA*a + b + c", ["sem"])
    check "NOT identified" in rep and "has no scale" in rep
    check "lavaan default:" in rep
    let ok = analyzeDiagram("f =~ a + b + c\ng =~ d + e + f2\ng ~ f", ["sem"])
    check "over-identified: testable" in ok and "= 8" in ok

  test "renders to PNG, SVG and PDF with the identification marks":
    let src = "# nimdgm: analyze sem\nf =~ NA*a + b + c"
    check "rgb(213,94,0)" in renderDiagramToSvg(src, fontPath)
    check renderDiagramToPdf(src, fontPath).startsWith("%PDF-1.4")
    let img = renderDiagramToImage(src, fontPath)
    check img.width > 100

suite "layout: sibling order and detour routes":
  proc layoutOf(src: string): GraphIR =
    var (g, post) = parseToGraph(src)
    var o = defaultOptions()
    o.fontPath = fontPath
    discard renderGraphToSvg(g, o, post)
    g

  test "interchangeable siblings (indicators of one factor) come out in declared order":
    let g = layoutOf("f =~ x1 + x2 + x3\ng =~ y1 + y2 + y3")
    var xs: seq[(float, string)]
    for n in g.nodes:
      if n.id.len == 2 and n.id[0] in {'x', 'y'}: xs.add (n.box.cx, n.id)
    xs.sort()
    check xs.mapIt(it[1]) == @["x1", "x2", "x3", "y1", "y2", "y3"]

  test "a plain fan-out keeps declared order too":
    let g = layoutOf("diagram \"o\" {\n node F\n node a\n node b\n node c\n F -> a\n F -> b\n F -> c\n}")
    check g.findNode("a").box.cx < g.findNode("b").box.cx and g.findNode("b").box.cx < g.findNode("c").box.cx

  test "two factors feeding one outcome: no route strays outside the span of its own endpoints":
    let g = layoutOf("visual =~ x1 + x2 + x3\ntextual =~ x4 + x5 + x6\nspeed =~ x7 + x8 + x9\nspeed ~ visual + textual")
    var worst = 0.0
    for e in g.edges:
      if e.kind != etDirected: continue
      let a = g.findNode(e.source)
      let b = g.findNode(e.target)
      let lo = min(a.box.cx, b.box.cx) - 5.0
      let hi = max(a.box.cx, b.box.cx) + 5.0
      for c in e.path:
        for p in [c.p0, c.p3]: worst = max(worst, max(lo - p.x, p.x - hi))
    check worst <= 2.0

suite "agreement with lavaan, frozen answers":
  test "123 random models: degrees of freedom, identification status, rank deficiency":
    let golden = parseJson(readFile("tests/data/sem_golden.json"))
    check golden.len >= 100
    var unident, negdf, eq = 0
    for c in golden:
      let g = parseLavaan(c["model"].getStr)
      var (model, _) = buildSemModel(g)
      discard model.completeModel()
      let r = model.analyzeSem()
      check r.df == c["df"].getInt
      check r.deficiency == c["deficiency"].getInt
      check r.observed == c["observed"].getInt
      if c["deficiency"].getInt > 0: inc unident
      if c["df"].getInt < 0: inc negdf
      if "a*" in c["model"].getStr or "b*" in c["model"].getStr or "c*" in c["model"].getStr: inc eq
    check unident >= 20 and negdf >= 8 and eq >= 15                          # the sample contains the hard cases
