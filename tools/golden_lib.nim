# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Golden-image regression harness: the list of cases, how each is rendered, how it is compared, and the stored fingerprints.
##
##  * PNG of every example: compared PIXEL BY PIXEL against the committed `examples/<name>.png` (the very images shown in the
##    README), with an optional tolerance for platforms whose floating point differs (NIMDGM_GOLDEN_TOL, NIMDGM_GOLDEN_FRAC).
##  * everything else (SVG, PDF, journal-sized figures, colour-vision previews, lint reports): SHA-1 of the bytes, stored in
##    `tests/data/golden.json`. Rendering is deterministic, so any change is a real change.
## `tools/golden.nim update` re-records after an intended change; look at the diff images first.
import std/[os, strutils, json, sha1, algorithm, tables]
import ../src/nimdgm
import ../src/engine/[pngdec, imgdiff]

const
  goldenJson* = "tests/data/golden.json"
  fontFile = "fonts/DejaVuSans.ttf"
  emojiFile = "fonts/NotoColorEmoji-Regular.ttf"

type
  GoldenCase* = object
    name*: string               ## unique, e.g. "causal_dag.svg" or "journal/nature-1col/sem_cfa.pdf"
    source*: string             ## path of the diagram source
    format*: string             ## png | svg | pdf | lint
    analyses*: seq[string]
    width*: string              ## "" or a length ("89mm")
    dpi*: float
    theme*: string
    simulate*: string
    pngRef*: string             ## committed reference image, "" when the case is hash-only

  CaseResult* = object
    name*: string
    ok*: bool
    message*: string
    sha*: string
    bytes*: int

proc exampleSources(): seq[string] =
  for f in walkFiles("examples/*.*"):
    if f.splitFile.ext in [".dgm", ".lav", ".dag"]: result.add f
  result.sort

proc analysesFor(src: string): seq[string] =
  if src.endsWith(".dag"): @["paths", "adjustment"] else: @[]

proc allCases*(): seq[GoldenCase] =
  for src in exampleSources():
    let stem = src.splitFile.name
    let an = analysesFor(src)
    result.add GoldenCase(name: stem & ".png", source: src, format: "png", analyses: an, pngRef: "examples/" & stem & ".png")
    result.add GoldenCase(name: stem & ".svg", source: src, format: "svg", analyses: an)
    result.add GoldenCase(name: stem & ".pdf", source: src, format: "pdf", analyses: an)
  # journal sizes, themes and previews on a few representative examples
  for (ex, preset, w) in [("causal_dag", "nature-1col", "89mm"), ("sem", "nature-2col", "183mm"), ("lavaan_sem", "ieee-2col", "181.864mm")]:
    let src = "examples/" & ex & (if fileExists("examples/" & ex & ".dgm"): ".dgm" else: ".lav")
    if not fileExists(src): continue
    result.add GoldenCase(name: "journal/" & preset & "/" & ex & ".pdf", source: src, format: "pdf", width: w)
    result.add GoldenCase(name: "journal/" & preset & "/" & ex & ".svg", source: src, format: "svg", width: w)
    result.add GoldenCase(name: "journal/" & preset & "/" & ex & ".png", source: src, format: "png", width: w, dpi: 300)
    result.add GoldenCase(name: "journal/" & preset & "/" & ex & ".lint.txt", source: src, format: "lint", width: w)
  for (ex, th) in [("causal_dag", "publication_bw"), ("causal_dag", "dark_slate"), ("lenet", "academic_blue")]:
    let src = "examples/" & ex & ".dgm"
    if fileExists(src): result.add GoldenCase(name: "theme/" & th & "/" & ex & ".png", source: src, format: "png", theme: th)
  for sim in ["protanopia", "deuteranopia", "tritanopia", "grayscale"]:
    let src = "examples/causal_dag.dgm"
    if fileExists(src): result.add GoldenCase(name: "simulate/" & sim & "/causal_dag.png", source: src, format: "png", simulate: sim)

proc caseOptions(c: GoldenCase): RenderOptions =
  result = defaultOptions()
  result.fontPath = fontFile
  result.emojiFontPath = (if fileExists(emojiFile): emojiFile else: "")
  result.themeName = c.theme
  if c.width.len > 0: result.widthPx = parseLength(c.width)
  if c.dpi > 0: result.dpi = c.dpi
  if c.simulate.len > 0:
    discard parseVision(c.simulate, result.simulate)

proc renderCase*(c: GoldenCase): string =
  ## The exact bytes (or text) the case produces. PNG goes through the real streaming file writer.
  let text = readFile(c.source)
  var (g, post) = parseToGraph(text)
  g.addAnalyses(c.analyses)
  let o = caseOptions(c)
  case c.format
  of "svg": result = renderGraphToSvg(g, o, post)
  of "pdf": result = renderGraphToPdf(g, o, post)
  of "lint":
    var lo = defaultLintOptions()
    result = lintGraph(g, o, lo, post).render(c.name)
  of "png":
    let tmp = getTempDir() / "nimdgm_golden_render.png"
    renderGraphToFile(g, tmp, o, post)
    result = readFile(tmp)
    removeFile tmp
  else: raise newException(ValueError, "unknown format " & c.format)

proc sha*(data: string): string = toLowerAscii($secureHash(data))

proc toBytes(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i in 0 ..< s.len: result[i] = byte(s[i])

proc loadGolden*(): Table[string, tuple[sha: string, bytes: int]] =
  if not fileExists(goldenJson): return
  let j = parseJson(readFile(goldenJson))
  for k, v in j["cases"]: result[k] = (v["sha1"].getStr, v["bytes"].getInt)

proc saveGolden*(m: Table[string, tuple[sha: string, bytes: int]]) =
  var names: seq[string]
  for k in m.keys: names.add k
  names.sort
  var cases = newJObject()
  for k in names: cases[k] = %*{"sha1": m[k].sha, "bytes": m[k].bytes}
  writeFile(goldenJson, pretty(%*{"version": 1, "note": "SHA-1 of every rendered artefact; PNG of examples are compared against examples/*.png. Re-record with: nim c -r tools/golden.nim update", "cases": cases}) & "\n")

proc envFloat(name: string, dflt: float): float =
  let v = getEnv(name)
  if v.len == 0: dflt else: parseFloat(v)

proc skipHashes*(): bool =
  ## NIMDGM_GOLDEN_HASHES=0: leave out the exact-fingerprint cases (for platforms whose floating point differs from the Linux x86-64
  ## machine that recorded them). The pixel comparisons against examples/*.png remain, with NIMDGM_GOLDEN_TOL / _FRAC.
  getEnv("NIMDGM_GOLDEN_HASHES") == "0"

proc diffDir*(): string =
  result = getEnv("NIMDGM_GOLDEN_OUT", getTempDir() / "nimdgm_golden_diff")
  createDir result

proc checkCase*(c: GoldenCase, stored: Table[string, tuple[sha: string, bytes: int]]): CaseResult =
  let data = renderCase(c)
  result = CaseResult(name: c.name, sha: sha(data), bytes: data.len)
  # 1. pixel comparison against the committed reference image
  if c.pngRef.len > 0:
    if not fileExists(c.pngRef):
      result.message = "reference image " & c.pngRef & " is missing"
      return
    let refData = readFile(c.pngRef)
    if data == refData:
      result.ok = true
      return
    let tol = int(envFloat("NIMDGM_GOLDEN_TOL", 0))
    let frac = envFloat("NIMDGM_GOLDEN_FRAC", 0.0)
    let a = decodePng(toBytes(refData))
    let b = decodePng(toBytes(data))
    let d = compareImages(a, b, tol)
    result.ok = d.within(frac)
    result.message = d.describe
    if not result.ok:
      let diffPath = diffDir() / (c.name.replace("/", "_") & ".diff.png")
      let pic = diffImage(a, b, tol)
      if pic.len > 0: writePng(diffPath, pic, a.width, a.height)
      writePng(diffDir() / (c.name.replace("/", "_") & ".new.png"), b.rgba, b.width, b.height)
      result.message.add "; diff picture: " & diffPath
    return
  # 2. exact fingerprint
  if c.name notin stored:
    result.message = "no stored fingerprint (run: nim c -r tools/golden.nim update)"
    return
  let (want, wantBytes) = stored[c.name]
  if want == result.sha: result.ok = true
  else: result.message = "changed: " & $wantBytes & " bytes -> " & $data.len & " bytes, sha1 " & want[0 ..< 10] & " -> " & result.sha[0 ..< 10]
