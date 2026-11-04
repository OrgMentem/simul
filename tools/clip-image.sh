#!/bin/bash
# Saves the image on the Mac's clipboard for Agent Radar (lib/images.luau).
#
#   clip-image.sh BASE
#
# BASE is the file's path without an extension. The script writes BASE.png
# (a PNG, or a TIFF converted with sips) or BASE.jpg (a JPEG), prints that
# path on stdout and exits 0. With no image on the clipboard it prints
# nothing and exits 2; on any other failure it exits 1.
#
# A paste on the iPhone reaches the roster on the Mac as a paste with no text
# (Tern 0.9.11); with Universal Clipboard the Mac's clipboard then holds the
# phone's image, so the same script serves both.
set -u
umask 077

base=${1:?usage: clip-image.sh BASE}
mkdir -p "$(dirname "$base")" || exit 1

# AppleScript writes the clipboard's data in one flavour; prints the
# flavour it wrote, or nothing.
save() {
	/usr/bin/osascript - "$1" "$2" <<'EOF' 2>/dev/null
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

types=$(/usr/bin/osascript -e 'clipboard info' 2>/dev/null)
case "$types" in
*PNGf*)
	[ "$(save "$base.png" png)" = png ] && { echo "$base.png"; exit 0; }
	;;
esac
case "$types" in
*JPEG*)
	[ "$(save "$base.jpg" jpg)" = jpg ] && { echo "$base.jpg"; exit 0; }
	;;
esac
case "$types" in
*TIFF*)
	if [ "$(save "$base.tiff" tiff)" = tiff ]; then
		/usr/bin/sips -s format png "$base.tiff" --out "$base.png" >/dev/null 2>&1
		status=$?
		rm -f "$base.tiff"
		[ $status -eq 0 ] && [ -s "$base.png" ] && { echo "$base.png"; exit 0; }
		exit 1
	fi
	;;
esac
exit 2
