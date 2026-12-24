#!/bin/bash
# Saves the image on the Mac's clipboard for Simul (lib/images.luau).
#
#   clip-image.sh
#
# The file goes in this user's own folder (tools/private-dir.sh simul:
# mode 700, of this user, no link), under a name no other paste has, from any
# roster or window: mktemp makes it, the time first. The image is written to
# that fresh file and then renamed to BASE.png (a PNG, or a TIFF converted with
# sips) or BASE.jpg (a JPEG); nothing is written through a path that was
# there before. The script prints the image's path on stdout and exits 0.
# With no image on the clipboard it prints nothing and exits 2; on any other
# failure it exits 1.
#
# A paste on the iPhone reaches the roster on the Mac as a paste with no text
# (Tern 0.9.11); with Universal Clipboard the Mac's clipboard then holds the
# phone's image, so the same script serves both.
set -u
umask 077

dir=$(/bin/sh "$(dirname "$0")/private-dir.sh" simul) || exit 1
base=$(mktemp "$dir/$(date +%m%d-%H%M%S)-XXXXXX") || exit 1
trap 'rm -f "$base" "$base.tiff"' EXIT

# AppleScript writes the clipboard's data in one flavour to $base (the file
# mktemp made); prints the flavour it wrote, or nothing.
save() {
	/usr/bin/osascript - "$base" "$1" <<'EOF' 2>/dev/null
on run argv
	set outPath to item 1 of argv
	set wantedType to item 2 of argv
	try
		if wantedType is "png" then
			set img to the clipboard as «class PNGf»
		else if wantedType is "jpg" then
			set img to the clipboard as JPEG picture
		else
			set img to the clipboard as TIFF picture
		end if
	on error
		return ""
	end try
	set f to open for access POSIX file outPath with write permission
	set eof f to 0
	write img to f
	close access f
	return wantedType
end run
EOF
}

# done_as EXT: the written file becomes BASE.EXT, and its path is printed.
done_as() {
	mv -f "$base" "$base.$1" || exit 1
	echo "$base.$1"
	exit 0
}

types=$(/usr/bin/osascript -e 'clipboard info' 2>/dev/null) || { echo "clip-image: cannot read the clipboard" >&2; exit 1; }
# A listed flavour whose save failed: there is an image, so not exit 2.
failed=
case "$types" in
*PNGf*)
	wrote=$(save png) || failed=1
	[ "$wrote" = png ] && done_as png
	;;
esac
case "$types" in
*JPEG*)
	wrote=$(save jpg) || failed=1
	[ "$wrote" = jpg ] && done_as jpg
	;;
esac
case "$types" in
*TIFF*)
	wrote=$(save tiff) || failed=1
	if [ "$wrote" = tiff ]; then
		mv -f "$base" "$base.tiff" || exit 1
		/usr/bin/sips -s format png "$base.tiff" --out "$base.png" >/dev/null 2>&1
		status=$?
		[ $status -eq 0 ] && [ -s "$base.png" ] && { echo "$base.png"; exit 0; }
		rm -f "$base.png"
		exit 1
	fi
	;;
esac
[ -z "$failed" ] || { echo "clip-image: cannot save the clipboard's image" >&2; exit 1; }
exit 2
