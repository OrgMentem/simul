#!/bin/bash
# How the bar script (connectors/sketchybar/plugins/simul.sh) renders the pill.
# tests/bar.test.sh covers its files (the markers map, the problem notes, the
# modes); this test covers what it draws and when.
#
# The pill is rendered by one jq decision tree over attention.json, so each arm
# is a claim:
#   * a missing file, a foreign schema, `live` false, an empty queue, or an
#     `at` older than STALE_AFTER hides the pill;
#   * the colour matrix: amber, red (last quarter of the ttl) and cold grey
#     dots, each faded when `seen`; a line drains with its remaining fraction;
#   * LINES_MAX lines, then COLD_MAX dots, and "+n" for the agents left out;
#   * the name is the agent you are on while Tern is in front, else the head;
#     the front app is lsappinfo's, asked under the lock, so a stale $INFO from
#     an older front_app_switched handler loses to it (INFO stands in only when
#     lsappinfo cannot answer, and a lsappinfo still catching up is waited for);
#     a title replaces the project only when another warm agent shares it; a
#     long name is cut; private-use glyphs are dropped; a red name shows its
#     minutes;
#   * the wake timer (update_freq) follows the next visible change, one case
#     per arm;
#   * the shown flag is the retry latch: a failed hide leaves it, a client that
#     exits 0 without applying the hide leaves it too (only the bar's own
#     drawing state confirms), the retry clears it, and the layout trigger
#     fires only on a shape change;
#   * renders are serialised, so an older render that read the file first
#     cannot publish after a newer one, and a lock held past SIMUL_LOCK_WAIT
#     makes a render skip.
# sketchybar and lsappinfo are stubs, and the fixtures use deadlines relative
# to the real clock, which the script reads itself.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/simul-tests.XXXXXX")"
holder_pid=""
cleanup() {
    if [[ -n "$holder_pid" ]]; then
        kill "$holder_pid" 2>/dev/null || true
        wait "$holder_pid" 2>/dev/null || true
    fi
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

failures=0
ok() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s: %s\n' "$1" "$2" >&2; failures=$((failures + 1)); }
check() { # check <name> <expected> <actual>
    if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1" "expected '$2', got '$3'"; fi
}

AMBER=0xfff5a524 RED=0xfff3727f GREY=0xff7b8496 DOT=0xff4a4f5a
AMBER_SEEN=0x59f5a524 RED_SEEN=0x59f3727f DOT_SEEN=0x804a4f5a

HOME="$TMP_DIR/home"
BIN_DIR="$TMP_DIR/bin"
mkdir -p "$HOME" "$BIN_DIR"
# The script runs as shipped; SKETCHYBAR names the stub.
SOURCE="$ROOT/connectors/sketchybar/plugins/simul.sh"

# sketchybar applies a call when it logs it: an optional hold (FIRST call only,
# claimed through $HOLD_READY) comes BEFORE the log line, so the log order is
# the order in which the bar would have applied the calls. FAIL_ON makes a call
# whose arguments contain that word exit 1, without logging it. The bar's
# drawing state for `simul` lives in $BAR_STATE (absent means on): a `--set
# simul drawing=X` applies it and `--query` reports it, except that NOOP_APPLY
# models a client that exits 0 without the command reaching the bar, and
# QUERY_FAIL a bar that does not answer.
cat >"$BIN_DIR/sketchybar" <<'STUB'
#!/bin/bash
if [[ "${1:-}" == "--query" ]]; then
    [[ -z "${QUERY_FAIL:-}" ]] || exit 1
    printf '{"geometry":{"drawing":"%s"}}\n' "$(cat "$BAR_STATE" 2>/dev/null || echo on)"
    exit 0
fi
if [[ -n "${FAIL_ON:-}" && " $* " == *" $FAIL_ON "* ]]; then
    exit 1
fi
if [[ -n "${HOLD_READY:-}" && "${1:-}" == "--set" ]] && ( set -C; : >"$HOLD_READY" ) 2>/dev/null; then
    while [[ ! -e "$HOLD_GATE" ]]; do /bin/sleep 0.02; done
fi
{ printf 'CALL\n'; printf '%s\n' "$@"; } >>"$SKETCHYBAR_LOG"
if [[ -z "${NOOP_APPLY:-}" ]]; then
    expect="" item=""
    for arg in "$@"; do
        if [[ "$arg" == --* ]]; then
            expect=""; [[ "$arg" == --set ]] && expect=item
        elif [[ "$expect" == item ]]; then
            item="$arg"; expect=props
        elif [[ "$expect" == props && "$item" == simul && "$arg" == drawing=* ]]; then
            printf '%s\n' "${arg#drawing=}" >"$BAR_STATE"
        fi
    done
fi
STUB
# lsappinfo: `front` prints an ASN, `info -only name` prints the quoted name:
# $FRONT_APP, or, when $FRONT_APP_SEQ names a file of names, its next line per
# call (the last one repeats), as a lsappinfo that is still catching up.
cat >"$BIN_DIR/lsappinfo" <<'STUB'
#!/bin/bash
case "${1:-}" in
    front) printf 'ASN:0x0-0x1:\n' ;;
    info)
        name="${FRONT_APP:-}"
        if [[ -n "${FRONT_APP_SEQ:-}" ]]; then
            n=$(cat "$FRONT_APP_SEQ.n" 2>/dev/null || echo 0)
            name=$(sed -n "$((n + 1))p" "$FRONT_APP_SEQ")
            [[ -n "$name" ]] || name=$(tail -n 1 "$FRONT_APP_SEQ")
            echo $((n + 1)) >"$FRONT_APP_SEQ.n"
        fi
        printf '"%s" ASN:0x0-0x1:\n' "$name"
        ;;
esac
STUB
chmod +x "$BIN_DIR/sketchybar" "$BIN_DIR/lsappinfo"

SKETCHYBAR_LOG="$TMP_DIR/sketchybar.log"
BAR_STATE="$TMP_DIR/bar-state"
export HOME SKETCHYBAR_LOG BAR_STATE
export SKETCHYBAR="$BIN_DIR/sketchybar" SIMUL_LSAPPINFO="$BIN_DIR/lsappinfo"
export PATH="$BIN_DIR:$PATH"

case_number=0
new_case() {
    case_number=$((case_number + 1))
    XDG_STATE_HOME="$TMP_DIR/xdg-$case_number"
    SIMUL_STATE="$TMP_DIR/simul-$case_number"
    export XDG_STATE_HOME SIMUL_STATE
    STATE_DIR="$XDG_STATE_HOME/sketchybar"
    FLAG="$STATE_DIR/simul-shown"
    mkdir -p "$STATE_DIR" "$SIMUL_STATE"
    : >"$SKETCHYBAR_LOG"
    rm -f "$BAR_STATE"
}

NOW=0
tick() { NOW=$(date +%s); }
# put_state <queue-json> [active] [at-offset]: a live schema-3 file whose `at`
# is $NOW + offset (default now).
put_state() {
    tick
    local at=$(( NOW + ${3:-0} ))
    printf '{"schema":3,"live":true,"at":%s,"active":%s,"queue":%s}\n' \
        "$at" "${2:-null}" "$1" >"$SIMUL_STATE/attention.json"
}
# agent <pane> <project> <deadline-offset|none> [extra-json-fields]
agent() {
    local deadline=null
    [[ "$3" == none ]] || deadline=$(( NOW + $3 ))
    printf '{"pane":%s,"project":"%s","deadline":%s,"ttl":1000%s}' "$1" "$2" "$deadline" "${4:+,$4}"
}
join() { local IFS=,; printf '[%s]' "$*"; }

run_simul() { # run_simul [SENDER] [INFO]
    SENDER="${1:-routine}" INFO="${2:-}" /bin/bash "$SOURCE" >"$TMP_DIR/simul.out" 2>"$TMP_DIR/simul.err"
}
# prop <item> <key>: the last value of <key>= set on <item>, or MISSING.
prop() {
    awk -v item="$1" -v key="$2" '
        $0 == "--set" { getline cur; next }
        /^--/ { cur = ""; next }
        cur == item && index($0, key "=") == 1 { v = substr($0, length(key) + 2); found = 1 }
        END { if (found) print v; else print "MISSING" }
    ' "$SKETCHYBAR_LOG"
}
logged() { grep -Fxc -- "$1" "$SKETCHYBAR_LOG" || true; }
flag() { if [[ -e "$FLAG" ]]; then cat "$FLAG"; else printf 'NONE'; fi; }
# wake_near <name> <expected-wake> <actual> <elapsed>: the fixture was written
# `elapsed` seconds before the script read its clock, so every seconds-until
# value is up to that much smaller than computed from the fixture; one more
# second covers the ceil.
wake_near() {
    if [[ "$3" =~ ^[0-9]+$ ]] && (( $3 >= $2 - $4 - 1 && $3 <= $2 + 1 )); then
        ok "$1"
    else
        fail "$1" "expected $2 (down to $(( $2 - $4 - 1 )) after ${4}s), got '$3'"
    fi
}

# ── hidden: no file, no calls, no flag ──────────────────────────────
new_case
run_simul
check "no file draws nothing" "0" "$(grep -c . "$SKETCHYBAR_LOG" || true)"
check "no file leaves no flag" "NONE" "$(flag)"

# ── hidden: invalid states hide a drawn pill ────────────────────────
# Each starts with the flag set, as when the pill is on screen.
expect_hidden() { # expect_hidden <name>
    check "$1 hides the pill" "off" "$(prop simul drawing)"
    check "$1 stops the timer" "0" "$(prop simul update_freq)"
    check "$1 clears the flag" "NONE" "$(flag)"
    check "$1 sends one layout trigger" "1" "$(logged showy_quota_layout)"
}
invalid_case() { # invalid_case <name> <json-line>
    new_case
    printf 'x|1|0|false' >"$FLAG"
    tick
    printf '%s\n' "$2" >"$SIMUL_STATE/attention.json"
    run_simul
    expect_hidden "$1"
}
tick
A="$(agent 1 alpha 500)"
invalid_case "a foreign schema" "{\"schema\":1,\"live\":true,\"at\":$NOW,\"queue\":[$A]}"
invalid_case "live false" "{\"schema\":3,\"live\":false,\"at\":$NOW,\"queue\":[$A]}"
invalid_case "an empty queue" "{\"schema\":3,\"live\":true,\"at\":$NOW,\"queue\":[]}"
invalid_case "a stale at" "{\"schema\":3,\"live\":true,\"at\":$(( NOW - 300 )),\"queue\":[$A]}"
invalid_case "a missing at" "{\"schema\":3,\"live\":true,\"queue\":[$A]}"
invalid_case "malformed JSON" "{not json"

# ── colour matrix and line height ───────────────────────────────────
# Queue order: warm lines first (amber, amber seen, red, red seen, unknown
# deadline), then the cold dots (plain, seen). 600 s of a 1000 s ttl is a 60 %
# line (3 + 15 * 0.6 = 12); 200 s is inside the last quarter and draws 6.
new_case
tick
put_state "$(join \
    "$(agent 1 amber 600)" \
    "$(agent 2 amberseen 600 '"seen":true')" \
    "$(agent 3 red 200)" \
    "$(agent 4 redseen 200 '"seen":true')" \
    "$(agent 5 unknown none)" \
    "$(agent 6 cold -5)" \
    "$(agent 7 coldseen -5 '"seen":true')")"
run_simul
check "an amber line is amber" "$AMBER" "$(prop simul.m0 label.background.color)"
check "an amber line drains with its fraction" "12" "$(prop simul.m0 label.background.height)"
check "a seen amber line is faded" "$AMBER_SEEN" "$(prop simul.m1 label.background.color)"
check "a red line is red" "$RED" "$(prop simul.m2 label.background.color)"
check "a red line drains with its fraction" "6" "$(prop simul.m2 label.background.height)"
check "a seen red line is faded" "$RED_SEEN" "$(prop simul.m3 label.background.color)"
check "an unknown deadline is a full amber line" "$AMBER" "$(prop simul.m4 label.background.color)"
check "an unknown deadline is full height" "18" "$(prop simul.m4 label.background.height)"
check "a cold agent is a dot" "$DOT" "$(prop simul.m5 label.background.color)"
check "a cold dot is the stub height" "3" "$(prop simul.m5 label.background.height)"
check "a seen cold dot is faded" "$DOT_SEEN" "$(prop simul.m6 label.background.color)"
check "unused markers are hidden" "off" "$(prop simul.m7 drawing)"
check "no overflow hides the +n label" "off" "$(prop simul.more drawing)"
check "the shape is recorded" "amber|7|0|false" "$(flag)"
check "appearing sends one layout trigger" "1" "$(logged showy_quota_layout)"
# The same snapshot again changes no shape, so it plans no layout.
: >"$SKETCHYBAR_LOG"
run_simul
check "an unchanged shape sends no layout trigger" "0" "$(logged showy_quota_layout)"
check "an unchanged shape is still drawn" "on" "$(prop simul drawing)"

# ── overflow: LINES_MAX lines, COLD_MAX dots, "+n" for the rest ─────
new_case
tick
queue=()
for pane in 1 2 3 4 5 6 7 8; do queue+=("$(agent "$pane" warm$pane 600)"); done
for pane in 11 12 13 14; do queue+=("$(agent "$pane" cold$pane -5)"); done
put_state "$(join "${queue[@]}")"
run_simul
check "the sixth line is drawn" "on" "$(prop simul.m5 drawing)"
check "lines past LINES_MAX are left out and dots follow the lines" "$DOT" "$(prop simul.m6 label.background.color)"
check "dots stop at COLD_MAX" "$DOT" "$(prop simul.m8 label.background.color)"
check "the left-out agents are counted" "+3" "$(prop simul.more label)"
check "the overflow label is drawn" "on" "$(prop simul.more drawing)"
check "the shape counts the markers and the overflow" "warm1|9|3|false" "$(flag)"

# ── name: the agent you are on in Tern, else the head ───────────────
new_case
tick
put_state "$(join "$(agent 1 head 600)" "$(agent 2 onme 200)")" 2
FRONT_APP=Tern run_simul front_app_switched Tern
check "in Tern the pill is named for the active agent" "onme" "$(prop simul icon)"
check "the active agent's colour follows its name" "$RED" "$(prop simul icon.color)"
check "a red name shows its minutes" "4m" "$(prop simul label)"
check "a red name shows the label" "on" "$(prop simul label.drawing)"
check "the active marker has the outline" "1" "$(prop simul.m1 label.background.border_width)"
check "the other markers have none" "0" "$(prop simul.m0 label.background.border_width)"
: >"$SKETCHYBAR_LOG"
FRONT_APP=Safari run_simul front_app_switched Safari
check "outside Tern the pill is named for the head" "head" "$(prop simul icon)"
check "the head's colour is amber" "$AMBER" "$(prop simul icon.color)"
check "a warm name shows no minutes" "off" "$(prop simul label.drawing)"
check "the active marker keeps its outline outside Tern" "1" "$(prop simul.m1 label.background.border_width)"
# lsappinfo is asked under the lock for every event. $INFO on front_app_switched
# is the app one event announced, so an older handler that takes the lock last
# carries a stale one; it only stands in when lsappinfo cannot answer.
: >"$SKETCHYBAR_LOG"
FRONT_APP=Tern run_simul system_woke
check "another event takes the front app from lsappinfo" "onme" "$(prop simul icon)"
: >"$SKETCHYBAR_LOG"
FRONT_APP=Safari run_simul system_woke
check "lsappinfo naming another app names the head" "head" "$(prop simul icon)"
: >"$SKETCHYBAR_LOG"
FRONT_APP=Safari run_simul front_app_switched Tern
check "a stale INFO naming Tern loses to lsappinfo naming Safari" "head" "$(prop simul icon)"
: >"$SKETCHYBAR_LOG"
FRONT_APP=Tern run_simul front_app_switched Safari
check "a stale INFO naming Safari loses to lsappinfo naming Tern" "onme" "$(prop simul icon)"
: >"$SKETCHYBAR_LOG"
FRONT_APP='' run_simul front_app_switched Tern
check "INFO stands in when lsappinfo cannot answer" "onme" "$(prop simul icon)"
# Right after a switch lsappinfo can still name the previous app: wait for it to
# agree with INFO instead of trusting the lag.
: >"$SKETCHYBAR_LOG"
printf 'Safari\nSafari\nTern\n' >"$TMP_DIR/front.seq"
rm -f "$TMP_DIR/front.seq.n"
FRONT_APP_SEQ="$TMP_DIR/front.seq" run_simul front_app_switched Tern
check "a lsappinfo still catching up to INFO is waited for" "onme" "$(prop simul icon)"

new_case
tick
put_state "$(join "$(agent 1 head 600)" "$(agent 2 onme 600)")"
FRONT_APP=Tern run_simul front_app_switched Tern
check "in Tern with no active agent the pill is named for the head" "head" "$(prop simul icon)"

new_case
tick
put_state "$(join "$(agent 9 gone -5)" "$(agent 1 warm 600)")" 9
FRONT_APP=Tern run_simul front_app_switched Tern
check "a cold active agent names the pill" "gone" "$(prop simul icon)"
check "a cold name is grey" "$GREY" "$(prop simul icon.color)"

# A title replaces the project only when another warm agent shares it.
new_case
tick
put_state "$(join "$(agent 1 shared 600 '"title":"first"')" "$(agent 2 shared 600 '"title":"second"')")"
run_simul
check "agents sharing a project are told apart by title" "first" "$(prop simul icon)"
new_case
tick
put_state "$(join "$(agent 1 shared 600 '"title":"first"')" "$(agent 2 shared -5 '"title":"second"')")"
run_simul
check "a cold agent in the same project does not force the title" "shared" "$(prop simul icon)"

# Names are cut at 16 characters; private-use glyphs are dropped.
new_case
tick
put_state "$(join "$(agent 1 abcdefghijklmnopqrstuvwxyz 600)")"
run_simul
check "a long name is cut with an ellipsis" "abcdefghijklmnop…" "$(prop simul icon)"
new_case
tick
put_state "$(join "$(agent 1 '\ue000\uf8ffalpha' 600)")"
run_simul
check "private-use glyphs are dropped from the name" "alpha" "$(prop simul icon)"
new_case
tick
put_state "$(join "$(agent 1 '' 600)")"
run_simul
check "an empty project is named agent" "agent" "$(prop simul icon)"

# ── wake timer: one case per arm ────────────────────────────────────
wake_case() { # wake_case <name> <expected> <active> <at-offset> <agent>...
    local name="$1" want="$2" active="$3" at_offset="$4"
    shift 4
    new_case
    tick
    local queue=() spec
    for spec in "$@"; do queue+=("$(eval "agent $spec")"); done
    put_state "$(join "${queue[@]}")" "$active" "$at_offset"
    run_simul front_app_switched Safari
    wake_near "$name" "$want" "$(prop simul update_freq)" "$(( $(date +%s) - NOW ))"
}
# at = now - 100, no deadline: only the file going stale (at + 181 - now) wakes.
wake_case "the timer wakes for the file going stale" 81 null -100 "1 stale none"
# 280 s left of 1000: the cache turns red (left - ttl/4) in 30 s, before the
# line loses a point (46.7 s) or the cache goes cold (280 s).
wake_case "the timer wakes for the cache turning red" 30 null 0 "1 red 280"
# No ttl: only the deadline itself can change what is drawn.
wake_case "the timer wakes for the cache turning cold" 40 null 0 "1 cold 40 '\"ttl\":null'"
# 230 s left, named agent red: its minutes tick down at left - (ceil(left/60)-1)*60
# = 50 s, before the line loses a point (63 s).
wake_case "the timer wakes for the named agent's minutes" 50 1 0 "1 minutes 230"
# A full line loses its first point after (left - 966.7) of a 1000 s ttl: 33 s.
wake_case "the timer wakes for a line losing a point" 33 null 0 "1 drain 1000"
wake_case "a pill with only cold agents still wakes for the file going stale" 181 null 0 "1 cold -5"

# ── the shown flag is the retry latch for a failed hide ─────────────
new_case
printf 'x|1|0|false' >"$FLAG"
tick
printf '{"schema":3,"live":false,"at":%s,"queue":[]}\n' "$NOW" >"$SIMUL_STATE/attention.json"
rc=0
FAIL_ON=update_freq=0 run_simul || rc=$?
check "a failed hide is not a failure of the plugin" "0" "$rc"
check "a failed hide keeps the flag" "x|1|0|false" "$(flag)"
check "a failed hide sends no layout trigger" "0" "$(logged showy_quota_layout)"
run_simul
check "the next event retries the hide" "off" "$(prop simul drawing)"
check "a delivered hide clears the flag" "NONE" "$(flag)"
check "a delivered hide sends the layout trigger" "1" "$(logged showy_quota_layout)"
: >"$SKETCHYBAR_LOG"
run_simul
check "a hidden pill with no flag sends no call" "0" "$(grep -c . "$SKETCHYBAR_LOG" || true)"

# A client can exit 0 after a failed send, so only the bar's own drawing state
# proves the hide: a client that applies nothing, or a bar that does not answer
# the query, keeps the flag, and the next event retries.
new_case
printf 'x|1|0|false' >"$FLAG"
tick
printf '{"schema":3,"live":false,"at":%s,"queue":[]}\n' "$NOW" >"$SIMUL_STATE/attention.json"
rc=0
NOOP_APPLY=1 run_simul || rc=$?
check "a hide the bar never applied is not a failure of the plugin" "0" "$rc"
check "a client that exits 0 without applying keeps the flag" "x|1|0|false" "$(flag)"
check "a client that exits 0 without applying sends no layout trigger" "0" "$(logged showy_quota_layout)"
check "the hide was attempted" "off" "$(prop simul drawing)"
check "an unconfirmed hide keeps the timer on to try again" "5" "$(prop simul update_freq)"
QUERY_FAIL=1 run_simul
check "an unanswered drawing query keeps the flag" "x|1|0|false" "$(flag)"
run_simul
check "the next event confirms the hide and clears the flag" "NONE" "$(flag)"
check "a confirmed hide sends the layout trigger" "1" "$(logged showy_quota_layout)"

# ── renders are serialised ──────────────────────────────────────────
# R1 reads the old file and is held before it publishes. R2 starts and waits
# on the lock; the queue then changes again while it waits. Serialised, R2
# reads the file only after it takes the lock, so it draws the newest queue,
# and it publishes after R1. A lock around the publish alone would draw the
# queue R2 read before it waited.
new_case
tick
put_state "$(join "$(agent 1 oldproject 600)")"
HOLD_READY="$TMP_DIR/hold.ready"
HOLD_GATE="$TMP_DIR/hold.gate"
rm -f "$HOLD_READY" "$HOLD_GATE"
export HOLD_READY HOLD_GATE
SENDER=simul_changed /bin/bash "$SOURCE" >/dev/null 2>&1 &
first_render=$!
for _ in $(seq 1 500); do [[ -e "$HOLD_READY" ]] && break; /bin/sleep 0.02; done
put_state "$(join "$(agent 1 newproject 600)")"
SENDER=simul_changed /bin/bash "$SOURCE" >/dev/null 2>&1 &
second_render=$!
# R2 waits on the lock while R1 is held: still running after a pause in which
# an unserialised R2 would have finished.
/bin/sleep 0.5
check "the second render waits on the first one's lock" "yes" "$(kill -0 "$second_render" 2>/dev/null && echo yes || echo no)"
put_state "$(join "$(agent 1 newestproject 600)")"
: >"$HOLD_GATE"
wait "$first_render" "$second_render" || true
unset HOLD_READY HOLD_GATE
check "the waiting render reads the file only once it holds the lock" "newestproject" "$(prop simul icon)"
check "both renders published" "2" "$(grep -Fxc 'simul' "$SKETCHYBAR_LOG" || true)"
check "the newest shape is the one recorded" "newestproject|1|0|false" "$(flag)"

# ── a lock held past SIMUL_LOCK_WAIT makes a render skip ─────────────
new_case
tick
put_state "$(join "$(agent 1 alpha 600)")"
# The holder takes the lock as the script does, then becomes a long sleep that
# keeps the descriptor (and so the lock).
/bin/bash -c 'exec 9>>"$1" && /usr/bin/perl -MFcntl=:flock -e "open(my \$f, \">&=\", 9) or exit 2; flock(\$f, LOCK_EX | LOCK_NB) or exit 3" && exec /bin/sleep 300' _ "$STATE_DIR/simul.render-lock" &
holder_pid=$!
/bin/sleep 0.3
rc=0
SIMUL_LOCK_WAIT=1 /bin/bash "$SOURCE" >"$TMP_DIR/simul.out" 2>"$TMP_DIR/simul.err" || rc=$?
check "a held lock is a successful skip" "0" "$rc"
check "a held lock draws nothing" "0" "$(grep -c . "$SKETCHYBAR_LOG" || true)"
check "a held lock records no shape" "NONE" "$(flag)"
check "a held lock says why on stderr" "yes" \
    "$(grep -q 'render lock unavailable' "$TMP_DIR/simul.err" && echo yes || echo no)"

# ── a killed holder frees the lock ──────────────────────────────────
kill -9 "$holder_pid" 2>/dev/null || true
wait "$holder_pid" 2>/dev/null || true
holder_pid=""
SIMUL_LOCK_WAIT=1 /bin/bash "$SOURCE" >"$TMP_DIR/simul.out" 2>"$TMP_DIR/simul.err" || true
check "a killed lock holder leaves no stale lock" "alpha" "$(prop simul icon)"

if (( failures )); then
    printf '\n%d check(s) failed\n' "$failures" >&2
    exit 1
fi
