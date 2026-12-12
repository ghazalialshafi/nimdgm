#!/usr/bin/env python3
"""Runs commands and reports wall time and peak memory (max RSS of the child).
usage: run.py [--timeout S] -- cmd args...        (prints one line:  seconds  peakMB  exitcode)"""
import resource, subprocess, sys, time
args = sys.argv[1:]
timeout = 600
if args and args[0] == "--timeout": timeout = float(args[1]); args = args[2:]
if args and args[0] == "--": args = args[1:]
t = time.time()
p = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
try:
    _, err = p.communicate(timeout=timeout)
    rc = p.returncode
except subprocess.TimeoutExpired:
    p.kill(); err = b"timeout"; rc = -9
dt = time.time() - t
peak = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024
print(f"{dt:8.2f} s {peak:8.0f} MB  exit {rc}" + (("   " + err.decode().strip().splitlines()[-1][:150]) if rc != 0 and err else ""))
