# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Structural-equation-model bookkeeping: parameter counting, degrees of freedom and (generic, local) identification.
## Pure numerics on a parameter list; knows nothing about diagrams.
##
## Model (RAM / Bentler-McDonald): variables v = A v + e,  Cov(e) = S,  observed y = F v  =>
##     Sigma(theta) = F (I - A)^-1 S (I - A)^-T F^T
## A holds the path coefficients (A[i][j] = effect of j on i), S the variances and covariances of the exogenous variables /
## residuals. Mean structure is not analysed (covariance structure only).
##
## Identification test: the model is *generically locally identified* iff the Jacobian of vech(Sigma) with respect to the
## free parameters has full column rank at a generic point (Bekker, Merckens & Wansbeek 1994). The rank is computed by an SVD of
## the analytic Jacobian at random parameter values (deterministic seed, three points, maximum rank taken), and the free
## parameters that lie in the null space are the ones that are NOT identified. Local identification does not prove global
## identification, and it is a statement about almost all parameter values, not about special points.
##
## Conventions (they reproduce lavaan's degrees of freedom; see tools/sem_oracle):
##   * every variable has a variance parameter, free unless a fixed variance is declared;
##   * exogenous OBSERVED variables (no incoming path) are treated as freely correlated with each other (lavaan's fixed.x
##     gives the same degrees of freedom);
##   * only declared covariances exist between other variables;
##   * parameters sharing a non-empty `eq` label are constrained equal and count once.
import std/[options, math, tables]

type
  SemParamKind* = enum spPath, spVar, spCov

  SemParam* = object
    kind*: SemParamKind
    a*, b*: int                 ## path: effect of b on a (A[a][b]); variance: a == b; covariance: a, b
    fixed*: Option[float]
    eq*: string
    tag*: int                   ## caller's reference (e.g. diagram edge index), -1 for implicit parameters
    name*: string

  SemModel* = object
    names*: seq[string]
    latent*: seq[bool]
    params*: seq[SemParam]

  SemResult* = object
    observed*, latentCount*: int
    moments*: int               ## p (p + 1) / 2
    free*: int                  ## free parameters (equality-constrained ones count once)
    df*: int                    ## moments - free
    rank*: int                  ## rank of the model Jacobian (generic point)
    identified*: bool           ## rank == free
    unidentified*: seq[int]     ## indices into `model.params`: parameters in the null space
    deficiency*: int            ## free - rank
    implicit*: seq[int]         ## indices of parameters that were added by the conventions

  SemError* = object of ValueError

proc pName(m: SemModel, k: SemParamKind, a, b: int): string =
  case k
  of spPath: m.names[b] & " -> " & m.names[a]
  of spVar: "var(" & m.names[a] & ")"
  of spCov: "cov(" & m.names[a] & ", " & m.names[b] & ")"

proc addParam*(m: var SemModel, k: SemParamKind, a, b: int, fixed = none(float), eq = "", tag = -1) =
  m.params.add SemParam(kind: k, a: a, b: b, fixed: fixed, eq: eq, tag: tag, name: m.pName(k, a, b))

proc completeModel*(m: var SemModel): seq[int] =
  ## Adds the implicit parameters (variances; the saturated block of exogenous observed variables) and returns their indices.
  ## Also applies the equality rule of lavaan: a parameter sharing a label with a FIXED parameter takes that fixed value.
  var labelValue = initTable[string, float]()
  for p in m.params:
    if p.eq.len > 0 and p.fixed.isSome and p.eq notin labelValue: labelValue[p.eq] = p.fixed.get
  for p in m.params.mitems:
    if p.fixed.isNone and p.eq.len > 0 and p.eq in labelValue: p.fixed = some(labelValue[p.eq])
  let n = m.names.len
  var hasVar = newSeq[bool](n)
  var incoming = newSeq[bool](n)
  var covPair = initTable[(int, int), bool]()
  for p in m.params:
    case p.kind
    of spVar: hasVar[p.a] = true
    of spPath: incoming[p.a] = true
    of spCov: covPair[(min(p.a, p.b), max(p.a, p.b))] = true
  for v in 0 ..< n:
    if not hasVar[v]:
      m.addParam(spVar, v, v)
      result.add m.params.high
  for u in 0 ..< n:
    if m.latent[u] or incoming[u]: continue
    for v in u + 1 ..< n:
      if m.latent[v] or incoming[v] or (u, v) in covPair: continue
      m.addParam(spCov, u, v)
      result.add m.params.high

# ---------------------------------------------------------------- small dense linear algebra
type Mat = seq[seq[float]]

proc zeros(r, c: int): Mat =
  result = newSeq[seq[float]](r)
  for i in 0 ..< r: result[i] = newSeq[float](c)

proc invertIminusA(a: Mat): Option[Mat] =
  ## (I - A)^-1 by Gauss-Jordan with partial pivoting; none if (numerically) singular
  let n = a.len
  var w = zeros(n, 2 * n)
  for i in 0 ..< n:
    for j in 0 ..< n: w[i][j] = (if i == j: 1.0 else: 0.0) - a[i][j]
    w[i][n + i] = 1.0
  for c in 0 ..< n:
    var piv = c
    for r in c + 1 ..< n:
      if abs(w[r][c]) > abs(w[piv][c]): piv = r
    if abs(w[piv][c]) < 1e-9: return none(Mat)
    swap(w[c], w[piv])
    let d = w[c][c]
    for j in 0 ..< 2 * n: w[c][j] /= d
    for r in 0 ..< n:
      if r != c and w[r][c] != 0.0:
        let f = w[r][c]
        for j in 0 ..< 2 * n: w[r][j] -= f * w[c][j]
  var m = zeros(n, n)
  for i in 0 ..< n:
    for j in 0 ..< n: m[i][j] = w[i][n + j]
  some(m)

proc svdNull(j: Mat, cols: int): tuple[sing: seq[float], v: Mat] =
  ## one-sided Jacobi SVD of the (rows x cols) matrix: singular values and the right singular vectors (columns of v)
  var w = j
  var v = zeros(cols, cols)
  for i in 0 ..< cols: v[i][i] = 1.0
  let rows = j.len
  for sweep in 0 ..< 60:
    var rotated = false
    for p in 0 ..< cols:
      for q in p + 1 ..< cols:
        var alpha, beta, gamma = 0.0
        for r in 0 ..< rows:
          alpha += w[r][p] * w[r][p]; beta += w[r][q] * w[r][q]; gamma += w[r][p] * w[r][q]
        if abs(gamma) <= 1e-15 * sqrt(alpha * beta) or gamma == 0.0: continue
        rotated = true
        let zeta = (beta - alpha) / (2.0 * gamma)
        let t = (if zeta >= 0: 1.0 else: -1.0) / (abs(zeta) + sqrt(1.0 + zeta * zeta))
        let c = 1.0 / sqrt(1.0 + t * t)
        let s = c * t
        for r in 0 ..< rows:
          let x = w[r][p]; let y = w[r][q]
          w[r][p] = c * x - s * y; w[r][q] = s * x + c * y
        for r in 0 ..< cols:
          let x = v[r][p]; let y = v[r][q]
          v[r][p] = c * x - s * y; v[r][q] = s * x + c * y
    if not rotated: break
  result.v = v
  for c in 0 ..< cols:
    var ss = 0.0
    for r in 0 ..< rows: ss += w[r][c] * w[r][c]
    result.sing.add sqrt(ss)

# ---------------------------------------------------------------- analysis
type Rng = object
  s: uint64

proc next(r: var Rng): float =
  r.s = r.s xor (r.s shl 13); r.s = r.s xor (r.s shr 7); r.s = r.s xor (r.s shl 17)
  float(r.s mod 1_000_000'u64) / 1_000_000.0

proc analyzeSem*(model: SemModel): SemResult =
  ## `model` must already be complete (see `completeModel`, which `analyze` calls first).
  var m = model
  let n = m.names.len
  var obs: seq[int]
  for v in 0 ..< n:
    if not m.latent[v]: obs.add v
  if obs.len == 0: raise newException(SemError, "the model has no observed variable")
  result.observed = obs.len
  result.latentCount = n - obs.len
  result.moments = obs.len * (obs.len + 1) div 2
  # free parameter indices (equality-constrained parameters share one)
  var freeIdx = newSeq[int](m.params.len)
  var byLabel = initTable[string, int]()
  var nfree = 0
  for i, p in m.params:
    if p.fixed.isSome: freeIdx[i] = -1
    elif p.eq.len > 0 and p.eq in byLabel: freeIdx[i] = byLabel[p.eq]
    else:
      freeIdx[i] = nfree
      if p.eq.len > 0: byLabel[p.eq] = nfree
      inc nfree
  result.free = nfree
  result.df = result.moments - nfree
  if nfree == 0:
    result.identified = true
    return
  var rng = Rng(s: 88172645463325252'u64)
  var bestRank = -1
  var bestSing: seq[float]
  var bestV: Mat
  for attempt in 0 ..< 3:
    var tries = 0
    while tries < 50:
      inc tries
      # random generic point
      var val = newSeq[float](nfree)
      var kindOf = newSeq[SemParamKind](nfree)
      for i, p in m.params:
        if freeIdx[i] >= 0: kindOf[freeIdx[i]] = p.kind
      for k in 0 ..< nfree:
        val[k] = case kindOf[k]
          of spPath: (if rng.next() < 0.5: -1.0 else: 1.0) * (0.3 + 0.5 * rng.next())
          of spVar: 0.5 + rng.next()
          of spCov: -0.3 + 0.6 * rng.next()
      var a = zeros(n, n)
      var s = zeros(n, n)
      for i, p in m.params:
        let x = if p.fixed.isSome: p.fixed.get else: val[freeIdx[i]]
        case p.kind
        of spPath: a[p.a][p.b] += x
        of spVar: s[p.a][p.a] += x
        of spCov: s[p.a][p.b] += x; s[p.b][p.a] += x
      let inv = invertIminusA(a)
      if inv.isNone: continue
      let mm = inv.get
      # P = M S M^T
      var ms = zeros(n, n)
      for i in 0 ..< n:
        for k in 0 ..< n:
          if mm[i][k] != 0.0:
            for j in 0 ..< n: ms[i][j] += mm[i][k] * s[k][j]
      var pm = zeros(n, n)
      for i in 0 ..< n:
        for j in 0 ..< n:
          var t = 0.0
          for k in 0 ..< n: t += ms[i][k] * mm[j][k]
          pm[i][j] = t
      # Jacobian of vech(Sigma_obs)
      let rows = result.moments
      var jac = zeros(rows, nfree)
      var rowOf: seq[(int, int)]
      for ai in 0 ..< obs.len:
        for bi in 0 .. ai: rowOf.add (ai, bi)
      for i, p in m.params:
        let k = freeIdx[i]
        if k < 0: continue
        for r, (ai, bi) in rowOf:
          let oa = obs[ai]
          let ob = obs[bi]
          let d = case p.kind
            of spPath: mm[oa][p.a] * pm[p.b][ob] + mm[ob][p.a] * pm[p.b][oa]
            of spVar: mm[oa][p.a] * mm[ob][p.a]
            of spCov: mm[oa][p.a] * mm[ob][p.b] + mm[oa][p.b] * mm[ob][p.a]
          jac[r][k] += d
      let (sing, v) = svdNull(jac, nfree)
      var smax = 0.0
      for x in sing: smax = max(smax, x)
      var rank = 0
      for x in sing:
        if x > 1e-8 * smax: inc rank
      if rank > bestRank:
        bestRank = rank; bestSing = sing; bestV = v
      break
  result.rank = max(0, bestRank)
  result.deficiency = nfree - result.rank
  result.identified = result.deficiency == 0
  if result.deficiency > 0:
    var smax = 0.0
    for x in bestSing: smax = max(smax, x)
    var involved = newSeq[bool](nfree)
    for c in 0 ..< nfree:
      if bestSing[c] <= 1e-8 * smax:
        for k in 0 ..< nfree:
          if bestV[k][c] * bestV[k][c] > 1e-6: involved[k] = true
    for i in 0 ..< m.params.len:
      if freeIdx[i] >= 0 and involved[freeIdx[i]]: result.unidentified.add i
