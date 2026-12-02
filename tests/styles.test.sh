#!/bin/bash
# The plugin's styles: carousel.css is what tools/carousel-css.py writes (its
# layout is written four times, and only the generator keeps the copies the
# same), each 1100 and 900 px width block has its pane copy, each marked phone
# width block has its short copy, and the styles plugin.toml lists total less
# than 256 KiB as Tern loads them (Tern refuses a plugin whose styles are larger: "not a usable
# plugin … styles are larger than 256 KiB" in tern.log, and the roster never
# opens). Tern counts raw bytes, but tern-release and tern-sandbox give it the
# files without comments, the spaces CSS never reads or their newlines (each
# file is one line; tools/css-strip in tern-plugin-kit, whose --where maps
# Tern's style error back to a source line), so comments, indents, line
# breaks and the spaces around { } ; : cost nothing; that size is the one
# measured. Exits 1 on a failure.
set -u
cd "$(dirname "$0")/.."
fail=0
# Approved rename exception: equal spare space, not equal total widths.
# Measured at 760 and 390 px with the badge and a three-digit hidden count.
if ! grep -Fqx '.ar-app .ar-fc-seg.ar-fc-seg { display: flex; flex: 1 1 auto; align-items: center; justify-content: center; gap: 5px; min-width: 0; height: 100%; padding: 0 7px; border-radius: 8px; color: var(--t2); font: 500 13px/1 var(--sans); white-space: nowrap; }' styles/focus.css; then
	echo 'FAIL the sphere options must retain content-based widths'
	fail=1
fi
if ! python3 tools/carousel-css.py --check; then
	fail=1
fi
# Each 1100 and 900 px width block is followed by its pane copy (tools/pane_css.py).
if ! python3 -B tools/pane_css.py --check $(sed -n 's/^styles = \[\(.*\)\]$/\1/p' plugin.toml | tr -d '" ' | tr ',' ' '); then
	fail=1
fi
# Each marked phone width block has its short copy (tools/short_css.py).
if ! python3 -B tools/short_css.py --check $(sed -n 's/^styles = \[\(.*\)\]$/\1/p' plugin.toml | tr -d '" ' | tr ',' ' '); then
	fail=1
fi
strip=${CSS_STRIP:-$HOME/@dev/tern-plugins/tools/css-strip}
if [ ! -x "$strip" ]; then
	echo "FAIL $strip is missing (tern-plugin-kit's tools/css-strip; set CSS_STRIP)"
	exit 1
fi
if ! sizes=$("$strip" --size .); then
	echo "FAIL css-strip could not read the styles plugin.toml lists"
	exit 1
fi
total=$(echo "$sizes" | sed -n 's/^total //p')
limit=$((256 * 1024))
# A margin under the limit: the next feature must not find it used up.
# 8 KiB again since 0.199.1: runs of rules under the roster prefix
# `.sf-region[data-surface=…]` are nested blocks (about 7 KB less).
margin=$((248 * 1024))
if [ "$total" -ge "$margin" ]; then
	echo "FAIL the styles total $total bytes as loaded: less than 8 KiB left under Tern's limit of $limit"
	fail=1
else
	echo "ok   the styles total $total bytes as loaded, under $limit"
fi
exit $fail
