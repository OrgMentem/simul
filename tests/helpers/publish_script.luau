-- Prints the shell script of publish.channel (the `sh -c` argument), for
-- tests/publish.test.sh.
local publish = require("../../lib/publish")

local script = ""
getfenv(publish.channel).tern = {
	now = function()
		return 0
	end,
	kv = {
		get = function(_key: string)
			return nil
		end,
	},
	fs = {
		exists = function(_path: string)
			return false
		end,
	},
	process = {
		run = function(argv: { string }, _opts: any, _cb: any)
			script = argv[3]
		end,
	},
	json = {
		encode = function(value: any)
			return tostring(value)
		end,
	},
	log = { warn = function(...) end, info = function(...) end },
}
publish.channel().send("/unused", "x")
print(script)
