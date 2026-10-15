#!/usr/bin/env sh

# Agent Radar: the project name of the agent that needs you next, then a line
# that drains with its prompt cache, hard against the notch (position q).
# Hidden only when nothing needs you; it stays while Tern is frontmost, so it
# never moves. Click = the Agent Radar hotkey (Hammerspoon).
# Sourced from sketchybarrc; uses FONT, BAR_COLOR, PILL_HEIGHT, PILL_RADIUS
# and PLUGIN_DIR when the rc defines them.
#
# updates=on, not when_shown: a hidden item must still receive
# agent_radar_changed, or it would never come back.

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
               padding_right=0 \
               icon="" \
               icon.font="$AR_FONT:Semibold:12.0" \
               icon.color=0xfff5a524 \
               icon.padding_left=10 \
               icon.padding_right=6 \
               label="" \
               label.width=3 \
               label.padding_left=0 \
               label.padding_right=0 \
               label.background.drawing=on \
               label.background.color=0xfff5a524 \
               label.background.height=18 \
               label.background.corner_radius=1 \
               background.color=$AR_BAR_COLOR \
               background.height=$AR_PILL_HEIGHT \
               background.corner_radius=$AR_PILL_RADIUS \
               background.drawing=on \
               script="$AR_PLUGIN_DIR/agent_radar.sh" \
               click_script='/usr/bin/open -g "hammerspoon://agent-radar"' \
           --subscribe agent_radar agent_radar_changed system_woke
