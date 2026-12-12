# The native diagram language

Line oriented. `#` and `//` start comments; `;` separates statements on one line; strings use `"..."` with `\n`, `\"`.

```
diagram "Title" {                # `graph` works too
  direction LR                   # TB (default) | BT | LR | RL
  theme okabe_ito                # publication_bw | okabe_ito | academic_blue | dark_slate
  spacing nodes=50 ranks=70      # optional dagre separations
  wrap 180                       # wrap titles wider than 180 px (default 210, 0 = off)
  legend title="Key"             # key for the roles / edge types used
  class manifest shape=rectangle role=observed

  group cell "Cell" dashed padding=16 direction=LR {    # containers nest; direction = this group's own layout direction
    node X "Smoking" role=exposure
  }
  node Y "Lung\ncancer" role=outcome shape=oval badge="Z"
  X -> Y "effect" style=dashed
}
```

## node ID ["Title"] [attr=value ...]
| attribute | values |
|---|---|
| `role` | default latent observed constant exposure outcome confounder adjusted process decision annotation |
| `shape` | rectangle rounded oval circle diamond triangle hexagon card (default follows the role) |
| `fill` `stroke` `text` | `#rrggbb`, `#rgb`, `rgb(r,g,b)`, or a name (white black red green blue gray orange skyblue bluishgreen yellow vermillion purple) |
| `badge` | small tag on the top-right corner (`"Z"`, `"S=1"`) |
| `double`, `dashed` | `true`/`false`: second inner outline, dashed outline |
| `subtitle`, `metric="Key\|Value"` | extra lines (`Key: Value`) |
| `section="Heading"`, `row="Label\|Value"` | card sections; values are right-aligned |
| `tier=N` | force rank N (0 = first) |
| `x=… y=…` | pin the centre (both required); edges to pinned nodes are re-routed |
| `size=120x40`, `strokewidth=N` | explicit size / outline width |
| `cell=col,row` | grid layout position (see [grid.md](grid.md)) |
| `start=true` | automaton start state: an arrow comes in from the side the layout flows from (self-loops avoid that side) |
| `accept=true` | accepting state: double border, circle unless a shape is given |

## Edges: `A op B [op C ...] [attr=value ...] ["label"]`
| operator | meaning |
|---|---|
| `->` | directed |
| `<->` | bidirectional; routed as a curved covariance arc, not part of ranking |
| `--` | undirected |
| `-\|` | inhibition (flat-bar head ⊣) |
| `==` | undirected double line (equality) |
| `-->` / `..>` | directed, dashed / dotted |

`A -> A` is a self-loop (teardrop on the outer side that is free of other edges). A trailing string labels the **last**
edge of a chain. Attributes apply to every edge of the chain.

| attribute | values |
|---|---|
| `style` | solid dashed dotted double |
| `route` | dagre (spline) curved orthogonal |
| `head`, `tail` | arrow bar diamond circle none twohead hook mapsto |
| `label`, `at`, `offset="dx,dy"` | label text; placement center / source / target / offset |
| `color`, `width`, `weight`, `minlen` | line colour / width, dagre weight and minimum rank span |
| `side` | loops: which side of the node the loop sits on; other edges: which side of the arrow the label sits on (top right bottom left) |
| `bulge` | arc height in px (0 = automatic) |
| `bend` | grid layout: curve the arrow by N px (positive = left of travel) |

Errors name the line and list the valid values.

## Fan-in / fan-out
`A, B -> C, D` creates all four edges; `a -> b, c -> d` chains through lists. A trailing label belongs to the last hop.

## Classes
`class NAME attr=value ...` defines a bundle; `node X class=NAME` / `A -> B class=NAME` applies it (later attributes
override). Node keys and edge keys can be mixed in one class; each target takes the keys that apply to it.

## Legend
`legend [title="Key"] [role="label" ...] [bidirectional|inhibition|undirected|selfloop|dashed|dotted="label" ...]`
adds a key below the diagram listing the roles and edge types that occur (swatches are drawn by the diagram's own
painters). `dashed`/`dotted`/`selfloop` entries appear only when you give them a label.

## Groups with their own direction
`group g "Title" direction=TB { ... }` lays that group out on its own (dagre cluster `rankdir`) and places it as a block
in the parent layout. Groups may nest inside it.

## Math
Labels accept inline LaTeX in `$...$` (Greek, fractions, sums, matrices, hats ...). See [math.md](math.md).

## Other layouts and languages
`layout grid` with `cell=` for commutative diagrams: [grid.md](grid.md). Files that start with `network` use the
neural-network language: [network.md](network.md).


## `analyze` (causal analysis)
Inside a `diagram`: `analyze paths | adjustment [set=N] | instruments | implications | all | dsep X, X2 vs Y given Z`.
It computes d-separation, backdoor/biasing paths, minimal adjustment sets and instruments for the nodes with `role=exposure` /
`role=outcome` (`role=latent` for unobserved variables, `<->` for latent common causes, `role=adjusted` for variables already
conditioned on), highlights the result on the figure and produces a text report (`nimdgm --report`). See [causal.md](causal.md).

`analyze sem` checks degrees of freedom and identification of a structural equation model (`fixed=V` and `param=name` edge
attributes, `role=latent`); see [sem.md](sem.md).
