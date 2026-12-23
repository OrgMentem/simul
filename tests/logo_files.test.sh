#!/bin/bash
# The logo search (lib/logo_files.luau `Files.argv`) with the system's find.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d /tmp/logo-files.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
root="$tmp/my [work]"
file() { mkdir -p "$(dirname "$root/$1")"; head -c "$2" /dev/zero >"$root/$1"; }
file app/logo.png 262144
file app/Icon.PNG 300
file app/a/b/c/d/small-mark.png 1853
file app/too-big-logo.png 262145
file app/lfs/logo.png 130
file app/brand/tiny-logo.svg 160
file app/node_modules/x/logo.png 1853
file app/.git/logo.png 1853
file app/bookmark.png 1853
file app/brand/logo.svg 1853
file app/brand/Logo.JPEG 1853
file app/brand/icon.jpg 1853
file app/Some.app/icon.png 1853
file app/logo.webp 1853
cp -R lib "$tmp/lib"
cat >"$tmp/argv.luau" <<LUA
for _, word in require("./lib/logo_files").argv({ "$root", "$root/none" }) do print(word) end
LUA
argv=()
while IFS= read -r word; do argv+=("$word"); done < <(luau "$tmp/argv.luau")
got=$({ "${argv[@]}" 2>/dev/null || true; } | tr '\0' '\n' | sed "s|^$tmp/my \[work\]/||" | LC_ALL=C sort | tr '\n' ' ')
want="app/Icon.PNG app/a/b/c/d/small-mark.png app/brand/Logo.JPEG app/brand/icon.jpg app/brand/logo.svg app/brand/tiny-logo.svg app/logo.png "
if [ "$got" != "$want" ]; then
	echo "FAIL the search found: $got"
	exit 1
fi
echo "ok the search finds logo, icon and mark files of a fitting size, four folders deep"
