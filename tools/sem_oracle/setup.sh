#!/bin/sh
# One-time setup for the SEM differential fuzzer (needs R with the packages lavaan and jsonlite, and nim).
#   Debian/Ubuntu:  sudo apt-get install r-base-core r-cran-lavaan r-cran-jsonlite
# lavaan (GPL >= 2) is used only as a test oracle; nothing of it is copied into nimdgm.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
Rscript -e 'suppressMessages({library(lavaan); library(jsonlite)}); cat("lavaan", as.character(packageVersion("lavaan")), "ok\n")'
nim c -d:release --hints:off --warnings:off -o:/tmp/sem_driver "$HERE/driver.nim"
echo "ready: python3 $HERE/fuzz.py 1000 [seed]"
