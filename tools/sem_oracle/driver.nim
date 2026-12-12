# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Test driver: reads a JSON array of lavaan model strings on stdin, runs nimdgm's lavaan importer and SEM analysis on each,
## prints a JSON array of {free, df, moments, rank, identified, observed, latent} (or {error}).
## Build: nim c -d:release -o:driver driver.nim
import std/[json]
import ../../src/core/[ir, sem, sem_apply]
import ../../src/diagrams/lavaan

var res = newJArray()
for m in parseJson(stdin.readAll()):
  try:
    let g = parseLavaan(m.getStr)
    var (model, _) = buildSemModel(g)
    discard model.completeModel()
    let r = model.analyzeSem()
    res.add %*{"free": r.free, "df": r.df, "moments": r.moments, "rank": r.rank, "identified": r.identified,
               "observed": r.observed, "latent": r.latentCount}
  except CatchableError as e:
    res.add %*{"error": e.msg}
echo $res
