#!/usr/bin/env bash
# A file on a render, key or poll path that requires inside a function has the
# cached `require` of lib/once.luau: Tern's `require` asks the file system on
# every call.
set -euo pipefail
cd "$(dirname "$0")/.."
fail=0
for f in roster.luau window.luau host.luau lib/menus.luau lib/v_card.luau lib/run_layer.luau; do
	if grep -qE '^[[:space:]]+[^-]*require\(' "$f" && ! grep -q '^local require = require(".*once")' "$f"; then
		echo "$f requires inside a function without lib/once"
		fail=1
	fi
done
exit $fail
