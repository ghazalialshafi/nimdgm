# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## lavaan importer: draws a lavaan model string as a path diagram.
##
##   f1 =~ x1 + x2 + x3            # measurement model: f1 is measured by x1..x3
##   f2 =~ y1 + a*y2 + a*y3        # `a*` is a label; the same label twice means equal parameters
##   f2 ~ b*f1 + z                 # regressions
##   y1 ~~ y2                      # (residual) covariance;   y1 ~~ y1 is a variance
##   # nimdgm: analyze sem         # optional directives: `analyze sem`, `title "My model"`
##
## Supported: `=~` `~` `~~`, modifiers `value*` `NA*` `label*` `start(x)*`, several terms joined by `+`, statements separated by
## newlines or `;`, `#` and `!` comments, lines continued after a trailing `+`. Not supported (clear error): `:=` `==` `|` `<~`
## `%` `<` `>` constraints, interactions `a:b`, `lower()` `upper()` `equal()`, multiple groups. Intercepts (`y ~ 1`) are noted and
## not drawn (only covariance structure is analysed).
##
## The model is interpreted as lavaan's `sem()` / `cfa()` do, and every default they add silently is DRAWN, so the figure shows
## the fitted model: the first loading of each factor fixed to 1 (unless you fixed/freed it), error variance 0 for a
## single-indicator factor, covariances among exogenous latent variables, and covariances among dependent variables that are
## never used as predictors (lavaan's auto.cov.y). Variances stay implicit. The additions are listed in `g.meta["sem.defaults"]`
## and in the `analyze sem` report. `lavaan()` without these defaults is not supported.
import std/[strutils, options, tables, sets]
import ../core/ir
import plugin

type
  Term = object
    name: string
    fixed: Option[float]
    freed: bool                    ## NA*
    label: string
    line: int

  Spec = object                    ## one parsed relation
    op: string                     ## "=~" "~" "~~"
    lhs: string
    t: Term

proc fail(line: int, msg: string) {.noreturn.} =
  raise newException(ValueError, "lavaan line " & $line & ": " & msg)

proc isName(s: string): bool =
  if s.len == 0 or s[0] in {'0' .. '9'}: return false
  for c in s:
    if c notin {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '_', '.'}: return false
  true

proc stripComment(s: string): string =
  for i, c in s:
    if c == '#' or c == '!': return s[0 ..< i]
  s

proc splitTop(s: string, sep: char): seq[string] =
  ## split at `sep` outside parentheses
  var depth = 0
  var cur = ""
  for c in s:
    if c == '(': inc depth
    elif c == ')': dec depth
    if c == sep and depth == 0: result.add cur; cur = ""
    else: cur.add c
  result.add cur

proc parseTerm(raw: string, line: int): Term =
  let parts = splitTop(raw, '*')
  result.line = line
  let name = parts[^1].strip
  if name.contains(':'): fail(line, "interaction terms like '" & name & "' are not supported")
  result.name = name
  for m in parts[0 ..< parts.high]:
    let x = m.strip
    if x.len == 0: fail(line, "empty modifier before '" & name & "'")
    if x == "NA": result.freed = true
    elif x.startsWith("start(") and x.endsWith(")"): discard
    elif x.startsWith("lower(") or x.startsWith("upper(") or x.startsWith("equal("):
      fail(line, "modifier '" & x.split('(')[0] & "()' is not supported")
    elif isName(x) and x[0] notin {'0' .. '9'}: result.label = x
    else:
      try: result.fixed = some(parseFloat(x))
      except ValueError: fail(line, "cannot read the modifier '" & x & "' (expected a number, NA, a label or start(x))")

proc findOp(s: string, line: int): tuple[op: string, at: int] =
  ## first lavaan operator of the statement
  var i = 0
  while i < s.len:
    let c = s[i]
    if c == '=' and i + 1 < s.len and s[i + 1] == '~': return ("=~", i)
    if c == '~' and i + 1 < s.len and s[i + 1] == '~': return ("~~", i)
    if c == '<' and i + 1 < s.len and s[i + 1] == '~': fail(line, "'<~' (composite) is not supported")
    if c == ':' and i + 1 < s.len and s[i + 1] == '=': fail(line, "':=' (defined parameters) is not supported")
    if c == '=' and i + 1 < s.len and s[i + 1] == '=': fail(line, "'==' (parameter constraints) is not supported; share a label instead (a*x1 + a*x2)")
    if c == '|': fail(line, "'|' (thresholds) is not supported")
    if c == '%': fail(line, "'%' (blocks / multiple groups) is not supported")
    if c in {'<', '>'}: fail(line, "inequality constraints are not supported")
    if c == '~': return ("~", i)
    inc i
  ("", -1)

proc detectLavaan*(input: string): bool =
  for raw in input.splitLines:
    let l = stripComment(raw).strip
    if l.len == 0: continue
    let first = l.split({' ', '\t', '{', '"'})[0].toLowerAscii
    if first in ["diagram", "network", "graph", "dag", "pdag", "mag", "pag", "digraph"]: return false
    if '{' in l: return false
    var op = ""
    var at = -1
    try: (op, at) = findOp(l, 0)
    except ValueError: return true            # an operator we reject: still a lavaan model, report the error properly
    if op.len == 0 or at <= 0: return false
    for part in l[0 ..< at].split('+'):
      if not isName(part.strip): return false
    return true
  false

proc fmtNum(x: float): string = (if x == float(int(x)): $int(x) else: $x)

proc parseLavaan*(input: string): GraphIR =
  # ---- directives and statements
  var title = ""
  var directives: seq[string]
  var statements: seq[(int, string)]
  var pending = ""
  var pendingLine = 0
  var lineNo = 0
  for raw in input.splitLines:
    inc lineNo
    let trimmed = raw.strip
    if trimmed.toLowerAscii.startsWith("# nimdgm:"):
      directives.add trimmed[9 .. ^1].strip
    let l = stripComment(raw).strip
    for piece in l.split(';'):
      let p = piece.strip
      if p.len == 0: continue
      if pending.len > 0:
        pending.add " " & p
      else:
        pending = p; pendingLine = lineNo
      let endsOpen = pending[^1] in {'+', '~', '*'} or pending.endsWith("=~")
      if not endsOpen:
        statements.add (pendingLine, pending); pending = ""
  if pending.len > 0: statements.add (pendingLine, pending)
  if statements.len == 0: fail(1, "the model is empty")

  var order: seq[string]
  var seenVar = initHashSet[string]()
  proc see(v: string, line: int) =
    if not isName(v): fail(line, "'" & v & "' is not a valid variable name")
    if v notin seenVar: seenVar.incl v; order.add v
  var specs: seq[Spec]
  var latent = initHashSet[string]()
  var notes: seq[string]
  for (line, st) in statements:
    let (op, at) = findOp(st, line)
    if op.len == 0: fail(line, "no operator (=~, ~ or ~~) in '" & st & "'")
    let lhsRaw = st[0 ..< at]
    let rhsRaw = st[at + op.len .. ^1]
    var lhs: seq[string]
    for p in lhsRaw.split('+'):
      let n = p.strip
      if n.len == 0 or not isName(n): fail(line, "cannot read the left-hand side '" & lhsRaw.strip & "'")
      lhs.add n
    if op == "=~" and lhs.len != 1: fail(line, "the left-hand side of =~ must be one factor")
    for t in splitTop(rhsRaw, '+'):
      if t.strip.len == 0: fail(line, "empty term in '" & st & "'")
      let term = parseTerm(t.strip, line)
      if term.name == "1":
        notes.add "intercept in '" & st & "' ignored (only the covariance structure is analysed)"
        continue
      for l in lhs:
        see(l, line); see(term.name, line)
        if op == "=~": latent.incl l
        specs.add Spec(op: op, lhs: l, t: term)
  if specs.len == 0: fail(1, "the model contains no relations")

  result = newGraph(title)
  result.direction = dirTB
  for v in order:
    let n = newNode(v, "", (if v in latent: nrLatent else: nrObserved))
    result.nodes.add n

  # ---- explicit relations
  var explicitCov = initHashSet[string]()
  var explicitVar = initHashSet[string]()
  var predictors = initHashSet[string]()          # used as a regressor of `~`
  var regOutcomes = initHashSet[string]()         # appears on the left of `~`
  var indicators = initHashSet[string]()          # target of =~
  var firstLoading = initOrderedTable[string, int]()
  proc covKey(a, b: string): string = (if a < b: a & "|" & b else: b & "|" & a)
  proc addEdge(src, dst: string, kind: EdgeType, t: Term): Edge =
    result = newEdge(src, dst, kind)
    if t.fixed.isSome:
      result.fixedValue = t.fixed
      result.label = fmtNum(t.fixed.get)
    elif t.label.len > 0:
      result.label = t.label
    if t.label.len > 0: result.eqLabel = t.label
    result.line = lsSolid
  for sp in specs:
    case sp.op
    of "=~":
      indicators.incl sp.t.name
      let e = addEdge(sp.lhs, sp.t.name, etDirected, sp.t)
      result.edges.add e
      if sp.lhs notin firstLoading: firstLoading[sp.lhs] = result.edges.high
    of "~":
      regOutcomes.incl sp.lhs; predictors.incl sp.t.name
      result.edges.add addEdge(sp.t.name, sp.lhs, etDirected, sp.t)
    else:
      if sp.lhs == sp.t.name:
        explicitVar.incl sp.lhs
        result.edges.add addEdge(sp.lhs, sp.lhs, etSelfLoop, sp.t)
      else:
        explicitCov.incl covKey(sp.lhs, sp.t.name)
        result.edges.add addEdge(sp.lhs, sp.t.name, etBidirectional, sp.t)

  # ---- lavaan's sem()/cfa() defaults, made visible
  var defaults: seq[string]
  # 1. marker: first loading of each factor fixed to 1 unless the user fixed or freed (NA*) it
  var fixedMarkers: seq[string]
  var freedByUser = initHashSet[string]()
  for sp in specs:
    if sp.op == "=~" and sp.t.freed: freedByUser.incl sp.lhs & ">" & sp.t.name
  for f, idx in firstLoading:
    let e = result.edges[idx]
    if e.fixedValue.isNone and (f & ">" & e.target) notin freedByUser:
      e.fixedValue = some(1.0); e.label = "1"
      fixedMarkers.add f & " -> " & e.target
  if fixedMarkers.len > 0: defaults.add "first loading of each factor fixed to 1: " & fixedMarkers.join(", ")
  # 2. single-indicator factors: error variance fixed to 0
  var nInd = initCountTable[string]()
  var nFactorsOf = initCountTable[string]()          # in how many factors an indicator appears
  for sp in specs:
    if sp.op == "=~": nInd.inc sp.lhs; nFactorsOf.inc sp.t.name
  var singles: seq[string]
  for f, cnt in nInd:
    if cnt != 1: continue
    for sp in specs:
      if sp.op == "=~" and sp.lhs == f:
        let ind = sp.t.name
        if ind notin explicitVar and nFactorsOf[ind] == 1:       # lavaan leaves cross-loaded indicators alone
          let e = newEdge(ind, ind, etSelfLoop)
          e.fixedValue = some(0.0); e.label = "0"
          result.edges.add e
          explicitVar.incl ind
          singles.add ind
  if singles.len > 0: defaults.add "error variance fixed to 0 (single-indicator factor): " & singles.join(", ")
  # 3. covariances among exogenous latent variables
  var exoLatent: seq[string]
  for v in order:
    if v in latent and v notin regOutcomes: exoLatent.add v
  var addedCov: seq[string]
  for i in 0 ..< exoLatent.len:
    for j in i + 1 ..< exoLatent.len:
      if covKey(exoLatent[i], exoLatent[j]) in explicitCov: continue
      explicitCov.incl covKey(exoLatent[i], exoLatent[j])
      result.edges.add newEdge(exoLatent[i], exoLatent[j], etBidirectional)
      addedCov.add exoLatent[i] & " <-> " & exoLatent[j]
  if addedCov.len > 0: defaults.add "covariances among exogenous latent variables: " & addedCov.join(", ")
  # 4. covariances among dependent variables that are never regressors (lavaan's auto.cov.y); indicators are excluded
  var sinks: seq[string]
  for v in order:
    if v in regOutcomes and v notin predictors and v notin indicators: sinks.add v
  var addedY: seq[string]
  for i in 0 ..< sinks.len:
    for j in i + 1 ..< sinks.len:
      if covKey(sinks[i], sinks[j]) in explicitCov: continue
      explicitCov.incl covKey(sinks[i], sinks[j])
      result.edges.add newEdge(sinks[i], sinks[j], etBidirectional)
      addedY.add sinks[i] & " <-> " & sinks[j]
  if addedY.len > 0: defaults.add "covariances among dependent variables (auto.cov.y): " & addedY.join(", ")
  defaults.add "variances of all variables are free parameters (not drawn); exogenous observed variables are fixed.x"
  result.meta["sem.defaults"] = defaults.join("\n")
  for n in notes: result.meta["sem.defaults"] = result.meta["sem.defaults"] & "\n" & n

  # ---- layout: factors on top, ALL pure indicators in one bottom row (the usual SEM picture)
  var depth = initTable[string, int]()
  for v in order: depth[v] = 0
  for _ in 0 ..< order.len:                         # longest path along the structural (~) edges
    for sp in specs:
      if sp.op == "~": depth[sp.lhs] = max(depth[sp.lhs], depth[sp.t.name] + 1)
  var maxFactorDepth = 0
  for v in order:
    if v in latent: maxFactorDepth = max(maxFactorDepth, depth[v])
  for n in result.nodes:
    if n.id in indicators and n.id notin latent and n.id notin predictors and n.id notin regOutcomes:
      n.tier = some(maxFactorDepth + 1)

  # ---- directives
  for d in directives:
    let parts = d.splitWhitespace()
    if parts.len == 0: continue
    case parts[0].toLowerAscii
    of "analyze", "analyse":
      for w in parts[1 .. ^1]:
        case w.toLowerAscii
        of "sem": result.analyses.add AnalysisRequest(kind: akSem, index: 1)
        else: fail(1, "unknown analysis '" & w & "' in the # nimdgm: directive (only 'sem' applies to a lavaan model)")
    of "title": result.title = d[parts[0].len .. ^1].strip(chars = {' ', '"'})
    else: fail(1, "unknown # nimdgm: directive '" & parts[0] & "' (use: analyze sem | title \"...\")")
  result.legend = true
  result.validate()

registerPlugin(DiagramPlugin(name: "lavaan", detect: detectLavaan, parse: parseLavaan, postLayout: nil))
