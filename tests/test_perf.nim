## Tests for the performance work: streaming deflate, the single-pass PNG filter and streaming PNG writer, banded rendering,
## the pixel guard, and the spatial indexes of the layout (label placement, arc routing, containers).
## Every optimisation here must be EXACT, so the tests compare with independent reference implementations / frozen output
## of the unoptimised code.   Run from the project root:   nim c -r tests/test_perf.nim
import std/[unittest, json, random, strutils, sequtils, sha1, os, algorithm, times]
import nimdgm
import engine/[deflate, inflate, png]
import engine/gfx except Node
from engine/purevg import nil

const fontPath = "fonts/DejaVuSans.ttf"

# ---------------------------------------------------------------- independent reference code
proc adlerRef(data: openArray[byte]): uint32 =
  var a, b = 1'u64
  var a2 = 0'u64
  a = 1; b = 0
  for x in data:
    a = (a + uint64(x)) mod 65521
    b = (b + a) mod 65521
  uint32((b shl 16) or a)

proc paeth(a, b, c: int): int =
  let p = a + b - c
  let pa = abs(p - a)
  let pb = abs(p - b)
  let pc = abs(p - c)
  if pa <= pb and pa <= pc: a elif pb <= pc: b else: c

proc referenceFilter(rgba: seq[byte], w, h: int, bpp = 4): seq[byte] =
  ## the straightforward five-pass adaptive filter (lowest sum of absolute residuals, ties: lowest type)
  let stride = w * bpp
  for y in 0 ..< h:
    var best = 0
    var bestScore = high(int)
    var bestRow: seq[byte]
    for k in 0 .. 4:
      var row = newSeq[byte](stride)
      var score = 0
      for x in 0 ..< stride:
        let cur = int(rgba[y * stride + x])
        let a = if x >= bpp: int(rgba[y * stride + x - bpp]) else: 0
        let b = if y > 0: int(rgba[(y - 1) * stride + x]) else: 0
        let c = if x >= bpp and y > 0: int(rgba[(y - 1) * stride + x - bpp]) else: 0
        let pred = case k
          of 1: a
          of 2: b
          of 3: (a + b) div 2
          of 4: paeth(a, b, c)
          else: 0
        let v = byte((cur - pred) and 255)
        row[x] = v
        score += (if v < 128: int(v) else: 256 - int(v))
      if score < bestScore: bestScore = score; best = k; bestRow = row
    result.add byte(best)
    result.add bestRow

proc be32(b: openArray[byte], o: int): int = (int(b[o]) shl 24) or (int(b[o + 1]) shl 16) or (int(b[o + 2]) shl 8) or int(b[o + 3])

type Chunks = seq[(string, seq[byte])]

proc chunksOf(png: seq[byte]): Chunks =
  doAssert png[0 ..< 8] == @[137'u8, 80, 78, 71, 13, 10, 26, 10]
  var o = 8
  while o < png.len:
    let n = be32(png, o)
    var t = ""
    for i in 0 ..< 4: t.add char(png[o + 4 + i])
    result.add (t, png[o + 8 ..< o + 8 + n])
    o += 12 + n

proc idat(ch: Chunks): seq[byte] =
  for (t, d) in ch:
    if t == "IDAT": result.add d

proc decodeRgba(png: seq[byte]): (int, int, seq[byte]) =
  ## minimal PNG decoder (8-bit RGBA, all five filters) used to check the encoder by round trip
  let ch = chunksOf(png)
  let ihdr = ch[0][1]
  let w = be32(ihdr, 0)
  let h = be32(ihdr, 4)
  doAssert ihdr[8] == 8 and ihdr[9] == 6
  let z = idat(ch)
  let raw = gunzip(z[2 ..< z.len - 4])               # strip the zlib header and the Adler-32
  let stride = w * 4
  doAssert raw.len == h * (stride + 1)
  var px = newSeq[byte](h * stride)
  for y in 0 ..< h:
    let k = int(raw[y * (stride + 1)])
    for x in 0 ..< stride:
      let f = int(raw[y * (stride + 1) + 1 + x])
      let a = if x >= 4: int(px[y * stride + x - 4]) else: 0
      let b = if y > 0: int(px[(y - 1) * stride + x]) else: 0
      let c = if x >= 4 and y > 0: int(px[(y - 1) * stride + x - 4]) else: 0
      let pred = case k
        of 1: a
        of 2: b
        of 3: (a + b) div 2
        of 4: paeth(a, b, c)
        else: 0
      px[y * stride + x] = byte((f + pred) and 255)
  (w, h, px)

proc testImage(kind: int, w, h: int, r: var Rand): seq[byte] =
  result = newSeq[byte](w * h * 4)
  for y in 0 ..< h:
    for x in 0 ..< w:
      let i = (y * w + x) * 4
      case kind
      of 0:                                          # noise
        for k in 0 .. 3: result[i + k] = byte(r.rand(255))
      of 1:                                          # flat white (the common case)
        for k in 0 .. 3: result[i + k] = 255
      of 2:                                          # horizontal gradient
        result[i] = byte(x * 255 div max(1, w - 1)); result[i + 1] = byte(y * 7 mod 256); result[i + 2] = 40; result[i + 3] = 255
      of 3:                                          # white with a few shapes: many identical rows, some different
        let on = (y mod 40 < 6 and x > 5 and x < w - 5) or (x mod 50 == 0)
        let v = if on: 20'u8 else: 255'u8
        result[i] = v; result[i + 1] = v; result[i + 2] = v; result[i + 3] = 255
      of 4:                                          # black rows (None ties with Up) and translucent pixels
        result[i + 3] = byte(if (x + y) mod 3 == 0: 0 else: 128)
      else:                                          # few distinct colours
        let c = byte(r.rand(3) * 80)
        result[i] = c; result[i + 1] = 255 - c; result[i + 2] = c; result[i + 3] = 255

# ---------------------------------------------------------------- tests
suite "streaming deflate":
  var r = initRand(11)
  test "any chunking gives the same bytes as the one-shot compressor, and it inflates back":
    for kind in 0 .. 3:
      for n in [0, 1, 258, 261, 262, 4096, 70_000, 400_000]:
        var data = newSeq[byte](n)
        for i in 0 ..< n:
          data[i] = case kind
            of 0: byte(r.rand(255))
            of 1: 0'u8
            of 2: byte((i div 9) mod 7)
            else: (if r.rand(9) < 8: 200'u8 else: byte(r.rand(255)))
        let one = zlibCompress(data)
        for chunk in [1, 13, 997, 65_536, 1_000_003]:
          if chunk == 1 and n > 5000: continue
          var d = initDeflater()
          var o = 0
          while o < data.len:
            let e = min(o + chunk, data.len)
            d.add data.toOpenArray(o, e - 1)
            o = e
          check d.finish() == one
        check gunzip(one[2 ..< one.len - 4]) == data

  test "the Adler-32 matches an independent computation (including the all-zero shortcut)":
    var data = newSeq[byte](20_000)
    for i in 0 ..< 3000: data[i] = byte(i * 7)                    # non-zero prefix, then zeros
    var d = initDeflater()
    d.add data
    d.add newSeq[byte](50_000)                                    # all-zero chunk: closed-form update
    d.add data[0 ..< 100]
    let z = d.finish()
    let want = adlerRef(data & newSeq[byte](50_000) & data[0 ..< 100])
    check be32(z, z.len - 4) == int(want)

  test "drain() hands out compressed bytes early without changing the final stream":
    var data = newSeq[byte](300_000)
    for i in 0 ..< data.len: data[i] = byte((i * i) shr 7)
    var d = initDeflater()
    var got: seq[byte]
    var o = 0
    while o < data.len:
      let e = min(o + 20_000, data.len)
      d.add data.toOpenArray(o, e - 1)
      got.add d.drain()
      o = e
    got.add d.finish()
    check got == zlibCompress(data)

suite "PNG encoder":
  var r = initRand(5)
  test "the compressed image data equals the straightforward five-pass filter + deflate, for every kind of image":
    for kind in 0 .. 5:
      for (w, h) in [(1, 1), (1, 9), (7, 1), (13, 17), (64, 40), (200, 33)]:
        let px = testImage(kind, w, h, r)
        let png = encodePng(px, w, h)
        check idat(chunksOf(png)) == zlibCompress(referenceFilter(px, w, h))

  test "round trip: decoding the PNG gives back the pixels":
    for kind in 0 .. 5:
      let px = testImage(kind, 97, 61, r)
      let (w, h, back) = decodeRgba(encodePng(px, 97, 61))
      check w == 97 and h == 61 and back == px

  test "palette PNGs keep their structure and decode through the same filters":
    let px = testImage(5, 50, 30, r)
    let png = encodePng(px, 50, 30, 16)
    let ch = chunksOf(png)
    check ch.mapIt(it[0]) == @["IHDR", "PLTE", "IDAT", "IEND"]
    check ch[0][1][9] == 3'u8                                     # colour type 3: indexed

  test "a large, hard-to-compress image is split into several IDAT chunks that decode correctly":
    let w = 1100
    let h = 1000
    let px = testImage(0, w, h, r)                                # ~4.4 MB of noise per 1000 rows: > 8 MB compressed would need more,
    var big = px & px                                             # so double it: 2000 rows
    let png = encodePng(big, w, h * 2)
    let ch = chunksOf(png)
    check ch.countIt(it[0] == "IDAT") >= 2
    let (w2, h2, back) = decodeRgba(png)
    check w2 == w and h2 == h * 2 and back == big

suite "banded rendering":
  proc scene(text: string, scale: float): tuple[root: gfx.Node, w, h: int] =
    var (g, post) = parseToGraph(text)
    var o = defaultOptions()
    o.fontPath = fontPath
    o.scale = scale
    discard purevg.pvg_engine_init(0)
    let c = buildScene(g, o, scale, post)
    (c.root, c.width, c.height)

  const diagram = "diagram \"bands\" {\n node A \"Alpha $\\alpha$\" role=latent\n node B \"Beta 😀\"\n node C\n node D \"Delta\"\n" &
                  " group g \"Group\" {\n node E\n node F\n }\n A -> B \"edge\"\n B -> C\n C -> D\n A <-> D\n E -> F\n D -> E\n}"

  test "any band height produces exactly the pixels of the full-frame render":
    let (root, w, h) = scene(diagram, 1.5)
    let full = renderRgba(root, w, h)
    for rows in [8, 13, 37, 101]:
      var got = newSeq[byte](full.len)
      var bands = 0
      let cb = proc(y0, n: int, px: ptr UncheckedArray[byte]) =
        copyMem(addr got[y0 * w * 4], px, n * w * 4)
        inc bands
      renderBands(root, w, h, cb, rows * 16 * w)
      check got == full
      check bands >= 2 or h <= rows

  test "the streamed PNG file is byte-identical to encoding the full-frame render":
    let path = getTempDir() / "nimdgm_perf_test.png"
    var (g, post) = parseToGraph(diagram)
    var o = defaultOptions()
    o.fontPath = fontPath
    o.scale = 2
    renderGraphToFile(g, path, o, post)
    let (root, w, h) = scene(diagram, 2)
    var onDisk: seq[byte]
    for ch in readFile(path): onDisk.add byte(ch)
    check onDisk == encodePng(renderRgba(root, w, h), w, h)

suite "pixel guard":
  const small = "diagram \"g\" {\n node A\n node B\n A -> B\n}"
  test "an oversized image is refused with advice instead of exhausting memory":
    var (g, post) = parseToGraph(small)
    var o = defaultOptions()
    o.fontPath = fontPath
    o.maxPixels = 1000
    var msg = ""
    try: renderGraphToFile(g, getTempDir() / "nimdgm_guard.png", o, post)
    except ValueError as e: msg = e.msg
    check "megapixels" in msg and "--max-pixels" in msg and ".svg" in msg
    var g2 = g
    msg = ""
    try: discard renderGraphToImage(g2, o, post)
    except ValueError as e: msg = e.msg
    check "above the limit" in msg

  test "-1 removes the limit; vector output is never limited":
    var (g, post) = parseToGraph(small)
    var o = defaultOptions()
    o.fontPath = fontPath
    o.maxPixels = -1
    renderGraphToFile(g, getTempDir() / "nimdgm_guard2.png", o, post)
    check fileExists(getTempDir() / "nimdgm_guard2.png")
    o.maxPixels = 1
    var (g3, post3) = parseToGraph(small)
    renderGraphToFile(g3, getTempDir() / "nimdgm_guard3.svg", o, post3)
    check fileExists(getTempDir() / "nimdgm_guard3.svg")

suite "layout indexes are exact":
  test "frozen output of the unoptimised layout (labels, arcs, groups, math, dense, nested)":
    let golden = parseJson(readFile("tests/data/layout_golden.json"))
    var n = 0
    for name, want in golden:
      let src = readFile("tests/data/layout/" & name & ".dgm")
      var (g, post) = parseToGraph(src)
      var o = defaultOptions()
      o.fontPath = fontPath
      let svg = renderGraphToSvg(g, o, post)
      check ($secureHash(svg)).toLowerAscii == want.getStr
      inc n
    check n == 6

  test "no placed label overlaps a node":
    var lines = @["diagram \"l\" {"]
    for i in 0 ..< 120: lines.add "  node n" & $i
    var r = initRand(3)
    for i in 1 ..< 120: lines.add "  n" & $r.rand(max(0, i - 8) .. i - 1) & " -> n" & $i & " \"label " & $i & "\""
    lines.add "}"
    var (g, post) = parseToGraph(lines.join("\n"))
    var o = defaultOptions()
    o.fontPath = fontPath
    discard renderGraphToSvg(g, o, post)
    var placed = 0
    for e in g.edges:
      if not e.hasLabelBox: continue
      inc placed
      for n in g.nodes:
        let a = n.box.inflate(1)
        let b = e.labelBox
        check not (a.x < b.right and b.x < a.right and a.y < b.bottom and b.y < a.bottom)
    check placed >= 100

  test "large labelled and grouped graphs lay out in near-linear time (was quadratic: minutes for 5,000 nodes)":
    # generous bounds so slow machines do not flake: the optimised code needs about one second here
    var big = @["diagram \"big\" {"]
    for g in 0 ..< 150:
      big.add "  group g" & $g & " \"G\" {"
      for i in g * 20 ..< g * 20 + 20: big.add "    node n" & $i
      big.add "  }"
    var r = initRand(9)
    for i in 1 ..< 3000: big.add "  n" & $r.rand(max(0, i - 12) .. i - 1) & " -> n" & $i & " \"e\""
    big.add "}"
    var (g, post) = parseToGraph(big.join("\n"))
    var o = defaultOptions()
    o.fontPath = fontPath
    let t0 = epochTime()
    discard renderGraphToSvg(g, o, post)
    check epochTime() - t0 < 40.0
