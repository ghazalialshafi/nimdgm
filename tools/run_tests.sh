#!/bin/sh
# Runs every test suite and prints the real counts. Exit status 1 if any test fails, any suite does not compile, or a suite
# reports no tests at all.   Usage (project root):   tools/run_tests.sh [suite-file ...]
cd "$(dirname "$0")/.." || exit 1
SUITES="${*:-tests/test_purevg.nim tests/test_core.nim dagre_nim/tests/test_additions.nim tests/test_pdf.nim tests/test_causal.nim tests/test_sem.nim tests/test_perf.nim tests/test_journal.nim tests/test_golden.nim}"
total=0; failed=0; broken=0; n=0
for t in $SUITES; do
  out=$(nim c -r --hints:off --warnings:off -o:/tmp/nimdgm_suite_bin "$t" 2>&1)
  ok=$(printf '%s\n' "$out" | grep -c '\[OK\]')
  bad=$(printf '%s\n' "$out" | grep -c '\[FAILED\]')
  n=$((n+1)); total=$((total+ok)); failed=$((failed+bad))
  status="ok"
  if [ "$bad" -gt 0 ]; then status="FAILED"; printf '%s\n' "$out" | grep -E 'FAILED|Check failed|Unhandled' | head -20
  elif [ "$ok" -eq 0 ]; then status="NO TESTS RAN (compile error?)"; broken=$((broken+1)); printf '%s\n' "$out" | tail -5
  fi
  printf '%-40s %4d passed  %s\n' "$t" "$ok" "$status"
done
printf 'total: %d tests passed in %d suites, %d failed, %d broken\n' "$total" "$n" "$failed" "$broken"
[ "$failed" -eq 0 ] && [ "$broken" -eq 0 ]
