#!/bin/bash
# Check the generated carousel and media rules. The styles in plugin.toml
# may total at most 262,144 bytes as Tern loads them. tern-release and
# tern-sandbox strip comments and unused whitespace before Tern reads them.
# Measure that copy with css-strip, not the source files. Exits 1 on failure.
set -u
cd "$(dirname "$0")/.."
fail=0
# Approved rename exception: equal spare space, not equal total widths.
# Measured at 760 and 390 px with the badge and a three-digit hidden count.
if ! grep -Fqx '.ar-app .ar-fc-seg.ar-fc-seg { display: flex; flex: 1 1 auto; align-items: center; justify-content: center; gap: 5px; min-width: 0; height: 100%; padding: 0 7px; border-radius: 8px; color: var(--t2); font: 500 13px/1 var(--sans); white-space: nowrap; }' styles/focus.css; then
	echo 'FAIL the sphere options must retain content-based widths'
	fail=1
fi
# The keyboard's ring is a Mac's, and a phone draws the same tree: a rule that lays a Kit part out for the
# ring must not reach a touch client (lib/kit_walk.luau).
if grep -n ':has(\.is-kbd)' styles/*.css spheres/styles/*.css | grep -v ':[[:space:]]*html:not(\.tn-touch) '; then
	echo 'FAIL a rule that shows a part for the ring must start with html:not(.tn-touch)'
	fail=1
fi
if ! python3 tools/carousel-css.py --check; then
	fail=1
fi
styles=()
for manifest in plugin.toml spheres/plugin.toml; do
	root=${manifest%plugin.toml}
	while IFS= read -r path; do styles+=("$root$path"); done < <(
		sed -n 's/^styles = \[\(.*\)\]$/\1/p' "$manifest" | tr -d '" ' | tr ',' '\n'
	)
done
# Each 1100 and 900 px width block is followed by its pane copy (tools/pane_css.py).
if ! python3 -B tools/pane_css.py --check "${styles[@]}"; then
	fail=1
fi
# Each marked phone width block has its short copy (tools/short_css.py).
if ! python3 -B tools/short_css.py --check "${styles[@]}"; then
	fail=1
fi
strip=${CSS_STRIP-$HOME/@dev/tern-plugins/tools/css-strip}
if [ -z "${CSS_STRIP+x}" ] && [ ! -e "$strip" ]; then
	echo "skipped: css-strip not found (set CSS_STRIP to tern-plugin-kit's tools/css-strip to check the 256 KiB style limit)"
	exit "$fail"
fi
if [ ! -f "$strip" ] || [ ! -x "$strip" ]; then
	echo "FAIL CSS_STRIP must name an executable file: $strip"
	exit 1
fi
for package in . spheres; do
	if ! sizes=$("$strip" --size "$package"); then
		echo "FAIL css-strip could not read the styles in $package/plugin.toml"
		fail=1
		continue
	fi
	total=$(echo "$sizes" | sed -n 's/^total //p')
	limit=$((256 * 1024))
	if [ "$total" -gt "$limit" ]; then
		echo "FAIL $package styles total $total bytes as loaded, over Tern's limit of $limit"
		fail=1
	else
		echo "ok   $package styles total $total bytes as loaded (Tern limit: $limit)"
	fi
done
exit $fail
