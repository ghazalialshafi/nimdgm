#!/usr/bin/env python3
"""Benchmark graph generator.  gen.py N [kind] [seed] > graph.dgm
kinds: dag (sparse random DAG, ~1.5 edges/node, local edges), tree (random tree), grid (cells with right/down edges),
       labelled (dag with an edge label on every edge), groups (dag partitioned into clusters of 20),
       bidir (every 3rd edge is <-> , drawn as a curved arc), dense (~6 edges/node), loops (every 5th node has a self-loop),
       math (labels with inline LaTeX), nested (3-level nested groups), wide (dag with long node titles that wrap)."""
import random, sys
n = int(sys.argv[1]); kind = sys.argv[2] if len(sys.argv) > 2 else "dag"; rng = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 1)
out = ['diagram "bench %s %d" {' % (kind, n), "  direction TB"]
edges = []
if kind == "tree":
    edges = [(rng.randint(max(0, i - 8), i - 1), i) for i in range(1, n)]
elif kind == "grid":
    w = max(2, int(n ** 0.5))
    for i in range(n):
        if (i + 1) % w and i + 1 < n: edges.append((i, i + 1))
        if i + w < n: edges.append((i, i + w))
else:
    for i in range(1, n):
        for _ in range(rng.choice([4, 6, 8]) if kind == "dense" else rng.choice([1, 1, 2])):
            edges.append((rng.randint(max(0, i - 15), i - 1), i))
    edges = list(dict.fromkeys(edges))
if kind == "nested":
    for g in range(0, n, 100):
        out.append('  group a%d "Outer %d" {' % (g // 100, g // 100))
        for h in range(g, min(n, g + 100), 25):
            out.append('    group b%d "Mid %d" {' % (h // 25, h // 25))
            for k in range(h, min(n, h + 25), 5):
                out.append('      group c%d "Inner %d" {' % (k // 5, k // 5))
                for i in range(k, min(n, k + 5)): out.append('        node n%d "Node %d"' % (i, i))
                out.append("      }")
            out.append("    }")
        out.append("  }")
elif kind == "groups":
    for g in range(0, n, 20):
        out.append('  group g%d "Group %d" {' % (g // 20, g // 20))
        for i in range(g, min(n, g + 20)): out.append('    node n%d "Node %d"' % (i, i))
        out.append("  }")
else:
    for i in range(n):
        title = "Node %d" % i
        if kind == "wide": title = "A long descriptive title for node number %d that must wrap" % i
        if kind == "math": title = "Node $x_{%d}^2$" % i
        out.append('  node n%d "%s"' % (i, title.replace("\\", "\\\\")))
for j, (a, b) in enumerate(edges):
    if kind == "bidir" and j % 3 == 0: out.append('  n%d <-> n%d' % (a, b))
    elif kind == "math": out.append('  n%d -> n%d "$\\alpha_{%d}$"' % (a, b, j % 9))
    else: out.append('  n%d -> n%d%s' % (a, b, ' "e%d"' % (a % 7) if kind == "labelled" else ""))
if kind == "loops":
    for i in range(0, n, 5): out.append('  n%d -> n%d' % (i, i))
out.append("}")
print("\n".join(out))
