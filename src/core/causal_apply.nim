# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Runs the causal analyses requested on a diagram (`analyze ...` in the DSL, or added by the CLI), restyles the diagram
## so the result is visible, and writes a plain-text report.
##
## What the figure shows (the meaning survives grayscale printing and colour-vision deficiency because every
## highlight also differs in line style or border, never in hue alone):
##   causal path            thick solid green        every directed path exposure -> outcome
##   open biasing path      thick DASHED vermillion  non-causal paths that are open given the current conditioning
##   adjustment set         double blue border + tag the nodes of the chosen minimal adjustment set
##   instrument             double purple border + "IV"
## "Currently conditioned" means the nodes with role=adjusted (they stay conditioned, e.g. selection or a design choice).
import std/[strutils, options, tables]
import ../engine/color
import ir, causal, sem, sem_apply

type
  CausalModel* = object
    cg*: CausalGraph
    edgeOf*: seq[int]               ## causal-graph edge index -> diagram edge index
    notes*: seq[string]
    exposure*, outcome*, conditioned*, latent*: seq[int]

  Look = object
    causal, bias, adjust, iv: Color
    width: float
    gray: bool

proc ids(g: GraphIR): seq[string] =
  for n in g.nodes: result.add n.id

proc buildCausalModel*(g: GraphIR): CausalModel =
  ## Raises CausalError (a ValueError) for undirected edges or directed cycles.
  var names: seq[string]
  var lat: seq[bool]
  var index = initTable[string, int]()
  for i, n in g.nodes:
    names.add n.id; lat.add (n.role == nrLatent); index[n.id] = i
    case n.role
    of nrExposure: result.exposure.add i
    of nrOutcome: result.outcome.add i
    of nrAdjusted: result.conditioned.add i
    of nrLatent: result.latent.add i
    else: discard
  var edges: seq[CEdge]
  for i, e in g.edges:
    let a = index[e.source]
    let b = index[e.target]
    case e.kind
    of etDirected, etInhibition:
      edges.add CEdge(a: a, b: b, kind: ekDirected, tag: i); result.edgeOf.add i
    of etBidirectional:
      edges.add CEdge(a: a, b: b, kind: ekBidirected, tag: i); result.edgeOf.add i
    of etSelfLoop:
      result.notes.add "self-loop on '" & e.source & "' ignored (a variable cannot cause itself in a causal DAG)"
    of etUndirected:
      raise newException(CausalError, "edge '" & e.source & " -- " & e.target &
        "' is undirected: causal analysis needs directed (->) or latent-common-cause (<->) edges")
  result.cg = initCausalGraph(names, edges, lat)

proc analysisProblem*(g: GraphIR, r: AnalysisRequest): string =
  ## "" when the request can run on this diagram, else the reason (used at parse time and again before running).
  var nx, ny = 0
  for n in g.nodes:
    if n.role == nrExposure: inc nx
    if n.role == nrOutcome: inc ny
  case r.kind
  of akPaths, akAdjustment, akInstruments:
    if nx == 0 or ny == 0:
      return "needs a node with role=exposure and a node with role=outcome (found " & $nx & " exposure, " & $ny & " outcome)"
    if r.kind == akInstruments and (nx != 1 or ny != 1):
      return "instruments are defined for exactly one exposure and one outcome (found " & $nx & " and " & $ny & ")"
  of akDsep:
    if r.xs.len == 0 or r.ys.len == 0: return "expected: analyze dsep X [, X2] vs Y [, Y2] [given Z [, Z2]]"
    for lst in [r.xs, r.ys, r.zs]:
      for nm in lst:
        if g.findNode(nm).isNil:
          return "unknown node '" & nm & "' (nodes: " & g.ids.join(", ") & ")"
  of akImplications, akSem: discard

# ---------------------------------------------------------------- styling
proc lookFor(grayscale: bool): Look =
  if grayscale:
    Look(causal: parseColor("#000000"), bias: parseColor("#333333"), adjust: parseColor("#000000"),
         iv: parseColor("#000000"), width: 3.0, gray: true)
  else:
    Look(causal: parseColor("#009E73"), bias: parseColor("#D55E00"), adjust: parseColor("#0072B2"),
         iv: parseColor("#CC79A7"), width: 3.0, gray: false)

proc styleEdge(e: Edge, c: Color, w: float, dashed: bool) =
  e.color = some(c)
  e.width = w
  if dashed: e.line = lsDashed

proc markNode(n: Node, stroke: Color, badge: string) =
  n.style.stroke = some(stroke)
  n.style.doubleBorder = true
  n.style.strokeWidth = max(n.style.strokeWidth, 2.6)
  if n.style.badge.len == 0: n.style.badge = badge

proc addExtra(g: var GraphIR, x: LegendExtra) =
  for e in g.legendExtras:
    if e.label == x.label: return
  g.legendExtras.add x
  g.legend = true

# ---------------------------------------------------------------- report helpers
proc nm(m: CausalModel, ids: openArray[int]): string =
  var parts: seq[string]
  for i in ids: parts.add m.cg.names[i]
  parts.join(", ")

proc setText(m: CausalModel, ids: openArray[int]): string = "{" & m.nm(ids) & "}"

proc plural(n: int, one, many: string): string = (if n == 1: one else: many)

proc interior(p: CPath): seq[int] =
  if p.nodes.len > 2: result = p.nodes[1 ..< p.nodes.high]

proc pathLine(m: CausalModel, p: CPath, z: openArray[int]): string =
  result = "  " & m.cg.pathText(p)
  var notes: seq[string]
  case m.cg.kindOf(p)
  of pkCausal: discard
  of pkBackdoor: notes.add "backdoor"
  of pkOther: notes.add "non-causal"
  var opened: seq[int]
  for c in m.cg.collidersOf(p): opened.add c
  if opened.len > 0: notes.add "collider " & m.nm(opened) & " is open because it (or a descendant) is conditioned on"
  if notes.len > 0: result.add "    [" & notes.join("; ") & "]"

# ---------------------------------------------------------------- the analyses
proc runPaths(g: var GraphIR, m: CausalModel, look: Look, rep: var seq[string]) =
  let cg = m.cg
  let (allOpen, t1) = cg.enumeratePaths(m.exposure, m.outcome, [], onlyOpen = true)
  var causalPaths: seq[CPath]
  for p in allOpen:
    if cg.kindOf(p) == pkCausal: causalPaths.add p
  let (openNow, t2) = cg.enumeratePaths(m.exposure, m.outcome, m.conditioned, onlyOpen = true)
  var bias: seq[CPath]
  for p in openNow:
    if cg.kindOf(p) != pkCausal: bias.add p
  let cond = if m.conditioned.len > 0: " given " & m.setText(m.conditioned) else: " (nothing conditioned on)"
  rep.add "Causal paths " & m.nm(m.exposure) & " -> " & m.nm(m.outcome) & " (" & $causalPaths.len & "):"
  if causalPaths.len == 0: rep.add "  none: " & m.nm(m.exposure) & " has no effect on " & m.nm(m.outcome) & " in this model"
  for p in causalPaths:
    var line = "  " & cg.pathText(p)
    var blocked: seq[int]
    for v in p.interior:
      if v in m.conditioned: blocked.add v
    if blocked.len > 0: line.add "    [blocked: conditioning on " & m.nm(blocked) & "]"
    rep.add line
  rep.add "Open biasing paths" & cond & " (" & $bias.len & "):"
  if bias.len == 0: rep.add "  none"
  for p in bias: rep.add pathLine(m, p, m.conditioned)
  if t1 or t2: rep.add "  (path list truncated: too many paths to enumerate)"
  for p in causalPaths:
    for ei in p.edges: styleEdge(g.edges[m.edgeOf[ei]], look.causal, look.width, false)
  for p in bias:
    for ei in p.edges: styleEdge(g.edges[m.edgeOf[ei]], look.bias, look.width, true)
  if causalPaths.len > 0:
    g.addExtra LegendExtra(kind: lxEdge, label: "Causal path", color: some(look.causal), width: look.width)
  if bias.len > 0:
    g.addExtra LegendExtra(kind: lxEdge, label: "Open biasing path", color: some(look.bias), width: look.width, line: lsDashed)

proc describeProblems(m: CausalModel, z: seq[int], rep: var seq[string]) =
  let cg = m.cg
  let forbidden = cg.forbiddenForAdjustment(m.exposure, m.outcome)
  let mediators = block:
    var r: seq[int]
    let dx = cg.descendants(m.exposure)
    let ay = cg.ancestors(m.outcome)
    for v in 0 ..< cg.n:
      if v in dx and v in ay and v notin m.exposure and v notin m.outcome: r.add v
    r
  var bad = false
  for v in z:
    if v in forbidden:
      bad = true
      if v in mediators:
        rep.add "  - " & cg.names[v] & " lies on a causal path (mediator): conditioning on it blocks part of the effect"
      else:
        rep.add "  - " & cg.names[v] & " is a descendant of the outcome or of a mediator: conditioning on it biases the estimate"
    elif cg.latent[v]:
      bad = true
      rep.add "  - " & cg.names[v] & " is latent and cannot be conditioned on"
  let (open, _) = cg.enumeratePaths(m.exposure, m.outcome, z, onlyOpen = true, limit = 6)
  var shown = 0
  for p in open:
    if cg.kindOf(p) == pkCausal: continue
    if shown == 0: rep.add "  - open non-causal paths remain:"
    rep.add "    " & cg.pathText(p)
    inc shown
    bad = true
  if not bad: rep.add "  - (no problem found)"

proc runAdjustment(g: var GraphIR, m: CausalModel, look: Look, req: AnalysisRequest, rep: var seq[string]) =
  let cg = m.cg
  let r = cg.minimalAdjustmentSets(m.exposure, m.outcome)
  rep.add "Minimal adjustment sets for the total effect " & m.nm(m.exposure) & " -> " & m.nm(m.outcome) & ":"
  if r.sets.len == 0:
    rep.add "  none: no set of observed variables blocks every non-causal path"
    let canon = cg.canonicalAdjustmentSet(m.exposure, m.outcome)
    let (open, _) = cg.enumeratePaths(m.exposure, m.outcome, canon.set, onlyOpen = true, limit = 50)
    for p in open:
      if cg.kindOf(p) != pkCausal:
        rep.add "  e.g. unblockable path: " & cg.pathText(p)
        break
  elif r.sets.len == 1 and r.sets[0].len == 0:
    rep.add "  {}  (no adjustment needed: there is no open non-causal path)"
  else:
    for i, s in r.sets: rep.add "  " & $(i + 1) & ". " & m.setText(s)
  if r.truncated: rep.add "  (list truncated at the search limit)"
  if m.conditioned.len > 0:
    rep.add "Currently conditioned on " & m.setText(m.conditioned) & " (role=adjusted): " &
      (if cg.isAdjustmentSet(m.exposure, m.outcome, m.conditioned): "this IS a valid adjustment set" else: "this is NOT a valid adjustment set")
    if not cg.isAdjustmentSet(m.exposure, m.outcome, m.conditioned): describeProblems(m, m.conditioned, rep)
  if r.sets.len > 0 and r.sets[0].len > 0:
    let want = max(1, req.index)
    let k = min(want, r.sets.len)
    if want > r.sets.len: rep.add "  (only " & $r.sets.len & " sets exist; highlighting set " & $k & ")"
    for v in r.sets[k - 1]:
      let n = g.nodes[v]
      if n.role == nrAdjusted: continue
      markNode(n, look.adjust, "adj")
    if r.sets.len > 1: rep.add "  Highlighted on the figure: set " & $k & " (choose another with: analyze adjustment set=N)"
    g.addExtra LegendExtra(kind: lxNode, label: "Adjustment set", color: some(look.adjust), width: 2.6, doubleBorder: true)

proc runInstruments(g: var GraphIR, m: CausalModel, look: Look, rep: var seq[string]) =
  let cg = m.cg
  let (items, trunc) = cg.instruments(m.exposure[0], m.outcome[0])
  rep.add "Instrumental variables for " & m.nm(m.exposure) & " -> " & m.nm(m.outcome) & ":"
  if items.len == 0: rep.add "  none found"
  for it in items:
    rep.add "  " & cg.names[it.z] & (if it.w.len == 0: "  (unconditional)" else: "  given " & m.setText(it.w))
    let n = g.nodes[it.z]
    markNode(n, look.iv, "IV")
  if trunc: rep.add "  (search limit reached; the list may be incomplete)"
  if items.len > 0:
    g.addExtra LegendExtra(kind: lxNode, label: "Instrument", color: some(look.iv), width: 2.6, doubleBorder: true)

proc runImplications(m: CausalModel, rep: var seq[string]) =
  let cg = m.cg
  let (items, trunc) = cg.impliedIndependencies()
  rep.add "Testable implications (each pair of observed variables that the model separates):"
  if items.len == 0: rep.add "  none: every pair of observed variables is adjacent or confounded"
  var lines = 0
  for it in items:
    for s in it.sets:
      if lines >= 60: break
      rep.add "  " & cg.names[it.a] & " _||_ " & cg.names[it.b] & (if s.len > 0: " | " & m.nm(s) else: "")
      inc lines
  if lines >= 60: rep.add "  ... (more omitted)"
  if trunc: rep.add "  (search limit reached; some separating sets may be missing)"

proc idsOf(g: GraphIR, names: seq[string]): seq[int] =
  for nmv in names:
    for i, n in g.nodes:
      if n.id == nmv: result.add i

proc runDsep(g: GraphIR, m: CausalModel, req: AnalysisRequest, rep: var seq[string]) =
  let cg = m.cg
  let x = idsOf(g, req.xs)
  let y = idsOf(g, req.ys)
  let z = idsOf(g, req.zs)
  let sep = cg.dSeparated(x, y, z)
  let cond = if z.len > 0: " | " & m.nm(z) else: ""
  rep.add "d-separation: " & m.nm(x) & " _||_ " & m.nm(y) & cond & "  ->  " &
    (if sep: "TRUE (d-separated: independent in every distribution compatible with the graph)" else: "FALSE (d-connected)")
  if not sep:
    let (open, _) = cg.enumeratePaths(x, y, z, onlyOpen = true, limit = 5)
    for p in open:
      rep.add "  open path: " & cg.pathText(p)

proc applyAnalyses*(g: var GraphIR, grayscale = false) =
  ## Runs every request in `g.analyses` once: restyles nodes/edges, adds legend entries and fills `g.analysisReport`.
  ## Raises ValueError (message names the line for requests that came from a file).
  if g.analyses.len == 0 or g.analysesApplied: return
  g.analysesApplied = true
  for r in g.analyses:
    let why = analysisProblem(g, r)
    if why.len > 0:
      raise newException(ValueError, (if r.line > 0: "line " & $r.line & ": " else: "") & "analyze: " & why)
  var m: CausalModel
  var needCausal = false
  for r in g.analyses:
    if r.kind != akSem: needCausal = true
  if needCausal:
    try: m = buildCausalModel(g)
    except CausalError as e: raise newException(ValueError, "analyze: " & e.msg)
  let look = lookFor(grayscale)
  var rep: seq[string]
  if needCausal: rep.add "Causal analysis" & (if g.title.len > 0: " of \"" & g.title & "\"" else: "")
  var facts = "  "
  if needCausal and m.exposure.len > 0: facts.add "exposure: " & m.nm(m.exposure) & "   "
  if needCausal and m.outcome.len > 0: facts.add "outcome: " & m.nm(m.outcome) & "   "
  if needCausal and m.conditioned.len > 0: facts.add "conditioned: " & m.nm(m.conditioned) & "   "
  if needCausal and m.latent.len > 0: facts.add "latent: " & m.nm(m.latent)
  if needCausal:
    rep.add facts.strip(leading = false)
    for n in m.notes: rep.add "  note: " & n
  for r in g.analyses:
    case r.kind
    of akPaths: runPaths(g, m, look, rep)
    of akAdjustment: runAdjustment(g, m, look, r, rep)
    of akInstruments: runInstruments(g, m, look, rep)
    of akImplications: runImplications(m, rep)
    of akDsep: runDsep(g, m, r, rep)
    of akSem:
      try: analyzeSemDiagram(g, grayscale, rep)
      except SemError as e: raise newException(ValueError, (if r.line > 0: "line " & $r.line & ": " else: "") & "analyze sem: " & e.msg)
  g.analysisReport = rep.join("\n") & "\n"

proc addAnalyses*(g: var GraphIR, kinds: openArray[string]) =
  ## Appends requests by name: paths, adjustment, instruments, implications, all (used by the CLI / API, not file based).
  for k in kinds:
    case k.strip().toLowerAscii
    of "paths", "path": g.analyses.add AnalysisRequest(kind: akPaths, index: 1)
    of "adjustment", "adjust": g.analyses.add AnalysisRequest(kind: akAdjustment, index: 1)
    of "instruments", "instrument", "iv": g.analyses.add AnalysisRequest(kind: akInstruments, index: 1)
    of "implications", "independencies", "testable": g.analyses.add AnalysisRequest(kind: akImplications, index: 1)
    of "sem": g.analyses.add AnalysisRequest(kind: akSem, index: 1)
    of "all":
      g.analyses.add AnalysisRequest(kind: akPaths, index: 1)
      g.analyses.add AnalysisRequest(kind: akAdjustment, index: 1)
      g.analyses.add AnalysisRequest(kind: akInstruments, index: 1)
    of "": discard
    else:
      raise newException(ValueError, "unknown analysis '" & k & "' (use: paths, adjustment, instruments, implications, sem, all)")
