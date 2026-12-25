#!/bin/bash
# Run the spheres library, policy extension and CLI tests. Requires Bun.
# tools/release-gate runs this file too, with more options for `bun test`.
# 6 worker processes, and 120 seconds a test. Many tests start omp or the Simul
# CLI several times, and one file at a time with Bun's 5-second default took
# 900 seconds and failed on timeouts on a busy machine (2026-12-15, the 0.415.6
# publish). The limit only stops a hang: with 30 seconds, four of the ten gates
# of 2026-12-25 failed on load alone. A test that sets its own timeout keeps it.
# One heavy run at a time on the machine: tools/heavy-tests-lock waits for a
# gate or another agent's run to finish.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root/spheres"
exec "$root/tools/heavy-tests-lock" bun test --parallel=6 --timeout=120000 "$@"
