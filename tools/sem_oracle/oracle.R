# Reference answers from lavaan (sem() defaults): npar, df, and the numeric rank of the model Jacobian (Delta).
# usage: Rscript oracle.R cases.json > answers.json      (cases.json: array of model strings)
suppressMessages({library(lavaan); library(jsonlite)})
cases <- fromJSON(commandArgs(TRUE)[1])
one <- function(m) {
  tryCatch({
    vars <- lavNames(lavaanify(m, auto = TRUE), "ov")
    set.seed(1)
    A <- matrix(rnorm(length(vars)^2), length(vars)); S <- crossprod(A) + diag(length(vars))
    dimnames(S) <- list(vars, vars)
    fit <- sem(m, sample.cov = S, sample.nobs = 500, do.fit = FALSE)
    pt <- parameterTable(fit)
    # Local identification is a GENERIC property: evaluate the model Jacobian at random parameter values (lavaan's own start
    # values are special points, e.g. regression coefficients start at exactly 0, where the Jacobian can drop rank).
    # Simple equality constraints (shared labels): lavaan's npar / partable df ignore them, the Jacobian has one column per
    # UNCONSTRAINED parameter; the fitted values use the reduced parameterisation x = K z.
    mod0 <- fit@Model
    x0 <- lavaan:::lav_model_get_parameters(mod0)
    K <- if (mod0@eq.constraints) mod0@eq.constraints.K else diag(length(x0))
    k0 <- if (mod0@eq.constraints) as.numeric(mod0@eq.constraints.k0) else rep(0, length(x0))
    best <- 0
    for (k in 1:3) {
      z <- (runif(ncol(K)) * 0.9 + 0.3) * sample(c(-1, 1), ncol(K), replace = TRUE)
      mod <- lavaan:::lav_model_set_parameters(mod0, as.numeric(K %*% z + k0))
      sv <- svd(lavaan:::computeDelta(mod)[[1]] %*% K)$d
      best <- max(best, sum(sv > 1e-8 * max(sv)))
    }
    list(free = ncol(K), df = lavaan:::lav_partable_df(pt) + (length(x0) - ncol(K)), rank = best, observed = length(vars))
  }, error = function(e) list(error = conditionMessage(e)))
}
cat(toJSON(lapply(cases, one), auto_unbox = TRUE))
