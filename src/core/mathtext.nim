# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Native LaTeX-subset typesetter (no dependencies). Parses `$...$` math into an AST and lays it out with
## TeX-style rules into a `MathBox`: positioned glyph runs, rules, dots and stroked paths in px.
##
## `MathBox` is the seam between the diagram engine and *any* math typesetter: a different backend
## (for instance a RaTeX display list) only has to produce the same box. Set `mathBackend` to plug one in.
##
## Supported: Greek, relations/operators/arrows, sub/superscripts, \frac \dfrac \tfrac \binom, \sqrt[n]{},
## \sum \prod \int \lim ... with limits, accents (\hat \bar \tilde \vec \dot ...), \left...\right, matrices
## (matrix pmatrix bmatrix Bmatrix vmatrix Vmatrix cases), \text \mathrm \mathbf \mathit \mathbb \mathcal \boldsymbol
## \operatorname, \xrightarrow, \overset/\underset, and TeX spacing (\, \; \quad ...).
import std/[strutils, math, unicode]
import ../engine/textmetrics
import geometry

type
  ItemKind* = enum ikGlyph, ikRule, ikPath, ikDot

  Item* = object
    kind*: ItemKind
    x*, y*: float            ## glyph: left edge + baseline; rule: left edge + top; dot: centre; (y is down-positive)
    w*, h*: float            ## rule size; dot radius in w
    text*: string
    size*: float
    slot*: FontSlot
    path*: Path              ## absolute coordinates inside the box
    lw*: float               ## stroke width for paths

  Box* = object
    w*, asc*, desc*: float   ## width and extent above / below the baseline (px)
    items*: seq[Item]

  MathBackend* = proc(latex: string, size: float): Box {.closure.}

var mathBackend*: MathBackend = nil   ## nil = the native typesetter in this module

# ---------------------------------------------------------------------------------------------------
# AST
# ---------------------------------------------------------------------------------------------------
type
  Cls = enum cOrd, cOp, cBin, cRel, cOpen, cClose, cPunct

  Face = enum fcIt, fcRm, fcBf, fcBfIt, fcSf, fcSfBf, fcMath

  MK = enum
    mSym, mRow, mFrac, mSqrt, mScript, mBigOp, mAccent, mSpace, mDelim, mMatrix, mArrow, mStack, mText

  M = ref object
    kind: MK
    text: string
    cls: Cls
    face: Face
    a, b, c: M                 ## frac num/den; sqrt arg/index; script base/sub/sup; accent body; stack base/over/under
    kids: seq[M]
    cells: seq[seq[M]]         ## matrix rows
    delimL, delimR: string
    noRule: bool
    limits: bool
    glyph: bool                ## bigop drawn as a big glyph (vs. a word such as lim)
    spaceEm: float
    leftAlign: bool

  Parser = object
    s: string
    i: int

proc mathError(msg: string) {.noreturn.} = raise newException(ValueError, "math: " & msg)

# ---- symbol tables ---------------------------------------------------------------------------------
const
  greekLower = {"alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ",
                "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν",
                "xi": "ξ", "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ",
                "upsilon": "υ", "phi": "φ", "varphi": "ϕ", "chi": "χ", "psi": "ψ", "omega": "ω"}
  greekUpper = {"Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ",
                "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω"}
  binSyms = {"times": "×", "cdot": "⋅", "pm": "±", "mp": "∓", "div": "÷", "ast": "∗", "star": "⋆", "circ": "∘",
             "bullet": "•", "cup": "∪", "cap": "∩", "vee": "∨", "wedge": "∧", "land": "∧", "lor": "∨", "oplus": "⊕",
             "otimes": "⊗", "ominus": "⊖", "odot": "⊙", "setminus": "∖", "uplus": "⊎", "sqcup": "⊔", "sqcap": "⊓"}
  relSyms = {"leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠", "approx": "≈", "equiv": "≡",
             "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝", "in": "∈", "ni": "∋", "notin": "∉", "subset": "⊂",
             "supset": "⊃", "subseteq": "⊆", "supseteq": "⊇", "ll": "≪", "gg": "≫", "to": "→", "rightarrow": "→",
             "leftarrow": "←", "gets": "←", "leftrightarrow": "↔", "Rightarrow": "⇒", "Leftarrow": "⇐",
             "Leftrightarrow": "⇔", "iff": "⇔", "implies": "⟹", "mapsto": "↦", "longrightarrow": "⟶",
             "longleftarrow": "⟵", "uparrow": "↑", "downarrow": "↓", "perp": "⊥", "parallel": "∥", "mid": "∣",
             "vdash": "⊢", "models": "⊨", "prec": "≺", "succ": "≻", "hookrightarrow": "↪",
             "twoheadrightarrow": "↠", "rightsquigarrow": "⇝", "nearrow": "↗", "searrow": "↘", "colon": ":",
             "rightleftharpoons": "⇌", "longmapsto": "⟼", "Longrightarrow": "⟹", "xrightarrow": "→"}
  ordSyms = {"infty": "∞", "partial": "∂", "nabla": "∇", "forall": "∀", "exists": "∃", "nexists": "∄",
             "emptyset": "∅", "varnothing": "∅", "neg": "¬", "lnot": "¬", "hbar": "ℏ", "ell": "ℓ", "Re": "ℜ",
             "Im": "ℑ", "aleph": "ℵ", "wp": "℘", "top": "⊤", "bot": "⊥", "angle": "∠", "triangle": "△",
             "dagger": "†", "ddagger": "‡", "ldots": "…", "dots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱",
             "degree": "°", "checkmark": "✓", "imath": "ı", "jmath": "ȷ", "square": "□", "Box": "□",
             "diamond": "◇", "surd": "√", "prime": "′", "S": "§", "P": "¶", "copyright": "©"}
  openSyms = {"langle": "⟨", "lfloor": "⌊", "lceil": "⌈"}
  closeSyms = {"rangle": "⟩", "rfloor": "⌋", "rceil": "⌉"}
  bigOps = {"sum": "∑", "prod": "∏", "coprod": "∐", "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
            "bigcup": "⋃", "bigcap": "⋂", "bigoplus": "⨁", "bigotimes": "⨂", "bigvee": "⋁", "bigwedge": "⋀"}
  funcNames = ["sin", "cos", "tan", "cot", "sec", "csc", "sinh", "cosh", "tanh", "arcsin", "arccos", "arctan", "log",
               "ln", "lg", "exp", "lim", "limsup", "liminf", "max", "min", "sup", "inf", "arg", "det", "dim", "gcd",
               "ker", "deg", "hom", "Pr", "argmax", "argmin", "softmax", "diag", "tr", "rank", "sgn", "mod"]
  limitFuncs = ["lim", "limsup", "liminf", "max", "min", "sup", "inf", "argmax", "argmin", "Pr", "det", "gcd"]
  spaceCmds = {",": 0.1667, ":": 0.2222, ";": 0.2778, "!": -0.1667, " ": 0.25, "quad": 1.0, "qquad": 2.0}
  accentCmds = ["hat", "widehat", "bar", "overline", "underline", "tilde", "widetilde", "vec", "dot", "ddot", "check",
                "breve", "acute", "grave", "overrightarrow"]

proc lookup(tbl: openArray[(string, string)], key: string): string =
  for (k, v) in tbl:
    if k == key: return v

proc isIn(tbl: openArray[(string, string)], key: string): bool =
  for (k, _) in tbl:
    if k == key: return true

# ---- parser -----------------------------------------------------------------------------------------
proc skipWs(p: var Parser) =
  while p.i < p.s.len and p.s[p.i] in {' ', '\t', '\n', '\r'}: inc p.i

proc peekCmd(p: Parser): string =
  ## Name of the command at the cursor ("" if the cursor is not on a backslash command).
  if p.i >= p.s.len or p.s[p.i] != '\\': return ""
  var j = p.i + 1
  while j < p.s.len and p.s[j] in Letters: inc j
  if j == p.i + 1 and j < p.s.len: return $p.s[j]
  p.s.substr(p.i + 1, j - 1)

proc sym(text: string, cls = cOrd, face = fcIt): M = M(kind: mSym, text: text, cls: cls, face: face)

proc rowOf(kids: seq[M]): M = M(kind: mRow, kids: kids)

proc parseSeq(p: var Parser, face: Face): M
proc parseScripted(p: var Parser, face: Face): M

proc parseAtom(p: var Parser, face: Face): M

proc parseArg(p: var Parser, face: Face): M =
  ## One TeX argument: a braced group or a single token (no scripts attach to an unbraced token).
  p.skipWs()
  if p.i >= p.s.len: mathError("missing argument")
  if p.s[p.i] == '{':
    inc p.i
    result = p.parseSeq(face)
    p.skipWs()
    if p.i >= p.s.len or p.s[p.i] != '}': mathError("missing }")
    inc p.i
  else:
    var j = p.i
    if p.s[j] == '\\':
      inc j
      while j < p.s.len and p.s[j] in Letters: inc j
      if j == p.i + 1 and j < p.s.len: inc j
    else:
      j += p.s.runeAt(j).size
    var sub = Parser(s: p.s.substr(p.i, j - 1), i: 0)
    result = sub.parseAtom(face)
    p.i = j

proc parseBraceText(p: var Parser): string =
  ## Raw text of a {...} group (nested braces kept), for \text and \operatorname.
  p.skipWs()
  if p.i >= p.s.len or p.s[p.i] != '{': mathError("expected {")
  inc p.i
  var depth = 1
  let st = p.i
  while p.i < p.s.len:
    if p.s[p.i] == '{': inc depth
    elif p.s[p.i] == '}':
      dec depth
      if depth == 0: break
    inc p.i
  if depth != 0: mathError("missing }")
  result = p.s.substr(st, p.i - 1)
  inc p.i

proc faceForCmd(name: string): Face =
  case name
  of "mathrm", "textrm", "text", "mbox", "operatorname": fcRm
  of "mathbf", "textbf": fcBf
  of "mathit", "textit": fcIt
  of "boldsymbol", "bm": fcBfIt
  of "mathsf", "textsf", "mathtt", "texttt": fcSf
  else: fcIt

type AlnumKind = enum akScript, akFraktur, akDouble

proc alnum(c: char, kind: AlnumKind): string =
  ## Unicode mathematical alphanumeric for a Latin letter (script / fraktur / double-struck), honouring the
  ## letterlike-symbol exceptions (ℬ ℰ ℱ ℋ ℐ ℒ ℳ ℛ ℭ ℌ ℑ ℜ ℨ ℂ ℍ ℕ ℙ ℚ ℝ ℤ ...).
  const scriptEx = {'B': 0x212C, 'E': 0x2130, 'F': 0x2131, 'H': 0x210B, 'I': 0x2110, 'L': 0x2112, 'M': 0x2133,
                    'R': 0x211B, 'e': 0x212F, 'g': 0x210A, 'o': 0x2134}
  const frakEx = {'C': 0x212D, 'H': 0x210C, 'I': 0x2111, 'R': 0x211C, 'Z': 0x2128}
  const dblEx = {'C': 0x2102, 'H': 0x210D, 'N': 0x2115, 'P': 0x2119, 'Q': 0x211A, 'R': 0x211D, 'Z': 0x2124}
  var code = 0
  for (k, v) in (case kind
                 of akScript: @scriptEx
                 of akFraktur: @frakEx
                 of akDouble: @dblEx):
    if k == c: code = v
  if code == 0:
    let (upper, lower, digit) = case kind
      of akScript: (0x1D49C, 0x1D4B6, 0)
      of akFraktur: (0x1D504, 0x1D51E, 0)
      of akDouble: (0x1D538, 0x1D552, 0x1D7D8)
    if c in 'A'..'Z': code = upper + (ord(c) - ord('A'))
    elif c in 'a'..'z': code = lower + (ord(c) - ord('a'))
    elif c in '0'..'9' and digit != 0: code = digit + (ord(c) - ord('0'))
  if code == 0: return $c
  $Rune(code)

proc mapLettersIn(m: M, kind: AlnumKind): M =
  if m.kind == mSym and m.text.len == 1:
    let r = alnum(m.text[0], kind)
    if r != m.text: return M(kind: mSym, text: r, cls: cOrd, face: fcMath)
    return m
  if m.kind == mRow:
    result = M(kind: mRow)
    for k in m.kids: result.kids.add mapLettersIn(k, kind)
    return
  m

proc parseCommand(p: var Parser, name: string, face: Face): M =
  if name in ["frac", "dfrac", "tfrac", "cfrac"]:
    let a = p.parseArg(face); let b = p.parseArg(face)
    return M(kind: mFrac, a: a, b: b)
  if name == "binom":
    let a = p.parseArg(face); let b = p.parseArg(face)
    return M(kind: mDelim, delimL: "(", delimR: ")", a: M(kind: mFrac, a: a, b: b, noRule: true))
  if name == "sqrt":
    var idx: M = nil
    p.skipWs()
    if p.i < p.s.len and p.s[p.i] == '[':
      inc p.i
      let st = p.i
      while p.i < p.s.len and p.s[p.i] != ']': inc p.i
      if p.i >= p.s.len: mathError("missing ] in \\sqrt")
      var sub = Parser(s: p.s.substr(st, p.i - 1), i: 0)
      idx = sub.parseSeq(face)
      inc p.i
    let arg = p.parseArg(face)
    return M(kind: mSqrt, a: arg, b: idx)
  if name in accentCmds:
    return M(kind: mAccent, text: name, a: p.parseArg(face))
  if name in ["mathrm", "mathbf", "mathit", "boldsymbol", "bm", "mathsf", "mathtt", "textrm", "textbf", "textit", "textsf", "texttt"]:
    return p.parseArg(faceForCmd(name))
  if name in ["text", "mbox"]:
    return M(kind: mText, text: p.parseBraceText(), face: fcRm)
  if name == "operatorname":
    return M(kind: mText, text: p.parseBraceText(), face: fcRm, cls: cOp)
  if name == "mathbb": return mapLettersIn(p.parseArg(fcBf), akDouble)
  if name in ["mathcal", "mathscr"]: return mapLettersIn(p.parseArg(fcIt), akScript)
  if name == "mathfrak": return mapLettersIn(p.parseArg(fcIt), akFraktur)
  if name in ["overset", "stackrel"]:
    let over = p.parseArg(face); let base = p.parseArg(face)
    return M(kind: mStack, a: base, b: over)
  if name == "underset":
    let under = p.parseArg(face); let base = p.parseArg(face)
    return M(kind: mStack, a: base, c: under)
  if name in ["xrightarrow", "xleftarrow", "xlongrightarrow"]:
    var under: M = nil
    p.skipWs()
    if p.i < p.s.len and p.s[p.i] == '[':
      inc p.i
      let st = p.i
      while p.i < p.s.len and p.s[p.i] != ']': inc p.i
      if p.i >= p.s.len: mathError("missing ] in \\" & name)
      var sub = Parser(s: p.s.substr(st, p.i - 1), i: 0)
      under = sub.parseSeq(face)
      inc p.i
    let over = p.parseArg(face)
    return M(kind: mArrow, text: (if name == "xleftarrow": "left" else: "right"), b: over, c: under)
  if name == "left":
    p.skipWs()
    var dl = ""
    if p.i >= p.s.len: mathError("\\left needs a delimiter")
    if p.s[p.i] == '\\':
      let c = p.peekCmd()
      p.i += 1 + c.len
      dl = case c
        of "{", "lbrace": "{"
        of "}", "rbrace": "}"
        of "langle": "⟨"
        of "rangle": "⟩"
        of "lfloor": "⌊"
        of "rfloor": "⌋"
        of "lceil": "⌈"
        of "rceil": "⌉"
        of "|", "Vert": "‖"
        of "vert": "|"
        else: mathError("unsupported delimiter \\" & c & " after \\left")
    else:
      dl = $p.s[p.i]; inc p.i
      if dl == ".": dl = ""
    let inner = p.parseSeq(face)
    if p.peekCmd() != "right": mathError("\\left without matching \\right")
    p.i += 6
    p.skipWs()
    var dr = ""
    if p.i >= p.s.len: mathError("\\right needs a delimiter")
    if p.s[p.i] == '\\':
      let c = p.peekCmd()
      p.i += 1 + c.len
      dr = case c
        of "{", "lbrace": "{"
        of "}", "rbrace": "}"
        of "langle": "⟨"
        of "rangle": "⟩"
        of "lfloor": "⌊"
        of "rfloor": "⌋"
        of "lceil": "⌈"
        of "rceil": "⌉"
        of "|", "Vert": "‖"
        of "vert": "|"
        else: mathError("unsupported delimiter \\" & c & " after \\right")
    else:
      dr = $p.s[p.i]; inc p.i
      if dr == ".": dr = ""
    return M(kind: mDelim, delimL: dl, delimR: dr, a: inner)
  if name in ["big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "displaystyle", "textstyle", "limits", "nolimits", "scriptstyle"]:
    return M(kind: mSpace, spaceEm: 0)
  if name == "begin":
    let env = p.parseBraceText()
    var cells: seq[seq[M]]
    var row: seq[M]
    while true:
      let cell = p.parseSeq(face)
      row.add cell
      p.skipWs()
      if p.i >= p.s.len: mathError("missing \\end{" & env & "}")
      if p.s[p.i] == '&':
        inc p.i
      elif p.s.substr(p.i, p.i + 1) == "\\\\":
        p.i += 2
        cells.add row; row = @[]
      elif p.peekCmd() == "end":
        p.i += 4
        discard p.parseBraceText()
        break
      else: mathError("unexpected text in \\begin{" & env & "}")
    if row.len > 1 or (row.len == 1 and row[0].kids.len > 0) or cells.len == 0: cells.add row
    let (l, r) = case env
      of "pmatrix": ("(", ")")
      of "bmatrix": ("[", "]")
      of "Bmatrix": ("{", "}")
      of "vmatrix": ("|", "|")
      of "Vmatrix": ("‖", "‖")
      of "cases": ("{", "")
      of "matrix", "smallmatrix", "array": ("", "")
      else: mathError("unsupported environment '" & env & "' (use matrix, pmatrix, bmatrix, Bmatrix, vmatrix, Vmatrix, cases)")
    return M(kind: mMatrix, cells: cells, delimL: l, delimR: r, leftAlign: env == "cases")
  # greek
  let gl = lookup(greekLower, name)
  if gl.len > 0: return sym(gl, cOrd, (if face == fcRm: fcRm elif face == fcBf: fcBf else: fcIt))
  let gu = lookup(greekUpper, name)
  if gu.len > 0: return sym(gu, cOrd, (if face == fcBf: fcBf else: fcRm))
  if isIn(binSyms, name): return sym(lookup(binSyms, name), cBin, fcRm)
  if isIn(relSyms, name): return sym(lookup(relSyms, name), cRel, fcRm)
  if isIn(ordSyms, name): return sym(lookup(ordSyms, name), cOrd, fcRm)
  if isIn(openSyms, name): return sym(lookup(openSyms, name), cOpen, fcRm)
  if isIn(closeSyms, name): return sym(lookup(closeSyms, name), cClose, fcRm)
  if isIn(bigOps, name):
    return M(kind: mBigOp, text: lookup(bigOps, name), glyph: true, limits: name notin ["int", "iint", "iiint", "oint"])
  if name in funcNames:
    if name in limitFuncs: return M(kind: mBigOp, text: name, glyph: false, limits: true)
    return M(kind: mText, text: name, face: fcRm, cls: cOp)
  case name
  of "{", "lbrace": return sym("{", cOpen, fcRm)
  of "}", "rbrace": return sym("}", cClose, fcRm)
  of "|", "Vert": return sym("‖", cOrd, fcRm)
  of "vert": return sym("|", cOrd, fcRm)
  of "%", "$", "&", "#", "_": return sym(name, cOrd, fcRm)
  of "backslash": return sym("\\", cOrd, fcRm)
  else: discard
  mathError("unknown command \\" & name)

proc spaceFor(name: string): float =
  for (k, v) in spaceCmds:
    if k == name: return v
  NaN

proc parseAtom(p: var Parser, face: Face): M =
  p.skipWs()
  if p.i >= p.s.len: mathError("unexpected end")
  let c = p.s[p.i]
  case c
  of '{':
    inc p.i
    result = p.parseSeq(face)
    p.skipWs()
    if p.i >= p.s.len or p.s[p.i] != '}': mathError("missing }")
    inc p.i
  of '\\':
    let name = p.peekCmd()
    if name.len == 0: mathError("dangling backslash")
    p.i += 1 + name.len
    let sp = spaceFor(name)
    if not sp.isNaN: return M(kind: mSpace, spaceEm: sp)
    result = p.parseCommand(name, face)
  of '0'..'9', '.':
    var st = p.i
    while p.i < p.s.len and p.s[p.i] in {'0'..'9', '.'}: inc p.i
    result = sym(p.s.substr(st, p.i - 1), cOrd, (if face == fcBf or face == fcBfIt: fcBf elif face == fcSf: fcSf else: fcRm))
  of 'a'..'z', 'A'..'Z':
    result = sym($c, cOrd, face)
    inc p.i
  of '+': inc p.i; result = sym("+", cBin, fcRm)
  of '-': inc p.i; result = sym("−", cBin, fcRm)
  of '*': inc p.i; result = sym("∗", cBin, fcRm)
  of '=': inc p.i; result = sym("=", cRel, fcRm)
  of '<': inc p.i; result = sym("<", cRel, fcRm)
  of '>': inc p.i; result = sym(">", cRel, fcRm)
  of ':': inc p.i; result = sym(":", cRel, fcRm)
  of '(', '[': inc p.i; result = sym($c, cOpen, fcRm)
  of ')', ']': inc p.i; result = sym($c, cClose, fcRm)
  of ',', ';': inc p.i; result = sym($c, cPunct, fcRm)
  of '/', '|', '!', '?', '@': inc p.i; result = sym($c, cOrd, fcRm)
  of '~': inc p.i; result = M(kind: mSpace, spaceEm: 0.25)
  of '\'': inc p.i; result = sym("′", cOrd, fcRm)
  else:
    # any other character (accented letters, Unicode symbols typed directly)
    let r = p.s.runeAt(p.i)
    let n = r.size
    result = sym(p.s.substr(p.i, p.i + n - 1), cOrd, (if r.isAlpha: face else: fcRm))
    p.i += n

proc parseScripted(p: var Parser, face: Face): M =
  var nucleus = p.parseAtom(face)
  var sub, sup: M = nil
  while true:
    p.skipWs()
    if p.i >= p.s.len: break
    let c = p.s[p.i]
    if c == '^':
      inc p.i
      let a = p.parseArg(face)
      sup = if sup.isNil: a else: rowOf(@[sup, a])
    elif c == '_':
      inc p.i
      sub = p.parseArg(face)
    elif c == '\'':
      inc p.i
      let pr = sym("′", cOrd, fcRm)
      sup = if sup.isNil: pr else: rowOf(@[sup, pr])
    else: break
  if sub.isNil and sup.isNil: return nucleus
  if nucleus.kind == mBigOp:
    nucleus.b = sub; nucleus.c = sup      # lower / upper limit
    return nucleus
  M(kind: mScript, a: nucleus, b: sub, c: sup)

proc parseSeq(p: var Parser, face: Face): M =
  var kids: seq[M]
  while true:
    p.skipWs()
    if p.i >= p.s.len: break
    let c = p.s[p.i]
    if c == '}' or c == '&': break
    if c == '\\':
      let n = p.peekCmd()
      if n in ["right", "end"] or p.s.substr(p.i, p.i + 1) == "\\\\": break
    kids.add p.parseScripted(face)
  rowOf(kids)

proc parseMath*(s: string): M =
  var p = Parser(s: s, i: 0)
  result = p.parseSeq(fcIt)
  p.skipWs()
  if p.i < p.s.len:
    mathError("unexpected '" & p.s.substr(p.i, min(p.s.len - 1, p.i + 9)) & "'")

# ---------------------------------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------------------------------
proc em(size: float): float {.inline.} = size * PtToPx

proc slotFor(f: Face): FontSlot =
  case f
  of fcIt: fsSerifItalic
  of fcRm: fsSerif
  of fcBf: fsSerifBold
  of fcBfIt: fsSerifBoldItalic
  of fcSf: fsSans
  of fcSfBf: fsSansBold
  of fcMath: fsMath

proc runesOf(s: string): seq[int] =
  for r in s.runes: result.add int(r)

proc pickSlot(text: string, want: FontSlot): FontSlot =
  ## The wanted slot if it has every glyph, else a face that does.
  var ok = true
  for c in runesOf(text):
    if c <= 32: continue
    if not glyphBoxOf(faceName(want), c).known: ok = false
  if ok: return want
  for alt in [fsSerif, fsMath, fsSans, fsSerifBold, fsSansBold, fsSerifItalic]:
    var all = true
    for c in runesOf(text):
      if c <= 32: continue
      if not glyphBoxOf(faceName(alt), c).known: all = false
    if all: return alt
  want

proc glyphRun(text: string, size: float, want: FontSlot): Box =
  let slot = pickSlot(text, want)
  let name = faceName(slot)
  result.w = textWidthIn(name, text, size)
  for c in runesOf(text):
    let g = glyphBoxOf(name, c)
    result.asc = max(result.asc, g.asc * size)
    result.desc = max(result.desc, g.desc * size)
  if result.asc == 0 and result.desc == 0:       # spaces only
    result.asc = 0.0
  result.items.add Item(kind: ikGlyph, x: 0, y: 0, text: text, size: size, slot: slot)

proc moved(b: Box, dx, dy: float): Box =
  ## dy > 0 moves down.
  result = b
  for it in result.items.mitems:
    it.x += dx; it.y += dy
    for c in it.path.mitems:
      c.p0.x += dx; c.p0.y += dy; c.p1.x += dx; c.p1.y += dy
      c.p2.x += dx; c.p2.y += dy; c.p3.x += dx; c.p3.y += dy
  result.asc -= dy
  result.desc += dy

proc put(dst: var Box, b: Box, dx: float, dy = 0.0) =
  ## Place `b` with its left edge at dx and its baseline dy below the destination baseline; grows asc/desc.
  let m = b.moved(dx, dy)
  dst.items.add m.items
  dst.asc = max(dst.asc, m.asc)
  dst.desc = max(dst.desc, m.desc)
  dst.w = max(dst.w, dx + b.w)

proc ruleItem(x, yTop, w, h: float): Item = Item(kind: ikRule, x: x, y: yTop, w: w, h: h)

proc pathItem(p: Path, lw: float): Item = Item(kind: ikPath, path: p, lw: lw)

proc scriptSize(size: float, level: int): float =
  if level <= 0: size * 0.72 else: size * 0.52

proc layoutM(m: M, size: float, level: int): Box

proc spacing(prev, cur: Cls, level: int): float =
  if level > 0: return 0.0
  if prev == cRel or cur == cRel: return 0.2778
  if prev == cBin or cur == cBin: return 0.2222
  if prev == cPunct: return 0.1667
  if (prev == cOp and cur in {cOrd, cOpen}) or (cur == cOp and prev in {cOrd, cClose}): return 0.1667
  0.0

proc clsOf(m: M): Cls =
  case m.kind
  of mSym: m.cls
  of mText: m.cls
  of mBigOp: cOp
  of mScript: clsOf(m.a)
  else: cOrd

proc layoutRow(m: M, size: float, level: int): Box =
  let e = em(size)
  var x = 0.0
  var prev = cOrd
  var havePrev = false
  # resolve binary operators that are really unary (start of a group, after an operator / relation / open ...)
  var classes: seq[Cls]
  for i, k in m.kids:
    var c = clsOf(k)
    if c == cBin:
      let prevCls = if i == 0: cOpen else: classes[i - 1]
      let isLast = i == m.kids.high
      if prevCls in {cBin, cRel, cOpen, cPunct, cOp} or isLast: c = cOrd
    classes.add c
  for i, k in m.kids:
    if k.kind == mSpace:
      x += k.spaceEm * e
      continue
    let b = layoutM(k, size, level)
    let c = classes[i]
    if havePrev: x += spacing(prev, c, level) * e
    result.put(b, x)
    x += b.w
    prev = c; havePrev = true
  result.w = x

proc delimWidth(d: string, e: float): float =
  case d
  of "(", ")", "[", "]", "⟨", "⟩", "⌊", "⌋", "⌈", "⌉": 0.34 * e
  of "{", "}": 0.42 * e
  of "|": 0.2 * e
  of "‖": 0.32 * e
  else: 0.0

proc delimBox(d: string, e: float, yTop, yBot: float, size: float): Box =
  ## Delimiter spanning yTop..yBot (y down, relative to the baseline). Uses the font glyph when the content is
  ## short and a stroked path when it has to stretch.
  if d.len == 0: return
  let w = delimWidth(d, e)
  let H = yBot - yTop
  result.w = w
  result.asc = -yTop; result.desc = yBot
  if H <= 1.45 * e:
    let g = glyphRun(d, size, fsSerif)
    let cy = (yTop + yBot) / 2
    # centre the glyph's ink on the span, and keep its advance as the width
    let inkMid = (g.desc - g.asc) / 2          # y of the ink centre (down-positive) relative to baseline
    var b = g.moved(0, cy - inkMid)
    b.w = max(w, g.w)
    return b
  let lw = 0.06 * e
  let mid = (yTop + yBot) / 2
  var path: Path
  let L = 0.18 * w; let R = 0.82 * w
  case d
  of "(": path = @[cubic(pt(R, yTop), pt(0.05 * w, yTop + 0.28 * H), pt(0.05 * w, yBot - 0.28 * H), pt(R, yBot))]
  of ")": path = @[cubic(pt(L, yTop), pt(0.95 * w, yTop + 0.28 * H), pt(0.95 * w, yBot - 0.28 * H), pt(L, yBot))]
  of "[": path = polyline(@[pt(R, yTop), pt(L, yTop), pt(L, yBot), pt(R, yBot)])
  of "]": path = polyline(@[pt(L, yTop), pt(R, yTop), pt(R, yBot), pt(L, yBot)])
  of "|": path = polyline(@[pt(w / 2, yTop), pt(w / 2, yBot)])
  of "‖": path = polyline(@[pt(0.3 * w, yTop), pt(0.3 * w, yBot)]) & polyline(@[pt(0.7 * w, yTop), pt(0.7 * w, yBot)])
  of "⟨": path = polyline(@[pt(R, yTop), pt(L, mid), pt(R, yBot)])
  of "⟩": path = polyline(@[pt(L, yTop), pt(R, mid), pt(L, yBot)])
  of "⌊": path = polyline(@[pt(L, yTop), pt(L, yBot), pt(R, yBot)])
  of "⌋": path = polyline(@[pt(R, yTop), pt(R, yBot), pt(L, yBot)])
  of "⌈": path = polyline(@[pt(L, yBot), pt(L, yTop), pt(R, yTop)])
  of "⌉": path = polyline(@[pt(R, yBot), pt(R, yTop), pt(L, yTop)])
  of "{":
    let k = 0.1 * H
    path = @[cubic(pt(0.85 * w, yTop), pt(0.55 * w, yTop), pt(0.5 * w, yTop + 0.06 * H), pt(0.5 * w, yTop + 0.18 * H)),
             lineCubic(pt(0.5 * w, yTop + 0.18 * H), pt(0.5 * w, mid - k)),
             cubic(pt(0.5 * w, mid - k), pt(0.5 * w, mid - 0.03 * H), pt(0.3 * w, mid), pt(0.1 * w, mid)),
             cubic(pt(0.1 * w, mid), pt(0.3 * w, mid), pt(0.5 * w, mid + 0.03 * H), pt(0.5 * w, mid + k)),
             lineCubic(pt(0.5 * w, mid + k), pt(0.5 * w, yBot - 0.18 * H)),
             cubic(pt(0.5 * w, yBot - 0.18 * H), pt(0.5 * w, yBot - 0.06 * H), pt(0.55 * w, yBot), pt(0.85 * w, yBot))]
  of "}":
    let k = 0.1 * H
    path = @[cubic(pt(0.15 * w, yTop), pt(0.45 * w, yTop), pt(0.5 * w, yTop + 0.06 * H), pt(0.5 * w, yTop + 0.18 * H)),
             lineCubic(pt(0.5 * w, yTop + 0.18 * H), pt(0.5 * w, mid - k)),
             cubic(pt(0.5 * w, mid - k), pt(0.5 * w, mid - 0.03 * H), pt(0.7 * w, mid), pt(0.9 * w, mid)),
             cubic(pt(0.9 * w, mid), pt(0.7 * w, mid), pt(0.5 * w, mid + 0.03 * H), pt(0.5 * w, mid + k)),
             lineCubic(pt(0.5 * w, mid + k), pt(0.5 * w, yBot - 0.18 * H)),
             cubic(pt(0.5 * w, yBot - 0.18 * H), pt(0.5 * w, yBot - 0.06 * H), pt(0.45 * w, yBot), pt(0.15 * w, yBot))]
  else: discard
  result.items.add pathItem(path, lw)

proc layoutDelim(m: M, size: float, level: int): Box =
  let e = em(size)
  let inner = layoutM(m.a, size, level)
  let axis = 0.25 * e
  let half = max(inner.asc - axis, inner.desc + axis) + 0.08 * e
  let top = -(axis + half)
  let bot = -(axis - half)
  let l = delimBox(m.delimL, e, top, bot, size)
  let r = delimBox(m.delimR, e, top, bot, size)
  var x = 0.0
  result.put(l, 0)
  x = l.w + (if m.delimL.len > 0: 0.04 * e else: 0.0)
  result.put(inner, x)
  x += inner.w + (if m.delimR.len > 0: 0.04 * e else: 0.0)
  result.put(r, x)
  result.w = x + r.w
  result.asc = max(result.asc, inner.asc); result.desc = max(result.desc, inner.desc)

proc layoutFrac(m: M, size: float, level: int): Box =
  let e = em(size)
  let fs = if level == 0: size * 0.88 else: scriptSize(size, level)
  let n = layoutM(m.a, fs, level + (if level == 0: 0 else: 1))
  let d = layoutM(m.b, fs, level + (if level == 0: 0 else: 1))
  let axis = 0.25 * e
  let rule = if m.noRule: 0.0 else: max(0.9, 0.055 * e)
  let gap = 0.13 * e
  let w = max(n.w, d.w) + 0.2 * e
  let numShift = axis + rule / 2 + gap + n.desc
  let denShift = d.asc + gap + rule / 2 - axis
  result.put(n, (w - n.w) / 2, -numShift)
  result.put(d, (w - d.w) / 2, denShift)
  if rule > 0: result.items.add ruleItem(0.05 * e, -(axis + rule / 2), w - 0.1 * e, rule)
  result.w = w

proc layoutSqrt(m: M, size: float, level: int): Box =
  let e = em(size)
  let a = layoutM(m.a, size, level)
  let lw = max(0.9, 0.055 * e)
  let cl = 0.14 * e
  let yTop = -(a.asc + cl + lw / 2)
  let yBot = max(a.desc, 0.0) + 0.04 * e
  let span = yBot - yTop
  var idx: Box
  var idxShift = 0.0
  if not m.b.isNil:
    idx = layoutM(m.b, scriptSize(size, 1) * 0.85, 2)
    idxShift = max(0.0, idx.w - 0.28 * e)
  let rw = 0.62 * e
  let x0 = idxShift
  let endX = x0 + rw + a.w + 0.1 * e
  let path = polyline(@[pt(x0 + 0.02 * e, yTop + 0.60 * span), pt(x0 + 0.13 * e, yTop + 0.54 * span),
                        pt(x0 + 0.30 * e, yBot), pt(x0 + 0.58 * e, yTop), pt(endX, yTop)])
  result.items.add pathItem(path, lw)
  result.put(a, x0 + rw, 0)
  if not m.b.isNil: result.put(idx, max(0.0, x0 - idx.w + 0.34 * e), yTop + 0.38 * span - 0.0)
  result.w = endX
  result.asc = max(result.asc, -yTop + lw)
  result.desc = max(result.desc, yBot)

proc layoutScript(m: M, size: float, level: int): Box =
  let e = em(size)
  let base = layoutM(m.a, size, level)
  let ss = scriptSize(size, level)
  let es = em(ss)
  let sup = if m.c.isNil: Box() else: layoutM(m.c, ss, level + 1)
  let sub = if m.b.isNil: Box() else: layoutM(m.b, ss, level + 1)
  var supShift, subShift = 0.0
  if not m.c.isNil:
    supShift = max(0.42 * e, base.asc - 0.39 * es)
    supShift = max(supShift, sup.desc + 0.22 * e)
  if not m.b.isNil:
    subShift = max(0.16 * e, base.desc + 0.06 * e)
    if m.c.isNil: subShift = max(subShift, sub.asc - 0.80 * e * 0.8)
  if not m.c.isNil and not m.b.isNil:
    let gap = (supShift - sup.desc) - (sub.asc - subShift)
    let need = 0.16 * e
    if gap < need: subShift += need - gap
  # italic correction: a slanted base letter leans into its superscript
  var ic = 0.0
  if m.a.kind == mSym and m.a.face in {fcIt, fcBfIt}: ic = 0.05 * e
  let x = base.w + 0.02 * e
  result.put(base, 0)
  if not m.c.isNil: result.put(sup, x + ic, -supShift)
  if not m.b.isNil: result.put(sub, x, subShift)
  result.w = x + max(sup.w + ic, sub.w) + 0.05 * e

proc layoutBigOp(m: M, size: float, level: int): Box =
  let e = em(size)
  let axis = 0.25 * e
  let ss = scriptSize(size, level)
  let isInt = m.glyph and m.text in ["∫", "∬", "∭", "∮"]
  var op: Box
  if m.glyph:
    let gs = size * (if isInt: 1.55 else: 1.4)
    op = glyphRun(m.text, gs, fsSerif)
    # centre the big glyph on the math axis
    let centre = (op.asc - op.desc) / 2
    op = op.moved(0, centre - axis)
  else:
    op = glyphRun(m.text, size, fsSerif)
  let lower = if m.b.isNil: Box() else: layoutM(m.b, ss, level + 1)
  let upper = if m.c.isNil: Box() else: layoutM(m.c, ss, level + 1)
  if m.limits:
    let w = max(op.w, max(lower.w, upper.w))
    result.put(op, (w - op.w) / 2)
    var topY = op.asc
    var botY = op.desc
    if not m.c.isNil:
      result.put(upper, (w - upper.w) / 2, -(topY + 0.12 * e + upper.desc))
    if not m.b.isNil:
      result.put(lower, (w - lower.w) / 2, botY + 0.12 * e + lower.asc)
    result.w = w + 0.04 * e
  else:
    # integrals: limits sit to the right, slightly over / under the glyph
    result.put(op, 0)
    let x = op.w + 0.02 * e + (if isInt: 0.16 * e else: 0.0)
    if not m.c.isNil: result.put(upper, x, -(op.asc - upper.desc - 0.02 * e))
    if not m.b.isNil: result.put(lower, x - (if isInt: 0.28 * e else: 0.0), op.desc - lower.asc + 0.02 * e)
    result.w = x + max(upper.w, lower.w) + 0.04 * e

proc layoutAccent(m: M, size: float, level: int): Box =
  let e = em(size)
  let body = layoutM(m.a, size, level)
  result.put(body, 0)
  result.w = body.w
  let lw = max(0.8, 0.05 * e)
  let cx = body.w / 2 + (if m.a.kind == mSym and m.a.face in {fcIt, fcBfIt}: 0.05 * e else: 0.0)
  let w = clamp(body.w * 0.9, 0.55 * e, 4.0 * e)
  let hw = w / 2
  case m.text
  of "underline":
    let y = body.desc + 0.12 * e
    result.items.add ruleItem(0, y, body.w, lw)
    result.desc = y + lw
    return
  of "bar", "overline":
    let y = -(body.asc + 0.12 * e + lw)
    result.items.add ruleItem(0, y, body.w, lw)
    result.asc = -y
    return
  else: discard
  let base = -(max(body.asc, 0.5 * e) + 0.10 * e)       # baseline of the accent mark (y down)
  var top = base
  case m.text
  of "hat", "widehat":
    let h = 0.15 * e
    result.items.add pathItem(polyline(@[pt(cx - hw * 0.8, base), pt(cx, base - h), pt(cx + hw * 0.8, base)]), lw)
    top = base - h
  of "check":
    let h = 0.15 * e
    result.items.add pathItem(polyline(@[pt(cx - hw * 0.8, base - h), pt(cx, base), pt(cx + hw * 0.8, base - h)]), lw)
    top = base - h
  of "tilde", "widetilde":
    let h = 0.1 * e
    let a = pt(cx - hw, base); let b = pt(cx + hw, base - 0.03 * e)
    result.items.add pathItem(@[cubic(a, pt(cx - hw * 0.4, base - 2.2 * h), pt(cx - hw * 0.1, base + 1.2 * h), pt(cx, base - 0.5 * h)),
                                cubic(pt(cx, base - 0.5 * h), pt(cx + hw * 0.1, base - 1.9 * h), pt(cx + hw * 0.4, base - 0.2 * h), b)], lw)
    top = base - 0.22 * e
  of "vec", "overrightarrow":
    let aw = if m.text == "vec": min(w, 0.7 * e) else: w
    let x0 = cx - aw / 2; let x1 = cx + aw / 2
    result.items.add pathItem(polyline(@[pt(x0, base), pt(x1, base)]), lw)
    result.items.add pathItem(polyline(@[pt(x1 - 0.13 * e, base - 0.08 * e), pt(x1, base), pt(x1 - 0.13 * e, base + 0.08 * e)]), lw)
    top = base - 0.09 * e
  of "dot":
    result.items.add Item(kind: ikDot, x: cx, y: base - 0.03 * e, w: 0.05 * e)
    top = base - 0.09 * e
  of "ddot":
    result.items.add Item(kind: ikDot, x: cx - 0.12 * e, y: base - 0.03 * e, w: 0.05 * e)
    result.items.add Item(kind: ikDot, x: cx + 0.12 * e, y: base - 0.03 * e, w: 0.05 * e)
    top = base - 0.09 * e
  of "breve":
    result.items.add pathItem(@[cubic(pt(cx - hw * 0.7, base - 0.12 * e), pt(cx - hw * 0.4, base + 0.06 * e), pt(cx + hw * 0.4, base + 0.06 * e), pt(cx + hw * 0.7, base - 0.12 * e))], lw)
    top = base - 0.14 * e
  of "acute":
    result.items.add pathItem(polyline(@[pt(cx - 0.05 * e, base), pt(cx + 0.08 * e, base - 0.16 * e)]), lw)
    top = base - 0.17 * e
  of "grave":
    result.items.add pathItem(polyline(@[pt(cx + 0.05 * e, base), pt(cx - 0.08 * e, base - 0.16 * e)]), lw)
    top = base - 0.17 * e
  else: discard
  result.asc = max(result.asc, -top)

proc layoutStack(m: M, size: float, level: int): Box =
  let e = em(size)
  let base = layoutM(m.a, size, level)
  let ss = scriptSize(size, level)
  let over = if m.b.isNil: Box() else: layoutM(m.b, ss, level + 1)
  let under = if m.c.isNil: Box() else: layoutM(m.c, ss, level + 1)
  let w = max(base.w, max(over.w, under.w))
  result.put(base, (w - base.w) / 2)
  if not m.b.isNil: result.put(over, (w - over.w) / 2, -(base.asc + 0.1 * e + over.desc))
  if not m.c.isNil: result.put(under, (w - under.w) / 2, base.desc + 0.1 * e + under.asc)
  result.w = w

proc layoutArrow(m: M, size: float, level: int): Box =
  let e = em(size)
  let ss = scriptSize(size, level)
  let over = layoutM(m.b, ss, level + 1)
  let under = if m.c.isNil: Box() else: layoutM(m.c, ss, level + 1)
  let w = max(max(over.w, under.w) + 0.9 * e, 1.7 * e)
  let axis = 0.25 * e
  let y = -axis
  let lw = max(0.9, 0.055 * e)
  let (x0, x1) = if m.text == "left": (w - 0.05 * e, 0.05 * e) else: (0.05 * e, w - 0.05 * e)
  let dir = if m.text == "left": -1.0 else: 1.0
  result.items.add pathItem(polyline(@[pt(x0, y), pt(x1, y)]), lw)
  result.items.add pathItem(polyline(@[pt(x1 - dir * 0.2 * e, y - 0.1 * e), pt(x1, y), pt(x1 - dir * 0.2 * e, y + 0.1 * e)]), lw)
  result.put(over, (w - over.w) / 2, -(axis + 0.12 * e + over.desc))
  if not m.c.isNil: result.put(under, (w - under.w) / 2, -axis + 0.12 * e + under.asc + 0.04 * e)
  result.w = w
  result.asc = max(result.asc, axis + 0.1 * e)
  result.desc = max(result.desc, 0.0)

proc layoutMatrix(m: M, size: float, level: int): Box =
  let e = em(size)
  let rows = m.cells.len
  var cols = 0
  for r in m.cells: cols = max(cols, r.len)
  var cell: seq[seq[Box]]
  var colW = newSeq[float](cols)
  var rowA = newSeq[float](rows)
  var rowD = newSeq[float](rows)
  for i, r in m.cells:
    var line: seq[Box]
    for j, c in r:
      let b = layoutM(c, size, level)
      line.add b
      colW[j] = max(colW[j], b.w)
      rowA[i] = max(rowA[i], b.asc); rowD[i] = max(rowD[i], b.desc)
    cell.add line
    rowA[i] = max(rowA[i], 0.7 * e); rowD[i] = max(rowD[i], 0.2 * e)
  let rowGap = 0.35 * e
  let colGap = 1.0 * e
  var total = rowGap * float(max(0, rows - 1))
  for i in 0 ..< rows: total += rowA[i] + rowD[i]
  let axis = 0.25 * e
  let topY = -(axis + total / 2)                  # y (down) of the top edge of the matrix
  var inner: Box
  var x = 0.0
  var colX = newSeq[float](cols)
  for j in 0 ..< cols:
    colX[j] = x
    x += colW[j] + (if j < cols - 1: colGap else: 0.0)
  inner.w = x
  var y = topY
  for i in 0 ..< rows:
    let base = y + rowA[i]
    for j, b in cell[i]:
      let dx = if m.leftAlign: colX[j] else: colX[j] + (colW[j] - b.w) / 2
      inner.put(b, dx, base)
    y += rowA[i] + rowD[i] + rowGap
  inner.asc = max(inner.asc, -topY); inner.desc = max(inner.desc, topY + total)
  let pad = 0.12 * e
  let top = topY - pad; let bot = topY + total + pad
  let l = delimBox(m.delimL, e, top, bot, size)
  let r = delimBox(m.delimR, e, top, bot, size)
  result.put(l, 0)
  let x0 = l.w + 0.1 * e
  result.put(inner, x0)
  result.put(r, x0 + inner.w + 0.1 * e)
  result.w = x0 + inner.w + 0.1 * e + r.w
  result.asc = max(result.asc, -top); result.desc = max(result.desc, bot)

proc layoutM(m: M, size: float, level: int): Box =
  if m.isNil: return
  case m.kind
  of mSym:
    let slot = slotFor(m.face)
    result = glyphRun(m.text, size, slot)
  of mText:
    var txt = m.text
    # \text keeps its spaces; layout as a single run
    var want = slotFor(m.face)
    result = glyphRun(txt, size, want)
  of mRow: result = layoutRow(m, size, level)
  of mFrac: result = layoutFrac(m, size, level)
  of mSqrt: result = layoutSqrt(m, size, level)
  of mScript: result = layoutScript(m, size, level)
  of mBigOp: result = layoutBigOp(m, size, level)
  of mAccent: result = layoutAccent(m, size, level)
  of mSpace: result.w = m.spaceEm * em(size)
  of mDelim: result = layoutDelim(m, size, level)
  of mMatrix: result = layoutMatrix(m, size, level)
  of mArrow: result = layoutArrow(m, size, level)
  of mStack: result = layoutStack(m, size, level)

proc typesetMath*(latex: string, size: float): Box =
  ## Parse and lay out one math expression (raises ValueError with a readable message on bad input).
  if not mathBackend.isNil: return mathBackend(latex, size)
  layoutM(parseMath(latex), size, 0)

proc checkMath*(latex: string): string =
  ## "" if the expression parses, else the error message.
  try:
    discard parseMath(latex)
  except ValueError as e:
    return e.msg
  ""

proc allSymbolTexts*(): seq[string] =
  ## Every glyph string the symbol tables can produce (used by tests to prove font coverage).
  for tbl in [@greekLower, @greekUpper, @binSyms, @relSyms, @ordSyms, @openSyms, @closeSyms, @bigOps]:
    for (_, v) in tbl: result.add v
