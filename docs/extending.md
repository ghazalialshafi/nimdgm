# Adding a diagram language

A plugin is one file in `src/diagrams/` that builds a `GraphIR` and registers itself. Nothing in `core/` changes.

```nim
import std/strutils
import ../core/ir
import plugin

proc detect(input: string): bool = input.strip.startsWith("chain:")

proc parse(input: string): GraphIR =
  result = newGraph("chain")
  var prev = ""
  for id in input.strip[6 .. ^1].split(','):
    let n = newNode(id.strip, role = nrProcess)
    result.nodes.add n
    if prev.len > 0: result.edges.add newEdge(prev, n.id)
    prev = n.id

proc postLayout(g: var GraphIR) =          # optional (may be nil): runs after layout and routing
  for e in g.edges: e.width = 2.5          # e.g. tweak geometry or add annotations

registerPlugin(DiagramPlugin(name: "chain", detect: detect, parse: parse, postLayout: postLayout))
```

Import the file once (for the CLI, add it to the import line in `src/nimdgm.nim`). Later registrations are tried first,
so a plugin can shadow another. `parse` should raise `ValueError` with a line number and the fix.

## Without text: the fluent API
```nim
import nimdgm
var d = newDiagram("Causal model").direction(dirLR).theme("okabe_ito")
discard d.node("Z", "Age").role(nrConfounder).badge("Z")
discard d.node("X", "Smoking").role(nrExposure)
discard d.node("Y", "Lung cancer").role(nrOutcome)
discard d.edge("Z", "X"); discard d.edge("X", "Y").label("effect").dashed
discard d.covariance("Z", "Y"); discard d.edge("Y", "Y")
var g = d.build()                                  # validated GraphIR
var o = defaultOptions()
o.fontPath = "fonts/DejaVuSans.ttf"
renderGraphToFile(g, "model.svg", o)
```
