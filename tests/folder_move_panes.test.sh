#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
exec bun test tests/folder_move_panes.test.ts
