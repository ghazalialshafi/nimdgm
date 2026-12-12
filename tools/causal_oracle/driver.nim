# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Test driver: reads {"dag": "<dagitty text>", "queries": [...], "zsets": [...]} on stdin, runs nimdgm's causal analysis
## through the full path (dagitty importer -> IR -> analysis) and prints the results as JSON.
## Used by fuzz.py to compare with the reference dagitty implementation.   Build: nim c -d:release -o:driver driver.nim
import std/[json, strutils, algorithm, sequtils]
import ../../src/core/[ir, causal, causal_apply]
import ../../src/diagrams/dagitty

proc ids(cg: CausalGraph, names: JsonNode): seq[int] =
  for n in names: result.add cg.nodeId(n.getStr)

proc nameList(cg: CausalGraph, s: seq[int]): JsonNode =
  var l: seq[string]
  for i in s: l.add cg.names[i]
  l.sort()
  %l

let req = parseJson(stdin.readAll())
let g = parseDagitty(req["dag"].getStr)
let m = buildCausalModel(g)
let cg = m.cg
var res = newJObject()
let adj = cg.minimalAdjustmentSets(m.exposure, m.outcome, 10_000, 5_000_000)
var sets = newJArray()
for s in adj.sets: sets.add nameList(cg, s)
res["adjustment"] = %*{"sets": sets, "truncated": adj.truncated}
let can = cg.canonicalAdjustmentSet(m.exposure, m.outcome)
res["canonical"] = %*{"exists": can.exists, "set": nameList(cg, can.set)}
var isAdj = newJArray()
for z in req["zsets"]: isAdj.add %cg.isAdjustmentSet(m.exposure, m.outcome, ids(cg, z))
res["isAdj"] = isAdj
var dsep = newJArray()
var agree = newJArray()
for q in req["queries"]:
  let x = ids(cg, q["x"]); let y = ids(cg, q["y"]); let z = ids(cg, q["z"])
  dsep.add %cg.dSeparated(x, y, z)
  let (paths, _) = cg.enumeratePaths(x, y, z, onlyOpen = true, limit = 1)
  agree.add %((paths.len > 0) == (not cg.dSeparated(x, y, z)))
res["dsep"] = dsep
res["pathsAgree"] = agree
var imps = newJArray()
let ii = cg.impliedIndependencies(10_000, 5_000_000)
for it in ii.items:
  var ss = newJArray()
  for s in it.sets: ss.add nameList(cg, s)
  imps.add %*[cg.names[it.a], cg.names[it.b], ss]
res["implications"] = imps
var ivs = newJArray()
if m.exposure.len == 1 and m.outcome.len == 1:
  for it in cg.instruments(m.exposure[0], m.outcome[0], 6, 10_000, 5_000_000).items:
    ivs.add %*[cg.names[it.z], nameList(cg, it.w)]
res["instruments"] = ivs
var ivCheck = newJArray()
if req.hasKey("ivPairs") and m.exposure.len == 1 and m.outcome.len == 1:
  for pr in req["ivPairs"]:
    ivCheck.add %cg.isInstrument(m.exposure[0], m.outcome[0], cg.nodeId(pr[0].getStr), ids(cg, pr[1]))
res["ivCheck"] = ivCheck
# self checks: every reported minimal set is valid, and removing any member breaks it
var allValid, allMinimal = true
for s in adj.sets:
  if not cg.isAdjustmentSet(m.exposure, m.outcome, s): allValid = false
  for k in 0 ..< s.len:
    var t = s
    t.delete(k)
    if cg.isAdjustmentSet(m.exposure, m.outcome, t): allMinimal = false
res["selfCheck"] = %*{"valid": allValid, "minimal": allMinimal}
echo $res
