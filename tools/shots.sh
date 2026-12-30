#!/bin/bash
# Capture Simul documentation images from a synthetic fixture in a disposable sandbox.
# With no argument, capture projects, roster layouts, dialogs, the composer and replies.
# Select asks, dialog, rail, active, idle, cold, crews, new-agent, settings, stream,
# native, widget, case, code, layers, tour or spheres to capture that group.
# `readme` captures the README's raw images, not the docs'.
# The settings checks keep their images in a temporary directory.
# `tools/shots.sh --help` lists the modes and where each writes. The argument is
# read first: an unknown mode, an empty one or a second argument is an error that
# stops no sandbox, starts none and writes nothing.
set -euo pipefail
usage() {
	cat <<'USAGE'
usage: tools/shots.sh [MODE]
Captures the roster from the synthetic fixture in a disposable sandbox of this
checkout and writes PNGs under docs/assets/screenshots/, overwriting the ones
there. With no MODE it captures the full set the docs use. Modes:
  asks       ask-*.png
  dialog     dialog-*.png, phone-dialog-options.png
  rail       rail-signal-wide-*.png
  active     Other lanes choices and the phone overview in the temporary checks folder
  idle       idle-*.png
  cold       cold-drawer-wide-dark.png, compact-info-wide-dark.png
  crews      crew-both-*.png
  new-agent  new-agent-*.png, phone-new-agent-project.png
  settings   settings-*.png (the checks' images go to ${TMPDIR:-/tmp}/simul-checks)
  stream     stream-wide-*.png
  native     split-beside-shell.png, page-*.png
  widget     widget.png
  rewind     conversation.png, reply-rewind-page.png, phone-rewind-page.png
  case       settings-alerts-wide-*.png, phone-needs.png
  code       code-wide-*.png
  layers     projects-layers-wide-*.png, projects-layer-sheet-wide-dark.png,
             phone-projects-layers.png, phone-layer-sheet.png
  tour       tour-lanes-wide-dark.png, tour-card-wide-light.png (the
             first-run tour, which every other mode skips)
  spheres    spheres-picks-wide-*.png, phone-spheres-picks.png
             Set SIMUL_SPHERES_SHOTS=DIR for the full review set instead.
             With that directory set, SIMUL_SPHERES_SIZE can select
             wide-dark, wide-light, narrow, phone or phone-side.
  moves      Move folder flow at five sizes (SIMUL_MOVE_SHOTS or /tmp/simul-move-shots)
  readme     the README's raw captures of the showcase scenario, opaque, in
             ${SIMUL_README_RAW:-${TMPDIR:-/tmp}/simul-readme-raw}: desk,
             projects, focus and phone-*.png (needs ImageMagick)
  -h, --help this text; nothing is started
USAGE
}
# No argument is the full capture. An argument must name a mode: an empty one is
# not the full capture, it is refused.
if [ $# -gt 0 ]; then
	case $1 in
	-h | --help)
		usage
		exit 0
		;;
	asks | dialog | rail | active | idle | cold | crews | new-agent | settings | stream | native | widget | rewind | case | code | layers | tour | spheres | moves | readme) ;;
	*)
		echo "shots.sh: unknown mode '$1'" >&2
		usage >&2
		exit 2
		;;
	esac
fi
if [ $# -gt 1 ]; then
	echo "shots.sh: at most one mode" >&2
	usage >&2
	exit 2
fi
here=$(cd "$(dirname "$0")/.." && pwd)
SB=$HOME/@dev/tern-plugins/tools/tern-sandbox
# Each step drives its own window, even across concurrent worktrees.
NAME=shots-$(basename "$here")${1:+-$1}
MODE=${1:-}
OUT=$here/docs/assets/screenshots
export SIMUL_FIXTURE=1
# A click (`click`, `ctl click`) is tried again for up to 3 s: after a view or
# lane switch the target is drawn a tick later, and a click with nothing to
# land on fails (a failed click clicked nothing, so a retry is safe).
t() {
	if [ "$1" = click ] || { [ "$1" = ctl ] && [ "${2:-}" = click ]; }; then
		local tries=0
		until "$SB" --plugin "$here" "$NAME" "$@" >/dev/null 2>&1; do
			tries=$((tries + 1))
			if [ "$tries" -ge 10 ]; then
				"$SB" --plugin "$here" "$NAME" "$@"
				return
			fi
			sleep 0.3
		done
		return 0
	fi
	if [ "$1" = theme ]; then
		local w h
		"$SB" --plugin "$here" "$NAME" "$@" || return
		# A background window can defer an appearance change until it paints.
		for _ in 1 2 3; do
			if t ctl state | jq -e --arg theme "$2" '.theme == $theme' >/dev/null; then
				return 0
			fi
			read -r w h < <(t ctl state | jq -r '.viewport | map(round) | @tsv') || return
			t ctl shot shots-theme >/dev/null || return
			t size "$((w - 80))" "$h" || return
			sleep 0.5
			t size "$w" "$h" || return
			sleep 0.5
		done
		t ctl state | jq -e --arg theme "$2" '.theme == $theme' >/dev/null || {
			echo "shots.sh: the window did not switch to $2" >&2
			return 1
		}
		return 0
	fi
	if [ "$1" = shot ]; then
		# A covered sandbox can return the previous pixels even when its
		# tree is current. A real resize forces a paint without taking focus.
		local w h
		read -r w h < <(t ctl state | jq -r '.viewport | map(round) | @tsv')
		t size "$((w + 1))" "$h"
		sleep 0.15
		t size "$w" "$h"
		sleep 0.25
	fi
	"$SB" --plugin "$here" "$NAME" "$@"
}
skip_tour() {
	if t ctl tree '.ar-tour-top .ar-btn' | jq -e '.count > 0' >/dev/null; then t click '.ar-tour-top .ar-btn'; fi
}
# A background window can open the roster without laying it out. Force a
# paint, then verify the roster before continuing after a start failure.
paint_roster() (
	local dir w h
	read -r w h < <(t ctl state | jq -er 'select(.focused.label | strings | startswith("Simul")) | .viewport | map(round) | @tsv') || exit
	dir=$(mktemp -d "${TMPDIR:-/tmp}/simul-start.XXXXXX") || exit
	trap 'rm -rf "$dir"' EXIT
	"$SB" --plugin "$here" "$NAME" shot "$dir/paint.png" >/dev/null || exit
	t size "$((w - 80))" "$h" || exit
	sleep 0.5
	t size "$w" "$h" || exit
	t ctl tree "[data-surface^='plugin.simul.']" | jq -e 'any(.nodes[]?; (.text // "") != "")' >/dev/null
)
# A fresh Tern can open its permissions sheet over the roster. Give the
# roster the keys again; dismissing the sheet alone does not focus it.
start() {
	"$SB" --plugin "$here" "$@" "$NAME" start || paint_roster
	if t ctl tree '.tn-perm-card' | jq -e '.count > 0' >/dev/null; then t key escape; fi
	# The sphere editor and the live move reached from it need the companion
	# stylesheet. Older checkouts still carry it in Simul.
	if [[ $MODE = spheres || $MODE = moves ]] && [ -f "$here/spheres/plugin.toml" ]; then
		"$(dirname "$(realpath "$SB")")/css-strip" "$here/spheres"
		cli plugin link "$here/spheres" >/dev/null
	fi
	# The first-run tours (lib/tour.luau) cover a fresh roster, the Mac's and
	# then, at phone size, the phone's: Skip tour on both, but for the tour's
	# own shots.
	if [ "$MODE" != tour ]; then
		local w h
		sleep 1
		skip_tour
		read -r w h < <(t ctl state | jq -r '.viewport | map(round) | @tsv')
		t ctl phone on
		t size 390 844
		sleep 1
		skip_tour
		t ctl phone off
		t size "$w" "$h"
	fi
	t click '[title="Agents"]'
}
# Tern's tab bar shows the signed-in account's picture at 198,40 (2x pixels).
# Check for a flat tab bar to its left and a picture with visible detail.
# An empty picture box measures 0.01–0.015; an account picture measures about 0.2.
hide_account_picture() {
	command -v magick >/dev/null || { echo "shots.sh: needs ImageMagick (magick) to hide the account picture" >&2; return 1; }
	local deviation
	deviation=$(magick "$1" -crop 64x64+100+8 -format '%[fx:standard_deviation]' info:) || return
	awk -v sd="$deviation" 'BEGIN { exit !(sd < 0.02) }' || return 0
	deviation=$(magick "$1" -crop 60x60+168+10 -format '%[fx:standard_deviation]' info:) || return
	awk -v sd="$deviation" 'BEGIN { exit !(sd > 0.025) }' || return 0
	magick "$1" \( +clone -crop 64x64+100+8 +repage \) -geometry +166+8 -compose Copy -composite \
		-compose Over -fill 'rgba(128,128,128,0.45)' -draw 'circle 198,40 198,64' "$1"
}
capture() (
	tmp=$(mktemp -d "${TMPDIR:-/tmp}/simul-capture.XXXXXX") || exit
	trap 'rm -rf "$tmp"' EXIT
	trap 'exit 130' INT TERM
	# The temporary file keeps the final name, so a driver can tell the shots apart.
	frame=$tmp/${1##*/}.png
	if [ "${2:-}" = no-resize ]; then
		"$SB" --plugin "$here" "$NAME" shot "$frame" >/dev/null || exit
	else
		t shot "$frame" >/dev/null || exit
	fi
	hide_account_picture "$frame" || exit
	mv "$frame" "$OUT/$1.png" || exit
	printf '%s\n' "$OUT/$1.png"
)
# Shared actions cross the window poll (1 s) and the block's 250 ms tick.
shot() { sleep 3; capture "$1"; }
check_shot() { (OUT="${TMPDIR:-/tmp}/simul-checks"; mkdir -p "$OUT"; shot "$1"); }
scenario() { t ctl plugins run "plugin.simul.fixture-$1"; sleep 1.5; }
# Open a card by a word in its rail pip's title.
open_title() {
	local rect x y
	# A card already open has no tap: open the lane's first first (a closed
	# sheet leaves the open card's scroll off, and a tap places it again). With
	# no card open the needs lane has no rail yet: `j` opens one. Only its pips
	# count: the idle lane's rail always shows (0.79.0).
	if [ "$(t ctl tree '.ar-lane.is-needs .ar-rail-pip' | jq '.count')" = 0 ]; then
		t key j
		sleep 2
	fi
	rect=$(t ctl tree '.ar-lane.is-needs .ar-rail-pip' | jq -c '.nodes[0].rect')
	x=$(jq -n "$rect | .[0] + .[2] / 2")
	y=$(jq -n "$rect | .[1] + .[3] / 2")
	t ctl click "$x" "$y" >/dev/null
	sleep 2
	rect=$(t ctl tree '.ar-lane.is-needs .ar-rail-pip' | jq -c "[.nodes[] | select((.title // \"\") | test(\"$1\"))][0].rect")
	x=$(jq -n "$rect | .[0] + .[2] / 2")
	y=$(jq -n "$rect | .[1] + .[3] / 2")
	t ctl click "$x" "$y" >/dev/null
	sleep 2.2
}
# A tap 8 px into the title of the first card that matches CARD. In the phone
# client (Tern 0.9.58) a tap on a header's centre opens Tern's pane menu
# (Paste, Split, Move, …); the card's tile, left of the title, is an image.
tap_title() {
	local x y
	read -r x y < <(t ctl tree "$1 .ar-card-title" | jq -er '.nodes[0].rect | "\(.[0] + 8 | floor) \(.[1] + .[3] / 2 | floor)"')
	t ctl click "$x" "$y" >/dev/null
}
# The one row's lane toggle (lib/v_row.luau) to needs or working: a tap goes
# needs ⇄ working, and from idle to needs.
lane() {
	local i
	for i in 1 2 3; do
		if t ctl tree '.ar-app' | jq -e ".nodes[0].class | test(\"is-lane-$1\")" >/dev/null; then
			return 0
		fi
		t click '.ar-row-lane'
		sleep 0.8
	done
}
# A touch and hold on SELECTOR in the phone client (Tern 0.9.14
# `actions.hold`: only the phone client opens a hold sheet), so the shell goes
# on; `tap_at X Y` is a tap there.
hold_at() {
	local rect x y
	t ctl phone on
	sleep 1.5
	rect=$(t ctl tree "$1" | jq -c '.nodes[0].rect')
	x=$(jq -n "$rect | .[0] + .[2] / 2 | floor")
	y=$(jq -n "$rect | .[1] + .[3] / 2 | floor")
	t ctl touch down 1 "$x" "$y" >/dev/null
	sleep 1
	t ctl touch up 1 "$x" "$y" >/dev/null
	sleep 0.8
}
tap_at() {
	t ctl touch down 1 "$1" "$2" >/dev/null
	sleep 0.08
	t ctl touch up 1 "$1" "$2" >/dev/null
	sleep 1
}
# `hold_shot SELECTOR NAME` shoots SELECTOR's hold sheet (in the phone shell),
# then a tap on its scrim closes it and the shell goes off again.
hold_shot() {
	hold_at "$1"
	shot "$2"
	tap_at 200 120
	t ctl phone off
	sleep 1.5
}
# A choice setting (its button in the settings sheet, by label) set from the
# sheet at wide; `$2` is the key of the tab that holds it (3, Display, by
# default: the palette and other lanes). A tap in the phone shell can
# leave the reply field focused, where `,` would be typed: Esc first. Esc
# closes the sheet and the open card with it.
set_choice() {
	local rect x y
	t key escape
	sleep 0.5
	t key ,
	sleep 1
	t key "${2:-3}"
	sleep 0.5
	t ctl move 1100 500 >/dev/null
	t ctl wheel 0 2000 >/dev/null
	sleep 0.8
	rect=$(t ctl tree '.ar-choice' | jq -c "[.nodes[] | select(.text == \"$1\")][0].rect")
	x=$(jq -n "$rect | .[0] + .[2] / 2")
	y=$(jq -n "$rect | .[1] + .[3] / 2")
	t ctl click "$x" "$y" >/dev/null
	sleep 1.5
	t key escape
	sleep 1
}
# Direct CLI calls use only the disposable instance's daemon.
cli() {
	local base=/tmp/tern-sandbox/simul/$NAME
	env -i HOME="$HOME" USER="$USER" LOGNAME="${LOGNAME:-$USER}" SHELL="${SHELL:-/bin/sh}" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
		TERN_CONFIG_DIR="$base/config" TERN_DAEMON_SOCKET="$base/config/daemon.sock" STENCIL_LOG_DIR="$base/logs" "$HOME/.local/bin/tern" "$@"
}
# Capture omp 19 forms: the open card shows both choice groups at once.
# Answers change only the fixture, and a scenario switch forgets them.
dialog_wide() {
	scenario busy6
	t key 1
	t key escape
	open_title 'SHIP: Choose the release channel'
	# Tern 0.9.58 wraps a list's items in one more node: no child combinator.
	local checks='.ar-card.is-open [data-role="omp.ask.card"] [data-role="omp.ask.options"] [data-role="omp.ask.check"]'
	t click "$checks:nth-child(1)"
	t click "$checks:nth-child(3)"
	shot dialog-checks
	# The baseline's SHIP opens Other's editor on the card.
	scenario baseline
	t key 1
	t key escape
	open_title 'SHIP: Publish the release'
	t click '.ar-card.is-open [data-role="omp.ask.card"] .ar-dw-other .sf-editor'
	sleep 1.5
	t type 'after the release notes are merged'
	shot dialog-own
	# The draft goes, so no later shot shows it.
	t key cmd+a
	t key backspace
	t key escape
	# The card's Note button opens an editor for the first option.
	scenario baseline
	t key 1
	t key escape
	open_title 'SHIP: Publish the release'
	t click '.ar-card.is-open [data-role="omp.ask.card"] .ar-dw-tapped .sf-editor'
	sleep 2.5
	t type 'tag after the notes are merged'
	t key cmd+enter
	shot dialog-note
	t key escape
}
# Scroll the phone dialog to its options.
dialog_phone() {
	scenario busy6
	t key escape
	sleep 0.5
	open_title 'SHIP: Choose the release channel'
	sleep 1.5 # Wait for the drawer before scrolling.
	t ctl move 190 520
	t ctl wheel 0 600
	# The pointer leaves the card, so no option shows its hover.
	t ctl move 380 830
	t ctl tree '.ar-card.is-open [data-role="omp.ask.card"]' | jq -e '.count == 1' >/dev/null
	shot phone-dialog-options
}
# Cancel, Note and Submit fit on one row on the phone, with room for wider
# labels. Other's transparent field must stop before the buttons.
check_buttons() {
	local row buttons other
	row=$(t ctl tree '.ar-card.is-open [data-role="omp.ask.card"] > [data-role="omp.actions"]')
	buttons=$(t ctl tree '.ar-card.is-open [data-role="omp.ask.card"] > [data-role="omp.actions"] > :not(.sf-spacer)' | jq -c '[.nodes[].rect]')
	other=$(t ctl tree ".ar-card.is-open .ar-dw-other .sf-editor" | jq -c '[.nodes[].rect]')
	if ! jq -en --argjson row "$row" --argjson r "$buttons" --argjson o "$other" '
		$row.count == 1 and ($r | length) == 3 and ($o | length) > 0
		and ([$r[] | .[1]] | unique | length) == 1
		and ([range(1; $r | length) as $i | $r[$i][0] >= $r[$i - 1][0] + $r[$i - 1][2]] | all)
		and ($r[0][0] - $row.nodes[0].rect[0] >= 16)
		and ([$o[] | .[1] + .[3] <= $r[0][1]] | all)' >/dev/null; then
		echo "check_buttons: failed; buttons $buttons; Other's field $other" >&2
		exit 1
	fi
	echo "check_buttons: ok"
}
fixture_lock=
fixture_dir=
cleanup_fixture() {
	if [ -n "$fixture_dir" ]; then rm -rf "$fixture_dir"; fi
	if [ -n "$fixture_lock" ]; then
		rm -f "$fixture_lock/pid-$$"
		rmdir "$fixture_lock"
	fi
}
acquire_fixture_lock() {
	local lock="/tmp/simul-fixture-$MODE.lock" owner pid pending=0
	while ! mkdir "$lock" 2>/dev/null; do
		owner=
		for owner in "$lock"/pid-*; do break; done
		pid=${owner##*/pid-}
		if [[ ! "$pid" =~ ^[1-9][0-9]*$ ]]; then
			# The owner may still be writing its PID or removing the lock.
			if [ "$pending" -eq 1 ]; then
				printf 'shots.sh: cannot find the PID for %s\n' "$lock" >&2
				exit 1
			fi
			pending=1
			sleep 0.1
			continue
		fi
		if kill -0 "$pid" 2>/dev/null; then
			printf 'shots.sh: another %s capture is running (PID %s)\n' "$MODE" "$pid" >&2
			exit 1
		fi
		# Only the contender that removes this PID can remove the directory.
		if rm "$owner" 2>/dev/null; then
			rmdir "$lock"
		elif [ -e "$owner" ]; then
			printf 'shots.sh: cannot remove the lock for %s capture (PID %s)\n' "$MODE" "$pid" >&2
			exit 1
		fi
	done
	fixture_lock=$lock
	printf '%s\n' "$$" >"$lock/pid-$$"
}
prepare_fixture_files() {
	fixture_dir=$(mktemp -d "/tmp/simul-fixture-$MODE.XXXXXX")
	cp -R "$here/prototype/files" "$fixture_dir/files"
	export SIMUL_FIXTURE_ROOT="$fixture_dir/files"
}
trap 'exit 130' INT TERM
case "$MODE" in
	code|native)
		trap cleanup_fixture EXIT
		acquire_fixture_lock
		prepare_fixture_files
		;;
esac
mkdir -p "$OUT"
trap 't stop >/dev/null 2>&1 || true; cleanup_fixture' EXIT
t stop >/dev/null 2>&1 || true
# Capture marked asks, options and the ask tray.
ask_shots() {
	t size 1280 860
	scenario palette
	open_title MAILROOM
	# Yes on the decision (ask 2 of 2) moves the pop-out to the question
	# (1 of 2); the steps are quiet marks. The tap goes on the badge: the
	# decision's mark wraps, and the middle of its box is no mark.
	t click '.ar-card.is-open .ar-mk.is-decide .ar-mk-n'
	t click '.ar-mk-pick[title$=": yes"]'
	shot ask-marks
	scenario askshape
	open_title TOASTS
	t click '.ar-card.is-open .ar-mk'
	shot ask-options
	# Two asks, a step and a wait: the ask button counts the asks.
	open_title LEDGER
	t click '.ar-card.is-open .ar-qa-asks'
	shot ask-bubble
}
if [ "${1:-}" = code ]; then
	start
	scenario code
	open_title LEDGER
	t click '.ar-card.is-open .code-run'
	# Output rows are terminal pixels. Only the exit state is in the tree.
	for _ in {1..10}; do
		result=$(t ctl tree '.ar-card.is-open .code-out-state')
		if jq -e '.nodes[0].text == "Done"' <<<"$result" >/dev/null; then break; fi
		sleep 0.2
	done
	jq -e '.nodes[0].text == "Done"' <<<"$result" >/dev/null || { echo "$result" >&2; exit 1; }
	# Tern offers Run on the Mac and Linux only: no phone shots, since the
	# phone shell would show a Run that the phone never has.
	for spec in wide-dark:dark wide-light:light; do
		IFS=: read -r label theme <<<"$spec"
		t size 1280 860
		t theme "$theme"
		shot "code-$label"
	done
	t log
	exit
fi
# `tools/shots.sh asks`: the ask shots alone.
if [ "${1:-}" = asks ]; then
	start
	t theme dark
	ask_shots
	t log
	exit
fi
# Capture dialogs and asks, and check the action buttons on the phone.
if [ "${1:-}" = dialog ]; then
	start
	t size 1728 1050
	t theme dark
	dialog_wide
	scenario askdrawer
	t key 1
	t key escape
	open_title EXPORT
	shot dialog-drawer
	# omp 19.4's swipe deck: the card on top and its buttons.
	scenario deck
	t key escape
	open_title TRIAGE
	rect=$(t ctl tree '.ar-card.is-open' | jq -c '.nodes[0].rect')
	t ctl move "$(jq -n "$rect | .[0] + .[2] / 2")" "$(jq -n "$rect | .[1] + .[3] / 2")" >/dev/null
	t ctl wheel 0 300 >/dev/null
	shot dialog-deck
	t size 390 844
	dialog_phone
	scenario askdrawer
	t key escape
	t ctl phone on
	open_title GALLERY
	check_buttons
	t ctl phone off
	ask_shots
	t log
	exit
fi
if [ "${1:-}" = rail ]; then
	start
	t size 1280 860
	t theme dark
	scenario palette
	set_choice Signal
	for theme in dark light; do
		t theme "$theme"
		sleep 2
		open_title MAILROOM
		shot "rail-signal-wide-$theme"
	done
	t log
	exit
fi
# Compare desktop lanes and the phone overview on the same roster.
if [ "${1:-}" = active ]; then
	start
	t size 1280 860
	t theme dark
	scenario baseline
	t key escape
	t click '.ar-lane.is-needs .ar-crew-head'
	check_shot active-normal-wide-dark
	for mode in Dim Compact; do
		set_choice "$mode"
		t click '.ar-lane.is-needs .ar-crew-head'
		check_shot "active-$mode-wide-dark"
	done
	t key ,
	sleep 1
	t key 3
	check_shot settings-other-lanes
	t key escape
	t ctl phone on
	t size 390 844
	t ctl home-indicator 34
	scenario busy6
	t key escape
	tap_title '.ar-lane.is-needs .ar-card'
	sleep 1
	tap_title '.ar-lane.is-needs .ar-card.is-open'
	check_shot phone-overview
	t log
	exit
fi
if [ "${1:-}" = idle ]; then
	start
	t size 1280 860
	t theme dark
	scenario idle-compact
	t key 1
	open_title "Split the importer"
	shot idle-compact-wide-dark
	t theme light
	scenario idle-compact
	t key 1
	open_title "Speed up the catalog"
	shot idle-compacted-wide-light
	t theme dark
	t key ,
	sleep 1
	# Replies: idle compaction sits under its Cold cache group.
	t key 2
	sleep 0.5
	t ctl move 1100 500 >/dev/null
	t ctl wheel 0 300 >/dev/null
	sleep 0.8
	shot idle-settings
	t key escape
	t log
	exit
fi
if [ "${1:-}" = cold ]; then
	start
	t size 1280 860
	t theme dark
	scenario cold-rule
	t key 1
	open_title "Speed up the catalog"
	t click '.ar-cold-hit.is-ctx'
	sleep 1
	t click '.cxp-info'
	sleep 1.5
	t click '.cpx-more'
	shot cold-drawer-wide-dark
	# The ⓘ's panel on a cold card that omp compacts itself before a send.
	t key escape
	sleep 0.5
	open_title "Close the quarter"
	t click '.ar-cold-hit.is-ctx'
	sleep 1
	t click '.cxp-info'
	sleep 1.5
	t click '.ar-cold-head .ar-info-b'
	shot compact-info-wide-dark
	t log
	exit
fi
if [ "${1:-}" = crews ]; then
	start
	for spec in wide-dark:1280:860:dark wide-light:1280:860:light phone:390:844:dark side:874:402:dark; do
		IFS=: read -r label width height theme <<<"$spec"
		t ctl phone off
		t size 1280 860
		t theme "$theme"
		scenario crew-both
		t key 1
		# At landscape height the open header can sit under Tern's pane
		# handle. Select the crew at wide size before framing each shot.
		t key escape
		if [ "$label" = wide-dark ]; then
			t click '.ar-crew .ar-crew-head'
			sleep 0.5
			t key escape
			shot crew-both-wide-dark-closed
			test "$(t ctl tree '.is-cursor' | jq '.count')" = 1
		fi
		t click '.ar-crew:not(.is-open) .ar-crew-head'
		if [ "$label" = phone ] || [ "$label" = side ]; then t ctl phone on; fi
		t size "$width" "$height"
		shot "crew-both-$label-open"
		test "$(t ctl tree '.is-cursor' | jq '.count')" = 1
	done
	t log
	exit
fi
if [ "${1:-}" = new-agent ]; then
	start
	scenario baseline
	for spec in wide:1280:860 phone:390:844; do
		IFS=: read -r label width height <<<"$spec"
		t ctl phone off
		t key escape
		t key escape
		t key 1
		if [ "$label" = phone ]; then t ctl phone on; fi
		t size "$width" "$height"
		t theme dark
		# ＋ in the one row is the form's search field (0.85.0): on a narrow
		# screen its tap raises the keyboard in the row; on a wide one the form
		# opens with its own search (0.93.0: the launcher bar went).
		t click '.ar-row-new'
		if [ "$label" = wide ]; then
			# A message typed into the search names the release project as a
			# word: it is picked, and ⏎ takes the text along (0.223.0).
			t type 'Tidy the release notes'
			t key enter
		else
			t click '.ar-naf-card'
		fi
		if [ "$label" = wide ]; then
			t key ctrl+alt+w ctrl+p shift+tab shift+tab
			shot new-agent-message
		fi
		# Select a new project and enter its name.
		t click '.ar-naf-lead'
		t click '.ar-naf-pill'
		t type 'Demo App'
		t key enter
		case "$label" in
			wide) shot new-agent-project ;;
			phone) shot phone-new-agent-project ;;
		esac
	done
	t log
	exit
fi
if [ "${1:-}" = settings ]; then
	start
	scenario baseline
	t theme dark
	t size 1280 860
	t key ,
	t key 1
	shot settings-alerts-wide-dark
	t theme light
	shot settings-alerts-wide-light
	t theme dark
	t key 1
	sleep 0.5
	t click '.ar-set .sf-switch'
	check_shot settings-switch-changed
	t key escape
	t key ,
	sleep 0.5
	check_shot settings-switch-reopened
	t key backspace
	t click '.ar-pref-tab:nth-child(2)'
	# Replies' settings rows come first: four downs reach the first action.
	for _ in 1 2 3 4; do t key down; done
	t click '.ar-qa-set .ar-qa-f.is-label .sf-editor'
	# The first tap opens the editor; wait for its field to take focus.
	t click '.ar-qa-set .ar-qa-f.is-label .sf-editor.focused'
	t key cmd+a backspace
	t type 'fixture reply'
	t key tab
	t key cmd+a backspace
	t type 'fixture prompt'
	t key enter
	check_shot settings-reply-saved
	t key tab
	check_shot settings-tab-next
	t key shift+tab
	t click '.ar-qa-set .ar-qa-f.is-label .sf-editor'
	# Esc in a field closes the sheet (an untouched field keeps no draft).
	t key escape
	t key ,
	sleep 0.5
	# The Return key: Replies' first row, over the Classifier group.
	t key 2
	t click '.ar-set.is-cur .ar-set-sw:nth-child(2) .ar-choice'
	check_shot settings-return-choice
	t key backspace
	t key escape
	check_shot settings-escape-closed
	t key ,
	sleep 0.5
	t click '.ar-sheet-layer .sf-ov-dim'
	check_shot settings-scrim-closed
	t key ,
	t theme light
	sleep 0.5 # Wait for the sheet.
	# The classifier model row's list (0.126.0, lib/model_pick.luau), Replies'
	# first row: a tap on its field, then a filter over the fixture's roles
	# and models.
	t key 2
	sleep 0.8
	t click '.ar-mp-f .sf-editor'
	t type 'sonnet'
	shot settings-classifier-model
	t log
	exit
fi
# Show the open PILOT stream with its fold, call and agents.
if [ "${1:-}" = stream ]; then
	start
	t size 1280 860
	t theme dark
	scenario baseline
	t key 1
	t key l
	t click '.ar-s-fold'
	t click '.ar-s-fold-in .ar-s-call'
	t click '.ar-s-seg[title="Subagents & jobs"]'
	shot stream-wide-dark
	t theme light
	shot stream-wide-light
	t log
	exit
fi
if [ "${1:-}" = native ]; then
	start
	# Customize the project page, then show its omp section on the phone.
	t size 1280 860
	t theme dark
	scenario baseline
	t key 2
	t click '.ar-pbox .ar-pname'
	t click '.ar-pg-title-field .sf-editor'
	t type 'Release desk'
	t click '.ar-pg-kind[title="Icon"]'
	t click '.ar-pg-symbol[title="Star"]'
	shot page-display-name
	t key escape
	t ctl phone on
	t size 390 844
	sleep 0.5
	t ctl move 180 510
	t ctl wheel 0 2200
	shot page-phone-omp
	t ctl phone off
	# A split can fail when Tern keeps the block alone in its tab. Try it
	# after the page shots. Use a fixture prompt instead of a real shell setup.
	t size 1728 1050
	t theme dark
	t key 1
	roster=$(t ctl state | jq -er '.focused.id')
	pane=$(cli split "$roster" right -- /usr/bin/env -i PATH=/usr/bin:/bin TERM=xterm-256color 'PS1=fixture $ ' /bin/sh -i)
	cli move "$pane" left-of "$roster"
	cli focus "$roster"
	shot split-beside-shell
	cli close "$pane"
	t log
	exit
fi
# The conversation on the working card (lib/v_history.luau), two turns back, and
# the rewind to that turn, wide and on the phone.
rewind_shots() {
	t size 1280 860
	t theme dark
	scenario busy3
	t key escape
	for _ in 1 2 3; do t key h; done
	t key l
	for _ in 1 2; do t key Shift+Alt+ArrowUp; sleep 1; done
	# Keep the scrollbar and its prompt marks visible for this shot.
	local x y
	read -r x y < <(t ctl tree '.ar-card.is-open [data-role=ar-card-text] > .kit-bar' |
		jq -er '.nodes[0].rect | [.[0] + .[2]/2, .[1] + .[3]/2] | @tsv')
	t ctl move "$x" "$y"
	shot conversation
	t ctl move 0 0
	t key w
	sleep 2
	shot reply-rewind-page
	t key escape
	t key escape
	t ctl phone on
	t size 390 844
	sleep 1
	for _ in 1 2; do t key Shift+Alt+ArrowUp; sleep 1; done
	t key w
	sleep 2
	shot phone-rewind-page
	t key escape
	t key escape
	t ctl phone off
	t size 1280 860
	scenario baseline
}
if [ "${1:-}" = rewind ]; then
	start
	rewind_shots
	t log
	exit
fi
if [ "${1:-}" = widget ]; then
	start --widgets '[{"id":"status"},{"id":"simul/queue"},{"id":"simul/queue","style":"text"}]'
	t size 1280 860
	t theme dark
	scenario baseline
	shot widget
	t log
	exit
fi
# Capture the alerts settings and phone roster with the baseline fixture.
if [ "${1:-}" = case ]; then
	start
	scenario baseline
	t theme dark
	t size 1280 860
	t key ,
	t key 1
	shot settings-alerts-wide-dark
	t theme light
	shot settings-alerts-wide-light
	t key escape
	t theme dark
	t size 390 844
	t key 1
	t ctl phone on
	shot phone-needs
	t log
	exit
fi

# The README's raw captures: the showcase scenario over a private spheres file
# and focus file (never the Mac's Focus). Each frame is opaque; the desktop
# ones and phone-side are cut to Simul, without Tern's tab bar, frame and grip.
if [ "$MODE" = readme ]; then
	command -v magick >/dev/null || { echo "shots.sh: readme needs ImageMagick (magick)" >&2; exit 1; }
	OUT=${SIMUL_README_RAW:-${TMPDIR:-/tmp}/simul-readme-raw}
	mkdir -p "$OUT"
	scratch=$(mktemp -d /tmp/simul-readme-shots.XXXXXX)
	scratch=$(cd "$scratch" && pwd -P)
	trap 'if [ "$?" -ne 0 ]; then t log >&2 || true; fi; t stop >/dev/null 2>&1 || true; rm -rf "$scratch"' EXIT
	export SIMUL_FIXTURE_SCENARIO=showcase XDG_CONFIG_HOME=$scratch/config XDG_STATE_HOME=$scratch/state
	export XDG_DATA_HOME=$scratch/data XDG_CACHE_HOME=$scratch/cache SIMUL_FIXTURE_ROOT=$scratch/work
	mkdir -p "$XDG_CONFIG_HOME/simul" "$XDG_STATE_HOME/simul" "$XDG_DATA_HOME" "$XDG_CACHE_HOME"
	for project in ledger-app harbor-ci atlas-docs pixel-forge raven-kit papyrus quill-notes mailroom; do
		mkdir -p "$SIMUL_FIXTURE_ROOT/$project"
	done
	# Folders are absolute: the poll that sorts agents into spheres reads `~`
	# as the person's home.
	jq -n --arg root "$SIMUL_FIXTURE_ROOT" '
		def folders: split(" ") | map({kind: "folder", value: "\($root)/\(.)"});
		{version: 2, owner: "tools", spheres: [
			{name: "work", modes: ["Work"], auto_adds: ("ledger-app harbor-ci atlas-docs pixel-forge" | folders)},
			{name: "open-source", auto_adds: ("raven-kit papyrus" | folders)},
			{name: "home", modes: ["Personal"], auto_adds: ("quill-notes mailroom" | folders)}
		], editors: {simul: {seeded: 1}}}' >"$XDG_CONFIG_HOME/simul/spheres.json"
	# Wait up to 10 s until SELECTOR matches N nodes.
	wait_count() {
		local i
		for ((i = 0; i < 50; i++)); do
			if t ctl tree "$1" | jq -e --argjson n "$2" '.count == $n' >/dev/null; then return 0; fi
			sleep 0.2
		done
		echo "shots.sh: expected $2 of $1" >&2
		return 1
	}
	# Open the needs-you card that SELECTOR names, and check that it is TITLE's.
	open_needs() {
		tap_title "$1"
		sleep 1.5
		t ctl tree '.ar-card.is-open .ar-card-title' | jq -e --arg title "$2" 'any(.nodes[]?; .text == $title)' >/dev/null || {
			echo "shots.sh: \"$2\" did not open" >&2
			return 1
		}
	}
	# A fresh scenario: no open card, and ages and caches count from now.
	showcase() {
		t key escape
		scenario showcase
	}
	# `readme_shot NAME [simul]`: an opaque frame in $OUT; `simul` cuts it to
	# Simul's own surface (the frame is at the display's scale). The working
	# spinner's smallest frame is a lone dot: a frame that caught it is taken
	# again, a few times at most.
	readme_shot() {
		local frame=$scratch/$1.png cut band px view try
		sleep 3
		for try in 1 2 3 4 5 6 7 8; do
			t shot "$frame" >/dev/null
			px=$(magick "$frame" -format '%w' info:)
			view=$(t ctl state | jq -c '.viewport')
			# A band over the first spinner in view, where every frame but
			# the dot has ink.
			band=$(t ctl tree '.sf-spinner' | jq -r --argjson px "$px" --argjson view "$view" '
				($px / $view[0]) as $s
				| [.nodes[]?.rect | select(.[0] >= 0 and .[1] >= 0 and .[0] + .[2] <= $view[0] and .[1] + .[3] <= $view[1])][0]
				| if . == null then empty else
					"\(.[2] * $s | round)x\(.[3] * $s / 4 | round)+\(.[0] * $s | round)+\((.[1] + .[3] * 0.14) * $s | round)" end')
			if [ -z "$band" ] || magick "$frame" -crop "$band" +repage -format '%[fx:standard_deviation]' info: |
				awk '{ exit !($1 > 0.02) }'; then
				break
			fi
			sleep 0.13
		done
		if [ "${2:-}" = simul ]; then
			cut=$(t ctl tree "[data-surface^='plugin.simul.']" | jq -er --argjson px "$px" --argjson view "$view" '
				($px / $view[0]) as $s | [.nodes[].rect] | max_by(.[2] * .[3]) | map(. * $s | round) | "\(.[2])x\(.[3])+\(.[0])+\(.[1])"')
			magick "$frame" -crop "$cut" +repage "$frame"
		fi
		[ "$(magick "$frame" -format '%[opaque]' info:)" = True ] || { echo "shots.sh: $1.png is not opaque" >&2; return 1; }
		mv "$frame" "$OUT/$1.png"
		printf '%s\n' "$OUT/$1.png"
	}
	# Both themes of the window as it stands.
	both_themes() {
		readme_shot "$1-dark" simul
		t theme light
		readme_shot "$1-light" simul
		t theme dark
	}
	start
	# The sandbox window is glass; a web page shows that as washed out.
	t ctl glass 100
	t theme dark
	t size 1490 860
	# Projects lists each agent under its project.
	t key 2
	t click '.ar-vm-eye.is-layers'
	t click '.ar-vm-b[title^="Agents"]'
	for lane in 'needs you' working idle; do t click "[title=\"Show $lane in the row\"]"; done
	t key escape
	t key 1

	showcase
	open_needs '.ar-lane.is-needs .ar-card' 'Move exports to the new schema'
	both_themes desk

	showcase
	t size 1280 820
	t key 2
	wait_count '.ar-pbox .ar-pname' 8
	both_themes projects
	# The same page, following a Focus named Work: a shorter window, which the
	# one sphere fills.
	t size 1280 580
	printf '{"version":2,"mode":"Work","modes":["Work","Personal"],"looks":{"Work":{"symbol":"briefcase.fill","tint":"systemBlueColor"}},"at":%s,"by":"fixture"}\n' \
		"$(date +%s)" >"$XDG_STATE_HOME/simul/focus.json"
	wait_count '.ar-pbox .ar-pname' 4
	both_themes focus
	rm "$XDG_STATE_HOME/simul/focus.json"
	wait_count '.ar-pbox .ar-pname' 8

	# --- The phone shell ---
	t key 1
	showcase
	t ctl phone on
	t size 390 844
	t ctl home-indicator 34
	readme_shot phone-queue
	open_needs '.ar-lane.is-needs .ar-card' 'Move exports to the new schema'
	readme_shot phone-answer
	t theme light
	readme_shot phone-answer-light
	t theme dark
	showcase
	open_needs '.ar-lane.is-needs .ar-card:nth-child(2)' 'Triage the security audit'
	# The question under the card's header, over the deck and its buttons.
	delta=$(jq -n \
		--argjson head "$(t ctl tree '.ar-card.is-open .ar-card-main' | jq -c '.nodes[0].rect')" \
		--argjson ask "$(t ctl tree '.ar-card.is-open [data-role="omp.ask.intro"]' | jq -c '.nodes[0].rect')" \
		'$ask[1] - $head[1] - $head[3] - 8 | round')
	t ctl move 190 520
	t ctl wheel 0 "$delta"
	# The pointer leaves the card, so no button shows its hover.
	t ctl move 380 830
	readme_shot phone-deck
	# A reply with the keyboard up: the window keeps the height above it.
	showcase
	t ctl home-indicator 0
	open_needs '.ar-lane.is-needs .ar-card' 'Move exports to the new schema'
	t click '.ar-card.is-open .ar-reply .sf-editor'
	t size 390 464
	sleep 0.5
	t click '.ar-card.is-open .ar-reply .sf-editor'
	wait_count '.ar-card.is-open .ar-reply .sf-editor.focused' 1
	t ctl commit '"Tonight works. Snapshot the old table first."' | jq -e '.ok' >/dev/null
	readme_shot phone-reply
	t key cmd+a
	t key backspace
	t key escape
	t size 390 844
	t ctl home-indicator 34
	showcase
	t key 2
	wait_count '.ar-pbox .ar-pname' 8
	readme_shot phone-projects
	t key 1
	showcase
	t size 874 402
	t ctl home-indicator 21
	# The failed turn: the whole card fits this height.
	open_needs '.ar-lane.is-needs .ar-card:nth-child(3)' 'Cut the nightly build time'
	readme_shot phone-side simul
	t log
	exit
fi

# The first-run tour: its first step dark, its card step light.
if [ "$MODE" = tour ]; then
	start
	scenario baseline
	t theme dark
	t size 1280 860
	shot tour-lanes-wide-dark
	t key right
	t theme light
	shot tour-card-wide-light
	t key escape
	t theme dark
	t log
	exit
fi

# Edit spheres reads real files. Give the fixture a private checkout tree and
# a version 2 spheres file; no path resolves against the person's home.
if [ "$MODE" = spheres ] || [ "$MODE" = moves ]; then
	review=${SIMUL_SPHERES_SHOTS:-}
	if [ "$MODE" = moves ]; then review=${SIMUL_MOVE_SHOTS:-/tmp/simul-move-shots}; fi
	if [ -n "$review" ]; then
		OUT=$review
		case ${SIMUL_SPHERES_SIZE:-} in
			'') sizes=(wide-dark wide-light narrow narrow-light phone phone-light phone-side phone-side-light) ;;
			wide-dark|wide-light|narrow|narrow-light|phone|phone-light|phone-side|phone-side-light) sizes=("$SIMUL_SPHERES_SIZE") ;;
			*) echo "Unknown SIMUL_SPHERES_SIZE: $SIMUL_SPHERES_SIZE" >&2; exit 2 ;;
		esac
	else
		sizes=(wide-dark wide-light phone)
	fi
	scratch=$(mktemp -d /tmp/simul-spheres-shots.XXXXXX)
	scratch=$(cd "$scratch" && pwd -P)
	trap 'if [ "$?" -ne 0 ]; then t log >&2 || true; fi; t stop >/dev/null 2>&1 || true; rm -rf "$scratch"' EXIT
	source=$here
	here=$scratch/plugin
	# The board's projects come from the project scan (tools/project-inventory.ts),
	# which reads omp's session store and writes its cache: give it a store of
	# fixture sessions (below) under XDG_DATA_HOME, never the person's history.
	export SIMUL_SPHERES_HOME=$scratch/home XDG_CONFIG_HOME=$scratch/config XDG_STATE_HOME=$scratch/state
	export XDG_DATA_HOME=$scratch/data XDG_CACHE_HOME=$scratch/cache
	export SIMUL_FIXTURE_ROOT=$SIMUL_SPHERES_HOME/work
	mkdir -p "$OUT" "$here" "$SIMUL_FIXTURE_ROOT" "$XDG_CONFIG_HOME/simul" "$XDG_DATA_HOME/omp/sessions" "$XDG_CACHE_HOME"
	rsync -a --exclude=.git --exclude=docs --exclude=dev --exclude=tests "$source/" "$here/"
	# Session paths are literal; project paths also use SIMUL_FIXTURE_ROOT.
	# The move review uses the same atlas project as the approved design.
	awk -v root="$SIMUL_SPHERES_HOME" -v mode="$MODE" '{
		gsub(/\/work\//, root "/work/")
		if (mode == "moves") {
			gsub(/ledger-app/, "atlas")
			sub(/atlas\.png"/, "ledger-app.png\"")
		}
		print
	}' "$source/prototype/fixture.luau" >"$here/prototype/fixture.luau"
	grep -Eo '/work/[a-z][a-z0-9-]*|project = "[a-z][a-z0-9-]*"' "$here/prototype/fixture.luau" | sort -u | while IFS= read -r project; do
		case $project in
			/work/*) mkdir -p "$SIMUL_SPHERES_HOME$project" ;;
			project*) project=${project#*\"}; mkdir -p "$SIMUL_FIXTURE_ROOT/${project%\"}" ;;
		esac
	done
	repo=ledger-app
	if [ "$MODE" = moves ]; then repo=atlas; fi
	# Each fixture project is a real repository with one omp session header: the
	# scan's only project source besides the spheres' own folders, as the
	# fixture's agents are no Tern panes. Discovery (set after start) shows the
	# repositories; Git answers for each (a bare .git/config leaves a "Partial
	# inventory" gap on the board).
	for dir in "$SIMUL_SPHERES_HOME"/work/*/; do
		dir=${dir%/}
		git init -q "$dir"
		jq -nc --arg cwd "$dir" '{type: "session", cwd: $cwd}' >"$XDG_DATA_HOME/omp/sessions/${dir##*/}.jsonl"
	done
	for project in "$repo" mailroom atlas-docs; do
		git -C "$SIMUL_SPHERES_HOME/work/$project" config remote.origin.url "https://github.example/client/$project.git"
	done
	for project in kiln-tools orbit-maps; do
		printf '[project]\nname = "tools"\n' >"$SIMUL_SPHERES_HOME/work/$project/.kata.toml"
	done
	mkdir -p "$SIMUL_SPHERES_HOME/work/quill-notes/.obsidian"
	cat >"$XDG_CONFIG_HOME/simul/spheres.json" <<'JSON'
{
  "version": 2,
  "owner": "tools",
  "spheres": [
    { "name": "acme", "projects_folder": "~/acme", "auto_adds": [{ "kind": "folder", "value": "~/work/ledger-app" }, { "kind": "folder", "value": "~/work/mailroom" }], "also_use": ["notes"], "deny": ["Client data"] },
    { "name": "oss", "auto_adds": [{ "kind": "folder", "value": "~/work/papyrus" }, { "kind": "folder", "value": "~/work/raven-kit" }], "allow": ["Publishing"] },
    { "name": "notes", "auto_adds": [{ "kind": "marker", "value": ".obsidian" }], "also_use": ["oss"] },
    { "name": "ops" }, { "name": "docs" }, { "name": "studio" }, { "name": "desk" }
  ],
  "lists": {
    "Client data": { "items": ["model:demo/*", "tool:web_search", "mcp:notion"] },
    "Publishing": { "restricted": true, "items": ["skill:publish", "mcp:npm"] }
  },
  "editors": { "simul": { "seeded": 1, "repos:acme": true } }
}
JSON
	if [ "$MODE" = moves ]; then
		# Only the scratch roster sees this backend, which cannot move anything.
		awk '{sub(/^local R = require\("\.\/folder_move"\)$/, "local R = require(\"./fixture_moves\")"); print}' \
			"$source/lib/v_move.luau" >"$here/lib/v_move.luau"
		grep -Fxq 'local R = require("./fixture_moves")' "$here/lib/v_move.luau"
		cp "$source/tools/move-shot-fixture.luau" "$here/lib/fixture_moves.luau"
		cat >"$XDG_CONFIG_HOME/simul/spheres.json" <<'JSON'
{"version":2,"owner":"tools","spheres":[{"name":"acme","projects_folder":"~/acme"}],"placements":{"~/work/atlas":"acme"},"editors":{"simul":{"seeded":1}}}
JSON
		mkdir -p "$SIMUL_SPHERES_HOME/acme"
	fi
	sphere_wait() {
		local i
		for ((i = 0; i < 20; i++)); do
			if t ctl tree "$1" | jq -e ".count ${2:->} ${3:-0}" >/dev/null; then return; fi
			sleep 0.2
		done
		echo "Expected $1 count ${2:->} ${3:-0}" >&2
		t ctl tree '.sph-error, .is-sphere-edit .sf-ov-title, .sph-undo' >&2
		t log >&2
		return 1
	}
	rect() { t ctl tree "$1" | jq -er '.nodes[0].rect | map(round) | @tsv'; }
	center() {
		local x y w h
		read -r x y w h < <(rect "$1")
		printf '%s %s\n' "$((x + w / 2))" "$((y + h / 2))"
	}
	# Tern's tree gives rects beyond the visible part of a scroller. Wheel
	# over that scroller before sending input, not over the hidden target.
	in_view() {
		local scroller=$1 node=$2 axis=$3 x y left top width height delta i bar_top
		sphere_wait "$node"
		for ((i = 0; i < 4; i++)); do
			read -r x y < <(center "$node")
			read -r left top width height < <(rect "$scroller")
			if [ "$scroller" = .sph-board ]; then
				bar_top=$(rect .sph-bar | cut -f2)
				if ((bar_top < top + height)); then height=$((bar_top - top)); fi
			fi
			if [ "$axis" = x ]; then
				if ((x > left + 6 && x < left + width - 6)); then return; fi
				delta=$((x - left - width / 2))
				t ctl move "$((left + width / 2))" "$((top + height / 2))" >/dev/null
				t ctl wheel "$delta" 0 >/dev/null
			else
				if ((y > top + 6 && y < top + height - 16)); then return; fi
				delta=$((y - top - height / 2))
				t ctl move "$((left + width / 2))" "$((top + height / 2))" >/dev/null
				t ctl wheel 0 "$delta" >/dev/null
			fi
			sleep 0.3
		done
		echo "Expected $node in view of $scroller" >&2
		return 1
	}
	pick() {
		local card=".sph-card-head[title=\"Pick $1\"]"
		in_view .sph-board "$card" y
		t click "$card"
		sphere_wait ".sph-card-head[title=\"Picked: $1\"]"
	}
	point_click() {
		local x y
		read -r x y < <(center "$1")
		t ctl click "$x" "$y"
	}
	frame() { t ctl move 2 2 >/dev/null; capture "$1"; }
	sheet_frame() {
		# The native sheet and scrollbar can still be animating when the nodes appear.
		sleep 0.65
		frame "$1"
	}
	leave_spheres() {
		# A phone's bar hides Done while there are picks: clear them first.
		if t ctl tree '.sph-clear' | jq -e '.count > 0' >/dev/null; then t click '.sph-clear'; sphere_wait '.sph-bar.is-live' == 0; fi
		t click '.sph-done'
		sphere_wait '.sph-bar' == 0
	}
	device() {
		case $1 in
			wide-dark|wide-light) t size 1280 860; t theme "${1#wide-}" ;;
			narrow|narrow-light) t size 760 900; t ctl phone off; t ctl home-indicator 0 ;;
			phone|phone-light) t size 390 844; t ctl phone on; t ctl home-indicator 34 ;;
			phone-side|phone-side-light) t size 874 402; t ctl phone on; t ctl home-indicator 21 ;;
		esac
		if [[ $1 == *-light ]]; then t theme light; else t theme dark; fi
	}
	if [ "$MODE" = moves ]; then
		for size in "${sizes[@]}"; do
			t stop >/dev/null 2>&1 || true
			start
			scenario baseline
			device "$size"
			if [[ $size == phone* ]]; then t theme dark; fi
			t key 2
			t click '.sph-toggle'
			sphere_wait '.sph-bar'
			sphere_wait '.sph-tour-card'
			t click '.sph-tour-card .ar-tour-top button'
			sphere_wait '.sph-tour-card' == 0
			in_view .sph-board '.ar-mv-bulb' y
			t click '.ar-mv-bulb'
			sphere_wait '.ar-mv-check'
			frame "$size-check"
			t click '.ar-mv-check .ar-btn:first-child'
			sphere_wait '.is-move-folder .ar-sheet-f .is-off'
			sleep 0.8
			frame "$size-loading"
			sphere_wait '.is-move-folder .ar-sheet-f .is-primary:not(.is-off)'
			frame "$size-preview"
			t click '.is-move-folder .ar-sheet-f .ar-btn:first-child'
			sphere_wait '.is-move-folder' == 0
			t click '.ar-mv-check .ar-btn:first-child'
			sphere_wait '.is-move-folder .ar-sheet-f .is-primary:not(.is-off)'
			t click '.is-move-folder .ar-sheet-f .is-primary'
			sphere_wait '.is-move-folder' == 0
			frame "$size-waiting"
			sphere_wait '.ar-mv-check' == 4
			frame "$size-after"
		done
		t log
		exit
	fi
	drag() {
		local size=$1 from='.sph-card-head[title="Pick papyrus"]' to='.sph-group:has(.sph-fold[title="Fold acme"])' x y tx ty
		# The short window cannot keep both groups in view. Its bar can
		# accept the same drop without scrolling back to the group.
		if [ "$size" = phone-side ]; then to='.sph-target[title="Move to acme"]'; fi
		in_view .sph-board "$from" y
		read -r x y < <(center "$from")
		read -r tx ty < <(center "$to")
		if [[ $size == phone* ]]; then
			t ctl touch down 1 "$x" "$y"
			sleep 0.72
			t ctl touch move 1 "$x" "$((y - 20))" steps 3
			t ctl touch move 1 "$tx" "$ty" steps 8
		else
			t ctl down "$x" "$y"
			t ctl move "$x" "$((y - 30))"
			t ctl move "$tx" "$ty"
		fi
		sphere_wait '.sph-card.sf-lifted'
		sphere_wait '.sph-group.sf-drop-at, .sph-target.sf-drop-at'
		# Resizing the window ends the drag.
		capture "$size-drag" no-resize
		if [[ $size == phone* ]]; then t ctl touch up 1 "$tx" "$ty"; else t ctl up "$tx" "$ty"; fi
		sphere_wait '.sph-pin[title="Placed by hand in acme"]'
		t click '.sph-undo'
		# Undo lifts the deny the drag put on papyrus. Consent belongs to
		# this disposable fixture, not to the user's own configuration.
		sphere_wait '.sph-access'
		sleep 0.65
		point_click '.is-sphere-edit .ar-sheet-f .is-primary'
		sphere_wait '.sph-pin[title="Placed by hand in acme"]' == 0
	}
	start
	scenario baseline
	# Discovery is off by default; the board then shows only the spheres'
	# folders. Settings › Spheres (page 4) shows its row unscrolled.
	t key ,
	sphere_wait "[data-role='ar.settings']"
	t key 4
	for ((i = 0; i < 20; i++)); do
		point=$(t ctl tree '.ar-choice' | jq -er '[.nodes[] | select(.text == "30 d")][0].rect | "\(.[0] + .[2] / 2 | floor) \(.[1] + .[3] / 2 | floor)"') && break
		sleep 0.2
	done
	# shellcheck disable=SC2086 # two coordinates
	t ctl click $point
	for ((i = 0; i < 20; i++)); do
		if t ctl tree '.ar-choice.is-on' | jq -e 'any(.nodes[]; .text == "30 d")' >/dev/null; then break; fi
		sleep 0.2
	done
	((i < 20)) || { echo "shots.sh: Discovery did not switch to 30 d" >&2; exit 1; }
	t key escape
	sphere_wait "[data-role='ar.settings']" == 0
	t key 2
	for size in "${sizes[@]}"; do
		device "$size"
		t click '.sph-toggle'
		sphere_wait '.sph-toggle.is-on'
		sphere_wait '.sph-chip.is-suggest[title*="client/*"]'
		if [ "$size" != "${sizes[0]}" ] && [ -n "$review" ]; then
			t click '.sph-about .ar-info-b'
			sphere_wait '.sph-about .ar-info-act'
			t click '.sph-about .ar-info-act'
		fi
		if [ "$size" = "${sizes[0]}" ] || [ -n "$review" ]; then
			sphere_wait '.sph-tour-card'
			if [ -n "$review" ]; then frame "$size-tour"; fi
			t click '.sph-tour-card .ar-tour-top button'
			sphere_wait '.sph-tour-card' == 0
		fi
		sphere_wait '.sph-bar:not(.is-live)'
		if [ -n "$review" ]; then
			frame "$size-rest"
			t click '.sph-about .ar-info-b'
			sphere_wait '.sph-about .ar-info-pop'
			frame "$size-about"
			t click '.sph-about .ar-info-pop'
			sphere_wait '.sph-about .ar-info-pop' == 0
		fi
		pick ledger-app
		pick mailroom
		sphere_wait '.sph-card.is-picked' == 2
		if [ -z "$review" ]; then
			case $size in
				wide-*) frame "spheres-picks-$size" ;;
				phone) frame phone-spheres-picks ;;
			esac
			leave_spheres
			continue
		fi
		frame "$size-picks"
		move='.sph-target[title="Choose a sphere by name"]'
		in_view .sph-strip "$move" x
		point_click "$move"
		sphere_wait '.sph-choice-row'
		sheet_frame "$size-move-to"
		if [[ $size = phone || $size = phone-light ]]; then
			new='.sph-choice-row[title="New"]'
			in_view '.is-sphere-edit .sf-ov-body' "$new" y
			point_click "$new"
		else
			# Sheets have no Close: esc closes them.
			t key escape
			sphere_wait '.sph-sheet' == 0
			new='.sph-target[title="Name a new sphere"]'
			in_view .sph-strip "$new" x
			point_click "$new"
		fi
		sphere_wait '.is-sphere-edit [title="Sphere name"]'
		sheet_frame "$size-new"
		t key escape
		sphere_wait '.sph-sheet' == 0
		in_view .sph-board '.sph-card-head[title="Picked: mailroom"]' y
		t click '.sph-card-head[title="Picked: mailroom"]'
		in_view .sph-board '.sph-card-head[title="Picked: ledger-app"]' y
		t click '.sph-card-head[title="Picked: ledger-app"]'
		sphere_wait '.sph-card.is-picked' == 0
		suggestion='.sph-chip.is-suggest[title*="client/*"]'
		in_view .sph-board "$suggestion" y
		t click "$suggestion"
		sphere_wait '.sph-bar.has-draft'
		frame "$size-draft"
		edit='.sph-kit button[title="Edit sphere acme"]'
		leave_spheres
		t click '.sph-toggle'
		sphere_wait '.sph-bar'
		in_view .sph-board "$edit" y
		t click "$edit"
		sphere_wait '.sph-list:not(.sph-discover)' == 2
		if [ "$size" = phone-side ]; then
			# Publishing is the fixture's only list with an Allow choice.
			in_view '.is-sphere-edit .sf-ov-body' '.sph-list:not(.sph-discover) .sph-choices:has(> .ar-btn:nth-child(3))' y
		fi
		sheet_frame "$size-sheet"
		# Each control applies on its own: Off on acme's deny asks at once.
		off='.sph-list:not(.sph-discover) .sph-choices .ar-btn:first-child'
		in_view '.is-sphere-edit .sf-ov-body' "$off" y
		point_click "$off"
		sphere_wait '.sph-access'
		sheet_frame "$size-allow-again"
		t click '.is-sphere-edit .ar-sheet-f .is-primary'
		sphere_wait '.is-sphere-edit .sph-undo'
		# The list editor: type an item and press Return; it applies in place.
		item='.sph-list:not(.sph-discover) [data-role="sph-path"]'
		in_view '.is-sphere-edit .sf-ov-body' "$item" y
		point_click "$item"
		t type 'skill:review-*'
		t key enter
		# Two folder auto-adds and five list items, then the new item.
		sphere_wait '.is-sphere-edit .sph-item-t' == 8
		in_view '.is-sphere-edit .sf-ov-body' "$item" y
		sheet_frame "$size-list-editor"
		# Undo the item, then the Off: the deny is back for the drag below.
		t click '.is-sphere-edit .ar-sheet-f .sph-undo'
		sphere_wait '.is-sphere-edit .sph-item-t' == 7
		t click '.is-sphere-edit .ar-sheet-f .sph-undo'
		sphere_wait '.is-sphere-edit .sph-undo' == 0
		t key escape
		sphere_wait '.sph-sheet' == 0
		drag "$size"
		leave_spheres
	done
	t log
	exit
fi

# Cards by layer on the Mac and phone, then the Tracker sheet on each.
if [ "${1:-}" = layers ]; then
	start
	scenario baseline
	t theme dark
	t size 1280 860
	t key 2
	t click '.ar-vm-eye.is-layers'
	for chip in 'Git' 'Tracker' 'omp 7d' 'Forge'; do
		t click ".ar-vm-row[title^=\"Turn on $chip:\"]"
	done
	# The pivot sits in the menu's head (lib/view_menu.luau "Group by:").
	# The menu stays up beside the cards until the layers button closes it.
	t click '.ar-vm-pivot[title="Cards by layer"]'
	t click '.ar-vm-eye.is-layers'
	sleep 0.6
	shot projects-layers-wide-dark
	t theme light
	shot projects-layers-wide-light
	t theme dark
	t click '.ar-vm-eye.is-layers'
	t click '.ar-vm-pivot[title="Cards by project"]'
	t click '.ar-vm-b[title^="Tracker"]'
	shot projects-layer-sheet-wide-dark
	# The layers button closes the sheet and its menu; the menu's pivot
	# goes back to cards by layer.
	t click '.ar-vm-eye.is-layers'
	sleep 0.6
	t click '.ar-vm-eye.is-layers'
	t click '.ar-vm-pivot[title="Cards by layer"]'
	t click '.ar-vm-eye.is-layers'
	sleep 0.6
	t size 390 844
	t ctl phone on
	shot phone-projects-layers
	t click '.ar-vm-eye.is-layers'
	t click '.ar-vm-b[title^="Tracker"]'
	shot phone-layer-sheet
	t log
	exit
fi

# Edit spheres needs its own sandbox with a private file and checkout tree.
SIMUL_SPHERES_SHOTS= "$here/tools/shots.sh" spheres

start

# Projects and the session explorer.
t size 1728 1050
t theme dark
scenario baseline
t key 2
# Agents' default: its dots under each name, no lines.
shot projects-dots-wide-dark
# The agent lines, the plus and the last-session line, from the Agents sheet;
# the rest of the run keeps them.
t click '.ar-vm-eye.is-layers'
t click '.ar-vm-b[title^="Agents"]'
for lane in 'needs you' working idle; do t click "[title=\"Show $lane in the row\"]"; done
t click '[title="Show new agent in the header"]'
t click '[title="Show last session in the row"]'
t key escape
shot projects-wide-dark
# The first available `N older ›` button opens that project's session explorer
# with its newest session's summary; esc closes it.
t click '.ar-pold'
shot projects-older
t key escape
t theme light
shot projects-wide-light
t key 1
t theme dark

t key n
sleep 0.5 # Wait for the project picker before choosing a project.
t key enter
t type 'Tidy the release notes'
shot new-agent-message
t key escape

# The lean roster has no parked agents.
scenario lean
shot agents-lean
scenario baseline
# --- 390 x 844: the phone layout (desktop renderer; real touch is untested) -----
t size 390 844
t key 1
t key escape
shot phone-needs
# Show the lane selector's hold menu.
t key j
t key escape
hold_shot '.ar-row-lt:not(.ar-row-pt)' phone-hold-lanes
# Use a fixture with a reply field and no dialog. Keep the phone shell on
# while the editor has focus. The reduced height leaves room for the keyboard.
scenario lean
t ctl phone on
t key escape
tap_title '.ar-lane.is-needs .ar-card'
sleep 0.5
t click '.ar-card.is-open .ar-reply .sf-editor'
t size 390 464
sleep 0.5
t click '.ar-card.is-open .ar-reply .sf-editor'
t ctl tree '.ar-card.is-open .ar-reply .sf-editor.focused' | jq -e '.count == 1' >/dev/null
t key cmd+a
t ctl commit '"migrate tonight, after the export"' | jq -e '.ok' >/dev/null
shot phone-keyboard
t key cmd+a
t key backspace
t key escape
t size 390 844
t ctl phone off
dialog_phone
# The carousel: busy6's fourth card open, the header of the third at the
# lane's top edge and the header of the fifth right above the fade. The dialog
# card's options were scrolled above, so the tap would land on an option (or
# its own answer): a scenario switch starts the list again first.
scenario baseline
scenario busy6
t key escape
t click '.ar-lane.is-needs .ar-card:nth-child(4) .ar-card-main'
shot phone-carousel
scenario baseline

# --- 874 x 402: a phone on its side (the 500 px-high block) ----------------------
t size 874 402
scenario busy6
t key 1
lane needs
t key escape
t click '.ar-lane.is-needs .ar-card-main'
for _ in 1 2; do t key l; done
shot phone-side-idle
scenario baseline

# Reply prediction, draft and send modes.
t size 1728 1050
t key 1
# Open the first needs card with a reply field.
t key h
t key h
t key h
t click '.ar-lane.is-needs .ar-card:not(.ar-crew) .ar-card-head'
t key tab
shot reply-guess
# The × passes the guess over: the empty field offers omp's next guess, with
# its take and next buttons (FEED.md §4.15).
t click '.ar-card.is-open .ar-reply-clear'
shot reply-guesses
# Typed text is plain text.
t type 'yes, go ahead with the first path'
shot reply-draft
t key escape
t key l
t key tab
# A working agent's send asks how omp takes the text.
t type 'use the cached index'
t key Meta+Enter
shot reply-modes
t key escape
# The pen under your own prompt on the working card (lib/resend.luau): the
# prompt goes to the field, and the band over the dimmed turn says what the
# send drops; nothing reaches omp before the send.
scenario busy3
# Leave the working card's field, then open the working card again.
t key escape
t key escape
for _ in 1 2 3; do t key h; done
t key l
t click '.ar-card.is-open button[title^="Edit this message"]'
shot reply-rewind
t key escape
rewind_shots

# Open a project agent in place on the phone.
t key escape
t size 390 844
t key 2
t click '.ar-prow'
shot phone-projects-open

# The wide dialog exercises its own fixture and leaves the roster in a
# different state, so capture it after the other default views.
t size 1728 1050
dialog_wide
printf 'Screenshots: %s/*.png\n' "$OUT"
