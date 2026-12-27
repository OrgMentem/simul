#!/bin/bash
# Record and compare Simul's fixture layouts without changing the plugin.
# Usage: tools/layout-diff.sh record DIR [--ref GITREF]
#        tools/layout-diff.sh compare A B
# record uses the current checkout, or a temporary detached worktree of GITREF
# under ~/.omp/wt (the only place worktrees may live).
# It writes every node under .ar-app and .sf-layer as class, rect (0.1 px), and
# text (digits replaced by #, at most 60 characters), plus one PNG per screen.
# Screens (70 total): needs-open, needs-reply (typed text and its clear button),
# working-open, projects, project-page, settings, keys, new-agent, crew-open,
# idle-open, dialog-options, dialog-own-answer, needs-open-light, settings-light at:
#   874x402, 390x844, 390x460: phone client on (460 simulates keyboard height);
#   1280x860, 760x900: phone client off. Only the two *-light screens use light.
# Tern enables hold menus only while its <=600 px phone shell draws. Landscape
# opens Settings and idle at 390 px through hold menus, then restores 874 px.
# The phone has no keys-sheet control: open it through the Mac client, then
# restore the phone client before recording. Every screen exists at every size.
# Own-answer setup opens the field at 1280x860, then restores the recorded size:
# Tern can miss an editor whose centre lies below its lane's clip.
# The actions fixture supplies the forms and project page; baseline supplies
# the dialogs (omp's ask card: its Other… tap field opens the own answer),
# the open idle card, and the open release crew.
# Card taps land on the title's left end, never a header's centre: there
# Tern's pane grip (`.tn-grip`, top centre of the pane) takes the click at
# 874x402 (Tern 0.9.27), and a card low in a short lane sits under the row.
# The dialog card opens from its pip on the needs-you lane's rail.
# compare ignores spinner strips/glyph spans, sf-spin, sf-mt-fill, sf-caret,
# and ar-ld-* decorations (including their icons): animation or clocks move them.
# Class-token order is irrelevant to CSS and is canonicalized during comparison.
# Scrollbar fa/fb classes alternate to restart a fade; their geometry still counts.
# It does not compare PNG pixels; PNGs support visual review. Other node changes
# fail, including position-only changes; size changes get a separate list.
# Dependencies: Python 3, jq, Git, Tern, and the shared tern-sandbox tool.
# Run time: about 6.5 minutes per record (70 screens); compare takes <1 second.
# Each record stops its sandbox and removes its temporary worktree on exit.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
helper=$here/tools/layout-diff.py
SB=$HOME/@dev/tern-plugins/tools/tern-sandbox

usage() {
	printf 'Usage: %s record DIR [--ref GITREF]\n       %s compare A B\n' "$0" "$0" >&2
	exit 2
}
fail() { printf 'layout-diff: %s\n' "$*" >&2; exit 2; }

case ${1:-} in
compare)
	[ "$#" -eq 3 ] || usage
	exec python3 "$helper" compare "$2" "$3"
	;;
record)
	[ "$#" -eq 2 ] || { [ "$#" -eq 4 ] && [ "$3" = --ref ]; } || usage
	;;
*) usage ;;
esac

for command in python3 jq git; do
	command -v "$command" >/dev/null || fail "missing command: $command"
done
[ -x "$SB" ] || fail "sandbox tool not found: $SB"
[ -f "$here/plugin.toml" ] || fail "plugin.toml not found in $here"
mkdir -p "$2"
out=$(cd "$2" && pwd)
[ -z "$(find "$out" -mindepth 1 -maxdepth 1 -print -quit)" ] || fail "record directory must be empty: $out"

started=$SECONDS
scratch=$(mktemp -d "${TMPDIR:-/tmp}/ar-layout.XXXXXX")
name=layout-${scratch##*.}
plugin=$here
worktree=
sandbox_started=0
screens=0
cleanup() {
	local status=$? failed=0
	trap - EXIT
	set +e
	if [ "$sandbox_started" -eq 1 ]; then
		"$SB" --plugin "$plugin" "$name" stop >/dev/null || failed=1
	fi
	if [ "$failed" -eq 0 ] && [ -n "$worktree" ]; then
		git -C "$here" worktree remove -- "$worktree" || failed=1
	fi
	if [ "$failed" -eq 0 ]; then
		rm -f -- "$scratch/tree.json" "$scratch/current.txt"
		rmdir "$scratch" || failed=1
	else
		printf 'layout-diff: cleanup failed; retained %s\n' "$scratch" >&2
	fi
	[ "$status" -ne 0 ] || status=$failed
	exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [ "$#" -eq 4 ]; then
	mkdir -p "$HOME/.omp/wt"
	worktree=$HOME/.omp/wt/simul-layout-${scratch##*.}
	git -C "$here" worktree add --detach "$worktree" "$4" >/dev/null
	plugin=$worktree
fi
export SIMUL_FIXTURE=1 SIMUL_FIXTURE_SCENARIO=actions

# Clicks can race a redraw. A failed selector click delivers no input.
t() {
	local attempt
	if [ "$1" = click ]; then
		for attempt in 1 2 3 4 5 6 7 8 9 10; do
			if "$SB" --plugin "$plugin" "$name" "$@" >/dev/null 2>&1; then return; fi
			sleep 0.3
		done
	fi
	"$SB" --plugin "$plugin" "$name" "$@"
}
wait_for() {
	local selector=$1 condition=$2 attempt attempts=${3:-24}
	for attempt in $(seq 1 "$attempts"); do
		if t ctl tree "$selector" | jq -e "$condition" >/dev/null; then return; fi
		sleep 0.25
	done
	fail "state did not appear: $selector ($condition)"
}
# A mouse click on a phone can leave Tern in typing mode: the keyboard
# layout then hides the lane toggle when a sheet or editor closes.
tap_at() {
	if [ "$phone" = on ]; then
		t ctl touch down 1 "$1" "$2" >/dev/null
		t ctl touch up 1 "$1" "$2" >/dev/null
	else
		t ctl click "$1" "$2" >/dev/null
	fi
}
tap_toggle() {
	local point
	wait_for "$1" '.count == 1'
	point=$(t ctl tree "$1" | jq -er '.nodes[0].rect | "\(.[0] + .[2] / 2) \(.[1] + .[3] / 2)"')
	# shellcheck disable=SC2086 # two coordinates
	tap_at $point
}
# A tap on the title of the first card that matches CARD, 8 px in from its
# left end (see the header: a selector click hits the element's centre).
tap_title() {
	local point
	wait_for "$1 .ar-card-title" '.count > 0'
	point=$(t ctl tree "$1 .ar-card-title" | jq -er '.nodes[0].rect | "\(.[0] + 8 | floor) \(.[1] + .[3] / 2 | floor)"')
	# shellcheck disable=SC2086 # two coordinates
	tap_at $point
}
# A tap on the needs-you lane's pip whose title contains TEXT. The rail shows
# only while a card of that lane is open: the first card opens before.
tap_needs_pip() {
	local point
	if ! t ctl tree '.ar-card.is-needs.is-open' | jq -e '.count > 0' >/dev/null; then
		tap_title '.ar-card.is-needs'
	fi
	wait_for '.ar-lane.is-needs .ar-rail-pip' "any(.nodes[]; (.title // \"\") | contains(\"$1\"))"
	point=$(t ctl tree '.ar-lane.is-needs .ar-rail-pip' | jq -er --arg text "$1" '[.nodes[] | select((.title // "") | contains($text))][0].rect | "\(.[0] + .[2] / 2 | floor) \(.[1] + .[3] / 2 | floor)"')
	# shellcheck disable=SC2086 # two coordinates
	tap_at $point
}
# A tap 6 px inside the top-left corner of the scrim DIM: its centre lies under
# the sheet's card, and the top centre under Tern's pane grip.
tap_outside() {
	local point
	wait_for "$1" '.count > 0'
	point=$(t ctl tree "$1" | jq -er '.nodes[0].rect | "\(.[0] + 6 | floor) \(.[1] + 6 | floor)"')
	# shellcheck disable=SC2086 # two coordinates
	tap_at $point
}
leave_reply() {
	# The header tap leaves the field and restores the phone's control row.
	if t ctl tree '.ar-card.is-open .ar-reply.is-active' | jq -e '.count > 0' >/dev/null; then
		tap_title '.ar-card.is-open'
		wait_for '.ar-card.is-open .ar-reply.is-active' '.count == 0'
	fi
}
needs_lane() {
	if [ "$phone" = on ]; then
		if ! t ctl tree '.ar-app' | jq -e '.nodes[0].class | contains("is-lane-needs")' >/dev/null; then
			tap_toggle '.ar-row-lt:not(.ar-row-pt)'
			wait_for '.ar-app' '.nodes[0].class | contains("is-lane-needs")'
		fi
	fi
}
phone_hold() {
	local selector=$1 label=$2 point x y
	if [ "$width" -gt 600 ]; then
		t size 390 "$height" >/dev/null
		sleep 1
	fi
	point=$(t ctl tree "$selector" | jq -er '.nodes[0].rect | "\(.[0] + .[2]/2) \(.[1] + .[3]/2)"')
	read -r x y <<< "$point"
	t ctl touch down 1 "$x" "$y" >/dev/null
	sleep 1
	t ctl touch up 1 "$x" "$y" >/dev/null
	wait_for '.sf-hold-row' "any(.nodes[]; .text | startswith(\"$label\"))"
	point=$(t ctl tree '.sf-hold-row' | jq -er --arg label "$label" '[.nodes[] | select(.text | startswith($label))][0].rect | "\(.[0] + .[2]/2) \(.[1] + .[3]/2)"')
	read -r x y <<< "$point"
	tap_at "$x" "$y"
	if [ "$width" -gt 600 ]; then
		t size "$width" "$height" >/dev/null
	fi
}
settings() {
	if [ "$phone" = off ]; then
		t key , >/dev/null
	else
		phone_hold '.ar-row-pt' Settings
	fi
	wait_for "[data-role='ar.settings']" '.count > 0'
}
dump() {
	local screen=$tag-$1
	# Cross the window's 1 s poll, block tick, and carousel/sheet transitions.
	sleep 1.8
	# A queued "New" label changes title width, not just its own animated node.
	wait_for '.ar-ld-new, .ar-ld-ban, .ar-ld-fx, .ar-ld-host' '.count == 0' 160
	t ctl move 1 1 >/dev/null
	t ctl tree '.ar-app, .ar-app *, .sf-layer, .sf-layer *' > "$scratch/tree.json"
	python3 "$helper" dump < "$scratch/tree.json" > "$scratch/current.txt"
	mv "$scratch/current.txt" "$out/$screen.txt"
	# tree can lead shot by one rendered frame.
	sleep 0.2
	t shot "$out/$screen.png" >/dev/null
	printf '%s: %s nodes\n' "$screen" "$(wc -l < "$out/$screen.txt" | tr -d ' ')"
	screens=$((screens + 1))
}

sandbox_started=1
t start >/dev/null
# Advance animations and focus between observations even when the Mac is locked.
t pump start >/dev/null
t ctl appearance dark >/dev/null
# Let Tern's transient update notification expire before the first PNG.
sleep 12
# Dismiss startup sheets before any roster click.
t key escape >/dev/null
t key escape >/dev/null
# Each layout has its own first-run tour (lib/tour.luau): the escapes end the
# Mac's; the phone's row takes no roster keys, so Skip tour ends the phone's.
# Then the startup size again, rendered, so the roster's remembered Mac size
# is not the 720 px the Mac client clamps to.
read -r start_w start_h < <(t ctl state | jq -r '.viewport | map(round) | @tsv')
t ctl phone on >/dev/null
t size 390 844 >/dev/null
sleep 2
if t ctl tree '.ar-tour-top .ar-btn' | jq -e '.count > 0' >/dev/null; then t click '.ar-tour-top .ar-btn' >/dev/null; fi
wait_for '.ar-tour-card' '.count == 0'
t ctl phone off >/dev/null
t size "$start_w" "$start_h" >/dev/null
sleep 2

for size in '874 402 on' '390 844 on' '390 460 on' '1280 860 off' '760 900 off'; do
	read -r width height phone <<< "$size"
	tag=${width}x${height}
	# Reset through the Mac client so Escape reaches the previous form's editor.
	t ctl phone off >/dev/null
	t key escape >/dev/null
	t key escape >/dev/null
	t ctl plugins run plugin.simul.fixture-actions >/dev/null
	t ctl phone "$phone" >/dev/null
	t size "$width" "$height" >/dev/null
	# Cross the fixture poll; dump waits for the complete arrival queue.
	sleep 2
	wait_for '.ar-app' '.count == 1'
	needs_lane
	if ! t ctl tree '.ar-card.is-needs.is-open .ar-reply' | jq -e '.count > 0' >/dev/null; then
		tap_title '.ar-card.is-needs:not(.ar-crew):not(.is-dialog)'
	fi
	wait_for '.ar-card.is-needs.is-open .ar-reply' '.count > 0'
	dump needs-open
	t ctl appearance light >/dev/null
	dump needs-open-light
	t ctl appearance dark >/dev/null

	t click '.ar-card.is-open .ar-reply .sf-editor'
	t type 'layout proof' >/dev/null
	wait_for '.ar-card.is-open .ar-reply' 'any(.nodes[]; .text == "layout proof")'
	wait_for '.ar-card.is-open .ar-reply-clear' '.count == 1'
	dump needs-reply
	t click '.ar-card.is-open .ar-reply-clear'
	wait_for '.ar-card.is-open .ar-reply-clear' '.count == 0'
	leave_reply

	# The phone's row has no keys-sheet control and ignores roster key presses.
	if [ "$phone" = on ]; then t ctl phone off >/dev/null; fi
	t key '?' >/dev/null
	if [ "$phone" = on ]; then
		t ctl phone on >/dev/null
		# The Mac client can clamp the window to its 720 px minimum width.
		t size "$width" "$height" >/dev/null
	fi
	wait_for ':is(.ar-sheet.is-keys, .ar-sheet-layer.is-keys)' '.count == 1'
	dump keys
	# Keys has no Close (its Mac foot holds only Show the tour): tap outside.
	tap_outside ':is(.ar-sheet.is-keys, .ar-sheet-layer.is-keys) .sf-ov-dim'
	wait_for ':is(.ar-sheet.is-keys, .ar-sheet-layer.is-keys)' '.count == 0'

	if [ "$phone" = on ]; then
		tap_toggle '.ar-row-lt:not(.ar-row-pt)'
		wait_for '.ar-app' '.nodes[0].class | contains("is-lane-working")'
	fi
	# The phone's lane toggle opens its remembered card itself.
	wait_for '.ar-card.is-working' '.count > 0'
	if ! t ctl tree '.ar-card.is-working.is-open' | jq -e '.count > 0' >/dev/null; then
		tap_title '.ar-card.is-working:not(.ar-crew)'
	fi
	wait_for '.ar-card.is-working.is-open' '.count > 0'
	dump working-open

	if [ "$phone" = on ]; then tap_toggle '.ar-row-pt'; else t key 2 >/dev/null; fi
	wait_for '.ar-app' '.nodes[0].class | contains("is-view-projects")'
	dump projects
	# A tap on a project's name opens its page (no settings button since 0.208).
	wait_for '.ar-pname' 'any(.nodes[]; .text == "ledger-app")'
	point=$(t ctl tree '.ar-pname' | jq -er '[.nodes[] | select(.text == "ledger-app")][0].rect | "\(.[0] + .[2] / 2 | floor) \(.[1] + .[3] / 2 | floor)"')
	# shellcheck disable=SC2086 # two coordinates
	tap_at $point
	wait_for '.ar-pg-name' 'any(.nodes[]; .text == "ledger-app")'
	wait_for '.ar-pg-big' '.count == 1'
	dump project-page
	t click '.ar-pg-back[title="Back to the projects"]'
	wait_for '.ar-pg' '.count == 0'
	# In Projects the lane toggle goes back to the agents (the projects toggle switches the pivot).
	if [ "$phone" = on ]; then tap_toggle '.ar-row-lt:not(.ar-row-pt)'; else t key 1 >/dev/null; fi
	wait_for '.ar-app' '.nodes[0].class | contains("is-view-agents")'
	# Keep the sheet's backdrop clear of the working prompt's now/1m boundary.
	if t ctl tree '.ar-card.is-working.is-open' | jq -e '.count > 0' >/dev/null; then
		tap_title '.ar-card.is-working.is-open'
		wait_for '.ar-card.is-working.is-open' '.count == 0'
	fi
	settings
	dump settings
	t ctl appearance light >/dev/null
	dump settings-light
	t ctl appearance dark >/dev/null
	tap_outside '.ar-sheet-layer .sf-ov-dim'
	wait_for "[data-role='ar.settings']" '.count == 0'

	if [ "$phone" = on ]; then tap_toggle '.ar-row-new'; else t key n >/dev/null; fi
	wait_for '.ar-naf-panel.is-open' '.count == 1'
	dump new-agent
	if [ "$phone" = on ]; then tap_toggle '.ar-row.is-open > .ar-row-btn'; else t key escape >/dev/null; fi
	wait_for '.ar-naf-panel.is-open' '.count == 0'

	t ctl plugins run plugin.simul.fixture-baseline >/dev/null
	sleep 2
	needs_lane
	# The head leads with the lead's project tile, then the lead's title (crew-head design, 2026-12-12).
	wait_for '.ar-crew .ar-crew-title-t' 'any(.nodes[]; .text == "LEAD: Ship the release")'
	if ! t ctl tree '.ar-crew.is-open' | jq -e '.count > 0' >/dev/null; then
		tap_toggle '.ar-crew .ar-crew-head'
	fi
	wait_for '.ar-crew.is-open' '.count == 1'
	dump crew-open

	if [ "$phone" = on ]; then
		phone_hold '.ar-row-lt:not(.ar-row-pt)' Idle
		wait_for '.ar-app' '.nodes[0].class | contains("is-lane-idle")'
	fi
	if ! t ctl tree '.ar-card.is-idle.is-open' | jq -e '.count > 0' >/dev/null; then
		tap_title '.ar-card.is-idle'
	fi
	wait_for '.ar-card.is-idle.is-open' '.count == 1'
	dump idle-open
	needs_lane
	if ! t ctl tree '.ar-card.is-needs.is-dialog.is-open:not(.ar-crew)' | jq -e '.count > 0' >/dev/null; then
		tap_needs_pip 'SHIP: Publish the release'
	fi
	wait_for '.ar-card.is-needs.is-dialog.is-open:not(.ar-crew) [data-role="omp.ask.card"] .ar-dw-other .sf-editor' '.count == 1'
	dump dialog-options
	# Open outside the narrow lane's clip, then capture at the requested size.
	t size 1280 860 >/dev/null
	sleep 1
	t click '.ar-card.is-open.is-dialog [data-role="omp.ask.card"] .ar-dw-other .sf-editor'
	wait_for '.ar-card.is-open.is-dialog [data-role="omp.ask.card"] .ar-ask-field.is-f1.is-open' '.count == 1'
	t size "$width" "$height" >/dev/null
	dump dialog-own-answer
done
t stop >/dev/null
sandbox_started=0
printf 'Recorded %s screens in %ss: %s\n' "$screens" "$((SECONDS - started))" "$out"
[ "$screens" -eq 70 ] || fail "recorded $screens of 70 screens"
