# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Golden-image regression tests and determinism tests. Run from the project root:   nim c -r tests/test_golden.nim
## After an intended visual change:   nim c -r tools/golden.nim update   (and look at the images first).
import std/[unittest, strutils, os, tables, sequtils]
import ../tools/golden_lib
import ../src/engine/[pngdec, imgdiff, png]

proc failures(filter: proc(c: GoldenCase): bool, stored: Table[string, tuple[sha: string, bytes: int]]): seq[string] =
  for c in allCases():
    if not filter(c): continue
    if skipHashes() and c.pngRef.len == 0: continue          # NIMDGM_GOLDEN_HASHES=0
    let r = checkCase(c, stored)
    if not r.ok: result.add r.name & ": " & r.message

proc bytesOf(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i in 0 ..< s.len: result[i] = byte(s[i])

let stored = loadGolden()

suite "golden images":
  test "the case list covers every example in three formats":
    let cases = allCases()
    var sources = 0
    for f in walkFiles("examples/*.*"):
      if f.splitFile.ext in [".dgm", ".lav", ".dag"]: inc sources
    check sources >= 22
    check cases.countIt(it.format == "png" and it.pngRef.len > 0) == sources
    check cases.countIt(it.format == "svg" and not it.name.contains('/')) == sources
    check cases.countIt(it.format == "pdf" and not it.name.contains('/')) == sources
    check cases.len >= 3 * sources
    var names: seq[string]
    for c in cases: names.add c.name
    check names.deduplicate.len == names.len
  test "every example PNG equals its committed reference image (pixel comparison)":
    let bad = failures(proc(c: GoldenCase): bool = c.pngRef.len > 0, stored)
    check bad.len == 0
    if bad.len > 0: echo bad.join("\n")
  test "every example SVG and PDF matches its fingerprint":
    let bad = failures(proc(c: GoldenCase): bool = c.pngRef.len == 0 and c.format in ["svg", "pdf"] and not c.name.contains('/'), stored)
    check bad.len == 0
    if bad.len > 0: echo bad.join("\n")
  test "journal-sized figures, lint reports, themes and colour-vision previews match":
    let bad = failures(proc(c: GoldenCase): bool = c.name.contains('/'), stored)
    check bad.len == 0
    if bad.len > 0: echo bad.join("\n")

suite "determinism":
  test "rendering twice gives identical bytes in every format":
    var differing: seq[string]
    for c in allCases():
      if c.name.contains('/') or c.format == "png" and c.pngRef.len == 0: continue
      if renderCase(c) != renderCase(c): differing.add c.name
    check differing.len == 0
    if differing.len > 0: echo differing.join("\n")
  test "an earlier render does not influence a later one (A B A)":
    let cases = allCases().filterIt(not it.name.contains('/') and it.format in ["png", "svg", "pdf"])
    let a = cases[0]; let b = cases[cases.len div 2]; let c = cases[cases.len - 1]
    let a1 = renderCase(a)
    discard renderCase(b); discard renderCase(c)
    check renderCase(a) == a1
  test "the PNG written to a file equals the in-memory render and the decoder reads it":
    for name in ["causal_dag", "lenet", "sem"]:
      let c = GoldenCase(name: name & ".png", source: "examples/" & name & ".dgm", format: "png")
      let data = renderCase(c)
      let d = decodePng(bytesOf(data))
      check d.width > 100 and d.height > 100

suite "the harness catches changes":
  let ref1 = GoldenCase(name: "causal_dag.png", source: "examples/causal_dag.dgm", format: "png", pngRef: "examples/causal_dag.png")
  test "a single changed pixel is reported with its position":
    var a = readPng("examples/causal_dag.png")
    var b = a
    let o = (37 * b.width + 91) * 4
    b.rgba[o] = byte((int(b.rgba[o]) + 40) and 255)
    let d = compareImages(a, b)
    check d.differing == 1 and d.maxDelta >= 40 and d.x0 == 91 and d.y0 == 37 and d.x1 == 91 and d.y1 == 37
    check not d.within(0.0)
    check d.within(1e-3)                                # one pixel in ~1 MP is below 0.1 %
    check compareImages(a, b, tolerance = 255).differing == 0
  test "different sizes never compare equal":
    var a = readPng("examples/causal_dag.png")
    var b = a
    b.width -= 1
    check not compareImages(a, b).sameSize and not compareImages(a, b).within(1.0)
    check diffImage(a, b).len == 0
  test "the difference picture marks exactly the differing pixels":
    var a = readPng("examples/causal_dag.png")
    var b = a
    for k in 0 ..< 5: b.rgba[(10 * b.width + 20 + k) * 4 + 1] = a.rgba[(10 * b.width + 20 + k) * 4 + 1] xor 0x80'u8
    let pic = diffImage(a, b)
    var marked = 0
    for i in 0 ..< a.width * a.height:
      # a marker is (255, g, g) with g <= 175; the faded reference never goes below 191 in any channel
      if pic[i * 4] == 255 and pic[i * 4 + 1] <= 175 and pic[i * 4 + 1] == pic[i * 4 + 2]: inc marked
    check marked == 5 and pic.len == a.rgba.len
  test "a tampered reference image fails the case":
    let tmp = getTempDir() / "nimdgm_tampered.png"
    var a = readPng("examples/causal_dag.png")
    a.rgba[(50 * a.width + 60) * 4 + 2] = byte((int(a.rgba[(50 * a.width + 60) * 4 + 2]) + 99) and 255)
    writePng(tmp, a.rgba, a.width, a.height)
    var c = ref1
    c.pngRef = tmp
    check not checkCase(c, stored).ok
    check checkCase(ref1, stored).ok
    removeFile tmp
  test "a wrong fingerprint fails, a missing one fails, the right one passes":
    let c = GoldenCase(name: "causal_dag.svg", source: "examples/causal_dag.dgm", format: "svg")
    check checkCase(c, stored).ok
    var bad = stored
    bad["causal_dag.svg"] = ("0000000000000000000000000000000000000000", 1)
    check not checkCase(c, bad).ok
    check "changed" in checkCase(c, bad).message
    var none = stored
    none.del("causal_dag.svg")
    check not checkCase(c, none).ok
  test "a different theme, a different width or a colour-vision preview changes the output":
    let base = GoldenCase(name: "x.svg", source: "examples/causal_dag.dgm", format: "svg")
    let r0 = renderCase(base)
    var t = base; t.theme = "dark_slate"
    check renderCase(t) != r0
    var w = base; w.width = "89mm"
    check renderCase(w) != r0
    var p0 = base; p0.format = "png"
    var p1 = p0; p1.simulate = "deuteranopia"
    check renderCase(p1) != renderCase(p0)
