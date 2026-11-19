#!/bin/bash
# Captures the roster from the synthetic fixture in one disposable /tmp
# sandbox: 1728 x 1050 dark and light, then 1200 x 860, 1000 x 800, 760 x 900,
# 390 x 844 and 874 x 402 (a phone on its side; dark). The projects view is one card per
# project, its last line the project's last closed session, and the fixture's
# Tern sessions add two cards with no agent (kiln-tools, orbit-maps); projects-older
# shows a card's older sessions, projects-folded and phone-projects-folded the
# second card folded to its header (a click on it), and the last steps open a
# line in place, start an agent through the common composer and resume a past
# session (projects-open, projects-new-agent, projects-resuming and the phone
# shots). The dialog-* shots answer an agent's ask dialog in omp's drawer
# on its open card (the fixture's dock, answered by its stub): busy6's two
# questions (the second multi-select, then the review), the baseline's
# Other… with an answer typed in the card, and a note added to one of its
# options (dialog-note); `tools/shots.sh dialog` also captures omp's HTML form,
# marked questions, their options and the two quick-action rows (ImageMagick).
# The wide header is one row (view tabs, the search and
# the settings icon); at 640 px wide or less, or 500 px high or less, the one
# row at the roster's foot takes its place (lib/v_row.luau). The names are the
# ones the docs site references under docs/assets/screenshots/.
# Scenarios come from prototype/fixture.luau (see `prototype/run`); a scenario
# is the palette command plugin.simul.fixture-<name>.
#
# `tools/shots.sh rail` takes the rail (lib/rail.luau) of the `palette`
# scenario, which has every tone in one roster: it opens the MAILROOM card
# by a tap on its pip, for each of the three palettes
# (signal, multicolour, mono: the Palette setting, chosen in the settings
# sheet) at wide 1280 x 860 dark and light, narrow 760 x 900, phone 390 x 844
# and a phone on its side 874 x 402 (docs/assets/screenshots/rail-<palette>-<size>-<theme>.png),
# then frames of a step and of a jump of four cards mid-travel
# (docs/assets/screenshots/rail-travel-*.png, taken at about 14 a second with the Tern CLI).
#
# `tools/shots.sh widget` takes Tern's widget bar (Tern 0.9.17) at 1280 x 860
# dark in the baseline scenario: Plugin segments, then the queue widget
# (lib/widget.luau) placed twice, as a ring (its default) and as text
# (docs/assets/screenshots/widget.png). A fresh Tern has no widget bar, so this step starts its
# window with `tern-sandbox --widgets`.
#
# `tools/shots.sh idle` takes omp's idle compaction (`idle-compact` scenario)
# at 1280 x 860 dark and light and 390 x 844: "Split the importer" open, its
# cache line dashed from the compaction point and its context line's note
# "compacts in 8m" (idle-compact-<size>), then "Speed up the findings reads",
# compacted a minute before, its line dashed to cold and its note "compacted
# 369K→37K · full context 4m" (idle-compacted-<size>), then the settings
# sheet's Idle compaction row (idle-settings). The scenario's clock starts at
# its switch, so each size switches it again.
#
# `tools/shots.sh cold` takes the cold choices (`cold-rule` scenario) at
# 1280 x 860 dark and 390 x 844: "Speed up the findings reads" open, its
# choices as a drawer in the card at the Model step (cold-drawer-wide-dark,
# cold-drawer-phone); on the phone the agent's role, snapcompact and Done by
# keys, the context line saying "on send: snapcompact" (cold-plan-phone),
# then a send with that plan, its steps in words over the field
# (cold-running-phone), then a send with no plan and an unsure verdict, the
# drawer holding the message on its Review (cold-held-phone), then a sure
# verdict that Simul follows (cold-followed-phone); then the `idle-compact`
# card with its full context still cached, at the Context step
# (cold-context-phone); then the settings sheet's "Ask about the summary
# before you send" row with its explainer open (cold-settings).
#
# `tools/shots.sh context` takes custom omp steps and legacy neutral handling
# at wide dark/light, narrow, phone and landscape sizes. Each size shows the
# custom steps, legacy 100% neutrality and omp's resolved 10%/45% proof.
#
# `tools/shots.sh bar` takes the "Hide Tern's top bar on the phone" setting
# (0.168.0; on by default since 0.169.0) in the baseline scenario: its row in
# the settings sheet at 1280 x 860 dark (settings-bar-hide), then the roster
# in Tern's phone shell at 390 x 844 dark without the bar (bar-hidden-phone-dark).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
SB=$HOME/@dev/tern-plugins/tools/tern-sandbox
# Each step drives its own window, even across concurrent worktrees.
NAME=shots-$(basename "$here")${1:+-$1}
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
# A fresh Tern can open its permissions sheet over the roster. Give the
# roster the keys again; dismissing the sheet alone does not focus it.
start() {
	"$SB" --plugin "$here" "$@" "$NAME" start
	if t ctl tree '.tn-perm-card' | jq -e '.count > 0' >/dev/null; then t key escape; fi
	t click '[title="Agents"]'
}
# Shared actions cross the window poll (1 s) and the block's 250 ms tick.
shot() { sleep 3; t shot "$OUT/$1.png"; }
check_shot() { (OUT="${TMPDIR:-/tmp}/simul-checks"; mkdir -p "$OUT"; shot "$1"); }
scenario() { t ctl plugins run "plugin.simul.fixture-$1"; sleep 1.5; }
# Two members of the release crew now need attention even in `quiet`.
# Mark them done so only the idle agents remain in these layout shots.
quiet_roster() {
	scenario quiet
	for _ in 1 2; do
		t click '.ar-lane.is-needs .ar-card-head'
		t key d
		sleep 1
	done
}
# The needs lane's pip number N (1 is the lane's first card) is a tap away
# from its card: tap it and let the carousel settle (the step, the scroll, the
# second placing of the open card). With no card open the needs lane has no
# rail: `j` opens one (only its pips count: the idle lane's rail always
# shows, 0.79.0).
open_pip() {
	local rect x y
	if [ "$(t ctl tree '.ar-lane.is-needs .ar-rail-pip' | jq '.count')" = 0 ]; then
		t key j
		sleep 2
	fi
	rect=$(t ctl tree '.ar-lane.is-needs .ar-rail-pip' | jq -c ".nodes[$(($1 - 1))].rect")
	x=$(jq -n "$rect | .[0] + .[2] / 2")
	y=$(jq -n "$rect | .[1] + .[3] / 2")
	t ctl click "$x" "$y" >/dev/null
	sleep 2.2
}
# The same, by a word in the card's title (the pip's tooltip): the palette
# scenario's MAILROOM card has three requests of different groups.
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
# `hold_row SELECTOR LABEL` taps the row LABEL of SELECTOR's hold sheet, then
# the shell goes off again. A hold that lands before the scenario's rows are
# drawn shows a sheet without the row: close it and hold again (three tries).
hold_row() {
	local rect x y try
	for try in 1 2 3; do
		hold_at "$1"
		rect=$(t ctl tree '.sf-hold-row' | jq -c "[.nodes[] | select(.text | startswith(\"$2\"))][0].rect")
		[ "$rect" != null ] && break
		tap_at 200 120
		sleep 1
	done
	if [ "$rect" = null ]; then
		echo "shots.sh: no hold row starting \"$2\" on $1" >&2
		return 1
	fi
	x=$(jq -n "$rect | .[0] + .[2] / 2 | floor")
	y=$(jq -n "$rect | .[1] + .[3] / 2 | floor")
	tap_at "$x" "$y"
	t ctl phone off
	sleep 1.5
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
# sheet at wide. A tap in the phone shell can leave the reply field focused,
# where `,` would be typed: Esc first. Esc closes the sheet and the open card
# with it.
set_choice() {
	local rect x y
	t key escape
	sleep 0.5
	t key ,
	sleep 1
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
# The Palette setting: signal, multicolour or mono.
set_palette() {
	case "$1" in signal) set_choice Signal ;; multicolour) set_choice Multicolour ;; *) set_choice Mono ;; esac
}
# Click the row itself. Its nested switch can change its drawing without
# saving the setting. Find the row by its label rather than a row number.
set_switch() {
	local rect x y
	rect=$(t ctl tree '.ar-set' | jq -c "[.nodes[] | select(.text | startswith(\"$1\"))][0].rect")
	if [ "$rect" = null ]; then
		echo "shots.sh: no settings row starting \"$1\"" >&2
		return 1
	fi
	x=$(jq -n "$rect | .[0] + .[2] / 2")
	y=$(jq -n "$rect | .[1] + .[3] / 2")
	t ctl click "$x" "$y" >/dev/null
}
# A click 4 px in from SELECTOR's left edge: its own padding, clear of any
# child with an act of its own (a project header's mark and name open the
# project's page; the rest of the header folds the card). Tried again for up
# to 3 s, as `t click` is: after a view switch the target is drawn a tick later.
click_edge() {
	local rect tries=0
	rect=$(t ctl tree "$1" | jq -c '.nodes[0].rect')
	while [ "$rect" = null ] && [ "$tries" -lt 10 ]; do
		sleep 0.3
		tries=$((tries + 1))
		rect=$(t ctl tree "$1" | jq -c '.nodes[0].rect')
	done
	t ctl click "$(jq -n "$rect | .[0] + 4")" "$(jq -n "$rect | .[1] + .[3] / 2")" >/dev/null
}
# Direct CLI calls use only the disposable instance's daemon.
cli() {
	local base=/tmp/tern-sandbox/simul/$NAME
	env -i HOME="$HOME" USER="$USER" LOGNAME="${LOGNAME:-$USER}" SHELL="${SHELL:-/bin/sh}" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
		TERN_CONFIG_DIR="$base/config" TERN_DAEMON_SOCKET="$base/config/daemon.sock" STENCIL_LOG_DIR="$base/logs" "$HOME/.local/bin/tern" "$@"
}
# Frames of what the next tap does: `travel NAME PIP` taps pip number PIP and
# takes ten frames in quick succession. Use the direct CLI: the sandbox's
# usual `shot` waits too long to capture the motion.
travel() {
	local base=/tmp/tern-sandbox/simul/$NAME rect x y i w h
	local tc=(cli ctl --control "$base/control.sock")
	read -r w h < <(t ctl state | jq -r '.viewport | map(round) | @tsv')
	rect=$(t ctl tree '.ar-lane.is-needs .ar-rail-pip' | jq -c ".nodes[$(($2 - 1))].rect")
	x=$(jq -n "$rect | .[0] + .[2] / 2")
	y=$(jq -n "$rect | .[1] + .[3] / 2")
	"${tc[@]}" click "$x" "$y" >/dev/null
	for i in 0 1 2 3 4 5 6 7 8 9; do
		# Repaint a covered window without the still-shot delays.
		"${tc[@]}" resize "$((w + 1))" "$h" >/dev/null
		"${tc[@]}" resize "$w" "$h" >/dev/null
		"${tc[@]}" shot "$1-$i" >/dev/null
	done
	# ctl writes into the sandbox. Keep the frames before the EXIT trap removes it.
	mv "$base/shots/live/$1"-*.png "$OUT/"
	sleep 2.2
}
# A failed refresh is one error toast (about 4 s long) over the last good
# roster, no banner and no status: shoot it as soon as it is up.
toast_shot() { t shot "$OUT/$1.png"; }
# A dialog answered in omp's drawer on its open card (0.153.0; the default run
# and `tools/shots.sh dialog`), at the window's size: busy6's SHIP asks two
# questions, the second multi-select. Answers change only the fixture, and a
# scenario switch forgets them. The digit chords are ⌃1–⌃8 (Tern takes ⌥1–⌥9
# and ⌘1–⌘9 for its tabs). A click on an open card's header closes it
# (0.24.2), so `esc` first: then the click on the dialog card's header opens it
# whatever was open before.
dialog_wide() {
	scenario busy6
	t key 1
	t key escape
	t click '.ar-card.is-needs.is-dialog .ar-card-main'
	shot dialog-card
	# ⌃2 answers the first question; the second, a multi-select one, shows.
	t key ctrl+2
	sleep 2
	# ⌃1 and ⌃3 check two rows; nothing goes until the button.
	t key ctrl+1
	t key ctrl+3
	shot dialog-checks
	# ⌥⏎ presses next: the review lists the answers before Submit.
	t ctl key Alt+Enter >/dev/null
	shot dialog-review
	# The baseline's SHIP: the field over Other… opens the card's own field,
	# and omp's own field step follows with the same field.
	scenario baseline
	t key 1
	t key escape
	t click '.ar-card.is-needs.is-dialog .ar-card-main'
	sleep 1.5
	t click '.ar-card.is-dialog .ar-dw-other .sf-editor'
	sleep 1.5
	t type 'after the release notes are merged'
	shot dialog-own
	# The draft goes, so no later shot shows it.
	t key cmd+a
	t key backspace
	t key escape
	# ⇥ gives the dialog the keys, the cursor on SHIP's recommended second
	# option, and n opens omp's field for its note; the card's field keeps the
	# focus meanwhile.
	scenario baseline
	t key 1
	t key escape
	t click '.ar-card.is-needs.is-dialog .ar-card-main'
	sleep 1.5
	t key tab
	t key n
	sleep 2.5
	t type 'tag after the notes are merged'
	t key cmd+enter
	shot dialog-note
	t key escape
}
# busy6's dialog card on the phone layout: the message it asked with, then
# omp's drawer, all in the card's one scroller; then the scroller moved down to
# the options (the lane stays where it is).
dialog_phone() {
	scenario busy6
	t key escape
	t click '.ar-card.is-needs.is-dialog .ar-card-main'
	shot phone-dialog
	t ctl move 190 520
	t ctl wheel 0 600
	# The pointer leaves the card, so no option shows its hover.
	t ctl move 380 830
	shot phone-dialog-options
}
# The open card's omp buttons on the phone (user, 2026-11-18: "the note and
# submit buttons overlap", then "still on a new row", then "the ios keyboard
# pops up on next"): all on one row with no overlap, at least 16 px to spare
# (the iPhone draws the labels a few px wider than a sandbox), and Other…'s
# transparent field ending above the row. Exits 1 with the rects otherwise.
check_buttons() {
	local row other
	row=$(t ctl tree ".ar-card.is-open [data-role='omp.actions'] > :not(.sf-spacer)" | jq -c '[.nodes[].rect]')
	other=$(t ctl tree ".ar-card.is-open .ar-dw-other .sf-editor" | jq -c '[.nodes[].rect]')
	if ! jq -en --argjson r "$row" --argjson o "$other" '
		($r | length) == 5
		and ([$r[] | .[1]] | unique | length) == 1
		and ([range(1; $r | length) as $i | $r[$i][0] >= $r[$i - 1][0] + $r[$i - 1][2]] | all)
		and ([range(1; $r | length) as $i | $r[$i][0] - ($r[$i - 1][0] + $r[$i - 1][2]) - 6] | add) >= 16
		and ([$o[] | .[1] + .[3] <= $r[0][1]] | all)' >/dev/null; then
		echo "check_buttons: failed; buttons $row; Other's field $other" >&2
		exit 1
	fi
	echo "check_buttons: ok"
}
mkdir -p "$OUT"
trap 't stop >/dev/null 2>&1 || true' EXIT
trap 'exit 130' INT TERM
t stop >/dev/null 2>&1 || true
if [ "${1:-}" = context ]; then
	start
	for spec in wide-dark:1280:860:dark wide-light:1280:860:light narrow:760:900:dark phone:390:844:dark side:874:402:dark; do
		IFS=: read -r label width height theme <<<"$spec"
		t ctl phone off
		if [ "$label" = phone ] || [ "$label" = side ]; then t ctl phone on; fi
		t size "$width" "$height"
		t theme "$theme"
		scenario context-thresholds
		t key 1
		for state in warning error legacy integration; do
			if [ "$state" = legacy ]; then title="Legacy context"; elif [ "$state" = integration ]; then title="OMP integration"; else title="Context $state"; fi
			open_title "$title"
			shot "context-$state-$label"
		done
	done
	t log
	exit
fi
# The ask shots (lib/v_asks.luau, lib/v_quick.luau; 0.186.0): MAILROOM's two
# asks and two steps, a pick's options, one ask beside steps, and the ask
# button's tray; Mac and phone.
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
	t ctl phone on
	t size 390 844
	shot ask-marks-phone
	t ctl phone off
	t size 1280 860
	scenario askshape
	open_title TOASTS
	t click '.ar-card.is-open .ar-mk'
	shot ask-options
	t ctl phone on
	t size 390 844
	shot ask-options-phone
	t ctl phone off
	t size 1280 860
	# One ask beside two steps: the bar answers the ask (yes, no).
	open_title RELEASE
	shot ask-steps
	# Two asks, a step and a wait: the ask button counts the asks.
	open_title LEDGER
	t click '.ar-card.is-open .ar-qa-asks'
	shot ask-bubble
}
# `tools/shots.sh asks`: the ask shots alone.
if [ "${1:-}" = asks ]; then
	start
	t theme dark
	ask_shots
	t log
	exit
fi
# `tools/shots.sh dialog`: the dialog shots alone, then omp 18.22's HTML form
# (the askdrawer scenario's COMPCT, first in its queue) in the open card:
# context with bold, code and a numbered list, its long options in full, Other…
# and omp's buttons (dialog-drawer, phone-dialog-drawer); then the MENU form's
# last tab on the phone, omp's five buttons at once (phone-dialog-buttons),
# with `check_buttons`.
if [ "${1:-}" = dialog ]; then
	start
	t size 1728 1050
	t theme dark
	dialog_wide
	scenario askdrawer
	t key 1
	t key escape
	open_title COMPCT
	shot dialog-drawer
	t size 390 844
	dialog_phone
	scenario askdrawer
	t key escape
	open_title COMPCT
	shot phone-dialog-drawer
	t ctl phone on
	open_title MENU
	t click ".ar-card.is-open [data-role='omp.ask.questions'] .sf-tab:nth-child(2)"
	shot phone-dialog-buttons
	check_buttons
	t ctl phone off
	ask_shots
	scenario actions
	open_title AUDIT
	# Only one card opens at a time. Pair the actual card crops for the
	# side-by-side comparison in the guide. ctl gives logical pixels.
	cards=/tmp/tern-sandbox/simul/$NAME/shots
	for lane in needs working; do
		if [ "$lane" = working ]; then t click '.ar-lane.is-working .ar-card-main'; fi
		(OUT=$cards; shot "$lane")
		width=$(magick identify -format '%w' "$cards/$lane.png")
		crop=$(t ctl tree ".ar-lane.is-$lane .ar-card.is-open" | jq -er --argjson w "$width" '
			.nodes[0].rect | map(. * $w / 1280 | round) | "\(.[2]+4)x\(.[3]+4)+\(.[0]-2)+\(.[1]-2)"')
		magick "$cards/$lane.png" -crop "$crop" +repage "$cards/$lane-card.png"
	done
	magick "$cards/needs-card.png" "$cards/working-card.png" +append "$OUT/quick-actions.png"
	t log
	exit
fi
if [ "${1:-}" = rail ]; then
	start
	for palette in signal multicolour mono; do
		t ctl phone off
		t size 1280 860
		t theme dark
		scenario palette
		set_palette "$palette"
		for spec in wide-dark:1280:860:dark:off wide-light:1280:860:light:off narrow-dark:760:900:dark:off phone-dark:390:844:dark:on side-dark:874:402:dark:on; do
			IFS=: read -r label width height theme phone <<<"$spec"
			t ctl phone "$phone"
			t size "$width" "$height"
			t theme "$theme"
			sleep 2
			open_title MAILROOM
			shot "rail-$palette-${label%-*}-$theme"
		done
	done
	t ctl phone off
	t size 1280 860
	t theme dark
	scenario palette
	set_palette signal
	open_pip 3
	travel rail-travel-step 4
	open_pip 3
	travel rail-travel-jump 8
	# The Palette row of the settings sheet.
	t key ,
	sleep 1
	t ctl move 1100 500 >/dev/null
	t ctl wheel 0 1200 >/dev/null
	sleep 0.8
	shot settings-palette
	t key escape
	t log
	exit
fi
# `tools/shots.sh active`: the active card (0.86.0), the baseline's crew card
# with the keys and the other lanes beside it: the accent ring at wide dark
# and light, narrow, phone and on its side, then a parked card open
# in its activity lane. The Active card setting's Spotlight follows at wide
# dark and light and phone (docs/assets/screenshots/active-<ring|spot>-*.png)
# and its row in the settings sheet.
if [ "${1:-}" = active ]; then
	start
	for mode in ring spot; do
		t ctl phone off
		t size 1280 860
		t theme dark
		scenario baseline
		# The sheet's Esc closes the open card: open the crew card again.
		if [ "$mode" = spot ]; then set_choice Spotlight; t click '.ar-lane.is-needs .ar-crew-head'; fi
		for spec in wide-dark:1280:860:dark:off wide-light:1280:860:light:off narrow-dark:760:900:dark:off phone-dark:390:844:dark:on side-dark:874:402:dark:on; do
			IFS=: read -r label width height theme phone <<<"$spec"
			if [ "$mode" = spot ] && [ "$label" != wide-dark ] && [ "$label" != wide-light ] && [ "$label" != phone-dark ]; then continue; fi
			t ctl phone "$phone"
			t size "$width" "$height"
			t theme "$theme"
			sleep 2
			shot "active-$mode-${label%-*}-$theme"
		done
	done
	t ctl phone off
	t size 1280 860
	t theme dark
	t key ,
	sleep 1
	t ctl move 1100 500 >/dev/null
	t ctl wheel 0 2000 >/dev/null
	sleep 0.8
	shot settings-active-card
	t click '.ar-sheet-f .ar-btn'
	set_choice Ring
	t click '.ar-card.is-parked .ar-card-main'
	shot active-ring-parked-dark
	t log
	exit
fi
if [ "${1:-}" = bar ]; then
	start
	t size 1280 860
	t theme dark
	scenario baseline
	# Esc first: it closes the open card, so `,` reaches the roster.
	t key escape
	sleep 0.5
	t key ,
	sleep 1
	t ctl move 1100 500 >/dev/null
	t ctl wheel 0 2000 >/dev/null
	sleep 0.8
	# The setting is on by default. Stop before a shot is written when it is
	# off, or when Tern still draws the bar (a Tern without `:has()`).
	if ! t ctl tree '.ar-app' | jq -e '.nodes[0].class | test("is-barless")' >/dev/null; then
		echo "shots.sh bar: the setting is off" >&2
		exit 1
	fi
	shot settings-bar-hide
	t key escape
	sleep 1
	t ctl phone on
	t ctl home-indicator 34
	t size 390 844
	sleep 2
	if [ "$(t ctl tree '#tn-ph-top' | jq '.count')" != 0 ]; then
		echo "shots.sh bar: Tern's top bar still shows" >&2
		exit 1
	fi
	shot bar-hidden-phone-dark
	t log
	exit
fi
if [ "${1:-}" = idle ]; then
	start
	for spec in wide-dark:1280:860:dark wide-light:1280:860:light phone:390:844:dark; do
		IFS=: read -r label width height theme <<<"$spec"
		t ctl phone off
		if [ "$label" = phone ]; then t ctl phone on; fi
		t size "$width" "$height"
		t theme "$theme"
		scenario idle-compact
		t key 1
		open_title "Split the importer"
		shot "idle-compact-$label"
		open_title "Speed up the findings"
		shot "idle-compacted-$label"
	done
	t ctl phone off
	t size 1280 860
	t theme dark
	t key ,
	shot idle-settings
	t key escape
	t log
	exit
fi
if [ "${1:-}" = cold ]; then
	start
	tap_nth() {
		local rect x y
		rect=$(t ctl tree "$1" | jq -c ".nodes[$2].rect")
		x=$(jq -n "$rect | .[0] + .[2] / 2")
		y=$(jq -n "$rect | .[1] + .[3] / 2")
		t ctl click "$x" "$y" >/dev/null
	}
	for spec in wide-dark:1280:860:dark phone:390:844:dark; do
		IFS=: read -r label width height theme <<<"$spec"
		t ctl phone off
		if [ "$label" = phone ]; then t ctl phone on; fi
		t size "$width" "$height"
		t theme "$theme"
		scenario cold-rule
		t key 1
		open_title "Speed up the findings"
		t click '.ar-cold-hit'
		shot "cold-drawer-$label"
		if [ "$label" = phone ]; then
			# The agent's role, then snapcompact (the method's second row),
			# then Done on the Review: the plan for the next send.
			t key 1
			t key 2
			t key enter
			shot "cold-plan-$label"
		else
			t key escape
		fi
	done
	# A send with the plan: its steps in words over the field, while they run.
	t click '.ar-card.is-open .ar-reply'
	t type 'Now make the bd fetch skip closed beads and keep the paging the same'
	t click '.ar-card.is-open .ar-reply-send'
	# The judge and the render tick do not finish at a fixed delay. Capture
	# the short-lived progress row only after it says which plan is running.
	cold_progress_shot() {
		local i
		for i in {1..40}; do
			if t ctl tree '.ar-card.is-open .ar-cold-held-t' | jq -e --arg words "$2" 'any(.nodes[]; .text | contains($words))' >/dev/null; then
				t shot "$OUT/$1.png"
				return
			fi
			sleep 0.1
		done
		echo "shots.sh: did not see cold progress: $2" >&2
		return 1
	}
	cold_progress_shot cold-running-phone 'then your message'
	# A send with no plan and an unsure verdict ("maybe": the fixture's grey
	# band): the message waits in the drawer, on the Review, the
	# recommendation answered.
	scenario cold-rule
	t key 1
	open_title "Speed up the findings"
	# The planned send's text is still in the field (the fixture's agent
	# takes nothing): clear it, then a new message with no plan.
	t click '.ar-card.is-open .ar-reply-clear'
	t click '.ar-card.is-open .ar-reply'
	t type 'Maybe the bd fetch should skip closed beads; keep the paging the same'
	t click '.ar-card.is-open .ar-reply-send'
	shot cold-held-phone
	t key escape
	# A sure verdict: When unsure follows it, snapcompact then the message.
	scenario cold-rule
	t key 1
	open_title "Speed up the findings"
	t click '.ar-card.is-open .ar-reply-clear'
	t click '.ar-card.is-open .ar-reply'
	t type 'Now make the bd fetch skip closed beads and keep the paging the same'
	t click '.ar-card.is-open .ar-reply-send'
	cold_progress_shot cold-followed-phone 'Recommended:'
	# A summary whose full context is still cached: the Context step first.
	scenario idle-compact
	t key 1
	open_title "Speed up the findings"
	t click '.ar-cold-hit'
	shot cold-context-phone
	t key escape
	t ctl phone off
	t size 1280 860
	t key escape
	t key ,
	sleep 1
	t click '.ar-cold-info'
	shot cold-settings
	t key escape
	t log
	exit
fi
if [ "${1:-}" = crews ]; then
	start
	for state in asks both; do
		for spec in wide-dark:1280:860:dark wide-light:1280:860:light phone:390:844:dark side:874:402:dark; do
			IFS=: read -r label width height theme <<<"$spec"
			t ctl phone off
			t size 1280 860
			t theme "$theme"
			scenario "crew-$state"
			t key 1
			# At landscape height the open header can sit under Tern's pane
			# handle. Select the crew at wide size before framing each shot.
			t key escape
			t click '.ar-crew .ar-crew-head'
			sleep 0.5
			t key escape
			if [ "$label" = phone ] || [ "$label" = side ]; then t ctl phone on; fi
			t size "$width" "$height"
			shot "crew-$state-$label-closed"
			test "$(t ctl tree '.is-cursor' | jq '.count')" = 1
			t ctl phone off
			t size 1280 860
			sleep 0.5
			t click '.ar-crew:not(.is-open) .ar-crew-head'
			if [ "$label" = phone ] || [ "$label" = side ]; then t ctl phone on; fi
			t size "$width" "$height"
			shot "crew-$state-$label-open"
			test "$(t ctl tree '.is-cursor' | jq '.count')" = 1
		done
	done
	t log
	exit
fi
if [ "${1:-}" = new-agent ]; then
	start
	scenario baseline
	for spec in wide:1280:860 phone:390:844 typing:390:464; do
		IFS=: read -r label width height <<<"$spec"
		t ctl phone off
		t key escape
		t key escape
		t key 1
		if [ "$label" = phone ] || [ "$label" = typing ] || [ "$label" = side ]; then t ctl phone on; fi
		t size "$width" "$height"
		t theme dark
		# ＋ in the one row is the form's search field (0.85.0): on a narrow
		# screen its tap raises the keyboard in the row; on a wide one the form
		# opens with its own search (0.93.0: the launcher bar went).
		t click '.ar-row-new'
		case "$label" in
			wide) shot new-agent-sheet ;;
			phone) shot phone-new-agent ;;
		esac
		if [ "$label" = wide ]; then
			# A message typed into the search names no project: the line over
			# the search says so, and the pick takes the text along.
			t type 'Tidy the release notes'
			shot new-agent-carry
			t key down
			t key enter
		else
			t click '.ar-naf-card'
		fi
		t key ctrl+alt+w ctrl+p shift+tab shift+tab
		if [ "$label" != wide ]; then t type 'Tidy the release notes'; fi
		case "$label" in
			wide) shot new-agent-message ;;
			phone) shot phone-new-agent-message ;;
			typing) shot phone-new-agent-keyboard ;;
		esac
		if [ "$label" = typing ]; then continue; fi
		# New project: the search becomes the name; step 2 shows the folder and
		# its git init. Then temp. Nothing is sent, so no folder is made.
		t click '.ar-naf-lead'
		t click '.ar-naf-pill'
		t type 'Demo App'
		case "$label" in
			wide) shot new-agent-name ;;
			phone) shot phone-new-agent-name ;;
		esac
		t key enter
		case "$label" in
			wide) shot new-agent-project ;;
			phone) shot phone-new-agent-project ;;
		esac
		t click '.ar-naf-lead'
		if [ "$label" = wide ]; then t click '.ar-naf-back'; else t click '.ar-row.is-open > .ar-row-btn'; fi
		t click '.ar-naf-pill:nth-child(2)'
		case "$label" in
			wide) shot new-agent-temp ;;
			phone) shot phone-new-agent-temp ;;
		esac
	done
	for spec in wide:1280:860 phone:390:844; do
		IFS=: read -r label width height <<<"$spec"
		t ctl phone off
		t key escape
		# The form slides out over the hidden roster first (C.TIME.leave_ms).
		sleep 0.5
		t key 2
		if [ "$label" = phone ]; then t ctl phone on; fi
		t size "$width" "$height"
		t click '.ar-pnew'
		t type 'Start with the export'
		if [ "$label" = phone ]; then shot phone-projects-new; else shot projects-new-agent; fi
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
	for layout in wide-dark wide-light narrow phone side; do
		case "$layout" in
			wide-dark) t size 1280 860; t theme dark ;;
			wide-light) t size 1280 860; t theme light ;;
			narrow) t size 760 900; t theme dark ;;
			phone) t size 390 844 ;;
			side) t size 874 402 ;;
		esac
		for page in 1 2; do
			t key "$page"
			case "$page" in 1) label=general ;; 2) label=replies ;; esac
			shot "settings-$label-$layout"
		done
	done
	t size 1280 860
	t key 1
	sleep 0.5 # Let the drawer-to-side-sheet transition finish before hit testing.
	t click '.ar-set .sf-switch'
	check_shot settings-switch-changed
	t click '.ar-sheet-f .ar-btn'
	t key ,
	sleep 0.5
	check_shot settings-switch-reopened
	t key backspace
	t click '.ar-pref-tab:nth-child(2)'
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
	shot settings-quick
	t key escape
	t key backspace
	t key 1
	for _ in 1 2 3 4 5 6 7; do t key down; done
	t click '.ar-choice-segments .ar-choice:nth-child(2)'
	check_shot settings-return-choice
	t key backspace
	t key escape
	check_shot settings-escape-closed
	t key ,
	sleep 0.5
	t click '.ar-sheet-bg'
	check_shot settings-scrim-closed
	t key ,
	sleep 0.5
	t click '.ar-sheet-f .ar-btn'
	check_shot settings-close-button
	t key ,
	shot settings-sheet
	t theme light
	shot settings-sheet-light
	# The classifier model row's list (0.126.0, lib/model_pick.luau): a tap on
	# its field, then a filter over the fixture's roles and models.
	t ctl move 1100 500 >/dev/null
	t ctl wheel 0 600 >/dev/null
	sleep 0.8
	t click '.ar-mp-f .sf-editor'
	t type 'sonnet'
	shot settings-classifier-model
	t key escape
	t theme dark
	t size 390 844
	shot phone-settings
	t key 2
	t click '.ar-qa-set .ar-qa-f.is-label .sf-editor'
	t size 390 464
	shot settings-phone-keyboard
	t key escape
	t key 1
	t size 874 402
	shot phone-side-settings
	t log
	exit
fi
if [[ "${1:-}" = return-key* ]]; then
	start
	t theme dark
	specs="wide:1280:860 phone:390:844 landscape:874:402"
	if [ "${1:-}" = return-key-phone ]; then specs="phone:390:844 landscape:874:402"; fi
	for spec in $specs; do
		IFS=: read -r label width height <<<"$spec"
		t size "$width" "$height"
		t key escape
		t key escape
		t key ,
		for _ in 1 2 3 4 5 6 7; do t key down; done
		shot "return-key-settings-$label"
		t key escape
		for field in reply answer note project new; do
			t key escape
			t key escape
			scenario baseline
			t key 1
			if [ "$label" != wide ]; then lane needs; fi
			t key escape
			case "$field" in
				reply)
					# The baseline's first card is a crew (0.67.0), with no
					# `.ar-card-head` and no reply field: the first other card.
					t click '.ar-lane.is-needs .ar-card:not(.ar-crew) .ar-card-head'
					sleep 0.6
					t click '.ar-card.is-open .ar-reply .sf-editor'
					t key cmd+a
					;;
				answer|note)
					t click '.ar-card.is-needs.is-dialog .ar-card-main'
					sleep 0.6
					if [ "$field" = answer ]; then
						# The field over Other… in omp's drawer.
						t click '.ar-card.is-dialog .ar-dw-other .sf-editor'
					else
						# The dialog's keys: a note on SHIP's recommended second option.
						t key tab
						t key n
					fi
					sleep 1
					;;
				project)
					t key 2
					t click '.ar-pbox.ar-ord-1 .ar-pnew .sf-editor'
					;;
				new)
					t key n
					t key enter
					;;
			esac
			t type "Review the migration"
			if [ "$label" = wide ]; then t key shift+enter; else t key enter; fi
			t type "Keep the old reader for a week."
			# The shared composer keeps its send button visible at short sizes.
			shot "return-key-$field-$label"
			# Clear without sending: the regular screenshot round below keeps
			# the fixture's baseline intact too.
			t key cmd+a
			t key backspace
		done
	done
	t log
	exit
fi
# The open PILOT stream: a fold and call open, with agents & jobs above its
# foot pill. This mode also checks the narrow and landscape layouts.
if [ "${1:-}" = stream ]; then
	start
	t size 1280 860
	t theme dark
	scenario baseline
	t key 1
	t key l
	t click '.ar-s-fold'
	t click '.ar-s-fold-in .ar-s-call'
	t click '.ar-s-seg[title="Agents & jobs"]'
	for layout in wide-dark wide-light narrow phone side; do
		case "$layout" in
			wide-dark) t size 1280 860; t theme dark ;;
			wide-light) t size 1280 860; t theme light ;;
			narrow) t size 760 900; t theme dark ;;
			phone) t ctl phone on; t size 390 844 ;;
			side) t size 874 402 ;;
		esac
		shot "stream-$layout"
	done
	t log
	exit
fi
if [ "${1:-}" = native ]; then
	export SIMUL_FIXTURE_ROOT="$here/prototype/files"
	matrix() {
		local state=$1
		for spec in wide:1280:860:dark light:1280:860:light narrow:760:900:dark phone:390:844:dark landscape:874:402:dark; do
			IFS=: read -r label width height theme <<<"$spec"
			t size "$width" "$height"
			t theme "$theme"
			shot "native-$state-$label"
		done
	}
	export SIMUL_FIXTURE_LOADING=1
	start
	matrix loading
	t log
	t stop
	unset SIMUL_FIXTURE_LOADING
	start
	# Give the split screenshot a plain fixture prompt, not the user's shell setup.
	t size 1728 1050
	t theme dark
	roster=$(t ctl state | jq -er '.focused.id')
	pane=$(cli split "$roster" right -- /usr/bin/env -i PATH=/usr/bin:/bin TERM=xterm-256color 'PS1=fixture $ ' /bin/sh -i)
	cli move "$pane" left-of "$roster"
	cli focus "$roster"
	shot split-beside-shell
	cli close "$pane"
	# The project page and its last section on the phone, before the
	# session explorer and glimpse take over this window.
	t size 1280 860
	t theme dark
	scenario baseline
	t key 2
	t click '.ar-pbox .ar-pname'
	shot page-wide-dark
	t click '.ar-pg-title-field .sf-editor'
	t type 'Release desk'
	t click '.ar-pg-kind[title="Icon"]'
	t click '.ar-pg-symbol[title="Star"]'
	shot page-display-name
	t key escape
	t ctl phone on
	t size 390 844
	shot page-phone
	t ctl move 180 510
	t ctl wheel 0 2200
	shot page-phone-omp
	t click '.ar-pg-back'
	t ctl phone off
	t size 1280 860
	t click '[title="Agents"]'
	scenario empty
	matrix empty
	scenario calm
	matrix clear
	scenario baseline
	t key /
	t type zzzz-no-match
	t key enter
	matrix filtered
	t size 1280 860
	t click '.ar-row-x'
	t click '[title="Projects"]'
	# The first older-session button now belongs to quill-notes. Only
	# ledger-app's import.py has a real glimpse file in prototype/files.
	t click '.ar-pbox:has([title="Settings for ledger-app"]) .ar-pold'
	t click '.ar-ses-row.is-sel'
	matrix session
	t ctl move 600 180
	t ctl wheel 0 800
	shot native-session-files-landscape
	t size 1280 860
	t click '.ar-ses-file.is-glimpse[title$="/jobs/import.py"]'
	matrix glimpse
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
# Sentence-case proof: the main roster, settings pages, keys and new-agent flow.
# All state comes from the fixture; no message is sent and no folder is made.
if [ "${1:-}" = case ]; then
	start
	scenario baseline
	t theme dark
	case_shot() {
		if [ "$phone" = on ]; then t ctl phone on; fi
		shot "$1"
		t ctl phone off
	}
	for layout in wide-dark wide-light narrow phone side; do
		t ctl phone off
		phone=off
		case "$layout" in
			wide-dark) t size 1280 860; t theme dark; label=agents-wide-dark ;;
			wide-light) t size 1280 860; t theme light; label=agents-wide-light ;;
			narrow) t size 760 900; t theme dark; label=agents-760 ;;
			phone) t size 390 844; phone=on; label=phone-needs ;;
			side) t size 874 402; phone=on; label=phone-side-needs ;;
		esac
		t key 1
		case_shot "$label"
		t key 2
		case_shot "case-projects-$layout"
		t key 1
		t key '?'
		case_shot "case-keys-$layout"
		t key escape
		t key ,
		for page in 1 2 3; do
			t key "$page"
			case "$page" in 1) page_label=general ;; 2) page_label=replies ;; 3) page_label=areas ;; esac
			case_shot "settings-$page_label-$layout"
		done
		t key escape
		t key n
		case_shot "case-new-project-$layout"
		t key enter
		t type 'Tidy the release notes'
		case_shot "case-new-message-$layout"
		t key escape
	done
	t log
	exit
fi

start

# --- 1728 x 1050, dark and light: both views of the baseline -------------------
t size 1728 1050
t theme dark
scenario baseline
t key 1
shot agents-wide-dark
t key 2
shot projects-wide-dark
# The first available `N older ›` button opens that project's session explorer
# with its newest session's summary; esc closes it.
t click '.ar-pold'
shot projects-older
t key escape
t theme light
shot projects-wide-light
t key 1
shot agents-wide-light
t theme dark

# --- Layer chips: git in the header, a provider and forge a line under, repos --
t key 2
for chip in Branch 'Open tickets' 'Open pull' Repositories; do t click "[title^='$chip']"; done
shot projects-layers
t size 390 844
shot phone-projects-layers
t size 1728 1050
for chip in Branch 'Open tickets' 'Open pull' Repositories; do t click "[title^='$chip']"; done
t key 1

# --- Search: the kept filter, the one row's field on the phone, projects ----
t size 1280 860
t key /
t type ledger
t key enter
shot search-wide
t size 390 844
t key /
shot phone-search
t key enter
t key 2
t key /
shot phone-projects-search
t key escape
t key 1
t size 1728 1050

# --- Right-click menus (Tern draws them; `ctl click SEL right` opens one) ------
# A needs-you card's, then the projects view's agent line, project card and
# past session's line. A menu stays open for the shot; esc closes it.
menu_shot() { t ctl click "$1" right >/dev/null; sleep 0.5; shot "$2"; t key escape; sleep 0.3; }
t key 1
menu_shot '.ar-lane.is-needs .ar-card-title' menu-card
t key 2
menu_shot '.ar-prow' menu-project-line
menu_shot '.ar-pbox .ar-pname' menu-project-card
menu_shot '.ar-pbox .ar-ppast' menu-past-line
t key 1

# --- A folded project card (dark): a click on the second card's header folds it
# to the header, which counts what it hides; a second click unfolds it. Not
# the first card: the cursor is on its first line, and a fold would move it.
t key 2
click_edge '.ar-pbox.ar-ord-2 .ar-phead'
shot projects-folded
click_edge '.ar-pbox.ar-ord-2 .ar-phead'
t key 1

# --- Sheets (baseline, dark) ----------------------------------------------------
t key '?'
shot keys-sheet
t key escape
t key ,
shot settings-sheet
t theme light
shot settings-sheet-light
t theme dark
# Quick action 2 on the Replies page.
t key 2
t key down
t key enter
t key tab
shot settings-quick
t key escape
t key escape
sleep 1.5
t key r
shot restart-sheet
t key escape
# Only a working agent asks before closing. An idle one now offers Undo.
t click '.ar-lane.is-working .ar-card-head'
t key x
shot close-sheet
t key escape
t click '.ar-lane.is-working .ar-card-head'
t key i
shot interrupt-sheet
t key escape
t key h
t key n
shot new-agent-sheet
t key enter
t type 'Tidy the release notes'
shot new-agent-message
t key escape

# --- States (1728 x 1050, dark) -------------------------------------------------
scenario huge
shot long-question
scenario busy3
shot busy-3
scenario busy6
shot busy-6
# The rail: the palette scenario (every tone in one roster), MAILROOM's card
# (three requests of different groups) open, in the default signal palette.
scenario palette
sleep 1.5
open_title MAILROOM
shot agents-rail
# Two agents Tern no longer draws (`not drawn`): TOUCH's card open, with its
# note and restart where the reply field would be, then its restart sheet.
scenario undrawn
open_title TOUCH
shot undrawn
t key r
shot undrawn-sheet
t key escape
# Closed-window agents: search window 2 so its rows show with all_windows off,
# then open the bring sheet of its working agent.
scenario background
t key /
t type window:2
t key enter
shot background
t click ".ar-lane.is-working .ar-card.is-background [title^='Bring here']"
shot background-sheet
t key escape
t key /
t key escape
scenario calm
shot all-clear
scenario empty
shot empty
scenario baseline
sleep 3
scenario error
toast_shot error
scenario noquestion
open_title LEDGER
shot no-question
scenario otherwindow
shot other-window
# A code block's head (0.185.0): the baseline's LEDGER card, its text scrolled
# until the bash block (copy and run icons) sits in the top half of the box.
scenario baseline
open_title LEDGER
box=$(t ctl tree "[data-role='ar-card-text']" | jq -c '.nodes[0].rect')
t ctl move "$(jq -n "$box | .[0] + 200")" "$(jq -n "$box | .[1] + 100")" >/dev/null
for _ in $(seq 1 30); do
	jq -e -n "$(t ctl tree '.ar-card.is-open .ar-code' | jq '.nodes[-1].rect[1]') < ($box | .[1] + .[3] / 2)" >/dev/null && break
	t ctl wheel 0 120 >/dev/null
	sleep 0.3
done
t ctl move 1700 1000 >/dev/null
shot code-block

# --- Lane layouts (dark) --------------------------------------------------------
# Lean has no parked agents; quiet is all clear with nothing working.
scenario lean
shot agents-lean
quiet_roster
shot quiet
scenario baseline

# --- A dialog answered in omp's drawer on its card (1728 x 1050, dark) ---------
dialog_wide

# --- 1200 x 860: three columns (needs you, working, idle) ------------------------
scenario baseline
t size 1200 860
t key 1
shot agents-1200

# --- 1000 x 800: two stacks; with two lanes, a column each -----------------------
t size 1000 800
t key 1
shot agents-1000
t key 2
shot projects-1000
t key 1
scenario pair
shot pair-1000
quiet_roster
shot quiet-1000
scenario baseline

# --- 760 x 900: needs you above working, beside idle -----------------------------
t size 760 900
t key 1
shot agents-760
t key 2
shot projects-760

# --- 390 x 844: the phone layout (desktop renderer; real touch is untested) -----
t size 390 844
t key 1
t key escape
shot phone-needs
# The one row's holds: the lanes no tap reaches, and the view switch's rare
# items (other windows, settings, the other thumb).
hold_shot '.ar-row-lane' phone-hold-lanes
hold_shot '.ar-row-views' phone-hold-views
# The same field becomes the filter, then the message.
t key n
shot phone-new-agent
t key enter
t type 'Tidy the release notes'
shot phone-new-agent-message
t size 390 464
shot phone-new-agent-keyboard
t size 390 844
t key escape
t key escape # The form can restore an open card; close it before the tap below.
# A tap opens the lane's first card that is not a crew in the carousel's place
# (the baseline's first card is a crew since 0.67.0: an open crew has no reply
# field for the next step, and its header is not `.ar-card-head`).
sleep 0.3
t click '.ar-lane.is-needs .ar-card:not(.ar-crew) .ar-card-head'
shot phone-open
# A tap on the reply field: the card takes the lane but the next card's
# header, and the start-an-agent field goes while the field has the keys.
t click '.ar-card.is-open .ar-reply .sf-editor'
shot phone-reply
# The iOS keyboard leaves about 390 x 460: the reply field and its send button
# stay in view as it opens and as text comes in (the draft is cleared after).
t size 390 464
# The field holds omp's guess: the × clears it before the draft is typed.
t click '.ar-card.is-open .ar-reply-clear'
t type 'migrate tonight, after the export'
shot phone-keyboard
t key cmd+a
t key backspace
t key escape
t size 390 844
# A tap on the dialog card: the card before it shows its header alone above it.
t click '.ar-card.is-needs.is-dialog .ar-card-main'
shot phone-second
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
# The left thumb: the row and the rail mirrored, from the view switch's hold.
hold_row '.ar-row-views' 'Left thumb'
shot phone-left-thumb
hold_row '.ar-row-views' 'Right thumb'
# TOUCH, which Tern no longer draws, open in the carousel: its restart. The
# new scenario's list lands a moment after the switch, so the tap waits.
scenario undrawn
sleep 1.5
t key escape
sleep 1
open_title TOUCH
shot phone-undrawn
# The view switch's closed-window row searches for its agents, even with
# all_windows off. Show its working row in the working lane.
scenario background
sleep 1.5
hold_row '.ar-row-views' 'Window 2 is closed'
t key enter # Keep the filter and give the lane toggle back its tap.
lane working
shot phone-background
t click '.ar-row-x'
scenario baseline
lane working
shot phone-working
t key 2
t ctl move 180 460
t ctl wheel 0 -2400
sleep 0.8
shot phone-projects
click_edge '.ar-pbox.ar-ord-2 .ar-phead'
shot phone-projects-folded
click_edge '.ar-pbox.ar-ord-2 .ar-phead'
t click '.ar-row-views'
hold_row '.ar-row-views' 'Settings'
shot phone-settings
t key escape
sleep 3
scenario error
toast_shot phone-error
scenario baseline

# --- 874 x 402: a phone on its side (the 500 px-high block) ----------------------
t size 874 402
scenario busy6
t key 1
lane needs
# The click must land before esc closes the card it opens; a click on an open
# card's header would close it.
sleep 1
t key escape
shot phone-side-needs
t click '.ar-lane.is-needs .ar-card-main'
shot phone-side-open
for _ in 1 2; do t key l; done
shot phone-side-idle
t key ,
shot phone-side-settings
t key escape
scenario baseline

# --- A reply draft (last: the draft stays in the block) -------------------------
t size 1728 1050
t key 1
# The phone step left the cursor in the working lane. The needs lane's first
# card that is not a crew (the crew, the queue head, holds a dialog) is opened
# by a tap; its field holds omp's guess at the reply (its prediction).
t key h
t key h
t key h
t click '.ar-lane.is-needs .ar-card:not(.ar-crew) .ar-card-head'
t key tab
shot reply-guess
# The × empties it; the typed draft is then plain text.
t click '.ar-card.is-open .ar-reply-clear'
t type 'yes, go ahead with the first path'
shot reply-draft
# An image in the draft: a pasted one is saved under /tmp/simul and
# named with an `@` mention (a paste needs the Mac's clipboard, so the shot
# types the mention of a copy of a fixture logo instead).
mkdir -p /tmp/simul
cp "$here/prototype/logos/ledger-app.png" /tmp/simul/shot-ledger.png
t type ' @/tmp/simul/shot-ledger.png'
shot reply-image
# A working agent's empty field holds stop in the send's slot.
t key escape
t key l
t key tab
shot reply-stop
# A working agent's send asks how omp takes the text.
t type 'use the cached index'
t key Meta+Enter
shot reply-modes
t key escape

# --- Projects: a card opened in place, the shared composer, a resume ---------
# These start a stub agent in the fixture (no real omp), so they come last.
t key escape
t key 2
# A tap on a line opens that agent's card in the project card; the view stays.
t click '.ar-prow'
shot projects-open
t key escape
# The plus opens step 2 of the shared form, before any agent starts. Its title
# names it: the project page's icon before it is an `is-plus` button too.
t click ".ar-ibtn[title^='New agent in']"
t type 'start with the export'
shot projects-new-agent
t key cmd+enter
sleep 6
# A tap on a past session's line resumes it: a line with a spinner and
# `resuming` at the top of the card until the stub agent is listed (the fixture
# lists it 5 s later), so this one is shot at once.
t click '.ar-ppast'
sleep 0.8
t shot "$OUT/projects-resuming.png"
sleep 0.3
t shot "$OUT/projects-resuming.png"
sleep 6
t size 390 844
t key 2
t click '.ar-prow'
shot phone-projects-open
t key escape
t click ".ar-ibtn[title^='New agent in']"
t type 'start with the export'
shot phone-projects-new
t key cmd+enter
sleep 2
t size 874 402
t key 2
t click '.ar-prow'
shot phone-side-projects
# --- All windows (the `all_windows` setting, off by default): the baseline and
# window 2's whole list, merged into the roster. The same setting includes
# closed windows; turn it on from the sheet.
t size 1728 1050
t theme dark
t key 1
scenario windows
t key ,
sleep 0.5
shot settings-windows-off
# Turn on the all-windows row.
set_switch 'List the agents of every Tern window'
sleep 2
shot settings-windows-on
t key escape
sleep 4
shot windows-wide-dark
t key 2
shot windows-projects
t key 1
t size 390 844
shot phone-windows

# --- The carousel (0.52.0): busy6's third card open between the headers of
# the cards around it, then the quiet setting on, then a
# line of a project card open in place, the card's other lines faded by
# distance. (The loop pair's open tail went with the loop pairs: crews hold
# them since 0.67.0.)
t size 1728 1050
scenario busy6
t key escape
t click '.ar-lane.is-needs .ar-card:nth-child(3) .ar-card-main'
shot carousel-wide
t key ,
sleep 0.5
# The quiet-carousel row.
set_switch 'Quiet carousel'
t key escape
shot carousel-quiet
t key ,
sleep 0.5
set_switch 'Quiet carousel'
t key escape
scenario baseline
t key escape
t key 2
t click '.ar-pbox .ar-prow'
shot projects-carousel
t key escape
t key 1

# --- Lane move: a quick action moves the open fixture card into working -----
# (Tern 0.9.27: its layout transition glides the keyed card across the lanes).
t size 1280 860
t click '[title="Agents"]'
scenario baseline
t key escape
t ctl move 100 220
t ctl wheel 0 -2000
sleep 0.3
t click '.ar-lane.is-needs .ar-card:not(.ar-crew) .ar-card-head'
shot lane-move-before
t click '.ar-card.is-open .ar-qa-scroll .ar-quick:first-child'
shot lane-move-after

printf 'Screenshots: %s/*.png\n' "$OUT"
