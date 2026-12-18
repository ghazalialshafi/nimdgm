# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Tests for journal sizes, presets, lengths, the PNG decoder, colour-vision previews and the figure lints.
## Run from the project root:   nim c -r tests/test_journal.nim
import std/[unittest, strutils, math, options]
import nimdgm
import engine/[pngdec, png, cvd]

const fontPath = "fonts/DejaVuSans.ttf"
const mmPx = 96.0 / 25.4

# Expected values come from the colorspacious package (Machado et al. 2009, severity 100) and from the WCAG luminance formula,
# computed independently of this code: (mode, r, g, b, expected r, g, b); mode 1 protan, 2 deutan, 3 tritan, 4 grayscale.
const cvdTable = [
  (1, 255, 0, 0, 109, 95, 0),
  (1, 0, 255, 0, 255, 229, 0),
  (1, 0, 0, 255, 0, 89, 255),
  (1, 255, 255, 0, 255, 244, 0),
  (1, 255, 0, 255, 0, 127, 255),
  (1, 0, 255, 255, 237, 242, 255),
  (1, 255, 255, 255, 255, 255, 255),
  (1, 0, 0, 0, 0, 0, 0),
  (1, 128, 128, 128, 128, 128, 128),
  (1, 230, 159, 0, 185, 162, 0),
  (1, 86, 180, 233, 155, 179, 236),
  (1, 0, 158, 115, 154, 146, 113),
  (1, 240, 228, 66, 248, 220, 35),
  (1, 0, 114, 178, 83, 117, 181),
  (1, 213, 94, 0, 129, 113, 0),
  (1, 204, 121, 167, 128, 139, 169),
  (1, 17, 34, 51, 27, 35, 52),
  (1, 200, 100, 50, 128, 114, 44),
  (1, 37, 99, 235, 0, 118, 240),
  (1, 250, 128, 114, 157, 148, 112),
  (2, 255, 0, 0, 163, 144, 0),
  (2, 0, 255, 0, 239, 214, 58),
  (2, 0, 0, 255, 0, 61, 251),
  (2, 255, 255, 0, 255, 250, 49),
  (2, 255, 0, 255, 104, 155, 250),
  (2, 0, 255, 255, 208, 221, 255),
  (2, 255, 255, 255, 255, 255, 255),
  (2, 0, 0, 0, 0, 0, 0),
  (2, 128, 128, 128, 128, 128, 128),
  (2, 230, 159, 0, 202, 180, 17),
  (2, 86, 180, 233, 135, 164, 232),
  (2, 0, 158, 115, 138, 134, 118),
  (2, 240, 228, 66, 252, 227, 78),
  (2, 0, 114, 178, 59, 103, 177),
  (2, 213, 94, 0, 158, 140, 0),
  (2, 204, 121, 167, 148, 152, 165),
  (2, 17, 34, 51, 22, 31, 51),
  (2, 200, 100, 50, 152, 137, 48),
  (2, 37, 99, 235, 0, 100, 232),
  (2, 250, 128, 114, 187, 174, 112),
  (3, 255, 0, 0, 255, 0, 15),
  (3, 0, 255, 0, 0, 247, 217),
  (3, 0, 0, 255, 0, 107, 150),
  (3, 255, 255, 0, 255, 238, 217),
  (3, 255, 0, 255, 255, 74, 151),
  (3, 0, 255, 255, 0, 255, 254),
  (3, 255, 255, 255, 255, 255, 255),
  (3, 0, 0, 0, 0, 0, 0),
  (3, 128, 128, 128, 128, 128, 128),
  (3, 230, 159, 0, 251, 140, 135),
  (3, 86, 180, 233, 0, 194, 198),
  (3, 0, 158, 115, 0, 158, 146),
  (3, 240, 228, 66, 255, 212, 197),
  (3, 0, 114, 178, 0, 130, 137),
  (3, 213, 94, 0, 235, 64, 80),
  (3, 204, 121, 167, 214, 120, 138),
  (3, 17, 34, 51, 0, 38, 40),
  (3, 200, 100, 50, 219, 79, 89),
  (3, 37, 99, 235, 0, 134, 157),
  (3, 250, 128, 114, 255, 108, 125),
  (4, 255, 0, 0, 127, 127, 127),
  (4, 0, 255, 0, 220, 220, 220),
  (4, 0, 0, 255, 76, 76, 76),
  (4, 255, 255, 0, 247, 247, 247),
  (4, 255, 0, 255, 145, 145, 145),
  (4, 0, 255, 255, 229, 229, 229),
  (4, 255, 255, 255, 255, 255, 255),
  (4, 0, 0, 0, 0, 0, 0),
  (4, 128, 128, 128, 128, 128, 128),
  (4, 230, 159, 0, 173, 173, 173),
  (4, 86, 180, 233, 171, 171, 171),
  (4, 0, 158, 115, 139, 139, 139),
  (4, 240, 228, 66, 224, 224, 224),
  (4, 0, 114, 178, 109, 109, 109),
  (4, 213, 94, 0, 130, 130, 130),
  (4, 204, 121, 167, 147, 147, 147),
  (4, 17, 34, 51, 33, 33, 33),
  (4, 200, 100, 50, 128, 128, 128),
  (4, 37, 99, 235, 109, 109, 109),
  (4, 250, 128, 114, 164, 164, 164)]

proc opts(): RenderOptions =
  result = defaultOptions()
  result.fontPath = fontPath

proc between(s, a, b: string): string =
  let i = s.find(a)
  if i < 0: return ""
  let j = s.find(b, i + a.len)
  if j < 0: "" else: s[i + a.len ..< j]

const small = """diagram "t" {
  direction LR
  node a "Alpha" role=observed
  node b "Beta" role=outcome
  a -> b
}"""

suite "lengths and presets":
  test "parseLength units":
    check abs(parseLength("85mm") - 85 * mmPx) < 1e-9
    check abs(parseLength("8.5cm") - 85 * mmPx) < 1e-9
    check abs(parseLength("3.5in") - 336.0) < 1e-9
    check abs(parseLength("72pt") - 96.0) < 1e-9
    check parseLength("321px") == 321.0
    check parseLength(" 321 ") == 321.0
  test "parseLength rejects nonsense":
    for bad in ["", "mm", "abc", "-5mm", "0in", "nan", "inf", "1e12", "5 furlongs"]:
      expect ValueError: discard parseLength(bad)
  test "presets":
    check presetNames().len == 4
    let n = findPreset("Nature-1col")
    check n.isSome and n.get.widthMm == 89.0 and n.get.minFontPt == 5.0 and n.get.maxFontPt == 7.0
    check abs(findPreset("ieee-1col").get.widthMm / 25.4 - 3.5) < 0.005
    check abs(findPreset("ieee-2col").get.widthMm / 25.4 - 7.16) < 0.005
    check findPreset("nope").isNone
    for p in journalPresets: check p.source.len > 0 and p.dpi >= 300

suite "colour-vision and grayscale previews":
  test "matches colorspacious / WCAG luminance on 80 colours":
    var bad = 0
    for row in cvdTable:
      let mode = [vnNormal, vnProtanopia, vnDeuteranopia, vnTritanopia, vnGrayscale][row[0]]
      let s = simulateRgb(mode, uint8(row[1]), uint8(row[2]), uint8(row[3]))
      if int(s[0]) != row[4] or int(s[1]) != row[5] or int(s[2]) != row[6]: inc bad
    check bad == 0
  test "buffer version equals the per-colour version and keeps alpha":
    var px: seq[byte]
    var expect: seq[byte]
    for i in 0 ..< 3000:
      let r = byte((i * 37) and 255); let g = byte((i * 91 + 5) and 255); let b = byte((i * 13 + 200) and 255)
      px.add [r, g, b, byte(i and 255)]
      let s = simulateRgb(vnDeuteranopia, r, g, b)
      expect.add [s[0], s[1], s[2], byte(i and 255)]
    simulateRgba(vnDeuteranopia, px)
    check px == expect
  test "normal vision is the identity and names parse":
    check simulateRgb(vnNormal, 12, 34, 56) == [12'u8, 34, 56]
    var v: Vision
    check parseVision("Deuteranopia", v) and v == vnDeuteranopia
    check parseVision("grey", v) and v == vnGrayscale
    check not parseVision("blue", v)
  test "gray, white and black are fixed points of the dichromat models":
    for m in [vnProtanopia, vnDeuteranopia, vnTritanopia]:
      for c in [0'u8, 128, 255]:
        let s = simulateRgb(m, c, c, c)
        check abs(int(s[0]) - int(c)) <= 1 and abs(int(s[1]) - int(c)) <= 1 and abs(int(s[2]) - int(c)) <= 1

suite "png decoder and pHYs":
  test "round trip, truecolour":
    var rgba = newSeq[byte](7 * 5 * 4)
    for i in 0 ..< rgba.len: rgba[i] = byte((i * 7 + i div 5) and 255)
    let d = decodePng(encodePng(rgba, 7, 5))
    check d.width == 7 and d.height == 5 and d.rgba == rgba and d.dpi == 0
  test "dpi is written and read back":
    let rgba = newSeq[byte](4 * 4 * 4)
    let d = decodePng(encodePng(rgba, 4, 4, dpi = 600))
    check abs(d.dpi - 600) < 0.01
    let p = decodePng(encodePng(rgba, 4, 4, colors = 16, dpi = 300))
    check abs(p.dpi - 300) < 0.01
  test "palette images decode":
    var rgba: seq[byte]
    for i in 0 ..< 64: rgba.add [byte(i * 4), byte(255 - i * 4), 40'u8, 255'u8]
    let d = decodePng(encodePng(rgba, 8, 8, colors = 64))
    check d.width == 8 and d.rgba.len == rgba.len
    for i in 0 ..< 64:
      check d.rgba[i * 4 + 3] == 255
  test "corrupt files are refused":
    let good = encodePng(newSeq[byte](3 * 3 * 4), 3, 3)
    var bad = good
    bad[20] = bad[20] xor 1'u8                        # inside IHDR: CRC no longer matches
    expect ValueError: discard decodePng(bad)
    expect ValueError: discard decodePng(good[0 ..< 40])
    expect ValueError: discard decodePng(@[byte 1, 2, 3])

suite "fitting to a physical width":
  let box = Rect(x: 0, y: 0, w: 400, h: 200)
  test "natural size is unchanged":
    var o = opts()
    let f = computeFit(box, o, 2.0, false)
    check f.width == 880 and f.height == 480 and f.k == 1.0 and f.dpi == 0
    let v = computeFit(box, o, 1.0, true)
    check v.width == 440 and v.height == 240 and v.scale == 1.0
  test "vector page is exactly the requested width":
    var o = opts()
    o.widthPx = 89 * mmPx; o.marginPx = -1
    let f = computeFit(box, o, 1.0, true)
    check abs(f.physW - 89 * mmPx) < 1e-9
    check abs(float(f.width) * f.k - f.physW) < 1e-9
    check f.margin * f.k > 2 * mmPx - 0.01 and f.margin * f.k < 2 * mmPx + 0.1      # margin ~ 2 mm
  test "raster image is round(width / 96 * dpi) pixels wide":
    var o = opts()
    o.widthPx = 89 * mmPx; o.dpi = 300
    let f = computeFit(box, o, 2.0, false)
    check f.width == int(round(89.0 / 25.4 * 300.0))
    check f.dpi == 300
    var o2 = o
    o2.dpi = 0                                                 # default 300
    check computeFit(box, o2, 2.0, false).width == f.width
  test "a height limit makes the figure narrower, never taller":
    var o = opts()
    o.widthPx = 400; o.heightPx = 100; o.marginPx = 4
    let v = computeFit(box, o, 1.0, true)
    check v.physH <= 100.0 + 1e-9 and v.physW < 400.0
    let r = computeFit(box, o, 1.0, false)
    check float(r.height) / 300.0 * 96.0 <= 100.0 + 96.0 / 300.0 and r.width < int(400.0 / 96.0 * 300.0)
  test "impossible sizes are refused":
    var o = opts()
    o.widthPx = 10; o.marginPx = 20
    expect ValueError: discard computeFit(box, o, 1.0, true)

suite "journal output end to end":
  test "PDF page size in points":
    var (g, post) = parseToGraph(small)
    var o = opts()
    o.widthPx = 89 * mmPx
    let pdf = renderGraphToPdf(g, o, post)
    let mb = pdf.between("/MediaBox [0 0 ", "]").splitWhitespace
    check mb.len == 2
    check abs(parseFloat(mb[0]) - 89.0 / 25.4 * 72.0) < 0.01
  test "SVG carries physical size and keeps its viewBox":
    var (g, post) = parseToGraph(small)
    var o = opts()
    o.widthPx = 183 * mmPx
    let svg = renderGraphToSvg(g, o, post)
    check "width=\"183mm\"" in svg
    check svg.between("height=\"", "mm\"").len > 0
    check "viewBox=\"0 0 " in svg
  test "PNG has the right pixel width and resolution":
    var (g, post) = parseToGraph(small)
    var o = opts()
    o.widthPx = 89 * mmPx; o.dpi = 600
    renderGraphToFile(g, "/tmp/nimdgm_journal_test.png", o, post)
    let d = readPng("/tmp/nimdgm_journal_test.png")
    check d.width == int(round(89.0 / 25.4 * 600.0))
    check abs(d.dpi - 600) < 0.01
  test "default output has no pHYs chunk and no physical size":
    var (g, post) = parseToGraph(small)
    var o = opts()
    check "width=\"" in renderGraphToSvg(g, o, post) and "mm\"" notin renderGraphToSvg(g, o, post)
    var (g2, post2) = parseToGraph(small)
    renderGraphToFile(g2, "/tmp/nimdgm_journal_default.png", o, post2)
    check readPng("/tmp/nimdgm_journal_default.png").dpi == 0
  test "grayscale preview has equal channels; vector output refuses it":
    var (g, post) = parseToGraph(small)
    var o = opts()
    o.simulate = vnGrayscale
    let img = renderGraphToImage(g, o, post)
    var allGray = true
    for i in 0 ..< img.width * img.height:
      if img.rgba[4 * i] != img.rgba[4 * i + 1] or img.rgba[4 * i] != img.rgba[4 * i + 2]: allGray = false
    check allGray
    var (g2, post2) = parseToGraph(small)
    expect ValueError: discard renderGraphToSvg(g2, o, post2)
    var (g3, post3) = parseToGraph(small)
    expect ValueError: discard renderGraphToPdf(g3, o, post3)
  test "streamed PNG preview equals the in-memory preview":
    var o = opts()
    o.simulate = vnDeuteranopia
    var (g, post) = parseToGraph(small)
    renderGraphToFile(g, "/tmp/nimdgm_journal_sim.png", o, post)
    var (g2, post2) = parseToGraph(small)
    let img = renderGraphToImage(g2, o, post2)
    let d = readPng("/tmp/nimdgm_journal_sim.png")
    check d.width == img.width and d.height == img.height and d.rgba == img.rgba

suite "figure lints":
  test "text sizes scale with the figure width and match the theme":
    let th = themeByName("okabe_ito")
    var o = opts()
    o.widthPx = 89 * mmPx
    let r = lintDiagram(small, o)
    check r.fitted and r.textRuns >= 2
    # k = physical px per layout px; the page is r.widthMm wide and the layout is w px: read w from the SVG viewBox
    var (g, post) = parseToGraph(small)
    let svg = renderGraphToSvg(g, o, post)
    let vbw = parseFloat(svg.between("viewBox=\"0 0 ", " ").strip)
    let k = 89.0 * mmPx / vbw
    check abs(r.k - k) < 1e-9
    check abs(r.maxFont - th.fontSize * 1.3 * k) < 0.01      # the largest text is the diagram title, drawn at 1.3 x the theme size
    var o2 = o
    o2.widthPx = 178 * mmPx
    let r2 = lintDiagram(small, o2)
    # twice the width gives (2W - 2m) / (W - 2m) times the content scale, because the 2 mm margin does not scale
    check abs(r2.maxFont / r.maxFont - (178.0 - 4.0) / (89.0 - 4.0)) < 0.02
  test "min-font fires below the limit and not above it":
    var o = opts()
    o.widthPx = 15 * mmPx
    var lo = defaultLintOptions()
    let r = lintDiagram(small, o, lo)
    check r.findings.len > 0
    var seenFont = false
    for f in r.findings:
      if f.rule == "min-font": seenFont = true
    check seenFont
    lo.minFontPt = 0
    for f in lintDiagram(small, o, lo).findings: check f.rule != "min-font"
    var o3 = opts()
    o3.widthPx = 400 * mmPx
    for f in lintDiagram(small, o3).findings: check f.rule != "min-font"
  test "max-font is off by default and works when set":
    var o = opts()
    o.widthPx = 183 * mmPx
    var lo = defaultLintOptions()
    for f in lintDiagram(small, o, lo).findings: check f.rule != "max-font"
    lo.maxFontPt = 3.0
    var seen = false
    for f in lintDiagram(small, o, lo).findings:
      if f.rule == "max-font": seen = true
    check seen
  test "contrast: #777777 on white fails AA (4.48:1), #767676 passes":
    var o = opts()
    o.widthPx = 30 * mmPx                       # fitted below natural size, so the 14 pt bold title is no longer "large text"
    for (col, shouldFail) in [("#777777", true), ("#767676", false)]:
      let src = "diagram \"c\" {\n  node a \"Contrast\" shape=rectangle fill=#ffffff stroke=#000000 text=" & col & "\n}"
      var lo = defaultLintOptions()
      lo.minFontPt = 0
      var fail = false
      for f in lintDiagram(src, o, lo).findings:
        if f.rule == "text-contrast" and "Contrast" in f.message:
          fail = true
          check "4.48:1" in f.message
      check fail == shouldFail
    # at natural size the same title is 14 pt bold = WCAG "large text", which only needs 3:1
    let src = "diagram \"c\" {\n  node a \"Contrast\" shape=rectangle fill=#ffffff stroke=#000000 text=#777777\n}"
    var o2 = opts()
    for f in lintDiagram(src, o2).findings: check not (f.rule == "text-contrast" and "Contrast" in f.message)
  test "overlapping nodes, a node outside its container, and an edge through a node are found":
    var o = opts()
    proc hookOverlap(g: var GraphIR) =
      g.nodes[1].box = g.nodes[0].box
    var (g, _) = parseToGraph(small)
    var r = lintGraph(g, o, defaultLintOptions(), hookOverlap)
    var found = false
    for f in r.findings:
      if f.rule == "node-overlap": found = true
    check found
    let three = """diagram "t" {
  direction LR
  node a "A"
  node b "B"
  node c "C"
  a -> b
  b -> c
}"""
    proc hookThrough(g: var GraphIR) =
      # park node c (not an endpoint of a -> b) on the middle of that edge
      let mid = g.edges[0].path.pathPointAt(0.5).pos
      g.nodes[2].box = Rect(x: mid.x - g.nodes[2].box.w / 2, y: mid.y - g.nodes[2].box.h / 2, w: g.nodes[2].box.w, h: g.nodes[2].box.h)
    var (g2, _) = parseToGraph(three)
    r = lintGraph(g2, o, defaultLintOptions(), hookThrough)
    found = false
    for f in r.findings:
      if f.rule == "edge-crosses-node" and "a -> b" in f.message: found = true
    check found
    let boxed = """diagram "t" {
  group G "Group" {
    node a "A"
    node b "B"
  }
  a -> b
}"""
    proc hookOut(g: var GraphIR) =
      g.nodes[1].box.x += 5000
    var (g3, _) = parseToGraph(boxed)
    r = lintGraph(g3, o, defaultLintOptions(), hookOut)
    found = false
    for f in r.findings:
      if f.rule == "container": found = true
    check found
  test "a clean diagram has no layout findings, and double-edge mask strokes are not content":
    var o = opts()
    let dbl = """diagram "t" {
  node a "A"
  node b "B"
  a -> b style=double
}"""
    for src in [small, dbl]:
      let r = lintDiagram(src, o)
      for f in r.findings:
        check f.rule notin ["node-overlap", "label-overlap", "container", "edge-crosses-node", "min-line", "graphic-contrast"] or f.severity == svInfo
      check r.warnings == 0
  test "thinnest line is the theme's stroke width (arrowhead outlines are not lines)":
    let th = themeByName("okabe_ito")
    var o = opts()
    o.widthPx = 60 * mmPx
    let r = lintDiagram(small, o)
    check r.lineShapes >= 3
    check abs(r.minLine - min(th.strokeWidth, th.lineWidth) * r.k * 0.75) < 1e-6
  test "report text":
    var o = opts()
    o.widthPx = 15 * mmPx
    let t = lintDiagram(small, o).render("small.dgm")
    check t.startsWith("nimdgm lint: small.dgm") and "WARN  min-font" in t and "summary:" in t
    check "(fitted, scale " in t
    var o2 = opts()
    check "natural size" in lintDiagram(small, o2).render()
