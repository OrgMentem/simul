--!nonstrict
-- Runtime for the generated production-entry test copy. No real Tern calls.
local Fake = require("./fake_ui")
local H = { values = {}, timers = {}, frames = {}, opened = {}, logs = {}, clock = 1000 }
local function encode(v)
	if v == nil then return "null" end
	if type(v) == "string" then return string.format("%q", v) end
	if type(v) ~= "table" then return tostring(v) end
	local keys, out = {}, {}
	for k in v do table.insert(keys, k) end
	table.sort(keys, function(a,b) return tostring(a) < tostring(b) end)
	for _, k in keys do table.insert(out, tostring(k) .. ":" .. encode(v[k])) end
	return "{" .. table.concat(out, ",") .. "}"
end
H.tern = {
	getenv = function(k) return if k == "HOME" then "/test" else nil end,
	now = function() return H.clock end,
	sha256 = require("./fake_sha256"),
	runtime = { os = "macos" }, plugin = {dir="/tmp/focus-test"}, ui = Fake.ui,
	kv = { get=function(k) return H.values[k] end, set=function(k,v) H.values[k]=v end },
	json = { array=function(v) return v or {} end, null=newproxy(), encode=encode, decode=function() error("no serialized fixture") end },
	fs = { exists=function() return false end, read=function() error("no fixture file") end, write=function() end },
	log = { warn=function(...) table.insert(H.logs,{...}) end, info=function() end },
	block = {define=function(_,spec) H.block=spec end},
	timer = function(ms,fn) table.insert(H.timers,{ms=ms,fn=fn}); return #H.timers end,
	process = {run=function(_,_,cb) if cb then cb({status=0,stdout="",stderr=""},H.cx) end end},
}
H.cx = {
	pane=900, cols=170, rows=60,
	render=function() end, save=function() end, blob=function() return "blob" end,
	frame=function(_,ops) table.insert(H.frames,ops) end,
	open=function(_,url) table.insert(H.opened,url) end,
	toast=function() end,
}
return H
