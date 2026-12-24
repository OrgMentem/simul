#!/bin/bash
# The window half's parked agents (window.luau `parked_agents`) and its wake of
# an agent when Tern's CLI is missing, on the production window chunk, with an
# injected host.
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
 if path == "./lib/store" then return {get=function(_, key) return if key == "versions" then T.versions else nil end} end
 return native_require(path)
end
LUA
cat window.luau >> "$file"
cat >> "$file" <<'LUA'
return { wake = real_verbs.wake, parked = parked_agents, dismiss = dismiss_agent, report_omp = report_omp, rows = agent_rows, versions = attach_versions, set_agents = function(list) agents = list end }
end
T.run(entry(T.tern), function() return entry(T.tern) end)
LUA
luau "$file"
