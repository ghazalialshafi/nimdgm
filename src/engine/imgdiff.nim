# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Pixel comparison of two decoded images, for the golden-image harness: how many pixels differ, by how much, where, and a
## picture of the difference.
import pngdec

type
  ImageDiff* = object
    sameSize*: bool
    width*, height*: int          ## of the first image
    differing*: int               ## pixels whose largest channel difference exceeds the tolerance used
    maxDelta*: int                ## largest channel difference anywhere (0..255)
    x0*, y0*, x1*, y1*: int       ## bounding box of the differing pixels (inclusive), -1 when none

proc compareImages*(a, b: DecodedPng, tolerance = 0): ImageDiff =
  ## `tolerance`: channel differences up to this value do not count as differing (maxDelta still reports them).
  result = ImageDiff(sameSize: a.width == b.width and a.height == b.height, width: a.width, height: a.height,
                     x0: -1, y0: -1, x1: -1, y1: -1)
  if not result.sameSize: return
  for y in 0 ..< a.height:
    for x in 0 ..< a.width:
      let o = (y * a.width + x) * 4
      var d = 0
      for k in 0 .. 3: d = max(d, abs(int(a.rgba[o + k]) - int(b.rgba[o + k])))
      result.maxDelta = max(result.maxDelta, d)
      if d > tolerance:
        inc result.differing
        if result.x0 < 0: (result.x0 = x; result.y0 = y; result.x1 = x; result.y1 = y)
        else: (result.x0 = min(result.x0, x); result.y0 = min(result.y0, y); result.x1 = max(result.x1, x); result.y1 = max(result.y1, y))

proc within*(d: ImageDiff, maxFraction = 0.0): bool =
  ## Same size and at most `maxFraction` of the pixels differ.
  d.sameSize and float(d.differing) <= maxFraction * float(max(1, d.width * d.height))

proc describe*(d: ImageDiff): string =
  if not d.sameSize: return "image sizes differ"
  if d.differing == 0: return "identical" & (if d.maxDelta > 0: " within tolerance (max channel difference " & $d.maxDelta & ")" else: "")
  $d.differing & " of " & $(d.width * d.height) & " pixels differ (max channel difference " & $d.maxDelta &
    ") in the box x " & $d.x0 & ".." & $d.x1 & ", y " & $d.y0 & ".." & $d.y1

proc diffImage*(a, b: DecodedPng, tolerance = 0): seq[byte] =
  ## RGBA picture of the same size: the reference faded to 25 %, every differing pixel in red whose intensity follows the size
  ## of the difference. Empty when the sizes differ.
  if a.width != b.width or a.height != b.height: return @[]
  result = newSeq[byte](a.rgba.len)
  for i in 0 ..< a.width * a.height:
    let o = i * 4
    var d = 0
    for k in 0 .. 3: d = max(d, abs(int(a.rgba[o + k]) - int(b.rgba[o + k])))
    if d > tolerance:
      result[o] = 255; result[o + 1] = byte(255 - min(255, 80 + d)); result[o + 2] = byte(255 - min(255, 80 + d)); result[o + 3] = 255
    else:
      for k in 0 .. 2: result[o + k] = byte(255 - (255 - int(a.rgba[o + k])) div 4)
      result[o + 3] = 255
