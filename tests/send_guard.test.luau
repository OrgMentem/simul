-- Run with: luau tests/send_guard.test.luau
-- What Simul says to an omp before Tern types a card's text (FEED.md §4.17).
local Guard = require("../lib/send_guard")
local T = require("./helpers/check")
local check = T.check

local now = os.time()
local function feed(change: { [string]: any }?): any
	local value: any = { schema = 1, writer = "tern-radar-feed", session_id = "new", pid = 42, pane = 5, updated_at = now, sends = {}, guard = 1 }
	for key, v in change or {} do value[key] = if v == "none" then nil else v end
	return value
end
local WANT = { id = "900.a:1", session = "old", fp = "5:0123456789abcdef", loose = "5:0123456789abcdef" }

local function api(fails: boolean?, feeds: { [string]: any }?): (any, { [string]: any })
	local files: { [string]: any } = {}
	return {
		getenv = function(name: string): string? return if name == "SIMUL_FEED_DIR" then "/feed" else nil end,
		json = { encode = function(v: any) return v end, decode = function(v: any) return (feeds or {})[string.match(v, "|(.+)$") :: string] end },
		fs = {
			write = function(path: string, value: any)
				if fails then error("no folder") end
				files[path] = value
			end,
			remove = function(path: string) files[path] = nil end,
			-- The feed folder: `feeds`, by name.
			list = function(path: string): { string }
				local names = {}
				for name in if path == "/feed" then feeds or {} else {} do table.insert(names, name) end
				return names
			end,
			read = function(path: string): any
				local name = string.sub(path, #"/feed/" + 1)
				local value = (feeds or {})[name]
				if value == nil then error("no file") end
				-- Text, as omp writes it; the decoder gives the table.
				return string.format('{"pane":%s,"turn":{}}|%s', tostring(value.pane), name)
			end,
		},
	}, files
end

do
	local host, files = api()
	local back = Guard.expect(host, feed(), 5, WANT)
	local path, said = next(files)
	check("omp hears of the text in the folder of its process", path ~= nil and string.match(path :: string, "^/feed/expect/42/%d+%-900%-a%-1%.json$") ~= nil, path)
	check("with its session, its fingerprints and an end", said ~= nil and said.session == "old" and said.fp == WANT.fp and said.loose == WANT.loose
		and said["until"] - said.at == Guard.UNTIL_S)
	check("the end comes before the card stops waiting", Guard.UNTIL_S < require("../lib/contracts").TIME.receipt_timeout_s)
	if back ~= nil then back() end
	check("a text that Tern did not type is taken back", next(files) == nil)
end

for name, value in {
	["an omp without the guard"] = feed({ guard = "none" }),
	["a guard of another kind"] = feed({ guard = 2 }),
	["another pane's omp on the session"] = feed({ pane = 6 }),
	["a stale feed"] = feed({ updated_at = now - 3600 }),
	["a feed with no pid"] = feed({ pid = "none" }),
	["a pid that is no number of a process"] = feed({ pid = 4.5 }),
	["a feed that is none"] = false,
} do
	local host, files = api()
	check("says nothing to " .. name, Guard.expect(host, value, 5, WANT) == nil and next(files) == nil)
end
check("a file that cannot be written says nothing", Guard.expect((api(true)), feed(), 5, WANT) == nil)

-- A killed writer can leave a newer file than the replacement in its pane.
do
	local dead = feed({ session_id = "old", pid = 41 })
	local feeds = { ["old.json"] = dead }
	local host, files = api(false, feeds)
	local want = { id = WANT.id, session = WANT.session, fp = WANT.fp, pid = 42 }
	check("a fresh file from the previous process cannot overrule Tern", Guard.by_pane(host, 5, now, true, 42) == nil)
	check("the previous process gets no guard file", Guard.expect(host, dead, 5, want) == nil and next(files) == nil)
	feeds["new.json"] = feed({ updated_at = now - 1 })
	check("only the current process can name its session ahead of Tern", Guard.by_pane(host, 5, now, true, 42) == feeds["new.json"])
	local back, told = Guard.expect(host, dead, 5, want)
	check("the guard reaches the current process instead", back ~= nil and told == "new" and string.find((next(files)) :: any, "/feed/expect/42/", 1, true) == 1)
end

-- omp has moved to its new session, and Tern still names the old one: its
-- feed file is gone, and the new one names the pane.
do
	local moved = { ["new.json"] = feed(), ["else.json"] = feed({ session_id = "else", pid = 43, pane = 6 }), [".new.json.42.tmp"] = feed({ pid = 44 }), inbox = 1 }
	local host, files = api(false, moved)
	local back, told = Guard.expect(host, nil, 5, WANT)
	check("a gone feed file: the omp is found by its pane", back ~= nil and string.find((next(files)) :: any, "/feed/expect/42/", 1, true) == 1, next(files))
	check("and its receipts are in that feed", told == "new", told)
	moved["dead.json"] = feed({ session_id = "dead", pid = 41, updated_at = now - 80 })
	moved["fifty.json"] = feed({ session_id = "fifty", pid = 50, pane = 55 })
	for name, value in { ["a stale file"] = feed({ updated_at = now - 3600 }), ["another pane's file"] = feed({ pane = 6 }) } do
		host, files = api(false, moved)
		check(name .. " for that session: the pane's newest feed counts", Guard.expect(host, value, 5, WANT) ~= nil and string.find((next(files)) :: any, "/feed/expect/42/", 1, true) == 1, next(files))
	end
	host, files = api(false, moved)
	check("and no omp of another pane", Guard.expect(host, nil, 7, WANT) == nil and next(files) == nil)
end

T.done()
