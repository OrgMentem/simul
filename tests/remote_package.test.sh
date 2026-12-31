#!/bin/bash
# The package for another host holds every module it requires, no styles, and
# Simul's id and version.
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
tools/remote-package "$dir/out" >/dev/null
# A read-only release still produces an executable installer with its file list.
mkdir -p "$dir/release/tools"
ln -s "$PWD"/{lib,omp,plugin.toml} "$dir/release/"
ln -s "$PWD"/tools/{remote-package,omp-agent-dir.sh,spheres-write.sh} "$dir/release/tools/"
cp tools/remote-setup.sh "$dir/release/tools/"
chmod 0555 "$dir/release/tools/remote-setup.sh"
"$dir/release/tools/remote-package" "$dir/readonly" >/dev/null
[ -x "$dir/readonly/install.sh" ] && cmp "$dir/out/install.sh" "$dir/readonly/install.sh" ||
	{ echo 'FAIL read-only release did not produce the same executable installer'; exit 1; }
if tools/remote-package "$dir/out" >/dev/null 2>&1; then echo 'FAIL it replaced a folder'; exit 1; fi
version=$(grep '^version = ' plugin.toml)
grep -qx "$version" "$dir/out/plugin.toml" || { echo 'FAIL another version'; exit 1; }
grep -qx 'id = "simul"' "$dir/out/plugin.toml" || { echo 'FAIL another id'; exit 1; }
if grep -Eq '^(styles|window)' "$dir/out/plugin.toml"; then echo 'FAIL it has a window part'; exit 1; fi
cat > "$dir/out/check.luau" <<'LUA'
local hooked = false
local api = { getenv = function() return "/home/x" end, on = function(name) hooked = name == "message" end }
assert(require("./lib/remote_service").install(api, function() return true end) and hooked)
LUA
(cd "$dir/out" && luau check.luau)
cat > "$dir/out/spheres.luau" <<'LUA'
-- What answers for the spheres of its folders loads without the rest of Simul.
local folder_move = require("./lib/folder_move")
assert(folder_move.bun_args("x", {})[1] == "/bin/sh")
local Service = require("./lib/remote_service")
assert(type(Service.install) == "function" and require("./lib/remote_spheres").VERSION == 1)
for _, name in { "membership", "spheres_file", "spheres", "mount_fs" } do assert(type(require("./lib/" .. name)) == "table") end
LUA
(cd "$dir/out" && luau spheres.luau)
[ -x "$dir/out/tools/spheres-write.sh" ] || { echo 'FAIL the link reader is missing'; exit 1; }
for module in $(sed -n 's|.*require("./\([a-z_]*\)").*|\1|p' "$dir"/out/lib/*.luau); do
	[ -f "$dir/out/lib/$module.luau" ] || { echo "FAIL $module.luau is missing"; exit 1; }
done
[ -f "$dir/out/omp/simul-feed.ts" ] && [ -f "$dir/out/omp/history.ts" ] && sh -n "$dir/out/omp/install.sh"
for module in $(sed -n 's|.*from "\./\([A-Za-z0-9_.-]*\)".*|\1|p' "$dir"/out/omp/*.ts); do
	[ -f "$dir/out/omp/$module" ] || { echo "FAIL $module is missing"; exit 1; }
done
echo 'ok the remote package'
