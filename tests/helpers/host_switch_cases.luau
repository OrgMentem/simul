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
	H.values.tern = "/opt/tern"
	H.tern.pane = { list = function() return { { pane = 5, title = "omp" }, { pane = 6, title = "omp" } } end }
	local named = { [5] = OLD, [6] = OTHER }
	local spawned = 0
	H.tern.process.run = function(argv, _opts, callback)
		local result = { status = 0, stdout = "", stderr = "" }
		if argv[2] == "inspect" then
			local rows = {}
			for pane, path in named do table.insert(rows, string.format('{"pane":%d,"omp_session_file":%s}', pane, json.quote(path))) end
			result.stdout = '{"panes":[' .. table.concat(rows, ",") .. "]}"
		elseif argv[1] == "/bin/ps" then
			spawned += 1
			result.stdout = "42\n43\n"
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
	H.clock += 11000
	again()
	check("and a way back to one of them holds", host.links()[5].path == NEW, host.links()[5].path)
	named[5] = NEW
	H.clock += 11000
	again()
	check("and Tern's own word is the same file", host.links()[5].path == NEW)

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
	check("a session Tern names later stands", host.links()[5].path == OLD, host.links()[5].path)
end

return Cases
