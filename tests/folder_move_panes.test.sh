#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Each test starts the pane tool as a new Bun process 20 to 40 times, 1 to 2
# seconds on a quiet machine. Bun's 5-second default failed at load 106-171
# (2026-12-15), so use the same 30 seconds a test as tests/spheres.test.sh.
exec bun test --timeout=30000 tests/folder_move_panes.test.ts
