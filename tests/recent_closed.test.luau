--!nonstrict
-- Run with: luau tests/recent_closed.test.luau
-- lib/recent_closed.luau: an agent the next list no longer holds is a closed
-- session of the idle lane; one in a closed window's sessions is not; a
-- resumed one waits while its resume does, then goes; one that comes back
-- live goes; after TTL_S it goes.
local RecentClosed = require("../lib/recent_closed")
local T = require("./helpers/check")
local check = T.check

local function agent(pane, file)
	return { pane = pane, state = "idle", lane = "idle", title = "A" .. pane, cwd = "/w/p" .. pane, session_file = file }
end

local before = { agents = { agent(1, "/s/1.jsonl"), agent(2, "/s/2.jsonl"), agent(3, nil), agent(4, "/s/4.jsonl") } }
local after = { agents = { agent(2, "/s/2.jsonl") }, background = { { pane = 4 } } }
RecentClosed.note(before, after, 1000)
local rows = RecentClosed.view(1000, nil)
check("a closed agent with a session file is a row", #rows == 1 and rows[1].file == "/s/1.jsonl", #rows)
check("an agent in a closed window's sessions is not closed", rows[1].file ~= "/s/4.jsonl")

-- A fallback file for an agent without one (the fixture's stand-ins).
RecentClosed.note({ agents = { agent(3, nil) } }, { agents = {} }, 1010, function(p) return "/f/" .. p end)
rows = RecentClosed.view(1010, nil)
check("the newest closed comes first", #rows == 2 and rows[1].file == "/f/3", rows[1] and rows[1].file)

RecentClosed.resumed("/f/3")
check("a resumed row stays while its resume waits", #RecentClosed.view(1010, { ["/f/3"] = {} }) == 2)
check("then it goes", #RecentClosed.view(1010, {}) == 1)

RecentClosed.note({ agents = {} }, { agents = { agent(9, "/s/1.jsonl") } }, 1020)
check("a session live again leaves the rows", #RecentClosed.view(1020, nil) == 0)

RecentClosed.note({ agents = { agent(5, "/s/5.jsonl") } }, { agents = {} }, 2000)
check("a row stays for TTL_S", #RecentClosed.view(2000 + RecentClosed.TTL_S, nil) == 1)
check("and goes after it", #RecentClosed.view(2001 + RecentClosed.TTL_S, nil) == 0)
check("a resume finds its session", RecentClosed.lookup("/s/5.jsonl") ~= nil)

T.done()
