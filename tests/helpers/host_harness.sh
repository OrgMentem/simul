#!/bin/bash
# Runs one cases module against the real host half and its real modules, with an
# isolated in-memory Tern (tests/helpers/focus_runtime.luau).
#
#   bash tests/helpers/host_harness.sh CASES   (tests/helpers/CASES.luau, with `run()`)
#
# The cases module patches the fake Tern (`on`, `pane`, ...) and then requires
# "./host", which gives { tick, busy }: the look loop's step and the
# `tern inspect` busy flag.
set -euo pipefail
cases=$1
cd "$(dirname "$0")/../.."
copy=$(mktemp -d /tmp/host-harness.XXXXXX)
trap 'rm -rf "$copy"' EXIT
mkdir -p "$copy/lib" "$copy/tests/helpers" "$copy/tests/samples"
cp tests/helpers/*.luau "$copy/tests/helpers/"
cp tests/samples/*.luau "$copy/tests/samples/"
for file in lib/*.luau roster.luau host.luau; do
  case "$file" in lib/*) runtime='../tests/helpers/focus_runtime';; *) runtime='./tests/helpers/focus_runtime';; esac
  { printf 'setfenv(1, setmetatable({tern = require("%s").tern, os = setmetatable({time = require("%s").time or os.time}, {__index = os})}, {__index = getfenv()}))\n' "$runtime" "$runtime"; cat "$file"; } > "$copy/$file"
done
# host.luau requires the roster first; the roster is only loaded here.
echo 'return {}' >> "$copy/roster.luau"
cat >> "$copy/host.luau" <<'LUA'
return {tick=tick,busy=function() return inspect_busy end,links=function() return links end,parted=function() return Proc.parted end}
LUA
printf 'require("./tests/helpers/%s").run()\n' "$cases" > "$copy/run.luau"
(cd "$copy" && luau run.luau)
