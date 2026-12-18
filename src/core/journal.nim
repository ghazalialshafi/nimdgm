# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Figure sizes and journal presets: lengths with units, and the width / resolution / text limits of a few publishers.
import std/[strutils, options]

type
  JournalPreset* = object
    name*: string
    widthMm*: float
    dpi*: float
    minFontPt*, maxFontPt*, minLinePt*: float     ## 0 = the publisher states nothing we check
    source*: string

# Values were read from the publishers' own author pages (nature.com figure guide; IEEE Author Center), checked December 2026.
# Journals change their rules and individual journals differ: check yours, and override any value on the command line.
# dpi = 600 is a safe default for line art (IEEE asks for more than 600 dpi for black-and-white line art); raise it with --dpi.
const journalPresets* = [
  JournalPreset(name: "nature-1col", widthMm: 89.0, dpi: 600, minFontPt: 5, maxFontPt: 7, minLinePt: 0.25,
                source: "Nature: 89 mm single column; text 5-7 pt; lines 0.25-1 pt (research-figure-guide.nature.com)"),
  JournalPreset(name: "nature-2col", widthMm: 183.0, dpi: 600, minFontPt: 5, maxFontPt: 7, minLinePt: 0.25,
                source: "Nature: 183 mm double column; text 5-7 pt; lines 0.25-1 pt (research-figure-guide.nature.com)"),
  JournalPreset(name: "ieee-1col", widthMm: 3.5 * 25.4, dpi: 600, minFontPt: 0, maxFontPt: 0, minLinePt: 0,
                source: "IEEE: one column 3.5 in (88.9 mm); more than 600 dpi for line art (ieeeauthorcenter.ieee.org)"),
  JournalPreset(name: "ieee-2col", widthMm: 7.16 * 25.4, dpi: 600, minFontPt: 0, maxFontPt: 0, minLinePt: 0,
                source: "IEEE: two columns 7.16 in (181.86 mm); more than 600 dpi for line art (ieeeauthorcenter.ieee.org)")]

proc widthText*(mm: float): string =
  ## "88.9mm", "89mm": at most 3 decimals, no trailing zeros.
  var t = formatFloat(mm, ffDecimal, 3)
  t = t.strip(leading = false, chars = {'0'}).strip(leading = false, chars = {'.'})
  t & "mm"

proc findPreset*(name: string): Option[JournalPreset] =
  for p in journalPresets:
    if p.name == name.toLowerAscii: return some(p)

proc presetNames*(): seq[string] =
  for p in journalPresets: result.add p.name

proc parseLength*(s: string): float =
  ## A length in CSS px (96 per inch): "85mm", "8.5cm", "3.5in", "240pt", "321px" or a bare number (px).
  ## Raises ValueError for anything else, and for lengths that are not positive.
  let t = s.strip.toLowerAscii
  var num = t
  var unit = 1.0
  for (suffix, k) in [("mm", 96.0 / 25.4), ("cm", 96.0 / 2.54), ("in", 96.0), ("pt", 96.0 / 72.0), ("px", 1.0)]:
    if t.endsWith(suffix):
      num = t[0 ..< t.len - suffix.len].strip
      unit = k
      break
  var v: float
  try: v = parseFloat(num)
  except ValueError: raise newException(ValueError, "cannot read '" & s & "' as a length (use e.g. 85mm, 3.5in, 240pt, 321px)")
  if not (v > 0 and v < 1e9): raise newException(ValueError, "a length must be a positive, finite number (got '" & s & "')")
  v * unit
