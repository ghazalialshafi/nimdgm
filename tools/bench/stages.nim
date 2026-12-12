# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Stage timings of the banded raster pipeline.   nim c -d:release -r tools/bench/stages.nim graph.dgm [scale]
import std/[os, times, strutils]
import ../../src/nimdgm
import ../../src/engine/[gfx, png]
from ../../src/engine/purevg import nil

proc rssMb(): int =
  for l in lines("/proc/self/status"):
    if l.startsWith("VmHWM:"): return parseInt(l.splitWhitespace[1]) div 1024
var t0 = epochTime()
proc lap(what: string) =
  let t = epochTime()
  echo what.alignLeft(40), ((t - t0) * 1000).formatFloat(ffDecimal, 0).align(8), " ms   peak RSS ", rssMb(), " MB"
  t0 = t

let src = readFile(paramStr(1))
let scale = if paramCount() > 1: parseFloat(paramStr(2)) else: 1.0
var (g, post) = parseToGraph(src)
lap("parse")
var o = defaultOptions(); o.fontPath = "fonts/DejaVuSans.ttf"; o.scale = scale
discard purevg.pvg_engine_init(0)
let c = buildScene(g, o, scale, post)
lap("layout + paint (scene)")
echo "image: ", c.width, " x ", c.height, " = ", (c.width.float * c.height.float / 1e6).formatFloat(ffDecimal, 1), " MP"
renderBands(c.root, c.width, c.height, proc(y0, rows: int, px: ptr UncheckedArray[byte]) = discard)
lap("rasterise only (bands, pixels dropped)")
var bytes = 0
var ps = initPngStream(c.width, c.height, proc(d: seq[byte]) = bytes += d.len)
renderBands(c.root, c.width, c.height, proc(y0, rows: int, px: ptr UncheckedArray[byte]) = ps.addRows(px, rows))
ps.finish()
lap("rasterise + PNG stream")
echo "png bytes: ", bytes div 1024, " kB"
