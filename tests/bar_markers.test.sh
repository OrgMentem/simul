#!/bin/bash
# The marker commands (⌃⌥⌘1–5, `jump_marker` of window.luau) on the production
# window chunk with an injected host: they jump by the markers the bar drew
# (`bar-markers` beside attention.json), in the window that exported them, and
# count this window's own queue only when no fresh markers exist.
set -euo pipefail
cd "$(dirname "$0")/.."
file=$(mktemp "$PWD/.bar-markers-XXXXXX.luau")
trap 'rm -f "$file"' EXIT
cat > "$file" <<'LUA'
local T = require("./tests/bar_markers.test")
local native_require = require
local function entry(tern)
local function require(path)
 if path == "./lib/publish" then return {channel=function() return {send=function() end} end,dir=function() return "/state" end,read=function() return T.export end} end
 if path == "./lib/store" then return {get=function(_,key) return T.store[key] end} end
 return native_require(path)
end
LUA
cat window.luau >> "$file"
cat >> "$file" <<'LUA'
return {
 setup=function(rows)
  agents=rows; listed=#rows
  T.store.settings={sound=true}
  load_shared()
  poll_if_due=function() end
  reveal=function(_,pane) table.insert(T.revealed,pane) end
  show=function(cx) return if cx:window_key()=="" then 77 else 88 end
  Cross.jump=function(_,pane,window) table.insert(T.crossed,{pane=pane,window=window}) end
 end,
 owner=function(pane,window) Cross.owner[pane]=window end,
 marker=jump_marker,
 bar_step=Cross.bar_step,
}
end
T.run(entry(T.tern))
LUA
luau "$file"
