# Contributing

nimdgm is pure Nim (stdlib + libc/libm). Please keep it that way: no C/system dependencies.

```sh
./build.sh                          # CLI -> bin/nimdgm
tools/run_tests.sh                  # every suite (about 2 minutes), prints the counts, exit status 1 on any failure
nim c -r tests/test_golden.nim      # just the golden images + determinism (one suite can be run on its own the same way)
```

The suites: `tests/test_purevg.nim` (engine), `test_core.nim` (IR, DSL, layout, painters), `test_perf.nim` (optimised code is byte-identical to the unoptimised output),
`test_sem.nim` and `test_causal.nim` (analysis vs frozen lavaan / dagitty answers), `test_pdf.nim` (subsetter, PDF writer), `test_journal.nim` (figure sizes, presets,
lints, colour-vision previews), `test_golden.nim` (golden images, determinism), `dagre_nim/tests/test_additions.nim`. See `docs/testing.md`.

**Changing how figures look on purpose?** `test_golden` will fail. Look at the diff pictures (`nim c -r tools/golden.nim`), then `nim c -r tools/golden.nim update`, and
commit the changed `examples/*.png` / `*.pdf` and `tests/data/golden.json` together with the code. Changing a number the analyses depend on needs the oracles
(`tools/causal_oracle`, `tools/sem_oracle`). A new test must be shown able to fail: break the code once and watch it go red.


Layout of the code: `src/engine` (PureVG, encoders, text) knows nothing about diagrams; `src/core` (IR, layout driver,
painter, themes) knows nothing about any DSL; `src/diagrams` holds one file per input language. `dagre_nim` is imported
only by `src/core/dagre_bridge.nim`. A change that crosses these boundaries needs a good reason.

New diagram languages: see `docs/extending.md` (the `network` plugin in `src/diagrams/mlarch.nim` is a complete worked example). New node shapes: extend `NodeShape` in `core/ir.nim`, then
`measureNode`/`outline` in `core/shapes.nim` and `outlinePath` in `core/painter.nim`; add the name in `core/names.nim`.

## Regenerating the README gallery
`python3 tools/make_gallery.py` (needs Pillow) rebuilds `docs/gallery/` (banner and cards) from the renders in `examples/`. Re-render the examples first
(`for f in examples/*.dgm examples/*.lav; do bin/nimdgm $f ${f%.*}.png; done`, and `m_bias.dag` with `--analyze=paths,adjustment`).
