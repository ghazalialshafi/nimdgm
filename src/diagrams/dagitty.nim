# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## dagitty importer: reads the graph syntax of dagitty.net / the R package `dagitty` and draws it.
##
##   dag G {
##     bb="-1,-1,1,1"
##     X [exposure, pos="-1,0"]
##     Y [outcome, pos="1,0"]
##     U [latent, pos="0,-1"]
##     Z [pos="0,1"]
##     X -> Y
##     U -> X <-> Z
##     Z -> {X Y}
##   }
##
## Supported: `dag` graphs; statements are separated by whitespace (as in dagitty); node attributes exposure/outcome/
## latent/adjusted/selected (and their one-letter forms e o l a s), `label="..."`, `pos="x,y"`; edges `->` `<-` `<->`
## `--`; chains `A -> B -> C`; groups `X -> {A B}`; quoted names; `#` and `//` comments.
## Not supported (clear error): pdag/mag/pag syntax with partially directed marks (`@->` ...).
## Roles: exposure, outcome, latent, adjusted (selected = adjusted with an "S" tag) map to the diagram's roles; the rest are
## `observed`. If EVERY node has a `pos`, the author's layout is used (dagitty's y axis points down); otherwise the layered
## layout places the nodes.
import std/[strutils, options, tables, math]
import ../core/[ir, geometry]
import plugin

type
  TK = enum tId, tStr, tOp, tLBrace, tRBrace, tLBrack, tRBrack, tEq, tComma, tSemi, tEnd
  Tok = object
    kind: TK
    text: string
    line: int

  DNode = object
    id: string
    attrs: seq[(string, string)]

proc fail(line: int, msg: string) {.noreturn.} =
  raise newException(ValueError, "dagitty line " & $line & ": " & msg)

const dagOps = ["<->", "@->", "<-@", "--@", "@--", "@-@", "->", "<-", "--"]

proc isIdChar(c: char): bool = c in {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '_', '.'}

proc tokenize(s: string): seq[Tok] =
  var i = 0
  var line = 1
  while i < s.len:
    let c = s[i]
    if c == '\n': inc line; inc i
    elif c in {' ', '\t', '\r'}: inc i
    elif c == '#' or (c == '/' and i + 1 < s.len and s[i + 1] == '/'):
      while i < s.len and s[i] != '\n': inc i
    elif c == '/' and i + 1 < s.len and s[i + 1] == '*':
      i += 2
      while i + 1 < s.len and not (s[i] == '*' and s[i + 1] == '/'):
        if s[i] == '\n': inc line
        inc i
      i += 2
    elif c == '"':
      inc i
      var t = ""
      while true:
        if i >= s.len: fail(line, "unterminated string")
        if s[i] == '\\' and i + 1 < s.len and s[i + 1] == '"': t.add '"'; i += 2
        elif s[i] == '"': inc i; break
        else:
          if s[i] == '\n': inc line
          t.add s[i]; inc i
      result.add Tok(kind: tStr, text: t, line: line)
    elif c == '{': result.add Tok(kind: tLBrace, text: "{", line: line); inc i
    elif c == '}': result.add Tok(kind: tRBrace, text: "}", line: line); inc i
    elif c == '[': result.add Tok(kind: tLBrack, text: "[", line: line); inc i
    elif c == ']': result.add Tok(kind: tRBrack, text: "]", line: line); inc i
    elif c == '=': result.add Tok(kind: tEq, text: "=", line: line); inc i
    elif c == ',': result.add Tok(kind: tComma, text: ",", line: line); inc i
    elif c == ';': result.add Tok(kind: tSemi, text: ";", line: line); inc i
    else:
      var matched = false
      for o in dagOps:
        if s.continuesWith(o, i):
          result.add Tok(kind: tOp, text: o, line: line); i += o.len; matched = true; break
      if matched: continue
      if isIdChar(c) or (c == '-' and i + 1 < s.len and s[i + 1] in {'0' .. '9', '.'}):
        var j = i
        if s[j] == '-': inc j
        while j < s.len and isIdChar(s[j]): inc j
        result.add Tok(kind: tId, text: s[i ..< j], line: line)
        i = j
      else: fail(line, "unexpected character '" & $c & "'")
  result.add Tok(kind: tEnd, text: "end of input", line: line)

proc roleOf(attrs: seq[(string, string)]): tuple[role: NodeRole, selected: bool] =
  result.role = nrObserved
  var exposure, outcome, latent, adjusted = false
  for (k, _) in attrs:
    case k.toLowerAscii
    of "exposure", "e", "source": exposure = true
    of "outcome", "o", "target": outcome = true
    of "latent", "l", "unobserved", "u": latent = true
    of "adjusted", "a": adjusted = true
    of "selected", "s": result.selected = true; adjusted = true
    else: discard
  if exposure: result.role = nrExposure
  elif outcome: result.role = nrOutcome
  elif latent: result.role = nrLatent
  elif adjusted: result.role = nrAdjusted

proc parseDagitty*(input: string): GraphIR =
  let toks = tokenize(input)
  var p = 0
  proc peek(): Tok = toks[p]
  proc next(): Tok =
    result = toks[p]
    if p < toks.high: inc p

  # header
  let head = next()
  if head.kind != tId or head.text.toLowerAscii notin ["dag", "pdag", "mag", "pag"]:
    fail(head.line, "expected 'dag { ... }'")
  if head.text.toLowerAscii != "dag":
    fail(head.line, "only 'dag' graphs are supported (found '" & head.text & "'); pdag/mag/pag need partially directed edge marks")
  var title = ""
  if peek().kind in {tId, tStr}: title = next().text
  if next().kind != tLBrace: fail(toks[p - 1].line, "expected '{' after 'dag'")

  var nodes: seq[DNode]
  var index = initTable[string, int]()
  var edges: seq[(string, string, string, int)]       # source, target, op (normalised), line
  proc nodeIdx(id: string): int =
    if id notin index:
      index[id] = nodes.len
      nodes.add DNode(id: id)
    index[id]

  proc parseAttrs(): seq[(string, string)] =
    ## `[` already consumed
    while true:
      let t = next()
      case t.kind
      of tRBrack: return
      of tComma, tSemi: discard
      of tId, tStr:
        if peek().kind == tEq:
          discard next()
          let v = next()
          if v.kind notin {tId, tStr}: fail(v.line, "expected a value after '" & t.text & "='")
          result.add (t.text, v.text)
        else: result.add (t.text, "")
      else: fail(t.line, "unexpected '" & t.text & "' in an attribute list")

  proc parseOperand(): seq[string] =
    let t = next()
    case t.kind
    of tId, tStr: result.add t.text
    of tLBrace:
      while peek().kind != tRBrace:
        let u = next()
        if u.kind in {tId, tStr}: result.add u.text
        elif u.kind in {tComma, tSemi}: discard
        else: fail(u.line, "expected a node name inside { }, got '" & u.text & "'")
      discard next()
    else: fail(t.line, "expected a node name, got '" & t.text & "'")

  proc parseStatements(closeWith: TK) =
    while peek().kind != closeWith:
      let t = peek()
      if t.kind == tEnd: fail(t.line, "missing closing '}'")
      if t.kind in {tSemi, tComma}: discard next(); continue
      # key = value  (bb="...")
      if t.kind in {tId, tStr} and toks[p + 1].kind == tEq:
        discard next(); discard next()
        let v = next()
        if v.kind notin {tId, tStr}: fail(v.line, "expected a value after '='")
        continue
      let first = parseOperand()
      if peek().kind == tOp:
        var chain = @[first]
        var ops: seq[(string, int)]
        while peek().kind == tOp:
          let o = next()
          ops.add (o.text, o.line)
          chain.add parseOperand()
        var eattrs: seq[(string, string)]
        if peek().kind == tLBrack:
          discard next()
          eattrs = parseAttrs()
        for i, (op, line) in ops:
          if op in ["@->", "<-@", "--@", "@--", "@-@"]:
            fail(line, "edge mark '" & op & "' (partially directed edge) is not supported; only ->, <-, <-> and -- are")
          for a in chain[i]:
            for b in chain[i + 1]:
              discard nodeIdx(a); discard nodeIdx(b)
              edges.add (a, b, op, line)
      else:
        var attrs: seq[(string, string)]
        if peek().kind == tLBrack:
          discard next()
          attrs = parseAttrs()
        for id in first:
          let k = nodeIdx(id)
          nodes[k].attrs.add attrs
  parseStatements(tRBrace)
  discard next()                                   # the closing brace
  if peek().kind != tEnd: fail(peek().line, "unexpected text after the closing '}'")

  result = newGraph(title)
  result.direction = dirTB
  var pos: Table[string, Pt]
  for dn in nodes:
    let (role, selected) = roleOf(dn.attrs)
    let n = newNode(dn.id, "", role)
    for (k, v) in dn.attrs:
      case k.toLowerAscii
      of "label": n.title = v
      of "pos":
        let parts = v.split(',')
        if parts.len == 2:
          try: pos[dn.id] = pt(parseFloat(parts[0].strip), parseFloat(parts[1].strip))
          except ValueError: raise newException(ValueError, "dagitty: bad pos=\"" & v & "\" on node '" & dn.id & "'")
      else: discard
    if selected: n.style.badge = "S"
    result.nodes.add n
  for (a, b, op, _) in edges:
    case op
    of "->": result.edges.add newEdge(a, b, etDirected)
    of "<-": result.edges.add newEdge(b, a, etDirected)
    of "<->": result.edges.add newEdge(a, b, etBidirectional)
    of "--": result.edges.add newEdge(a, b, etUndirected)
    else: discard
  # honour the author's coordinates only when every node has one
  if result.nodes.len >= 2 and pos.len == result.nodes.len:
    var dmin = 1e30
    for i in 0 ..< result.nodes.len:
      for j in i + 1 ..< result.nodes.len:
        let a = pos[result.nodes[i].id]
        let b = pos[result.nodes[j].id]
        dmin = min(dmin, sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2))
    if dmin > 1e-9:
      let scale = 140.0 / dmin
      for n in result.nodes:
        let q = pos[n.id]
        n.fixed = some(pt(q.x * scale, q.y * scale))
  result.legend = true
  result.validate()

proc detectDagitty*(input: string): bool =
  ## `dag`, `pdag`, `mag` or `pag`, an optional name, then '{'  (comments and blank lines may come first)
  try:
    let toks = tokenize(input)
    if toks.len < 3: return false
    if toks[0].kind != tId or toks[0].text.toLowerAscii notin ["dag", "pdag", "mag", "pag"]: return false
    if toks[1].kind == tLBrace: return true
    toks.len > 2 and toks[1].kind in {tId, tStr} and toks[2].kind == tLBrace
  except ValueError:
    false

registerPlugin(DiagramPlugin(name: "dagitty", detect: detectDagitty, parse: parseDagitty, postLayout: nil))
