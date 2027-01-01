--!nonstrict
-- Runtime for the generated production-entry test copy. No real Tern calls.
local Fake = require("./fake_ui")
-- `tour_seen`, `tour_seen_touch`: a user who saw both first-run tours (lib/tour.luau), so they take no keys.
local H = { values = { tour_seen = 1, tour_seen_touch = 1 }, files = {}, timers = {}, frames = {}, opened = {}, logs = {}, clock = 1000 }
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
	runtime = { os = "macos" }, plugin = {dir="/tmp/focus-test", data="/tmp/focus-test-data"}, ui = Fake.ui,
	kv = { get=function(k) return H.values[k] end, set=function(k,v) H.values[k]=v end },
	json = { array=function(v) return v or {} end, null=newproxy(), encode=encode, decode=function() error("no serialized fixture") end },
	-- Only pasted texts (/tmp/simul) and long sends (lib/spill.luau) are kept,
	-- in `H.files`; every other file is missing, as before.
	fs = {
		exists=function(path) return H.files[path] ~= nil end,
		read=function(path, max)
			local text = H.files[path]
			if text == nil or (max ~= nil and #text > max) then error("no fixture file") end
			return text
		end,
		write=function(path, text)
			if string.find(path, "^/tmp/simul/") or string.find(path, "/outbox/", 1, true) or string.find(path, "/picks/", 1, true) then H.files[path] = text end
		end,
		mkdir=function() end,
		list=function(dir)
			local out = {}
			for path in H.files do
				if string.sub(path, 1, #dir + 1) == dir .. "/" then table.insert(out, string.sub(path, #dir + 2)) end
			end
			return out
		end,
		remove=function(path) H.files[path] = nil end,
	},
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
