#!/usr/bin/env python3
"""Differential fuzzing of nimdgm's SEM analysis (lavaan importer + df + identification) against lavaan.

  tools/sem_oracle/setup.sh             # once: builds the driver (needs R with lavaan + jsonlite, nim)
  python3 tools/sem_oracle/fuzz.py 800 [seed]

Random lavaan models (CFA / structural / path models; marker, fixed and freed loadings, cross-loadings, single-indicator
factors, fixed variances, equality labels, observed exogenous predictors, several outcomes, residual covariances) are analysed by
both. Compared: degrees of freedom, local-identification status, and the rank deficiency (free parameters - Jacobian rank).
Exits 1 on any disagreement."""
import json, os, random, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
DRIVER = os.environ.get("SEM_DRIVER", "/tmp/sem_driver")

def gen(rng):
    nf = rng.choice([0, 1, 1, 2, 2, 3])
    lines, factors, inds, xi = [], [f"F{i+1}" for i in range(nf)], {}, 1
    seen_cov = set()
    labels = ["a", "b", "c"]
    def lab(p=0.22):
        return rng.choice(labels) + "*" if rng.random() < p else ""
    for f in factors:
        k = rng.choice([1, 2, 2, 3, 3, 3, 4])
        xs = [f"x{xi + j}" for j in range(k)]; xi += k
        terms = []
        for j, x in enumerate(xs):
            r = rng.random()
            if j == 0 and r < 0.12: mod = "NA*"
            elif j == 0 and r < 0.20: mod = "0.7*"
            elif j > 0 and r < 0.10: mod = rng.choice(["1*", "0.5*", "0*"])
            else: mod = lab()
            terms.append(mod + x)
        lines.append(f"{f} =~ " + " + ".join(terms)); inds[f] = xs
    if nf >= 2 and rng.random() < 0.4:
        a, b = rng.sample(factors, 2)
        lines.append(f"{a} =~ {rng.choice(inds[b])}")                       # cross-loading
    # structural part among factors (acyclic by index order)
    for j in range(nf):
        for i in range(j):
            if rng.random() < 0.45: lines.append(f"{factors[j]} ~ {lab(0.15)}{factors[i]}")
    # observed predictors / outcomes
    ws = [f"w{i+1}" for i in range(rng.choice([0, 0, 1, 2]))]
    ys = [f"y{i+1}" for i in range(rng.choice([0, 1, 1, 2, 3]))]
    if nf == 0 and not ys: ys = ["y1", "y2"]
    if nf == 0 and not ws: ws = ["w1"]
    for idx, y in enumerate(ys):
        preds = [p for p in factors + ws + ys[:idx] if rng.random() < 0.55]
        if not preds: preds = [rng.choice(factors + ws)] if (factors or ws) else []
        if preds: lines.append(f"{y} ~ " + " + ".join(lab(0.15) + p for p in preds))
    for f in factors:                                                         # factors predicted by observed predictors
        if ws and rng.random() < 0.25: lines.append(f"{f} ~ {rng.choice(ws)}")
    # residual covariances, fixed variances, fixed factor covariances
    allx = [x for xs in inds.values() for x in xs]
    for _ in range(rng.choice([0, 0, 1, 2])):
        if len(allx) >= 2:
            a, b = rng.sample(allx, 2)
            if frozenset((a, b)) not in seen_cov:
                seen_cov.add(frozenset((a, b))); lines.append(f"{a} ~~ {lab(0.15)}{b}")
    if ys and len(ys) >= 2 and rng.random() < 0.3 and frozenset((ys[0], ys[1])) not in seen_cov:
        seen_cov.add(frozenset((ys[0], ys[1]))); lines.append(f"{ys[0]} ~~ {ys[1]}")
    for f in factors:
        if rng.random() < 0.15: lines.append(f"{f} ~~ 1*{f}")
    if nf >= 2 and rng.random() < 0.15: lines.append(f"{factors[0]} ~~ 0*{factors[1]}")
    if not lines: lines = ["y1 ~ w1"]
    return "\n".join(lines)

def run_nim(cases):
    return json.loads(subprocess.run([DRIVER], input=json.dumps(cases), capture_output=True, text=True, check=True).stdout)

def run_lavaan(cases):
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(cases, f); path = f.name
    out = subprocess.run(["Rscript", os.path.join(HERE, "oracle.R"), path], capture_output=True, text=True)
    if out.returncode != 0: raise SystemExit("R oracle failed:\n" + out.stderr[-800:])
    return json.loads(out.stdout)

def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    rng = random.Random(seed)
    cases = [gen(rng) for _ in range(n)]
    mine, ref = run_nim(cases), run_lavaan(cases)
    st = {k: 0 for k in ["cases", "df", "identified", "deficiency", "observed", "skipped", "unidentified_models",
                         "negative_df", "has_equality", "has_fixed_x", "has_NA_marker", "single_indicator", "multi_outcome"]}
    bad = []
    for i, (m, r, c) in enumerate(zip(mine, ref, cases)):
        if "error" in r:
            st["skipped"] += 1; continue          # lavaan itself cannot handle this model (e.g. no free parameters): no reference answer
        if "error" in m:
            bad.append((i, "nimdgm rejected the model", m["error"], c)); continue
        st["cases"] += 1
        dm, dr = m["free"] - m["rank"], r["free"] - r["rank"]
        def check(key, ok, detail=""):
            if ok: st[key] += 1
            else: bad.append((i, key, detail, c))
        check("df", m["df"] == r["df"], f"nimdgm df={m['df']} lavaan df={r['df']}")
        check("deficiency", dm == dr, f"nimdgm deficiency={dm} (free {m['free']}, rank {m['rank']}) lavaan deficiency={dr} (npar {r['free']}, rank {r['rank']})")
        check("identified", m["identified"] == (dr == 0), f"nimdgm={m['identified']} lavaan deficiency={dr}")
        check("observed", m["observed"] == r["observed"], f"{m['observed']} vs {r['observed']}")
        if dr > 0: st["unidentified_models"] += 1
        if r["df"] < 0: st["negative_df"] += 1
        if any(l.count("*") and l.split("*")[0].strip().split(" ")[-1].isalpha() for l in c.splitlines()): st["has_equality"] += 1
        if "w1" in c: st["has_fixed_x"] += 1
        if "NA*" in c: st["has_NA_marker"] += 1
        if "=~ x" in c and any(len(l.split("+")) == 1 and "=~" in l for l in c.splitlines()): st["single_indicator"] += 1
        if "y2" in c: st["multi_outcome"] += 1
    if os.environ.get("GOLDEN_OUT"):
        # a diverse slice of lavaan's answers, frozen for the offline Nim test (tests/data/sem_golden.json)
        want = {"unident": 30, "negdf": 12, "eq": 25, "fixedx": 20, "marker": 15, "other": 28}
        got = {k: 0 for k in want}; golden = []
        for c, m, r in zip(cases, mine, ref):
            if "error" in r or "error" in m: continue
            d = r["free"] - r["rank"]
            kind = ("negdf" if r["df"] < 0 else "unident" if d > 0 else "eq" if any(t in c for t in ("a*", "b*", "c*")) else
                    "fixedx" if "w1" in c else "marker" if "NA*" in c else "other")
            if got[kind] < want[kind]:
                got[kind] += 1
                golden.append({"model": c, "df": r["df"], "deficiency": d, "observed": r["observed"]})
        json.dump(golden, open(os.environ["GOLDEN_OUT"], "w"), separators=(",", ":"))
        print(f"wrote {len(golden)} golden models to {os.environ['GOLDEN_OUT']}", got)
    print(json.dumps(st))
    for b in bad[:6]:
        print(f"\nMISMATCH case {b[0]} [{b[1]}]: {b[2]}\n{b[3]}")
    print(f"\n{len(bad)} disagreement(s) in {st['cases']} models (seed {seed})")
    sys.exit(1 if bad else 0)

if __name__ == "__main__":
    main()
