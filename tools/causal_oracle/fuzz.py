#!/usr/bin/env python3
"""Differential fuzzing of nimdgm's causal analysis against the reference dagitty implementation (and networkx).

  tools/causal_oracle/setup.sh           # once: clones dagitty, builds the driver
  python3 tools/causal_oracle/fuzz.py 1500 [seed]

Random DAGs with latent nodes and bidirected edges are written in dagitty syntax; both implementations answer:
minimal adjustment sets, canonical set, validity of random sets, d-separation queries (also checked against networkx),
testable implications and conditional instruments. Exits 1 on any disagreement."""
import itertools, json, os, random, subprocess, sys
import networkx as nx

HERE = os.path.dirname(os.path.abspath(__file__))
DRIVER = os.environ.get("CAUSAL_DRIVER", "/tmp/causal_driver")
ALG = os.environ.get("DAGITTY_ALG", "/tmp/oracle/dagitty/r/inst/js/dagitty-alg.js")
LETTERS = "ABCDEFGHIJKLMNOP"

def gen(rng):
    n = rng.randint(5, 11)
    names = list(LETTERS[:n])
    order = names[:]; rng.shuffle(order)
    p = rng.choice([0.2, 0.3, 0.4, 0.55])
    edges = [(order[i], order[j]) for i in range(n) for j in range(i + 1, n) if rng.random() < p]
    # exposure early-ish, outcome late-ish, so that confounders, mediators, colliders and descendants all occur
    ix = rng.randint(1, max(1, n // 2)); iy = rng.randint(max(ix + 1, n // 2), n - 1)
    x, y = order[ix], order[iy]
    if rng.random() < 0.7 and (x, y) not in edges: edges.append((x, y))
    if rng.random() < 0.55:    # confounder chains: redundant ways to block a backdoor path => several minimal sets
        early = order[:ix]
        for a in early:
            if rng.random() < 0.55: edges.append((a, x))
            if rng.random() < 0.5: edges.append((a, y))
        for i in range(len(early)):
            for j in range(i + 1, len(early)):
                if rng.random() < 0.45: edges.append((early[i], early[j]))
        edges = list(dict.fromkeys(edges))
    if rng.random() < 0.3:     # a clean instrument-like parent of X with no other children
        z = order[0]
        edges = [e for e in edges if e[0] != z] + [(z, x)]
    latent = {v for v in names if v not in (x, y) and rng.random() < 0.18}
    bi = set()
    for _ in range(rng.choice([0, 0, 1, 1, 2])):
        a, b = rng.sample(names, 2)
        bi.add(tuple(sorted((a, b))))
    lines = ["dag {"]
    for v in names:
        a = ["exposure"] if v == x else ["outcome"] if v == y else ["latent"] if v in latent else []
        lines.append(f"  {v} [{','.join(a)}]" if a else f"  {v}")
    lines += [f"  {a} -> {b}" for a, b in edges] + [f"  {a} <-> {b}" for a, b in sorted(bi)] + ["}"]
    obs = [v for v in names if v not in latent]
    queries = []
    for _ in range(6):
        pool = names[:]; rng.shuffle(pool)
        kx, ky, kz = rng.randint(1, 2), rng.randint(1, 2), rng.randint(0, 3)
        queries.append({"x": pool[:kx], "y": pool[kx:kx + ky], "z": pool[kx + ky:kx + ky + kz]})
    cand = [v for v in obs if v not in (x, y)]
    zsets = [rng.sample(cand, rng.randint(0, len(cand))) for _ in range(8)]
    # targeted: colliders opened through a DESCENDANT of the conditioning set (the classic place for bugs)
    G = nx.DiGraph(); G.add_nodes_from(names); G.add_edges_from(edges)
    for i2, (a, b) in enumerate(sorted(bi)):
        G.add_edge(f"L{i2}", a); G.add_edge(f"L{i2}", b)
    colliders = [v for v in G.nodes if G.in_degree(v) >= 2]
    for _ in range(6):
        if not colliders: break
        c = rng.choice(colliders)
        desc = [d for d in nx.descendants(G, c) if d in names]
        ps = [p for p in nx.ancestors(G, c) if p in names]
        if len(ps) < 2: continue
        a, b = rng.sample(ps, 2)
        z = [rng.choice(desc)] if desc and rng.random() < 0.8 else [c]
        z = [v for v in z if v not in (a, b)]
        queries.append({"x": [a], "y": [b], "z": z})
        zc = sorted(set(z) & set(cand))
        if zc: zsets.append(zc + rng.sample(cand, min(len(cand), rng.randint(0, 2))))
    zsets = [sorted(set(z)) for z in zsets]
    return {"dag": "\n".join(lines), "queries": queries, "zsets": zsets,
            "_edges": edges, "_bi": sorted(bi), "_names": names, "_x": x, "_y": y}

def nx_dsep(case, q):
    G = nx.DiGraph(); G.add_nodes_from(case["_names"]); G.add_edges_from(case["_edges"])
    for i, (a, b) in enumerate(case["_bi"]):
        G.add_edge(f"L{i}", a); G.add_edge(f"L{i}", b)
    return nx.is_d_separator(G, set(q["x"]), set(q["y"]), set(q["z"]))

def norm_sets(ss): return sorted(sorted(s) for s in ss)
def norm_imps(imps): return {frozenset(i[:2]): {frozenset(s) for s in i[2]} for i in imps}

def main():
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    rng = random.Random(seed)
    cases = [gen(rng) for _ in range(count)]
    public = [{k: v for k, v in c.items() if not k.startswith("_")} for c in cases]
    ref = json.loads(subprocess.run(["node", os.path.join(HERE, "oracle.js")], input=json.dumps(public),
                                    capture_output=True, text=True, env={**os.environ, "DAGITTY_ALG": ALG}, check=True).stdout)
    stats = {k: 0 for k in ["cases", "adjustment", "canonical", "isAdj", "dsep", "dsep_networkx", "paths", "implications",
                            "iv_sets", "iv_extra", "iv_pairs_sound", "self", "skipped", "no_set", "empty_set", "multi_set", "iv_nonempty", "iv_conditional", "imp_nonempty", "latent_graphs", "bidirected_graphs"]}
    bad = []
    for i, (c, r) in enumerate(zip(public, ref)):
        if "error" in r:
            stats["skipped"] += 1; bad.append((i, "dagitty error", r["error"], c["dag"])); continue
        pairs = [[z, w] for z, w in r["instruments"]]
        out = subprocess.run([DRIVER], input=json.dumps({**c, "ivPairs": pairs}), capture_output=True, text=True)
        if out.returncode != 0:
            bad.append((i, "driver crashed", out.stderr[-300:], c["dag"])); continue
        m = json.loads(out.stdout)
        stats["cases"] += 1
        def check(key, ok, detail=""):
            if ok: stats[key] += 1
            else: bad.append((i, key, detail, c["dag"]))
        a_mine, a_ref = norm_sets(m["adjustment"]["sets"]), norm_sets(r["adjustment"]["sets"])
        check("adjustment", a_mine == a_ref, f"mine={a_mine} dagitty={a_ref}")
        if not a_ref: stats["no_set"] += 1
        elif a_ref == [[]]: stats["empty_set"] += 1
        elif len(a_ref) > 1: stats["multi_set"] += 1
        check("canonical", m["canonical"]["exists"] == r["canonical"]["exists"] and
              (not r["canonical"]["exists"] or sorted(m["canonical"]["set"]) == r["canonical"]["set"]),
              f"mine={m['canonical']} dagitty={r['canonical']}")
        check("isAdj", m["isAdj"] == r["isAdj"], f"zsets={c['zsets']} mine={m['isAdj']} dagitty={r['isAdj']}")
        check("dsep", m["dsep"] == r["dsep"], f"queries={c['queries']} mine={m['dsep']} dagitty={r['dsep']}")
        nxr = [nx_dsep(cases[i], q) for q in c["queries"]]
        check("dsep_networkx", m["dsep"] == nxr, f"mine={m['dsep']} networkx={nxr}")
        check("paths", all(m["pathsAgree"]), "open-path existence disagrees with d-connection")
        check("implications", norm_imps(m["implications"]) == norm_imps(r["implications"]),
              f"mine={m['implications']} dagitty={r['implications']}")
        zm = {z for z, w in m["instruments"]}; zr = {z for z, w in r["instruments"]}
        check("iv_sets", zr <= zm, f"dagitty instruments {sorted(zr)} not all found; mine {sorted(zm)}")
        check("iv_pairs_sound", all(m["ivCheck"]) if r["instruments"] else True, f"dagitty pairs rejected: {pairs} -> {m['ivCheck']}")
        check("iv_extra", zm == zr, f"nimdgm reports extra instruments {sorted(zm - zr)} that dagitty does not")
        if r["instruments"]: stats["iv_nonempty"] += 1
        if any(w for z, w in r["instruments"]): stats["iv_conditional"] += 1
        if r["implications"]: stats["imp_nonempty"] += 1
        if "latent" in c["dag"]: stats["latent_graphs"] += 1
        if "<->" in c["dag"]: stats["bidirected_graphs"] += 1
        check("self", m["selfCheck"]["valid"] and m["selfCheck"]["minimal"], str(m["selfCheck"]))
    if os.environ.get("GOLDEN_OUT"):
        # a diverse slice of the reference answers, frozen for the offline Nim test (tests/data/causal_golden.json)
        want = {"none": 14, "multi": 14, "empty": 12, "cond_iv": 14, "other": 16}
        got = {k: 0 for k in want}; golden = []
        for c, r in zip(public, ref):
            if "error" in r: continue
            sets = norm_sets(r["adjustment"]["sets"])
            kind = ("none" if not sets else "multi" if len(sets) > 1 else "empty" if sets == [[]] else
                    "cond_iv" if any(w for z, w in r["instruments"]) else "other")
            if got[kind] < want[kind]:
                got[kind] += 1
                golden.append({"dag": c["dag"], "queries": c["queries"], "zsets": c["zsets"],
                               "ref": {"adjustment": sets, "canonical": r["canonical"], "isAdj": r["isAdj"], "dsep": r["dsep"],
                                       "implications": [[a, b, norm_sets(ss)] for a, b, ss in r["implications"]],
                                       "instruments": sorted({z for z, w in r["instruments"]})}})
        json.dump(golden, open(os.environ["GOLDEN_OUT"], "w"), separators=(",", ":"))
        print(f"wrote {len(golden)} golden cases to {os.environ['GOLDEN_OUT']}", got)
    print(json.dumps(stats))
    for b in bad[:8]:
        print(f"\nMISMATCH case {b[0]} [{b[1]}]: {b[2]}\n{b[3]}")
    print(f"\n{len(bad)} disagreement(s) in {stats['cases']} graphs (seed {seed})")
    sys.exit(1 if bad else 0)

if __name__ == "__main__":
    main()
