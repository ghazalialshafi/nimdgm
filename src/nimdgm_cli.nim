# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
import std/[os, parseopt, strutils, options]
import nimdgm

const helpText = """nimdgm - scientific & structured diagrams to PNG / GIF / SVG / PDF, in pure Nim

usage: nimdgm [options] input.dgm output.(png|gif|svg|pdf)  (input '-' reads stdin)

  The output format is chosen by the output file extension.

options:
  --theme=NAME        publication_bw | okabe_ito | academic_blue | dark_slate
                                                              (default: from the diagram, else okabe_ito)
  --scale=N           pixel scale for PNG/GIF, 2 = retina       (default: 2; SVG and PDF are scale-free)
  --colors=N          2..256: palette PNG / smaller GIF         (default: truecolour PNG, 256-colour GIF)
  --svg-text=MODE     paths | text                             (default: paths)
                        paths = outlined glyphs, looks identical everywhere
                        text  = live <text>, selectable/searchable, needs a similar font installed
  --font=FILE.ttf     text font, TrueType (glyf) outlines       (default: fonts/DejaVuSans.ttf)
  --emoji=FILE.ttf    colour emoji font (Noto, OpenType-SVG)    (default: fonts/NotoColorEmoji-Regular.ttf)
  --max-pixels=N      refuse (with advice) raster images above N pixels instead of exhausting memory; default 600 million for
                      truecolour PNG (it streams, so memory stays flat), 150 million for GIF / palette PNG; -1 = no limit
  --analyze=LIST      causal analyses to run on the diagram and show on the figure: paths, adjustment, instruments,
                      implications, all (comma separated; same as `analyze ...` lines in the file; works for dagitty input)
  --width=LEN         final figure width, e.g. 85mm, 3.5in, 240pt, 321px: the diagram is scaled to fit (all formats)
  --height=LEN        also keep the figure within this height (it can only get narrower)
  --margin=LEN        with --width: margin around the diagram (default 2mm); without it: layout px (default 20)
  --dpi=N             PNG resolution: with --width the image is width*dpi pixels wide (default 300); recorded in the PNG
                      (pHYs). Without --width it sets the pixel scale to dpi/96. SVG/PDF are scale-free and ignore it
  --preset=NAME       journal sizes and limits (width, dpi, text and line limits); see --list-presets. Options given
                      explicitly override the preset
  --lint[=FILE]       check the finished figure at its final size (text/line size in pt, WCAG contrast, overlaps, edges
                      through nodes) and print the findings (or write them to FILE); with no output image only lints
  --lint-strict       exit with status 2 when the lint finds a warning (after writing the image)
  --min-font=PT       lint: smallest allowed text (default 5; 0 = off)    --max-font=PT  lint: largest allowed text (default off)
  --min-line=PT       lint: thinnest allowed line (default 0.25; 0 = off)
  --simulate=MODE     PNG/GIF preview of how the figure looks with protanopia, deuteranopia, tritanopia or grayscale
  --report[=FILE]     print the text report of the analyses (or write it to FILE); with no output image the diagram
                      is only analysed
  --list-themes       print the available themes
  --list-plugins      print the registered diagram plugins
  --list-presets      print the journal presets and where their numbers come from
  -h, --help          show this help
  -v, --version       show the version

examples:
  nimdgm causal.dgm causal.png
  nimdgm --theme=publication_bw --scale=3 sem.dgm sem@3x.png
  nimdgm --svg-text=text pathway.dgm pathway.svg
  nimdgm sem.dgm sem.pdf                     (vector, fonts embedded, text selectable)
  nimdgm --analyze=all --report model.dag model.pdf     (dagitty graph: highlight paths + adjustment set, print report)
  nimdgm --analyze=adjustment --report model.dgm        (analysis only, no image)
  nimdgm --preset=nature-1col --lint sem.dgm sem.pdf    (89 mm wide PDF, checked against Nature's text and line limits)
  nimdgm --width=3.5in --dpi=600 model.dgm model.png    (exactly 2100 px wide, 600 dpi recorded in the file)
  nimdgm --simulate=deuteranopia model.dgm preview.png  (how the figure looks without red-green discrimination)
"""

proc usage() =
  echo "usage: nimdgm [options] input.dgm output.(png|gif|svg|pdf)   (nimdgm --help for details)"
  quit(1)

proc findAsset(rel: string): string =
  for base in [getAppDir() / "..", getAppDir(), getCurrentDir()]:
    if fileExists(base / rel): return base / rel
  getAppDir() / ".." / rel

var font = findAsset("fonts" / "DejaVuSans.ttf")
var emojiFont = findAsset("fonts" / "NotoColorEmoji-Regular.ttf")
var themeName = ""
var colors = 0
var svgText = false
var scale = 2.0
var pos: seq[string]
var analyze: seq[string]
var maxPixels = 0
var reportTo = ""
var wantReport = false
var widthArg, heightArg, marginArg, presetName, simulateArg = ""
var dpiArg = -1.0
var minFontArg, maxFontArg, minLineArg = -1.0
var wantLint, lintStrict, lintFailed = false
var lintTo = ""
proc numArg(name, val: string): float =
  try: result = parseFloat(val)
  except ValueError: quit "nimdgm: --" & name & " needs a number (got '" & val & "')"
  if not (result >= 0): quit "nimdgm: --" & name & " must not be negative"

for kind, key, val in getopt():
  case kind
  of cmdLongOption:
    case key
    of "font": font = val
    of "scale":
      try: scale = parseFloat(val)
      except ValueError: quit "nimdgm: --scale needs a number"
    of "emoji": emojiFont = val
    of "theme": themeName = val
    of "colors":
      try: colors = parseInt(val)
      except ValueError: quit "nimdgm: --colors needs an integer"
    of "svg-text": svgText = (val == "text" or val == "live" or val == "true")
    of "max-pixels":
      try: maxPixels = parseInt(val)
      except ValueError: quit "nimdgm: --max-pixels needs a whole number (got '" & val & "')"
    of "analyze": analyze = val.split(',')
    of "report": wantReport = true; reportTo = val
    of "width": widthArg = val
    of "height": heightArg = val
    of "margin": marginArg = val
    of "dpi": dpiArg = numArg("dpi", val)
    of "preset": presetName = val
    of "simulate": simulateArg = val
    of "lint": wantLint = true; lintTo = val
    of "lint-strict": lintStrict = true; wantLint = true
    of "min-font": minFontArg = numArg("min-font", val)
    of "max-font": maxFontArg = numArg("max-font", val)
    of "min-line": minLineArg = numArg("min-line", val)
    of "list-presets":
      for p in journalPresets: echo p.name, "  ", widthText(p.widthMm), ", ", p.dpi.int, " dpi  -  ", p.source
      quit(0)
    of "list-themes": (for t in themeNames: echo t); quit(0)
    of "list-plugins": (for t in pluginNames(): echo t); quit(0)
    of "help": echo helpText; quit(0)
    of "version": echo "nimdgm ", nimdgmVersion; quit(0)
    else: usage()
  of cmdShortOption:
    case key
    of "h": echo helpText; quit(0)
    of "v": echo "nimdgm ", nimdgmVersion; quit(0)
    else: usage()
  of cmdArgument: pos.add key
  else: usage()
let analysisOnly = wantReport and pos.len == 1 and not wantLint
let lintOnly = wantLint and pos.len == 1
if pos.len != 2 and not analysisOnly and not lintOnly: usage()
let input = if pos[0] == "-": stdin.readAll() else: (if fileExists(pos[0]): readFile(pos[0]) else: quit "nimdgm: cannot read " & pos[0])
proc emitReport(text: string) =
  if reportTo.len > 0: writeFile(reportTo, text)
  else: stdout.write text
# --- size / preset options (explicit options win over the preset)
var lintOpts = defaultLintOptions()
var sizeOpts = defaultOptions()
try:
  if presetName.len > 0:
    let pr = findPreset(presetName)
    if pr.isNone: quit "nimdgm: unknown preset '" & presetName & "' (nimdgm --list-presets)"
    let p = pr.get
    if widthArg.len == 0: widthArg = widthText(p.widthMm)
    if dpiArg < 0: dpiArg = p.dpi
    if minFontArg < 0 and p.minFontPt > 0: minFontArg = p.minFontPt
    if maxFontArg < 0 and p.maxFontPt > 0: maxFontArg = p.maxFontPt
    if minLineArg < 0 and p.minLinePt > 0: minLineArg = p.minLinePt
  if widthArg.len > 0: sizeOpts.widthPx = parseLength(widthArg)
  if heightArg.len > 0:
    if widthArg.len == 0: quit "nimdgm: --height needs --width (or a --preset)"
    sizeOpts.heightPx = parseLength(heightArg)
  if marginArg.len > 0:
    if widthArg.len > 0: sizeOpts.marginPx = parseLength(marginArg)
    else: sizeOpts.margin = numArg("margin", marginArg)
  else: sizeOpts.marginPx = -1.0
  if dpiArg > 0:
    sizeOpts.dpi = dpiArg
    if widthArg.len == 0: scale = dpiArg / 96.0
  elif dpiArg == 0: quit "nimdgm: --dpi must be greater than zero"
  if widthArg.len > 0 and scale != 2.0: stderr.writeLine "nimdgm: --width overrides --scale"
  if simulateArg.len > 0 and not parseVision(simulateArg, sizeOpts.simulate):
    quit "nimdgm: --simulate must be protanopia, deuteranopia, tritanopia or grayscale (got '" & simulateArg & "')"
except ValueError as e:
  quit "nimdgm: " & e.msg
if minFontArg >= 0: lintOpts.minFontPt = minFontArg
if maxFontArg >= 0: lintOpts.maxFontPt = maxFontArg
if minLineArg >= 0: lintOpts.minLinePt = minLineArg

proc runLint(): LintReport =
  var o = sizeOpts
  o.fontPath = font; o.themeName = themeName
  o.emojiFontPath = (if fileExists(emojiFont): emojiFont else: "")
  var (lg, post) = parseToGraph(input)
  lg.addAnalyses(analyze)
  lintGraph(lg, o, lintOpts, post)

proc emitLint(r: LintReport) =
  let text = r.render(pos[0])
  if lintTo.len > 0: writeFile(lintTo, text) else: stdout.write text

if lintOnly:
  try:
    let r = runLint()
    emitLint(r)
    if lintStrict and r.warnings > 0: quit(2)
    quit(0)
  except CatchableError as e:
    quit "nimdgm: " & pos[0] & ": " & e.msg

if analysisOnly:
  try:
    emitReport(analyzeDiagram(input, analyze))
  except CatchableError as e:
    quit "nimdgm: " & pos[0] & ": " & e.msg
  quit(0)
let outLower = pos[1].toLowerAscii
if not (outLower.endsWith(".png") or outLower.endsWith(".gif") or outLower.endsWith(".svg") or outLower.endsWith(".pdf")):
  quit "nimdgm: output file must end in .png, .gif, .svg or .pdf (got '" & pos[1] & "')"
try:
  var (g, post) = parseToGraph(input)
  g.addAnalyses(analyze)
  var o = sizeOpts
  o.fontPath = font; o.scale = scale; o.themeName = themeName; o.colors = colors; o.svgLiveText = svgText; o.maxPixels = maxPixels
  o.emojiFontPath = (if fileExists(emojiFont): emojiFont else: "")
  var lintResult: LintReport
  if wantLint:
    lintResult = runLint()
    lintFailed = lintResult.warnings > 0
  renderGraphToFile(g, pos[1], o, post)
  if wantLint:
    emitLint(lintResult)
  if wantReport and g.analysisReport.len > 0: emitReport(g.analysisReport)
  elif wantReport: stderr.writeLine "nimdgm: --report: this diagram has no analyses (use --analyze=... or an `analyze` line)"
except IOError as e:
  quit "failed: " & e.msg
except CatchableError as e:
  quit "nimdgm: " & pos[0] & ": " & e.msg
echo "wrote ", pos[1]
if lintStrict and wantLint and lintFailed: quit(2)
