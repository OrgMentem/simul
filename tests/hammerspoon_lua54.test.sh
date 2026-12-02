#!/bin/bash
# Syntax only: never execute the module or contact Hammerspoon.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v uv >/dev/null 2>&1 || { echo 'FAIL Lua 5.4 parse requires uv and lupa; check not skipped' >&2; exit 1; }
uv run --no-project --with lupa python - "${HAMMERSPOON_SOURCE:-connectors/hammerspoon/simul.lua}" <<'PY'
import pathlib
import sys
try:
    from lupa.lua54 import LuaRuntime
except ImportError as error:
    raise SystemExit(f"FAIL Lua 5.4 parse requires lupa.lua54; check not skipped: {error}")
path = pathlib.Path(sys.argv[1])
lua = LuaRuntime(unpack_returned_tuples=True)
version = lua.execute("local text, name = ...; assert(load(text, name, 't')); return _VERSION", path.read_text(), "@" + str(path))
assert version == "Lua 5.4", version
print(f"ok {version} parse: {path}")
PY
