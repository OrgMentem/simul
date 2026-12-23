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
file app/.github/logo.svg 1853
file app/.github/workflows/build.png 1853
file app/.idea/icon.svg 1853
file app/.cache/logo.svg 1853
file app/A.xcassets/AppIcon.appiconset/16.png 1853
file app/A.xcassets/Photo.imageset/16.png 1853
file app/a/b/c/d/x_mark.png 1853
file app/a/b/c/d/e/f/logo.png 1853
file app/res/ic_launcher.webp 1853
file "app/we*[i]rd.svg" 1853
file app/weird.svg 1853
file app/sub/.git 40
cp -R lib "$tmp/lib"
cat >"$tmp/argv.luau" <<LUA
for _, word in require("./lib/logo_files").argv({ "$root", "$root/none" }, { "we*[i]rd" }) do print(word) end
LUA
argv=()
while IFS= read -r word; do argv+=("$word"); done < <(luau "$tmp/argv.luau")
got=$({ "${argv[@]}" 2>/dev/null || true; } | tr '\0' '\n' | sed "s|^$tmp/my \[work\]/||" | LC_ALL=C sort | tr '\n' ' ')
want="app/.git app/.github/logo.svg app/.idea/icon.svg app/A.xcassets/AppIcon.appiconset/16.png app/Icon.PNG app/a/b/c/d/small-mark.png app/a/b/c/d/x_mark.png app/brand/Logo.JPEG app/brand/icon.jpg app/brand/logo.svg app/brand/tiny-logo.svg app/logo.png app/logo.webp app/res/ic_launcher.webp app/sub/.git app/we*[i]rd.svg "
if [ "$got" != "$want" ]; then
	echo "FAIL the search found: $got"
	exit 1
fi
echo "ok the search finds logo, icon and mark files of a fitting size, five folders deep, and where repositories start"
