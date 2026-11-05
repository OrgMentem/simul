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

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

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
	check("title: the title slot", Past.title({ slot("RADAR: Fix it"), header("an older name") }, decode) == "RADAR: Fix it")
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
	check("parse: no output, no folders", next(Past.parse("", decode)) == nil)
	local many = { "@@@ dir /d" }
	for i = 1, C.LIMIT.past + 3 do
		table.insert(many, string.format("@@@ file %d /d/%d.jsonl", 2000 - i, i))
		table.insert(many, slot("s" .. i))
	end
	check("parse: at most LIMIT.past per folder", #Past.parse(table.concat(many, "\n"), decode)["/d"] == C.LIMIT.past)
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

	local rev1 = Past.rev()
	Past.claim(s1.file, 100)
	local view = Past.view(50)
	check("claim: the claimed session leaves the lines, the next one is the last", #view["/w"] == 1 and view["/w"][1].file == s2.file and Past.rev() == rev1 + 1)
	check("claim: the store keeps it", #Past.all()["/w"] == 2)
	check("claim: claimed until its time", Past.claimed(s1.file, 99) and not Past.claimed(s1.file, 100))
	check("claim: run out, it shows again", #Past.view(100)["/w"] == 2)
	Past.claim(s2.file, 200)
	Past.claim(s1.file, 200)
	check("claim: a directory with every session claimed has none", Past.view(150)["/w"] == nil)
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
	Past.reset()
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
