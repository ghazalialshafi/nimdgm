<p align="center">
  <img src="docs/gallery/banner.png" alt="nimdgm: scientific diagrams from text" width="100%">
</p>

<p align="center">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-2ea44f"></a>
  <img alt="Nim 2" src="https://img.shields.io/badge/Nim-%E2%89%A5%202.0-ffe953?logo=nim&logoColor=white&labelColor=3b3b3b">
  <a href="https://github.com/ghazalialshafi/nimdgm/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/ghazalialshafi/nimdgm/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Pure Nim, libc and libm only" src="https://img.shields.io/badge/dependencies-none-blue">
  <img alt="Output formats" src="https://img.shields.io/badge/output-PNG%20%C2%B7%20GIF%20%C2%B7%20SVG%20%C2%B7%20PDF-8250df">
  <img alt="Verified against dagitty and lavaan" src="https://img.shields.io/badge/verified%20against-dagitty%20%C2%B7%20lavaan-d73a4a">
</p>

<h3 align="center">Write a diagram as text. Get a publication-ready figure, and the analysis behind it.</h3>

<p align="center">
  <a href="#gallery">Gallery</a> &middot;
  <a href="#quick-start">Quick start</a> &middot;
  <a href="#the-language">Language</a> &middot;
  <a href="#analysis-on-the-figure">Analysis</a> &middot;
  <a href="#documentation">Docs</a> &middot;
  <a href="#how-it-is-verified">Verification</a>
</p>

---

**nimdgm** is a diagramming engine for science, written in pure Nim. You describe a causal graph, a structural equation model, a
neural network, a commutative diagram, an automaton or a pathway in a small text language (or import it from
**dagitty** / **lavaan**), and nimdgm lays it out, typesets the maths, and writes **PNG, GIF, SVG or a vector PDF with embedded fonts**.
It also *understands* causal and SEM models: it computes adjustment sets, instruments and identification, and draws the answer on the figure.

* **One text file, four formats.** PDFs are vector, with subset fonts and selectable text; the colour palette is colour-blind safe and
  every highlight also differs in line style, so figures survive grayscale printing.
* **It knows the science.** d-separation, backdoor and collider-opened paths, minimal adjustment sets, instrumental variables,
  testable implications, SEM degrees of freedom and *which parameters are not identified*.
* **Real maths in every label.** Inline LaTeX (fractions, sums with limits, matrices, accents, `\mathcal`, `\mathbb`, arrows) set with serif and italic faces.
* **Neural networks from a layer list.** Write the layers; shapes and parameter counts are inferred and checked.
* **Fast and light.** 5,000-node graphs lay out in 1 to 4 s; PNG output streams in bands, so a 200-megapixel image needs about 200 MB.
* **Nothing to install.** Pure Nim standard library plus libc/libm. No Graphviz, no Cairo, no LaTeX, no Python.
* **Checked against the reference tools**, not just against itself (see [How it is verified](#how-it-is-verified)).

## Gallery

Click any image for the full-size render and the source file beside it. Everything below was produced by `bin/nimdgm` from the files in [`examples/`](examples).

### Causal inference
<table>
<tr><td align="center" valign="top" width="50%"><a href="examples/causal_analysis.png"><img src="docs/gallery/causal_analysis.png" width="400" alt="What to adjust for"></a><br><b>What to adjust for</b><br><sub>paths, adjustment sets and instruments computed and drawn &middot; <a href="examples/causal_analysis.dgm">source</a></sub></td><td align="center" valign="top" width="50%"><a href="examples/m_bias.png"><img src="docs/gallery/m_bias.png" width="400" alt="M-bias"></a><br><b>M-bias</b><br><sub>conditioning on a collider opens a path (dagitty syntax) &middot; <a href="examples/m_bias.dag">source</a></sub></td></tr>
<tr><td align="center" valign="top" width="50%"><a href="examples/mediation.png"><img src="docs/gallery/mediation.png" width="400" alt="Mediation / SEM path model"></a><br><b>Mediation / SEM path model</b><br><sub>estimates shown on the edges &middot; <a href="examples/mediation.dgm">source</a></sub></td><td align="center" valign="top" width="50%"><a href="examples/causal_dag.png"><img src="docs/gallery/causal_dag.png" width="400" alt="Confounding and a collider"></a><br><b>Confounding and a collider</b><br><sub>roles, double borders, badges, legend &middot; <a href="examples/causal_dag.dgm">source</a></sub></td></tr>
</table>

### Structural equation models
<table>
<tr><td align="center" valign="top" width="50%"><a href="examples/lavaan_sem.png"><img src="docs/gallery/lavaan_sem.png" width="400" alt="lavaan model, drawn"></a><br><b>lavaan model, drawn</b><br><sub>lavaan&rsquo;s silent defaults made visible, df computed &middot; <a href="examples/lavaan_sem.lav">source</a></sub></td><td align="center" valign="top" width="50%"><a href="examples/sem_identification.png"><img src="docs/gallery/sem_identification.png" width="400" alt="Is it identified?"></a><br><b>Is it identified?</b><br><sub>the unscaled factor is found and marked &middot; <a href="examples/sem_identification.dgm">source</a></sub></td></tr>
<tr><td align="center" valign="top" width="50%"><a href="examples/sem.png"><img src="docs/gallery/sem.png" width="400" alt="Two-factor SEM"></a><br><b>Two-factor SEM</b><br><sub>a hand-drawn model with estimates &middot; <a href="examples/sem.dgm">source</a></sub></td><td></td></tr>
</table>

### Machine learning
<p align="center"><a href="examples/lenet.png"><img src="docs/gallery/lenet.png" width="800" alt="LeNet-style classifier"></a><br><b>LeNet-style classifier</b> &middot; <sub>shapes and parameter counts inferred from the layer list &middot; <a href="examples/lenet.dgm">source</a></sub></p>
<p align="center"><a href="examples/neural_net.png"><img src="docs/gallery/neural_net.png" width="800" alt="Small CNN classifier"></a><br><b>Small CNN classifier</b> &middot; <sub>block diagram with the same inference &middot; <a href="examples/neural_net.dgm">source</a></sub></p>
<p align="center"><a href="examples/ml_math.png"><img src="docs/gallery/ml_math.png" width="800" alt="Logistic regression with L2 regularisation"></a><br><b>Logistic regression with L2 regularisation</b> &middot; <sub>LaTeX in every label &middot; <a href="examples/ml_math.dgm">source</a></sub></p>
<table>
<tr><td align="center" valign="top" width="50%"><a href="examples/resnet_block.png"><img src="docs/gallery/resnet_block.png" width="400" alt="ResNet-18 basic block"></a><br><b>ResNet-18 basic block</b><br><sub>skip connection, 74k parameters &middot; <a href="examples/resnet_block.dgm">source</a></sub></td><td align="center" valign="top" width="50%"><a href="examples/transformer_block.png"><img src="docs/gallery/transformer_block.png" width="400" alt="Transformer encoder block"></a><br><b>Transformer encoder block</b><br><sub>18.5M parameters &middot; <a href="examples/transformer_block.dgm">source</a></sub></td></tr>
<tr><td align="center" valign="top" width="50%"><a href="examples/unet_mini.png"><img src="docs/gallery/unet_mini.png" width="400" alt="Mini U-Net"></a><br><b>Mini U-Net</b><br><sub>encoder, decoder, skip links &middot; <a href="examples/unet_mini.dgm">source</a></sub></td><td></td></tr>
</table>

### Mathematics and computation
<table>
<tr><td align="center" valign="top" width="50%"><a href="examples/naturality_square.png"><img src="docs/gallery/naturality_square.png" width="400" alt="Naturality square"></a><br><b>Naturality square</b><br><sub>commutative diagram on a grid &middot; <a href="examples/naturality_square.dgm">source</a></sub></td><td align="center" valign="top" width="50%"><a href="examples/exact_sequence.png"><img src="docs/gallery/exact_sequence.png" width="400" alt="Short exact sequence"></a><br><b>Short exact sequence</b><br><sub>hooked and onto arrows &middot; <a href="examples/exact_sequence.dgm">source</a></sub></td></tr>
<tr><td align="center" valign="top" width="50%"><a href="examples/universal_property.png"><img src="docs/gallery/universal_property.png" width="400" alt="Universal property of the product"></a><br><b>Universal property of the product</b><br><sub>dashed unique arrow &middot; <a href="examples/universal_property.dgm">source</a></sub></td><td align="center" valign="top" width="50%"><a href="examples/automaton.png"><img src="docs/gallery/automaton.png" width="400" alt="DFA: multiples of 3"></a><br><b>DFA: multiples of 3</b><br><sub>start arrow, accepting states &middot; <a href="examples/automaton.dgm">source</a></sub></td></tr>
<tr><td align="center" valign="top" width="50%"><a href="examples/nfa_epsilon.png"><img src="docs/gallery/nfa_epsilon.png" width="400" alt="NFA with &epsilon;-moves"></a><br><b>NFA with &epsilon;-moves</b><br><sub>self-loops and parallel edges &middot; <a href="examples/nfa_epsilon.dgm">source</a></sub></td><td align="center" valign="top" width="50%"><a href="examples/markov.png"><img src="docs/gallery/markov.png" width="400" alt="Weather Markov chain"></a><br><b>Weather Markov chain</b><br><sub>transition probabilities &middot; <a href="examples/markov.dgm">source</a></sub></td></tr>
</table>

### Biology and evidence synthesis
<table>
<tr><td align="center" valign="top" width="50%"><a href="examples/pathway.png"><img src="docs/gallery/pathway.png" width="400" alt="p53 / Mdm2 feedback"></a><br><b>p53 / Mdm2 feedback</b><br><sub>inhibition, compartments, self-loop &middot; <a href="examples/pathway.dgm">source</a></sub></td><td align="center" valign="top" width="50%"><a href="examples/gene_network.png"><img src="docs/gallery/gene_network.png" width="400" alt="Cell-cycle checkpoint network"></a><br><b>Cell-cycle checkpoint network</b><br><sub>nested groups, mutual regulation &middot; <a href="examples/gene_network.dgm">source</a></sub></td></tr>
<tr><td align="center" valign="top" width="50%"><a href="examples/prisma.png"><img src="docs/gallery/prisma.png" width="400" alt="PRISMA flow"></a><br><b>PRISMA flow</b><br><sub>cards with right-aligned counts &middot; <a href="examples/prisma.dgm">source</a></sub></td><td></td></tr>
</table>

## Quick start

```sh
git clone https://github.com/ghazalialshafi/nimdgm
cd nimdgm
./build.sh                          # needs Nim >= 2.0 (developed with 2.2.12); nothing else to install
bin/nimdgm examples/causal_dag.dgm figure.png
bin/nimdgm examples/causal_dag.dgm figure.pdf      # vector, fonts embedded
bin/nimdgm --theme=publication_bw examples/sem.dgm sem.svg
bin/nimdgm --preset=nature-1col --lint examples/sem.dgm fig.pdf   # exactly 89 mm wide, checked at that size
```

The format comes from the output extension (`.png`, `.gif`, `.svg`, `.pdf`). Useful options: `--scale=N` (pixel scale for PNG/GIF),
`--theme=NAME` (`okabe_ito`, `publication_bw`, `academic_blue`, `dark_slate`), `--analyze=LIST` and `--report` (causal / SEM analysis),
`--max-pixels=N`, `--colors=N` (palette PNG). For papers: `--width=85mm` / `--preset=NAME` / `--dpi=N` fit the figure to a physical size,
`--lint` checks text and line size in points, contrast and overlaps at that size, and `--simulate=deuteranopia|...|grayscale` previews colour-vision
deficiency ([docs/journal.md](docs/journal.md)). `bin/nimdgm --help` lists everything.

**As a library** (Nim):

```nim
import nimdgm

let src = readFile("examples/causal_analysis.dgm")
renderDiagramToFile(src, "figure.pdf", "fonts/DejaVuSans.ttf")   # png, gif, svg or pdf from the extension
echo analyzeDiagram(src)                                          # the text report of the analyses in the diagram

var d = newDiagram("Causal model").direction(dirLR)               # or build the diagram in code
discard d.node("Z", "Age").role(nrConfounder)
discard d.node("X", "Smoking").role(nrExposure)
discard d.node("Y", "Lung cancer").role(nrOutcome)
discard d.edge("Z", "X"); discard d.edge("Z", "Y"); discard d.edge("X", "Y").label("effect")
```

## The language

Diagrams are plain text: nodes (with roles, shapes and inline maths), edges with a small set of operators
(`->` `<->` `--` `-|` `==` `-->` `..>`), groups, classes, themes and analyses. Here is the source of the first gallery image:

```
diagram "Smoking and lung cancer: what to adjust for" {
  direction LR
  node Smoking "Smoking" role=exposure
  node Cancer "Lung cancer" role=outcome
  node Tar "Tar deposits" role=observed
  node Age "Age" role=observed
  node SES "Socio-economic\nstatus" role=observed
  node Gene "Genotype" role=latent
  node Screen "Screening" role=observed
  node Price "Tobacco tax" role=observed

  Price -> Smoking
  Smoking -> Tar -> Cancer
  Age -> Smoking
  Age -> Cancer
  SES -> Smoking
  SES -> Cancer
  Gene -> Smoking
  Gene -> Cancer
  Smoking -> Screen
  Cancer -> Screen

  analyze paths adjustment instruments
}
```

There is also a compact `network` language for neural architectures, a grid layout for commutative diagrams, and importers that
recognise **dagitty** graphs and **lavaan** model strings automatically. See [docs/dsl.md](docs/dsl.md), [docs/network.md](docs/network.md),
[docs/grid.md](docs/grid.md) and [docs/math.md](docs/math.md).

## Analysis on the figure

Add `analyze` lines (or pass `--analyze=all --report`) and nimdgm computes the answer, restyles the diagram, and prints a report.
For the example above:

```text
Causal analysis of "Smoking and lung cancer: what to adjust for"
  exposure: Smoking   outcome: Cancer   latent: Gene
Causal paths Smoking -> Cancer (1):
  Smoking -> Tar -> Cancer
Open biasing paths (nothing conditioned on) (3):
  Smoking <- Age -> Cancer    [backdoor]
  Smoking <- SES -> Cancer    [backdoor]
  Smoking <- Gene -> Cancer    [backdoor]
Minimal adjustment sets for the total effect Smoking -> Cancer:
  none: no set of observed variables blocks every non-causal path
  e.g. unblockable path: Smoking <- Gene -> Cancer
Instrumental variables for Smoking -> Cancer:
  Price  (unconditional)
```

Causal paths are drawn thick and green, open biasing paths thick, dashed and vermillion, the adjustment set gets a double border,
instruments get an `IV` tag, and the legend explains each. Under the `publication_bw` theme the same information is carried by line style alone.
Details: [docs/causal.md](docs/causal.md).

**SEM identification** works the same way. A lavaan model string:

```
# nimdgm: analyze sem
# nimdgm: title "Three-factor model with a structural part (lavaan syntax)"
# Measurement model
visual  =~ x1 + x2 + x3
textual =~ x4 + x5 + x6
speed   =~ x7 + x8 + x9
# Structural part
speed ~ visual + textual
```

reports degrees of freedom and identification, and marks any parameter that cannot be determined from the data:

```text
SEM identification of "Three-factor model with a structural part (lavaan syntax)"
  variables: 9 observed, 3 latent
  free parameters: 21  (6 loadings, 2 regressions, 12 variances, 1 covariances); 3 fixed
  sample moments: 45  (9 observed variables: 9 x 10 / 2)
  degrees of freedom: 45 - 21 = 24   over-identified: testable (24 restrictions)
  identification: locally identified (the model Jacobian has full column rank 21 at a generic point).
    This says the parameters are determined by the covariance matrix almost everywhere; it does not prove global identification.
```

lavaan adds several things silently (marker loadings fixed to 1, covariances between exogenous factors, and more); the importer
draws every one of them so the figure is the model that would actually be fitted. Details: [docs/sem.md](docs/sem.md).

## Features

| | |
|---|---|
| **Layout** | layered layout (a Nim port of dagre) with ranks (`tier=`), nested groups, per-group direction, parallel-edge fan-out, curved arcs that avoid nodes, collision-aware edge labels; grid layout for commutative diagrams |
| **Nodes and edges** | rectangles, rounded, ovals, circles, diamonds, triangles, hexagons, record cards with sections; roles (latent, observed, exposure, outcome, confounder, adjusted, process, decision); directed, bidirectional, undirected, inhibition, self-loops, dashed/dotted/double lines, many arrowheads |
| **Text** | LaTeX subset in every label, wrapped text, emoji, serif/italic maths faces, automatic legend |
| **Outputs** | PNG (truecolour or palette), GIF, SVG (outlined or live text), **PDF** (vector, subset TrueType fonts, `ToUnicode`, gradients, soft masks) |
| **Journal figures** | fit to a width in mm / in / pt with exact PDF and SVG page size and PNG dpi; presets for Nature and IEEE column widths; lint for text and line size in pt, WCAG contrast, overlaps; colour-vision and grayscale previews ([docs/journal.md](docs/journal.md)) |
| **Analysis** | causal DAGs and SEM identification, drawn on the figure |
| **Importers** | dagitty graphs, lavaan model strings (more are planned, see the [roadmap](docs/ROADMAP.md)) |
| **ML** | layer-list DSL with shape inference and parameter counts for Conv, Linear, attention, normalisation, pooling, skip links |
| **Themes** | `okabe_ito` (default, colour-blind safe), `publication_bw`, `academic_blue`, `dark_slate` |
| **Extensible** | plugin interface (`parse` / `postLayout`), fluent builder API, IR you can generate from your own code ([docs/extending.md](docs/extending.md)) |

## How it is verified

Generating figures is easy to get subtly wrong, so the numeric parts are tested against the reference implementations:

* **Causal analysis vs [dagitty](https://github.com/jtextor/dagitty) and networkx**: 0 disagreements on more than 8,000 random graphs
  (adjustment sets, validity, d-separation, implications, instruments), with the fuzzer itself mutation-tested.
* **SEM vs [lavaan](https://lavaan.ugent.be)**: 0 disagreements on about 4,900 random models (degrees of freedom, identification, rank deficiency).
* **PDF output** renders the same in MuPDF, PDFium (Chrome) and Poppler, and passes qpdf; fonts are checked with fontTools.
* **Performance work is exact**: layout and image output are byte-identical to the unoptimised code (differential tests on 78 generated graphs plus all examples).
* **Golden images**: the PNG of every example is compared pixel by pixel with the committed image, and 63 more outputs (SVG, PDF, journal-sized figures, previews, lint reports)
  by hash. The harness was checked by mutation: a 0.1 px stroke change, a 1 % title change and a 0.01 % PDF scale change are all caught ([docs/testing.md](docs/testing.md)).
* **Journal checks are checked too**: lint text sizes against the font sizes a PDF reader reports (42 renders, 0 differences), contrast ratios against a separate WCAG library
  (103 ratios, 0 differences), colour-vision models against `colorspacious` (12,288 colours, identical), PDF page size against MuPDF.
* **268 tests** in nine suites (`tools/run_tests.sh` prints the counts). The oracles are optional development tools in [`tools/`](tools).

Honest limits: layout quality is protected against regressions by the golden images but was judged by eye (there is no benchmark against Graphviz or TikZ yet),
edge routing ignores obstacles other than nodes for arcs (the lint reports edges that run through nodes), the LaTeX support is a subset, local identification does not
prove global identification, the journal presets cover only Nature and IEEE and must be checked against your journal's current rules, and the CI workflow has not run on
GitHub yet. [docs/ROADMAP.md](docs/ROADMAP.md) lists what is planned and what is deliberately out of scope.

## Performance

| | time | peak memory |
|---|---|---|
| 5,000-node graph, SVG or PDF | 1 to 4 s | 100 to 370 MB |
| 200 nodes, 67 megapixel PNG | 2.9 s | 141 MB |
| 1,000 nodes, 200 megapixel PNG | 8.6 s | 208 MB |

One core of a small sandbox; see [docs/performance.md](docs/performance.md) for every number, the method, and how to reproduce it.

## Documentation

| | |
|---|---|
| [docs/dsl.md](docs/dsl.md) | the diagram language |
| [docs/network.md](docs/network.md) | neural-network language, shape and parameter inference |
| [docs/math.md](docs/math.md) | supported LaTeX |
| [docs/grid.md](docs/grid.md) | grid layout for commutative diagrams |
| [docs/causal.md](docs/causal.md) | causal analysis and the dagitty importer |
| [docs/sem.md](docs/sem.md) | SEM identification and the lavaan importer |
| [docs/pdf.md](docs/pdf.md) | PDF export |
| [docs/journal.md](docs/journal.md) | journal sizes and presets, figure lint, colour-vision previews |
| [docs/testing.md](docs/testing.md) | test suites and the golden-image harness |
| [docs/themes.md](docs/themes.md) | themes and colour |
| [docs/performance.md](docs/performance.md) | benchmarks and what makes it fast |
| [docs/architecture.md](docs/architecture.md), [docs/extending.md](docs/extending.md) | internals and plugins |
| [docs/ROADMAP.md](docs/ROADMAP.md) | what is planned |

## Project layout

```text
src/engine/    PureVG: software rasteriser, TrueType text, PNG / GIF / SVG / PDF encoders
src/core/      graph IR, layout driver, painters, themes, maths, causal and SEM analysis
src/diagrams/  plugins: native language, network language, dagitty and lavaan importers
dagre_nim/     the layered-layout library
fonts/         DejaVu, Noto Color Emoji (with licences)
examples/      the sources and renders shown above
tests/  tools/  test suites, golden-image tool; optional benchmark, oracle and gallery tools
.github/       CI workflow
```

## Contributing

Issues and pull requests are welcome; [CONTRIBUTING.md](CONTRIBUTING.md) explains how to build and run the tests.

## Author and licence

Created and maintained by **Ghazali** ([@ghazalialshafi](https://github.com/ghazalialshafi)). Released under the [MIT licence](LICENSE).
Bundled fonts and the layout algorithm are credited in [THIRD_PARTY.md](THIRD_PARTY.md).
