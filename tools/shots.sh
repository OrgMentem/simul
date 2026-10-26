#!/bin/bash
# Capture only the synthetic roster in one disposable /tmp sandbox.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
SB=$HOME/@dev/tern-plugins/tools/tern-sandbox
NAME=radar-shots
OUT=$here/docs
export AGENT_RADAR_FIXTURE=1
t() { "$SB" --plugin "$here" "$NAME" "$@"; }
shot() { sleep 0.6; t shot "$OUT/$1.png"; }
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
printf 'Screenshots: %s/*.png\n' "$OUT"
