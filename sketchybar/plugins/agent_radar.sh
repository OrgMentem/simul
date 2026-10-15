#!/usr/bin/env bash
# Agent Radar bar item: one line plus the project name of the agent that needs
# you next (the agent the global hotkey jumps to).
#
# Reads attention.json, written by the Agent Radar Tern plugin:
#   ${AGENT_RADAR_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/agent-radar}/attention.json
# The writer runs `sketchybar --trigger agent_radar_changed` when the queue head
# changes. It does not rewrite the file as time passes, so this script derives
# colour, drain and minutes from `deadline`/`ttl` and its own clock. A slow
# update_freq timer keeps them moving.
#
# Runs on: agent_radar_changed, front_app_switched, system_woke, update_freq.
# The item is declared with updates=on: a hidden item must still get events.
#
# Colour:  amber  needs you, cache warm or deadline unknown
#          red    last quarter of the ttl; minutes left follow the name
#          grey   cache cold (now >= deadline)
# Line:    full height while the deadline is unknown, otherwise it drains with
#          the remaining fraction (deadline - now) / ttl, never below a stub.
# Hidden:  no file, schema != 1, live false, head null, or Tern is frontmost.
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
LINE_MIN=3       # stub kept while the cache is warm or cold
NAME_MAX=12      # characters kept from the project name
HIDE_APP=Tern    # frontmost app that hides the item

SB=/opt/homebrew/bin/sketchybar
[[ -x "$SB" ]] || SB=$(command -v sketchybar) || exit 0
JQ=/opt/homebrew/bin/jq
[[ -x "$JQ" ]] || JQ=/usr/bin/jq
[[ -x "$JQ" ]] || exit 0

FILE="${AGENT_RADAR_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/agent-radar}/attention.json"
# Present while the item is drawn; the item script clears it when it declares the item.
SHOWN_FLAG="${XDG_STATE_HOME:-$HOME/.local/state}/sketchybar/agent-radar-shown"

# Prints: on|off, colour, line height, label (one per line).
read -r -d '' PROGRAM <<'JQ' || true
def clamp01: if . < 0 then 0 elif . > 1 then 1 else . end;
def clean: tostring | explode | map(select(. >= 32 and . != 127)) | implode;
(now | floor) as $now
| if (type != "object") or .schema != 1 or .live != true or (.head | type) != "object"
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
            { color: $grey, frac: 0, label: $name }
          else
            (if $ttl == null then 1 else ($left / $ttl | clamp01) end) as $frac
            | if $ttl != null and $left <= $ttl / 4
              then { color: $red, frac: $frac, label: ($name + " " + (($left / 60) | ceil | tostring) + "m") }
              else { color: $amber, frac: $frac, label: $name }
              end
          end
      end
    | "on", .color, (($line_min + ($line_max - $line_min) * .frac) * 10 | round / 10), .label
  end
JQ

out=off
if [[ -r "$FILE" ]]; then
    out=$("$JQ" -r --arg amber "$AMBER" --arg red "$RED" --arg grey "$GREY" \
        --argjson line_min "$LINE_MIN" --argjson line_max "$LINE_MAX" \
        --argjson name_max "$NAME_MAX" "$PROGRAM" "$FILE" 2>/dev/null) || out=off
fi
mode=off color="" height="" label=""
{
    IFS= read -r mode
    IFS= read -r color
    IFS= read -r height
    IFS= read -r label
} <<<"$out"

# Frontmost app, only worth asking while there is something to show.
# front_app_switched carries the name in $INFO; other triggers ask lsappinfo.
if [[ "$mode" == on ]]; then
    front=""
    if [[ "${SENDER:-}" == front_app_switched && -n "${INFO:-}" ]]; then
        front="$INFO"
    else
        asn=$(/usr/bin/lsappinfo front 2>/dev/null)
        if [[ -n "$asn" ]]; then
            front=$(/usr/bin/lsappinfo info -only name "$asn" 2>/dev/null)
            front=${front%%$'\n'*}      # first line: "Name" ASN:...
            front=${front#\"}
            front=${front%%\"*}
        fi
    fi
    [[ "$front" == "$HIDE_APP" ]] && mode=off
fi

was=off
[[ -e "$SHOWN_FLAG" ]] && was=on

if [[ "$mode" == on ]]; then
    "$SB" --set "$ITEM" drawing=on \
        icon.background.color="$color" \
        icon.background.height="$height" \
        label="$label" \
        label.color="$color"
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
