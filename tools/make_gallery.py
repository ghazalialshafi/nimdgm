#!/usr/bin/env python3
# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
"""Builds the README gallery (docs/gallery/*.png) from the example renders in examples/*.png. Needs Pillow.
   Cards are 800 x 500 (shown at 400 px wide, so they stay sharp on retina screens); very wide diagrams get a full-width strip;
   very tall diagrams show their top part with a fade-out. Each card links to the full-size image in the README."""
import glob, os
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "docs", "gallery")
os.makedirs(OUT, exist_ok=True)
CARD_W, CARD_H, PAD = 800, 500, 28
BORDER, BG = (226, 232, 240), (255, 255, 255)

def font(bold, size):
    return ImageFont.truetype(os.path.join(ROOT, "fonts", "DejaVuSans-Bold.ttf" if bold else "DejaVuSans.ttf"), size)

def rounded(w, h, fill, outline=None, r=18):
    im = Image.new("RGBA", (w * 2, h * 2), (0, 0, 0, 0))
    ImageDraw.Draw(im).rounded_rectangle((0, 0, w * 2 - 1, h * 2 - 1), r * 2, fill=fill, outline=outline, width=2 if outline else 0)
    return im.resize((w, h), Image.LANCZOS)

def card(name):
    src = Image.open(os.path.join(ROOT, "examples", name + ".png")).convert("RGB")
    sw, sh = src.size
    aspect = sw / sh
    if aspect > 3.6:                                   # wide strip: full width, height follows the diagram
        w = CARD_W * 2
        inner = w - 2 * PAD
        d = src.resize((inner, max(1, round(inner / aspect))), Image.LANCZOS)
        h = d.height + 2 * PAD
        c = rounded(w, h, BG, BORDER)
        c.paste(d, (PAD, PAD))
        return c
    c = rounded(CARD_W, CARD_H, BG, BORDER)
    avail_w, avail_h = CARD_W - 2 * PAD, CARD_H - 2 * PAD
    if aspect < 0.7:                                   # tall: readable width, show the top, fade out
        scale = min(avail_w / sw, 380 / sw)             # ~380 px wide: five or six blocks fit before the fade
        tw = round(sw * scale)
        d = src.resize((tw, round(sh * scale)), Image.LANCZOS)
        crop = d.crop((0, 0, tw, min(d.height, avail_h)))
        if d.height > avail_h:
            fade = Image.new("L", crop.size, 255)
            px = fade.load()
            for y in range(crop.height - 90, crop.height):
                v = int(255 * (crop.height - 1 - y) / 90)
                for x in range(crop.width): px[x, y] = v
            crop = Image.composite(crop, Image.new("RGB", crop.size, BG), fade)
        c.paste(crop, ((CARD_W - crop.width) // 2, PAD))
        return c
    scale = min(avail_w / sw, avail_h / sh, 1.0)
    d = src.resize((max(1, round(sw * scale)), max(1, round(sh * scale))), Image.LANCZOS)
    c.paste(d, ((CARD_W - d.width) // 2, (CARD_H - d.height) // 2))
    return c

for f in sorted(glob.glob(os.path.join(ROOT, "examples", "*.png"))):
    n = os.path.basename(f)[:-4]
    card(n).convert("RGBA").save(os.path.join(OUT, n + ".png"), optimize=True)

# ---------------------------------------------------------------- banner
W, H = 1800, 560
bg = Image.new("RGB", (W, H))
px = bg.load()
for y in range(H):
    for x in range(W):
        t = (x / W) * 0.6 + (y / H) * 0.4
        px[x, y] = (int(15 + 20 * t), int(23 + 30 * t), int(42 + 50 * t))
banner = bg.convert("RGBA")
d = ImageDraw.Draw(banner)
lines = [((90, 105), "nimdgm", font(True, 150), (248, 250, 252)),
         ((96, 290), "Scientific diagrams from text.", font(False, 44), (203, 213, 225)),
         ((96, 356), "Causal DAGs  ·  SEM  ·  neural networks  ·  maths", font(False, 29), (148, 163, 184)),
         ((96, 424), "Pure Nim  ·  PNG  GIF  SVG  PDF  ·  zero deps", font(True, 29), (125, 211, 252))]
for pos, text, f, col in lines:
    assert f.getlength(text) < 800, (text, f.getlength(text))          # the text column must not run under the cards
    d.text(pos, text, font=f, fill=col)
def shadowed(img, pos, rot=0):
    sh = Image.new("RGBA", (img.width + 80, img.height + 80), (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle((40, 52, 40 + img.width, 52 + img.height), 20, fill=(0, 0, 0, 140))
    sh = sh.filter(ImageFilter.GaussianBlur(18))
    banner.alpha_composite(sh, (pos[0] - 40, pos[1] - 40))
    banner.alpha_composite(img, pos)
for name, pos, w in [("causal_analysis", (930, 160), 620), ("lavaan_sem", (1330, 45), 430)]:
    im = card(name)
    im = im.resize((w, round(im.height * w / im.width)), Image.LANCZOS)
    shadowed(im, pos)
banner.convert("RGB").save(os.path.join(OUT, "banner.png"), optimize=True)
print("wrote", len(os.listdir(OUT)), "images to docs/gallery")
