# Contributing

nimdgm is pure Nim (stdlib + libc/libm). Please keep it that way: no C/system dependencies.

```sh
./build.sh                          # CLI -> bin/nimdgm
nim c -r tests/test_purevg.nim      # engine tests (math, raster, stroker, TrueType, canvas, SVG loader)
nim c -r tests/test_core.nim        # IR, DSL, layout/routing, painters, IR -> SVG/PNG
nim c -r tests/test_perf.nim        # exactness of the streaming PNG / deflate / banding / layout indexes (frozen unoptimised output)
nim c -r tests/test_sem.nim         # SEM identification vs frozen lavaan answers, lavaan importer, layout fixes
nim c -r tests/test_causal.nim      # causal analysis vs frozen dagitty answers, analyze DSL, dagitty importer
nim c -r tests/test_pdf.nim         # TrueType subsetter, PDF writer (structure, embedded fonts, text round-trip)
nim c -r dagre_nim/tests/test_additions.nim   # dagre additions (rank anchors, nested rankdir clusters)
```

Layout of the code: `src/engine` (PureVG, encoders, text) knows nothing about diagrams; `src/core` (IR, layout driver,
painter, themes) knows nothing about any DSL; `src/diagrams` holds one file per input language. `dagre_nim` is imported
only by `src/core/dagre_bridge.nim`. A change that crosses these boundaries needs a good reason.

New diagram languages: see `docs/extending.md` (the `network` plugin in `src/diagrams/mlarch.nim` is a complete worked example). New node shapes: extend `NodeShape` in `core/ir.nim`, then
`measureNode`/`outline` in `core/shapes.nim` and `outlinePath` in `core/painter.nim`; add the name in `core/names.nim`.

## Regenerating the README gallery
`python3 tools/make_gallery.py` (needs Pillow) rebuilds `docs/gallery/` (banner and cards) from the renders in `examples/`. Re-render the examples first
(`for f in examples/*.dgm examples/*.lav; do bin/nimdgm $f ${f%.*}.png; done`, and `m_bias.dag` with `--analyze=paths,adjustment`).
