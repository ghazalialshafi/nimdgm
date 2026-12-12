## Tests for the TrueType subsetter and the PDF writer.
## Run from the project root:   nim c -r tests/test_pdf.nim
import std/[unittest, strutils, tables, sequtils, unicode]
import nimdgm
import engine/[ttfsubset, inflate, pdf]
import engine/gfx except Node
import engine/purevg/ttf as tt
from engine/purevg import nil

const fontPath = "fonts/DejaVuSans.ttf"

# ---------------------------------------------------------------- a minimal PDF reader (test support)
type Pdf = object
  data: string
  offs: Table[int, int]            ## object id -> byte offset (from the xref table)

proc intAfter(s, key: string, start = 0): int =
  let i = s.find(key, start)
  if i < 0: return -1
  var j = i + key.len
  while j < s.len and s[j] == ' ': inc j
  var k = j
  while k < s.len and s[k] in {'0' .. '9'}: inc k
  if k == j: -1 else: parseInt(s[j ..< k])

proc openPdf(d: string): Pdf =
  result.data = d
  let sx = d.rfind("startxref")
  doAssert sx >= 0, "no startxref"
  let xrefAt = parseInt(d[sx + 10 ..< d.find('\n', sx + 10)])
  doAssert d[xrefAt .. xrefAt + 3] == "xref", "startxref does not point at the xref table"
  var p = xrefAt + 5
  let count = parseInt(d[p ..< d.find('\n', p)].split(' ')[1])
  p = d.find('\n', p) + 1
  for id in 0 ..< count:
    let line = d[p ..< p + 20]
    if line.endsWith("n \n"): result.offs[id] = parseInt(line[0 ..< 10])
    p += 20

proc objText(p: Pdf, id: int): string =
  let o = p.offs[id]
  let e = p.data.find("endobj", o)
  p.data[o ..< e]

proc streamOf(p: Pdf, id: int): string =
  ## decoded stream bytes of an object
  let t = p.objText(id)
  let s = t.find("stream\n")
  doAssert s >= 0, "object " & $id & " has no stream"
  let dict = t[0 ..< s]
  let len = intAfter(dict, "/Length ")          # not /Length1 (the font's uncompressed size)
  let raw = t[s + 7 ..< s + 7 + len]
  if "/FlateDecode" in dict:
    var b = newSeq[byte](raw.len)
    for i, ch in raw: b[i] = byte(ord(ch))
    let dec = gunzip(b[2 ..< b.len - 4])             # strip zlib header + adler32
    result = newString(dec.len)
    for i, c in dec: result[i] = char(c)
  else: result = raw

proc refAfter(t, key: string): int = intAfter(t, key)

proc objectIds(p: Pdf): seq[int] =
  for k in p.offs.keys: result.add k

proc parseToUnicode(cmap: string): Table[int, string] =
  var inBlock = false
  for line in cmap.splitLines:
    if line.endsWith("beginbfchar"): inBlock = true; continue
    if line == "endbfchar": inBlock = false; continue
    if inBlock:
      let parts = line.split(' ')
      let cid = parseHexInt(parts[0].strip(chars = {'<', '>'}))
      let u = parts[1].strip(chars = {'<', '>'})
      var s = ""
      var i = 0
      while i < u.len:
        var c = parseHexInt(u[i ..< i + 4]); i += 4
        if c in 0xD800 .. 0xDBFF:
          let lo = parseHexInt(u[i ..< i + 4]); i += 4
          c = 0x10000 + ((c - 0xD800) shl 10) + (lo - 0xDC00)
        s.add $Rune(c)
      result[cid] = s

proc extractText(p: Pdf): seq[string] =
  ## Decodes every TJ in the page content through the font's own ToUnicode map.
  var fontMaps: Table[string, Table[int, string]]
  for id in p.objectIds:
    if id == 0: continue
    let t = p.objText(id)
    if "/Subtype /Page " in t or ("/Type /Page " in t and "/Resources" in t):
      let res = t.find("/Font ")
      let fontDictId = refAfter(t, "/Font ")
      let fd = p.objText(fontDictId)
      var i = 0
      while true:
        let k = fd.find("/F", i)
        if k < 0: break
        let nameEnd = fd.find(' ', k)
        let name = fd[k + 1 ..< nameEnd]
        let fid = intAfter(fd, "", nameEnd)
        let ft = p.objText(fid)
        let tu = refAfter(ft, "/ToUnicode ")
        fontMaps[name] = parseToUnicode(p.streamOf(tu))
        i = nameEnd + 1
      let cid = refAfter(t, "/Contents ")
      var cur = ""
      for line in p.streamOf(cid).splitLines:
        if line.endsWith(" Tf"): cur = line.split(' ')[0][1 .. ^1]
        elif line.endsWith(" TJ"):
          var s = ""
          var j = 0
          while j < line.len:
            if line[j] == '<':
              let e = line.find('>', j)
              let hex = line[j + 1 ..< e]
              var q = 0
              while q < hex.len:
                s.add fontMaps[cur][parseHexInt(hex[q ..< q + 4])]
                q += 4
              j = e
            inc j
          result.add s
      return

proc pageContent(p: Pdf): string =
  for id in p.objectIds:
    if id == 0: continue
    let t = p.objText(id)
    if "/Type /Page " in t and "/Contents" in t: return p.streamOf(refAfter(t, "/Contents "))

proc noBadNumbers(p: Pdf): bool =
  ## "nan" / "inf" are what Nim prints for broken floats; check the readable parts and the decoded page content.
  let c = p.pageContent()
  for t in [p.data, c]:
    if "nan" in t or "inf" in t or "NaN" in t: return false
  true

proc offsetsOk(p: Pdf): bool =
  ## every xref entry must point exactly at "N 0 obj" (returns a bool: `check` inside a helper proc would not
  ## be seen by the enclosing test)
  if p.offs.len < 2: return false
  for id, o in p.offs:
    if id == 0: continue
    let want = $id & " 0 obj"
    if o + want.len > p.data.len or p.data[o ..< o + want.len] != want: return false
  true

# ---------------------------------------------------------------- scene helpers
proc sceneWithText(txt: string, size = 14.0): (gfx.Node, int, int) =
  discard purevg.pvg_font_load(fontPath)
  let root = pvg_scene_new()
  let bg = pvg_shape_new()
  discard pvg_shape_append_rect(bg, 0, 0, 200, 80, 0, 0, true)
  discard pvg_shape_set_fill_color(bg, 255, 255, 255, 255)
  discard pvg_scene_add(root, bg)
  let t = pvg_text_new()
  discard pvg_text_set_font(t, "DejaVuSans"); discard pvg_text_set_size(t, cfloat(size))
  discard pvg_text_set_text(t, txt.cstring); discard pvg_text_set_color(t, 0, 0, 0)
  discard pvg_paint_translate(t, 10, 20)
  discard pvg_scene_add(root, t)
  (root, 200, 80)

suite "ttf subset":
  let src = readFile(fontPath)
  let orig = tt.parseFont(src)

  test "every requested glyph keeps its outline and advance":
    let codes = toSeq("Héllo ∑ AVa".runes).mapIt(int(it))
    var gids: seq[int]
    for c in codes: gids.add orig.glyph(c).gid
    let sub = subsetTtf(src, gids)
    let sf = tt.parseFont(sub.data)
    check sf != nil
    for c in codes:
      let g0 = orig.glyph(c)
      let g1 = sf.glyphByGid(sub.newGid[g0.gid])
      check g1.segs == g0.segs
      check g1.advance == g0.advance
    check sub.advances.len == sub.newGid.len
    check sub.newGid[0] == 0                       # .notdef stays glyph 0

  test "composite glyphs pull in their components and are renumbered":
    let eacute = orig.glyph(0xE9)
    let sub = subsetTtf(src, [eacute.gid])
    check sub.newGid.len >= 3                      # .notdef + eacute + e + acute
    let sf = tt.parseFont(sub.data)
    check sf.glyphByGid(sub.newGid[eacute.gid]).segs == eacute.segs

  test "the subset is tiny and its checksums are valid":
    let sub = subsetTtf(src, [orig.glyph(ord('A')).gid, orig.glyph(ord('B')).gid])
    check sub.data.len < 20_000
    check src.len > 100_000
    var s = 0'u32
    var i = 0
    while i + 3 < sub.data.len:
      s += (uint32(ord(sub.data[i])) shl 24) or (uint32(ord(sub.data[i + 1])) shl 16) or
           (uint32(ord(sub.data[i + 2])) shl 8) or uint32(ord(sub.data[i + 3]))
      i += 4
    check sub.data.len mod 4 == 0
    check s == 0xB1B0AFBA'u32                      # the whole-file checksum rule of the sfnt format

  test "metrics for the PDF font descriptor are exposed":
    let sub = subsetTtf(src, [orig.glyph(ord('x')).gid])
    check sub.unitsPerEm == 2048
    check sub.ascent > 0 and sub.descent < 0
    check sub.bbox[2] > sub.bbox[0]

  test "a font whose fsType forbids embedding is refused; installable/editable fonts are accepted":
    # locate the OS/2 table in the directory and rewrite fsType
    var f = src
    var at = -1
    for i in 0 ..< (ord(f[4]) shl 8 or ord(f[5])):
      let e = 12 + 16 * i
      if f[e ..< e + 4] == "OS/2":
        at = (ord(f[e + 8]) shl 24) or (ord(f[e + 9]) shl 16) or (ord(f[e + 10]) shl 8) or ord(f[e + 11])
    check at > 0
    f[at + 8] = '\0'; f[at + 9] = '\2'                  # restricted license
    expect ValueError: discard subsetTtf(f, [orig.glyph(ord('a')).gid])
    f[at + 9] = '\8'                                     # editable embedding is allowed
    check subsetTtf(f, [orig.glyph(ord('a')).gid]).data.len > 0

  test "out-of-range glyph ids are ignored; garbage input raises":
    let sub = subsetTtf(src, [99_999, -3, orig.glyph(ord('a')).gid])
    check sub.newGid.len == 2
    expect ValueError: discard subsetTtf("this is not a font file at all", [1])
    expect ValueError: discard subsetTtf("", [])

suite "pdf writer":
  test "valid skeleton: header, xref offsets, trailer":
    let (root, w, h) = sceneWithText("Hello")
    let d = toPdf(root, w, h)
    check d.startsWith("%PDF-1.4\n")
    check d.endsWith("%%EOF\n")
    let p = openPdf(d)
    check p.offsetsOk()
    check "/Root " in d and "/Size " in d
    check p.noBadNumbers()

  test "page size is the scene size at 0.75 pt per px (same physical size as the SVG)":
    let (root, w, h) = sceneWithText("Hello")
    check "/MediaBox [0 0 150 60]" in toPdf(root, w, h)
    check "/MediaBox [0 0 200 80]" in toPdf(root, w, h, ptPerPx = 1.0)

  test "fonts are embedded as subsets with a ToUnicode map":
    let (root, w, h) = sceneWithText("Hello")
    let d = toPdf(root, w, h)
    check "/FontFile2" in d and "/Subtype /Type0" in d and "/Encoding /Identity-H" in d
    check "/ToUnicode" in d and "/CIDFontType2" in d
    check d.len < 15_000                           # DejaVuSans.ttf alone is ~740 kB
    check d.count("+DejaVuSans") >= 3              # subset-tagged BaseFont in the descriptor, CID font and Type0

  test "text round-trips: the PDF's own TJ strings decode back to the input":
    let (root, w, h) = sceneWithText("Hello, wörld ∑ AV")
    let p = openPdf(toPdf(root, w, h))
    check p.extractText() == @["Hello, wörld ∑ AV"]

  test "kerning is written as a positive TJ adjustment between A and V":
    let (root, w, h) = sceneWithText("AV")
    let c = openPdf(toPdf(root, w, h)).pageContent()
    var adj = 0.0
    for line in c.splitLines:
      if line.endsWith(" TJ"):
        let mid = line[line.find('>') + 1 ..< line.rfind('<')].strip
        if mid.len > 0: adj = parseFloat(mid)
    check adj > 0                       # PDF: positive = move the next glyph left (tighter)

  test "multi-line text becomes one TJ per line":
    let (root, w, h) = sceneWithText("first\nsecond line")
    let p = openPdf(toPdf(root, w, h))
    check p.extractText() == @["first", "second line"]

  test "the embedded font stream parses and its glyph count matches the W array":
    let (root, w, h) = sceneWithText("Hello")
    let p = openPdf(toPdf(root, w, h))
    var checked = false
    for id in p.objectIds:
      if id == 0: continue
      let t = p.objText(id)
      if "/FontDescriptor" in t and "/CIDFontType2" in t:
        let fd = p.objText(refAfter(t, "/FontDescriptor "))
        let ff = p.streamOf(refAfter(fd, "/FontFile2 "))
        let sf = tt.parseFont(ff)
        check sf != nil
        let wArr = t[t.find("/W [0 [") + 7 ..< t.find("]]", t.find("/W [0 ["))].strip.split(' ')
        check wArr.len == 5                          # H e l o + .notdef
        checked = true
    check checked

  test "output is deterministic":
    let (root, w, h) = sceneWithText("Same bytes")
    check toPdf(root, w, h, "t") == toPdf(root, w, h, "t")

  test "title goes into the Info dictionary; non-ASCII titles are UTF-16":
    let (root, w, h) = sceneWithText("x")
    check "/Title (Causal model \\(draft\\))" in toPdf(root, w, h, "Causal model (draft)")
    check "/Title <FEFF" in toPdf(root, w, h, "α-model")

  test "unmapped characters are skipped without breaking the file":
    let (root, w, h) = sceneWithText("ab日本cd")
    let p = openPdf(toPdf(root, w, h))
    check p.offsetsOk()
    check p.extractText() == @["abcd"]

  test "an empty scene is a valid page with no fonts":
    let root = pvg_scene_new()
    let d = toPdf(root, 10, 10)
    let p = openPdf(d)
    check p.offsetsOk()
    check "/FontFile2" notin d

  test "scene features: gradients, soft masks, group opacity, rotation, dashes, alpha":
    discard purevg.pvg_font_load(fontPath)
    let root = pvg_scene_new()
    let r1 = pvg_shape_new()
    discard pvg_shape_append_rect(r1, 0, 0, 50, 20, 0, 0, true)
    let g = purevg.pvg_linear_gradient_new(0, 0, 50, 0)
    discard purevg.pvg_gradient_add_stop(g, 0, 255, 0, 0, 255)
    discard purevg.pvg_gradient_add_stop(g, 1, 0, 0, 255, 255)
    discard pvg_shape_set_fill_gradient(r1, g)
    discard pvg_scene_add(root, r1)
    let r2 = pvg_shape_new()
    discard pvg_shape_append_rect(r2, 60, 0, 50, 20, 0, 0, true)
    let g2 = purevg.pvg_linear_gradient_new(60, 0, 110, 0)
    discard purevg.pvg_gradient_add_stop(g2, 0, 0, 0, 0, 255)
    discard purevg.pvg_gradient_add_stop(g2, 1, 0, 0, 0, 0)         # translucent stop -> soft mask
    discard pvg_shape_set_fill_gradient(r2, g2)
    discard pvg_scene_add(root, r2)
    let grp = pvg_scene_new()
    let c = pvg_shape_new()
    discard pvg_shape_append_circle(c, 30, 50, 15, 15, true)
    discard pvg_shape_set_fill_color(c, 255, 0, 0, 255)
    discard pvg_scene_add(grp, c)
    discard pvg_paint_set_opacity(grp, 128)
    discard pvg_paint_rotate(grp, 20)
    discard pvg_scene_add(root, grp)
    let l = pvg_shape_new()
    discard pvg_shape_move_to(l, 0, 90); discard pvg_shape_line_to(l, 100, 90)
    discard pvg_shape_set_stroke_color(l, 0, 0, 0, 128); discard pvg_shape_set_stroke_width(l, 2)
    var dash = [cfloat(4), cfloat(2)]
    discard pvg_shape_set_stroke_dash(l, addr dash[0], 2, 0)
    discard pvg_scene_add(root, l)
    let d = toPdf(root, 120, 100)
    let p = openPdf(d)
    check p.offsetsOk()
    check "/ShadingType 2" in d
    check "/FunctionType 2" in d
    check "/SMask" in d and "/S /Luminosity" in d
    check "/PatternType 2" in d
    check "/Subtype /Form" in d and "/Group << /S /Transparency" in d
    check "[4 2] 0 d" in p.pageContent()
    check " cm\n" in p.pageContent()                          # the rotated group is placed with a matrix
    check p.noBadNumbers()

  test "hard colour stops become a stitching function":
    let root = pvg_scene_new()
    let r = pvg_shape_new()
    discard pvg_shape_append_rect(r, 0, 0, 40, 10, 0, 0, true)
    let g = purevg.pvg_linear_gradient_new(0, 0, 40, 0)
    for (o, c) in [(0.0, [255'u8, 0, 0]), (0.5, [255'u8, 0, 0]), (0.5, [0'u8, 0, 255]), (1.0, [0'u8, 0, 255])]:
      discard purevg.pvg_gradient_add_stop(g, cfloat(o), c[0], c[1], c[2], 255)
    discard pvg_shape_set_fill_gradient(r, g)
    discard pvg_scene_add(root, r)
    let d = toPdf(root, 40, 10)
    check "/FunctionType 3" in d and "/Bounds [0.5" in d

suite "pdf from diagrams":
  var o = defaultOptions()
  o.fontPath = fontPath

  test "a diagram renders to a valid PDF whose text matches its labels":
    var (g, post) = parseToGraph("diagram \"Smoking\" {\n node A \"Age\"\n node B \"Lung cancer\"\n A -> B \"causes\"\n}")
    let d = renderGraphToPdf(g, o, post)
    let p = openPdf(d)
    check p.offsetsOk()
    let words = p.extractText().join(" ")
    for w in ["Smoking", "Age", "Lung cancer", "causes"]: check w in words
    check "/Title (Smoking)" in d

  test "inline math keeps selectable text for its glyph runs":
    var (g, post) = parseToGraph("diagram \"m\" {\n node A \"loss $\\sum_i x_i$\"\n}")
    let p = openPdf(renderGraphToPdf(g, o, post))
    let t = p.extractText().join("")
    check "loss" in t and "x" in t

  test "renderGraphToFile picks PDF from the extension; the umbrella API agrees":
    let path = "/tmp/nimdgm_test_out.pdf"
    var (g, post) = parseToGraph("diagram \"T\" {\n node A \"a\"\n node B \"b\"\n A -> B\n}")
    renderGraphToFile(g, path, o, post)
    let onDisk = readFile(path)
    check onDisk.startsWith("%PDF-1.4")
    check onDisk == renderDiagramToPdf("diagram \"T\" {\n node A \"a\"\n node B \"b\"\n A -> B\n}", fontPath)

  test "every example in examples/ produces a structurally valid, deterministic PDF":
    var n = 0
    for f in ["causal_dag", "ml_math", "naturality_square", "transformer_block", "automaton", "gene_network"]:
      let src = readFile("examples/" & f & ".dgm")
      let a = renderDiagramToPdf(src, fontPath)
      let b = renderDiagramToPdf(src, fontPath)
      check a == b
      check openPdf(a).offsetsOk()
      check openPdf(a).extractText().len > 0
      inc n
    check n == 6
