#!/bin/bash
# The spheres and focus readers name only Simul's own folders.
set -euo pipefail
cd "$(dirname "$0")/.."
if grep -nE '"/agent-domains(/|")|"/domains\.json"' lib/spheres_file.luau lib/focus.luau; then
  echo 'FAIL an old config or state folder remains'
  exit 1
fi
echo 'ok readers name only the new folders'
