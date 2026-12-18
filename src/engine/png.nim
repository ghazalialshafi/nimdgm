# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Dependency-free PNG writer: adaptive filters + DEFLATE (real compression), optional palette mode.
import deflate, quant

proc crcTable(): array[256, uint32] =
  for n in 0 .. 255:
    var c = uint32(n)
    for _ in 0 .. 7:
      c = if (c and 1'u32) != 0: 0xEDB88320'u32 xor (c shr 1) else: c shr 1
    result[n] = c

const crcT = crcTable()

proc crc32*(data: openArray[byte], init: uint32 = 0): uint32 =
  var c = init xor 0xFFFFFFFF'u32
  for b in data:
    c = crcT[int((c xor uint32(b)) and 0xFF)] xor (c shr 8)
  c xor 0xFFFFFFFF'u32

proc be32(v: uint32): array[4, byte] =
  [byte(v shr 24), byte(v shr 16), byte(v shr 8), byte(v)]

proc addChunk(o: var seq[byte], kind: string, data: openArray[byte]) =
  o.add be32(uint32(data.len))
  var body = newSeq[byte](4 + data.len)
  for i in 0 .. 3: body[i] = byte(kind[i])
  for i in 0 ..< data.len: body[4 + i] = data[i]
  o.add body
  o.add be32(crc32(body))

const absScore: array[256, int32] = block:
  var t: array[256, int32]
  for v in 0 .. 255: t[v] = (if v < 128: int32(v) else: int32(256 - v))
  t

type Bytes = ptr UncheckedArray[byte]

proc filterRow(cur, prev: Bytes, stride, bpp: int, line: Bytes) =
  ## Adaptive PNG filtering of one scanline into line[0 ..< stride + 1] (type byte first). The filter is the one with the lowest
  ## sum of absolute residuals (ties: the lowest type), exactly as the straightforward five-pass search, but in one pass.
  if prev != nil and cmpMem(cur, prev, stride) == 0:
    # identical to the row above: Up gives all zeros (best possible), unless the row itself is all zero (None wins the tie)
    var nonzero = false
    for x in 0 ..< stride:
      if cur[x] != 0: nonzero = true; break
    line[0] = (if nonzero: 2'u8 else: 0'u8)
    zeroMem(addr line[1], stride)
    return
  var s0, s1, s2, s3, s4 = 0
  for x in 0 ..< stride:
    let cx = int(cur[x])
    let a = if x >= bpp: int(cur[x - bpp]) else: 0
    let b = if prev != nil: int(prev[x]) else: 0
    let c = if prev != nil and x >= bpp: int(prev[x - bpp]) else: 0
    s0 += int(absScore[cx])
    s1 += int(absScore[(cx - a) and 255])
    s2 += int(absScore[(cx - b) and 255])
    s3 += int(absScore[(cx - ((a + b) shr 1)) and 255])
    let p = a + b - c
    let pa = abs(p - a)
    let pb = abs(p - b)
    let pc = abs(p - c)
    let pred = if pa <= pb and pa <= pc: a elif pb <= pc: b else: c
    s4 += int(absScore[(cx - pred) and 255])
  var best = 0
  var bs = s0
  if s1 < bs: best = 1; bs = s1
  if s2 < bs: best = 2; bs = s2
  if s3 < bs: best = 3; bs = s3
  if s4 < bs: best = 4; bs = s4
  line[0] = byte(best)
  let o = cast[Bytes](addr line[1])
  case best
  of 0: copyMem(o, cur, stride)
  of 1:
    for x in 0 ..< stride: o[x] = byte(int(cur[x]) - (if x >= bpp: int(cur[x - bpp]) else: 0))
  of 2:
    for x in 0 ..< stride: o[x] = byte(int(cur[x]) - (if prev != nil: int(prev[x]) else: 0))
  of 3:
    for x in 0 ..< stride:
      let a = if x >= bpp: int(cur[x - bpp]) else: 0
      let b = if prev != nil: int(prev[x]) else: 0
      o[x] = byte(int(cur[x]) - ((a + b) shr 1))
  else:
    for x in 0 ..< stride:
      let a = if x >= bpp: int(cur[x - bpp]) else: 0
      let b = if prev != nil: int(prev[x]) else: 0
      let c = if prev != nil and x >= bpp: int(prev[x - bpp]) else: 0
      let p = a + b - c
      let pa = abs(p - a)
      let pb = abs(p - b)
      let pc = abs(p - c)
      let pred = if pa <= pb and pa <= pc: a elif pb <= pc: b else: c
      o[x] = byte(int(cur[x]) - pred)

type
  PngStream* = object
    ## Streaming truecolour/indexed PNG writer: feed scanlines (in bands or all at once) and receive the file in pieces.
    ## IDAT data is emitted in chunks of at least `idatChunk` bytes, so small images are a single IDAT, byte-identical to a
    ## one-shot encode, and a huge image never needs more than a chunk of output in memory.
    d: Deflater
    emit: proc(data: seq[byte]) {.closure.}
    width, height, bpp, y: int
    prev, line: seq[byte]

const idatChunk = 8 * 1024 * 1024

proc initPngStream*(width, height: int, emit: proc(data: seq[byte]) {.closure.}, bpp = 4,
                    palette: seq[array[3, byte]] = @[], hasAlpha = false, dpi = 0.0): PngStream =
  ## bpp = 4: RGBA rows, bpp = 1: palette indices (then `palette` is required). dpi > 0 writes a pHYs chunk (pixels per metre),
  ## so editors and typesetters place the image at its physical size; dpi = 0 writes none.
  doAssert width > 0 and height > 0
  result.d = initDeflater()
  result.emit = emit
  result.width = width; result.height = height; result.bpp = bpp
  result.prev = newSeq[byte](width * bpp)
  result.line = newSeq[byte](width * bpp + 1)
  var head = @[137'u8, 80, 78, 71, 13, 10, 26, 10]
  var ihdr: seq[byte]
  ihdr.add be32(uint32(width)); ihdr.add be32(uint32(height))
  ihdr.add (if bpp == 1: @[8'u8, 3, 0, 0, 0] else: @[8'u8, 6, 0, 0, 0])
  head.addChunk("IHDR", ihdr)
  if dpi > 0:
    let ppm = uint32(dpi / 0.0254 + 0.5)
    var phys: seq[byte]
    phys.add be32(ppm); phys.add be32(ppm); phys.add 1'u8      # unit 1 = metre
    head.addChunk("pHYs", phys)
  if bpp == 1:
    var plte: seq[byte]
    for c in palette: plte.add [c[0], c[1], c[2]]
    head.addChunk("PLTE", plte)
    if hasAlpha: head.addChunk("tRNS", [0'u8])
  emit(head)

proc addRows*(ps: var PngStream, px: ptr UncheckedArray[byte], rows: int) =
  ## `px`: `rows` consecutive scanlines of width * bpp bytes.
  let stride = ps.width * ps.bpp
  let lp = cast[Bytes](addr ps.line[0])
  for r in 0 ..< rows:
    let cur = cast[Bytes](addr px[r * stride])
    let prev: Bytes =
      if r > 0: cast[Bytes](addr px[(r - 1) * stride])
      elif ps.y > 0: cast[Bytes](addr ps.prev[0])
      else: nil
    filterRow(cur, prev, stride, ps.bpp, lp)
    ps.d.add ps.line
    inc ps.y
    if ps.d.pending >= idatChunk:
      var c: seq[byte]
      c.addChunk("IDAT", ps.d.drain())
      ps.emit(c)
  if rows > 0: copyMem(addr ps.prev[0], addr px[(rows - 1) * stride], stride)

proc finish*(ps: var PngStream) =
  doAssert ps.y == ps.height, "PNG stream: expected " & $ps.height & " rows, got " & $ps.y
  var tail: seq[byte]
  tail.addChunk("IDAT", ps.d.finish())
  tail.addChunk("IEND", newSeq[byte]())
  ps.emit(tail)

proc encodePng*(rgba: openArray[byte], width, height: int, colors = 0, dpi = 0.0): seq[byte] =
  ## Truecolour RGBA (colors = 0) or palette (colors = 2..256) PNG with adaptive filtering + DEFLATE.
  doAssert rgba.len == width * height * 4
  var outp: seq[byte]
  let sink = proc(data: seq[byte]) = outp.add data
  if colors >= 2:
    let pal = quantize(rgba, width, height, colors)
    var ps = initPngStream(width, height, sink, 1, pal.colors, pal.hasAlpha, dpi)
    if pal.indices.len > 0: ps.addRows(cast[ptr UncheckedArray[byte]](unsafeAddr pal.indices[0]), height)
    ps.finish()
  else:
    var ps = initPngStream(width, height, sink, dpi = dpi)
    if rgba.len > 0: ps.addRows(cast[ptr UncheckedArray[byte]](unsafeAddr rgba[0]), height)
    ps.finish()
  outp

proc writePng*(path: string, rgba: openArray[byte], width, height: int, colors = 0, dpi = 0.0) =
  let data = encodePng(rgba, width, height, colors, dpi)
  let f = open(path, fmWrite)
  defer: f.close()
  if data.len > 0: discard f.writeBuffer(unsafeAddr data[0], data.len)
