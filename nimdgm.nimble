version     = "0.11.0"
author      = "Ghazali"
description = "nimdgm: a pure-Nim scientific & structured diagramming engine (causal DAGs, SEM, pathways, PRISMA, neural nets) to PNG / GIF / SVG / PDF"
license     = "MIT"
srcDir      = "src"
bin         = @["nimdgm_cli"]
namedBin["nimdgm_cli"] = "nimdgm"
requires "nim >= 2.0.0"
