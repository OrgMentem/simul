#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

python3 tools/spheres-copy --check
strip=${CSS_STRIP-$HOME/@dev/tern-plugins/tools/css-strip}
if [[ -z ${CSS_STRIP+x} && ! -f $strip ]]; then
	echo 'skipped: css-strip not found (set CSS_STRIP to the css-strip path)'
	exit 0
fi

pkg=$(mktemp -d)
trap 'rm -rf "$pkg"' EXIT
mkdir "$pkg/tools"
cp plugin.toml "$pkg/"
cp -R lib styles spheres "$pkg/"
cp tools/spheres-copy tools/project-inventory.ts tools/spheres-write.sh tools/sphere-signals.sh "$pkg/tools/"
python3 "$strip" "$pkg"

expect_stale() {
	local out
	if out=$(python3 "$pkg/tools/spheres-copy" --check "${@:2}" 2>&1); then
		echo "FAIL: accepted stale CSS: $1" >&2
		return 1
	fi
	grep -Fx "Run tools/spheres-copy; stale: $1" <<<"$out"
}

expect_stale 'styles/project-setup.css, styles/move.css, spheres/styles/top.css, spheres/styles/info.css, spheres/styles/view-menu.css, lib/spheres_view_kind.luau, spheres/lib/spheres_view_kind.luau, spheres/plugin.toml'
python3 "$pkg/tools/spheres-copy" --check --staged-css-strip "$strip"
printf '\n.copy-check-test { color: red; }\n' >> "$pkg/styles/move.css"
printf '\n.copy-check-test { color: red; }\n' >> "$pkg/styles/top.css"
python3 "$strip" "$pkg"
expect_stale 'styles/move.css, styles/top.css' --staged-css-strip "$strip"
