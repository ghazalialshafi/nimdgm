# Journal figures: size, resolution, checks and previews

A figure in a paper has a fixed physical width, a minimum text size and usually a resolution requirement. nimdgm can fit a diagram to
those, check the result at its final size, and show how it looks to a reader who sees colour differently or prints in black and white.

```sh
nimdgm --preset=nature-1col --lint fig.dgm fig.pdf         # 89 mm wide vector PDF, checked against Nature's limits
nimdgm --width=3.5in --dpi=600 fig.dgm fig.png             # exactly 2100 px wide, 600 dpi recorded in the file
nimdgm --width=85mm --height=60mm fig.dgm fig.svg          # as wide as possible inside 85 x 60 mm
nimdgm --simulate=deuteranopia fig.dgm preview.png         # preview, not for submission
nimdgm --width=89mm --lint fig.dgm                         # only the checks, no output file
```

## Fitting to a width

| option | meaning |
|---|---|
| `--width=LEN` | final figure width **including the margin**. `LEN` is `85mm`, `8.5cm`, `3.5in`, `240pt`, `321px` or a bare number (px at 96 per inch) |
| `--height=LEN` | the figure must also fit this height. It can only make the figure *narrower* (the scale stays uniform; nothing is stretched) |
| `--margin=LEN` | with `--width`: margin around the diagram, default `2mm`. Without `--width`: layout pixels (default 20) |
| `--dpi=N` | raster resolution. With `--width` the image is `round(width / 96 * dpi)` pixels wide (default 300). Without `--width` it sets the pixel scale to `dpi/96`. The value is recorded in the PNG (`pHYs` chunk) so Word, InDesign, LaTeX and others place the image at its physical size. SVG and PDF are resolution independent and ignore it |
| `--preset=NAME` | width, dpi and lint limits of a publisher (below). Any option you give explicitly wins over the preset, whatever the order |

How each format gets its size:

* **PDF**: the page is exactly the requested size (the content is unchanged; the page unit is scaled). Checked with MuPDF: 89 mm requested, 88.9998 mm read back.
* **SVG**: `width` and `height` carry the size in millimetres (`width="89mm"`); the `viewBox` is unchanged, so the file still scales in a browser.
* **PNG**: the pixel width is rounded to a whole pixel, so the physical width can be off by at most half a pixel (0.02 mm at 600 dpi). The height is
  rounded up, so with `--height` the image can exceed the limit by less than one pixel.

The margin is a physical length when you fit to a width, so the width you ask for is the width you get. This also means that doubling `--width` does not
exactly double the text: the content gets `(2W - 2m) / (W - 2m)` times larger, not 2 times.

Without `--width` the figure keeps its natural size and nothing above changes. **Default output is byte-identical to earlier versions** (checked on all
examples in PNG, SVG, PDF and GIF).

Text sizes in a diagram are in points at natural size (1 layout pixel = 1/96 in). A wide diagram squeezed into 89 mm gets small text: the lint tells you
by how much.

## Presets

| preset | width | dpi | text | lines | source |
|---|---|---|---|---|---|
| `nature-1col` | 89 mm | 600 | 5 to 7 pt | at least 0.25 pt | Nature research figure guide: 89 mm single column |
| `nature-2col` | 183 mm | 600 | 5 to 7 pt | at least 0.25 pt | Nature research figure guide: 183 mm double column |
| `ieee-1col` | 88.9 mm (3.5 in) | 600 | not set | not set | IEEE Author Center: one column 3.5 in; over 600 dpi for line art |
| `ieee-2col` | 181.864 mm (7.16 in) | 600 | not set | not set | IEEE Author Center: two columns 7.16 in; over 600 dpi for line art |

The numbers were read from the publishers' own author pages in December 2026. **Journals change their rules and individual journals differ**: check yours,
and override any value (`--width`, `--dpi`, `--min-font`, `--max-font`, `--min-line`). `nimdgm --list-presets` prints the table with sources. Presets are
deliberately few; other journals only need `--width`. Pull requests that add a preset with a primary source are welcome.

## Lint: checking the finished figure

`--lint` lays the diagram out at its final size (exactly as the output would be) and checks it. Nothing is rasterised. The report goes to the terminal or to
`--lint=FILE`. With no output file only the lint runs. `--lint-strict` makes the exit status 2 when there is a warning (the image is still written),
for use in a build script or CI.

```
nimdgm lint: examples/sem_identification.dgm
figure: 89.0 x 70.1 mm (fitted, scale 0.60)
text: 5.7 - 10.8 pt in 16 runs, thinnest line 0.45 pt
WARN  max-font           text "Verbal" in node F1 is 8.3 pt, above the maximum of 7.0 pt
...
hint  max-font           the diagram is small for this width: use a narrower figure, or relax the limit (--max-font=0 turns it off)
summary: 11 warning(s), 0 note(s) listed
```

| rule | level | what is measured | default |
|---|---|---|---|
| `min-font` | warning | every text run, in points **at the final size** (labels, badges, legend, formula scripts) | 5 pt; `--min-font=PT`, 0 = off |
| `max-font` | warning | the same, upper limit | off (the Nature preset sets 7 pt); `--max-font=PT` |
| `min-line` | warning | stroke width of outlines and edges in points. Arrowhead outlines, the helper stroke of double lines and formula glyph strokes are not lines | 0.25 pt; `--min-line=PT`, 0 = off |
| `text-contrast` | warning | WCAG 2.x contrast of the text colour against whatever is painted behind it. 4.5:1, or 3:1 for large text (at least 18 pt, or 14 pt bold, **at the final size**) | fixed |
| `graphic-contrast` | warning for edges, note for node and container outlines | WCAG 1.4.11: 3:1 between a line and its background. A node is also identified by its text, so its outline is only a note | fixed |
| `node-overlap` | warning | two nodes overlap by more than half a pixel | |
| `label-overlap` | warning | an edge label covers a node or another label | |
| `container` | warning | a node sticks out of its group, or two groups overlap without one containing the other | |
| `edge-crosses-node` | note | an edge runs through a node it does not connect (see limits) | |

Each rule lists at most 12 findings (text and line rules: one per node or edge), then `... and N more`. Every rule that fired adds a one-line hint.

**What the checks are and are not.** The size, line and contrast checks read the same recorded drawing that the PNG, SVG and PDF are made from, so they see
exactly what is drawn. Their arithmetic was checked against independent implementations: text sizes against the font sizes a PDF reader reports (42 renders,
0 differences), contrast ratios against a separate WCAG library (103 ratios, 0 differences). Limits:

* Text contrast is measured at the centre of the text box, over the topmost paint there. Text over a gradient is not measured (the report says how many).
* Outline contrast is sampled at the middle of the outline.
* Overlap tests use bounding boxes; for ovals, diamonds and similar shapes the box is shrunk so that corners do not trigger false findings.
* `edge-crosses-node` is a note because edges are not routed around nodes yet (roadmap): it is a known weakness the lint makes visible.
* A figure that passes is not guaranteed to be accessible; a figure that fails is not necessarily wrong for your readers. It is a screening tool.

## Colour-vision and grayscale previews

`--simulate=protanopia|deuteranopia|tritanopia|grayscale` recolours the finished PNG or GIF. It is meant to answer: *does my figure still work if the reader cannot
tell red from green, or prints it in black and white?* The default theme (Okabe-Ito) is chosen to survive this, and the analysis highlights also use line style
(solid, dashed, double) so they do not depend on colour alone. See in the preview whether yours do.

* Dichromacy follows Machado, Oliveira and Fernandes (2009) at full severity, in linear RGB. Compared with the `colorspacious` package on 12,288 colours the results are
  identical as 8-bit values. Anomalous trichromacy (partial loss) is not offered.
* Grayscale is the WCAG relative luminance (Rec. 709 weights in linear light), the brightness a black-and-white print shows.
* It is a raster preview of the pixels (`.png`, `.gif`). For `.svg` and `.pdf` the option is refused with an explanation rather than ignored.
* Real colour vision varies between people and displays: this is a check, not a certificate.

## From Nim

```nim
import nimdgm

var o = defaultOptions()
o.fontPath = "fonts/DejaVuSans.ttf"
o.widthPx = parseLength("89mm"); o.dpi = 600           # figure size (CSS px), raster resolution
o.simulate = vnDeuteranopia                             # optional preview (PNG / GIF only)

let src = readFile("fig.dgm")
renderDiagramWith(src, "fig.png", o)                    # format from the extension
let report = lintDiagram(src, o)                        # LintReport: findings, minFont, maxFont, minLine ...
echo report.render("fig.dgm")
if report.warnings > 0: quit 2
```

`computeFit` (in `core/render.nim`) is the one place that decides sizes; `core/lint.nim` and `engine/cvd.nim` hold the checks and the colour models.
