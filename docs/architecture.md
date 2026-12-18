# Architecture

```
text ──► diagrams/<plugin>.parse ─┐
Nim code ─► core/builder ─────────┴─► GraphIR (core/ir) ─► core/layout_driver ─► plugin.postLayout
                                                                 │                      │
                                          core/dagre_bridge ─ dagre_nim                 ▼
                                                                              core/painter ─► engine/gfx scene
                                                                                                │
                                                                       engine/svg ◄─────────────┼────► PureVG raster ─► png / gif
                                                                                                ▼
                                                                                   engine/pdf (+ ttfsubset)
```

| layer | files | knows about |
|---|---|---|
| engine | `src/engine/*` (`purevg`, `gfx`, `svg`, `pdf`, `ttfsubset`, `png`, `pngdec`, `imgdiff`, `gif`, `cvd`, `textmetrics`, `emoji`, `color`) | pixels, vectors, fonts |
| core | `src/core/*` | the IR, layout, routing, painting, themes; `render` (`computeFit`: output size), `lint` (figure checks), `journal` (lengths, presets) |
| diagrams | `src/diagrams/*` | one input language each |
| layout | `dagre_nim/` | layered graph layout only |

## Layout driver (`core/layout_driver.nim`)
1. Size every node from its text (`core/shapes.nim`); shapes grow so the text fits inside the outline.
2. **Pre-dagre filter**: self-loops and bidirectional edges (unless `route=dagre`) are removed so they cannot distort ranking.
3. dagre computes ranks, order, coordinates, cluster nesting and spline waypoints (`tier=` is implemented with a chain of zero-size rank anchors).
4. Pinned (`x`,`y`) nodes are moved; their edges become direct connections.
5. **Post-dagre router**
   * dagre edges: waypoints re-clipped to the true outline, drawn as a B-spline.
   * covariance arcs: cubic Béziers bowing away from the diagram centroid; if an intermediate node is hit the driver
     retries with taller, boxier arcs and then the other side; parallel arcs leave at different angles.
   * self-loops: teardrop on the side whose outward normal is least used by the node's other edges.
   * orthogonal: axis-aligned elbows with rounded corners (not obstacle-aware).
6. Labels are placed (dagre reserves room for centred labels), containers are fitted around their members (padding + header),
   and the content bounds are computed.

## What the driver does on top of dagre
* **Tiers** (`tier=N`): ranking-only *anchor* nodes (a dagre feature added for nimdgm) clamp nodes to a rank and are
  deleted straight after ranking, so they cannot disturb ordering, positions or bounds.
* **Declaration order**: dagre breaks ties between mirror-image layouts arbitrarily; the driver flips the cross axis when
  that brings nodes of each rank closer to the order they were declared in (geometry and crossings are unchanged).
* **Parallel edges**: several edges between the same pair are fanned out; exactly one edge each way becomes two mirrored
  gentle curves.
* **Labels**: placed on the *smoothed* edge, then slid along it (and beside it) until they touch neither a node nor another
  label; their backing matches the container they sit on.
* **Containers**: box = members, nested containers, loops and the edges lying wholly inside, plus padding and a header.
  Edges that pass a container keep clear of its drawn border (dagre is told about padding and header).
* **Text**: titles wrap at `wrap` px; titles are drawn heavier by overprinting (one font weight is bundled).

## Layout modes and plugins
`GraphIR.layoutMode` selects `layered` (dagre + custom routers) or `grid` (cells; straight / bent arrows; labels beside arrows). Both share
label placement (nodes, other labels *and other edges* are avoided), container fitting and bounds. Input languages are plugins over one
lexer (`diagrams/lexer`): `native` (diagrams) and `network` (`diagrams/mlarch`: layer vocabulary, topological shape inference,
parameter counting, IR construction with cards and merge nodes).

## Text and math
`core/richtext` splits every label line into plain and `$math$` segments and lays them out on one baseline; plain-only lines still
go through the engine's own label drawing (emoji included). `core/mathtext` parses a LaTeX subset and lays it out with TeX-style
rules (axis height, script shifts, fraction clearances, limits, stretchy delimiters, inter-atom spacing) into a `Box` of glyph runs,
rules, dots and paths. Glyph extents come from the real outlines (`glyphBoxOf`), so scripts and accents sit where the glyphs are.
The `Box` is the seam for alternative typesetters (`mathBackend`).

## Known limits
* Orthogonal routing does not avoid nodes; arcs and loops avoid *nodes* but not each other beyond the parallel-arc offsets.
* Edges to containers (rather than nodes) are not supported.
* Grid layout does not route around objects: arrows are straight (or bent by `bend=`), cells are yours to choose.
* Math: the subset in `docs/math.md`; lines that contain math do not render colour emoji; matrices are centred per column.
* dagre decides the order of nodes inside a rank; use `tier=`, `x=`/`y=` or edge `weight` to steer it.
