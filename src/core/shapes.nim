# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Node metrics: rich-text rows, per-shape sizing, outlines and boundary intersection, card layout.
## Shared by the layout driver (sizes, edge end clipping) and the painter (drawing).
import std/[strutils, math, options]
import richtext
import geometry, ir, themes

const
  LineK* = 1.45             ## line height / font size
  PadX* = 14.0
  PadY* = 9.0
  MinW* = 44.0
  MinH* = 30.0

type
  TextRow* = object
    text*: string
    size*: float
    muted*: bool
    bold*: bool                         ## titles are drawn heavier

  CardLayout* = object
    width*, height*: float
    headerH*: float
    rows*: seq[tuple[kind: char, y: float, label, value: string]]   ## kind: 'h' section heading, 'r' row, 'd' divider
    labelW*, valueW*: float

proc textW*(s: string, size: float): float = richWidth(s, size, false)
proc textWBold*(s: string, size: float): float = richWidth(s, size, true)

proc splitWords(para: string): seq[string] =
  ## Words split at spaces, but never inside a $math$ segment.
  var cur = ""
  var inMath = false
  var i = 0
  while i < para.len:
    let c = para[i]
    if c == '\\' and i + 1 < para.len:
      cur.add c; cur.add para[i + 1]; i += 2; continue
    if c == '$': inMath = not inMath
    if c == ' ' and not inMath:
      if cur.len > 0: result.add cur
      cur = ""
    else: cur.add c
    inc i
  if cur.len > 0: result.add cur

proc wrapText*(s: string, size, maxW: float, bold = false): seq[string] =
  ## Greedy word wrap; explicit newlines are kept; a single over-long word stays on its own line.
  for para in s.splitLines:
    if maxW <= 0 or richWidth(para, size, bold) <= maxW:
      result.add para
      continue
    var cur = ""
    for w in splitWords(para):
      let trial = if cur.len == 0: w else: cur & " " & w
      if cur.len > 0 and richWidth(trial, size, bold) > maxW:
        result.add cur; cur = w
      else: cur = trial
    if cur.len > 0: result.add cur

proc nodeRows*(n: Node, th: Theme): seq[TextRow] =
  for l in wrapText(n.title, th.fontSize, th.wrapWidth, bold = true): result.add TextRow(text: l, size: th.fontSize, bold: true)
  for l in wrapText(n.subtitle, th.fontSize * 0.82, th.wrapWidth):
    if l.len > 0: result.add TextRow(text: l, size: th.fontSize * 0.82, muted: true)
  for (k, v) in n.metrics:
    result.add TextRow(text: (if k.len > 0: k & ": " & v else: v), size: th.fontSize * 0.82, muted: true)

proc rowH*(r: TextRow): float = richHeight(r.text, r.size)

proc rowsHeight*(rows: seq[TextRow]): float =
  for r in rows: result += rowH(r)

proc rowsWidth*(rows: seq[TextRow]): float =
  for r in rows: result = max(result, richWidth(r.text, r.size, r.bold))

proc cardLayout*(n: Node, th: Theme): CardLayout =
  ## Header bar (title + subtitle), then each section: optional heading, then label/value rows with
  ## the values right-aligned in a common column.
  let sz = th.fontSize * 0.9
  let rh = sz * 1.55
  var secs = n.sections
  if n.metrics.len > 0:
    var body = CardSection()
    for (k, v) in n.metrics: body.rows.add CardRow(label: k, value: v)
    secs.insert(body, 0)
  var hdrW = 0.0
  var hdrLines = 0
  for l in n.title.splitLines:
    hdrW = max(hdrW, textWBold(l, th.fontSize)); inc hdrLines
  var hdrH = richHeight(n.title, th.fontSize)
  for l in n.subtitle.splitLines:
    if l.len > 0:
      hdrW = max(hdrW, textW(l, th.fontSize * 0.82)); hdrH += richHeight(l, th.fontSize * 0.82)
  result.headerH = hdrH + 12
  var y = result.headerH + 6
  var contentW = hdrW + 2 * PadX
  for s in secs:
    for r in s.rows:
      result.labelW = max(result.labelW, textW(r.label, sz))
      result.valueW = max(result.valueW, textW(r.value, sz))
  for si, s in secs:
    if si > 0:
      result.rows.add (kind: 'd', y: y + 1, label: "", value: "")
      y += 6
    if s.heading.len > 0:
      result.rows.add (kind: 'h', y: y + rh / 2, label: s.heading, value: "")
      contentW = max(contentW, textW(s.heading, sz) + 2 * PadX)
      y += rh
    for r in s.rows:
      let h = max(rh, max(richHeight(r.label, sz), richHeight(r.value, sz)) + 6)     # tall math makes its row taller
      result.rows.add (kind: 'r', y: y + h / 2, label: r.label, value: r.value)
      y += h
  contentW = max(contentW, result.labelW + (if result.valueW > 0: 28 + result.valueW else: 0) + 2 * PadX)
  result.width = max(contentW, 120.0)
  result.height = y + 8

proc measureNode*(n: Node, th: Theme): (float, float) =
  if n.size.isSome: return n.size.get
  let shape = n.effectiveShape
  if shape == nsCard:
    let c = cardLayout(n, th)
    return (c.width, c.height)
  let rows = nodeRows(n, th)
  let tw = rows.rowsWidth + 2 * PadX
  let th0 = rows.rowsHeight + 2 * PadY
  var w, h: float
  case shape
  of nsRectangle, nsRoundedRect, nsCard:
    w = tw; h = th0
  of nsNone:
    w = rows.rowsWidth + 10; h = rows.rowsHeight + 6
  of nsOval:
    w = tw * 1.38; h = th0 * 1.45
  of nsCircle:
    let d = max(tw * 1.38, th0 * 1.45)
    w = d; h = d
  of nsDiamond:
    w = tw * 1.85; h = max(th0 * 1.85, tw * 0.95)       # keep a readable aspect for long labels
  of nsTriangle:
    h = max(th0 * 2.0, 44.0)
    while true:                                      # grow the height until the width is about 1.25 x height
      let f0 = max(0.35, 0.66 - th0 / (2 * h))       # triangle width fraction where the text block starts
      w = max(tw / f0, h * 0.9)
      if w <= h * 1.25 or h > 420: break
      h += 4
  of nsHexagon:
    h = th0
    w = tw + h * 0.55
  if shape == nsNone: return (max(w, 12.0), max(h, 14.0))
  (max(w, MinW), max(h, MinH))

func hexInset*(r: Rect): float = min(r.h * 0.28, r.w * 0.25)

func outline*(shape: NodeShape, r: Rect): seq[Pt] =
  ## Polygon outline for the straight-sided shapes (empty for ellipse-like and rectangular ones).
  case shape
  of nsDiamond: @[pt(r.cx, r.y), pt(r.right, r.cy), pt(r.cx, r.bottom), pt(r.x, r.cy)]
  of nsTriangle: @[pt(r.cx, r.y), pt(r.right, r.bottom), pt(r.x, r.bottom)]
  of nsHexagon:
    let d = hexInset(r)
    @[pt(r.x + d, r.y), pt(r.right - d, r.y), pt(r.right, r.cy), pt(r.right - d, r.bottom), pt(r.x + d, r.bottom), pt(r.x, r.cy)]
  else: @[]

proc boundaryPoint*(shape: NodeShape, r: Rect, toward: Pt): Pt =
  ## Where the ray from the node centre towards `toward` leaves the node outline.
  case shape
  of nsOval, nsCircle: rayEllipse(r, toward)
  of nsDiamond, nsTriangle, nsHexagon: rayPolygon(outline(shape, r), r.center, toward)
  else: rayRect(r, toward)

proc boundaryPoint*(n: Node, toward: Pt): Pt = boundaryPoint(n.effectiveShape, n.box, toward)

func halfExtent*(r: Rect, dir: Pt): float =
  ## Half the size of the node's bounding box measured along the unit vector `dir`.
  abs(dir.x) * r.w / 2 + abs(dir.y) * r.h / 2

func textCentre*(n: Node): Pt =
  ## Centre of the text block (triangles keep their text in the wide lower part).
  case n.effectiveShape
  of nsTriangle: pt(n.box.cx, n.box.y + n.box.h * 0.66)
  else: n.box.center

proc startArrow*(n: Node, dir: Direction): Path =
  ## The short incoming arrow of an automaton start state (from the side the layout flows from).
  let c = n.box.center
  let v = case dir
    of dirLR: pt(-1, 0)
    of dirRL: pt(1, 0)
    of dirTB: pt(0, -1)
    of dirBT: pt(0, 1)
  let tip = boundaryPoint(n, c + v * 1000)
  @[lineCubic(tip + v * 38.0, tip)]
