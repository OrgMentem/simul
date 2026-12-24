#!/bin/bash
# Runs the block of Spheres without Simul against its real modules, with an
# isolated in-memory Tern (tests/helpers/focus_runtime.luau).
set -euo pipefail
cd "$(dirname "$0")/.."
copy=$(mktemp -d /tmp/spheres-host.XXXXXX)
trap 'rm -rf "$copy"' EXIT
mkdir -p "$copy/lib" "$copy/spheres/lib" "$copy/tests/helpers"
cp lib/*.luau "$copy/lib/"
cp tests/helpers/*.luau "$copy/tests/helpers/"
for file in spheres/lib/*.luau spheres/host.luau; do
  case "$file" in spheres/lib/*) runtime='../../tests/helpers/focus_runtime';; *) runtime='../tests/helpers/focus_runtime';; esac
  { printf 'setfenv(1, setmetatable({tern = require("%s").tern}, {__index = getfenv()}))\n' "$runtime"; cat "$file"; } > "$copy/$file"
done
echo 'return true' >> "$copy/spheres/host.luau"
printf 'require("./tests/helpers/spheres_host_cases").run()\n' > "$copy/run.luau"
(cd "$copy" && luau run.luau)
