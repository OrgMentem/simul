--!nonstrict
-- Run with: luau tests/packed.test.luau
-- Packed kv values (lib/packed.luau): both stored forms, and a read that
-- fails is never an absent key.
local Packed = require("../lib/packed")
local T = require("./helpers/check")
local check = T.check

local store: { [string]: any } = {}
local decodes = 0
local json = require("./helpers/json")
local api = {
	kv = { get = function(key) return store[key] end },
	json = { encode = json.encode, decode = function(text) decodes += 1; return json.decode(text) end },
}

check("absent: nil", Packed.read(api, "k") == nil and Packed.cached(api, "k") == nil)

local value = { schema = 1, projects = { ["/a"] = { at = 1798000000, total = 24310, ratio = 0.5 } } }
store.k = value
check("table: it reads as it is", Packed.read(api, "k") == value and Packed.cached(api, "k") == value)

store.k = Packed.pack(api, value)
local read = Packed.read(api, "k")
check("string: it decodes, numbers kept", read.projects["/a"].at == 1798000000 and read.projects["/a"].ratio == 0.5)
check("string: read gives the caller its own table", Packed.read(api, "k") ~= read)

decodes = 0
local first = Packed.cached(api, "k")
check("cached: the same string is not decoded again", Packed.cached(api, "k") == first and decodes == 1)
store.k = json.encode({ schema = 1 })
check("cached: another string is", Packed.cached(api, "k") ~= first and decodes == 2)

for _, broken in { "{\"schema\":", "3", 3 } do
	store.k = broken
	local ok, got, why = pcall(Packed.read, api, "k")
	check("broken: no table, and why, for " .. tostring(broken), ok and got == nil and why ~= nil)
	check("broken: cached gives none for " .. tostring(broken), Packed.cached(api, "k") == nil)
end
local failing = { kv = { get = function() error("kv.json: read failed") end }, json = json }
check("kv.get raising: read and cached raise", not pcall(Packed.read, failing, "k") and not pcall(Packed.cached, failing, "k"))

T.done()
