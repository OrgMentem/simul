#!/usr/bin/env bash
# Agent Radar bar item: the project name of the agent that needs you next (the
# agent the global hotkey jumps to), then a line hard against the notch.
# The name is the item's icon text; the line is its label's background.
#
# Reads attention.json, written by the Agent Radar Tern plugin:
#   ${AGENT_RADAR_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/agent-radar}/attention.json
# The writer runs `sketchybar --trigger agent_radar_changed` when the queue head
# changes. It does not rewrite the file as time passes, so this script derives
# colour, drain and minutes from `deadline`/`ttl` and its own clock. A slow
# update_freq timer keeps them moving.
#
# Runs on: agent_radar_changed, system_woke, update_freq.
# The item is declared with updates=on: a hidden item must still get events.
#
# Colour:  amber  needs you, cache warm or deadline unknown
#          red    last quarter of the ttl; minutes left follow the name
#          grey   cache cold (now >= deadline); the line is gone, the name dims
# Line:    full height while the deadline is unknown, otherwise it drains with
#          the remaining fraction (deadline - now) / ttl, never below a stub
#          while warm.
# Hidden:  no file, schema != 1, live false, head null, or `at` older than
#          STALE_AFTER: the plugin rewrites the file at least every minute, so
#          an old file means its window stopped. It stays while Tern is
#          frontmost, so it never moves under your eyes.
#
# The script triggers `showy_quota_layout` only when the item appears or
# disappears (showy-quota plans its notch split around visible neighbours).
#
# Kept to bash 3.2 (macOS /bin/bash). Absolute binary paths: launchd's PATH is short.

ITEM=agent_radar
AMBER=0xfff5a524
RED=0xfff3727f
GREY=0xff7b8496
LINE_MAX=18      # line height at a full cache, in points
LINE_MIN=3       # stub kept while the cache is still warm
STALE_AFTER=180  # seconds; the plugin rewrites the file every 60 s
NAME_MAX=12      # characters kept from the project name

SB=/opt/homebrew/bin/sketchybar
[[ -x "$SB" ]] || SB=$(command -v sketchybar) || exit 0
JQ=/opt/homebrew/bin/jq
[[ -x "$JQ" ]] || JQ=/usr/bin/jq
[[ -x "$JQ" ]] || exit 0

FILE="${AGENT_RADAR_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/agent-radar}/attention.json"
# Present while the item is drawn; the item script clears it when it declares the item.
SHOWN_FLAG="${XDG_STATE_HOME:-$HOME/.local/state}/sketchybar/agent-radar-shown"

# Prints: on|off, text colour, line colour, line height, label (one per line).
read -r -d '' PROGRAM <<'JQ' || true
def clamp01: if . < 0 then 0 elif . > 1 then 1 else . end;
def clean: tostring | explode | map(select(. >= 32 and . != 127)) | implode;
(now | floor) as $now
| if (type != "object") or .schema != 1 or .live != true or (.head | type) != "object"
     or ((.at | type) != "number") or ($now - .at > $stale_after)
  then "off"
  else
    .head as $h
    | ($h.deadline | if type == "number" then . else null end) as $deadline
    | ($h.ttl | if type == "number" and . > 0 then . else null end) as $ttl
    | (($h.project // "") | clean | gsub("^ +| +$"; "")
       | if . == "" then "agent" elif length > $name_max then .[0:$name_max] + "…" else . end) as $name
    | if $deadline == null then
        { color: $amber, frac: 1, label: $name }
      else
        ($deadline - $now) as $left
        | if $left <= 0 then
            { color: $grey, line: "0x00000000", frac: 0, label: $name }
          else
            (if $ttl == null then 1 else ($left / $ttl | clamp01) end) as $frac
            | if $ttl != null and $left <= $ttl / 4
              then { color: $red, frac: $frac, label: ($name + " " + (($left / 60) | ceil | tostring) + "m") }
              else { color: $amber, frac: $frac, label: $name }
              end
          end
      end
    | "on", .color, (.line // .color), (($line_min + ($line_max - $line_min) * .frac) * 10 | round / 10), .label
  end
JQ

out=off
if [[ -r "$FILE" ]]; then
    out=$("$JQ" -r --arg amber "$AMBER" --arg red "$RED" --arg grey "$GREY" \
        --argjson line_min "$LINE_MIN" --argjson line_max "$LINE_MAX" \
        --argjson name_max "$NAME_MAX" --argjson stale_after "$STALE_AFTER" \
        "$PROGRAM" "$FILE" 2>/dev/null) || out=off
fi
mode=off color="" line="" height="" label=""
{
    IFS= read -r mode
    IFS= read -r color
    IFS= read -r line
    IFS= read -r height
    IFS= read -r label
} <<<"$out"

was=off
[[ -e "$SHOWN_FLAG" ]] && was=on

if [[ "$mode" == on ]]; then
    "$SB" --set "$ITEM" drawing=on \
        label.background.color="$line" \
        label.background.height="$height" \
        icon="$label" \
        icon.color="$color"
    if [[ "$was" != on ]]; then
        mkdir -p "${SHOWN_FLAG%/*}" && : > "$SHOWN_FLAG"
    fi
elif [[ "$was" == on ]]; then
    "$SB" --set "$ITEM" drawing=off
    rm -f "$SHOWN_FLAG"
fi

# The showy-quota pill plans its notch split from the space beside this item,
# so tell it only when this item appears or disappears.
if [[ "$was" != "$mode" ]]; then
    "$SB" --trigger showy_quota_layout >/dev/null 2>&1 || true
fi
exit 0
