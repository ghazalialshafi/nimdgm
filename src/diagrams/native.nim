# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Native declarative DSL ("graph" / "diagram" block). Line oriented; `#` or `//` start comments.
##
##   diagram "Smoking and lung cancer" {
##     direction LR                          # TB | BT | LR | RL
##     theme okabe_ito                       # publication_bw | okabe_ito | academic_blue | dark_slate
##     spacing nodes=50 ranks=70             # optional
##     wrap 180                              # wrap long titles at 180 px (0 = off)
##     legend title="Key" exposure="Smoking" # key for the roles / edge types in use (labels optional)
##
##     class manifest shape=rectangle role=observed     # reusable attribute bundles (nodes and edges)
##
##     group cell "Cell" dashed direction=LR {          # groups nest; `direction` lays out this group on its own
##       node X "Smoking" role=exposure
##       node Y "Lung cancer" role=outcome badge="Z"
##     }
##     node Z "Age" role=confounder
##     node C "Layer" shape=card row="units|128" row="activation|ReLU"
##     node m "Indicator" class=manifest tier=1
##
##     Z -> X -> Y "causal effect"          # chains; a trailing label belongs to the last hop
##     Z -> X, Y                            # lists: fan-out  (and  a, b -> c  for fan-in)
##     X <-> Z                              # curved covariance arc
##     X -| Y                               # inhibition (flat-bar head)
##     Y -> Y                               # self-loop (residual variance / Markov self-transition)
##     X --> Y style=dotted route=orthogonal
##   }
##
## Edge operators: ->  <->  --  -|  ==(double line)  -->(dashed)  ..>(dotted).  Surround them with spaces or not.
## Commutative diagrams: `layout grid`, `node A "$A$" cell=0,0`, arrows with head=twohead / tail=hook|mapsto, bend=N, side=above...
import std/[strutils, options, tables]
import ../core/[ir, geometry, names, richtext, causal_apply, causal, sem, sem_apply]
import plugin

import lexer
const legendEdgeKeys = ["bidirectional", "inhibition", "undirected", "selfloop", "dashed", "dotted"]

proc legendKeysSet(): seq[string] =
  for (n, _) in roleNames: result.add n
  for k in legendEdgeKeys: result.add k
let legendKeys = legendKeysSet()

# ---- statements -------------------------------------------------------------------------------------

type Parser = object
  g: GraphIR
  groups: seq[string]
  classes: Table[string, seq[Tok]]   ## `class NAME attr=value ...` definitions

proc currentGroup(p: Parser): string = (if p.groups.len > 0: p.groups[^1] else: "")

proc getOrAddNode(p: var Parser, id: string): Node =
  result = p.g.findNode(id)
  if result.isNil:
    result = newNode(id)
    result.parent = p.currentGroup
    p.g.nodes.add result

const nodeKeys = ["role", "shape", "fill", "stroke", "text", "textcolor", "badge", "double", "dashed", "strokewidth",
                  "subtitle", "title", "label", "tier", "size", "metric", "section", "row", "x", "y", "start", "accept", "cell"]
const edgeKeys = ["style", "line", "route", "routing", "head", "tail", "label", "at", "offset", "color", "width",
                  "weight", "minlen", "side", "bulge", "bend", "fixed", "param"]

proc applyNodeAttr(n: Node, a: Tok, classes: Table[string, seq[Tok]]) =
  let l = a.line
  let v = a.val
  case a.key
  of "class":
    if v notin classes: fail(l, "unknown class '" & v & "' (define it first with: class " & v & " attr=value)")
    for t in classes[v]:
      if t.key in nodeKeys and t.key notin ["x", "y"]: applyNodeAttr(n, t, classes)
  of "role": n.role = pickEnum(l, "role", v, roleNames)
  of "shape": n.shape = pickEnum(l, "shape", v, shapeNames); n.shapeExplicit = true
  of "fill": n.style.fill = some(col(l, "fill", v))
  of "stroke": n.style.stroke = some(col(l, "stroke", v))
  of "text", "textcolor": n.style.text = some(col(l, "text colour", v))
  of "badge": n.style.badge = v
  of "double": n.style.doubleBorder = truthy(l, "double", v)
  of "dashed": n.style.dashed = truthy(l, "dashed", v)
  of "strokewidth": n.style.strokeWidth = num(l, "strokewidth", v)
  of "subtitle": n.subtitle = v
  of "cell":
    let parts = v.split(',')
    if parts.len != 2: fail(l, "cell must look like 2,1 (column,row)")
    n.cell = some((num(l, "cell column", parts[0]), num(l, "cell row", parts[1])))
  of "start": n.start = truthy(l, "start", v)
  of "accept":
    # automaton accepting state: double circle
    if truthy(l, "accept", v):
      n.style.doubleBorder = true
      if not n.shapeExplicit: n.shape = nsCircle; n.shapeExplicit = true
  of "title", "label": n.title = v
  of "tier": n.tier = some(intNum(l, "tier", v))
  of "size":
    let parts = v.toLowerAscii.split('x')
    if parts.len != 2: fail(l, "size must look like 120x40")
    n.size = some((num(l, "size width", parts[0]), num(l, "size height", parts[1])))
  of "metric":
    let (k, val) = splitPair(v)
    n.metrics.add (k, val)
  of "section": n.sections.add CardSection(heading: v)
  of "row":
    let (k, val) = splitPair(v)
    if n.sections.len == 0: n.sections.add CardSection()
    n.sections[^1].rows.add CardRow(label: k, value: val)
  of "x", "y": discard      # handled by the caller (needs both)
  else: fail(l, "unknown node attribute '" & a.key & "'")

proc finishNode(n: Node, attrs: seq[Tok], line: int) =
  var x, y: Option[float]
  for a in attrs:
    if a.key == "x": x = some(num(a.line, "x", a.val))
    elif a.key == "y": y = some(num(a.line, "y", a.val))
  if x.isSome != y.isSome: fail(line, "node '" & n.id & "' needs both x and y to be pinned")
  if x.isSome: n.fixed = some(pt(x.get, y.get))

proc parseNodeStmt(p: var Parser, t: seq[Tok]) =
  if t.len < 2 or t[1].kind notin {tkWord, tkString}: fail(t[0].line, "expected: node ID [\"Title\"] [attr=value ...]")
  let n = p.getOrAddNode(t[1].text)
  if p.currentGroup.len > 0: n.parent = p.currentGroup
  var attrs: seq[Tok]
  var titleSet = false
  for i in 2 ..< t.len:
    case t[i].kind
    of tkString:
      if titleSet: fail(t[i].line, "unexpected second string in node statement")
      n.title = t[i].text; titleSet = true
    of tkAttr:
      applyNodeAttr(n, t[i], p.classes); attrs.add t[i]
    else: fail(t[i].line, "unexpected '" & t[i].text & "' in node statement")
  finishNode(n, attrs, t[0].line)

proc applyEdgeAttr(e: Edge, a: Tok, classes: Table[string, seq[Tok]]) =
  let l = a.line
  let v = a.val
  case a.key
  of "class":
    if v notin classes: fail(l, "unknown class '" & v & "' (define it first with: class " & v & " attr=value)")
    for t in classes[v]:
      if t.key in edgeKeys: applyEdgeAttr(e, t, classes)
  of "style", "line": e.line = pickEnum(l, "line style", v, lineNames)
  of "route", "routing":
    e.routing = pickEnum(l, "routing", v, routeNames); e.routingExplicit = true
  of "head":
    e.fixMarkers()
    e.headMarker = pickEnum(l, "marker", v, markerNames)
  of "tail":
    e.fixMarkers()
    e.tailMarker = pickEnum(l, "marker", v, markerNames)
  of "label": e.label = v
  of "at": e.labelPlacement = pickEnum(l, "label placement", v, placementNames)
  of "offset":
    let parts = v.split(',')
    if parts.len != 2: fail(l, "offset must look like 10,-6")
    e.labelOffset = pt(num(l, "offset x", parts[0]), num(l, "offset y", parts[1]))
    e.labelPlacement = lpOffset
  of "color": e.color = some(col(l, "colour", v))
  of "width": e.width = num(l, "width", v)
  of "weight": e.weight = num(l, "weight", v)
  of "minlen": e.minlen = intNum(l, "minlen", v)
  of "side": e.loopSide = pickEnum(l, "side", v, sideNames)
  of "bulge": e.bulge = num(l, "bulge", v)
  of "bend": e.bend = num(l, "bend", v)
  of "fixed":
    let x = num(l, "fixed", v)
    e.fixedValue = some(x)
    if e.label.len == 0: e.label = (if x == float(int(x)): $int(x) else: $x)
  of "param": e.eqLabel = v
  else: fail(l, "unknown edge attribute '" & a.key & "'")

proc applyOp(e: Edge, op: string) =
  case op
  of "->": e.kind = etDirected
  of "<->": e.kind = etBidirectional
  of "--": e.kind = etUndirected
  of "-|": e.kind = etInhibition
  of "==":
    e.kind = etUndirected; e.line = lsDouble
  of "-->": e.kind = etDirected; e.line = lsDashed
  of "..>": e.kind = etDirected; e.line = lsDotted
  else: discard

proc parseEdgeStmt(p: var Parser, t: seq[Tok]) =
  # group (op group)+ [attr | "label"]*      where group = id (, id)*
  var groups: seq[seq[string]]
  var opsSeen: seq[string]
  var i = 0
  while i < t.len:
    var grp: seq[string]
    while true:
      if i >= t.len or t[i].kind notin {tkWord, tkString}:
        fail(t[min(i, t.high)].line, "expected a node id, got '" & (if i < t.len: t[i].text else: "end of line") & "'")
      grp.add t[i].text; inc i
      if i < t.len and t[i].kind == tkComma: inc i
      else: break
    groups.add grp
    if i < t.len and t[i].kind == tkOp:
      opsSeen.add t[i].text; inc i
      if i >= t.len: fail(t[i - 1].line, "edge operator '" & t[i - 1].text & "' needs a target")
    else: break
  if opsSeen.len == 0: fail(t[0].line, "unknown statement '" & t[0].text & "'")
  var attrs: seq[Tok]
  var label = ""
  while i < t.len:
    case t[i].kind
    of tkAttr: attrs.add t[i]
    of tkString:
      if label.len > 0: fail(t[i].line, "unexpected second label string")
      label = t[i].text
    else: fail(t[i].line, "unexpected '" & t[i].text & "' after edge")
    inc i
  for grp in groups:
    for id in grp: discard p.getOrAddNode(id)
  for k in 0 ..< opsSeen.len:
    for src in groups[k]:
      for dst in groups[k + 1]:
        let e = newEdge(src, dst)
        e.applyOp(opsSeen[k])
        if src == dst and e.kind == etDirected: e.kind = etSelfLoop
        if label.len > 0 and k == opsSeen.high: e.label = label      # a trailing label belongs to the last hop
        for a in attrs: e.applyEdgeAttr(a, p.classes)
        p.g.edges.add e

proc parseAnalyzeStmt(p: var Parser, t: seq[Tok]) =
  ## analyze paths | adjustment [set=N] | instruments | implications | all | dsep X[, X2] vs Y[, Y2] [given Z[, Z2]]
  let line = t[0].line
  const usage = "expected: analyze paths | adjustment [set=N] | instruments | implications | sem | all | dsep X vs Y [given Z]"
  if t.len < 2: fail(line, usage)
  var i = 1
  var lastAdj = -1
  while i < t.len:
    let tk = t[i]
    if tk.kind == tkAttr:
      if tk.key != "set": fail(tk.line, "unknown analyze option '" & tk.key & "' (only set=N, after 'adjustment')")
      if lastAdj < 0: fail(tk.line, "set=N belongs after 'adjustment'")
      let k = intNum(tk.line, "set", tk.val)
      if k < 1: fail(tk.line, "set must be 1 or more")
      p.g.analyses[lastAdj].index = k
      inc i
      continue
    if tk.kind != tkWord: fail(tk.line, "unexpected '" & tk.text & "' in analyze statement; " & usage)
    template add(ak: AnalysisKind) =
      p.g.analyses.add AnalysisRequest(kind: ak, index: 1, line: tk.line)
    case tk.text.toLowerAscii
    of "paths", "path": add(akPaths)
    of "adjustment", "adjust": add(akAdjustment); lastAdj = p.g.analyses.high
    of "instruments", "instrument", "iv": add(akInstruments)
    of "implications", "independencies", "testable": add(akImplications)
    of "sem": add(akSem)
    of "all": add(akPaths); add(akAdjustment); lastAdj = p.g.analyses.high; add(akInstruments)
    of "dsep":
      add(akDsep)
      var phase = 0
      inc i
      while i < t.len:
        let u = t[i]
        if u.kind == tkWord and u.text.toLowerAscii == "vs": phase = 1
        elif u.kind == tkWord and u.text.toLowerAscii == "given": phase = 2
        elif u.kind in {tkWord, tkString}:
          case phase
          of 0: p.g.analyses[^1].xs.add u.text
          of 1: p.g.analyses[^1].ys.add u.text
          else: p.g.analyses[^1].zs.add u.text
        elif u.kind != tkComma: fail(u.line, "unexpected '" & u.text & "' in analyze dsep")
        inc i
      continue
    else: fail(tk.line, "unknown analysis '" & tk.text & "'; " & usage)
    inc i

proc parseGroupStmt(p: var Parser, t: seq[Tok]) =
  if t.len < 3 or t[^1].kind != tkLBrace or t[1].kind notin {tkWord, tkString}:
    fail(t[0].line, "expected: group ID [\"Title\"] [dashed] [padding=N] { ... }")
  let c = newContainer(t[1].text)
  c.parent = p.currentGroup
  var titled = false
  for i in 2 ..< t.len - 1:
    case t[i].kind
    of tkString: c.title = t[i].text; titled = true
    of tkWord:
      if t[i].text.toLowerAscii == "dashed": c.dashed = true
      elif t[i].text.toLowerAscii == "solid": c.dashed = false
      else: fail(t[i].line, "unknown group flag '" & t[i].text & "'")
    of tkAttr:
      let l = t[i].line
      case t[i].key
      of "padding": c.padding = num(l, "padding", t[i].val)
      of "dashed": c.dashed = truthy(l, "dashed", t[i].val)
      of "fill": c.fill = some(col(l, "fill", t[i].val))
      of "stroke": c.stroke = some(col(l, "stroke", t[i].val))
      of "title": c.title = t[i].val
      of "direction", "rankdir": c.direction = some(pickEnum(l, "direction", t[i].val, directionNames))
      else: fail(l, "unknown group attribute '" & t[i].key & "'")
    else: fail(t[i].line, "unexpected token in group header")
  if not titled and c.title.len == 0: c.title = c.id
  p.g.containers.add c
  p.groups.add c.id

proc parseDiagramText*(input: string): GraphIR =
  let toks = tokenize(input)
  var stmts: seq[seq[Tok]]
  var cur: seq[Tok]
  for t in toks:
    if t.kind == tkEol:
      if cur.len > 0: stmts.add cur
      cur = @[]
    elif t.kind == tkLBrace:
      cur.add t
      stmts.add cur       # an opening brace ends its statement
      cur = @[]
    elif t.kind == tkRBrace:
      if cur.len > 0: stmts.add cur
      stmts.add @[t]
      cur = @[]
    else: cur.add t
  var p = Parser(g: newGraph())
  var blocks: seq[char]          # 'D' diagram block, 'G' group block
  var opened = false
  for t in stmts:
    let head = t[0]
    if head.kind == tkRBrace:
      if blocks.len == 0: fail(head.line, "unmatched '}'")
      if blocks.pop() == 'G': discard p.groups.pop()
      continue
    if head.kind == tkWord and head.text.toLowerAscii in ["graph", "diagram"] and not opened:
      if t[^1].kind != tkLBrace: fail(head.line, "expected '{' after '" & head.text & "'")
      for i in 1 ..< t.len - 1:
        if t[i].kind == tkString: p.g.title = t[i].text
        elif t[i].kind == tkAttr and t[i].key == "title": p.g.title = t[i].val
        else: fail(t[i].line, "unexpected token in diagram header")
      opened = true; blocks.add 'D'
      continue
    if not opened: fail(head.line, "expected 'diagram' or 'graph' to start the file")
    if head.kind == tkWord:
      case head.text.toLowerAscii
      of "direction", "rankdir":
        if t.len != 2: fail(head.line, "expected: direction TB|BT|LR|RL")
        p.g.direction = pickEnum(head.line, "direction", t[1].text, directionNames)
        continue
      of "theme":
        if t.len != 2: fail(head.line, "expected: theme NAME")
        p.g.themeName = t[1].text
        continue
      of "title":
        if t.len != 2 or t[1].kind != tkString: fail(head.line, "expected: title \"text\"")
        p.g.title = t[1].text
        continue
      of "spacing":
        for i in 1 ..< t.len:
          if t[i].kind != tkAttr: fail(t[i].line, "expected: spacing nodes=N ranks=N")
          case t[i].key
          of "nodes": p.g.nodeSep = num(t[i].line, "nodes", t[i].val)
          of "ranks": p.g.rankSep = num(t[i].line, "ranks", t[i].val)
          else: fail(t[i].line, "unknown spacing key '" & t[i].key & "'")
        continue
      of "class":
        if t.len < 3 or t[1].kind != tkWord: fail(head.line, "expected: class NAME attr=value ...")
        var defn: seq[Tok]
        for i in 2 ..< t.len:
          if t[i].kind != tkAttr: fail(t[i].line, "class definitions take attr=value pairs only")
          if t[i].key notin nodeKeys and t[i].key notin edgeKeys:
            fail(t[i].line, "unknown attribute '" & t[i].key & "' in class")
          defn.add t[i]
        p.classes[t[1].text] = defn
        continue
      of "layout":
        if t.len != 2: fail(head.line, "expected: layout layered|grid")
        p.g.layoutMode = pickEnum(head.line, "layout", t[1].text, layoutNames)
        continue
      of "wrap":
        if t.len != 2: fail(head.line, "expected: wrap PIXELS   (0 turns wrapping off)")
        p.g.wrapWidth = num(head.line, "wrap", t[1].text)
        continue
      of "legend":
        p.g.legend = true
        for i in 1 ..< t.len:
          if t[i].kind != tkAttr: fail(t[i].line, "expected: legend [title=\"Key\"] [exposure=\"label\" ...]")
          if t[i].key == "title": p.g.legendTitle = t[i].val
          elif t[i].key in legendKeys: p.g.legendLabels[t[i].key] = t[i].val
          else: fail(t[i].line, "unknown legend key '" & t[i].key & "' (expected title, a role, or one of: " & @legendEdgeKeys.join(", ") & ")")
        continue
      of "analyze", "analyse": p.parseAnalyzeStmt(t); continue
      of "node": p.parseNodeStmt(t); continue
      of "group", "container", "subgraph":
        p.parseGroupStmt(t); blocks.add 'G'; continue
      else: discard
    p.parseEdgeStmt(t)
  if not opened: raise newException(ValueError, "empty input: expected a 'diagram' block")
  if blocks.len != 0: raise newException(ValueError, "missing closing '}'")
  result = p.g
  for n in result.nodes:                          # cells on the nodes imply the grid layout
    if n.cell.isSome: result.layoutMode = lmGrid
  result.validate()
  result.validateText()
  for r in result.analyses:                      # fail at parse time, naming the line, when an analysis cannot run
    let why = analysisProblem(result, r)
    if why.len > 0: fail(r.line, "analyze: " & why)
  for r in result.analyses:
    if r.kind == akSem:
      try: discard buildSemModel(result)
      except SemError as e: fail(r.line, "analyze sem: " & e.msg)
    else:
      try: discard buildCausalModel(result)
      except CausalError as e: fail(r.line, "analyze: " & e.msg)
      break

proc detectNative*(input: string): bool =
  ## True when the first token is the keyword `graph` or `diagram` (followed by a title or '{').
  var i = 0
  while i < input.len:
    if input[i] in {' ', '\t', '\r', '\n'}: inc i
    elif input[i] == '#' or (input[i] == '/' and i + 1 < input.len and input[i + 1] == '/'):
      while i < input.len and input[i] != '\n': inc i
    else: break
  for kw in ["diagram", "graph"]:
    if input.len >= i + kw.len and input.substr(i, i + kw.len - 1).toLowerAscii == kw:
      let j = i + kw.len
      if j >= input.len or input[j] in {' ', '\t', '\r', '\n', '"', '{'}: return true

registerPlugin(DiagramPlugin(name: "native", detect: detectNative, parse: parseDiagramText, postLayout: nil))
