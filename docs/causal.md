# Causal analysis on the figure

nimdgm can *compute* things about a causal diagram and draw the answer on it: which paths carry the effect, which paths bias it,
which variables to adjust for, which variables are valid instruments, and what the graph implies you can test.

```
diagram "Does smoking cause lung cancer?" {
  node Smoking role=exposure          node Cancer role=outcome
  node Age                            node Gene role=latent
  Age -> Smoking, Cancer              Gene -> Smoking, Cancer
  Smoking -> Cancer
  analyze paths adjustment instruments
}
```
```sh
nimdgm model.dgm model.pdf --report           # figure + text report
nimdgm --report model.dgm                     # analysis only, no image
nimdgm --analyze=all --report model.dag m.png # any input, e.g. a dagitty graph (see below)
```

## Model
* `->` is a causal arrow, `<->` an unmeasured common cause (a latent confounder), `role=latent` an unobserved variable.
  `role=exposure` and `role=outcome` mark X and Y (several of each are allowed, except for instruments).
* `role=adjusted` means *this variable is already conditioned on* (selection, stratification, a design choice). Biasing paths are
  reported **given** those nodes, and the report says whether that set is a valid adjustment set and, if not, why.
* Inhibition `-|` counts as a causal arrow. Self-loops are ignored (noted in the report). An undirected `--` edge or a directed
  cycle is an error that names the edge or the cycle.

## `analyze` statements
| statement | figure | report |
|---|---|---|
| `analyze paths` | causal paths **thick solid green**; open non-causal paths **thick dashed vermillion** | every causal path, every open biasing path with its kind (backdoor / other) and any collider that conditioning has opened |
| `analyze adjustment [set=N]` | the nodes of minimal set N (default 1): **double blue border + `adj` tag** | all minimal adjustment sets for the total effect, or why none exists (with an unblockable example path); validity of the `role=adjusted` set, with reasons |
| `analyze instruments` | instruments: **double purple border + `IV`** | each instrument, unconditional or given a set W |
| `analyze implications` | none | testable implications: `A _\|\|_ B \| C` for every separated pair of observed variables |
| `analyze dsep X [, X2] vs Y [, Y2] [given Z [, Z2]]` | none | TRUE / FALSE, with an open path if connected |
| `analyze all` | paths + adjustment + instruments | |

Highlights always differ in **line style or border as well as colour**, and under `publication_bw` they use black/dark grey only,
so the figure still reads in print and for readers with colour-vision deficiency. The legend gets matching entries automatically.
The CLI switches `--analyze=LIST` and `--report[=FILE]` do the same for inputs that have no `analyze` line.

## What is computed, and how
* **d-separation** on the DAG with each `<->` expanded into an explicit latent node (Koller & Friedman, reachability algorithm).
* **Adjustment sets** use the *adjustment criterion* (Shpitser, VanderWeele & Robins 2010; Perkovic et al. 2018): sound and complete.
  It is weaker than the classic backdoor criterion: a descendant of X that is not on a causal path to Y may be adjusted for;
  mediators and their descendants never may. Minimal sets are listed from separators of the moralised ancestral graph, so the list
  is complete (up to the stated search limit), not a heuristic sample.
* **Instruments**: Z is valid given W if W has no descendant of Y and no mediator, Z is d-separated from Y given W once the first
  edges of the proper causal paths are removed, and Z is d-connected to X given W. W is searched among the minimal separators
  (up to 3 nodes).
* **Limits**: searches stop at a budget and then say so in the report ("list truncated"). Path listings stop at 2000 paths.

## dagitty importer
nimdgm reads the graph syntax of [dagitty.net](https://dagitty.net) and the R package, so existing models draw directly:
```
dag M_bias { U1 [latent,pos="0,0"] U2 [latent,pos="2,0"] M [adjusted,pos="1,0.45"] X [exposure,pos="0,1"] Y [outcome,pos="2,1"]
             U1 -> X  U1 -> M  U2 -> M  U2 -> Y  X -> Y }
```
Supported: `dag` graphs; whitespace-separated statements; attributes `exposure outcome latent adjusted selected` (and `e o l a s`),
`label="..."`, `pos="x,y"`; edges `->`, `<-`, `<->`, `--`; chains `A -> B -> C`; groups `X -> {A B}`; quoted names; `#`/`//` comments.
If **every** node has a `pos` the author's layout is used (dagitty's y axis points down), otherwise the layered layout places the
nodes. `pdag`/`mag`/`pag` and partially directed marks (`@->`) are rejected with the line number. `selected` nodes are drawn as
conditioned with an `S` tag.

## How it is verified
`tools/causal_oracle/` compares nimdgm with the **reference implementation (dagitty)** and with `networkx` on random graphs (latent
nodes, bidirected edges, 5 to 11 nodes): minimal adjustment sets, the canonical set, validity of random sets, d-separation queries
(including colliders opened through descendants), testable implications and conditional instruments, through the whole path
dagitty text -> importer -> IR -> analysis. Result at the time of writing: **0 disagreements in more than 8,000 graphs** (final generator; earlier, weaker generator versions added about 2,400 more) (hundreds
with several minimal sets, with no admissible set, and with conditional instruments). The fuzzer itself was mutation-tested: five
injected bugs of the kinds that matter (ignored forbidden descendants, wrong collider handling, missing backdoor graph, mediators in
instrument sets, unmarried parents) are all detected; one mutant that survived was proven semantically equivalent.
`tests/data/causal_golden.json` freezes 70 of these cases so `tests/test_causal.nim` checks them offline.
```sh
tools/causal_oracle/setup.sh && python3 tools/causal_oracle/fuzz.py 1500 [seed]    # needs git, node, python3, nim
```
dagitty (GPL-2) is only cloned at test time as an oracle; none of its code is copied here.

## Not covered (yet)
Front-door and do-calculus identification beyond adjustment, selection-bias identification, PAG/MAG/CPDAG graphs, signed or
time-indexed graphs, and linear-model identification for SEM. The causal model is also not checked against data: this tool reasons
about the graph you draw, not about whether the graph is true.
