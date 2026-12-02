#!/usr/bin/env python3
"""A/B timing of two executables on one command, alternating runs.

Usage: bench/ab.py RUNS EXE_A EXE_B -- ARGS...

Each run's stdout goes to /dev/null. Prints the minimum and median wall time
and CPU time (user + system) of each executable.
"""
import os
import statistics
import sys
import time


def run(argv):
    start = time.perf_counter()
    pid = os.fork()
    if pid == 0:
        fd = os.open(os.devnull, os.O_WRONLY)
        os.dup2(fd, 1)
        os.execv(argv[0], argv)
    _, _, usage = os.wait4(pid, 0)
    return time.perf_counter() - start, usage.ru_utime + usage.ru_stime


def main():
    runs = int(sys.argv[1])
    a, b = sys.argv[2], sys.argv[3]
    args = sys.argv[sys.argv.index("--") + 1:]
    for exe in (a, b):
        if not os.access(exe, os.X_OK):
            sys.exit(f"not executable: {exe}")
    results = {a: [], b: []}
    for _ in range(runs):
        for exe in (a, b):
            results[exe].append(run([exe, *args]))
    for exe in (a, b):
        walls = [w for w, _ in results[exe]]
        cpus = [c for _, c in results[exe]]
        print(f"{exe}: wall min {min(walls):.3f} med {statistics.median(walls):.3f}"
              f"  cpu min {min(cpus):.3f} med {statistics.median(cpus):.3f}")


if __name__ == "__main__":
    main()
