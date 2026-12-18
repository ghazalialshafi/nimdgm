# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## IR -> layout -> PureVG scene -> SVG / PNG / GIF. Text measurement fonts are loaded here.
import std/[strutils, math]
import ../engine/gfx except Node
import ../engine/[svg, pdf, png, gif, textmetrics, emoji, color, cvd]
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
    widthPx*: float             ## final figure width incl. margin in CSS px (96 per inch); 0 = natural size (see `computeFit`)
    heightPx*: float            ## with widthPx: the figure is also kept within this height (0 = no limit)
    marginPx*: float            ## with widthPx: margin in final px; < 0 = 2 mm. (Without widthPx, `margin` in layout px applies.)
    dpi*: float                 ## raster resolution: with widthPx the pixel width is widthPx / 96 * dpi (0 = 300); written to PNG pHYs
    simulate*: Vision           ## raster preview through a colour-vision model or grayscale (PNG / GIF only)

  PostLayoutHook* = proc(g: var GraphIR) {.closure.}

  Fit* = object
    margin*: float              ## margin in layout px
    scale*: float               ## layout px -> scene px (raster: device px; vector: 1)
    k*: float                   ## physical scale: final CSS px (1/96 in) per layout px; 1 when the figure is not fitted
    width*, height*: int        ## scene size in px (raster: the image size)
    dpi*: float                 ## resolution to record in the file, 0 = none
    physW*, physH*: float       ## fitted figure size in CSS px (vector) - 0 when not fitted

  Composed* = object
    root*: Pvg_Paint
    width*, height*: int
    background*: Color
    fit*: Fit

const cssPxPerMm* = 96.0 / 25.4

proc computeFit*(b: Rect, opts: RenderOptions, scale: float, vector: bool): Fit =
  ## Decides the size of the output. Without `widthPx` the figure keeps its natural size (`margin` layout px around the content,
  ## scaled by `scale`). With `widthPx` the content is scaled so the finished figure is that wide: the margin is then a physical
  ## length (`marginPx`, default 2 mm), the scale is uniform, and `heightPx` (if set) can only make the figure narrower.
  ##   vector: the scene stays at natural size; the page is `physW` x `physH` CSS px (PDF: ptPerPx, SVG: width/height).
  ##   raster: the image is exactly round(width / 96 * dpi) px wide.
  if opts.widthPx <= 0:
    result.margin = opts.margin; result.scale = scale; result.k = 1.0
    result.width = max(1, int(ceil((b.w + 2 * opts.margin) * scale)))
    result.height = max(1, int(ceil((b.h + 2 * opts.margin) * scale)))
    result.dpi = (if not vector and opts.dpi > 0: opts.dpi else: 0.0)
    return
  let mPhys = if opts.marginPx >= 0: opts.marginPx else: 2.0 * cssPxPerMm
  let bw = max(b.w, 1.0); let bh = max(b.h, 1.0)
  if opts.widthPx <= 2 * mPhys or (opts.heightPx > 0 and opts.heightPx <= 2 * mPhys):
    raise newException(ValueError, "the requested figure size is not larger than its margins; use a larger --width / --height or a smaller --margin")
  var k0 = (opts.widthPx - 2 * mPhys) / bw
  if opts.heightPx > 0: k0 = min(k0, (opts.heightPx - 2 * mPhys) / bh)
  result.margin = mPhys / k0
  let totW = bw + 2 * result.margin
  let totH = bh + 2 * result.margin
  let physW = totW * k0                  # = widthPx unless the height limit made the figure narrower
  let physH = totH * k0
  if vector:
    result.scale = 1.0
    result.width = max(1, int(ceil(totW))); result.height = max(1, int(ceil(totH)))
    result.k = physW / float(result.width)             # the integer scene is a hair larger than the content: keep the page exact
    if opts.heightPx > 0: result.k = min(result.k, opts.heightPx / float(result.height))   # ... and inside the height limit
    result.physW = float(result.width) * result.k; result.physH = float(result.height) * result.k
  else:
    let dpi = if opts.dpi > 0: opts.dpi else: 300.0
    result.width = max(1, int(physW / 96.0 * dpi + 0.5))
    result.scale = float(result.width) / totW
    result.height = max(1, int(ceil(totH * result.scale - 1e-9)))
    result.k = k0
    result.dpi = dpi

proc defaultOptions*(): RenderOptions =
  RenderOptions(fontPath: "fonts/DejaVuSans.ttf", scale: 2.0, margin: 20.0, marginPx: -1.0)

proc resolveTheme*(g: GraphIR, opts: RenderOptions): Theme =
  let name = if opts.themeName.len > 0: opts.themeName else: g.themeName
  result = themeByName(name)
  if g.wrapWidth > 0: result.wrapWidth = g.wrapWidth

proc compose(content: Pvg_Paint, b: Rect, th: Theme, f: Fit): Composed =
  let (w, h, margin, scale) = (f.width, f.height, f.margin, f.scale)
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
  Composed(root: outer, width: w, height: h, background: th.background, fit: f)

proc buildScene*(g: var GraphIR, opts: RenderOptions, scale: float, post: PostLayoutHook, vector = false): Composed =
  ## Engine must be initialised.
  if opts.emojiFontPath.len > 0: discard loadEmojiFont(opts.emojiFontPath)
  if not initTextMetrics(opts.fontPath):
    raise newException(IOError, "cannot load font " & opts.fontPath)
  var th = resolveTheme(g, opts)
  applyAnalyses(g, grayscale = (th.name == "publication_bw"))
  layoutGraph(g, th)
  if not post.isNil: post(g)
  var (scene, bounds) = paintGraph(g, th)
  let legendFirst = scene.kids.len
  if g.legend:
    bounds = paintLegend(scene, g, th, bounds)
    tagNew(scene, legendFirst, "legend")
  compose(scene, bounds, th, computeFit(bounds, opts, scale, vector))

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
  result = RenderedImage(width: c.width, height: c.height, rgba: renderRgba(c.root, c.width, c.height))
  simulateRgba(opts.simulate, result.rgba)

proc noSimulate(opts: RenderOptions, what: string) =
  if opts.simulate != vnNormal:
    raise newException(ValueError, "--simulate is a raster preview (it recolours pixels): write a .png or .gif instead of " & what)

proc mmText(cssPx: float): string =
  ## CSS px -> millimetres with at most 3 decimals and no trailing zeros ("85mm", "62.5mm").
  var t = formatFloat(cssPx / cssPxPerMm, ffDecimal, 3)
  t = t.strip(leading = false, chars = {'0'}).strip(leading = false, chars = {'.'})
  t & "mm"

proc renderGraphToSvg*(g: var GraphIR, opts = defaultOptions(), post: PostLayoutHook = nil): string =
  ## Vector output at scale 1. Text is outlined (exact, font-independent) unless `svgLiveText`.
  noSimulate(opts, ".svg")
  discard pvg_engine_init(0)
  defer: discard pvg_engine_term()
  let c = buildScene(g, opts, 1.0, post, vector = true)
  let b = c.background
  let fitted = opts.widthPx > 0
  toSvg(c.root, c.width, c.height, [b.r, b.g, b.b, b.a], textMode = (if opts.svgLiveText: stText else: stPaths),
        physW = (if fitted: mmText(c.fit.physW) else: ""), physH = (if fitted: mmText(c.fit.physH) else: ""))

proc renderGraphToPdf*(g: var GraphIR, opts = defaultOptions(), post: PostLayoutHook = nil): string =
  ## Vector PDF (one page, fonts embedded and subset, text selectable). The page is the diagram plus margin,
  ## at the same physical size as the SVG (96 px = 1 inch).
  noSimulate(opts, ".pdf")
  discard pvg_engine_init(0)
  defer: discard pvg_engine_term()
  let c = buildScene(g, opts, 1.0, post, vector = true)
  if opts.widthPx > 0: toPdf(c.root, c.width, c.height, title = g.title, ptPerPx = c.fit.k * 0.75)
  else: toPdf(c.root, c.width, c.height, title = g.title)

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
      if data.len > 0 and f.writeBuffer(unsafeAddr data[0], data.len) != data.len: raise newException(IOError, "cannot write " & outputPath),
      dpi = c.fit.dpi)
    let sim = opts.simulate
    renderBands(c.root, c.width, c.height, proc(y0, rows: int, px: ptr UncheckedArray[byte]) =
      simulateRgba(sim, px, rows * c.width)
      ps.addRows(px, rows))
    ps.finish()
    return
  let img = renderGraphToImage(g, opts, post)
  if ext.endsWith(".gif"):
    writeGif(outputPath, img.rgba, img.width, img.height, if opts.colors >= 2: opts.colors else: 256)
  else:
    writePng(outputPath, img.rgba, img.width, img.height, opts.colors, dpi = (if opts.widthPx > 0 or opts.dpi > 0: (if opts.dpi > 0: opts.dpi else: 300.0) else: 0.0))
