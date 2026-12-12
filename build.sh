#!/bin/sh
# Builds the nimdgm CLI (pure Nim: stdlib + libc/libm only, no external libraries).
set -e
cd "$(dirname "$0")"
nim c -d:release -o:bin/nimdgm src/nimdgm_cli.nim
echo "run: bin/nimdgm examples/causal_dag.dgm out.png"
