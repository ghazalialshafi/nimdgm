# SEM: degrees of freedom and identification, on the figure

A structural equation model can be unidentified without any warning until the optimiser misbehaves. nimdgm checks it **before
fitting** and draws the answer on the model.

```
diagram "Two-factor SEM" {
  node F1 role=latent   node F2 role=latent
  node x1  node x2  node x3  node y1  node y2  node y3
  F1 -> x1 fixed=1   F1 -> x2   F1 -> x3
  F2 -> y1           F2 -> y2   F2 -> y3        # F2 has no scale: nothing fixed
  F1 <-> F2
  analyze sem
}
```
```sh
nimdgm --report model.dgm model.pdf          # figure + report
nimdgm --analyze=sem --report model.lav      # any input, e.g. lavaan syntax (see below)
```

## What the diagram means
* `A -> B` is a path (loading or regression), `A <-> B` a covariance, a self-loop `A -> A` declares the variance of `A`.
  `role=latent` marks latent variables, everything else is observed. `fixed=1` fixes a parameter (and labels the edge with the
  value, unless you gave a label), `param=name` constrains parameters with the same name to be equal. Everything else is free.
* **Every variable has a variance parameter**, free unless you declare it fixed with a self-loop. Variances are not drawn unless
  declared.
* **Exogenous observed variables** (no incoming path) are treated as freely correlated with each other. This reproduces lavaan's
  degrees of freedom (`fixed.x = TRUE`); lavaan counts fewer moments and fewer parameters but the difference cancels.
* Other covariances exist only where you draw `<->`. Nodes with `role=constant` (intercepts) are ignored: only the covariance
  structure is analysed.

## The report and the figure
```
SEM identification of "Two-factor SEM"
  variables: 6 observed, 2 latent
  free parameters: 14  (5 loadings, 8 variances, 1 covariances); 1 fixed
  sample moments: 21
  degrees of freedom: 21 - 14 = 7   rank-deficient: not identified
  identification: NOT identified (Jacobian rank 13 < 14 free parameters; 1 dimension of the parameters cannot be recovered).
    Parameters that are not identified: F2 -> y1, F2 -> y2, F2 -> y3, cov(F1, F2), var(F2)
    hint: the latent variable F2 has no scale; fix one of its loadings (fixed=1) or its variance.
```
Unidentified parameters are drawn **thick, dashed and vermillion** (grey under `publication_bw`), an implicit variance that is not
identified marks its node with a `!`, and the legend gets `Parameter not identified` plus a line `df = 7 (21 moments, 14 free
parameters): NOT identified`. Verdicts: *just identified*, *over-identified: testable (k restrictions)*, *rank-deficient*, or *more
parameters than moments*.

## How identification is decided
The model is `Sigma(theta) = F (I - A)^-1 S (I - A)^-T F^T`. It is **generically locally identified** iff the Jacobian of
`vech(Sigma)` with respect to the free parameters has full column rank at a generic point (Bekker, Merckens & Wansbeek 1994). nimdgm
evaluates the analytic Jacobian at random parameter values (fixed seed, three points, the maximum rank is used), computes its SVD,
and reports the free parameters that lie in the null space, which are exactly the ones that cannot be determined. This finds
problems that counting rules miss (a model with df > 0 can still be unidentified, as above) and tells you *which* parameters.

**What it does not say**: local identification is not global identification, and it holds for almost all parameter values, not
for special points (e.g. a regression coefficient of exactly 0 can make a model unidentified at that point). It does not check
empirical identification, estimation, fit, or whether the model is plausible. Mean structures are not analysed.

## lavaan importer
lavaan model strings are drawn directly (`.lav` or any file whose first statement is lavaan syntax):
```
# nimdgm: analyze sem
# nimdgm: title "Three-factor model"
visual  =~ x1 + x2 + x3
textual =~ x4 + x5 + x6
speed   =~ x7 + x8 + x9
speed ~ visual + textual
```
Supported: `=~`, `~`, `~~`; modifiers `value*`, `NA*`, `label*`, `start(x)*`; several terms with `+`; several left-hand sides
(`y1 + y2 ~ x`); `;` or newline separators; `#` / `!` comments; continuation after a trailing `+`; shared labels as equality
constraints. Rejected with the line number: `:=`, `==`, `|`, `<~`, `%`, `<` `>`, interactions `a:b`, `lower()` `upper()` `equal()`.
Intercepts (`y ~ 1`) are noted and ignored. Only single-group models are supported, interpreted as lavaan's `sem()` / `cfa()`
(`lavaan()` without the automatic options is **not** supported).

**lavaan adds things silently; the importer draws every one of them**, so the figure is the model that would be fitted. These
rules were measured against lavaan 0.6.17, not assumed:

| lavaan default | what the importer draws |
|---|---|
| `auto.fix.first`: the first loading of each factor is fixed to 1, even if you only gave it a label, or fixed *another* loading | that edge gets `fixed=1` and the label `1`; `NA*x` or `0.7*x` on the first indicator overrides it |
| a label shared with a fixed loading pins the other parameter to that value | applied in the model |
| `auto.fix.single`: error variance of a single-indicator factor is 0 | a self-loop labelled `0` on the indicator, **unless** the indicator also loads on another factor (lavaan then leaves it free) |
| `auto.cov.lv.x`: covariances among exogenous latent variables | one `<->` arc per pair |
| `auto.cov.y`: covariances among dependent variables that are never used as a regressor in `~` (latent or observed; indicators excluded) | one `<->` arc per pair; a mediator gets none |
| variances of all variables; `fixed.x` for exogenous observed variables | implicit (not drawn) |

The list of what was added is printed in the report (`lavaan default: ...`) and kept in `g.meta["sem.defaults"]`.
Layout: factors on top, **all pure indicators in one bottom row** (`tier`), indicators in declared order.

## How it is verified
`tools/sem_oracle/` compares nimdgm with **lavaan** on random models: CFA, structural and path models, marker/fixed/freed
loadings, cross-loadings, single-indicator factors, fixed variances and covariances, equality labels, observed exogenous
predictors, several outcomes, residual covariances. Compared per model: **degrees of freedom, identification status and rank
deficiency** (lavaan's Jacobian is evaluated at random parameter values, in the reduced parameterisation when labels constrain
parameters). Result: **0 disagreements in about 4,900 models** (hundreds unidentified, hundreds with negative df, with equality
labels, with fixed.x predictors). Models that lavaan itself refuses are skipped. Seven injected bugs (a missing Jacobian term, no
exogenous block, ignored equality labels, no `auto.cov.y`, no marker, a wrong single-indicator rule, a too-loose rank tolerance) were
all caught. `tests/data/sem_golden.json` freezes 123 of the cases for `tests/test_sem.nim`.
```sh
tools/sem_oracle/setup.sh && python3 tools/sem_oracle/fuzz.py 1000 [seed]    # needs R with lavaan + jsonlite, nim
```
(lavaan is GPL >= 2 and is only used as a test oracle; nothing of it is copied here.)

## Not covered (yet)
Mean structures and intercept identification, multiple groups, categorical indicators / thresholds, `:=` defined parameters,
inequality constraints, standardised-solution display, fit indices (this is about identification, not estimation), and the
`lavaan()` no-defaults mode.
