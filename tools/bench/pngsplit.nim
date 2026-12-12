# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Splits PNG encode time into adaptive filtering vs deflate.   nim c -d:release -r tools/bench/pngsplit.nim graph.dgm
import std/[os, times, strutils]
import ../../src/nimdgm
import ../../src/engine/[gfx, png, deflate]
from ../../src/engine/purevg import nil
discard purevg.pvg_engine_init(0)
var (g, post) = parseToGraph(readFile(paramStr(1)))
var o = defaultOptions(); o.fontPath = "fonts/DejaVuSans.ttf"; o.scale = 1
let c = buildScene(g, o, 1.0, post)
let rgba = renderRgba(c.root, c.width, c.height)
let w = c.width; let h = c.height; let stride = w * 4
# (a) the encoder's filter search, copied from png.nim (no compression)
var t = epochTime()
var raw = newSeq[byte](h * (stride + 1))
var cand: array[5, seq[byte]]
for k in 0 .. 4: cand[k] = newSeq[byte](stride)
for y in 0 ..< h:
  var bestK = 0; var bestScore = high(int)
  for k in 0 .. 4:
    var score = 0
    for x in 0 ..< stride:
      let cur = int(rgba[y * stride + x])
      let a = if x >= 4: int(rgba[y * stride + x - 4]) else: 0
      let b = if y > 0: int(rgba[(y - 1) * stride + x]) else: 0
      let cc = if x >= 4 and y > 0: int(rgba[(y - 1) * stride + x - 4]) else: 0
      var pred = 0
      case k
      of 1: pred = a
      of 2: pred = b
      of 3: pred = (a + b) div 2
      of 4:
        let p = a + b - cc
        let pa = abs(p - a); let pb = abs(p - b); let pc = abs(p - cc)
        pred = if pa <= pb and pa <= pc: a elif pb <= pc: b else: cc
      else: discard
      let v = byte((cur - pred) and 255)
      cand[k][x] = v
      score += (if v < 128: int(v) else: 256 - int(v))
    if score < bestScore: bestScore = score; bestK = k
  raw[y * (stride + 1)] = byte(bestK)
  copyMem(addr raw[y * (stride + 1) + 1], addr cand[bestK][0], stride)
echo "adaptive filtering only : ", ((epochTime() - t) * 1000).formatFloat(ffDecimal, 0), " ms"
t = epochTime()
let z = zlibCompress(raw)
echo "deflate only            : ", ((epochTime() - t) * 1000).formatFloat(ffDecimal, 0), " ms   (", raw.len div 1024 div 1024, " MB in, ", z.len div 1024, " kB out)"
