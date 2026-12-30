--!strict
-- Run with: luau tests/past.test.luau
-- Past sessions (lib/past.luau): the look's output read into sessions per
-- folder, titles as omp's picker gives them, the stored value read back and
-- kept under its cap, and the store the host and the roster share (claims and
-- the directories the rosters want). The script itself runs in
-- tests/past.test.sh.
local C = require("../lib/contracts")
local Past = require("../lib/past")
local json = require("./helpers/json")

local T = require("./helpers/check")
local check = T.check

local decode = json.decode
local q = json.quote

local function slot(title: string): string
	return '{"type":"title","v":1,"title":' .. q(title) .. ',"source":"auto","pad":"    "}'
end
local function header(title: string?): string
	return '{"type":"session","version":3,"id":"x","cwd":"/w"' .. (if title ~= nil then ',"title":' .. q(title) else "") .. "}"
end
local function user(content: string): string
	return '{"type":"message","id":"u","message":{"role":"user","content":' .. content .. "}}"
end
local MODEL = '{"type":"model_change","id":"m","model":"anthropic/claude"}'

-- Titles ---------------------------------------------------------------------
do
	check("title: the title slot", Past.title({ slot("Simul: Fix it"), header("an older name") }, decode) == "Simul: Fix it")
	check(
		"title: an empty slot means no title, so the header's does not count and the first user message does",
		Past.title({ slot(""), header("an older name"), MODEL, user(q("review my inbox\nand more")) }, decode) == "review my inbox"
	)
	check("title: no slot gives the header's title", Past.title({ header("Old style"), MODEL }, decode) == "Old style")
	check(
		"title: the user message's first text part",
		Past.title({ slot(""), header(nil), user('[{"type":"image"},{"type":"text","text":"  look at this  "}]') }, decode) == "look at this"
	)
	check("title: control characters go, spaces are trimmed", Past.title({ slot("  A\tB\1C  ") }, decode) == "ABC")
	check("title: nothing to name it by gives nil", Past.title({ slot(""), header(nil), MODEL }, decode) == nil)
	check("title: a line cut by the read cap is skipped", Past.title({ slot(""), '{"type":"message","id":"u","message":{"role":"user","content":"cut her' }, decode) == nil)
	check("title: a title slot after the first line is not the slot", Past.title({ header("Header"), slot("Late slot") }, decode) == "Header")
	local long = string.rep("é", C.LIMIT.title + 20)
	local cut = Past.title({ slot(long) }, decode)
	check("title: cut at LIMIT.title characters, on a character boundary", cut ~= nil and utf8.len(cut) == C.LIMIT.title, tostring(cut and utf8.len(cut)))
	check("title: a nerd-font icon stays", Past.title({ slot("\u{f0b25} SRC: Set logos") }, decode) == "\u{f0b25} SRC: Set logos")
end

-- The script's output ----------------------------------------------------------
do
	local out = table.concat({
		"@@@ dir /s/-@dev-a",
		"@@@ file 1700000300 /s/-@dev-a/2026-10-02_b.jsonl",
		slot("Newest"),
		header("ignored"),
		'{"type":"model_change","id":"m","model":"cut',
		"@@@ file 1700000200 /s/-@dev-a/2026-10-01_a b.jsonl",
		slot(""),
		header(nil),
		user(q("second, by its message")),
		"@@@ file 1700000100 /s/-@dev-a/2026-09-30_c.jsonl",
		slot(""),
		header(nil),
		MODEL,
		"@@@ dir /s/-@dev-empty",
		"@@@ dir /s/-@dev-b",
		"@@@ file 1700000050 /s/-@dev-b/x.jsonl",
		slot("Only one"),
		"",
	}, "\n")
	local found = Past.parse(out, decode)
	local a = found["/s/-@dev-a"]
	check("parse: every folder listed, newest first", a ~= nil and #a == 2 and a[1].title == "Newest" and a[2].title == "second, by its message", a and tostring(#a))
	check("parse: the path and the mtime of each session, a space in a name kept", a ~= nil and a[1].file == "/s/-@dev-a/2026-10-02_b.jsonl" and a[1].at == 1700000300 and a[2].file == "/s/-@dev-a/2026-10-01_a b.jsonl")
	check("parse: a session with no title and no message is left out", a ~= nil and #a == 2)
	check("parse: a folder with no past session has an empty list", found["/s/-@dev-empty"] ~= nil and #found["/s/-@dev-empty"] == 0)
	check("parse: the next folder's sessions are its own", found["/s/-@dev-b"] ~= nil and #found["/s/-@dev-b"] == 1 and found["/s/-@dev-b"][1].title == "Only one")
	local none = Past.parse("", decode)
	check("parse: no output, no folders", next(none) == nil)
	local failed = Past.parse(out .. "@@@ failed\n@@@ dir /s/after\n", decode)
	check("parse: a read error discards only the failed folder, even after a header",
		failed["/s/-@dev-b"] == nil and #failed["/s/-@dev-a"] == 2 and #failed["/s/after"] == 0)
	local many = { "@@@ dir /d" }
	for i = 1, C.LIMIT.past + 3 do
		table.insert(many, string.format("@@@ file %d /d/%d.jsonl", 2000 - i, i))
		table.insert(many, slot("s" .. i))
	end
	check("parse: at most LIMIT.past per folder", #Past.parse(table.concat(many, "\n"), decode)["/d"] == C.LIMIT.past)

	-- omp gives `/u/a-b` and `/u/a/b` one session folder: each session goes
	-- to the directory its header names.
	local function sess(cwd: string?): string
		return '{"type":"session","version":3,"id":"x"' .. (if cwd ~= nil then ',"cwd":' .. q(cwd) else "") .. "}"
	end
	local shared = table.concat({
		"@@@ dir /s/-a-b",
		"@@@ file 300 /s/-a-b/3.jsonl", slot("dash"), sess("/u/a-b"),
		"@@@ file 200 /s/-a-b/2.jsonl", slot("slash"), sess("/u/a/b"),
		"@@@ file 100 /s/-a-b/1.jsonl", slot("old, no folder"), sess(nil),
		"@@@ dir /s/--private-tmp-t--",
		"@@@ file 50 /s/--private-tmp-t--/t.jsonl", slot("tmp"), sess("/private/tmp/t"),
		"@@@ dir /s/-c",
		"@@@ file 40 /s/-c/c.jsonl", slot("case"), sess("/u/C"),
		"",
	}, "\n")
	local found2, cwds = Past.parse(shared, decode)
	check("parse: the folder each header names, by file", cwds["/s/-a-b/3.jsonl"] == "/u/a-b" and cwds["/s/-a-b/1.jsonl"] == nil)
	local function titles(list: { C.PastSession }?): string
		local out = {}
		for _, s in list or {} do table.insert(out, s.title) end
		return table.concat(out, ",")
	end
	local session_path = require("../lib/cache").session_path
	local canon = session_path("macos")
	local both = Past.assign(found2, cwds, { ["/s/-a-b"] = { "/u/a/b", "/u/a-b" }, ["/s/--private-tmp-t--"] = { "/tmp/t" }, ["/s/-c"] = { "/u/c" } }, canon, "/u")
	check("assign: each directory gets the sessions its header names; one naming none stays with the first (a project)",
		titles(both["/u/a-b"]) == "dash" and titles(both["/u/a/b"]) == "slash,old, no folder", titles(both["/u/a-b"]) .. " | " .. titles(both["/u/a/b"]))
	check("assign: /tmp is /private/tmp, and case does not count", titles(both["/tmp/t"]) == "tmp" and titles(both["/u/c"]) == "case")
	local alone = Past.assign(found2, cwds, { ["/s/-a-b"] = { "/u/a-b" } }, canon, "/u")
	check("assign: a session of another directory in the same folder is nobody's here", titles(alone["/u/a-b"]) == "dash,old, no folder" and alone["/u/a/b"] == nil and alone["/tmp/t"] == nil)
	-- omp files a session started through a link by the real path, and its
	-- header names the link: it stays with the directory of the folder.
	local linked, lcwds = Past.parse(table.concat({ "@@@ dir /s/-repo", "@@@ file 9 /s/-repo/l.jsonl", slot("via link"), sess("/u/repo-link"), "" }, "\n"), decode)
	check("assign: a header naming a link keeps its session with the folder's directory", titles(Past.assign(linked, lcwds, { ["/s/-repo"] = { "/u/repo" } }, canon, "/u")["/u/repo"]) == "via link")
	local crowd = { "@@@ dir /s/-x-y" }
	for i = 1, C.LIMIT.past + 2 do
		table.insert(crowd, string.format("@@@ file %d /s/-x-y/d%d.jsonl", 900 - i, i))
		table.insert(crowd, slot("d" .. i))
		table.insert(crowd, sess("/u/x-y"))
	end
	table.insert(crowd, "@@@ file 1 /s/-x-y/s.jsonl"); table.insert(crowd, slot("s")); table.insert(crowd, sess("/u/x/y")); table.insert(crowd, "")
	local keep = C.LIMIT.past * 2
	local cf, cc = Past.parse(table.concat(crowd, "\n"), decode, keep)
	local split = Past.assign(cf, cc, { ["/s/-x-y"] = { "/u/x-y", "/u/x/y" } }, canon, "/u")
	check("assign: directories sharing a folder each keep up to LIMIT.past", #split["/u/x-y"] == C.LIMIT.past and titles(split["/u/x/y"]) == "s")
	local starved = Past.assign(cf, cc, { ["/s/-x-y"] = { "/u/x-y", "/u/x/y", "/u/x:y" } }, canon, "/u")
	check("assign: a directory sharing the folder with no session here keeps an empty list for the index to fill", starved["/u/x:y"] ~= nil and #starved["/u/x:y"] == 0)
	local single = Past.assign(cf, cc, { ["/s/-x-y"] = { "/u/x:y" } }, canon, "/u")
	check("assign: even the only requested directory can lose all the recent rows to another header",
		single["/u/x:y"] ~= nil and #single["/u/x:y"] == 0 and single["/u/x-y"] == nil)
	local restored = Past.read(Past.value(single, 1, function() return 100 end))
	check("read: a stored empty history stays available for the index", restored["/u/x:y"] ~= nil and #restored["/u/x:y"] == 0)
	local aliases = Past.assign(found2, cwds, { ["/s/--private-tmp-t--"] = { "/private/tmp/t", "/tmp/t" } }, canon, "/u")
	check("assign: the card and its primary can spell one directory differently",
		titles(aliases["/private/tmp/t"]) == "tmp" and titles(aliases["/tmp/t"]) == "tmp")
	local linux = Past.assign(found2, cwds, { ["/s/--private-tmp-t--"] = { "/tmp/t", "/private/tmp/t" } }, session_path("linux"), "/u")
	check("assign: Linux does not share history between /tmp and /private/tmp", titles(linux["/private/tmp/t"]) == "tmp" and #linux["/tmp/t"] == 0)
	local collision = Past.assign({ ["/s/--tmp-a-b--"] = { { file = "s", at = 1, title = "Other" } } },
		{ s = "/tmp/a-b" }, { ["/s/--tmp-a-b--"] = { "/tmp/a/b" } }, session_path("linux"), "/u")
	check("assign: Linux checks colliding absolute slugs without /private", #collision["/tmp/a/b"] == 0)
end

-- The command line and stdin ------------------------------------------------------
do
	local argv = Past.argv({ "/s/a", "/s/b c" }, "linux")
	check(
		"argv: sh -c with the script, the caps, the system, then the folders",
		argv[1] == "/bin/sh" and argv[2] == "-c" and argv[3] == Past.SCRIPT and argv[4] == "sh" and argv[5] == tostring(C.LIMIT.past) and argv[6] == tostring(C.LIMIT.past_head) and argv[7] == "linux" and argv[8] == "/s/a" and argv[9] == "/s/b c" and #argv == 9
	)
	check("stdin: the base names of the live files, one per line", Past.stdin({ "/s/-@a/1_x.jsonl", "/s/-@b/2_y.jsonl" }) == "1_x.jsonl\n2_y.jsonl" and Past.stdin({}) == "")
end

-- The stored value ----------------------------------------------------------------
do
	local raw = {
		schema = C.SCHEMA,
		at = 5,
		dirs = {
			["/w/a"] = { { file = "/s/1.jsonl", title = "One", at = 3 }, { file = "", title = "no file", at = 2 }, { title = "no file field", at = 1 } },
			["/w/b"] = { { file = "/s/2.jsonl", title = "", at = 1 } },
			[""] = { { file = "/s/3.jsonl", title = "no directory", at = 1 } },
		},
	}
	local read = Past.read(raw)
	check("read: valid sessions only; a directory left with none drops out", read["/w/a"] ~= nil and #read["/w/a"] == 1 and read["/w/a"][1].title == "One" and read["/w/b"] == nil and read[""] == nil)
	check("read: another schema or a non-table gives none", next(Past.read({ schema = 1, dirs = raw.dirs })) == nil and next(Past.read("x")) == nil and next(Past.read(nil)) == nil)

	local big: { [string]: { C.PastSession } } = {}
	for d = 1, 3 do
		local list = {}
		for i = 1, C.LIMIT.past do
			table.insert(list, { file = "/s/" .. d .. "/" .. i .. ".jsonl", title = string.rep("t", 100), at = 100 - i })
		end
		big["/w/" .. d] = list
	end
	-- A stand-in for the encoded length: 2000 bytes a session, so the 30 are over the cap.
	local function size(v: any): number
		local n = 0
		for _, list in v.dirs do
			n += #list * 2000
		end
		return n
	end
	local value = Past.value(big, 9, size)
	local total = 0
	for _, list in value.dirs do
		total += #list
	end
	check("value: under the cap, the oldest sessions go first, the input stays", size(value) <= C.LIMIT.past_bytes and total == C.LIMIT.past_bytes // 2000 and #big["/w/1"] == C.LIMIT.past, tostring(total))
	check("value: the newest of each directory stay", value.dirs["/w/1"][1].file == "/s/1/1.jsonl" and value.dirs["/w/3"][1].file == "/s/3/1.jsonl")
	check("value: schema and time", value.schema == C.SCHEMA and value.at == 9)
end

-- The shared store: sets, claims, wants ----------------------------------------------------
do
	Past.reset()
	local s1 = { file = "/s/1.jsonl", title = "One", at = 10 }
	local s2 = { file = "/s/2.jsonl", title = "Two", at = 5 }
	local rev0 = Past.rev()
	check("same: detects change without committing it", not Past.same({ ["/w"] = { s1, s2 } }) and Past.rev() == rev0 and next(Past.all()) == nil)
	check("set: a change counts", Past.set({ ["/w"] = { s1, s2 } }) == true and Past.rev() == rev0 + 1)
	check("set: the same sessions again change nothing", Past.set({ ["/w"] = { table.clone(s1), table.clone(s2) } }) == false and Past.rev() == rev0 + 1)
	check("same: recognizes the committed sessions", Past.same({ ["/w"] = { table.clone(s1), table.clone(s2) } }))
	check("set: a renamed session is a change", Past.set({ ["/w"] = { { file = s1.file, title = "One renamed", at = 10 }, s2 } }) == true)
	Past.set({ ["/w"] = { s1, s2 } })

	-- A directory with no sessions never enters the store, so coverage tells a
	-- finished look apart from one that has not run (a reload's saved cursor
	-- waits on it, lib/view_state.luau).
	local revc = Past.rev()
	check("covered: nothing before a look", not Past.covered(nil) and not Past.covered("/empty"))
	Past.cover({ "/w", "/empty" })
	check("cover: an empty directory counts as looked at", Past.covered("/empty") and Past.covered(nil) and Past.all()["/empty"] == nil)
	check("cover: new coverage grows the revision, so waiting rosters look again", Past.rev() == revc + 1)
	Past.cover({ "/w" })
	check("cover: the same directories again change nothing", Past.rev() == revc + 1)
	Past.reset()
	check("reset: forgets the coverage", not Past.covered("/empty"))
	Past.set({ ["/w"] = { s1, s2 } })

	local rev1 = Past.rev()
	Past.claim(s1.file, 100)
	local view = Past.view(50)
	check("claim: the claimed session leaves the lines, the next one is the last", #view["/w"] == 1 and view["/w"][1].file == s2.file and Past.rev() == rev1 + 1)
	check("claim: the store keeps it", #Past.all()["/w"] == 2)
	check("claim: claimed until its time", Past.claimed(s1.file, 99) and not Past.claimed(s1.file, 100))
	check("claim: run out, it shows again", #Past.view(100)["/w"] == 2)
	Past.claim(s2.file, 200)
	Past.claim(s1.file, 200)
	check("claim: a directory with every session claimed keeps its empty history for the index", #Past.view(150)["/w"] == 0)
	Past.release(s1.file)
	Past.release(s2.file)
	check("release: both show again", #Past.view(150)["/w"] == 2)
	Past.claim(s1.file, 200)
	Past.claim(s2.file, 200)
	local before = Past.rev()
	Past.running({ "/elsewhere/link/1.jsonl", "/s/other.jsonl" })
	check("running: a look that left a claimed file out ends its claim, matched by base name", not Past.claimed(s1.file, 150) and Past.claimed(s2.file, 150) and Past.rev() > before)
	Past.release(s2.file)

	Past.want(1, { "/w/b", "/w/a" })
	Past.want(2, { "/w/a", "/w/c", "" })
	local wanted = Past.wanted()
	check("want: every roster's directories, sorted, each once, no empty one", table.concat(wanted, ",") == "/w/a,/w/b,/w/c")
	Past.want(1, nil)
	check("want: a closed roster's directories go", table.concat(Past.wanted(), ",") == "/w/a,/w/c")
	Past.want(3, { "/w/d" }, { "/w-a", "/w/c" })
	check("want: extras come after every project, and a project's folder only once", table.concat(Past.wanted(), ",") == "/w/a,/w/c,/w/d,/w-a")
	Past.reset()
end

-- Summaries: the file name's start time, the facts read back (a cut text, an
-- omp URL), and the store the explorer asks (lib/past.luau `ask`, `asked`,
-- `put`, `summaries`). The script itself runs in tests/summary.test.sh.
do
	check("started: the start time of an omp session file's name", Past.started("/s/-w/2026-11-05T02-42-17-496Z_01a1.jsonl") == 1793846537.496 and Past.started("/s/notes.jsonl") == nil)
	local out = table.concat({
		"@@@ sum /s/-w/2026-11-05T02-42-17-496Z_a.jsonl",
		"S 123",
		'A "content":"fix the \\"rounding\\"\\n',
		'E "timestamp":"2026-11-05T03:00:17.496Z"',
		'O "type":"text","text":"Done: **3** files\\u00e9"',
		'M "model":"anthropic/claude-opus-5-5"',
		"T 4",
		"F lib/a.luau",
		"F conflict://1",
		"F lib/b.luau",
		"@@@ sum /s/-w/2026-11-04T00-00-00-000Z_b.jsonl",
		"S 9",
		"A ",
		"E ",
		"M ",
		"@@@ sum /s/-w/gone.jsonl",
		"",
	}, "\n")
	local found = Past.parse_summaries(out, decode)
	local a = found["/s/-w/2026-11-05T02-42-17-496Z_a.jsonl"]
	check("parse_summaries: a prompt cut at the cap (its broken escape dropped) ends in an ellipsis", a ~= nil and a.prompt == 'fix the "rounding"…', a and a.prompt)
	check("parse_summaries: the reply decoded, the model without its provider", a ~= nil and a.outcome == "Done: **3** filesé" and a.model == "claude-opus-5-5")
	check("parse_summaries: 18 minutes from the name's time to the last message, 4 turns", a ~= nil and a.ended ~= nil and a.started ~= nil and a.ended - a.started == 18 * 60 and a.turns == 4)
	check("parse_summaries: files without omp URLs", a ~= nil and a.files ~= nil and table.concat(a.files, ",") == "lib/a.luau,lib/b.luau" and a.more == nil)
	check("parse_summaries: no prompt and no reply, or no facts at all, is no summary", found["/s/-w/2026-11-04T00-00-00-000Z_b.jsonl"] == nil and found["/s/-w/gone.jsonl"] == nil)
	local cut = Past.parse_summaries('@@@ sum /s/cut.jsonl\nO "type":"text","text":"wait\n', decode)["/s/cut.jsonl"]
	local whole = Past.parse_summaries('@@@ sum /s/whole.jsonl\nO "type":"text","text":"wait…"\n', decode)["/s/whole.jsonl"]
	check("parse_summaries: a cut reply carries the cut flag", cut.outcome == "wait…" and cut.outcome_cut == true)
	check("parse_summaries: a literal ellipsis does not mark a reply as cut", whole.outcome == "wait…" and whole.outcome_cut == false)
	local many = { "@@@ sum /s/m.jsonl", 'O "type":"text","text":"ok"', "T 1" }
	for i = 1, C.LIMIT.summary_files + 1 do
		table.insert(many, "F f" .. tostring(i))
	end
	local m = Past.parse_summaries(table.concat(many, "\n"), decode)["/s/m.jsonl"]
	check("parse_summaries: at most LIMIT.summary_files files, then `more`", m ~= nil and m.files ~= nil and #m.files == C.LIMIT.summary_files and m.more == true)
	local big = Past.parse_summaries('@@@ sum /s/big.jsonl\nO "type":"text","text":"ok"\n', decode)["/s/big.jsonl"]
	check("parse_summaries: no turn count (a file over the scan cap), no file list", big ~= nil and big.turns == nil and big.files == nil)
	-- A file longer than the tail read with no reply in its tail: the read stopped, the session may have a reply.
	local cut_out = table.concat({
		"@@@ sum /s/cut.jsonl", "S " .. tostring(C.LIMIT.summary_tail_max + 1), 'A "content":"first"',
		"@@@ sum /s/edge.jsonl", "S " .. tostring(C.LIMIT.summary_tail_max), 'A "content":"first"',
		"@@@ sum /s/noprompt.jsonl", "S " .. tostring(C.LIMIT.summary_tail_max + 1), "A ",
		"@@@ sum /s/smallempty.jsonl", "S " .. tostring(C.LIMIT.summary_tail_max), "A ",
		"@@@ sum /s/found.jsonl", "S " .. tostring(C.LIMIT.summary_tail_max + 1), 'A "content":"first"', 'O "type":"text","text":"ok"',
		"",
	}, "\n")
	local cut = Past.parse_summaries(cut_out, decode)
	check("parse_summaries: a prompt but no reply in a file longer than the tail read is marked tail_cut", cut["/s/cut.jsonl"] ~= nil and cut["/s/cut.jsonl"].tail_cut == true and cut["/s/cut.jsonl"].outcome == nil)
	check("parse_summaries: a file read whole with no reply, or a reply found, is not marked", cut["/s/edge.jsonl"] ~= nil and cut["/s/edge.jsonl"].tail_cut == nil and cut["/s/found.jsonl"] ~= nil and cut["/s/found.jsonl"].tail_cut == nil)
	check("parse_summaries: a cut read with no prompt either keeps a summary that says so; a whole read of nothing has none", cut["/s/noprompt.jsonl"] ~= nil and cut["/s/noprompt.jsonl"].tail_cut == true and cut["/s/noprompt.jsonl"].prompt == nil and cut["/s/smallempty.jsonl"] == nil)
	local argv = Past.summary_argv({ "/s/a.jsonl", "/s/b c.jsonl" }, "macos")
	check("summary_argv: sh -c with the script, the caps (the tail one too), the system, then the files", argv[1] == "/bin/sh" and argv[3] == Past.SUMMARY_SCRIPT and argv[5] == tostring(C.LIMIT.summary_text) and argv[6] == tostring(C.LIMIT.summary_scan) and argv[7] == tostring(C.LIMIT.summary_tail) and argv[8] == tostring(C.LIMIT.summary_tail_max) and argv[9] == tostring(C.LIMIT.summary_files) and argv[10] == "macos" and argv[12] == "/s/b c.jsonl")

	Past.reset()
	local woke = 0
	Past.wake = function()
		woke += 1
	end
	local s1 = { file = "/s/1.jsonl", title = "One", at = 10 }
	local s2 = { file = "/s/2.jsonl", title = "Two", at = 5 }
	Past.ask(1, { s1, s2 })
	check("ask: an explorer's list wakes the host once", woke == 1 and #Past.asked() == 2)
	Past.ask(1, { s1, s2 })
	check("ask: the same list again does not", woke == 1)
	Past.ask(2, { s2 })
	check("asked: each session once over every roster, by file", #Past.asked() == 2 and Past.asked()[1].file == s1.file)
	local rev = Past.rev()
	Past.put({ s1, s2 }, { [s1.file] = { prompt = "p", turns = 3 } })
	local sums = Past.summaries()
	check("put: a summary per session, false for one that gave none, and a render", (sums[s1.file] :: any).turns == 3 and sums[s2.file] == false and Past.rev() == rev + 1)
	check("asked: nothing left to read", #Past.asked() == 0)
	local woke_before = woke
	Past.ask(1, { { file = s1.file, title = "One", at = 20 }, s2 })
	check("asked: a session written again is read again, its old summary kept meanwhile", #Past.asked() == 1 and Past.asked()[1].at == 20 and sums[s1.file] ~= false and woke == woke_before + 1)
	Past.want(1, nil)
	Past.ask(2, nil)
	check("want: a closed roster asks nothing more", #Past.asked() == 0)
	local extra: { C.PastSession } = {}
	for i = 1, C.LIMIT.summary_keep + 1 do
		table.insert(extra, { file = "/s/x" .. tostring(i) .. ".jsonl", title = "x", at = 1 })
	end
	Past.ask(3, { s2 })
	Past.put(extra, {})
	local kept = 0
	for _ in Past.summaries() do
		kept += 1
	end
	check("put: past LIMIT.summary_keep, only the listed sessions' summaries stay", kept == 1 and Past.summaries()[s2.file] == false)
	Past.reset()
	check("reset: no summaries, no wake", next(Past.summaries()) == nil and Past.wake == nil)

	-- One file per process: a large session that overruns the time costs
	-- only its own summary; the small ones around it keep theirs.
	local big_s = { file = "/s/b-big.jsonl", title = "Big", at = 1 }
	local small_a = { file = "/s/a-small.jsonl", title = "A", at = 1 }
	local small_c = { file = "/s/c-small.jsonl", title = "C", at = 1 }
	local runs: { string } = {}
	local warned: { string } = {}
	local function warn(key: string)
		table.insert(warned, key)
	end
	local pending: { () -> () } = {}
	local function spawn(args: { string }, done: (any) -> ())
		local file = args[#args]
		table.insert(runs, (string.match(file, "([^/]+)%.jsonl$") :: string) .. ":" .. tostring(#args - 10))
		table.insert(pending, function()
			if file == big_s.file then
				done({ status = -1, timed_out = true, stdout = "@@@ sum " .. file .. "\nS 900000000\n", stderr = "" })
			else
				done({ status = 0, timed_out = false, stdout = "@@@ sum " .. file .. '\nO "type":"text","text":"ok"\n', stderr = "" })
			end
		end)
	end
	local wakes = 0
	Past.wake = function()
		wakes += 1
	end
	Past.ask(4, { small_a, big_s, small_c })
	wakes = 0
	check("read_next: one read at a time", Past.read_next("macos", decode, spawn, warn) and not Past.read_next("macos", decode, spawn, warn) and #runs == 1)
	while #pending > 0 do
		table.remove(pending, 1)()
		Past.read_next("macos", decode, spawn, warn)
	end
	local got = Past.summaries()
	check("read_next: each file in its own process, in file order", table.concat(runs, ",") == "a-small:1,b-big:1,c-small:1", table.concat(runs, ","))
	check("read_next: the small files keep their summaries past the large one's timeout", got[small_a.file] ~= nil and (got[small_a.file] :: any).outcome == "ok" and got[small_c.file] ~= nil and (got[small_c.file] :: any).outcome == "ok")
	check("read_next: the file that timed out has no summary, and says so once", got[big_s.file] == false and table.concat(warned, ",") == "summary-time")
	check("read_next: a read that leaves files asked wakes the host; the last does not", wakes == 2 and #Past.asked() == 0, tostring(wakes))
	-- A spawn that raises: nothing runs, every asked session has no summary.
	Past.ask(4, { { file = "/s/d.jsonl", title = "D", at = 2 }, { file = "/s/e.jsonl", title = "E", at = 2 } })
	check("read_next: a process that does not start ends the wait of every asked session", not Past.read_next("macos", decode, function() error("no sh") end, warn) and #Past.asked() == 0 and Past.summaries()["/s/e.jsonl"] == false)
	Past.reset()
end

T.done()
