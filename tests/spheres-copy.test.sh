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
	if out=$(python3 "$pkg/tools/spheres-copy" --check "$@" 2>&1); then
		echo 'FAIL: accepted a stale copy of styles/move.css' >&2
		return 1
	fi
	grep -Fx 'Run tools/spheres-copy; stale: styles/move.css' <<<"$out"
}

expect_stale
python3 "$pkg/tools/spheres-copy" --check --staged-css-strip "$strip"
printf '\n.copy-check-test { color: red; }\n' >> "$pkg/styles/move.css"
python3 "$strip" "$pkg"
expect_stale --staged-css-strip "$strip"
