#!/bin/bash
# Load the actual single-file module under Luau. Nothing reaches Hammerspoon.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "$PWD/tests/.hammerspoon.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
source=${HAMMERSPOON_SOURCE:-hammerspoon/agent_radar.lua}
# Long strings keep every byte, including Lua escapes, unchanged.
if grep -qF ']========]' "$source"; then echo 'FAIL source string delimiter collision'; exit 1; fi
{
  printf 'local source = [========[\n'
  cat "$source"
  printf '\n]========]\n'
  for suite in parser text writer lifecycle; do
    if [ -f "tests/helpers/hammerspoon_${suite}.luau" ]; then
      printf 'require("../helpers/hammerspoon_%s")(source)\n' "$suite"
    fi
  done
} > "$tmp/run.luau"
luau "$tmp/run.luau"
