# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## `network` plugin: neural-network architectures with shape inference and parameter counts.
##
##   network "ResNet basic block" {
##     direction TB            # TB | LR
##     style card              # card | compact
##     legend
##     input x shape=64x56x56
##     conv c1 out=64 k=3 p=1 bias=false
##     batchnorm bn1
##     relu r1
##     conv c2 out=64 k=3 p=1 bias=false
##     batchnorm bn2
##     add sum
##     relu out
##     x -> c1 -> bn1 -> r1 -> c2 -> bn2 -> sum -> out
##     x -> sum                # skip connection
##   }
##
## Layers: input conv conv1d convt linear batchnorm layernorm relu gelu silu sigmoid tanh softmax dropout maxpool avgpool
## globalavgpool flatten embedding attention add concat upsample reshape layer (custom: out=SHAPE params=N).
## Shapes are written 3x224x224 (channels first, batch omitted) or 128x512 (sequence x features). Every layer's output
## shape and parameter count is inferred; mismatches (add of different shapes, kernel larger than the input, ...) are
## reported with the layer ids and the line number instead of silently drawing a wrong figure.
import std/[strutils, tables, options, math, algorithm]
import ../core/ir
import lexer, plugin

type
  Shape = seq[int]

  LK = enum
    lkInput, lkConv, lkConv1d, lkConvT, lkLinear, lkBatchNorm, lkLayerNorm, lkAct, lkSoftmax, lkDropout,
    lkPool, lkGlobalPool, lkFlatten, lkEmbedding, lkAttention, lkAdd, lkConcat, lkUpsample, lkReshape, lkCustom

  Layer = ref object
    id, word, label: string
    kind: LK
    attrs: Table[string, string]
    line: int
    ins: seq[string]
    outs: seq[string]
    shape: Shape
    params: int64
    rows: seq[(string, string)]        ## detail rows for the card
    sub: string                        ## compact subtitle

const layerWords = {
  "input": lkInput, "conv": lkConv, "conv2d": lkConv, "conv1d": lkConv1d, "convt": lkConvT, "convtranspose": lkConvT,
  "deconv": lkConvT, "linear": lkLinear, "dense": lkLinear, "fc": lkLinear, "batchnorm": lkBatchNorm, "bn": lkBatchNorm,
  "layernorm": lkLayerNorm, "ln": lkLayerNorm, "relu": lkAct, "gelu": lkAct, "silu": lkAct, "swish": lkAct,
  "sigmoid": lkAct, "tanh": lkAct, "leakyrelu": lkAct, "elu": lkAct, "softmax": lkSoftmax, "dropout": lkDropout,
  "maxpool": lkPool, "avgpool": lkPool, "pool": lkPool, "globalavgpool": lkGlobalPool, "gap": lkGlobalPool,
  "globalpool": lkGlobalPool, "flatten": lkFlatten, "embedding": lkEmbedding, "attention": lkAttention,
  "mha": lkAttention, "selfattention": lkAttention, "add": lkAdd, "sum": lkAdd, "residual": lkAdd, "concat": lkConcat,
  "cat": lkConcat, "upsample": lkUpsample, "reshape": lkReshape, "layer": lkCustom}

proc kindOf(word: string): Option[LK] =
  for (w, k) in layerWords:
    if w == word: return some(k)

# ---- formatting ------------------------------------------------------------------------------------------
proc fmtShape(s: Shape): string =
  var parts: seq[string]
  for d in s: parts.add $d
  parts.join("×")

proc fmtCount(n: int64): string =
  ## 9472 -> "9,472"
  let s = $n
  var res = ""
  for i, c in s:
    if i > 0 and (s.len - i) mod 3 == 0: res.add ','
    res.add c
  res

proc fmtShort(n: int64): string =
  proc one(v: float, unit: string): string =
    let r = (v * 10).round / 10
    (if r == r.floor: $int(r) else: $r) & unit
  if n < 1000: $n
  elif n < 1_000_000: one(float(n) / 1e3, "k")
  elif n < 1_000_000_000: one(float(n) / 1e6, "M")
  else: one(float(n) / 1e9, "B")

proc prod(s: Shape): int =
  result = 1
  for d in s: result *= d

# ---- attribute helpers ------------------------------------------------------------------------------------
proc fail(l: Layer, msg: string) {.noreturn.} =
  raise newException(ValueError, "line " & $l.line & ": layer '" & l.id & "' (" & l.word & "): " & msg)

proc attr(l: Layer, names: openArray[string]): string =
  for n in names:
    if n in l.attrs: return l.attrs[n]

proc hasAttr(l: Layer, names: openArray[string]): bool = l.attr(names).len > 0

proc parseShape(l: Layer, v: string): Shape =
  for part in v.replace("[", "").replace("]", "").replace("×", "x").replace(",", "x").split('x'):
    let p = part.strip
    if p.len == 0: continue
    try: result.add parseInt(p)
    except ValueError: l.fail("bad shape '" & v & "' (write it like 3x224x224)")
  if result.len == 0: l.fail("empty shape")
  for d in result:
    if d <= 0: l.fail("shape dimensions must be positive, got '" & v & "'")

proc intAttr(l: Layer, names: openArray[string], dflt: int, required = false): int =
  let v = l.attr(names)
  if v.len == 0:
    if required: l.fail("missing " & names[0] & "=")
    return dflt
  try: parseInt(v)
  except ValueError: l.fail(names[0] & " must be an integer, got '" & v & "'")

proc boolAttr(l: Layer, name: string, dflt: bool): bool =
  let v = l.attr([name]).toLowerAscii
  if v.len == 0: dflt else: v in ["true", "yes", "1", "on"]

proc kernelAttr(l: Layer, dflt: int): (int, int) =
  let v = l.attr(["k", "kernel"])
  if v.len == 0: return (dflt, dflt)
  let parts = v.toLowerAscii.replace("×", "x").split('x')
  try:
    if parts.len == 1: (parseInt(parts[0]), parseInt(parts[0]))
    elif parts.len == 2: (parseInt(parts[0]), parseInt(parts[1]))
    else: l.fail("kernel must look like 3 or 3x5")
  except ValueError: l.fail("kernel must be an integer or like 3x5, got '" & v & "'")

proc outSize(l: Layer, size, k, s, p: int): int =
  result = (size + 2 * p - k) div s + 1
  if size + 2 * p < k or result < 1:
    l.fail("kernel " & $k & " (stride " & $s & ", padding " & $p & ") does not fit an input of size " & $size)

# ---- shape inference --------------------------------------------------------------------------------------
proc inferLayer(l: Layer, ins: seq[Layer]) =
  proc one(): Shape =
    if ins.len != 1: l.fail("expects exactly one input, got " & $ins.len)
    ins[0].shape
  case l.kind
  of lkInput:
    if ins.len != 0: l.fail("an input layer cannot have incoming edges")
    if not l.hasAttr(["shape"]): l.fail("missing shape= (for example shape=3x224x224)")
    l.shape = l.parseShape(l.attr(["shape"]))
    l.rows.add ("shape", fmtShape(l.shape))
  of lkConv, lkConvT:
    let s = one()
    if s.len != 3: l.fail("expects a CxHxW input, got " & fmtShape(s))
    let f = l.intAttr(["out", "filters"], 0, required = true)
    let (kh, kw) = l.kernelAttr(3)
    let st = l.intAttr(["s", "stride"], 1)
    var p = l.intAttr(["p", "pad", "padding"], 0)
    if l.attr(["p", "pad", "padding"]).toLowerAscii == "same": p = kh div 2
    if l.kind == lkConv:
      l.shape = @[f, l.outSize(s[1], kh, st, p), l.outSize(s[2], kw, st, p)]
    else:
      l.shape = @[f, (s[1] - 1) * st - 2 * p + kh, (s[2] - 1) * st - 2 * p + kw]
    l.params = int64(kh) * kw * s[0] * f + (if l.boolAttr("bias", true): int64(f) else: 0)
    l.rows.add ("filters", $f); l.rows.add ("kernel", $kh & "×" & $kw)
    if st != 1: l.rows.add ("stride", $st)
    if p != 0: l.rows.add ("padding", $p)
    l.sub = $kh & "×" & $kw & ", " & $f & (if st != 1: ", s" & $st else: "")
  of lkConv1d:
    let s = one()
    if s.len != 2: l.fail("expects a CxL input, got " & fmtShape(s))
    let f = l.intAttr(["out", "filters"], 0, required = true)
    let (k, _) = l.kernelAttr(3)
    let st = l.intAttr(["s", "stride"], 1)
    var p = l.intAttr(["p", "pad", "padding"], 0)
    if l.attr(["p", "pad", "padding"]).toLowerAscii == "same": p = k div 2
    l.shape = @[f, l.outSize(s[1], k, st, p)]
    l.params = int64(k) * s[0] * f + (if l.boolAttr("bias", true): int64(f) else: 0)
    l.rows.add ("filters", $f); l.rows.add ("kernel", $k)
    l.sub = $k & ", " & $f
  of lkLinear:
    let s = one()
    if s.len > 2: l.fail("expects a vector or a sequence x features input, got " & fmtShape(s) & " (add a flatten layer first)")
    let o = l.intAttr(["out", "units"], 0, required = true)
    l.shape = s[0 ..< s.high] & @[o]
    l.params = int64(s[^1]) * o + (if l.boolAttr("bias", true): int64(o) else: 0)
    l.rows.add ("units", $o)
    l.sub = $s[^1] & " → " & $o
  of lkBatchNorm:
    let s = one()
    l.shape = s
    l.params = 2 * int64(s[0])
  of lkLayerNorm:
    let s = one()
    l.shape = s
    l.params = 2 * int64(s[^1])
  of lkAct, lkDropout, lkSoftmax:
    l.shape = one()
    if l.kind == lkDropout:
      let r = l.attr(["rate", "p"])
      if r.len > 0: l.sub = "p = " & r
  of lkPool:
    let s = one()
    if s.len != 3: l.fail("expects a CxHxW input, got " & fmtShape(s))
    let (k, _) = l.kernelAttr(2)
    let st = l.intAttr(["s", "stride"], k)
    let p = l.intAttr(["p", "pad", "padding"], 0)
    l.shape = @[s[0], l.outSize(s[1], k, st, p), l.outSize(s[2], k, st, p)]
    l.rows.add ("kernel", $k & "×" & $k)
    l.sub = $k & "×" & $k & (if st != k: ", s" & $st else: "")
  of lkGlobalPool:
    let s = one()
    if s.len < 2: l.fail("expects a CxHxW or CxL input, got " & fmtShape(s))
    l.shape = @[s[0]]
  of lkFlatten:
    let s = one()
    l.shape = @[prod(s)]
  of lkEmbedding:
    let s = one()
    if s.len != 1: l.fail("expects a token-id sequence of shape N, got " & fmtShape(s))
    let v = l.intAttr(["vocab"], 0, required = true)
    let d = l.intAttr(["dim", "out"], 0, required = true)
    l.shape = @[s[0], d]
    l.params = int64(v) * d
    l.rows.add ("vocab", fmtCount(v)); l.rows.add ("dim", $d)
    l.sub = fmtCount(v) & " × " & $d
  of lkAttention:
    let s = one()
    if s.len != 2: l.fail("expects a sequence x features input, got " & fmtShape(s))
    let h = l.intAttr(["heads"], 8)
    let d = s[1]
    if d mod h != 0: l.fail("model dimension " & $d & " is not divisible by heads=" & $h)
    l.shape = s
    l.params = 4 * int64(d) * d + 4 * int64(d)
    l.rows.add ("heads", $h); l.rows.add ("d_model", $d)
    l.sub = $h & " heads"
  of lkAdd:
    if ins.len < 2: l.fail("expects at least two inputs, got " & $ins.len)
    for x in ins:
      if x.shape != ins[0].shape:
        l.fail("input shapes differ: '" & ins[0].id & "' is " & fmtShape(ins[0].shape) & " but '" & x.id & "' is " & fmtShape(x.shape))
    l.shape = ins[0].shape
  of lkConcat:
    if ins.len < 2: l.fail("expects at least two inputs, got " & $ins.len)
    let axis = l.intAttr(["axis"], 0)
    let rank = ins[0].shape.len
    if axis < 0 or axis >= rank: l.fail("axis " & $axis & " is out of range for shape " & fmtShape(ins[0].shape) & " (0-based)")
    var total = 0
    for x in ins:
      if x.shape.len != rank: l.fail("input ranks differ: '" & ins[0].id & "' is " & fmtShape(ins[0].shape) & " but '" & x.id & "' is " & fmtShape(x.shape))
      for d in 0 ..< rank:
        if d != axis and x.shape[d] != ins[0].shape[d]:
          l.fail("inputs differ outside axis " & $axis & ": '" & ins[0].id & "' is " & fmtShape(ins[0].shape) & " but '" & x.id & "' is " & fmtShape(x.shape))
      total += x.shape[axis]
    l.shape = ins[0].shape
    l.shape[axis] = total
  of lkUpsample:
    let s = one()
    if s.len < 3: l.fail("expects a CxHxW input, got " & fmtShape(s))
    let f = l.intAttr(["scale"], 2)
    l.shape = s
    l.shape[1] *= f; l.shape[2] *= f
    l.sub = "×" & $f
  of lkReshape:
    let s = one()
    if not l.hasAttr(["to"]): l.fail("missing to= (for example to=64x7x7)")
    l.shape = l.parseShape(l.attr(["to"]))
    if prod(l.shape) != prod(s): l.fail("cannot reshape " & fmtShape(s) & " (" & $prod(s) & " values) into " & fmtShape(l.shape) & " (" & $prod(l.shape) & " values)")
  of lkCustom:
    if not l.hasAttr(["out"]): l.fail("a custom layer needs out=SHAPE")
    l.shape = l.parseShape(l.attr(["out"]))
    if l.hasAttr(["params"]):
      try: l.params = parseBiggestInt(l.attr(["params"]))
      except ValueError: l.fail("params must be an integer")
  if l.kind notin {lkInput}:
    l.rows.add ("output", fmtShape(l.shape))
  if l.params > 0: l.rows.add ("params", fmtCount(l.params))

# ---- IR construction --------------------------------------------------------------------------------------
proc titleOf(l: Layer): string =
  if l.label.len > 0: return l.label
  case l.word
  of "conv", "conv2d": "Conv2D"
  of "conv1d": "Conv1D"
  of "convt", "convtranspose", "deconv": "ConvTranspose"
  of "linear", "dense", "fc": "Linear"
  of "batchnorm", "bn": "BatchNorm"
  of "layernorm", "ln": "LayerNorm"
  of "relu": "ReLU"
  of "gelu": "GELU"
  of "silu", "swish": "SiLU"
  of "leakyrelu": "LeakyReLU"
  of "elu": "ELU"
  of "sigmoid": "Sigmoid"
  of "tanh": "Tanh"
  of "softmax": "Softmax"
  of "dropout": "Dropout"
  of "maxpool": "MaxPool"
  of "avgpool": "AvgPool"
  of "pool": "Pool"
  of "globalavgpool", "gap", "globalpool": "GlobalAvgPool"
  of "flatten": "Flatten"
  of "embedding": "Embedding"
  of "attention", "mha", "selfattention": "Self-attention"
  of "upsample": "Upsample"
  of "reshape": "Reshape"
  of "input": "Input"
  else: l.id

proc roleOf(l: Layer, isOutput: bool): NodeRole =
  if isOutput and l.kind in {lkSoftmax, lkLinear, lkAct, lkConv, lkCustom}: return nrOutcome
  case l.kind
  of lkInput: nrConstant
  of lkConv, lkConv1d, lkConvT: nrExposure
  of lkPool, lkGlobalPool: nrObserved
  of lkLinear, lkEmbedding: nrLatent
  of lkAttention: nrConfounder
  of lkAdd, lkConcat: nrDecision
  of lkSoftmax: nrOutcome
  else: nrProcess

proc isCardKind(k: LK): bool = k in {lkInput, lkConv, lkConv1d, lkConvT, lkLinear, lkEmbedding, lkAttention, lkCustom}

proc buildGraph(title: string, layers: seq[Layer], styleCompact, showSummary, edgeShapes: bool, dir: Direction,
                themeName: string, legend: bool, wrapW: float): GraphIR =
  result = newGraph(title)
  result.direction = dir
  result.themeName = themeName
  result.wrapWidth = wrapW
  var total: int64 = 0
  var inputs, outputs: seq[string]
  for l in layers:
    total += l.params
    if l.kind == lkInput: inputs.add fmtShape(l.shape)
    if l.outs.len == 0: outputs.add fmtShape(l.shape)
  if showSummary:
    result.title = title & (if title.len > 0: "\n" else: "") & fmtShort(total) & " parameters  ·  input " & inputs.join(", ") &
                   "  →  output " & outputs.join(", ")
  for l in layers:
    let isOut = l.outs.len == 0
    let n = newNode(l.id, titleOf(l), roleOf(l, isOut))
    case l.kind
    of lkAdd:
      n.title = "$+$"; n.shape = nsCircle; n.shapeExplicit = true
    of lkConcat:
      n.title = "$\\oplus$"; n.shape = nsCircle; n.shapeExplicit = true
    else:
      if isCardKind(l.kind) and not styleCompact:
        n.shape = nsCard; n.shapeExplicit = true
        for (k, v) in l.rows: n.metrics.add (k, v)
        if l.kind == lkInput: n.title = (if l.label.len > 0: l.label else: "Input")
      else:
        n.shape = nsRoundedRect; n.shapeExplicit = true
        if l.sub.len > 0: n.subtitle = l.sub
        elif styleCompact and l.params > 0: n.subtitle = fmtShort(l.params) & " params"
        # small layers that reshape the tensor say where it goes (compact style puts shapes on the edges instead)
        if not styleCompact and l.kind in {lkPool, lkGlobalPool, lkFlatten, lkUpsample, lkReshape}:
          n.subtitle = (if n.subtitle.len > 0: n.subtitle & "\n" else: "") & "→ " & fmtShape(l.shape)
    if l.kind == lkAttention: n.style.solid = true
    result.nodes.add n
  var consumers = initTable[string, int]()
  for l in layers:
    for src in l.ins: consumers[src] = consumers.getOrDefault(src) + 1
  for l in layers:
    for src in l.ins:
      let e = newEdge(src, l.id)
      if l.kind in {lkAdd, lkConcat} and consumers.getOrDefault(src) > 1: e.line = lsDashed      # skip connection
      if edgeShapes:
        for x in layers:
          if x.id == src: e.label = fmtShape(x.shape)
      result.edges.add e
  if legend:
    for (k, v) in [("constant", "Input"), ("exposure", "Convolution"), ("observed", "Pooling"),
                   ("latent", "Linear / embedding"), ("process", "Norm / activation / reshape"),
                   ("confounder", "Attention"), ("decision", "Merge (add / concat)"), ("outcome", "Output")]:
      result.legendLabels[k] = v
    result.legend = true

# ---- parser -----------------------------------------------------------------------------------------------
proc parseNetwork*(input: string): GraphIR =
  let toks = tokenize(input)
  var stmts: seq[seq[Tok]]
  var cur: seq[Tok]
  for t in toks:
    if t.kind == tkEol:
      if cur.len > 0: stmts.add cur
      cur = @[]
    elif t.kind == tkLBrace:
      cur.add t; stmts.add cur; cur = @[]
    elif t.kind == tkRBrace:
      if cur.len > 0: stmts.add cur
      stmts.add @[t]; cur = @[]
    else: cur.add t
  var title = ""
  var opened = false
  var closed = false
  var dir = dirTB
  var themeName = ""
  var compact = false
  var summary = true
  var shapesMode = ""
  var legend = false
  var wrapW = 0.0
  var layers: seq[Layer]
  var byId = initTable[string, Layer]()
  var edges: seq[(string, string, int)]
  for t in stmts:
    let head = t[0]
    if head.kind == tkRBrace:
      if not opened or closed: fail(head.line, "unmatched '}'")
      closed = true
      continue
    if closed: fail(head.line, "text after the closing '}'")
    if not opened:
      if head.kind != tkWord or head.text.toLowerAscii != "network": fail(head.line, "expected 'network' to start the file")
      if t[^1].kind != tkLBrace: fail(head.line, "expected '{' after 'network'")
      for i in 1 ..< t.len - 1:
        if t[i].kind == tkString: title = t[i].text
        else: fail(t[i].line, "unexpected token in network header")
      opened = true
      continue
    if head.kind == tkWord:
      let w = head.text.toLowerAscii
      case w
      of "direction":
        if t.len != 2: fail(head.line, "expected: direction TB|LR")
        dir = pickEnum(head.line, "direction", t[1].text, [("tb", dirTB), ("td", dirTB), ("lr", dirLR), ("bt", dirBT), ("rl", dirRL)])
        continue
      of "theme":
        if t.len != 2: fail(head.line, "expected: theme NAME")
        themeName = t[1].text; continue
      of "style":
        if t.len != 2: fail(head.line, "expected: style card|compact")
        compact = pickEnum(head.line, "style", t[1].text, [("card", false), ("compact", true)]); continue
      of "legend": legend = true; continue
      of "summary":
        summary = t.len < 2 or truthy(head.line, "summary", t[1].text); continue
      of "shapes":
        if t.len != 2: fail(head.line, "expected: shapes edges|cards|none")
        shapesMode = pickEnum(head.line, "shapes", t[1].text, [("edges", "edges"), ("cards", "cards"), ("none", "none")]); continue
      of "wrap":
        if t.len != 2: fail(head.line, "expected: wrap PIXELS")
        wrapW = num(head.line, "wrap", t[1].text); continue
      of "title":
        if t.len != 2 or t[1].kind != tkString: fail(head.line, "expected: title \"text\"")
        title = t[1].text; continue
      else:
        let k = kindOf(w)
        if k.isSome and t.len >= 2 and t[1].kind in {tkWord, tkString}:
          let l = Layer(id: t[1].text, word: w, kind: k.get, line: head.line)
          if l.id in byId: fail(head.line, "duplicate layer id '" & l.id & "'")
          for i in 2 ..< t.len:
            case t[i].kind
            of tkAttr: l.attrs[t[i].key] = t[i].val
            of tkString: l.label = t[i].text
            else: fail(t[i].line, "unexpected '" & t[i].text & "' in layer statement")
          layers.add l; byId[l.id] = l
          continue
    # edge statement: group (-> group)* with groups = id (, id)*
    var groups: seq[seq[string]]
    var i = 0
    var dashed = false
    while i < t.len:
      var grp: seq[string]
      while true:
        if i >= t.len or t[i].kind notin {tkWord, tkString}:
          fail(t[min(i, t.high)].line, "expected a layer id, got '" & (if i < t.len: t[i].text else: "end of line") & "'")
        grp.add t[i].text; inc i
        if i < t.len and t[i].kind == tkComma: inc i
        else: break
      groups.add grp
      if i < t.len and t[i].kind == tkOp:
        if t[i].text notin ["->", "-->"]: fail(t[i].line, "network edges use -> (or --> for a dashed skip connection)")
        if t[i].text == "-->": dashed = true
        inc i
        if i >= t.len: fail(t[i - 1].line, "'->' needs a target")
      else: break
    if groups.len < 2: fail(head.line, "unknown statement '" & head.text & "' (a layer is: kind id [attr=value ...])")
    if i < t.len: fail(t[i].line, "unexpected '" & t[i].text & "' after the edge")
    for k in 0 ..< groups.high:
      for a in groups[k]:
        for b in groups[k + 1]: edges.add (a, b, head.line)
  if not opened: raise newException(ValueError, "empty input: expected a 'network' block")
  if not closed: raise newException(ValueError, "missing closing '}'")
  if layers.len == 0: raise newException(ValueError, "the network has no layers")
  for (a, b, line) in edges:
    if a notin byId: fail(line, "unknown layer '" & a & "'")
    if b notin byId: fail(line, "unknown layer '" & b & "'")
    byId[b].ins.add a
    byId[a].outs.add b
  # topological order (Kahn), keeping declaration order among ready layers
  var indeg = initTable[string, int]()
  for l in layers: indeg[l.id] = l.ins.len
  var order: seq[Layer]
  var ready: seq[Layer]
  for l in layers:
    if indeg[l.id] == 0: ready.add l
  while ready.len > 0:
    let l = ready[0]
    ready.delete(0)
    order.add l
    for o in l.outs:
      dec indeg[o]
      if indeg[o] == 0: ready.add byId[o]
  if order.len != layers.len:
    for l in layers:
      if indeg[l.id] > 0: fail(l.line, "the network has a cycle through layer '" & l.id & "' (feed-forward networks only)")
  for l in order:
    if l.kind != lkInput and l.ins.len == 0:
      fail(l.line, "layer '" & l.id & "' has no input (connect it with ->)")
    var ins: seq[Layer]
    for s in l.ins: ins.add byId[s]
    inferLayer(l, ins)
  # edge labels: shapes on edges by default for compact style
  let edgeShapes = if shapesMode == "edges": true elif shapesMode == "cards" or shapesMode == "none": false else: compact
  result = buildGraph(title, order, compact, summary, edgeShapes, dir, themeName, legend, wrapW)
  # keep declaration order for nodes (layout ties follow it)
  var rank = initTable[string, int]()
  for i, l in layers: rank[l.id] = i
  result.nodes.sort(proc(a, b: Node): int = cmp(rank[a.id], rank[b.id]))
  result.validate()

proc detectNetwork*(input: string): bool =
  var i = 0
  while i < input.len:
    if input[i] in {' ', '\t', '\r', '\n'}: inc i
    elif input[i] == '#' or (input[i] == '/' and i + 1 < input.len and input[i + 1] == '/'):
      while i < input.len and input[i] != '\n': inc i
    else: break
  let kw = "network"
  if input.len >= i + kw.len and input.substr(i, i + kw.len - 1).toLowerAscii == kw:
    let j = i + kw.len
    return j >= input.len or input[j] in {' ', '\t', '\r', '\n', '"', '{'}

registerPlugin(DiagramPlugin(name: "network", detect: detectNetwork, parse: parseNetwork, postLayout: nil))
