--!nonstrict
-- Run with: luau tests/history.test.luau
-- lib/history.luau: when the open card's conversation is read again, what a
-- late or failed run may change, which turns are old, one turn's units, which
-- a draw only asks for, and the runs ahead for cards nobody opened.
local History = require("../lib/history")
local Json = require("./helpers/json")

local T = require("./helpers/check")
local check = T.check

-- A `tern` with files in a table and processes that end when the test says so.
local files, runs, removed, now, changes, reads, looks
local function fresh()
	files, runs, removed, now, changes, reads, looks = {}, {}, {}, 1000, 0, 0, 0
end
fresh()
local api = {
	getenv = function(name) return if name == "SIMUL_FEED_DIR" then "/feed" else nil end,
	plugin = { dir = "/plugin" },
	log = { warn = function() end },
	json = { decode = Json.decode },
	fs = {
		read = function(path)
			reads += 1
			return files[path] or error("no file " .. path)
		end,
		exists = function(path)
			looks += 1
			return files[path] ~= nil
		end,
		list = function(root)
			local seen, out = {}, {}
			for path in files do
				local name = string.match(path, "^" .. root .. "/([^/]+)/")
				if name ~= nil and not seen[name] then seen[name] = true; table.insert(out, name) end
			end
			return out
		end,
		remove = function(path)
			table.insert(removed, path)
			files[path] = nil
		end,
	},
	process = { run = function(argv, opts, cb) table.insert(runs, { argv = argv, opts = opts, done = cb }) end },
}
local bin = "/bin/omp"
local hands = { api = api, bin = function() return bin end, now = function() return now end, changed = function() changes += 1 end }

local function turn(n, at, page) return string.format('{"n":%d,"id":"t%d","at":%s,"who":"you","head":"h","steps":0,"edits":0,"page":"%s"}', n, n, at, page) end
local function write(session, turns, pages)
	files["/feed/history/" .. session .. "/index.json"] = '{"schema":2,"session":"' .. session .. '","last":"","turns":[' .. table.concat(turns, ",") .. '],"pages":[' .. table.concat(pages, ",") .. "]}"
end
local function finish(i, status) local run = runs[i]; run.done({ status = status or 0, stderr = "" }) end
local function agent(session, started, state) return { omp_session = session, session_file = "/s/" .. session .. ".jsonl", turn_started = started, state = state or "idle" } end

-- When it reads ---------------------------------------------------------------------

local src = History.new()
files["/feed/s1.outline"] = "{}"
History.follow(src, agent("s1", 100), hands)
check("a card that opens reads its conversation", #runs == 1)
check("with omp's own binary as the runtime", runs[1].argv[1] == "/bin/omp" and runs[1].opts.env.BUN_BE_BUN == "1")
check("from its session file into its own folder, with the outline",
	table.concat(runs[1].argv, " ", 2) == "/plugin/omp/history.ts /s/s1.jsonl /feed/history/s1 --outline /feed/s1.outline", table.concat(runs[1].argv, " "))
write("s1", { turn(1, 50, "a"), turn(2, 100, "a") }, { '{"id":"a","first":1,"last":2,"bytes":9}' })
finish(1)
check("the index is there once the run ends, and the card draws again", src.index ~= nil and changes == 1)
for _ = 1, 5 do History.follow(src, agent("s1", 100), hands) end
check("a list with the same turns starts no run", #runs == 1)
History.follow(src, agent("s1", 200, "working"), hands)
check("a new turn does", #runs == 2)
History.follow(src, agent("s1", 200, "idle"), hands)
check("a turn that ends during a run waits for it", #runs == 2)
finish(2)
check("and is read right after", #runs == 3)
finish(3)

-- What a run may change ------------------------------------------------------------------

local before = src.index
now = 2000
History.follow(src, agent("s1", 300), hands)
finish(4, 1)
check("a failed run keeps the last index", src.index == before)
History.follow(src, agent("s1", 300), hands)
check("and is not tried again at once", #runs == 4)
now = 2000 + History.RETRY_S
History.follow(src, agent("s1", 300), hands)
check("but after a while", #runs == 5)
write("s2", { turn(1, 1, "z") }, { '{"id":"z","first":1,"last":1,"bytes":1}' })
local drawn = changes
History.follow(src, agent("s2", 1), hands)
check("another card shows what an earlier run left, at once, and reads it again",
	src.index ~= nil and src.index.session == "s2" and changes == drawn + 1 and #runs == 6)
check("which says nothing yet about a newer turn", not History.fresh(src, nil))
finish(5)
check("the first card's late run changes nothing", src.index.session == "s2" and not src.ran)
finish(6)
check("its own run makes it current", History.fresh(src, nil))
History.follow(src, nil, hands)
check("no open card holds nothing", src.index == nil and src.session == nil)
History.follow(src, agent("../../etc", 1), hands)
check("a session id that is no plain name reads nothing", #runs == 6 and src.session == nil)
local far = agent("s2", 1)
far.session_file, far.remote = nil, { host = "nas", state = "online" }
History.follow(src, far, hands)
check("an agent on another host is not read on this one", #runs == 6 and src.session == nil)
bin = nil
History.follow(src, agent("s2", 1), hands)
check("no omp: no run, no error", #runs == 6 and src.failed_at ~= nil)
bin = "/bin/omp"

fresh()
src = History.new()
History.follow(src, { omp_session = "s3", turn_started = nil, state = "idle" }, hands)
check("a hibernated agent is read by its session's id", runs[1].argv[3] == "s3")
files["/feed/history/s3/index.json"] = '{"schema":2,"session":"other","turns":[],"pages":[]}'
finish(1)
check("an index from another session never reaches the card", src.index == nil and not src.ran)
History.follow(src, agent("s3", nil), hands)
check("a feed that names the file retries the lookup without waiting for another turn", #runs == 2 and runs[2].argv[3] == "/s/s3.jsonl")

fresh()
files["/feed/history/gone/index.json"], files["/feed/history/live/index.json"], files["/feed/live.json"] = "{}", "{}", "{}"
History.follow(History.new(), agent("s1", 1), hands)
check("folders of sessions without a feed go, others stay", #removed == 1 and removed[1] == "/feed/history/gone", table.concat(removed, " "))

fresh()
src = History.new()
History.follow(src, agent("s1", 500), hands)
files["/feed/history/s1/index.json"] = '{"schema":2,"session":"s1","last":"","skip":3,"turns":[' .. turn(4, 400, "a") .. "," .. turn(5, 500, "a") .. '],"pages":[{"id":"a","first":4,"last":5,"bytes":9}]}'
finish(1)
local compacted: any = agent("s1", 500)
compacted.compaction = { id = "c1" }
History.follow(src, compacted, hands)
check("a compaction after the turn's end is read too", #runs == 2)
finish(2)
compacted.compaction.after = 24000
History.follow(src, compacted, hands)
check("a rescue on the same compaction refreshes its size", #runs == 3)
finish(3)
check("a very long conversation's index leaves the oldest turns out, and the others keep their numbers",
	#src.index.turns == 5 and src.index.turns[5].n == 5 and src.index.turns[4].n == 4 and History.old(src.index, 500) == 4 and src.index.turns[1].page == "")
-- The agent stayed idle under the same prompt, but /tree discarded a reply.
compacted.tree = { from = "reply2", to = "reply1", at = 520 }
History.follow(src, compacted, hands)
check("a move within the same turn reads the new branch", #runs == 4 and not src.ran)
compacted.tree = table.clone(compacted.tree)
History.follow(src, compacted, hands)
finish(4)
compacted.tree = nil
History.follow(src, compacted, hands)
compacted.tree = { from = "reply2", to = "reply1", at = 521, raw_at = 520 }
History.follow(src, compacted, hands)
check("the same move costs no second read, even after a missed feed or clock correction", #runs == 4 and src.ran)
compacted.tree = { from = "reply1", to = "reply2", at = 520 }
History.follow(src, compacted, hands)
check("a different branch at the same time reads again", #runs == 5)
finish(5)
-- A script that fails each time.
local waits = {}
History.follow(src, agent("s1", 600), hands)
for _ = 1, 8 do
	finish(#runs, 1)
	local from, count = now, #runs
	while #runs == count do
		now += 5
		History.follow(src, agent("s1", 600), hands)
	end
	table.insert(waits, now - from)
end
check("a run that fails again waits longer each time, up to five minutes", table.concat(waits, " ") == "10 20 40 80 160 320 320 320", table.concat(waits, " "))
finish(#runs)
finish(#runs, 1)
check("one that ended well begins anew", src.fails == 1)
History.follow(src, nil, hands)

-- Which turns are old ---------------------------------------------------------------------

local index = { turns = { { n = 1, at = 100 }, { n = 2, at = 200 }, { n = 3, at = 300 } }, pages = {} }
check("the card's own turn is not old", History.old(index, 300) == 2)
check("nor when the file dates it a second apart", History.old(index, 301.2) == 2 and History.old(index, 299.1) == 2)
check("a prompt that the file does not hold yet makes every turn old", History.old(index, 400) == 3)
check("a newer prompt that the feed has not told yet is not old", History.old(index, 200) == 1)
check("without a feed the last turn is the card's", History.old(index, nil) == 2)
do
	local close = { turns = { { n = 1, id = "a", at = 20 }, { n = 2, id = "b", at = 21 } } }
	local old, unsure = History.old(close, 20)
	check("two close starts give only a display position, not a rewind", old == 0 and unsure)
	old, unsure = History.old(close, 21, nil, "a")
	check("the visible prompt's entry wins over an exact clock match", old == 0 and not unsure)
	old, unsure = History.old(close, 20, nil, "b")
	check("the later entry also works without a distinct date", old == 1 and not unsure)
	check("a known entry makes the index current despite clock skew", History.fresh({ index = close, ran = false } :: any, 50, nil, "b"))
end
check("an empty conversation has none", History.old({ turns = {}, pages = {} }, 5) == 0 and History.old({ turns = {}, pages = {} }, nil) == 0)

check("an index with the turn that began then, or a later one, is complete before it",
	History.fresh({ index = index, ran = false } :: any, 300) and History.fresh({ index = index, ran = false } :: any, 301.5)
		and History.fresh({ index = index, ran = false } :: any, 200))
check("one that stops short of it is not, until a run read the session since",
	not History.fresh({ index = index, ran = false } :: any, 400) and not History.fresh(History.new(), 1) and History.fresh({ index = index, ran = true } :: any, 400))

-- omp dates its own message when it came, and takes it when the turn before is over.
local woke = { turns = { { n = 1, at = 100 }, { n = 2, at = 200, msg = "m2" }, { n = 3, at = 203, msg = "m3" } }, pages = {} }
check("a turn that omp's message opened is found by the message, however long that waited",
	History.old(woke, 260, "m3") == 2 and History.old(woke, 204, "m2") == 1)
check("one that the file does not hold yet makes every turn old", History.old(woke, 203.5, "m4") == 3)
check("your prompt right after such a message is not that turn", History.old(woke, 204) == 3)
check("an index is complete with that message in it, or a turn after it", History.fresh({ index = woke, ran = false } :: any, 260, "m3")
	and History.fresh({ index = woke, ran = false } :: any, 150, "m1") and not History.fresh({ index = woke, ran = false } :: any, 203.5, "m4"))

-- One turn ---------------------------------------------------------------------------------

fresh()
src = History.new()
History.follow(src, agent("s1", 100), hands)
write("s1", { turn(1, 50, "a"), turn(2, 100, "a") }, { '{"id":"a","first":1,"last":2,"bytes":9}', '{"id":"b","first":2,"last":2,"bytes":9}' })
files["/feed/history/s1/p-a.json"] = '[{"k":"prompt","n":1,"id":"1"},{"k":"text","n":1,"id":"2"},{"k":"prompt","n":2,"id":"3"}]'
files["/feed/history/s1/p-b.json"] = '[{"k":"text","n":2,"id":"4"}]'
finish(1)
local before_reads = reads
check("a draw reads no file: the turn is not here yet", History.turn(src, 2) == nil and reads == before_reads)
check("both pages it asked for come outside the draw, in one call", History.fetch(src, hands) and reads == before_reads + 2)
local units = History.turn(src, 2)
check("a turn over two pages comes whole, in order", units ~= nil and #units == 2 and units[1].id == "3" and units[2].id == "4")
check("nothing more to fetch", not History.fetch(src, hands))
files["/feed/history/s1/p-a.json"] = nil
check("a page is read once", History.turn(src, 1) ~= nil)
local paged = { turns = {}, pages = { { id = "p", first = 1, last = 2 }, { id = "q", first = 2, last = 2 }, { id = "r", first = 2, last = 5 }, { id = "s", first = 6, last = 6 } } } :: any
check("the pages of a turn, by their ids",
	History.pages(paged, 1) == "p" and History.pages(paged, 2) == "p,q,r" and History.pages(paged, 5) == "r" and History.pages(paged, 6) == "s"
		and History.pages(paged, 7) == "" and History.pages({ turns = {}, pages = {} } :: any, 1) == "")
write("s1", { turn(1, 50, "c"), turn(2, 100, "b") }, { '{"id":"c","first":1,"last":1,"bytes":9}', '{"id":"b","first":2,"last":2,"bytes":9}' })
History.follow(src, agent("s1", 120), hands)
finish(2)
check("a new index drops the pages it does not name", src.pages.a == nil and src.pages.b ~= nil)
check("a page whose file is gone gives nothing", History.turn(src, 1) == nil and not History.fetch(src, hands))
History.follow(src, agent("s1", 120), hands)
check("and the session is read again", #runs == 3)
finish(3)
files["/feed/history/s1/p-c.json"] = "[not json"
History.turn(src, 1)
History.fetch(src, hands)
History.follow(src, agent("s1", 120), hands)
check("a page that does not read again soon costs no run at each list", #runs == 3 and files["/feed/history/s1/p-c.json"] ~= nil)
now += History.RETRY_S
History.turn(src, 1)
History.fetch(src, hands)
History.follow(src, agent("s1", 120), hands)
check("later it goes, and one run writes it again", #runs == 4 and files["/feed/history/s1/p-c.json"] == nil)
finish(4)
local whole
files["/feed/s1.outline"] = "{}"
History.unit(src, "e1:2", hands, function(value) whole = value end)
check("the whole of a unit is read on the same branch, by the outline", table.concat(runs[5].argv, " ", 4) == "/feed/history/s1 --unit e1:2 --outline /feed/s1.outline", table.concat(runs[5].argv, " "))
files["/feed/history/s1/u-e1_2.json"] = '{"text":"all of it"}'
finish(5)
check("the whole of a unit comes from its own file", whole ~= nil and whole.text == "all of it")
local told = 0
History.unit(src, "e1:2", hands, function(value) told += 1; whole = value end)
History.follow(src, nil, hands)
finish(6)
check("one whose card closed meanwhile is told so", told == 1 and whole == nil)

-- Ahead of a card -------------------------------------------------------------------------

fresh()
src = History.new()
History.follow(src, agent("f1", 1), hands)
local function other(session, started, extra)
	local a = { omp_session = session, turn_started = started, opened_by_agent = true }
	for k, v in extra or {} do a[k] = v end
	return a
end
local agents = {
	other("w1", 10), other("w2", 20, { session_file = "/s/w2.jsonl" }), other("w3", 30, { opened_by_agent = false }),
	other("w4", 40, { remote = { host = "nas" } }), other("f1", 50),
}
History.warm(api, agents, hands)
check("one run ahead: the newest turn another agent opened, here, of a card not open",
	#runs == 2 and runs[2].argv[3] == "/s/w2.jsonl" and runs[2].argv[4] == "/feed/history/w2", runs[2] and table.concat(runs[2].argv, " "))
History.warm(api, agents, hands)
check("one at a time", #runs == 2)
finish(2)
check("then the next, by its session's id when no feed names its file", #runs == 3 and runs[3].argv[3] == "w1")
finish(3, 1)
local quiet_reads, quiet_looks = reads, looks
for _ = 1, 3 do History.warm(api, agents, hands) end
check("the same turns cost nothing, a failed one too", #runs == 3 and reads == quiet_reads and looks == quiet_looks)
agents[1].turn_started = 60
History.warm(api, agents, hands)
check("a new turn is read ahead again", #runs == 4 and runs[4].argv[3] == "w1")
check("and holds nothing in memory", src.index == nil)
finish(4)

T.done()
