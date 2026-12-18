# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## nimdgm: a pure-Nim scientific & structured diagramming engine (dagre_nim layout + PureVG rendering).
##
## Text in, picture out:
##   renderDiagramToFile(readFile("model.nim.dgm"), "model.png", "fonts/DejaVuSans.ttf")
## Or build the IR in code with the fluent API (core/builder) and call renderGraphToFile.
import core/[ir, geometry, names, themes, shapes, builder, layout_driver, painter, legend, render, causal, causal_apply, sem, sem_apply, lint, journal]
import diagrams/[plugin, native, mlarch, dagitty, lavaan]
import engine/[color, png, gif, cvd]
export ir, geometry, names, themes, shapes, builder, layout_driver, painter, legend, render, causal, causal_apply, sem, sem_apply, lint, journal, plugin, native, mlarch, dagitty, lavaan, color, png, gif, cvd

const nimdgmVersion* = "0.11.0"

proc parseToGraph*(text: string): tuple[graph: GraphIR, post: PostLayoutHook] =
  ## Picks the matching plugin, parses, and returns the plugin's post-layout hook (nil if none).
  let (g, p) = parseDiagram(text)
  (g, p.postLayout)

proc analyzeDiagram*(text: string, kinds: openArray[string] = []): string =
  ## Runs the causal analyses written in the diagram (`analyze ...`) plus `kinds` (paths, adjustment, instruments,
  ## implications, all) and returns the text report, without rendering anything.
  var (g, _) = parseToGraph(text)
  g.addAnalyses(kinds)
  if g.analyses.len == 0:
    raise newException(ValueError, "nothing to analyze: add an `analyze` line to the diagram or request an analysis")
  g.applyAnalyses()
  g.analysisReport

proc renderDiagramToImage*(text, fontPath: string, scale = 2.0, emojiFontPath = "", themeName = ""): RenderedImage =
  var (g, post) = parseToGraph(text)
  var o = defaultOptions()
  o.fontPath = fontPath; o.scale = scale; o.emojiFontPath = emojiFontPath; o.themeName = themeName
  renderGraphToImage(g, o, post)

proc renderDiagramToSvg*(text, fontPath: string, emojiFontPath = "", themeName = "", svgText = false): string =
  ## Vector output (scale 1). Text is outlined (exact, font-independent) unless svgText=true (live <text>).
  var (g, post) = parseToGraph(text)
  var o = defaultOptions()
  o.fontPath = fontPath; o.emojiFontPath = emojiFontPath; o.themeName = themeName; o.svgLiveText = svgText
  renderGraphToSvg(g, o, post)

proc renderDiagramToPdf*(text, fontPath: string, emojiFontPath = "", themeName = ""): string =
  ## Vector PDF, fonts embedded (subset), text selectable. Returns the file's bytes.
  var (g, post) = parseToGraph(text)
  var o = defaultOptions()
  o.fontPath = fontPath; o.emojiFontPath = emojiFontPath; o.themeName = themeName
  renderGraphToPdf(g, o, post)

proc renderDiagramToFile*(text, outputPath, fontPath: string, scale = 2.0, emojiFontPath = "",
                          themeName = "", colors = 0, svgText = false) =
  ## Format from the extension: .png (DEFLATE; colors=2..256 -> palette PNG), .gif, .svg, .pdf
  var (g, post) = parseToGraph(text)
  var o = defaultOptions()
  o.fontPath = fontPath; o.scale = scale; o.emojiFontPath = emojiFontPath; o.themeName = themeName
  o.colors = colors; o.svgLiveText = svgText
  renderGraphToFile(g, outputPath, o, post)

proc renderDiagramWith*(text, outputPath: string, opts: RenderOptions) =
  ## Like `renderDiagramToFile` but takes the full option set (figure width / height / dpi, margins, colour-vision preview ...).
  var (g, post) = parseToGraph(text)
  renderGraphToFile(g, outputPath, opts, post)

proc lintDiagram*(text: string, opts: RenderOptions, lo = defaultLintOptions(), analyses: openArray[string] = []): LintReport =
  ## Lays the diagram out at the size `opts` asks for (widthPx, heightPx, marginPx) and checks it: text and line sizes in points,
  ## WCAG contrast, overlaps, edges through nodes. Nothing is rasterised.
  var (g, post) = parseToGraph(text)
  g.addAnalyses(analyses)
  lintGraph(g, opts, lo, post)
