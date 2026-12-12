#!/bin/sh
# One-time setup for the differential fuzzer (needs git, node, python3, nim):
#   - clones the reference dagitty implementation (github.com/jtextor/dagitty; it is only used as a test oracle, nothing from it is
#     copied into nimdgm and nothing is redistributed) into /tmp/oracle
#   - installs networkx (a second, independent d-separation implementation)
#   - builds the nimdgm side of the comparison
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p /tmp/oracle
[ -d /tmp/oracle/dagitty ] || git clone --depth 1 https://github.com/jtextor/dagitty.git /tmp/oracle/dagitty
python3 -m pip install -q networkx 2>/dev/null || python3 -m pip install -q --break-system-packages networkx
nim c -d:release --hints:off --warnings:off -o:/tmp/causal_driver "$HERE/driver.nim"
echo "ready: python3 $HERE/fuzz.py 1500 [seed]"
