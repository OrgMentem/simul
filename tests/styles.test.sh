#!/bin/bash
# The plugin's styles: carousel.css is what tools/carousel-css.py writes (its
# layout is written four times, and only the generator keeps the copies the
# same), and the styles plugin.toml lists total less than 256 KiB (Tern
# refuses a plugin whose styles are larger: "not a usable plugin … styles are
# larger than 256 KiB" in tern.log, and the roster never opens). Exits 1 on
# either.
set -u
cd "$(dirname "$0")/.."
fail=0
if ! python3 tools/carousel-css.py --check; then
	fail=1
fi
styles=$(sed -n 's/^styles = \[\(.*\)\]$/\1/p' plugin.toml | tr -d '" ' | tr ',' ' ')
total=0
for f in $styles; do
	if [ ! -f "$f" ]; then
		echo "FAIL plugin.toml lists $f, which is missing"
		fail=1
		continue
	fi
	total=$((total + $(wc -c <"$f")))
done
limit=$((256 * 1024))
# A margin under the limit: the next feature must not find it used up.
margin=$((248 * 1024))
if [ "$total" -ge "$margin" ]; then
	echo "FAIL the styles total $total bytes: less than 8 KiB left under Tern's limit of $limit"
	fail=1
elif [ "$total" -ge "$limit" ]; then
	echo "FAIL the styles total $total bytes, Tern's limit is $limit"
	fail=1
else
	echo "ok   the styles total $total bytes, under $limit"
fi
exit $fail
