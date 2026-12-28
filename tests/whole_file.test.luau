--!nonstrict
local Whole = require("../lib/whole_file")
local json = require("./helpers/json")
local path = "messages.json"
local files = { [path] = '["old"]' }
local unreadable = false
local api = {
	json = json,
	fs = {
		exists = function(name) return files[name] ~= nil end,
		read = function(name, limit)
			assert(not unreadable and #files[name] <= limit)
			return files[name]
		end,
		write = function(name, text) files[name] = text end,
		remove = function(name) files[name] = nil end,
	},
}
assert(not pcall(Whole.write, api, path, '["oversize"]', 7))
assert(Whole.read(api, path, 7)[1] == "old", "oversize data must not replace a readable file")
unreadable = true
assert(not pcall(Whole.write, api, path, '["new"]', 7))
unreadable = false
assert(Whole.read(api, path, 7)[1] == "old", "a failed read must not bypass the spare")
Whole.write(api, path, '["new"]', 7)
assert(Whole.read(api, path, 7)[1] == "new", "retry at the exact byte limit must work")
