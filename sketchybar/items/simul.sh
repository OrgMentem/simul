#!/usr/bin/env sh

# Simul: a project name, then one line per agent in the queue, the head
# hard against the notch (position q). The name is the agent you are on while
# Tern is the front app (its line has the outline), else the agent that needs
# you next. Each line drains with its agent's prompt cache; a cold agent is a
# grey dot; a marker you have seen is dimmed. Hidden only when nothing needs
# you; it stays while Tern is the front app. Click = the Simul hotkey
# (Hammerspoon).
# Sourced from sketchybarrc; uses FONT, BAR_COLOR, PILL_HEIGHT, PILL_RADIUS
# and PLUGIN_DIR when the rc defines them.
#
# Items, right to left from the notch (the first one added at q is nearest):
#   simul.m0 .. m8   markers, queue order: lines first, then cold dots
#   simul.more       "+n" for the agents no marker shows
#   simul            the name (icon) and its minutes left (label)
#   simul.pill       the bracket that draws the pill behind them
# Every marker has padding_left=4 and padding_right=0, so the gaps are equal;
# m0 alone keeps 10 points to the pill's edge. Marker widths never change:
# the script only changes heights and colours, so a tick redraws no layout.
#
# updates=on, not when_shown: a hidden item must still receive
# simul_changed, or it would never come back. front_app_switched: the
# name depends on whether Tern is the front app. update_freq starts at 0: the
# plugin script sets it to the seconds until the next visible change.

AR_PLUGIN_DIR="${PLUGIN_DIR:-$HOME/.config/sketchybar/plugins}"
AR_FONT="${FONT:-SF Pro}"
AR_BAR_COLOR="${BAR_COLOR:-0xcc2a2a2a}"
AR_PILL_HEIGHT="${PILL_HEIGHT:-28}"
AR_PILL_RADIUS="${PILL_RADIUS:-14}"
AR_MARKERS=9 # the plugin's LINES_MAX + COLD_MAX
AR_CLICK='/usr/bin/open -g "hammerspoon://simul"'

# The plugin keeps a flag while the item is drawn, so it can tell
# showy-quota about a hidden<->shown change. A fresh item is hidden.
rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/sketchybar/simul-shown"
# And the plugin's note of the last problem it said, so a restart says it again.
rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/sketchybar/simul-diagnosed"

sketchybar --add event simul_changed

ar_members=""
i=0
while [ "$i" -lt "$AR_MARKERS" ]; do
  ar_pad_right=0
  [ "$i" -eq 0 ] && ar_pad_right=10
  sketchybar --add item "simul.m$i" q \
             --set "simul.m$i" \
                 drawing=off \
                 padding_left=4 \
                 padding_right=$ar_pad_right \
                 icon.drawing=off \
                 label="" \
                 label.width=3 \
                 label.padding_left=0 \
                 label.padding_right=0 \
                 label.background.drawing=on \
                 label.background.color=0xfff5a524 \
                 label.background.height=18 \
                 label.background.corner_radius=1 \
                 label.background.border_width=0 \
                 label.background.border_color=0xffffffff \
                 click_script="$AR_CLICK"
  ar_members="$ar_members simul.m$i"
  i=$((i + 1))
done

sketchybar --add item simul.more q \
           --set simul.more \
               drawing=off \
               padding_left=6 \
               padding_right=0 \
               icon.drawing=off \
               label="" \
               label.font="$AR_FONT:Medium:10.0" \
               label.color=0xff7b8496 \
               label.padding_left=0 \
               label.padding_right=0 \
               click_script="$AR_CLICK"

sketchybar --add item simul q \
           --set simul \
               drawing=off \
               updates=on \
               update_freq=0 \
               padding_left=0 \
               padding_right=6 \
               icon="" \
               icon.font="$AR_FONT:Semibold:12.0" \
               icon.color=0xfff5a524 \
               icon.padding_left=10 \
               icon.padding_right=0 \
               label="" \
               label.drawing=off \
               label.font="$AR_FONT:Medium:10.0" \
               label.width=20 \
               label.padding_left=4 \
               label.padding_right=0 \
               script="$AR_PLUGIN_DIR/simul.sh" \
               click_script="$AR_CLICK" \
           --subscribe simul simul_changed system_woke front_app_switched

# shellcheck disable=SC2086 # the member list splits on purpose
sketchybar --add bracket simul.pill simul simul.more $ar_members \
           --set simul.pill \
               background.color=$AR_BAR_COLOR \
               background.height=$AR_PILL_HEIGHT \
               background.corner_radius=$AR_PILL_RADIUS \
               background.drawing=on

# The first run: SketchyBar runs no script when it loads the config, and the
# timer is off until the script sets it.
sketchybar --trigger simul_changed
