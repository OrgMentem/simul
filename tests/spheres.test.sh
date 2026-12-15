#!/bin/bash
# Run the spheres library, policy extension and CLI tests. Requires Bun.
# The same flags as tools/release-gate: 6 worker processes, and 30 seconds a
# test. Many tests start omp or the Simul CLI several times, and one file at
# a time with Bun's 5-second default took 900 seconds and failed on timeouts
# on a busy machine (2026-12-15, the 0.415.6 publish).
# One heavy run at a time on the machine: tools/heavy-tests-lock (shared with
# tools/release-gate) waits for a gate or another agent's run to finish.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root/spheres"
exec "$root/tools/heavy-tests-lock" bun test --parallel=6 --timeout=30000
