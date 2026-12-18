# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Small PNG decoder (8-bit, non-interlaced: grey, grey+alpha, RGB, RGBA, palette), used by the golden-image harness and the
## tests. Checks every chunk CRC. Returns straight RGBA8. Not a general-purpose decoder: 16-bit and interlaced files are refused.
import inflate, png

type
  DecodedPng* = object
    width*, height*: int
    rgba*: seq[byte]            ## straight RGBA8, row-major
    dpi*: float                 ## from pHYs (metre unit), 0 when absent

proc u32(d: openArray[byte], i: int): uint32 =
  (uint32(d[i]) shl 24) or (uint32(d[i + 1]) shl 16) or (uint32(d[i + 2]) shl 8) or uint32(d[i + 3])

proc paeth(a, b, c: int): int =
  let p = a + b - c
  let pa = abs(p - a); let pb = abs(p - b); let pc = abs(p - c)
  if pa <= pb and pa <= pc: a elif pb <= pc: b else: c

proc decodePng*(data: openArray[byte]): DecodedPng =
  if data.len < 33 or data[0] != 137 or data[1] != 80 or data[2] != 78 or data[3] != 71 or data[4] != 13 or data[5] != 10 or
     data[6] != 26 or data[7] != 10:
    raise newException(ValueError, "png: not a PNG file")
  var pos = 8
  var w, h, depth, ctype, interlace = 0
  var palette: seq[array[3, byte]]
  var trns: seq[byte]
  var idat: seq[byte]
  var sawEnd = false
  while pos + 12 <= data.len and not sawEnd:
    let len = int(u32(data, pos))
    if len < 0 or pos + 12 + len > data.len: raise newException(ValueError, "png: truncated chunk")
    var kind = newString(4)
    for k in 0 .. 3: kind[k] = char(data[pos + 4 + k])
    let body = data[pos + 4 ..< pos + 8 + len]                  # type + data, what the CRC covers
    if crc32(body) != u32(data, pos + 8 + len): raise newException(ValueError, "png: bad CRC in chunk " & kind)
    let c = pos + 8
    case kind
    of "IHDR":
      if len != 13: raise newException(ValueError, "png: bad IHDR")
      w = int(u32(data, c)); h = int(u32(data, c + 4))
      depth = int(data[c + 8]); ctype = int(data[c + 9]); interlace = int(data[c + 12])
    of "PLTE":
      for i in 0 ..< len div 3: palette.add [data[c + 3 * i], data[c + 3 * i + 1], data[c + 3 * i + 2]]
    of "tRNS": trns = @(data[c ..< c + len])
    of "pHYs":
      if len == 9 and data[c + 8] == 1: result.dpi = float(u32(data, c)) * 0.0254
    of "IDAT": idat.add data[c ..< c + len]
    of "IEND": sawEnd = true
    else: discard
    pos += 12 + len
  if w <= 0 or h <= 0: raise newException(ValueError, "png: missing IHDR")
  if not sawEnd: raise newException(ValueError, "png: missing IEND")
  if depth != 8: raise newException(ValueError, "png: only 8-bit images are supported (got " & $depth & ")")
  if interlace != 0: raise newException(ValueError, "png: interlaced images are not supported")
  let bpp = case ctype
    of 0: 1
    of 2: 3
    of 3: 1
    of 4: 2
    of 6: 4
    else: raise newException(ValueError, "png: unknown colour type " & $ctype)
  if ctype == 3 and palette.len == 0: raise newException(ValueError, "png: palette image without PLTE")
  if idat.len < 3: raise newException(ValueError, "png: no image data")
  let raw = gunzip(idat[2 .. ^1])                               # skip the 2-byte zlib header
  let stride = w * bpp
  if raw.len < h * (stride + 1): raise newException(ValueError, "png: image data too short")
  var cur = newSeq[byte](stride)
  var prev = newSeq[byte](stride)
  result.width = w; result.height = h
  result.rgba = newSeq[byte](w * h * 4)
  for y in 0 ..< h:
    let o = y * (stride + 1)
    let ft = raw[o]
    for i in 0 ..< stride:
      let x = int(raw[o + 1 + i])
      let a = if i >= bpp: int(cur[i - bpp]) else: 0
      let b = int(prev[i])
      let cc = if i >= bpp: int(prev[i - bpp]) else: 0
      cur[i] = byte((x + (case ft
        of 0: 0
        of 1: a
        of 2: b
        of 3: (a + b) div 2
        of 4: paeth(a, b, cc)
        else: raise newException(ValueError, "png: bad filter type " & $ft))) and 255)
    for x in 0 ..< w:
      let d = (y * w + x) * 4
      case ctype
      of 0: (for k in 0 .. 2: result.rgba[d + k] = cur[x]); result.rgba[d + 3] = 255
      of 2: (for k in 0 .. 2: result.rgba[d + k] = cur[3 * x + k]); result.rgba[d + 3] = 255
      of 3:
        let idx = int(cur[x])
        if idx >= palette.len: raise newException(ValueError, "png: palette index out of range")
        for k in 0 .. 2: result.rgba[d + k] = palette[idx][k]
        result.rgba[d + 3] = (if idx < trns.len: trns[idx] else: 255'u8)
      of 4: (for k in 0 .. 2: result.rgba[d + k] = cur[2 * x]); result.rgba[d + 3] = cur[2 * x + 1]
      else: (for k in 0 .. 3: result.rgba[d + k] = cur[4 * x + k])
    swap(cur, prev)

proc readPng*(path: string): DecodedPng =
  let s = readFile(path)
  var b = newSeq[byte](s.len)
  for i in 0 ..< s.len: b[i] = byte(s[i])
  decodePng(b)
