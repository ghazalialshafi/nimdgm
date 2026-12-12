# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## TrueType (glyf) subsetter for PDF embedding.
##
## Keeps only the requested glyphs (plus the components of composite glyphs), renumbers them densely
## (new gid 0 is always .notdef), and writes a valid sfnt with the tables a PDF consumer needs:
## cvt, fpgm, glyf, head, hhea, hmtx, loca, maxp, prep. Hinting programs are kept untouched.
## Pure Nim, no dependencies.
import std/[tables, algorithm]

type
  Subset* = object
    data*: string                  ## the complete subset font file
    newGid*: Table[int, int]       ## original gid -> subset gid
    advances*: seq[int]            ## advance width (font units) per subset gid
    unitsPerEm*: int
    ascent*, descent*: int         ## hhea
    bbox*: array[4, int]           ## head xMin, yMin, xMax, yMax (font units)
    italicAngle*: float            ## post table (0 if absent)
    capHeight*: int                ## yMax of 'H' is not looked up: OS/2 sCapHeight if present, else ascent

proc u8(d: string, o: int): int = (if o < 0 or o >= d.len: 0 else: ord(d[o]))
proc u16(d: string, o: int): int = (u8(d, o) shl 8) or u8(d, o + 1)
proc i16(d: string, o: int): int = (let v = u16(d, o); if v >= 0x8000: v - 0x10000 else: v)
proc u32(d: string, o: int): int = (u16(d, o) shl 16) or u16(d, o + 2)

proc put16(o: var string, v: int) =
  o.add char((v shr 8) and 255); o.add char(v and 255)
proc put32(o: var string, v: int) =
  o.add char((v shr 24) and 255); o.add char((v shr 16) and 255)
  o.add char((v shr 8) and 255); o.add char(v and 255)
proc set16(o: var string, at, v: int) =
  o[at] = char((v shr 8) and 255); o[at + 1] = char(v and 255)
proc set32(o: var string, at, v: int) =
  o[at] = char((v shr 24) and 255); o[at + 1] = char((v shr 16) and 255)
  o[at + 2] = char((v shr 8) and 255); o[at + 3] = char(v and 255)

proc checksum(d: string): int =
  ## sum of big-endian uint32 words, zero padded, modulo 2^32
  var s = 0'u32
  var i = 0
  while i < d.len:
    var w = 0'u32
    for k in 0 ..< 4:
      w = (w shl 8) or (if i + k < d.len: uint32(ord(d[i + k])) else: 0'u32)
    s += w
    i += 4
  int(s)

proc pad4(s: var string) =
  while s.len mod 4 != 0: s.add '\0'

proc subsetTtf*(font: string, gids: openArray[int]): Subset =
  ## Raises ValueError if `font` is not a plain TrueType (glyf) font, or if its OS/2 fsType forbids embedding.
  if font.len < 12 or (font[0 .. 3] != "\0\1\0\0" and font[0 .. 3] != "true"):
    raise newException(ValueError, "not a TrueType (glyf) font")
  var tabs: Table[string, (int, int)]
  for i in 0 ..< u16(font, 4):
    let e = 12 + 16 * i
    tabs[font[e ..< e + 4]] = (u32(font, e + 8), u32(font, e + 12))
  for need in ["head", "hhea", "maxp", "hmtx", "loca", "glyf"]:
    if need notin tabs: raise newException(ValueError, "font lacks table " & need)
  let head = tabs["head"][0]; let hhea = tabs["hhea"][0]
  let maxp = tabs["maxp"][0]; let hmtx = tabs["hmtx"][0]
  let loca = tabs["loca"][0]; let glyf = tabs["glyf"][0]
  if "OS/2" in tabs and tabs["OS/2"][1] >= 10:
    # OS/2 fsType: bit 1 (0x0002) = "restricted license embedding": the font must not be embedded.
    let fsType = u16(font, tabs["OS/2"][0] + 8)
    if (fsType and 0x0002) != 0:
      raise newException(ValueError, "the font's license (OS/2 fsType) does not permit embedding")
  let locaFmt = i16(font, head + 50)
  let numGlyphs = u16(font, maxp + 4)
  let numHM = max(1, u16(font, hhea + 34))

  proc glyphRange(g: int): (int, int) =
    if g < 0 or g >= numGlyphs: return (0, 0)
    if locaFmt == 0: (u16(font, loca + 2 * g) * 2, u16(font, loca + 2 * g + 2) * 2)
    else: (u32(font, loca + 4 * g), u32(font, loca + 4 * g + 4))

  # ---- closure over composite components
  var keep: seq[int] = @[0]
  var seen = {0: true}.toTable
  var queue: seq[int]
  for g in gids:
    if g >= 0 and g < numGlyphs and g notin seen: seen[g] = true; keep.add g; queue.add g
  proc components(g: int): seq[(int, int)] =
    ## (offset of the gid field inside the glyph record, component gid)
    let (a, b) = glyphRange(g)
    if b <= a or i16(font, glyf + a) >= 0: return
    var p = glyf + a + 10
    while true:
      let fl = u16(font, p)
      result.add (p + 2 - glyf - a, u16(font, p + 2))
      p += 4 + (if (fl and 1) != 0: 4 else: 2)
      if (fl and 8) != 0: p += 2
      elif (fl and 0x40) != 0: p += 4
      elif (fl and 0x80) != 0: p += 8
      if (fl and 0x20) == 0 or p >= glyf + b: break
  while queue.len > 0:
    let g = queue.pop()
    for (_, c) in components(g):
      if c < numGlyphs and c notin seen: seen[c] = true; keep.add c; queue.add c
  keep.sort()                                   # 0 stays first
  for i, g in keep: result.newGid[g] = i
  let n = keep.len

  # ---- glyf / loca / hmtx
  var glyfOut, locaOut, hmtxOut = ""
  for g in keep:
    locaOut.put32(glyfOut.len)
    let (a, b) = glyphRange(g)
    if b > a:
      var rec = font[glyf + a ..< glyf + b]
      for (off, c) in components(g): rec.set16(off, result.newGid[c])
      glyfOut.add rec
      glyfOut.pad4()
    let hm = if g < numHM: g else: numHM - 1
    let adv = u16(font, hmtx + 4 * hm)
    let lsb = if g < numHM: i16(font, hmtx + 4 * g + 2) else: i16(font, hmtx + 4 * numHM + 2 * (g - numHM))
    hmtxOut.put16(adv); hmtxOut.put16(lsb and 0xFFFF)
    result.advances.add adv
  locaOut.put32(glyfOut.len)

  # ---- fixed-size tables
  var headOut = font[head ..< head + 54]
  headOut.set32(8, 0)                           # checkSumAdjustment, patched below
  headOut.set16(50, 1)                          # long loca
  var hheaOut = font[hhea ..< hhea + 36]
  hheaOut.set16(34, n)
  var maxpOut = font[maxp ..< maxp + tabs["maxp"][1]]
  maxpOut.set16(4, n)

  var outTabs: seq[(string, string)] = @[
    ("glyf", glyfOut), ("head", headOut), ("hhea", hheaOut), ("hmtx", hmtxOut), ("loca", locaOut), ("maxp", maxpOut)]
  for opt in ["cvt ", "fpgm", "prep"]:
    if opt in tabs:
      let (o, l) = tabs[opt]
      outTabs.add (opt, font[o ..< o + l])
  outTabs.sort(proc(a, b: (string, string)): int = cmp(a[0], b[0]))

  # ---- assemble the sfnt
  let nt = outTabs.len
  var sr = 1; var es = 0
  while sr * 2 <= nt: sr *= 2; inc es
  var o = "\0\1\0\0"
  o.put16(nt); o.put16(sr * 16); o.put16(es); o.put16(nt * 16 - sr * 16)
  var dataOff = 12 + 16 * nt
  var body = ""
  var headAt = 0
  for (tag, t) in outTabs:
    var tt = t
    o.add tag
    o.put32(checksum(tt))
    o.put32(dataOff + body.len)
    o.put32(tt.len)
    if tag == "head": headAt = dataOff + body.len
    tt.pad4()
    body.add tt
  o.add body
  o.set32(headAt + 8, int((0xB1B0AFBA'u32 - uint32(checksum(o))) and 0xFFFFFFFF'u32))
  result.data = o

  # ---- metrics for the PDF font descriptor
  result.unitsPerEm = max(1, u16(font, head + 18))
  result.ascent = i16(font, hhea + 4); result.descent = i16(font, hhea + 6)
  for k in 0 ..< 4: result.bbox[k] = i16(font, head + 36 + 2 * k)
  result.capHeight = result.ascent
  if "OS/2" in tabs:
    let os2 = tabs["OS/2"]
    if u16(font, os2[0]) >= 2 and os2[1] >= 90:
      let ch = i16(font, os2[0] + 88)
      if ch > 0: result.capHeight = ch
  if "post" in tabs:
    let p = tabs["post"][0]
    result.italicAngle = float(i16(font, p + 4)) + float(u16(font, p + 6)) / 65536.0
