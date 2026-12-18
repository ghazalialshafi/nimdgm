# Roadmap: what is still missing for a great scientific diagram engine

Target (decided with the project owner): a universal, general-purpose, **pure-Nim** (libc/libm only) engine for **scientific,
mathematical and machine-learning diagrams**. Mathematics and ML first. Do **not** re-implement the chart types old nimdgm already
had (pie, sankey, gantt, treemap, ...) or Mermaid syntax. An optional Rust math backend (RaTeX) is allowed behind `mathBackend`;
the default must stay dependency-free.

## A. Publishing blockers (without these, figures cannot go into a paper)
1. ~~Vector PDF export with embedded fonts~~ **done in 0.7.0** (`docs/pdf.md`: subset TrueType, selectable text, gradients, soft masks).
   Still open: **TikZ export** for LaTeX users, EPS, PDF/A + tagged PDF, CFF fonts, scale-to-fit for pages above 14,400 pt.
2. ~~**Journal presets**~~ **done in 0.11.0** (`docs/journal.md`): `--width` / `--height` / `--margin` / `--dpi` with units, exact PDF / SVG page size, PNG `pHYs`,
   presets for Nature and IEEE column widths, minimum / maximum font and line lints. Still open: more presets (each needs a primary source), a "preferred line weight"
   normaliser, automatic relayout (wrapping) to reach a minimum font size instead of only reporting it.
3. **Figure composition**: panels (A, B, C) with shared legend, common scale, panel letters; free **annotations** (callouts, brackets,
   braces, notes, p-values, scale bars).
4. ~~**Accessibility and checks**~~ mostly **done in 0.11.0**: colour-vision and grayscale preview (PNG / GIF), WCAG contrast lint, minimum-font / line lint, overlap and
   edge-through-node lint. Still open: SVG `<title>/<desc>` alt text, a lint that finds meaning carried by colour alone, CVD preview for SVG / PDF, tolerance-based
   (not only exact) golden comparison for SVG / PDF.
5. **Layout lock**: persist manual nudges in a sidecar file so a figure does not reshuffle when the graph changes.

## B. Domain intelligence (what generic tools do not do; the real differentiator)
* ~~**Causal DAGs**: d-separation, colliders, backdoor paths, valid adjustment sets, instruments; highlight them on the figure.~~
  **Done in 0.8.0** (`docs/causal.md`, verified against dagitty). Still open: front-door / do-calculus identification, selection-bias
  identification, CPDAG/PAG graphs, `selected` handled in the criterion, edge routing that avoids nodes under heavy highlights.
* ~~**SEM**: degrees of freedom and a basic identification check~~ **done in 0.9.0** (`docs/sem.md`: df, generic local identification
  by Jacobian rank, unidentified parameters named and drawn, verified against lavaan). Still open: standardised-coefficient tables on the
  figure, mean structures, multiple groups, categorical indicators, empirical identification.
* **PRISMA / CONSORT / STROBE**: arithmetic consistency of the counts (published flow diagrams often do not add up).
* **Networks**: FLOPs / MACs and activation memory per layer next to the existing shape and parameter inference; per-block parameter breakdown.
* **Automata**: determinism / completeness check, string acceptance trace, subset construction / minimisation helpers.

## C. Importers (let people bring existing work; all through the plugin registry)
~~dagitty~~ (done, 0.8.0), ~~lavaan model strings~~ (done, 0.9.0), Graphviz DOT, a Mermaid *flowchart* subset (for migration only), GraphML, Newick (phylogeny),
Keras `model.summary()` / PyTorch module repr / ONNX / `torch.fx`, SBML/SBGN (pathways), transition-matrix CSV (Markov chains),
PRISMA counts from CSV.

## D. Diagram families still missing
**Mathematics**: Hasse diagrams (posets, lattices); trees (tidy, radial, syntax / parse trees, decision trees); proof trees and natural
deduction; string diagrams (monoidal categories, ZX-calculus); Cayley and general graph-theory drawings with coordinates and planar
embeddings; Young diagrams / tableaux; Dynkin diagrams; Venn / Euler diagrams; commutative-diagram extras (pullback/pushout corner
marks, 2-cells, adjunction helpers); Turing-machine and pushdown transitions (`a, b → R`); Petri nets; knot / braid diagrams.
**Machine learning**: computational / autodiff graphs; block macros (`block`, `repeat`, collapsible sections) so ResNet-50-size nets stay
readable; unrolled RNNs; encoder-decoder Transformers; GNN message passing; VAE / GAN / diffusion schematics; training and data pipelines.
**Statistics**: Bayesian networks with plate notation, factor graphs, HMM / CRF; multilevel path diagrams; health-economics Markov
cohort models; clinical decision trees; study timelines.
**Biology / chemistry / physics / engineering**: phylogenetic trees; pedigrees (Punnett, family trees); SBGN-style pathways; reaction
schemes with curved arrows; control-system block diagrams and signal-flow graphs; Feynman diagrams; energy-level diagrams; circuit
schematics. (Full skeletal chemical structures are a different product: use RDKit; do not build this.)

## E. Layout and routing
Obstacle-aware **orthogonal routing** and **ports** (edges leave from chosen sides); edge bundling; better crossing handling for long arcs;
extra layouts: tree (tidy / radial), force-directed, circular, swimlane, timeline. Grid layout currently does not route around objects.

## F. Math and text
RaTeX (or another full engine) behind `mathBackend`; `\color`, `align`, `substack`, `overbrace`, user macros; italic / sub / superscript
in *plain* (non-`$`) text; `\ce` chemistry; right-to-left and CJK text.

## G. Reach and tooling
CLI watch mode; browser playground (check whether the engine compiles with Nim's JS backend first); Quarto / Jupyter / R / Python
wrappers; GitHub Action; VS Code extension (syntax + live preview); docs site with a gallery; formal DSL grammar and error codes.

## H. Quality system (do this early)
* ~~**Golden-image tests**~~ **done in 0.11.0** (`docs/testing.md`: pixel comparison against `examples/*.png`, fingerprints for 63 more outputs, determinism tests, diff pictures,
  mutation-checked). Still open: a **gallery of real published figures** reproduced with nimdgm; confirming the fingerprints on macOS / Windows.
* **Benchmarks** against Graphviz / ggdag / TikZ (look, speed, determinism) and ~~performance on 1,000+ node graphs~~ **measured and fixed in 0.10.0** (`docs/performance.md`: quadratic label/arc/container
  placement made near-linear, streaming banded PNG with flat memory, pixel guard). Still open: Graphviz/ggdag/TikZ comparison, golden
  images for the look of the figures, multithreaded rasterising, `bidir`/`nested` at 5,000 nodes, GIF/palette memory.
* Layout **fuzzing** and property tests (no overlaps, labels clear, deterministic output).
* Licence audit of every bundled font; ~~CI~~ workflow written in 0.11.0 (`.github/workflows/ci.yml`) but **not yet run on GitHub**; semantic versioning; nimble package.

## Suggested order
1. ~~H (golden images + performance) and A1/A2 (PDF + journal presets)~~: done (0.7.0 to 0.11.0). Next in this group: run CI on GitHub, A4 leftovers.
2. B + C for causal DAGs / SEM and ML (dagitty, lavaan, Keras summary importers + adjustment sets + FLOPs).
3. D for mathematics and ML (Hasse + trees + proof trees; block macros; Bayesian nets with plates).
4. A3 (panels + annotations) and E (orthogonal routing / ports).
5. F/G (RaTeX, playground, wrappers).
