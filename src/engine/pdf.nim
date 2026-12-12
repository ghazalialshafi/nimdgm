# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Serialises a gfx scene graph to PDF (vector output, fonts embedded).
##
## * One drawing pass, same scene as SVG/PNG, so layout is identical by construction.
## * Text is REAL text: every used TrueType face is subset (ttfsubset) and embedded as a Type0 / CIDFontType2
##   font with Identity-H encoding and a ToUnicode map, so it is selectable and searchable. Glyph positions
##   (kerning, alignment) are taken from PureVG's own layout (`placeGlyphs`) and written with TJ adjustments.
## * Paths keep their curves; strokes keep width / caps / joins / dashes; alpha uses ExtGState.
## * Linear and radial gradients (colour emoji) are axial/radial shadings; gradients with translucent stops
##   use a luminosity soft mask.
## * Colour emoji pictures become one Form XObject per distinct emoji, re-used at each placement.
## * Output is deterministic (no dates, no random ids): the same scene always yields the same bytes.
## * Page units are PDF points; `ptPerPx` maps scene pixels to points (0.75 = the same physical size as the SVG).
import std/[strutils, strformat, tables, math, algorithm, unicode]
import gfx, deflate, ttfsubset
import purevg as real
import purevg/[svgload, core, ttf]

const
  defaultPtPerPx* = 72.0 / 96.0
  bigBox = "[-100000 -100000 100000 100000]"

type
  GradStop = object
    off: float
    c: array[4, float]              ## r g b a, 0..1
  GradDef = object
    radial: bool
    co: array[6, float]             ## linear: x1 y1 x2 y2; radial: cx0 cy0 r0 cx1 cy1 r1
    m: Mat                          ## gradient space -> local space
    stops: seq[GradStop]
  Paint = object
    kind: int                       ## 0 none, 1 solid, 2 gradient
    c: array[4, float]
    g: GradDef
  StrokeSty = object
    w: float
    cap, join: int
    miter: float
    dash: seq[float]
  Content = object
    s: string
    xo: seq[(string, int)]          ## form XObjects this content stream uses directly
  FontUse = ref object
    res, baseName: string
    type0: int                       ## object id of the Type0 font
    face: ttf.Font
    codeOf: Table[int, int]         ## original gid -> a code point that maps to it
    sub: Subset

  Ctx = object
    objs: seq[string]
    fonts: OrderedTable[string, FontUse]
    places: Table[int, real.TextPlace]
    gsRes, patRes, shRes: seq[(string, string)]
    gsIdx, patIdx: Table[string, string]
    shIdx: Table[string, (string, int)]
    nGs, nPat, nSh, nXo: int
    picForm: Table[string, (string, int)]
    picCache: Table[string, Picture]
    fontDict, gsDict, patDict, shDict: int      ## reserved object ids of the resource category dictionaries
    base0: Mat

var cx: Ctx

# ---------------------------------------------------------------- numbers and strings
proc trimNum(s: string): string =
  result = s
  if '.' in result:
    result = result.strip(leading = false, chars = {'0'}).strip(leading = false, chars = {'.'})
  if result == "" or result == "-0": result = "0"

proc n3(v: float): string = trimNum(formatFloat(v, ffDecimal, 3))
proc n6(v: float): string = trimNum(formatFloat(v, ffDecimal, 6))
proc cn(v: float): string = trimNum(formatFloat(clamp(v, 0.0, 1.0), ffDecimal, 4))

proc matStr(m: Mat): string = &"{n6(m.a)} {n6(m.b)} {n6(m.c)} {n6(m.d)} {n6(m.e)} {n6(m.f)}"

proc pdfStr(s: string): string =
  var plain = true
  for ch in s:
    if ord(ch) < 32 or ord(ch) > 126: plain = false
  if plain:
    result = "("
    for ch in s:
      if ch in {'(', ')', '\\'}: result.add '\\'
      result.add ch
    result.add ")"
  else:
    result = "<FEFF"
    for r in s.runes:
      let c = int(r)
      if c < 0x10000: result.add toHex(c, 4)
      else:
        let v = c - 0x10000
        result.add toHex(0xD800 + (v shr 10), 4) & toHex(0xDC00 + (v and 0x3FF), 4)
    result.add ">"

proc toBytes(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  if s.len > 0: copyMem(addr result[0], unsafeAddr s[0], s.len)

proc fromBytes(b: seq[byte]): string =
  result = newString(b.len)
  if b.len > 0: copyMem(addr result[0], unsafeAddr b[0], b.len)

# ---------------------------------------------------------------- objects
proc reserve(): int =
  cx.objs.add ""
  cx.objs.len

proc newObj(body: string): int =
  cx.objs.add body
  cx.objs.len

proc setObj(id: int, body: string) = cx.objs[id - 1] = body

proc streamBody(dict, data: string, compress = true): string =
  var d = data
  var extra = ""
  if compress and data.len > 64:
    let z = fromBytes(zlibCompress(toBytes(data)))
    if z.len < data.len: d = z; extra = " /Filter /FlateDecode"
  "<< " & dict & extra & " /Length " & $d.len & " >>\nstream\n" & d & "\nendstream"

proc ref0(id: int): string = &"{id} 0 R"

proc formRes(): string =
  &"<< /Font {ref0(cx.fontDict)} /ExtGState {ref0(cx.gsDict)} /Pattern {ref0(cx.patDict)} /Shading {ref0(cx.shDict)} >>"

# ---------------------------------------------------------------- geometry helpers
proc ownM(n: Node): Mat =
  result = Ident
  if n.hasT: result = result * translateM(n.tx, n.ty)
  if n.rot != 0: result = result * rotateM(n.rot)
  if n.hasS: result = result * scaleM(n.sc)

proc hasOwn(n: Node): bool = n.hasT or n.hasS or n.rot != 0

proc pathOps(segs: openArray[Seg], o: var string) =
  var px, py = 0.0
  for s in segs:
    case s.op
    of 'M': o.add &"{n3(s.v[0])} {n3(s.v[1])} m\n"; px = s.v[0]; py = s.v[1]
    of 'L': o.add &"{n3(s.v[0])} {n3(s.v[1])} l\n"; px = s.v[0]; py = s.v[1]
    of 'Q':
      let c1x = px + 2.0 / 3.0 * (s.v[0] - px); let c1y = py + 2.0 / 3.0 * (s.v[1] - py)
      let c2x = s.v[2] + 2.0 / 3.0 * (s.v[0] - s.v[2]); let c2y = s.v[3] + 2.0 / 3.0 * (s.v[1] - s.v[3])
      o.add &"{n3(c1x)} {n3(c1y)} {n3(c2x)} {n3(c2y)} {n3(s.v[2])} {n3(s.v[3])} c\n"
      px = s.v[2]; py = s.v[3]
    of 'C':
      o.add &"{n3(s.v[0])} {n3(s.v[1])} {n3(s.v[2])} {n3(s.v[3])} {n3(s.v[4])} {n3(s.v[5])} c\n"
      px = s.v[4]; py = s.v[5]
    else: o.add "h\n"

proc segBounds(segs: openArray[Seg], pad: float): array[4, float] =
  var x0, y0 = 1e30
  var x1, y1 = -1e30
  for s in segs:
    for k in 0 ..< npts(s.op):
      x0 = min(x0, s.v[2 * k]); x1 = max(x1, s.v[2 * k])
      y0 = min(y0, s.v[2 * k + 1]); y1 = max(y1, s.v[2 * k + 1])
  if x0 > x1: return [0.0, 0.0, 1.0, 1.0]
  [x0 - pad, y0 - pad, x1 + pad, y1 + pad]

# ---------------------------------------------------------------- resources: ExtGState, shadings, patterns
proc gsAlpha(a: float): string =
  let key = cn(a)
  if key in cx.gsIdx: return cx.gsIdx[key]
  inc cx.nGs
  let name = &"G{cx.nGs}"
  cx.gsRes.add (name, &"<< /Type /ExtGState /ca {key} /CA {key} >>")
  cx.gsIdx[key] = name
  name

proc hasAlpha(g: GradDef): bool =
  for s in g.stops:
    if s.c[3] < 0.999: return true

proc colFn(stops: seq[GradStop], alpha: bool): string =
  ## PDF function over t in [0,1]: piecewise-linear colour (or alpha) ramp, hard stops preserved.
  type Pt = tuple[off: float, col: string]
  proc colOf(s: GradStop): string =
    if alpha: cn(s.c[3]) else: cn(s.c[0]) & " " & cn(s.c[1]) & " " & cn(s.c[2])
  var pts: seq[Pt]
  var last = 0.0
  for s in stops:
    last = max(last, clamp(s.off, 0.0, 1.0))
    pts.add (last, colOf(s))
  if pts.len == 0: return "<< /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [0 0 0] /N 1 >>"
  var segs: seq[(float, float, string, string)]
  if pts[0].off > 0: segs.add (0.0, pts[0].off, pts[0].col, pts[0].col)
  for i in 0 ..< pts.high:
    if pts[i + 1].off > pts[i].off: segs.add (pts[i].off, pts[i + 1].off, pts[i].col, pts[i + 1].col)
  if pts[^1].off < 1: segs.add (pts[^1].off, 1.0, pts[^1].col, pts[^1].col)
  proc f2(c0, c1: string): string = &"<< /FunctionType 2 /Domain [0 1] /C0 [{c0}] /C1 [{c1}] /N 1 >>"
  if segs.len == 0: return f2(pts[0].col, pts[0].col)
  if segs.len == 1: return f2(segs[0][2], segs[0][3])
  var fns, bounds, enc: string
  for i, sg in segs:
    fns.add f2(sg[2], sg[3]) & " "
    enc.add "0 1 "
    if i < segs.high: bounds.add n6(sg[1]) & " "
  &"<< /FunctionType 3 /Domain [0 1] /Functions [{fns}] /Bounds [{bounds}] /Encode [{enc}] >>"

proc gradKey(g: GradDef): string =
  result = (if g.radial: "R" else: "L")
  for v in g.co: result.add n6(v) & ","
  result.add "|" & matStr(g.m)
  for s in g.stops: result.add &"|{n6(s.off)}:{cn(s.c[0])},{cn(s.c[1])},{cn(s.c[2])},{cn(s.c[3])}"

proc shadingFor(g: GradDef, alphaOnly: bool): (string, int) =
  ## returns (resource name, object id)
  let key = gradKey(g) & (if alphaOnly: "#a" else: "#c")
  if key in cx.shIdx: return cx.shIdx[key]
  let fn = colFn(g.stops, alphaOnly)
  let cs = if alphaOnly: "/DeviceGray" else: "/DeviceRGB"
  let co = if g.radial: &"[{n6(g.co[0])} {n6(g.co[1])} {n6(g.co[2])} {n6(g.co[3])} {n6(g.co[4])} {n6(g.co[5])}]"
           else: &"[{n6(g.co[0])} {n6(g.co[1])} {n6(g.co[2])} {n6(g.co[3])}]"
  let id = newObj(&"<< /ShadingType {(if g.radial: 3 else: 2)} /ColorSpace {cs} /Coords {co} /Function {fn} /Extend [true true] >>")
  inc cx.nSh
  let name = &"S{cx.nSh}"
  cx.shRes.add (name, ref0(id))
  cx.shIdx[key] = (name, id)
  (name, id)

proc patternFor(g: GradDef, abs: Mat): string =
  let key = gradKey(g) & "@" & matStr(abs)
  if key in cx.patIdx: return cx.patIdx[key]
  let (_, shId) = shadingFor(g, false)
  let id = newObj(&"<< /PatternType 2 /Shading {ref0(shId)} /Matrix [{matStr(abs)}] >>")
  inc cx.nPat
  let name = &"P{cx.nPat}"
  cx.patRes.add (name, ref0(id))
  cx.patIdx[key] = name
  name

proc maskGs(g: GradDef, bbox: array[4, float], alphaMul: float): string =
  ## ExtGState whose soft mask is the gradient's alpha ramp, in the coordinate space of the shape.
  let (_, shId) = shadingFor(g, true)
  let content = &"q {matStr(g.m)} cm /Sh0 sh Q\n"
  let form = newObj(streamBody(
    &"/Type /XObject /Subtype /Form /BBox [{n3(bbox[0])} {n3(bbox[1])} {n3(bbox[2])} {n3(bbox[3])}] " &
    &"/Group << /S /Transparency /CS /DeviceGray >> /Resources << /Shading << /Sh0 {ref0(shId)} >> >>", content))
  let sm = newObj(&"<< /Type /Mask /S /Luminosity /G {ref0(form)} >>")
  inc cx.nGs
  let name = &"G{cx.nGs}"
  let a = cn(alphaMul)
  cx.gsRes.add (name, &"<< /Type /ExtGState /SMask {ref0(sm)} /ca {a} /CA {a} >>")
  name

# ---------------------------------------------------------------- painting
proc setupPaint(p: Paint, isFill: bool, alphaMul: float, bbox: array[4, float], ctm, base: Mat): string =
  case p.kind
  of 1:
    let a = p.c[3] * alphaMul
    if a < 0.9995: result.add &"/{gsAlpha(a)} gs\n"
    result.add &"{cn(p.c[0])} {cn(p.c[1])} {cn(p.c[2])} {(if isFill: \"rg\" else: \"RG\")}\n"
  of 2:
    if hasAlpha(p.g): result.add &"/{maskGs(p.g, bbox, alphaMul)} gs\n"
    elif alphaMul < 0.9995: result.add &"/{gsAlpha(alphaMul)} gs\n"
    let pat = patternFor(p.g, base * ctm * p.g.m)
    result.add &"/Pattern {(if isFill: \"cs\" else: \"CS\")} /{pat} {(if isFill: \"scn\" else: \"SCN\")}\n"
  else: discard

proc strokeOps(s: StrokeSty): string =
  result = &"{n3(s.w)} w {s.cap} J {s.join} j {n3(max(1.0, s.miter))} M "
  if s.dash.len > 0:
    var d: seq[string]
    for v in s.dash: d.add n3(v)
    result.add &"[{d.join(\" \")}] 0 d\n"
  else: result.add "[] 0 d\n"

proc paintPath(o: var string, segs: openArray[Seg], fill, stroke: Paint, sty: StrokeSty, evenOdd: bool,
               alphaMul: float, ctm, base: Mat) =
  if segs.len == 0: return
  var path = ""
  pathOps(segs, path)
  let strokeOn = stroke.kind != 0 and sty.w > 0
  let bbox = segBounds(segs, (if strokeOn: sty.w * max(1.0, sty.miter) else: 0.0))
  let opaque = proc(p: Paint): bool = p.kind == 1 and p.c[3] * alphaMul >= 0.9995
  if fill.kind != 0 and strokeOn and opaque(fill) and opaque(stroke):
    o.add "q\n" & strokeOps(sty) & setupPaint(fill, true, alphaMul, bbox, ctm, base) &
          setupPaint(stroke, false, alphaMul, bbox, ctm, base) & path & (if evenOdd: "B*" else: "B") & "\nQ\n"
    return
  if fill.kind != 0:
    o.add "q\n" & setupPaint(fill, true, alphaMul, bbox, ctm, base) & path & (if evenOdd: "f*" else: "f") & "\nQ\n"
  if strokeOn:
    o.add "q\n" & strokeOps(sty) & setupPaint(stroke, false, alphaMul, bbox, ctm, base) & path & "S\nQ\n"

proc solid(r, g, b, a: float): Paint = Paint(kind: 1, c: [r, g, b, a])

proc gradFromPvg(g: real.Pvg_Gradient): GradDef =
  result = GradDef(co: [g.x1, g.y1, g.x2, g.y2, 0, 0], m: Ident)
  for s in g.stops:
    result.stops.add GradStop(off: s.offset, c: [s.r.float / 255, s.g.float / 255, s.b.float / 255, s.a.float / 255])

proc picPaint(pp: PicPaint): Paint =
  case pp.kind
  of 1: solid(pp.rgba[0], pp.rgba[1], pp.rgba[2], pp.rgba[3])
  of 2, 3:
    var g = GradDef(radial: pp.kind == 3, m: inverse(Mat(a: pp.xf[0], b: pp.xf[1], c: pp.xf[2], d: pp.xf[3], e: pp.xf[4], f: pp.xf[5])))
    g.co = if g.radial: [0.0, 0, 0, 0, 0, 1] else: [0.0, 0, 0, 1, 0, 0]
    for (off, c) in pp.stops: g.stops.add GradStop(off: off, c: c)
    Paint(kind: 2, g: g)
  else: Paint()

# ---------------------------------------------------------------- text
proc placeNode(n: Node): real.TextPlace =
  let tp = real.pvg_text_new()
  discard real.pvg_text_set_font(tp, n.font.cstring)
  discard real.pvg_text_set_size(tp, cfloat(n.size))
  discard real.pvg_text_set_text(tp, n.text.cstring)
  discard real.pvg_text_align(tp, cfloat(n.ax), cfloat(n.ay))
  real.placeGlyphs(tp)

proc sanitizeName(s: string): string =
  for ch in s:
    if ch in {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '-'}: result.add ch
  if result.len == 0: result = "Font"

proc collect(n: Node) =
  case n.kind
  of nkScene:
    for k in n.kids: collect(k)
  of nkText:
    if n.text.strip().len == 0: return
    let face = real.fontByName(n.font)
    if face == nil: return
    let pl = placeNode(n)
    if pl.glyphs.len == 0: return
    cx.places[cast[int](n)] = pl
    if n.font notin cx.fonts:
      cx.fonts[n.font] = FontUse(baseName: sanitizeName(n.font), face: face)
    let fu = cx.fonts[n.font]
    for g in pl.glyphs:
      let gid = face.glyph(g.code).gid
      if gid notin fu.codeOf: fu.codeOf[gid] = g.code
  else: discard

proc hex4(v: int): string = toHex(v and 0xFFFF, 4)

proc embedFonts() =
  var idx = 0
  for name, fu in cx.fonts:
    inc idx
    fu.res = &"F{idx}"
    var gids: seq[int]
    for g in fu.codeOf.keys: gids.add g
    fu.sub = subsetTtf(fu.face.rawData, gids)
    # deterministic subset tag from the glyph set
    var h = 5381'u32
    for ch in name: h = h * 33'u32 + uint32(ord(ch))
    for g in gids: h = h * 33'u32 + uint32(g)
    var tag = ""
    for _ in 0 ..< 6:
      tag.add char(ord('A') + int(h mod 26'u32)); h = h div 26'u32 + 7'u32 * uint32(tag.len)
    let psName = tag & "+" & fu.baseName
    let upem = float(fu.sub.unitsPerEm)
    proc sc(v: int): int = int(round(float(v) * 1000.0 / upem))
    let ff = newObj(streamBody(&"/Length1 {fu.sub.data.len}", fu.sub.data))
    let bb = fu.sub.bbox
    let fd = newObj(&"<< /Type /FontDescriptor /FontName /{psName} /Flags 4 /FontBBox [{sc(bb[0])} {sc(bb[1])} {sc(bb[2])} {sc(bb[3])}] " &
                    &"/ItalicAngle {n3(fu.sub.italicAngle)} /Ascent {sc(fu.sub.ascent)} /Descent {sc(fu.sub.descent)} " &
                    &"/CapHeight {sc(fu.sub.capHeight)} /StemV 80 /FontFile2 {ref0(ff)} >>")
    var w = ""
    for a in fu.sub.advances: w.add n6(float(a) * 1000.0 / upem) & " "
    let cid = newObj(&"<< /Type /Font /Subtype /CIDFontType2 /BaseFont /{psName} " &
                     "/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> " &
                     &"/FontDescriptor {ref0(fd)} /CIDToGIDMap /Identity /DW 1000 /W [0 [{w}]] >>")
    # ToUnicode: subset gid -> code point
    var pairs: seq[(int, int)]
    for old, code in fu.codeOf: pairs.add (fu.sub.newGid[old], code)
    pairs.sort(proc(a, b: (int, int)): int = cmp(a[0], b[0]))
    var cm = "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n" &
             "/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n"
    var i = 0
    while i < pairs.len:
      let cnt = min(100, pairs.len - i)
      cm.add &"{cnt} beginbfchar\n"
      for j in i ..< i + cnt:
        let c = pairs[j][1]
        let u = if c < 0x10000: hex4(c) else: hex4(0xD800 + ((c - 0x10000) shr 10)) & hex4(0xDC00 + ((c - 0x10000) and 0x3FF))
        cm.add &"<{hex4(pairs[j][0])}> <{u}>\n"
      cm.add "endbfchar\n"
      i += cnt
    cm.add "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
    let tu = newObj(streamBody("", cm))
    let t0 = newObj(&"<< /Type /Font /Subtype /Type0 /BaseFont /{psName} /Encoding /Identity-H /DescendantFonts [{ref0(cid)}] /ToUnicode {ref0(tu)} >>")
    fu.type0 = t0
    fu.baseName = psName

# ---------------------------------------------------------------- scene
proc emit(n: Node, ct: var Content, ctm, base: Mat)

proc emitText(n: Node, ct: var Content) =
  if cast[int](n) notin cx.places: return
  let pl = cx.places[cast[int](n)]
  let fu = cx.fonts[n.font]
  let upem = float(fu.sub.unitsPerEm)
  let em = pl.scale * upem
  let alpha = float(n.opacity) / 255.0
  var o = "q\n"
  if alpha < 0.9995: o.add &"/{gsAlpha(alpha)} gs\n"
  o.add &"{cn(n.color[0].float / 255)} {cn(n.color[1].float / 255)} {cn(n.color[2].float / 255)} rg\n"
  o.add &"BT\n/{fu.res} {n6(em)} Tf\n"
  var i = 0
  while i < pl.glyphs.len:
    let ln = pl.glyphs[i].line
    let x0 = pl.glyphs[i].x
    let y0 = pl.glyphs[i].y
    var arr, run = ""
    var prevEnd = 0.0
    var first = true
    while i < pl.glyphs.len and pl.glyphs[i].line == ln:
      let g = pl.glyphs[i]
      let gl = fu.face.glyph(g.code)
      if not first:
        let adj = -(g.x - prevEnd) * 1000.0 / upem
        if abs(adj) >= 0.0005:
          if run.len > 0: arr.add "<" & run & ">"; run = ""
          arr.add n3(adj)
      run.add hex4(fu.sub.newGid[gl.gid])
      prevEnd = g.x + gl.advance
      first = false
      inc i
    if run.len > 0: arr.add "<" & run & ">"
    o.add &"1 0 0 -1 {n3(x0 * pl.scale)} {n3(y0 * pl.scale + pl.ascentPx)} Tm\n[{arr}] TJ\n"
  o.add "ET\nQ\n"
  ct.s.add o

proc pictureForm(svg: string, op: int): (string, int, Picture) =
  ## One Form XObject per distinct (emoji, opacity); coordinates are the picture's own.
  let key = svg & "#" & $op
  if svg notin cx.picCache:
    var pic: Picture
    try: pic = loadSvg(svg) except CatchableError: pic = nil
    cx.picCache[svg] = pic
  let pic = cx.picCache[svg]
  if pic == nil or pic.shapes.len == 0: return ("", 0, nil)
  if key in cx.picForm:
    let (nm, id) = cx.picForm[key]
    return (nm, id, pic)
  var body = ""
  let a = float(op) / 255.0
  for sh in pic.shapes:
    if sh.segs.len == 0: continue
    var fp = picPaint(sh.fill)
    var sp = picPaint(sh.stroke)
    let am = sh.opacity * a
    let sty = StrokeSty(w: sh.sw, cap: sh.cap, join: sh.join, miter: sh.miter, dash: sh.dash)
    paintPath(body, sh.segs, fp, sp, sty, sh.evenOdd, am, Ident, Ident)
  inc cx.nXo
  let nm = &"X{cx.nXo}"
  let id = newObj(streamBody(
    &"/Type /XObject /Subtype /Form /BBox [{n3(-pic.w)} {n3(-pic.h)} {n3(2 * pic.w)} {n3(2 * pic.h)}] " &
    &"/Group << /S /Transparency >> /Resources {formRes()}", body))
  cx.picForm[key] = (nm, id)
  (nm, id, pic)

proc emitPicture(n: Node, ct: var Content) =
  if n.svg.len == 0: return
  let (nm, id, pic) = pictureForm(n.svg, n.opacity)
  if id == 0: return
  let pw = if n.pw > 0: n.pw else: pic.w
  let ph = if n.ph > 0: n.ph else: pic.h
  let ps = min(pw / pic.w, ph / pic.h)
  let m = ownM(n) * translateM((pw - pic.w * ps) / 2, (ph - pic.h * ps) / 2) * scaleM(ps)
  ct.s.add &"q {matStr(m)} cm /{nm} Do Q\n"
  var seen = false
  for (a, _) in ct.xo:
    if a == nm: seen = true
  if not seen: ct.xo.add (nm, id)

proc emit(n: Node, ct: var Content, ctm, base: Mat) =
  case n.kind
  of nkScene:
    if n.opacity == 0: return
    let m = ownM(n)
    if n.opacity != 255:
      var sub = Content()
      for k in n.kids: emit(k, sub, Ident, base * ctm * m)
      inc cx.nXo
      let nm = &"X{cx.nXo}"
      var xo = ""
      for (a, b) in sub.xo: xo.add &"/{a} {ref0(b)} "
      let id = newObj(streamBody(
        &"/Type /XObject /Subtype /Form /BBox {bigBox} /Group << /S /Transparency >> " &
        &"/Resources << /Font {ref0(cx.fontDict)} /ExtGState {ref0(cx.gsDict)} /Pattern {ref0(cx.patDict)} /Shading {ref0(cx.shDict)} /XObject << {xo} >> >>",
        sub.s))
      ct.s.add &"q {matStr(m)} cm /{gsAlpha(float(n.opacity) / 255.0)} gs /{nm} Do Q\n"
      ct.xo.add (nm, id)
    else:
      let own = hasOwn(n)
      if own: ct.s.add &"q {matStr(m)} cm\n"
      for k in n.kids: emit(k, ct, ctm * m, base)
      if own: ct.s.add "Q\n"
  of nkShape:
    if n.cmds.len == 0: return
    var segs: seq[Seg]
    for c in n.cmds: segs.add Seg(op: c.op, v: c.v)
    var fp, sp: Paint
    if n.fillGrad != nil: fp = Paint(kind: 2, g: gradFromPvg(n.fillGrad))
    elif n.hasFill and n.fill[3] > 0:
      fp = solid(n.fill[0].float / 255, n.fill[1].float / 255, n.fill[2].float / 255, n.fill[3].float / 255)
    if n.hasStroke and n.sw > 0:
      if n.strokeGrad != nil: sp = Paint(kind: 2, g: gradFromPvg(n.strokeGrad))
      elif n.stroke[3] > 0:
        sp = solid(n.stroke[0].float / 255, n.stroke[1].float / 255, n.stroke[2].float / 255, n.stroke[3].float / 255)
    if fp.kind == 0 and sp.kind == 0: return
    let m = ownM(n)
    let own = hasOwn(n)
    if own: ct.s.add &"q {matStr(m)} cm\n"
    let sty = StrokeSty(w: n.sw, cap: ord(n.cap), join: ord(n.join), miter: 4.0, dash: n.dash)
    paintPath(ct.s, segs, fp, sp, sty, false, float(n.opacity) / 255.0, ctm * m, base)
    if own: ct.s.add "Q\n"
  of nkText:
    if hasOwn(n):
      ct.s.add &"q {matStr(ownM(n))} cm\n"
      emitText(n, ct)
      ct.s.add "Q\n"
    else: emitText(n, ct)
  of nkPicture:
    emitPicture(n, ct)

# ---------------------------------------------------------------- document
proc fnv(s: string, basis: uint64): uint64 =
  result = basis
  for ch in s:
    result = (result xor uint64(ord(ch))) * 1099511628211'u64

proc toPdf*(root: Node, w, h: int, title = "", ptPerPx = defaultPtPerPx): string =
  ## Scene (pixels, y down) -> single-page PDF of w*ptPerPx by h*ptPerPx points.
  cx = Ctx()
  cx.fontDict = reserve(); cx.gsDict = reserve(); cx.patDict = reserve(); cx.shDict = reserve()
  cx.base0 = Mat(a: ptPerPx, d: -ptPerPx, f: float(h) * ptPerPx)
  collect(root)
  embedFonts()
  var page = Content()
  emit(root, page, Ident, cx.base0)
  # resource category dictionaries
  var fd = "<< "
  for _, fu in cx.fonts: fd.add &"/{fu.res} {ref0(fu.type0)} "
  setObj(cx.fontDict, fd & ">>")
  var gd = "<< "
  for (a, b) in cx.gsRes: gd.add &"/{a} {b} "
  setObj(cx.gsDict, gd & ">>")
  var pd = "<< "
  for (a, b) in cx.patRes: pd.add &"/{a} {b} "
  setObj(cx.patDict, pd & ">>")
  var sd = "<< "
  for (a, b) in cx.shRes: sd.add &"/{a} {b} "
  setObj(cx.shDict, sd & ">>")
  var xo = ""
  for (a, b) in page.xo: xo.add &"/{a} {ref0(b)} "
  let content = newObj(streamBody("", &"q {matStr(cx.base0)} cm\n" & page.s & "Q\n"))
  let pages = reserve()
  let pageW = n3(float(w) * ptPerPx)
  let pageH = n3(float(h) * ptPerPx)
  let pg = newObj(&"<< /Type /Page /Parent {ref0(pages)} /MediaBox [0 0 {pageW} {pageH}] /Contents {ref0(content)} " &
                  &"/Group << /S /Transparency /CS /DeviceRGB >> " &
                  &"/Resources << /Font {ref0(cx.fontDict)} /ExtGState {ref0(cx.gsDict)} /Pattern {ref0(cx.patDict)} /Shading {ref0(cx.shDict)} /XObject << {xo} >> >> >>")
  setObj(pages, &"<< /Type /Pages /Kids [{ref0(pg)}] /Count 1 >>")
  let cat = newObj(&"<< /Type /Catalog /Pages {ref0(pages)} >>")
  var info = "<< /Producer (nimdgm)"
  if title.len > 0: info.add " /Title " & pdfStr(title)
  let infoId = newObj(info & " >>")
  # ---- file
  result = "%PDF-1.4\n%\xE2\xE3\xCF\xD3\n"
  var offs: seq[int]
  for i, body in cx.objs:
    offs.add result.len
    result.add &"{i + 1} 0 obj\n{body}\nendobj\n"
  let xref = result.len
  result.add &"xref\n0 {cx.objs.len + 1}\n0000000000 65535 f \n"
  for o in offs: result.add align($o, 10, '0') & " 00000 n \n"
  let id1 = toHex(int64(fnv(result, 14695981039346656037'u64) and 0x7FFFFFFFFFFFFFFF'u64), 16)
  let id2 = toHex(int64(fnv(result, 1469598103934665603'u64) and 0x7FFFFFFFFFFFFFFF'u64), 16)
  result.add &"trailer\n<< /Size {cx.objs.len + 1} /Root {ref0(cat)} /Info {ref0(infoId)} /ID [<{id1}{id2}> <{id1}{id2}>] >>\nstartxref\n{xref}\n%%EOF\n"
