--!nonstrict
-- omp changes its session in a pane (`/new`): its feed names the new one some
-- seconds before Tern does. The card's facts are the new session's at once.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok host switch: " .. name)
end

local DIR = "/test/.omp/run/simul"
local OLD, NEW, OTHER = "/s/2026_old.jsonl", "/s/2026_new.jsonl", "/s/2026_other.jsonl"

function Cases.run()
	local now = 1793840200
	H.time = function() return now end
	H.tern.on = function() end
	H.tern.json.decode = json.decode
	H.tern.json.encode = json.encode
	H.tern.fs.write = function(path, text) H.files[path] = text end
	H.values.tern = "/opt/tern"
	H.tern.pane = { list = function() return { { pane = 5, title = "omp" }, { pane = 6, title = "omp" } } end }
	local named = { [5] = OLD, [6] = OTHER }
	local spawned = 0
	local two_windows, delayed = false, nil
	H.tern.process.run = function(argv, _opts, callback)
		local result = { status = 0, stdout = "", stderr = "" }
		if argv[2] == "inspect" then
			local rows = {}
			for pane, path in named do table.insert(rows, string.format('{"pane":%d,"omp_session_file":%s}', pane, json.quote(path))) end
			local clients = if two_windows then '"clients":[{"kind":"window","window":""},{"kind":"window","window":"2"}],' else ""
			result.stdout = "{" .. clients .. '"panes":[' .. table.concat(rows, ",") .. "]}"
		elseif two_windows and named[5] ~= nil and argv[1] == "/bin/sh" and string.find(argv[3], "inspect --window", 1, true)
			and table.find(argv, "2", 6) then
			local snapshot = named[5]
			delayed = function()
				result.stdout = '@@ [2] {"panes":[{"pane":5,"omp_session_file":' .. json.quote(snapshot) .. '}]}\n'
				callback(result, H.cx)
			end
			return
		elseif argv[1] == "/bin/ps" and argv[2] == "-p" then
			spawned += 1
			result.stdout = string.gsub(argv[3], ",", "\n") .. "\n"
		end
		if callback then callback(result, H.cx) end
	end
	local function feed(id, path, pid, pane, text)
		H.files[DIR .. "/" .. id .. ".json"] = json.encode({
			schema = 1, writer = "tern-radar-feed", session_id = id, session_file = path, cwd = "/w", pid = pid, pane = pane,
			bound_at = now - 50, heartbeat_s = 60, updated_at = now, seq = 1, rev = 1, state = "idle", state_since = now - 10,
			compacting = false, retrying = false, run = { will_continue = false }, step = { index = 0 },
			turn = { working = false, steers = json.decode("[]"), last = if text ~= nil then { id = "m", at = now - 10, stop = "stop", text = text, final_tail = text, final_chars = #text } else nil },
			tools = json.decode("[]"), subagents = json.decode("[]"), tools_full_omitted = false,
		})
	end
	feed("old", OLD, 42, 5, "The old reply")
	feed("other", OTHER, 43, 6, "Another agent")
	local host = require("../../host")
	local function again()
		now += 2
		H.clock += 2000
		host.tick()
	end
	again()
	again()
	again()
	local function facts(pane) local link = host.links()[pane]; return if link ~= nil then link.facts else nil end
	check("setup: the card has the old session's reply", facts(5) ~= nil and facts(5).omp_session == "old" and facts(5).text == "The old reply")

	-- `/new`: omp writes the new feed, removes the old one; Tern still names the old.
	feed("new", NEW, 42, 5, nil)
	H.files[DIR .. "/old.json"] = nil
	local before = spawned
	again()
	check("the next look has the new session, with no old reply", facts(5) ~= nil and facts(5).omp_session == "new" and facts(5).text == nil and facts(5).cleared == "",
		facts(5) and facts(5).omp_session)
	check("with no look at the process again", spawned == before, spawned - before)
	check("another pane keeps its own", facts(6).omp_session == "other")
	H.clock += 11000
	again()
	check("a look at Tern, which still names the old one, does not bring it back", host.links()[5].path == NEW, host.links()[5].path)
	-- A second one before Tern named the first: no older session comes back.
	feed("third", "/s/2026_third.jsonl", 42, 5, nil)
	H.files[DIR .. "/new.json"] = nil
	again()
	H.clock += 11000
	again()
	again()
	check("two switches in a row stay at the newest", host.links()[5].path == "/s/2026_third.jsonl", host.links()[5].path)
	-- And back to the first one of the two.
	feed("new", NEW, 42, 5, nil)
	H.files[DIR .. "/third.json"] = nil
	again()
	two_windows = true
	H.clock += 11000
	again()
	check("and a way back to one of them holds", host.links()[5].path == NEW, host.links()[5].path)
	named[5] = NEW
	H.clock += 11000
	again()
	check("and Tern's own word is the same file", host.links()[5].path == NEW)
	-- Window 2 answers the pre-agreement look. Its cached row becomes
	-- visible when pane 5 leaves the first window.
	delayed()
	named[5] = nil
	H.clock += 11000
	again()
	check("a delayed older look after agreement cannot undo the adoption", host.links()[5].path == NEW)
	two_windows = false
	named[5] = NEW

	-- omp exits: its feed goes and none takes its place.
	H.files[DIR .. "/new.json"] = nil
	again()
	check("an omp that ended follows no other pane's feed", host.links()[5] == nil or host.links()[5].path == NEW)
	-- Tern is right in the end, whatever a feed said before.
	named[5] = OLD
	now += 40
	H.clock += 40000
	again()
	again()
	again() -- the primary lease settles again after the gap
	check("a session Tern names later stands", host.links()[5].path == OLD, host.links()[5].path)

	-- Neither session has a feed or a readable transcript. Tern's exact
	-- file is enough to tell the window that the old turn no longer owns it.
	local function published()
		return require("../../lib/store").get(H.tern, require("../../lib/contracts").TURNS_KEY).panes["5"]
	end
	check("the old session is known without a feed", published().omp_session == "old")
	named[5] = NEW
	H.clock += 11000
	again()
	check("Tern's new session reaches the window before the first read", published().omp_session == "new"
		and published().feed == nil and published().cleared == nil and published().turn_at == nil)
	feed("new", NEW, 42, 5, nil)
	again()
	again()
	check("the feed confirms the empty conversation", published().omp_session == "new" and published().cleared == "")
	named[5] = OLD
	H.clock += 11000
	again()
	check("a late look cannot undo a feed without an adopted predecessor", published().omp_session == "new" and published().cleared == "")

	-- After agreement, a fresh return to OLD has no successor feed:
	-- the other omp owns the only publication for that session.
	named[5] = NEW
	H.clock += 11000
	again()
	named[5], named[6] = OLD, OLD
	H.files[DIR .. "/new.json"] = nil
	H.files[DIR .. "/other.json"] = nil
	feed("old", OLD, 43, 6, "The other pane's reply")
	H.clock += 11000
	again()
	check("a confirmed switch permits a fresh return without borrowing the other pane's feed",
		host.links()[5].path == OLD and published().omp_session == "old" and published().feed == nil
			and facts(6) ~= nil and facts(6).text == "The other pane's reply")

	-- Inspect leads the feed again, but this time no second look agrees
	-- before the pane resumes the shared session.
	named[5] = OTHER
	H.clock += 11000
	again()
	check("inspect names the next session before its feed", published().omp_session == "other" and published().feed == nil)
	feed("other", OTHER, 42, 5, "A short detour")
	again()
	again()
	check("the new feed reaches the pane", facts(5) ~= nil and facts(5).text == "A short detour")
	named[5] = OLD
	H.files[DIR .. "/other.json"] = nil
	H.clock += 11000
	again()
	check("the first inspect suffices for a return to the shared session",
		host.links()[5].path == OLD and published().omp_session == "old" and published().feed == nil
			and facts(6) ~= nil and facts(6).text == "The other pane's reply")
end

return Cases
