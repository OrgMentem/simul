#!/bin/bash
# Capture only the synthetic roster in one disposable /tmp sandbox.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
SB=$HOME/@dev/tern-plugins/tools/tern-sandbox
NAME=phone
OUT=$here/docs
export AGENT_RADAR_FIXTURE=1
t() { "$SB" --plugin "$here" "$NAME" "$@"; }
# Shared actions cross the window poll (1 s) and the roster timer (250 ms).
shot() { sleep 3; t ctl tree >/dev/null; t shot "$OUT/$1.png"; sleep 0.3; t shot "$OUT/$1.png"; }
mkdir -p "$OUT"
trap 't stop >/dev/null 2>&1 || true' EXIT
trap 'exit 130' INT TERM
t stop >/dev/null 2>&1 || true
t start
t size 1280 860
t theme dark
sleep 2
shot roster-wide-dark
t theme light
shot roster-wide-light
t theme dark
t size 760 900
shot roster-narrow
t size 1280 860
t type '?'
shot keys-sheet
t key escape
t type ','
shot settings-sheet
t key escape
sleep 1.5
t type r
shot restart-sheet
t key escape
sleep 1
t ctl plugins run plugin.agent-radar.fixture-error
sleep 2
shot error-dock
t ctl plugins run plugin.agent-radar.fixture-error
sleep 1.5
t size 390 844
shot phone-roster
t click '.ar-ibtn:not(.is-keys)'
shot phone-settings
t click '.ar-sheet-footer .ar-button'
sleep 1.5
t click '.ar-hint-restart'
shot phone-restart
t click '.ar-sheet-footer .ar-button:not(.is-primary)'
shot phone-cancelled
t click '.ar-hint-keys'
shot phone-actions
t click '.ar-sheet-footer .ar-button'
sleep 1.5
t ctl plugins run plugin.agent-radar.fixture-empty
shot phone-empty
t ctl plugins run plugin.agent-radar.fixture-empty
sleep 1.5
t ctl plugins run plugin.agent-radar.fixture-error
sleep 1.5
shot phone-error
t ctl plugins run plugin.agent-radar.fixture-error
printf 'Screenshots: %s/*.png\n' "$OUT"
