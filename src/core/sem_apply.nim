# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Bridge between a diagram and the SEM identification analysis (`analyze sem`).
##
## The diagram is the model:  `A -> B` is a path (loading or regression), `A <-> B` a covariance, a self-loop `A -> A` declares the
## variance of A; every other variance is an implicit free parameter. `fixed=V` fixes a parameter, `param=name` constrains
## parameters equal. Nodes with role=constant (intercepts) are ignored: only the covariance structure is analysed.
## Unidentified parameters are drawn thick, dashed and vermillion (a node tag "!" for implicit variances); the degrees of
## freedom appear as a note in the legend.
import std/[strutils, options, tables]
import ../engine/color
import ir, sem

proc buildSemModel*(g: GraphIR): tuple[model: SemModel, notes: seq[string]] =
  ## Raises SemError for undirected edges and duplicated parameters.
  var index = initTable[string, int]()
  var consts: seq[string]
  for n in g.nodes:
    if n.role == nrConstant: consts.add n.id; continue
    index[n.id] = result.model.names.len
    result.model.names.add n.id
    result.model.latent.add (n.role == nrLatent)
  if consts.len > 0:
    result.notes.add "intercept node(s) " & consts.join(", ") & " ignored: only the covariance structure is analysed (no mean structure)"
  var seen = initTable[string, string]()
  proc claim(key, what: string) =
    if key in seen: raise newException(SemError, "duplicate " & what & " (" & key & "): a parameter can be declared once")
    seen[key] = what
  for i, e in g.edges:
    if e.source in consts or e.target in consts: continue
    let a = index[e.source]
    let b = index[e.target]
    case e.kind
    of etDirected, etInhibition:
      claim("p:" & e.source & ">" & e.target, "path " & e.source & " -> " & e.target)
      result.model.addParam(spPath, b, a, e.fixedValue, e.eqLabel, i)
    of etBidirectional:
      claim("c:" & $min(a, b) & "," & $max(a, b), "covariance " & e.source & " <-> " & e.target)
      result.model.addParam(spCov, a, b, e.fixedValue, e.eqLabel, i)
    of etSelfLoop:
      claim("v:" & e.source, "variance of " & e.source)
      result.model.addParam(spVar, a, a, e.fixedValue, e.eqLabel, i)
    of etUndirected:
      raise newException(SemError, "edge '" & e.source & " -- " & e.target & "' is undirected: use -> (path) or <-> (covariance)")

proc kindWord(m: SemModel, p: SemParam): string =
  case p.kind
  of spPath: (if m.latent[p.b] and not m.latent[p.a]: "loadings" else: "regressions")
  of spVar: "variances"
  of spCov: "covariances"

proc analyzeSemDiagram*(g: var GraphIR, grayscale: bool, rep: var seq[string]) =
  var (model, notes) = buildSemModel(g)
  let implicit = model.completeModel()
  let r = model.analyzeSem()
  rep.add "SEM identification" & (if g.title.len > 0: " of \"" & g.title & "\"" else: "")
  rep.add "  variables: " & $r.observed & " observed, " & $r.latentCount & " latent"
  # free-parameter breakdown (equality-constrained parameters count once)
  var counts = initOrderedTable[string, int]()
  var seenEq = initTable[string, bool]()
  var fixedN = 0
  for p in model.params:
    if p.fixed.isSome: inc fixedN; continue
    if p.eq.len > 0:
      if p.eq in seenEq: continue
      seenEq[p.eq] = true
    counts[model.kindWord(p)] = counts.getOrDefault(model.kindWord(p)) + 1
  var parts: seq[string]
  for k in ["loadings", "regressions", "variances", "covariances"]:
    if k in counts: parts.add $counts[k] & " " & k
  rep.add "  free parameters: " & $r.free & (if parts.len > 0: "  (" & parts.join(", ") & ")" else: "") &
    (if fixedN > 0: "; " & $fixedN & " fixed" else: "")
  rep.add "  sample moments: " & $r.moments & "  (" & $r.observed & " observed variables: " & $r.observed & " x " & $(r.observed + 1) & " / 2)"
  let verdict =
    if r.df < 0: "more parameters than moments: the model cannot be identified"
    elif not r.identified: "rank-deficient: not identified"
    elif r.df == 0: "just identified (saturated): fits any covariance matrix, so it cannot be tested"
    else: "over-identified: testable (" & $r.df & " restriction" & (if r.df == 1: "" else: "s") & ")"
  rep.add "  degrees of freedom: " & $r.moments & " - " & $r.free & " = " & $r.df & "   " & verdict
  var bad = r.unidentified
  if r.identified:
    rep.add "  identification: locally identified (the model Jacobian has full column rank " & $r.rank & " at a generic point)."
    rep.add "    This says the parameters are determined by the covariance matrix almost everywhere; it does not prove global identification."
  else:
    rep.add "  identification: NOT identified (Jacobian rank " & $r.rank & " < " & $r.free & " free parameters; " & $r.deficiency &
      " dimension" & (if r.deficiency == 1: "" else: "s") & " of the parameters cannot be recovered)."
    var names: seq[string]
    for i in bad: names.add model.params[i].name
    rep.add "    Parameters that are not identified: " & names.join(", ")
    # scaling hint: a latent variable with no fixed loading and no fixed variance
    for v in 0 ..< model.names.len:
      if not model.latent[v]: continue
      var hasFixed = false
      for p in model.params:
        if p.fixed.isSome and ((p.kind == spPath and p.b == v) or (p.kind == spVar and p.a == v)): hasFixed = true
      if not hasFixed:
        rep.add "    hint: the latent variable " & model.names[v] & " has no scale; fix one of its loadings (fixed=1) or its variance."
  for n in notes: rep.add "  note: " & n
  if "sem.defaults" in g.meta:
    for line in g.meta["sem.defaults"].splitLines:
      if line.len > 0: rep.add "  lavaan default: " & line
  rep.add "  convention: every variable has a variance parameter (free unless declared fixed); exogenous observed variables are treated as freely correlated."
  # ---- on the figure
  let red = if grayscale: parseColor("#333333") else: parseColor("#D55E00")
  for i in bad:
    let p = model.params[i]
    if p.tag >= 0:
      let e = g.edges[p.tag]
      e.color = some(red); e.width = 3.0; e.line = lsDashed
  # implicit variances: find the node by name (constants were skipped when numbering)
  for i in bad:
    let p = model.params[i]
    if p.tag < 0:
      for pos in [p.a, p.b]:
        let n = g.findNode(model.names[pos])
        if not n.isNil:
          n.style.stroke = some(red); n.style.strokeWidth = max(n.style.strokeWidth, 2.6)
          if n.style.badge.len == 0: n.style.badge = "!"
  if bad.len > 0:
    g.legendExtras.add LegendExtra(kind: lxEdge, label: "Parameter not identified", color: some(red), width: 3.0, line: lsDashed)
  let status = if not r.identified: "NOT identified" elif r.df == 0: "just identified" else: "identified, testable"
  g.legendExtras.add LegendExtra(kind: lxNote, label: "df = " & $r.df & "  (" & $r.moments & " moments, " & $r.free & " free parameters): " & status)
  g.legend = true
