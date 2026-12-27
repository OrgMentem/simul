-- Replay the channel's actual commands in tests/publish.test.sh. The second
-- command follows only a successful write, as in the process callback.
local publish = require("../../lib/publish")
local dir, bar, limit = ...
getfenv(publish.channel).tern = {
	runtime = { os = "macos" },
	now = function()
		return if limit then 1 else 0
	end,
	kv = {
		get = function(key: string)
			return if key == "sketchybar" then bar else nil
		end,
	},
	fs = {
		exists = function(path: string)
			return limit ~= nil and path == "/usr/bin/perl"
		end,
	},
	process = {
		run = function(argv: { string }, opts: any, cb: any)
			if limit and opts.stdin then
				assert(argv[1] == "/usr/bin/perl", "write has no process-group deadline")
				argv[4] = limit
			end
			for i, arg in argv do
				argv[i] = "'" .. string.gsub(arg, "'", "'\\''") .. "'"
			end
			print(table.concat(argv, " ") .. " || exit $?")
			if opts.stdin then
				cb({ status = 0 }, nil)
			end
		end,
	},
	json = {
		encode = function(value: any)
			return tostring(value)
		end,
	},
	log = { warn = function(...) end, info = function(...) end },
}
publish.channel().send(dir, "x")
