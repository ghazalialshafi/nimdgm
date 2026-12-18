# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Golden-image regression tool.  Run from the project root:
##   nim c -r tools/golden.nim              check every case against the goldens (exit status 1 on any difference)
##   nim c -r tools/golden.nim update       re-record after an INTENDED change (also refreshes examples/*.png and *.pdf)
##   nim c -r tools/golden.nim list         print the case names
##   nim c -r tools/golden.nim diff A.png B.png [OUT.png]   compare two PNG files and optionally write a difference picture
## Environment: NIMDGM_GOLDEN_TOL (largest tolerated channel difference, default 0), NIMDGM_GOLDEN_FRAC (tolerated fraction of
## differing pixels, default 0), NIMDGM_GOLDEN_OUT (where diff pictures go), NIMDGM_GOLDEN_HASHES=0 (skip the exact-fingerprint cases).
import std/[os, strutils, tables]
import golden_lib
import ../src/engine/[pngdec, imgdiff, png]

proc main() =
  let cmd = if paramCount() >= 1: paramStr(1) else: "check"
  case cmd
  of "list":
    for c in allCases(): echo c.name
  of "diff":
    if paramCount() < 3: quit "usage: golden diff A.png B.png [OUT.png]"
    let a = readPng(paramStr(2)); let b = readPng(paramStr(3))
    let d = compareImages(a, b)
    echo d.describe
    if paramCount() >= 4:
      let pic = diffImage(a, b)
      if pic.len == 0: quit "cannot draw a difference picture for images of different sizes"
      writePng(paramStr(4), pic, a.width, a.height)
      echo "wrote ", paramStr(4)
    quit(if d.differing == 0 and d.sameSize: 0 else: 1)
  of "update":
    var stored = loadGolden()
    var changed, same = 0
    for c in allCases():
      let data = renderCase(c)
      if c.pngRef.len > 0:
        if not fileExists(c.pngRef) or readFile(c.pngRef) != data:
          writeFile(c.pngRef, data); inc changed; echo "updated ", c.pngRef
        else: inc same
        continue
      let h = sha(data)
      if c.name in stored and stored[c.name].sha == h: inc same
      else:
        inc changed; echo (if c.name in stored: "updated " else: "new     "), c.name
        stored[c.name] = (h, data.len)
      # the committed example PDFs are renders too: keep them in step
      if c.format == "pdf" and not c.name.contains('/'):
        let path = "examples/" & c.name
        if not fileExists(path) or readFile(path) != data: writeFile(path, data)
    saveGolden(stored)
    echo changed, " changed, ", same, " unchanged; wrote ", goldenJson
  of "check":
    let stored = loadGolden()
    var bad = 0
    var n = 0
    for c in allCases():
      if skipHashes() and c.pngRef.len == 0: continue
      inc n
      let r = checkCase(c, stored)
      if not r.ok:
        inc bad
        echo "FAIL ", r.name, ": ", r.message
    echo n - bad, " of ", n, " golden cases match"
    quit(if bad == 0: 0 else: 1)
  else:
    quit "usage: golden [check|update|list|diff A.png B.png [OUT.png]]"

main()
