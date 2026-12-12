# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
import std/[os, parseopt, strutils]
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
  --report[=FILE]     print the text report of the analyses (or write it to FILE); with no output image the diagram
                      is only analysed
  --list-themes       print the available themes
  --list-plugins      print the registered diagram plugins
  -h, --help          show this help
  -v, --version       show the version

examples:
  nimdgm causal.dgm causal.png
  nimdgm --theme=publication_bw --scale=3 sem.dgm sem@3x.png
  nimdgm --svg-text=text pathway.dgm pathway.svg
  nimdgm sem.dgm sem.pdf                     (vector, fonts embedded, text selectable)
  nimdgm --analyze=all --report model.dag model.pdf     (dagitty graph: highlight paths + adjustment set, print report)
  nimdgm --analyze=adjustment --report model.dgm        (analysis only, no image)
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
let analysisOnly = wantReport and pos.len == 1
if pos.len != 2 and not analysisOnly: usage()
let input = if pos[0] == "-": stdin.readAll() else: (if fileExists(pos[0]): readFile(pos[0]) else: quit "nimdgm: cannot read " & pos[0])
proc emitReport(text: string) =
  if reportTo.len > 0: writeFile(reportTo, text)
  else: stdout.write text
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
  var o = defaultOptions()
  o.fontPath = font; o.scale = scale; o.themeName = themeName; o.colors = colors; o.svgLiveText = svgText; o.maxPixels = maxPixels
  o.emojiFontPath = (if fileExists(emojiFont): emojiFont else: "")
  renderGraphToFile(g, pos[1], o, post)
  if wantReport and g.analysisReport.len > 0: emitReport(g.analysisReport)
  elif wantReport: stderr.writeLine "nimdgm: --report: this diagram has no analyses (use --analyze=... or an `analyze` line)"
except IOError as e:
  quit "failed: " & e.msg
except CatchableError as e:
  quit "nimdgm: " & pos[0] & ": " & e.msg
echo "wrote ", pos[1]
