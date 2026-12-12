# PDF export

```sh
bin/nimdgm examples/causal_dag.dgm causal.pdf
```
```nim
let bytes = renderDiagramToPdf(readFile("model.dgm"), "fonts/DejaVuSans.ttf")      # string with the file's bytes
renderGraphToFile(graph, "model.pdf", opts)                                         # or by extension
```

One page, **vector**, sized to the diagram plus its margin at the same physical size as the SVG (96 px = 1 inch, so 0.75 pt per
pixel). `--scale` does not apply (PDF is resolution independent).

## What you get
* **Real, selectable text.** Every font face used is **subset** (only the glyphs on the page, typically 5 to 15 kB per face instead
  of 750 kB) and embedded as a Type 0 / CIDFontType2 font (Identity-H) with a `ToUnicode` map. Copy/paste, search and screen readers
  see the label text; math runs are text too (each glyph run is selectable, the *layout* of fractions and limits is of course
  not semantic).
* **Identical layout to SVG/PNG.** The PDF is written from the same drawing scene as the other formats, and glyph positions
  (kerning, alignment) are taken from PureVG's own layout and written as `TJ` adjustments.
* **Curves stay curves.** Strokes keep width, caps, joins and dash patterns. Translucency uses `ExtGState`; a group with opacity
  becomes a transparency group.
* **Colour emoji** become one Form XObject per distinct emoji (re-used at each position) with axial / radial shadings; gradients
  with translucent stops use a luminosity soft mask.
* **Deterministic.** No dates, no random ids: the same input yields the same bytes (good for version control and golden tests).
  The diagram title becomes the PDF `Title`.
* Size: the 400-node benchmark graph is 57 kB as PDF against 348 kB as SVG with outlined text.

## Font licensing
The subsetter reads the font's `OS/2 fsType`. A font marked *restricted license embedding* (bit `0x0002`) is **refused** with an
error instead of being embedded. The bundled DejaVu fonts (Bitstream Vera licence) permit embedding. `fonts/DejaVuMathTeXGyre.ttf`
has an unverified provenance (see `THIRD_PARTY.md`); verify it before distributing PDFs or the repository.

## Limits (read these)
* Only **TrueType (glyf) fonts** can be embedded (CFF/OpenType-PostScript and TrueType collections are rejected).
* One page; **no PDF/A**, no tagging (structure tree), no XMP metadata, no bookmarks or links.
* Pages larger than 14,400 pt (200 in, about 19,200 px) exceed what Adobe Acrobat guarantees to open; other viewers cope.
  Automatic scale-to-fit is part of the journal-presets roadmap item.
* Gradients inside a *group-opacity* scene rely on the viewer honouring pattern matrices inside Form XObjects. MuPDF, PDFium
  and Poppler do. The diagram painters do not use that combination, only hand-built scenes could.
* MuPDF may draw a hairline at a hard colour stop of a gradient (cosmetic, PDFium and Poppler do not).
* Verified with MuPDF, PDFium (Chrome) and Poppler (Evince/Okular) and qpdf; **not tested in Adobe Acrobat or Preview**.
* Emoji lines that contain inline math fall back to the same restriction as the other formats (see `docs/math.md`).

## Verifying a PDF yourself
`tools/verify_pdf.py` (optional developer tool, needs `pip install pymupdf pypdfium2 pikepdf fonttools pillow numpy`)
renders PDFs with MuPDF and PDFium, compares them with the PNG output, checks the file with qpdf and loads every embedded font
with fontTools. `tools/pdf_probe.nim` builds a scene that exercises every PDF code path (gradients, soft masks, group opacity,
rotation, dashes, kerning) for a visual side-by-side check. The Nim suite `tests/test_pdf.nim` needs none of this.

## Implementation map
| file | role |
|---|---|
| `src/engine/ttfsubset.nim` | TrueType subsetter: dense renumbering, composite glyph fix-up, checksums, `fsType` check |
| `src/engine/pdf.nim` | scene graph to PDF: objects, content streams, fonts, shadings, soft masks, xref |
| `src/engine/purevg/ttf.nim` | `rawData`, `glyphByGid`; `cmap` became optional so subsets can be re-read in tests |
| `src/engine/purevg.nim` | `fontByName` |
