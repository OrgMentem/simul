#!/bin/bash
# The window half's parked agents (window.luau `parked_agents`), their snooze
# and dismissal across polls, its surface reads and context meter, and its wake
# of an agent when Tern's CLI is missing, on the production window chunk, with
# an injected host.
set -euo pipefail
cd "$(dirname "$0")/.."
file=$(mktemp "$PWD/.parked-window-XXXXXX.luau")
trap 'rm -f "$file"' EXIT
cat > "$file" <<'LUA'
local T = require("./tests/helpers/parked_window_cases")
local native_require = require
local function entry(tern)
local function require(path)
 if path == "./lib/publish" then return {channel=function() return {send=function() end} end,dir=function() return "/tmp/parked-window" end,read=function() return nil end} end
 if path == "./lib/store" then return {get=function(_, key) return if key == "versions" then T.versions elseif key == require("./lib/contracts").TURNS_KEY then T.turns else nil end, set=function() end, restore=function() return nil end} end
 if path == "./lib/focus" then return {current=nil, poll=function() end, visible=function(a) return a end, matches=function() return true end, folders=function() end} end
 return native_require(path)
end
LUA
cat window.luau >> "$file"
cat >> "$file" <<'LUA'
return { git = real_verbs.git, close_background = real_verbs.close_background, read_background = read_background, background = function() return background end, set_background = function(rows) background = rows end, places = function(cx, rows)
		local keep, at, found = session_rows, places_at, places
		session_rows = function() return rows end
		place_memory = nil
		local ok, why = pcall(refresh_places, cx, nil, at + 1e6, nil)
		session_rows, places_at, places, place_memory = keep, at, found, nil
		if not ok then error(why, 0) end
	end, wake = real_verbs.wake, remote = real_verbs.remote, parked = parked_agents, dismiss = dismiss_agent, report_omp = report_omp, rows = agent_rows, versions = attach_versions, poll = poll, contexts = refresh_contexts, Cross = Cross,
	safe_poll = safe_poll, publish = publish_rosters,
	ctx = make_ctx, agents = function() return agents end, set_agents = function(list) agents = list end }
end
T.run(entry(T.tern), function() return entry(T.tern) end)
LUA
luau "$file"
