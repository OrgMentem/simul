#!/usr/bin/env bash
# Simul bar item: a name, then one marker per agent in the queue (a crew once,
# at its most urgent member, as the roster's crew card), the
# head hard against the notch. A marker is a line that drains with its agent's
# prompt cache, or a grey dot when the cache is cold. The name is the agent you
# are on while Tern is the front app, else the agent that needs you next.
#
# Reads attention.json, written by the Simul Tern plugin:
#   ${SIMUL_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/simul}/attention.json
# The writer runs `sketchybar --trigger simul_changed` when the queue
# changes. It does not rewrite the file as time passes, so this script derives
# colours, drains and minutes from each `deadline`/`ttl` and its own clock.
#
# Runs on: simul_changed, system_woke, front_app_switched, update_freq.
# The item is declared with updates=on: a hidden item must still get events.
# Timer:   each run sets update_freq to the seconds until the next change you
#          can see: a line losing a whole point, a cache turning red or cold,
#          the named agent's minutes, or the file going stale. Hidden, the
#          timer is off (0) and only events wake the script. SketchyBar counts
#          the seconds from the last run (bar_item.c resets its counter).
#
# Colour:  amber  needs you, cache warm or deadline unknown
#          red    last quarter of the ttl; the named agent's minutes follow
#                 its name
#          grey   cache cold (now >= deadline): a dot; a cold named agent
#                 dims the name
#          dimmed you have seen it (`seen` in the file): the same colour at
#                 35 % opacity for a line, 50 % for a dot; the name keeps
#                 its colour
# Line:    full height while the deadline is unknown, otherwise it drains with
#          the remaining fraction (deadline - now) / ttl, never below a stub
#          while warm. Heights are whole points, so most ticks change nothing
#          and SketchyBar redraws nothing.
# Markers: queue order, lines first (at most LINES_MAX), then cold dots (at
#          most COLD_MAX); "+n" counts the agents left out. The marker of
#          `active` (the queued agent you are on) has a 1-point white outline.
# Name:    while Tern is the front app, `active` (the agent you are on: the
#          marker with the outline), so moving between agents renames the pill
#          at once; else, or with no `active`, the head (where Hyper+A goes from
#          another app). The name's colour and minutes follow the same agent.
#          It is the project, or the session title when another agent that is
#          not cold needs you in the same project. The front app comes from
#          lsappinfo, read under the render lock; $INFO on front_app_switched
#          only stands in while lsappinfo cannot answer.
# Hidden:  no file, schema != 3, live false, queue empty, or `at` older than
#          STALE_AFTER: the plugin rewrites the file at least every minute, so
#          an old file means its window stopped. It stays while Tern is the
#          front app: the pill does not hide while you work in Tern.
# Broken:  the pill is hidden as for no file, and a line on stderr (SketchyBar's
#          log) says why, once per problem: jq missing, the file there but not
#          readable, not JSON, or not schema 3. It names the file and how to
#          align export_dir with SIMUL_STATE. A missing file is quiet: Simul
#          may not have written one yet, and a writer in another folder looks
#          the same.
# Order:   SketchyBar runs one process per event, so an older run can finish
#          after a newer one. Each run reads the file and the front app and
#          publishes under one lock (flock(2) on a file beside the shown flag,
#          taken through Perl, as macOS before 15 has no lockf; the kernel
#          drops it when the run exits, even when SketchyBar kills it), so the
#          last render out is the one that read the newest file. A run that
#          waits SIMUL_LOCK_WAIT seconds (default 3) skips and says so.
#
# The script triggers `showy_quota_layout` only when the pill appears,
# disappears or changes width (showy-quota plans its notch split around the
# left edge of the items at q). Minutes have a fixed width, so they do not count;
# a new name can change the width, so moving between agents in Tern can.
#
# Kept to bash 3.2 (macOS /bin/bash). Absolute binary paths: launchd's PATH is short.

ITEM=simul
AMBER=0xfff5a524
RED=0xfff3727f
GREY=0xff7b8496
DOT=0xff4a4f5a
# A marker you have seen: the same colours, faded (alpha 0x59 for a line,
# 0x80 for a cold dot).
AMBER_SEEN=0x59f5a524
RED_SEEN=0x59f3727f
DOT_SEEN=0x804a4f5a
LINE_MAX=18      # line height at a full cache, in points
LINE_MIN=3       # stub kept while the cache is still warm; also the dot
STALE_AFTER=180  # seconds; the plugin rewrites the file every 60 s
NAME_MAX=16      # characters kept from the project name or title
LINES_MAX=6
COLD_MAX=3
MARKERS=$((LINES_MAX + COLD_MAX)) # the item script declares this many
RETRY=5          # seconds between tries of a draw or hide the bar has not confirmed

SB="${SKETCHYBAR:-/opt/homebrew/bin/sketchybar}"
[[ -x "$SB" ]] || SB=$(command -v sketchybar) || exit 0
JQ=/opt/homebrew/bin/jq
[[ -x "$JQ" ]] || JQ=/usr/bin/jq

FILE="${SIMUL_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/simul}/attention.json"
# What the bar last drew, for the marker commands (see the end of this file).
MARKERS_FILE="${FILE%/*}/bar-markers"
# Holds the pill's shape while it is drawn; the item script clears it when it
# declares the items.
SHOWN_FLAG="${XDG_STATE_HOME:-$HOME/.local/state}/sketchybar/simul-shown"
# An unanswered first draw may need a hide even without a confirmed shape.
UNCONFIRMED="${SHOWN_FLAG%/*}/simul-unconfirmed"
# Holds the key of the last problem said (see `diagnose`); the item script
# clears it too, so a restart says a standing problem again.
DIAG_FLAG="${SHOWN_FLAG%/*}/simul-diagnosed"
LOCK_FILE="${SHOWN_FLAG%/*}/simul.render-lock"
# Clicks must not hold up a redraw while the previous chord is in flight.
if [[ ${1:-} == --click ]]; then
    LOCK_FILE="${SHOWN_FLAG%/*}/simul.click-lock"
fi
# The app whose name means "Tern is in front": what lsappinfo prints first and
# what front_app_switched puts in $INFO.
TERN_APP=Tern
LSAPPINFO="${SIMUL_LSAPPINFO:-/usr/bin/lsappinfo}"

# Prints lsappinfo's front app name, or nothing when it cannot tell.
lsappinfo_front() {
    [[ -x "$LSAPPINFO" ]] || return 0
    local asn info re='^"([^"]*)"'
    asn=$("$LSAPPINFO" front 2>/dev/null) || return 0
    [[ -n "$asn" ]] || return 0
    # The first line reads: "Tern" ASN:0x0-0x24da4d8: (in front)
    info=$("$LSAPPINFO" info -only name "$asn" 2>/dev/null) || return 0
    [[ "$info" =~ $re ]] && printf '%s' "${BASH_REMATCH[1]}"
    return 0
}

# Prints the front app's name, or nothing when it cannot tell. lsappinfo is the
# authority, asked under the render lock. $INFO is the app ONE front_app_switched
# event announced: an older event's run can take the lock after a newer one
# rendered, and would name the wrong agent from a stale $INFO. It only stands in
# when lsappinfo cannot answer, and for a moment after a switch it is the answer
# lsappinfo is catching up to, so wait briefly for them to agree before trusting
# lsappinfo over it.
FRONT_SETTLE_POLLS=3
front_app() {
    local app polls=0
    while :; do
        app=$(lsappinfo_front)
        if [[ -z "$app" ]]; then
            [[ "${SENDER:-}" == front_app_switched ]] && printf '%s' "${INFO:-}"
            return 0
        fi
        if [[ "${SENDER:-}" != front_app_switched || "$app" == "${INFO:-}" || $polls -ge $FRONT_SETTLE_POLLS ]]; then
            printf '%s' "$app"
            return 0
        fi
        polls=$((polls + 1))
        /bin/sleep 0.05
    done
}

# Prints the bar's own drawing state ("on" or "off") for an item, or nothing.
# A sketchybar client can exit 0 after a failed send, so its status alone does
# not prove a command applied. Read without jq, so a hide is confirmed even
# when jq is missing: the query prints `geometry` first, and its `drawing` is
# the first one in the output.
drawing_state() {
    local query re='"drawing": *"([a-z]+)"'
    query=$("$SB" --query "$1" 2>/dev/null) || return 0
    [[ "$query" =~ $re ]] && printf '%s' "${BASH_REMATCH[1]}"
    return 0
}

# Prints "off", or "on", the pill's shape, the markers drawn (the file's `at`,
# the window that wrote it, the panes in marker order: what the marker commands
# read), then the sketchybar arguments, one per line.
read -r -d '' PROGRAM <<'JQ' || true
# Private-use characters (omp's Nerd Font title icons) are dropped: SF Pro has
# no glyph for them.
def clean: (if type == "string" then . else "" end) | explode
  | map(select(. >= 32 and . != 127 and (. < 57344 or . > 63743) and . < 983040))
  | implode | gsub("^ +| +$"; "");
def clamp01: if . < 0 then 0 elif . > 1 then 1 else . end;
def short: if length > $name_max then .[0:$name_max] + "…" else . end;
def num: if type == "number" then . else null end;
def until_drop($left; $ttl):
  # Seconds until round(height) falls one point; the stub holds until cold.
  (($line_min + ($line_max - $line_min) * ($left / $ttl)) | round) as $h
  | if $h <= $line_min then $left
    else $left - ($h - 0.5 - $line_min) * $ttl / ($line_max - $line_min) end;
(if length == 1 then .[0] else null end) |
($clock // (now | floor)) as $now
| if (type != "object") or .schema != 3
  then "invalid"
  elif (.live | type) != "boolean"
  then "invalid"
  elif .live == false
  then "off"   # a window that stops exporting writes `queue: null`, the host half no queue
  elif (.at | type != "number" or . < 0 or floor != .) or ((.queue | type) != "array")
  then "invalid"
  elif $now - .at > $stale_after or .at - $now > $stale_after
  then "off"
  else
    .at as $at | (.active | num) as $active |
    (.window | if type == "string" and test("^[A-Za-z0-9_-]+$") then . else "-" end) as $window |
    [ .queue[] | select(type == "object")
      | (.deadline | num) as $deadline
      | (.ttl | num | if . != null and . > 0 then . else null end) as $ttl
      | (if $deadline == null then null else $deadline - $now end) as $left
      | {
          # Keep one slot for a missing pane. Never let a bad id shift
          # the keyboard shortcuts for the markers that follow it.
          pane: (.pane | if type == "number" and . >= 0 and floor == . then . else null end),
          project: (.project | clean | if . == "" then "agent" else . end),
          title: (.title | clean),
          cold: (if $left == null then .state == "cold" else $left <= 0 end),
          red: ($left != null and $ttl != null and $left > 0 and $left <= $ttl / 4),
          left: $left,
          ttl: $ttl,
          frac: (if $left == null or $ttl == null then 1 else ($left / $ttl | clamp01) end),
          seen: (.seen == true)
        }
    ] as $all
    | if ($all | length) == 0 then "off"
      else
        ([$all[] | select(.cold | not)][0:$lines_max]) as $lines
        | ([$all[] | select(.cold)][0:$cold_max]) as $dots
        | ($lines + $dots) as $shown
        | (($all | length) - ($shown | length)) as $more
        | $shown[0] as $head
        | (if $tern_front and $active != null
           then ([$all[] | select(.pane == $active)][0] // $head)
           else $head end) as $named
        | ([$all[] | select((.cold | not) and .project == $named.project)] | length) as $same
        | (if $named.title != "" and ($named.cold | not) and $same > 1 then $named.title else $named.project end
           | short) as $name
        | (if $named.cold then $grey elif $named.red then $red else $amber end) as $color
        | ([ ($at + $stale_after + 1 - $now),
             ($all[] | select((.cold | not) and .left != null)
               | .left, (if .ttl != null then .left - .ttl / 4 else empty end)),
             ($lines[] | select(.left != null and .ttl != null) | until_drop(.left; .ttl)),
             (if $named.red then $named.left - ((($named.left / 60) | ceil) - 1) * 60 else empty end)
           ] | map(select(. >= 0)) | min // 60 | ceil
           | if . < 1 then 1 elif . > 3600 then 3600 else . end) as $wake
        # A draw can reach the screen even if its query never returns.
        # Install the same exporter on every clickable part in this batch.
        | (if .bar_click == 1 then [$script, "--click", $draw_token, $window]
           else [$script, "--legacy-click"] end) as $command
        | ("click_script=/bin/bash " + ($command | @sh)) as $click
        | "on",
          "\($name)|\($shown | length)|\($more)|\($named.red)",
          "\($at) \($window) \($shown | map(.pane | tostring) | join(" "))",
          "--set", "simul", "drawing=on", "update_freq=\($wake)", "icon=\($name)", "icon.color=\($color)", $click,
          (if $named.red
           then "label=\(($named.left / 60) | ceil)m", "label.color=\($red)", "label.drawing=on"
           else "label.drawing=off" end),
          (range(0; $lines_max + $cold_max) as $i
            | "--set", "simul.m\($i)",
              (if $i == 0 then "icon=\($draw_token)" else empty end),
              ($shown[$i] as $m
               | if $m == null then "drawing=off"
                 else "drawing=on", $click,
                   "label.background.border_width=\(if $active != null and $m.pane == $active then 1 else 0 end)",
                   (if $m.cold then "label.background.color=\(if $m.seen then $dot_seen else $dot end)", "label.background.height=\($line_min)"
                    else "label.background.color=\(if $m.red then (if $m.seen then $red_seen else $red end) elif $m.seen then $amber_seen else $amber end)",
                      "label.background.height=\(($line_min + ($line_max - $line_min) * $m.frac) | round)"
                    end)
                 end)),
          "--set", "simul.more",
          (if $more > 0 then "drawing=on", "label=+\($more)", $click else "drawing=off" end)
      end
  end
JQ

# Says `text` on stderr (SketchyBar's log) once per `key`; a problem that
# stands is not said again on every run. `diagnose ok` clears the memory, so a
# later problem is said again. The pill is hidden meanwhile, as for no file.
diagnose() {
    local key=$1 text=${2:-} last=""
    [[ -e "$DIAG_FLAG" ]] && last=$(<"$DIAG_FLAG")
    if [[ "$key" == ok ]]; then
        [[ -z "$last" ]] || rm -f "$DIAG_FLAG"
        return 0
    fi
    [[ "$last" == "$key" ]] && return 0
    printf 'simul: %s\n' "$text" >&2
    (umask 077; mkdir -p "${DIAG_FLAG%/*}" && rm -f "$DIAG_FLAG" && printf '%s' "$key" > "$DIAG_FLAG")
    return 0
}
# What to do about a file the bar cannot use: the writer (the Tern plugin) puts
# it in its `export_dir` setting, else $XDG_STATE_HOME/simul; this script reads
# $SIMUL_STATE, else the same default.
ALIGN="the Tern plugin writes it to its export_dir setting (default \${XDG_STATE_HOME:-~/.local/state}/simul) and this script reads \$SIMUL_STATE (default the same): make them name one folder"

# Older exporters cannot consume a handoff. Keep their URL-only protocol.
if [[ ${1:-} == --legacy-click ]]; then
    exec /usr/bin/open -g "hammerspoon://simul"
fi

(umask 077; mkdir -p "${LOCK_FILE%/*}" && : >>"$LOCK_FILE") 2>/dev/null
# Perl takes the flock on fd 9, which this shell keeps open: the lock belongs to
# that open file and holds until this run exits.
if ! { exec 9>>"$LOCK_FILE"; } 2>/dev/null ||
    ! /usr/bin/perl -MFcntl=:flock -MErrno=EWOULDBLOCK -e 'open(my $f, ">&=", 9) or exit 2; for (0 .. $ARGV[0] * 10) { exit 0 if flock($f, LOCK_EX | LOCK_NB); exit 2 unless $!{EWOULDBLOCK}; select(undef, undef, undef, 0.1) } exit 3' "${SIMUL_LOCK_WAIT:-3}"; then
    if [[ ${1:-} == --click ]]; then
        echo "simul: click lock unavailable; click again" >&2
        exit 1
    fi
    echo "simul: render lock unavailable; the next event or wake timer renders" >&2
    exit 0
fi

# Hammerspoon sends a fixed chord, not URL parameters. Leave exactly one
# private handoff for it beside the marker map. A second click waits briefly
# for the exporter to take the first, never replacing a live destination.
if [[ ${1:-} == --click ]]; then
    click="${FILE%/*}/bar-click"
    if [[ -z ${3:-} || $3 == - ]]; then
        echo "simul: the drawn queue has no exporting window" >&2
        exit 1
    fi
    now=$(/bin/date +%s) || exit 1
    if [[ -f "$click" ]] && read -r at _ <"$click" && [[ "$at" =~ ^[0-9]+$ ]] &&
        (( now - at <= 15 && at - now <= 15 )); then
        for ((i=0; i<40; i++)); do
            [[ -e "$click" ]] || break
            /bin/sleep 0.05
        done
        if [[ -e "$click" ]]; then
            echo "simul: the previous bar click is still pending; click again" >&2
            exit 1
        fi
        now=$(/bin/date +%s) || exit 1
    fi
    umask 077
    if ! printf '%s %s %s-%s-%s\n' "$now" "$3" "$2" "$$" "$RANDOM" >"$click.tmp" ||
        ! mv -f "$click.tmp" "$click"; then
        rm -f "$click.tmp"
        exit 1
    fi
    if ! /usr/bin/open -g "hammerspoon://simul"; then
        rm -f "$click"
        exit 1
    fi
    exit 0
fi

out=off
if [[ ! -x "$JQ" ]]; then
    diagnose nojq "jq is not at /opt/homebrew/bin/jq or /usr/bin/jq, so the bar cannot read $FILE: install it (brew install jq)"
elif [[ -e "$FILE" && ! -r "$FILE" ]]; then
    diagnose "unreadable:$FILE" "cannot read $FILE (not readable by this user); $ALIGN"
elif [[ -r "$FILE" ]]; then
    # m0 always draws with the pill. Its icon is off (items/simul.sh), so it
    # can carry a receipt for this batch without changing the marker or click.
    draw_token="$$-$RANDOM-$RANDOM"
    tern_front=false
    [[ "$(front_app)" == "$TERN_APP" ]] && tern_front=true
    if out=$("$JQ" -sr --arg amber "$AMBER" --arg red "$RED" --arg grey "$GREY" --arg dot "$DOT" \
        --arg amber_seen "$AMBER_SEEN" --arg red_seen "$RED_SEEN" --arg dot_seen "$DOT_SEEN" \
        --argjson line_min "$LINE_MIN" --argjson line_max "$LINE_MAX" \
        --argjson lines_max "$LINES_MAX" --argjson cold_max "$COLD_MAX" \
        --argjson name_max "$NAME_MAX" --argjson stale_after "$STALE_AFTER" \
        --argjson tern_front "$tern_front" --argjson clock "${SIMUL_TEST_NOW:-null}" \
        --arg draw_token "$draw_token" --arg script "$0" \
        "$PROGRAM" "$FILE" 2>&1); then
        case "${out%%$'\n'*}" in
        on | off) diagnose ok ;;
        *)
            # "invalid" (not an object, schema other than 3, no `at` or `queue`)
            # or nothing at all (an empty file).
            diagnose "invalid:$FILE" "$FILE is not an attention.json of schema 3 (update the Tern plugin or this script, or $ALIGN)"
            out=off
            ;;
        esac
    else
        diagnose "parse:$FILE" "jq cannot read $FILE: $(printf '%s' "$out" | head -n 1); $ALIGN"
        out=off
    fi
else
    diagnose ok
fi

mode=off shape="" markers="" args=()
{
    IFS= read -r mode
    IFS= read -r shape
    IFS= read -r markers
    while IFS= read -r arg; do
        args+=("$arg")
    done
} <<<"$out"

was=""
[[ -e "$SHOWN_FLAG" ]] && was=$(<"$SHOWN_FLAG")

# `bar-markers` (beside attention.json, mode 600) says what the bar last drew:
# the marker commands (Tern's ⌃⌥⌘1–5) jump by it, not by a queue they work out
# at the key press, which a cache turning cold since the draw would reorder.
# It is kept in step with the screen: written once SketchyBar took a draw,
# removed once SketchyBar took the hide (or when nothing was ever drawn), so it
# is valid as long as it exists. No file means no bar.
if [[ "$mode" == on ]]; then
    # "on" alone could describe the previous draw. Do not change the map
    # or announce a new shape until this batch's token comes back.
    if ! "$SB" "${args[@]}" ||
        ! query=$("$SB" --query "$ITEM.m0" 2>/dev/null) ||
        ! "$JQ" -se --arg token "$draw_token" 'length == 1 and .[0].geometry.drawing == "on" and .[0].icon.value == $token' <<<"$query" >/dev/null 2>&1; then
        [[ -e "$SHOWN_FLAG" ]] || (umask 077; : >"$UNCONFIRMED")
        "$SB" --set "$ITEM" update_freq="$RETRY" >/dev/null 2>&1 || true
        exit 0
    fi
    [[ ! -e "$UNCONFIRMED" ]] || rm -f "$UNCONFIRMED"
    last=""
    [[ -e "$MARKERS_FILE" ]] && last=$(<"$MARKERS_FILE")
    if [[ "$last" != "$markers" ]]; then
        (umask 077; printf '%s\n' "$markers" > "$MARKERS_FILE.tmp" && mv -f "$MARKERS_FILE.tmp" "$MARKERS_FILE") 2>/dev/null || true
    fi
    if [[ ! -e "$SHOWN_FLAG" || "$was" != "$shape" ]]; then
        # The flag holds the pill's name (a project): private, whatever the umask.
        (umask 077; mkdir -p "${SHOWN_FLAG%/*}" && rm -f "$SHOWN_FLAG" && printf '%s' "$shape" > "$SHOWN_FLAG")
        "$SB" --trigger showy_quota_layout >/dev/null 2>&1 || true
    fi
elif [[ ! -e "$SHOWN_FLAG" && ! -e "$UNCONFIRMED" ]]; then
    # Nothing is drawn.
    [[ ! -e "$MARKERS_FILE" ]] || rm -f "$MARKERS_FILE"
else
    hide=(--set "$ITEM" drawing=off update_freq=0 --set "$ITEM.more" drawing=off)
    i=0
    while [[ $i -lt $MARKERS ]]; do
        hide+=(--set "$ITEM.m$i" drawing=off)
        i=$((i + 1))
    done
    # The flag is the retry latch as well as the record of what is drawn: clear
    # it (and the map) only once the bar confirms the item is hidden, so a
    # failed call (bar restarting, item missing) leaves both and a later run
    # hides again. A client can exit 0 after a failed send, so the bar's own
    # drawing state, not the exit status, is the proof; an unanswered query
    # keeps the flag too. Unconfirmed, the timer stays on (RETRY), as the
    # hide turned it off and no event may come.
    if "$SB" "${hide[@]}" && [[ "$(drawing_state "$ITEM")" == off ]]; then
        rm -f "$SHOWN_FLAG" "$MARKERS_FILE" "$UNCONFIRMED"
        if [[ -n "$was" ]]; then
            "$SB" --trigger showy_quota_layout >/dev/null 2>&1 || true
        fi
    else
        "$SB" --set "$ITEM" update_freq="$RETRY" >/dev/null 2>&1 || true
    fi
fi
exit 0
