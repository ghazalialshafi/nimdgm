# Performance

Measured on one core of a 4 GB Linux sandbox (so absolute numbers on a normal machine will be better), release build,
`tools/bench/` (generator `gen.py`, runner `run.py`, stage profiler `stages.nim`). All times are wall clock for the whole CLI run.

## Layout and vector output (SVG, PDF)
Time / peak memory for synthetic graphs (`gen.py N kind`): `dag` sparse random DAG, `tree`, `grid`, `labelled` (a label on every edge),
`groups` (clusters of 20), `nested` (3-level groups), `math` (inline LaTeX in every label), `wide` (long wrapping titles), `loops`
(self-loops), `bidir` (every 3rd edge a curved `<->` arc).

| kind | 200 nodes | 1,000 nodes | 5,000 nodes |
|---|---|---|---|
| dag | 0.07 s / 77 MB | 0.19 s / 79 MB | 1.2 s / 120 MB |
| tree | 0.07 s | 0.14 s | 1.0 s / 96 MB |
| grid | 0.07 s | 0.18 s | 1.5 s / 117 MB |
| labelled | 0.07 s | 0.20 s | 1.4 s / 132 MB |
| groups | 0.16 s | 0.20 s | 1.7 s / 175 MB |
| nested | 0.09 s | 0.35 s | 3.8 s / 373 MB |
| math | 0.10 s | 0.33 s | 2.0 s / 154 MB |
| wide | 0.15 s | 0.61 s | 3.6 s / 181 MB |
| loops | 0.08 s | 0.18 s | 1.5 s / 123 MB |
| bidir | 0.08 s | 0.52 s | 7.9 s / 125 MB |
| dense (~6 edges/node) | 0.15 s | 0.92 s / 257 MB | (its layout is >100,000 px wide) |
| dag as PDF | 0.07 s | 0.19 s | 1.4 s / 125 MB |

Before the work in 0.10.0 three shapes were quadratic: **labelled 5,000 nodes took 113 s**, grouped 5,000 took 14.7 s, curved arcs
at 1,000 nodes took 4.2 s. A PDF is typically 5 to 10 times smaller than the SVG with outlined text.

## Raster output (PNG, GIF)
Raster size is the real limit: a 1,000-node graph is 12,397 x 16,158 px at scale 1 (200 megapixels), 5,000 nodes is 3 gigapixels.

| case | before | now |
|---|---|---|
| 200 nodes, 16.8 MP (scale 1) | 2.3 s, 404 MB | **0.9 s, 141 MB** |
| 200 nodes, 67 MP (scale 2) | 9.3 s, 1,563 MB | **2.9 s, 141 MB** |
| 1,000 nodes, 200 MP | killed (out of memory) | **8.6 s, 208 MB** |

* **Truecolour PNG streams.** The image is rasterised in horizontal bands (PureVG's float layer costs 16 bytes per pixel, so the band
  size is capped at 64 MB) and each band is filtered and compressed as it is produced; IDAT is written in chunks of at least 8 MB,
  so memory does not depend on the image size. Small images are one IDAT and **byte-identical** to the previous encoder.
* **Faster rasteriser**: shapes, text and pictures outside the current band are skipped by a bounding-box test; an opaque rectangle
  covering the whole layer (the page background) is a direct fill; the float to byte conversion reuses the previous result for runs
  of identical pixels and uses an exact rounding (checked over all 1.1 billion float32 values in [0, 256)).
* **Faster PNG encoder**: one-pass adaptive filtering (all five filters scored together, exact shortcut for rows identical to the one
  above) is 4.7x faster; a streaming deflater (byte-identical to the one-shot compressor) removes the full filtered-image buffer.
* **Pixel guard.** `--max-pixels=N` (`RenderOptions.maxPixels`): above the limit nimdgm stops with the image size and advice (use
  `.svg` / `.pdf`, lower `--scale`, or raise the limit) instead of letting the operating system kill the process. Default: 600 MP
  for truecolour PNG, 150 MP for in-memory images, GIF and palette PNG; `-1` removes it. Vector output is never limited.
* **Still memory-heavy**: GIF and palette PNG quantise the whole image, so they need memory proportional to the pixels (about
  20 bytes per pixel); `renderDiagramToImage` returns the full RGBA buffer (4 bytes per pixel).

## What was made fast, and how it is known to be exact
* **Label placement** and **arc routing** used to test every candidate against every node, label and edge sample. They now use
  spatial grids (nodes, placed labels, pieces of edge curves; an incrementally built index for arcs, which only avoid edges that
  were routed before them). **Container placement** computes membership once from the parent chains.
* Every one of these is an *exact* replacement: layout output is byte-identical to the unoptimised code on 78 generated graphs plus all
  examples (differential test against the previous binary), and `tests/test_perf.nim` freezes six of them (`tests/data/layout`).
  While developing the arc index a bug (a centre-based `rect()` used as a corner box) changed 7 outputs; the differential test
  caught it at once, and the frozen test would catch it again.

## Known limits
* `bidir` at 5,000 nodes (7.9 s) and `nested` at 5,000 nodes (373 MB) are the weakest spots left; dense random graphs produce
  gigantic layouts that no index can make cheap. Measured in 0.11.0 (SVG, this 4 GB machine): `dense` (about 6 edges per node) needs 258 MB at
  1,000 nodes, 891 MB at 2,000 and 1.9 GB at 3,000, and 5,000 nodes is killed by the operating system. Memory grows roughly quadratically
  with the node count there; the `--lint` pass costs about as much as one render, so it hits the same wall.
* Rasterising runs at roughly 40 MP/s on this machine and PNG encoding at 30 MP/s; bands are independent, so multithreading would
  scale on a multi-core machine, but PureVG keeps global state (font cache) and this was not attempted.
* Edge routing and label placement are still greedy heuristics: faster does not mean better routes.

## Reproducing
```sh
python3 tools/bench/gen.py 1000 labelled > g.dgm
python3 tools/bench/run.py -- bin/nimdgm g.dgm out.svg                 # seconds, peak MB
nim c -d:release -r tools/bench/stages.nim g.dgm 1                      # raster stages
nim c -d:release -d:layoutProf -o:prof src/nimdgm_cli.nim && ./prof g.dgm out.svg   # layout phases with peak RSS
```
