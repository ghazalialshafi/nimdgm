# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## IR -> layout -> PureVG scene -> SVG / PNG / GIF. Text measurement fonts are loaded here.
import std/[strutils, math]
import ../engine/gfx except Node
import ../engine/[svg, pdf, png, gif, textmetrics, emoji, color]
from ../engine/purevg import pvg_engine_init, pvg_engine_term
import geometry, ir, themes, layout_driver, painter, legend, causal_apply

type
  RenderedImage* = object
    width*, height*: int
    rgba*: seq[byte]            ## straight RGBA8, row-major

  RenderOptions* = object
    fontPath*: string
    emojiFontPath*: string      ## "" = no colour emoji
    themeName*: string          ## "" = the graph's own theme, else okabe_ito
    scale*: float               ## raster pixel scale (SVG is always scale-free)
    margin*: float
    svgLiveText*: bool          ## SVG: live <text> instead of outlined glyphs
    colors*: int                ## 2..256 palette PNG / GIF colour count, 0 = truecolour PNG
    maxPixels*: int             ## raster guard: 0 = automatic (truecolour PNG 600 MP, in-memory / GIF / palette 150 MP), -1 = none

  PostLayoutHook* = proc(g: var GraphIR) {.closure.}

  Composed* = object
    root*: Pvg_Paint
    width*, height*: int
    background*: Color

proc defaultOptions*(): RenderOptions =
  RenderOptions(fontPath: "fonts/DejaVuSans.ttf", scale: 2.0, margin: 20.0)

proc resolveTheme*(g: GraphIR, opts: RenderOptions): Theme =
  let name = if opts.themeName.len > 0: opts.themeName else: g.themeName
  result = themeByName(name)
  if g.wrapWidth > 0: result.wrapWidth = g.wrapWidth

proc compose(content: Pvg_Paint, b: Rect, th: Theme, margin, scale: float): Composed =
  let w = max(1, int(ceil((b.w + 2 * margin) * scale)))
  let h = max(1, int(ceil((b.h + 2 * margin) * scale)))
  let outer = pvg_scene_new()
  let bg = pvg_shape_new()
  discard pvg_shape_append_rect(bg, 0, 0, cfloat(w), cfloat(h), 0, 0, true)
  discard pvg_shape_set_fill_color(bg, th.background.r, th.background.g, th.background.b, th.background.a)
  discard pvg_scene_add(outer, bg)
  discard pvg_paint_translate(content, cfloat(margin - b.x), cfloat(margin - b.y))
  let scaled = pvg_scene_new()
  discard pvg_scene_add(scaled, content)
  if scale != 1.0: discard pvg_paint_scale(scaled, cfloat(scale))
  discard pvg_scene_add(outer, scaled)
  Composed(root: outer, width: w, height: h, background: th.background)

proc buildScene*(g: var GraphIR, opts: RenderOptions, scale: float, post: PostLayoutHook): Composed =
  ## Engine must be initialised.
  if opts.emojiFontPath.len > 0: discard loadEmojiFont(opts.emojiFontPath)
  if not initTextMetrics(opts.fontPath):
    raise newException(IOError, "cannot load font " & opts.fontPath)
  var th = resolveTheme(g, opts)
  applyAnalyses(g, grayscale = (th.name == "publication_bw"))
  layoutGraph(g, th)
  if not post.isNil: post(g)
  var (scene, bounds) = paintGraph(g, th)
  if g.legend: bounds = paintLegend(scene, g, th, bounds)
  compose(scene, bounds, th, opts.margin, scale)

const
  autoMaxStreamingPx = 600_000_000
  autoMaxInMemoryPx = 150_000_000

proc checkPixels(width, height: int, limit: int, what: string) =
  ## A clear error instead of the operating system killing the process.
  let px = width.float * height.float
  if limit >= 0 and px > float(limit):
    raise newException(ValueError,
      "the " & what & " would be " & $width & " x " & $height & " px (" & $(int(px / 1e6)) & " megapixels), above the limit of " &
      $(limit div 1_000_000) & " MP. Use a vector format (.svg / .pdf, resolution independent and a fraction of the size), lower --scale, " &
      "or raise the limit with --max-pixels=N (--max-pixels=-1 removes it).")

proc renderGraphToImage*(g: var GraphIR, opts = defaultOptions(), post: PostLayoutHook = nil): RenderedImage =
  discard pvg_engine_init(0)
  defer: discard pvg_engine_term()
  let c = buildScene(g, opts, opts.scale, post)
  checkPixels(c.width, c.height, (if opts.maxPixels == 0: autoMaxInMemoryPx else: opts.maxPixels), "image")
  RenderedImage(width: c.width, height: c.height, rgba: renderRgba(c.root, c.width, c.height))

proc renderGraphToSvg*(g: var GraphIR, opts = defaultOptions(), post: PostLayoutHook = nil): string =
  ## Vector output at scale 1. Text is outlined (exact, font-independent) unless `svgLiveText`.
  discard pvg_engine_init(0)
  defer: discard pvg_engine_term()
  let c = buildScene(g, opts, 1.0, post)
  let b = c.background
  toSvg(c.root, c.width, c.height, [b.r, b.g, b.b, b.a], textMode = (if opts.svgLiveText: stText else: stPaths))

proc renderGraphToPdf*(g: var GraphIR, opts = defaultOptions(), post: PostLayoutHook = nil): string =
  ## Vector PDF (one page, fonts embedded and subset, text selectable). The page is the diagram plus margin,
  ## at the same physical size as the SVG (96 px = 1 inch).
  discard pvg_engine_init(0)
  defer: discard pvg_engine_term()
  let c = buildScene(g, opts, 1.0, post)
  toPdf(c.root, c.width, c.height, title = g.title)

proc renderGraphToFile*(g: var GraphIR, outputPath: string, opts = defaultOptions(), post: PostLayoutHook = nil) =
  ## Format from the extension: .pdf, .svg, .gif, .png
  let ext = outputPath.toLowerAscii
  if ext.endsWith(".pdf"):
    writeFile(outputPath, renderGraphToPdf(g, opts, post))
    return
  if ext.endsWith(".svg"):
    writeFile(outputPath, renderGraphToSvg(g, opts, post))
    return
  if ext.endsWith(".png") and opts.colors < 2:
    # truecolour PNG streams: the image is rasterised and compressed in bands, so memory does not depend on its size
    discard pvg_engine_init(0)
    defer: discard pvg_engine_term()
    let c = buildScene(g, opts, opts.scale, post)
    checkPixels(c.width, c.height, (if opts.maxPixels == 0: autoMaxStreamingPx else: opts.maxPixels), "PNG")
    var f = open(outputPath, fmWrite)
    defer: f.close()
    var ps = initPngStream(c.width, c.height, proc(data: seq[byte]) =
      if data.len > 0 and f.writeBuffer(unsafeAddr data[0], data.len) != data.len: raise newException(IOError, "cannot write " & outputPath))
    renderBands(c.root, c.width, c.height, proc(y0, rows: int, px: ptr UncheckedArray[byte]) = ps.addRows(px, rows))
    ps.finish()
    return
  let img = renderGraphToImage(g, opts, post)
  if ext.endsWith(".gif"):
    writeGif(outputPath, img.rgba, img.width, img.height, if opts.colors >= 2: opts.colors else: 256)
  else:
    writePng(outputPath, img.rgba, img.width, img.height, opts.colors)
