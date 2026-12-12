# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Shared lexer for the line-oriented DSLs (native diagrams, `network` plugin): tokens, strings with LaTeX-safe
## escapes, `key=value` attributes, edge operators, and the small value parsers that report line numbers.
import std/[strutils, options, tables]
import ../engine/color

type
  TokKind* = enum tkWord, tkString, tkAttr, tkLBrace, tkRBrace, tkOp, tkEol, tkComma
  Tok* = object
    kind*: TokKind
    text*: string         ## word / string / operator text
    key*, val*: string    ## for tkAttr
    line*: int


proc fail*(line: int, msg: string) {.noreturn.} =
  raise newException(ValueError, "line " & $line & ": " & msg)

const ops* = ["<->", "-->", "..>", "==", "->", "-|", "--"]

proc opAt*(s: string, i: int): string =
  for o in ops:
    if i + o.len <= s.len and s.substr(i, i + o.len - 1) == o: return o

proc readString(s: string, i: var int, line: int): string =
  ## s[i] == '"'. Escapes: \n \t \" \\ ; inside $math$ every backslash is kept for LaTeX; `\$` stays a literal-dollar escape.
  inc i
  var inMath = false
  while true:
    if i >= s.len or s[i] == '\n': fail(line, "unterminated string")
    case s[i]
    of '"': inc i; return
    of '$':
      if inMath: inMath = false
      else:
        # math starts only if a closing $ follows inside this literal
        var j = i + 1
        while j < s.len and s[j] != '\n' and s[j] != '"':
          if s[j] == '\\' and j + 1 < s.len: j += 2; continue
          if s[j] == '$': inMath = true; break
          inc j
      result.add '$'; inc i
    of '\\':
      if i + 1 >= s.len: fail(line, "dangling backslash in string")
      inc i
      if inMath:
        result.add '\\'; result.add s[i]; inc i
      else:
        case s[i]
        of 'n': result.add '\n'
        of 't': result.add '\t'
        of '$': result.add "\\$"                 # literal dollar, resolved by the label renderer
        else: result.add s[i]
        inc i
    else:
      result.add s[i]; inc i

proc isWordStop(s: string, i: int): bool =
  s[i] in {' ', '\t', '\r', '\n', '{', '}', ';', '"', '=', ','} or s.opAt(i).len > 0

proc tokenize*(src: string): seq[Tok] =
  var i = 0
  var line = 1
  while i < src.len:
    let c = src[i]
    case c
    of ' ', '\t', '\r': inc i
    of '\n', ';': result.add Tok(kind: tkEol, line: line); (if c == '\n': inc line); inc i
    of '#': (while i < src.len and src[i] != '\n': inc i)
    of '/':
      if i + 1 < src.len and src[i + 1] == '/':
        while i < src.len and src[i] != '\n': inc i
      else: fail(line, "unexpected '/'")
    of ',': result.add Tok(kind: tkComma, text: ",", line: line); inc i
    of '{': result.add Tok(kind: tkLBrace, line: line); inc i
    of '}': result.add Tok(kind: tkRBrace, line: line); inc i
    of '"': result.add Tok(kind: tkString, text: readString(src, i, line), line: line)
    else:
      let o = src.opAt(i)
      if o.len > 0:
        result.add Tok(kind: tkOp, text: o, line: line); i += o.len
        continue
      let st = i
      while i < src.len and not isWordStop(src, i): inc i
      if i == st: fail(line, "unexpected character '" & $c & "'")
      let word = src.substr(st, i - 1)
      if i < src.len and src[i] == '=':
        inc i
        var v: string
        if i < src.len and src[i] == '"': v = readString(src, i, line)
        else:
          let vs = i
          while i < src.len and src[i] notin {' ', '\t', '\r', '\n', '{', '}', ';'}: inc i
          v = src.substr(vs, i - 1)
        result.add Tok(kind: tkAttr, key: word.toLowerAscii, val: v, line: line)
      else:
        result.add Tok(kind: tkWord, text: word, line: line)
  result.add Tok(kind: tkEol, line: line)

# ---- value parsing ----------------------------------------------------------------------------------

proc pickEnum*[T](line: int, what, v: string, names: openArray[(string, T)]): T =
  let low = v.toLowerAscii.replace("-", "").replace("_", "")
  var all: seq[string]
  for (n, val) in names:
    if n == low: return val
    all.add n
  fail(line, "unknown " & what & " '" & v & "' (expected one of: " & all.join(", ") & ")")

proc num*(line: int, what, v: string): float =
  try: parseFloat(v)
  except ValueError: fail(line, what & " must be a number, got '" & v & "'")

proc intNum*(line: int, what, v: string): int =
  try: parseInt(v)
  except ValueError: fail(line, what & " must be an integer, got '" & v & "'")

proc col*(line: int, what, v: string): Color =
  var c: Color
  if not tryParseColor(v, c): fail(line, what & " '" & v & "' is not a colour (use #rrggbb, rgb(r,g,b) or a name)")
  c

proc truthy*(line: int, what, v: string): bool =
  case v.toLowerAscii
  of "true", "yes", "1", "on", "": true
  of "false", "no", "0", "off": false
  else: fail(line, what & " must be true or false, got '" & v & "'")

proc splitPair*(v: string): (string, string) =
  ## "label|value": the first pipe that is not inside $math$ (and not an escaped \|).
  var inMath = false
  var i = 0
  while i < v.len:
    if v[i] == '\\': i += 2; continue
    if v[i] == '$': inMath = not inMath
    elif v[i] == '|' and not inMath: return (v.substr(0, i - 1).strip, v.substr(i + 1).strip)
    inc i
  ("", v)

