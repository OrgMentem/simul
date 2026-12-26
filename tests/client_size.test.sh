#!/bin/bash
# Tern gives a block one view for every client of its pane, and `cx.cols`
# and `cx.rows` are the size of the client that used the pane last; a client
# that comes back (the phone after an unlock) sends no resize. So a view that
# picks its structure from that size is wrong on one client whenever the Mac
# and the phone both look (dev/kit-decisions.md 31, dev/ui-bundles-plan.md).
# Draw one tree and let CSS pick the layout instead.
#
# This ratchet counts the reads of the pane's size in each Luau file and
# fails when a file reads it more often than its ceiling below, or a new file
# starts to. When a file reads it less often, lower its ceiling in the same
# change. Exits 1 on failure.
set -u
cd "$(dirname "$0")/.."

# The stored sizes are fields; `V.settings_rows(ctx)` in lib/v_cold.luau is a call, not a size.
pattern='cx\.cols|cx\.rows|\b(C|Contracts)\.(narrow|desk|pane_class)\b|\b(settings|desk)_(cols|rows)\b([^(]|$)'

# Ceilings, 2026-12-16. Copies from spheres/ (tools/spheres-copy) count in both places.
ceiling() {
	case $1 in
	roster.luau) echo 25 ;;
	lib/contracts.luau) echo 27 ;;
	lib/v_lanes.luau) echo 19 ;;
	spheres/host.luau) echo 8 ;;
	lib/v_projects.luau) echo 5 ;;
	lib/v_sheets.luau) echo 4 ;;
	lib/menus.luau | lib/run_layer.luau | lib/v_dock.luau) echo 4 ;;
	lib/v_layer_sheet.luau | lib/v_recent_closed.luau | lib/v_spheres_edit.luau | spheres/lib/v_spheres_edit.luau) echo 3 ;;
	lib/kit_view.luau | lib/v_asks.luau | lib/v_new.luau | spheres/lib/kit_view.luau) echo 2 ;;
	# Picks a frame op, not what is drawn: with another client's size the reveal goes out as before (field_shows).
	lib/text_leave.luau) echo 2 ;;
	# Drops rows above the marked one, as a scroll: Tern does not scroll its menu, so CSS cannot do it. Only a key
	# opens this menu, so the size is of the client that has the keys.
	lib/key_menu.luau) echo 2 ;;
	lib/v_layer_cards.luau) echo 1 ;;
	*) echo 0 ;;
	esac
}

fail=0
total=0
for file in *.luau lib/*.luau spheres/*.luau spheres/lib/*.luau; do
	[ "${file##*/}" = tern.d.luau ] && continue
	n=$(grep -o -E "$pattern" "$file" | wc -l | tr -d ' ')
	max=$(ceiling "$file")
	total=$((total + n))
	if [ "$n" -gt "$max" ]; then
		echo "FAIL $file reads the pane's size $n times (ceiling $max): draw one tree and let CSS pick the layout"
		grep -n -E "$pattern" "$file" | sed 's/^/  /'
		fail=1
	elif [ "$n" -lt "$max" ]; then
		echo "note $file reads the pane's size $n times: lower its ceiling in tests/client_size.test.sh to $n"
	fi
done
[ "$fail" = 0 ] && echo "ok   the pane's size is read $total times, none above its file's ceiling"
exit "$fail"
