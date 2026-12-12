#!/usr/bin/env python3
"""Developer tool: independent verification of nimdgm PDFs (not needed to build or use nimdgm).

  pip install pymupdf pypdfium2 pikepdf fonttools pillow numpy
  for f in examples/*.dgm; do bin/nimdgm $f ${f%.dgm}.png; bin/nimdgm $f ${f%.dgm}.pdf; done
  python3 tools/verify_pdf.py examples          # compares examples/X.pdf with examples/X.png
Checks per file: qpdf structure, every embedded font parses (fontTools) and every glyph decodes, text is extractable,
MuPDF and PDFium renders match the PNG (mean abs error per channel, share of clearly different pixels).
Exit status 1 if a render differs by more than the thresholds."""
import glob, io, os, sys
import numpy as np
import pymupdf, pikepdf, pypdfium2 as pdfium
from fontTools.ttLib import TTFont
from PIL import Image

SCALE_PNG = 2.0                  # nimdgm default PNG scale
PT_PER_PX = 0.75
MAX_MEAN, MAX_BAD = 3.5, 1.5     # PDFium snaps thin strokes, so its numbers are looser than MuPDF's

def diff(a, ref):
    h, w = min(a.shape[0], ref.shape[0]), min(a.shape[1], ref.shape[1])
    d = np.abs(a[:h, :w].astype(float) - ref[:h, :w].astype(float))
    return d.mean(), (d.max(axis=2) > 96).mean() * 100

def main(folder):
    bad = 0
    for pdf in sorted(glob.glob(os.path.join(folder, "*.pdf"))):
        base = pdf[:-4]
        p = pikepdf.open(pdf); p.save(io.BytesIO())
        fonts = 0
        for o in p.objects:
            if isinstance(o, pikepdf.Dictionary) and o.get("/Type") == "/FontDescriptor":
                t = TTFont(io.BytesIO(o["/FontFile2"].read_bytes()))
                for g in t.getGlyphOrder(): t["glyf"][g].getCoordinates(t["glyf"])
                fonts += 1
        z = SCALE_PNG / PT_PER_PX
        mu = pymupdf.open(pdf)[0]
        text = len(mu.get_text())
        pix = mu.get_pixmap(matrix=pymupdf.Matrix(z, z), alpha=False)
        a1 = np.frombuffer(pix.samples, dtype=np.uint8).reshape(pix.height, pix.width, 3)
        a2 = np.asarray(pdfium.PdfDocument(pdf)[0].render(scale=z).to_pil().convert("RGB"))
        line = f"{os.path.basename(pdf):26s} fonts={fonts} text={text:4d}"
        if os.path.exists(base + ".png"):
            ref = np.asarray(Image.open(base + ".png").convert("RGB"))
            (m1, b1), (m2, b2) = diff(a1, ref), diff(a2, ref)
            line += f"  mupdf {m1:.2f}/{b1:.2f}%  pdfium {m2:.2f}/{b2:.2f}%"
            if max(m1, m2) > MAX_MEAN or max(b1, b2) > MAX_BAD: line += "  <-- DIFFERS"; bad += 1
        print(line)
    return 1 if bad else 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "examples"))
