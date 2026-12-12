# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Pluggable diagram registry. A new scientific DSL is one file that builds a `DiagramPlugin` and calls
## `registerPlugin` at module level; importing the file is all the core engine needs.
import std/strutils
import ../core/ir

type
  DiagramPlugin* = ref object
    name*: string
    detect*: proc(input: string): bool {.closure.}          ## does this plugin understand the text?
    parse*: proc(input: string): GraphIR {.closure.}        ## text -> IR (raise ValueError with a clear message)
    postLayout*: proc(g: var GraphIR) {.closure.}           ## optional: adjust geometry after layout/routing (may be nil)

var registry: seq[DiagramPlugin]

proc registerPlugin*(p: DiagramPlugin) =
  ## Later registrations are tried first, so a plugin can shadow a built-in one; same name replaces.
  for i, q in registry:
    if q.name == p.name:
      registry[i] = p
      return
  registry.insert(p, 0)

proc plugins*(): seq[DiagramPlugin] = registry

proc findPlugin*(input: string): DiagramPlugin =
  for p in registry:
    if p.detect(input): return p

proc pluginByName*(name: string): DiagramPlugin =
  for p in registry:
    if p.name == name: return p

proc pluginNames*(): seq[string] =
  for p in registry: result.add p.name

proc parseDiagram*(input: string): tuple[graph: GraphIR, plugin: DiagramPlugin] =
  let p = findPlugin(input)
  if p.isNil:
    raise newException(ValueError, "no diagram plugin recognises this input (registered: " & pluginNames().join(", ") & ")")
  (p.parse(input), p)
