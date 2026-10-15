#!/usr/bin/env sh

# Agent Radar: a line that drains with the prompt cache, plus the project name of
# the agent that needs you next. Left of the notch (position q), hidden when
# nothing needs you. Click = the Agent Radar hotkey (Hammerspoon).
# Sourced from sketchybarrc; uses FONT, BAR_COLOR, PILL_HEIGHT, PILL_RADIUS
# and PLUGIN_DIR when the rc defines them.
#
# updates=on, not when_shown: a hidden item must still receive
# agent_radar_changed and front_app_switched, or it would never come back.

AR_PLUGIN_DIR="${PLUGIN_DIR:-$HOME/.config/sketchybar/plugins}"
AR_FONT="${FONT:-SF Pro}"
AR_BAR_COLOR="${BAR_COLOR:-0xcc2a2a2a}"
AR_PILL_HEIGHT="${PILL_HEIGHT:-28}"
AR_PILL_RADIUS="${PILL_RADIUS:-14}"

# The plugin keeps a flag while the item is drawn, so it can tell
# showy-quota about a hidden<->shown change. A fresh item is hidden.
rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/sketchybar/agent-radar-shown"

sketchybar --add event agent_radar_changed

sketchybar --add item agent_radar q \
           --set agent_radar \
               drawing=off \
               updates=on \
               update_freq=10 \
               icon="" \
               icon.width=3 \
               icon.padding_left=9 \
               icon.padding_right=0 \
               icon.background.drawing=on \
               icon.background.color=0xfff5a524 \
               icon.background.height=18 \
               icon.background.corner_radius=1 \
               label.font="$AR_FONT:Semibold:12.0" \
               label.color=0xfff5a524 \
               label.padding_left=6 \
               label.padding_right=10 \
               background.color=$AR_BAR_COLOR \
               background.height=$AR_PILL_HEIGHT \
               background.corner_radius=$AR_PILL_RADIUS \
               background.drawing=on \
               script="$AR_PLUGIN_DIR/agent_radar.sh" \
               click_script='/usr/bin/open -g "hammerspoon://agent-radar"' \
           --subscribe agent_radar agent_radar_changed front_app_switched system_woke
