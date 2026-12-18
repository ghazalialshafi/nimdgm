# Testing and the golden-image harness

```sh
tools/run_tests.sh                 # every suite, real counts, exit status 1 on any failure
nim c -r tools/golden.nim          # only the golden-image check (what changed? a picture of it)
```

## Suites

| suite | tests | what it protects |
|---|---|---|
| `tests/test_purevg.nim` | 18 | rasteriser, stroker, TrueType, canvas |
| `tests/test_core.nim` | 88 | IR, DSL, layout, painters |
| `dagre_nim/tests/test_additions.nim` | 3 | dagre additions |
| `tests/test_pdf.nim` | 23 | TrueType subsetter and PDF writer |
| `tests/test_causal.nim` | 47 | causal analysis against frozen dagitty answers |
| `tests/test_sem.nim` | 32 | SEM identification against frozen lavaan answers |
| `tests/test_perf.nim` | 14 | optimised layout / PNG code is byte-identical to the unoptimised output |
| `tests/test_journal.nim` | 30 | figure sizes, presets, PNG decoder, colour-vision models, lints |
| `tests/test_golden.nim` | 13 | golden images, determinism, and that the harness itself catches changes |

268 tests in total. CI (`.github/workflows/ci.yml`) runs `tools/run_tests.sh` and prints the counts in the job summary.

## Golden images

`tools/golden_lib.nim` lists 85 cases:

* the **PNG of every example** is compared **pixel by pixel** with the committed `examples/<name>.png`, the same images the README shows;
* the SVG and PDF of every example, three journal-sized figures (PDF, SVG, 300 dpi PNG and the lint report), three themes and the four colour-vision previews
  are compared by **SHA-1 of the bytes**, stored in `tests/data/golden.json`.

Rendering is deterministic: the same input gives the same bytes, in the same process and across runs, whatever was rendered before (tested), and the output
of two differently built Nim compilers was byte-identical on every example.

When a case fails the tool prints the number of differing pixels, the largest channel difference and the bounding box, and writes two pictures to
`$NIMDGM_GOLDEN_OUT` (default: a temporary directory): `<case>.diff.png` (the reference faded, differing pixels in red) and `<case>.new.png`.

After an **intended** visual change:

```sh
nim c -r tools/golden.nim              # look at the diff pictures first
nim c -r tools/golden.nim update       # re-record: rewrites examples/*.png and *.pdf and tests/data/golden.json
git diff --stat                        # review what changed; commit the images with the code change
```

| environment variable | effect |
|---|---|
| `NIMDGM_GOLDEN_TOL=N` | channel differences up to N (0..255) do not count in the pixel comparison (default 0) |
| `NIMDGM_GOLDEN_FRAC=F` | allow this fraction of pixels to differ (default 0) |
| `NIMDGM_GOLDEN_HASHES=0` | skip the exact SHA-1 cases (use on a platform whose floating point differs from the recording machine) |
| `NIMDGM_GOLDEN_OUT=DIR` | where the diff pictures go |

**Portability, honestly:** the fingerprints were recorded on Linux x86-64 with gcc. The same bytes are expected wherever the arithmetic is identical; a platform
with a different `libm` may differ in the last bits of some coordinates, which changes SVG and PDF text and, rarely, a pixel. That has not been tested on
macOS or Windows. Use `NIMDGM_GOLDEN_HASHES=0` plus a small tolerance there.

## Is the harness itself able to fail?

Yes, and that is tested (`tests/test_golden.nim`, "the harness catches changes"): a single changed pixel, a different image size, a tampered reference image, a wrong or
missing fingerprint, and a changed theme, width or colour-vision preview are each detected. In addition, deliberate mutations of the renderer were all caught while a no-op
control was not: node stroke width +0.1 px (19 PNG cases failed, with diff pictures), title size +1 %, PDF page scale +0.01 %.

## Not covered

No comparison against Graphviz, ggdag or TikZ output, no review by people outside the project, and PDF is not checked in Acrobat or Preview (see `docs/pdf.md`).
