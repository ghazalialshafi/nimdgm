# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## PureVG-backed text measurement and label drawing, with colour-emoji runs.
## Fonts are registered by file name (without extension).
import std/[os, strutils, tables]
import gfx, label, emoji, color
from purevg import nil
import purevg/core as vgcore

var loadedFontName* = ""

type FontSlot* = enum
  fsSans, fsSansBold, fsSerif, fsSerifItalic, fsSerifBold, fsSerifBoldItalic, fsMath

const slotFiles: array[FontSlot, string] = [
  "DejaVuSans", "DejaVuSans-Bold", "DejaVuSerif", "DejaVuSerif-Italic", "DejaVuSerif-Bold", "DejaVuSerif-BoldItalic",
  "DejaVuMathTeXGyre"]

var slotNames: array[FontSlot, string]        ## "" = the file was not found next to the main font

const PtToPx* = 96.0 / 72.0                   ## text sizes are in points: 1 em = size * PtToPx px

proc faceName*(slot: FontSlot): string =
  ## Registered font name for a slot, falling back to the main font when the file is missing.
  if slotNames[slot].len > 0: slotNames[slot] else: loadedFontName

proc hasSlot*(slot: FontSlot): bool = slotNames[slot].len > 0

type Run = object
  text: string
  isEmoji: bool

proc splitRuns(line: string): seq[Run] =
  var i = 0
  var cur = ""
  while i < line.len:
    let n = if emojiReady(): clusterAt(line, i) else: 0
    if n > 0:
      if cur.len > 0:
        result.add Run(text: cur)
        cur = ""
      result.add Run(text: line.substr(i, i + n - 1), isEmoji: true)
      i += n
    else:
      cur.add line[i]
      inc i
  if cur.len > 0: result.add Run(text: cur)

proc textWidthIn*(font, txt: string, size: float): float =
  ## Width in px of `txt` set in the named (already loaded) font.
  if txt.len == 0: return 0
  let t = purevg.pvg_text_new()
  discard purevg.pvg_text_set_font(t, font.cstring)
  discard purevg.pvg_text_set_size(t, cfloat(size))
  discard purevg.pvg_text_set_text(t, txt.cstring)
  var x, y, w, h: cfloat
  let ok = purevg.pvg_paint_get_aabb(t, addr x, addr y, addr w, addr h)
  discard purevg.pvg_paint_rel(t)
  if ok == purevg.PVG_RESULT_SUCCESS and w > 0: float(w + 2 * x)
  else: float(txt.len) * size * 0.6

proc textWidth(txt: string, size: float): float = textWidthIn(loadedFontName, txt, size)

type GlyphBox* = object
  asc*, desc*: float            ## ink extent above / below the baseline, in px per unit of text size
  known*: bool

var glyphCache = initTable[(string, int), GlyphBox]()
var pxPerUnit = initTable[string, float]()   ## font name -> px per font unit per unit of text size

proc unitScale(font: string): float =
  ## px per font unit at text size 1, measured through the engine itself (so it can never disagree with drawing).
  if font in pxPerUnit: return pxPerUnit[font]
  var capUnits = 0.0
  for sg in purevg.glyphSegs(font, ord('H')):
    for k in 0 ..< vgcore.npts(sg.op): capUnits = max(capUnits, -sg.v[2 * k + 1])
  var res = 0.0
  if capUnits > 0:
    let t = purevg.pvg_text_new()
    discard purevg.pvg_text_set_font(t, font.cstring)
    discard purevg.pvg_text_set_size(t, 100)
    discard purevg.pvg_text_set_text(t, "H")
    var x, y, w, h: cfloat
    if purevg.pvg_paint_get_aabb(t, addr x, addr y, addr w, addr h) == purevg.PVG_RESULT_SUCCESS and h > 0:
      res = float(h) / 100.0 / capUnits
    discard purevg.pvg_paint_rel(t)
  if res <= 0: res = PtToPx / 2048.0            # DejaVu-like fallback: 2048 units per em
  pxPerUnit[font] = res
  res

var notdefSig = initTable[string, seq[vgcore.Seg]]()

proc isNotdef(font: string, segs: seq[vgcore.Seg]): bool =
  ## The engine answers unmapped code points with the font's .notdef outline; recognise it.
  if font notin notdefSig: notdefSig[font] = purevg.glyphSegs(font, 0x10FFFE)
  let nd = notdefSig[font]
  if segs.len == 0: return true
  if segs.len != nd.len: return false
  for i in 0 ..< segs.len:
    if segs[i].op != nd[i].op or segs[i].v != nd[i].v: return false
  true

proc glyphBoxOf*(font: string, code: int): GlyphBox =
  ## Real ink bounds of one glyph (from its outline); `known` is false if the font lacks the glyph.
  let key = (font, code)
  if key in glyphCache: return glyphCache[key]
  let segs = purevg.glyphSegs(font, code)
  if isNotdef(font, segs):
    glyphCache[key] = result
    return
  var lo, hi = 0.0
  var any = false
  for sg in segs:
    for k in 0 ..< vgcore.npts(sg.op):
      let y = sg.v[2 * k + 1]
      if not any: lo = y; hi = y; any = true
      lo = min(lo, y); hi = max(hi, y)
  if any:
    let u = unitScale(font)
    result = GlyphBox(asc: max(0.0, -lo) * u, desc: max(0.0, hi) * u, known: true)
  glyphCache[key] = result

proc baselineBelowCentre*(font: string): float =
  ## Distance (px per unit of text size) from the vertical centre of a centre-anchored text line to its baseline.
  let t = purevg.pvg_text_new()
  discard purevg.pvg_text_set_font(t, font.cstring)
  discard purevg.pvg_text_set_size(t, 100)
  var m: purevg.Pvg_Text_Metrics
  result = 0.4616
  if purevg.pvg_text_get_text_metrics(t, addr m) == purevg.PVG_RESULT_SUCCESS:
    result = (float(m.ascent) - float(m.advance) / 2) / 100.0
  discard purevg.pvg_paint_rel(t)

proc lineWidth(line: string, size: float): float =
  for r in splitRuns(line):
    result += (if r.isEmoji: size * emojiAdvanceEm else: textWidth(r.text, size))

proc measureLineIn*(text: string, size: float, font: string): float =
  ## Like measureLine, but set in a specific loaded font (e.g. the bold face).
  for r in splitRuns(text):
    result += (if r.isEmoji: size * emojiAdvanceEm else: textWidthIn(font, r.text, size))

proc measureLine*(text: string, size: float): float = lineWidth(text, size)
  ## Width in px of one line of text at `size` (points, like every pvg_* text size); emoji advance included.

proc initTextMetrics*(fontPath: string): bool =
  ## Loads a TTF through PureVG and routes label measurement through it.
  if not fileExists(fontPath): return false
  if purevg.pvg_font_load(fontPath.cstring) != purevg.PVG_RESULT_SUCCESS: return false
  loadedFontName = splitFile(fontPath).name
  # sibling faces (bold for titles, serif / italic for math) are optional
  let dir = splitFile(fontPath).dir
  for slot in FontSlot:
    slotNames[slot] = ""
    let p = dir / (slotFiles[slot] & ".ttf")
    if slot == fsSans:
      slotNames[slot] = loadedFontName
    elif fileExists(p) and purevg.pvg_font_load(p.cstring) == purevg.PVG_RESULT_SUCCESS:
      slotNames[slot] = slotFiles[slot]
  glyphCache.clear(); pxPerUnit.clear(); notdefSig.clear()
  setTextMeasurer(proc(text: string, fontSize: float32, isTitle: bool): tuple[w, h: float32] =
    let lines = text.splitLines()
    var w = 0.0
    for l in lines: w = max(w, lineWidth(l, float(fontSize)))
    (float32(w), float32(float(fontSize) * 1.5 * float(max(1, lines.len)))))
  true

proc drawLabel*(scene: Pvg_Paint, text: string, cx, cy, size: float, color: Color, alignTop = false, alignLeft = false,
                font = "") =
  ## Multi-line label centred on cx (and on cy, or hanging from cy when alignTop). Emoji drawn as SVG pictures.
  let fontName = if font.len > 0: font else: loadedFontName
  let lines = labelText(text).splitLines()
  let lineH = size * 1.5
  let top = if alignTop: cy else: cy - lineH * float(lines.len) / 2
  for i, line in lines:
    let y = top + (float(i) + 0.5) * lineH
    let runs = splitRuns(line)
    if runs.len == 1 and not runs[0].isEmoji:
      # text-only line: centre-anchored (robust in SVG viewers with different glyph widths)
      let t = pvg_text_new()
      discard pvg_text_set_font(t, fontName.cstring)
      discard pvg_text_set_size(t, cfloat(size))
      discard pvg_text_set_text(t, runs[0].text.cstring)
      discard pvg_text_set_color(t, color.r, color.g, color.b)
      discard pvg_text_align(t, (if alignLeft: 0.0 else: 0.5), 0.5)
      discard pvg_paint_translate(t, cfloat(cx), cfloat(y))
      discard pvg_scene_add(scene, t)
      continue
    var x = if alignLeft: cx else: cx - lineWidth(line, size) / 2   # (emoji lines are measured in the main font)
    for r in runs:
      if r.isEmoji:
        let svg = emojiSvg(r.text)
        let ew = size * emojiAdvanceEm
        if svg.len > 0:
          let pic = pvg_picture_new()
          if pvg_picture_load_data(pic, svg.cstring, uint32(svg.len), "svg", nil, true) == PVG_RESULT_SUCCESS:
            let eh = size * emojiAdvanceEm
            discard pvg_picture_set_size(pic, cfloat(eh), cfloat(eh))
            discard pvg_paint_translate(pic, cfloat(x), cfloat(y - eh / 2))
            discard pvg_scene_add(scene, pic)
          else: discard pvg_paint_rel(pic)
        x += ew
      else:
        let t = pvg_text_new()
        discard pvg_text_set_font(t, fontName.cstring)
        discard pvg_text_set_size(t, cfloat(size))
        discard pvg_text_set_text(t, r.text.cstring)
        discard pvg_text_set_color(t, color.r, color.g, color.b)
        discard pvg_text_align(t, 0.0, 0.5)
        discard pvg_paint_translate(t, cfloat(x), cfloat(y))
        discard pvg_scene_add(scene, t)
        x += textWidthIn(fontName, r.text, size)
