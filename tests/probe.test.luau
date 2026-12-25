--!strict
-- Run with: luau tests/probe.test.luau
-- lib/probe.luau: reads the output of one `omp --mode rpc` get_state call
-- (samples/probe/get_state.luau, a synthetic response for a folder with an
-- .omp/AGENTS.md file), splits omp's token count over the
-- parts, finds the shadowed context files, keeps the history and its changes,
-- and reads the worktree look. No process runs here.
local Probe = require("../lib/probe")
local Json = require("./helpers/json")
local sample = require("./samples/probe/get_state")

local T = require("./helpers/check")
local check = T.check

-- The test's `tern.json.encode`: keys sorted, arrays for tables with keys 1..n.
local function encode(value: any): string
	local kind = type(value)
	if kind == "string" then
		return Json.quote(value)
	elseif kind == "table" then
		if #value > 0 or next(value) == nil then
			local out = {}
			for _, item in value do
				table.insert(out, encode(item))
			end
			return "[" .. table.concat(out, ",") .. "]"
		end
		local keys = {}
		for key in value do
			table.insert(keys, key)
		end
		table.sort(keys)
		local out = {}
		for _, key in keys do
			table.insert(out, Json.quote(key) .. ":" .. encode(value[key]))
		end
		return "{" .. table.concat(out, ",") .. "}"
	end
	return tostring(value)
end
local json: Probe.Json = { decode = Json.decode, encode = encode }

local CWD = "/tmp/pt"
local USER_FILE = "/Users/fixture/.omp/agent/AGENTS.md"
local MINE = CWD .. "/.omp/AGENTS.md"

local function sum(parts: { Probe.Part }): number
	local total = 0
	for _, part in parts do
		total += part.tokens
	end
	return total
end

-- The sample ------------------------------------------------------------------

local parsed, why = Probe.parse(sample, json, CWD)
check("the sample parses", parsed ~= nil, why)
local p = parsed :: Probe.Parsed

check("total is omp's count", p.total == 12345, tostring(p.total))
check("model and window", p.model == "fixture-model" and p.window == 1000000)
check("parts add up to the total", math.abs(sum(p.parts) - p.total) <= 1, tostring(sum(p.parts)))
do
	local ids = {}
	for _, part in p.parts do
		table.insert(ids, part.id)
	end
	check("parts come in the contract's order", table.concat(ids, ",") == "main,skills,tools,files,other", table.concat(ids, ","))
	local by: { [string]: number } = {}
	for _, part in p.parts do
		by[part.id] = part.tokens
	end
	-- The tool schemas take more space than the main prompt or the files.
	check("tools are the biggest part of the sample", by.tools > by.main and by.tools > by.files, tostring(by.tools))
	check("the skill list is a part of its own", by.skills > 0 and by.skills < by.main)
	check("labels are set", p.parts[1].label == "Main prompt" and p.parts[3].label == "Tool definitions")
end
check("loaded files in the prompt's order", #p.loaded == 2 and p.loaded[1] == USER_FILE and p.loaded[2] == MINE, table.concat(p.loaded, ","))
check("each loaded file has tokens", (p.tokens[USER_FILE] or 0) > 0 and (p.tokens[MINE] or 0) > 0)
check("the project file is bigger than the user file", p.tokens[MINE] > p.tokens[USER_FILE])
check("the files' tokens stay inside the files part", p.tokens[MINE] + p.tokens[USER_FILE] <= (function(): number
	for _, part in p.parts do
		if part.id == "files" then
			return part.tokens + 2
		end
	end
	return 0
end)())
check("largest has five items", #p.largest == 5, tostring(#p.largest))
check("largest is sorted by tokens, biggest first", (function(): boolean
	for i = 2, #p.largest do
		if p.largest[i - 1].tokens < p.largest[i].tokens then
			return false
		end
	end
	return true
end)())
check("the biggest item is the eval tool", p.largest[1].name == "eval" and p.largest[1].kind == "tool", p.largest[1].name)
do
	local kinds: { [string]: boolean } = {}
	local names: { string } = {}
	for _, item in p.largest do
		kinds[item.kind] = true
		table.insert(names, item.name)
	end
	check("largest names files relative to the folder", table.concat(names, ","):find(".omp/AGENTS.md", 1, true) ~= nil and table.concat(names, ","):find("/tmp/pt/.omp", 1, true) == nil, table.concat(names, ","))
	check("largest holds tools and files", kinds.tool == true and kinds.file == true, table.concat(names, ","))
end
check("items are keyed by kind", p.items["t:eval"] ~= nil and p.items["f:" .. MINE] == p.tokens[MINE] and p.items.skills ~= nil and p.items.main ~= nil and p.items.other ~= nil)

-- Shadowed files ---------------------------------------------------------------

do
	local all = function(path: string): boolean
		for _, name in Probe.NAMES do
			if path == CWD .. "/" .. name then
				return true
			end
		end
		return false
	end
	local shadowed = Probe.shadowed(CWD, p.loaded, all)
	local names: { string } = {}
	for _, entry in shadowed do
		table.insert(names, Probe.short(entry.path, CWD) .. "<-" .. Probe.short(entry.by or "none", CWD))
	end
	check("the files that exist and did not load are shadowed, by the one that did", table.concat(names, " ") == "AGENTS.md<-.omp/AGENTS.md CLAUDE.md<-.omp/AGENTS.md .claude/CLAUDE.md<-.omp/AGENTS.md", table.concat(names, " "))
	local none = Probe.shadowed(CWD, { USER_FILE }, function(path: string): boolean
		return path == CWD .. "/CLAUDE.md"
	end)
	check("no loaded file in the folder: shadowed without `by`", #none == 1 and none[1].path == CWD .. "/CLAUDE.md" and none[1].by == nil)
	check("a file that does not exist is not shadowed", #Probe.shadowed(CWD, p.loaded, function(_: string): boolean
		return false
	end) == 0)
	check("a loaded file is not shadowed", #Probe.shadowed(CWD, { MINE }, function(path: string): boolean
		return path == MINE
	end) == 0)
	-- Tern gives /private/tmp/… while omp names /tmp/… (a real sandbox, 2026-11-09).
	local winner = Probe.shadowed("/private/tmp/p", { "/tmp/p/.omp/AGENTS.md" }, function(path: string): boolean
		return path == "/private/tmp/p/.omp/AGENTS.md" or path == "/private/tmp/p/CLAUDE.md"
	end)
	check("a /private folder matches omp's /tmp spelling", #winner == 1 and winner[1].path == "/private/tmp/p/CLAUDE.md" and winner[1].by == "/private/tmp/p/.omp/AGENTS.md", encode(winner))
	check("a /private path shortens against its /tmp folder", Probe.short("/tmp/p/.omp/AGENTS.md", "/private/tmp/p") == ".omp/AGENTS.md")
end

-- Parts by characters ----------------------------------------------------------

do
	local function line(blocks: { string }, tokens: number?, tools: string?): string
		local quoted = {}
		for _, block in blocks do
			table.insert(quoted, Json.quote(block))
		end
		local usage = if tokens ~= nil then ',"contextUsage":{"tokens":' .. tostring(tokens) .. ',"contextWindow":200000}' else ""
		return '{"type":"ready"}\n{"id":"1","type":"response","command":"get_state","success":true,"data":{"systemPrompt":[' .. table.concat(quoted, ",") .. '],"dumpTools":' .. (tools or "[]") .. usage .. "}}\n"
	end
	-- 100 characters of main prompt, a skills section of 100, a file of 100.
	local main = string.rep("m", 100 - 1) .. "\n"
	local skills = "<skills>" .. string.rep("s", 100 - 8 - 9) .. "</skills>"
	local file = '<file path="/x/AGENTS.md">' .. string.rep("f", 100 - 26 - 7) .. "</file>"
	local other = "<project-context>\n" .. file .. "\n</project-context>"
	local result, err = Probe.parse(line({ main .. skills, other }, 300), json, "/x")
	check("character counts: parse works", result ~= nil, err)
	local r = result :: Probe.Parsed
	local by: { [string]: number } = {}
	for _, part in r.parts do
		by[part.id] = part.tokens
	end
	-- main 100 + skills 100 + file 100 + wrapper 36: about 100/336 of 300 each.
	check("main prompt and skill list split by characters", math.abs(by.main - by.skills) <= 1 and math.abs(by.main - by.files) <= 1, string.format("%d %d %d", by.main, by.skills, by.files))
	check("the wrapper around the file is `other`", by.other ~= nil and by.other > 0 and by.other < by.files)
	check("a split adds up exactly", sum(r.parts) == 300, tostring(sum(r.parts)))
	check("the skill list counts as one item of largest", (function(): boolean
		for _, item in r.largest do
			if item.name == "skill list" and item.kind == "skills" then
				return true
			end
		end
		return false
	end)())
	check("a skills mention inside a sentence is not the section", (function(): boolean
		local mention = "See the <skills> list.\n" .. skills
		local again = Probe.parse(line({ mention }, 100), json, "/x") :: Probe.Parsed
		local skills_part = 0
		for _, part in again.parts do
			if part.id == "skills" then
				skills_part = part.tokens
			end
		end
		-- The 100-character section is about 100/123 of the block.
		return skills_part >= 78 and skills_part <= 84
	end)(), "")
	local without, why_without = Probe.parse(line({ main }, nil), json, "/x")
	check("no count from omp: about four characters a token", without ~= nil and (without :: Probe.Parsed).total == 25, tostring(why_without or (without :: Probe.Parsed).total))
	check("a prompt with no file lists none", #(without :: Probe.Parsed).loaded == 0)
	check("a model given as a string", (Probe.parse(line({ main }, 10):gsub('"dumpTools"', '"model":"opus","dumpTools"'), json, "/x") :: Probe.Parsed).model == "opus")
	-- tools/probe.sh prints the empty folder's call after a "@@ baseline" line.
	local folder = line({ main .. skills, other }, 300)
	local based = Probe.parse(folder .. "@@ baseline\n" .. line({ main }, 120.4), json, "/x")
	check("baseline: the empty folder's count is read, and the folder's answer stays the folder's",
		based ~= nil and (based :: Probe.Parsed).baseline == 120 and (based :: Probe.Parsed).total == 300
			and #(based :: Probe.Parsed).loaded == 1)
	check("baseline: none without the line", r.baseline == nil)
	local refused = Probe.parse(folder .. "@@ baseline\n" .. '{"id":"1","type":"response","success":false,"error":"x"}\n', json, "/x")
	check("baseline: a refused baseline call gives none, and the folder's probe stands",
		refused ~= nil and (refused :: Probe.Parsed).baseline == nil and (refused :: Probe.Parsed).total == 300)
	local only, why_only = Probe.parse("@@ version 19.0.1\n@@ state\n@@ baseline\n" .. line({ main }, 120), json, "/x")
	check("baseline: the empty folder's answer never stands in for a folder that gave none",
		only == nil and why_only == "omp did not answer get_state", tostring(why_only))
end

-- The shared baseline -----------------------------------------------------------

do
	local last: Probe.Baseline = { tokens = 9000, bin = "/omp", version = "19.3.0", at = 1000 }
	local window = Probe.BASELINE_S * 1000
	check("shared baseline: the same omp within BASELINE_S serves the next probe", Probe.shared_baseline(last, "/omp", 1000 + window - 1) == last)
	check("shared baseline: none after BASELINE_S, for another omp, on a clock before it, or with none yet",
		Probe.shared_baseline(last, "/omp", 1000 + window) == nil and Probe.shared_baseline(last, "/other", 1001) == nil
			and Probe.shared_baseline(last, "/omp", 999) == nil and Probe.shared_baseline(nil, "/omp", 1000) == nil)
	local function parsed_with(baseline: number?): Probe.Parsed
		return { total = 300, baseline = baseline, parts = {}, largest = {}, loaded = {}, tokens = {}, items = {} }
	end
	local kept, again = Probe.settle_baseline(parsed_with(120), "19.3.0", nil, "/omp", 5000)
	check("settle: a probe's own empty folder serves the next probes, with its omp and time",
		kept ~= nil and kept.tokens == 120 and kept.bin == "/omp" and kept.version == "19.3.0" and kept.at == 5000 and not again)
	check("settle: nothing kept without a count, a version or an answer",
		Probe.settle_baseline(parsed_with(nil), "19.3.0", nil, "/omp", 5000) == nil
			and Probe.settle_baseline(parsed_with(120), nil, nil, "/omp", 5000) == nil
			and Probe.settle_baseline(nil, "19.3.0", nil, "/omp", 5000) == nil)
	local took = parsed_with(nil)
	local same, again_same = Probe.settle_baseline(took, "19.3.0", last, "/omp", 5000)
	check("settle: a probe of the same omp takes the shared count, which stays as it was",
		took.baseline == 9000 and same == last and not again_same)
	local moved = parsed_with(nil)
	local dropped, again_moved = Probe.settle_baseline(moved, "19.4.0", last, "/omp", 5000)
	check("settle: omp changed since the shared count: none kept, no count taken, the folder probed again",
		dropped == nil and again_moved and moved.baseline == nil)
	local failed, again_failed = Probe.settle_baseline(nil, nil, last, "/omp", 5000)
	check("settle: a failed probe keeps the shared count and asks for no second probe", failed == last and not again_failed)
end

-- Failures ---------------------------------------------------------------------

do
	local none, err = Probe.parse('{"type":"ready"}\n{"type":"extension_ui_request"}\n', json, CWD)
	check("no answer line is an error", none == nil and err == "omp did not answer get_state", tostring(err))
	local refused, why_refused = Probe.parse('{"id":"1","type":"response","success":false,"error":"no session"}\n', json, CWD)
	check("a refused call says why", refused == nil and why_refused == "omp refused get_state: no session", tostring(why_refused))
	local other_id, _ = Probe.parse('{"id":"2","type":"response","success":true,"data":{}}\n', json, CWD)
	check("an answer to another call is not ours", other_id == nil)
	local garbage, _ = Probe.parse('{"id":"1","type":"response" broken\nnot json at all\n', json, CWD)
	check("broken lines are skipped", garbage == nil)
	local empty, why_empty = Probe.parse('{"id":"1","type":"response","success":true,"data":{"systemPrompt":[]}}\n', json, CWD)
	check("an empty prompt is an error", empty == nil and why_empty == "omp's get_state answer has no system prompt", tostring(why_empty))
end

-- Small helpers ----------------------------------------------------------------

check("k formats thousands", Probe.k(640) == "640" and Probe.k(6100) == "6.1k" and Probe.k(4000) == "4k" and Probe.k(24310) == "24.3k")
check("k formats millions, never 1000k", Probe.k(1000000) == "1M" and Probe.k(1200000) == "1.2M" and Probe.k(999960) == "1M" and Probe.k(999940) == "999.9k")
check("short: inside the folder", Probe.short("/tmp/pt/.omp/AGENTS.md", "/tmp/pt") == ".omp/AGENTS.md")
check("short: a home folder is ~", Probe.short("/Users/fixture/.omp/agent/AGENTS.md", "/tmp/pt") == "~/.omp/agent/AGENTS.md")
check("short: a folder with the same prefix is not inside", Probe.short("/tmp/pt2/AGENTS.md", "/tmp/pt") == "/tmp/pt2/AGENTS.md")
check("version from omp --version", Probe.version("omp/18.18.3") == "18.18.3" and Probe.version("nothing") == nil)

-- History ----------------------------------------------------------------------

local function snap(at: number, omp: string, total: number, items: { [string]: number }): Probe.Snapshot
	return { at = at, omp = omp, model = "m", total = total, items = items }
end

do
	local first = Probe.snapshot(p, 1000, "18.18.3")
	check("a snapshot keeps the total and the items", first.total == p.total and first.items["t:eval"] == p.items["t:eval"] and first.omp == "18.18.3")
	local history, changed = Probe.record({}, first)
	check("the first snapshot is recorded", changed and #history == 1)
	local same, changed_again = Probe.record(history, Probe.snapshot(p, 2000, "18.18.3"))
	check("a probe that says the same adds nothing", not changed_again and #same == 1)
	local other = Probe.snapshot(p, 3000, "18.18.4")
	local more, changed_omp = Probe.record(history, other)
	check("a new omp version is a new snapshot", changed_omp and #more == 2 and more[2].at == 3000)
	check("the old history is not changed", #history == 1)
	local long: { Probe.Snapshot } = {}
	for i = 1, 20 do
		long, _ = Probe.record(long, snap(i, "1.0.0", i, { skills = i }))
	end
	check("the history keeps the last 12", #long == 12 and long[1].at == 9 and long[12].at == 20, tostring(#long))
end

do
	local DAY = 86400
	local s1 = snap(1000, "18.18.2", 20000, { ["t:eval"] = 9000, ["f:/p/.omp/AGENTS.md"] = 1000, ["f:/p/CLAUDE.md"] = 400, skills = 1800, main = 5000, other = 800 })
	local s2 = snap(2000, "18.18.3", 20700, { ["t:eval"] = 9400, ["t:jira"] = 300, ["f:/p/.omp/AGENTS.md"] = 1050, ["f:/p/CLAUDE.md"] = 400, skills = 1800, main = 5000, other = 800 })
	local s3 = snap(3000, "18.18.3", 20400, { ["t:eval"] = 9400, ["t:jira"] = 300, ["f:/p/.omp/AGENTS.md"] = 1050, skills = 2050, main = 5000, other = 800 })
	local rows = Probe.changes({ s1, s2, s3 }, "/p")
	local lines: { string } = {}
	for _, row in rows do
		table.insert(lines, string.format("%d|%s|%+d", row.at, row.text, row.tokens))
	end
	local text = table.concat(lines, "\n")
	check("changes: newest snapshot first", rows[1] ~= nil and rows[1].at == 3000 and rows[#rows].at == 2000, text)
	check("changes: an item that grew by 250", text:find("3000|skill list grew|+250", 1, true) ~= nil, text)
	check("changes: a file that no longer loads, with its tokens", text:find("3000|CLAUDE.md no longer loads|-400", 1, true) ~= nil, text)
	check("changes: an omp version change", text:find("2000|omp 18.18.2 → 18.18.3|", 1, true) ~= nil, text)
	check("changes: a tool that grew by 400", text:find("2000|tool eval grew|+400", 1, true) ~= nil, text)
	check("changes: a tool that came", text:find("2000|tool jira added|+300", 1, true) ~= nil, text)
	check("changes: 50 tokens is not a change", text:find("AGENTS.md grew", 1, true) == nil, text)
	check("changes: the omp row carries what the items do not explain", text:find("2000|omp 18.18.2 → 18.18.3|+0", 1, true) ~= nil, text)
	check("changes: the omp row comes first in its snapshot", (function(): boolean
		for i, row in rows do
			if row.text:sub(1, 3) == "omp" then
				return i == 3 or rows[i - 1].at ~= 2000
			end
		end
		return false
	end)(), text)
	check("changes: 99 tokens do not count, 100 do", #Probe.changes({ snap(1, "1", 100, { skills = 0 }), snap(2, "1", 199, { skills = 99 }) }, "/p") == 0 and #Probe.changes({ snap(1, "1", 100, { skills = 0 }), snap(2, "1", 200, { skills = 100 }) }, "/p") == 1)
	check("changes: a shrink says shrank", Probe.changes({ snap(1, "1", 300, { main = 300 }), snap(2, "1", 100, { main = 100 }) }, "/p")[1].text == "main prompt shrank")
	check("changes: one snapshot has none", #Probe.changes({ s1 }, "/p") == 0 and #Probe.changes({}, "/p") == 0)
	local many: { Probe.Snapshot } = {}
	for i = 1, 12 do
		table.insert(many, snap(i * DAY, "1", i * 200, { skills = i * 200 }))
	end
	local capped = Probe.changes(many, "/p")
	check("changes: at most 8 rows, newest first", #capped == 8 and capped[1].at == 12 * DAY and capped[8].at == 5 * DAY, tostring(#capped))
end

-- Worktrees --------------------------------------------------------------------

do
	local omp_json = '[{"path":"/Users/fixture/.omp/wt/tAAA","kind":"task-isolation","orphanReason":"task-isolation leftover (no live task owns it)"},'
		.. '{"path":"/Users/fixture/.omp/wt/tBBB","kind":"task-isolation","orphanReason":"task-isolation leftover (no live task owns it)"},'
		.. '{"path":"/Users/fixture/.omp/wt/tLIVE","kind":"pr"}]'
	local listed = assert(Probe.omp_worktrees(omp_json, json))
	check("omp's Git list: only entries with an orphan reason", #listed == 2 and listed[1].path == "/Users/fixture/.omp/wt/tAAA" and listed[1].kind == "task-isolation" and (listed[2].reason or ""):find("leftover", 1, true) ~= nil)
	check("omp's list: junk cannot authorize a removal", Probe.omp_worktrees("[", json) == nil and Probe.omp_worktrees("{}", json) == nil)

	local porcelain = Probe.porcelain("worktree /r\nHEAD abc\nbranch refs/heads/main\n\nworktree /r-wt/gone\nHEAD def\ndetached\nprunable gitdir file points to non-existent location\n\nworktree /r-wt/live\nHEAD 123\nbranch refs/heads/x\n")
	check("porcelain: three entries, one prunable", #porcelain == 3 and porcelain[2].prunable == "gitdir file points to non-existent location" and porcelain[1].prunable == nil and porcelain[3].prunable == nil)
	check("porcelain: a bare `prunable` line has a reason", Probe.porcelain("worktree /a\nprunable\n")[1].prunable == "its folder is gone")

	local out = "@@ repo /r/.git\thttps://example.com/r.git\n@@ porcelain\nworktree /r\nHEAD abc\n\n@@ omp\n[]\n"
	local repo, porcelain_text, omp_text = Probe.read_worktrees(out)
	check("read_worktrees: identity and the two sections", repo.common == "/r/.git" and repo.origin == "https://example.com/r.git" and porcelain_text:find("worktree /r", 1, true) ~= nil and omp_text:find("[]", 1, true) ~= nil)
	local no_repo = Probe.read_worktrees("@@ repo \t\n@@ porcelain\n@@ omp\n[]\n")
	check("read_worktrees: not a repo", no_repo.common == nil and no_repo.origin == nil)
	local owners = Probe.read_owners("@@ /Users/fixture/.omp/wt/tAAA\t\t/Users/fixture/.omp/wt/tAAA/m/.git\thttps://example.com/r.git\n@@ /Users/fixture/.omp/wt/tBBB\t\t/other/.git\thttps://example.com/other.git\n@@ /gone\t\t\t\n")
	check("read_owners: identity per path", owners["/Users/fixture/.omp/wt/tAAA"].origin == "https://example.com/r.git" and owners["/gone"].common == nil and owners["/gone"].origin == nil)

	local leftovers = Probe.orphans("/r", repo, listed, porcelain, owners)
	local summary: { string } = {}
	for _, entry in leftovers do
		table.insert(summary, entry.path .. ":" .. tostring(entry.how))
	end
	check("orphans: the clone with the repo's origin and the prunable entry", table.concat(summary, " ") == "/Users/fixture/.omp/wt/tAAA:clone /r-wt/gone:prunable", table.concat(summary, " "))
	local by_common = Probe.orphans("/r", { common = "/r/.git" }, listed, {}, { ["/Users/fixture/.omp/wt/tAAA"] = { common = "/r/.git" } })
	check("orphans: a linked worktree has the repo's common dir", #by_common == 1 and by_common[1].how == "clone")
	local linked = Probe.orphans("/r", { common = "/r/.git" }, { { path = "/r-wt/live", kind = "pr-checkout", reason = "x" } }, porcelain, { ["/r-wt/live"] = { common = "/r/.git" } })
	check("orphans: omp's leftover that git lists is a worktree; git's prunable entry too", #linked == 2 and linked[1].how == "prunable" and linked[2].how == "worktree" and linked[2].path == "/r-wt/live", tostring(linked[1].how))
	check("orphans: another repo's folder is not ours", #Probe.orphans("/z", { common = "/z/.git", origin = "https://example.com/z.git" }, listed, {}, owners) == 0)
	check("orphans: no identity, no match", #Probe.orphans("/r", {}, listed, {}, owners) == 0)
	check("orphans: an empty origin never matches", #Probe.orphans("/r", { origin = "" }, listed, {}, { ["/Users/fixture/.omp/wt/tAAA"] = { origin = "" } }) == 0)
	check("orphans: a path with no look is not matched", #Probe.orphans("/r", { origin = "https://example.com/r.git" }, listed, {}, {}) == 0)
	local public = Probe.public_orphans(leftovers)
	check("public orphans keep the kind but not the shell removal method", #public == 2 and public[1].kind == "task-isolation" and (public[1] :: any).how == nil)
	check("removal resolves the three Git methods", Probe.removal(leftovers, listed[1].path) == "clone" and Probe.removal(linked, "/r-wt/live") == "worktree" and Probe.removal(linked, "/r-wt/gone") == "prunable")
	for _, backend in { "ovnfs", "native" } do
		local path = listed[1].path
		local marked = Probe.read_owners("@@ " .. path .. "\t" .. backend .. "\t/r/.git\thttps://example.com/r.git\n")
		local fresh = Probe.orphans("/r", repo, listed, {}, marked)
		local page = Probe.public_orphans(fresh)
		check(backend .. ": the project sees the backend of the isolated task", #page == 1 and page[1].kind == "task-isolation" and Probe.managed_by(page[1]) == backend)
		check(backend .. ": the host rejects the former clone removal", Probe.removal(fresh, path) == nil)
		local prunable = Probe.orphans("/r", repo, {}, { { path = path, prunable = "stale gitdir" } }, marked)
		check(backend .. ": a stale Git record cannot bypass the marker", #prunable == 1 and Probe.removal(prunable, path) == nil)
	end

	-- The files Git ignores: read for the Git leftovers with a folder, the one a
	-- removal is for first, and a removal needs the list the page showed.
	do
		local rows: { any } = {
			{ path = "/w/a", reason = "x", how = "worktree" }, { path = "/w/b", reason = "x", how = "clone" },
			{ path = "/w/c", reason = "x", how = "prunable" }, { path = "/w/d", reason = "x", how = "clone" }, { path = "/w/e", reason = "x" },
		}
		check("ignored: the arguments, the wanted leftover first", table.concat(Probe.ignored_args(rows, "/w/b"), " ") == "clone /w/b worktree /w/a clone /w/d", table.concat(Probe.ignored_args(rows, "/w/b"), " "))
		check("ignored: the arguments without one", table.concat(Probe.ignored_args(rows), " ") == "worktree /w/a clone /w/b clone /w/d")
		Probe.read_ignored(rows, "@@ ignored /w/a\t5\tab12\t.env\tconfig/my key\tz\n@@ ignored-failed /w/b\tGit took too long\n@@ ignored /w/d\t0\td41d\n")
		local a = rows[1].ignored
		check("ignored: names, the rest and the digest", a ~= nil and table.concat(a.files, "|") == ".env|config/my key|z" and a.more == 2 and a.digest == "ab12")
		check("ignored: a failure, none, and no folder to read", rows[2].ignored.why == "Git took too long" and rows[4].ignored == nil and rows[3].ignored == nil and rows[5].ignored == nil)
		check("ignored: the page gets it", (Probe.public_orphans(rows)[1] :: any).ignored == a)
		check("removal: with the shown list it goes", Probe.removal(rows, "/w/a", "ignored:ab12") == "worktree" and Probe.removal(rows, "/w/b", "ignored:unread") == "clone" and Probe.removal(rows, "/w/d") == "clone")
		local none, none_why = Probe.removal(rows, "/w/a")
		check("removal: files the page did not show keep it", none == nil and string.find(none_why or "", "look at it again", 1, true) ~= nil)
		check("removal: another list, or one that was unread, keeps it", Probe.removal(rows, "/w/a", "ignored:ff") == nil and Probe.removal(rows, "/w/a", "ignored:unread") == nil and Probe.removal(rows, "/w/d", "ignored:ab12") == nil)
		Probe.read_ignored(rows, "", "Git took too long")
		check("ignored: a look that did not run says why", rows[1].ignored.why == "Git took too long" and rows[4].ignored.why == "Git took too long")
	end
	check("removal read: only a consequence needs a note", Probe.read_removal("@@ ok\n", "", "t1") == nil
		and Probe.read_removal("@@ ok Forced removal: it has a stash\n", "", "t1") == "Forced removal: it has a stash")
	check("removal read: refused", Probe.read_removal("@@ refused git refused: 'x' contains modified or untracked files\n", "", "t1") == "git refused: 'x' contains modified or untracked files")
	check("removal read: no verdict", Probe.read_removal("", "boom\nmore", "t1") == "removing t1 failed: boom")
end

do
	local entries = assert(Probe.omp_worktrees([=[
	[
		{"path":"/mount/old-clone","kind":"task-isolation","orphanReason":"task-isolation leftover (no live task owns it)"},
		{"path":"/mount/old-clone","kind":"ovnfs","parentRepo":"/tmp/repo","orphanReason":"source repository missing"},
		{"path":"/mount/other","kind":"ovnfs","parentRepo":"/tmp/repo-copy","orphanReason":"source repository missing"},
		{"path":"/mount/live","kind":"ovnfs","parentRepo":"/tmp/repo"},
		{"path":"/mount/no-source","kind":"ovnfs","orphanReason":"source repository missing"}
	]
	]=], json))
	local repo = { common = "/tmp/repo/.git", origin = "https://example.com/r.git" }
	local porcelain = Probe.porcelain("worktree /private/tmp/repo\n\nworktree /mount/live\nprunable\n\nworktree /mount/other\nprunable\n")
	-- Even a mount with a Git origin matching ours belongs only to its recorded source.
	local owners = { ["/mount/old-clone"] = repo, ["/mount/other"] = repo, ["/mount/no-source"] = repo }
	local fresh = Probe.orphans("/tmp/repo/src", repo, entries, porcelain, owners)
	check("ovnfs: a project subfolder sees only its source repo's leftover", #fresh == 1 and fresh[1].path == "/mount/old-clone" and fresh[1].kind == "ovnfs")
	local no_git = Probe.orphans("/private/tmp/repo", {}, entries, {}, {})
	check("ovnfs: the recorded source still matches a project without Git metadata", #no_git == 1 and no_git[1].path == "/mount/old-clone")
	local sub = Probe.orphans("/private/tmp/repo/src", {}, entries, {}, {})
	check("ovnfs: a subfolder of the missing source sees the mount", #sub == 1 and sub[1].path == "/mount/old-clone")
	check("ovnfs: a shared path prefix is not a subfolder", #Probe.orphans("/tmp/repo-other/src", {}, entries, {}, {}) == 0)
	check("ovnfs: a nested Git repo is not its parent's project", #Probe.orphans("/tmp/repo/inner", { common = "/tmp/repo/inner/.git" }, entries, {}, {}) == 0)
	local public = json.decode(encode(Probe.public_orphans(fresh)))
	check("ovnfs: the published JSON retains the kind and source", #public == 1 and public[1].kind == "ovnfs" and public[1].parentRepo == "/tmp/repo" and public[1].reason == "source repository missing")

	local old = Probe.orphans("/tmp/repo/src", repo, { entries[1] }, porcelain, owners)
	check("ovnfs: the earlier scan offered clone removal for the same path", Probe.removal(old, "/mount/old-clone") == "clone")
	local how, why = Probe.removal(fresh, "/mount/old-clone")
	check("ovnfs: the fresh scan denies the stale clone request before shell removal", how == nil and why ~= nil and why:find("ovnfs", 1, true) ~= nil)
	check("ovnfs: other and live mounts cannot become prunable removals", Probe.removal(fresh, "/mount/other") == nil and Probe.removal(fresh, "/mount/live") == nil)
end

-- ovnfs's own list (`ovnfs ls --json`): a checkout opened by hand with `ovnfs
-- new` is in no list of omp's.
do
	local head = "@@ repo /r/.git\t\n@@ porcelain\nworktree /r\n\n@@ omp\n[]\n"
	local _, _, omp_text, answer = Probe.read_worktrees(head .. '@@ ovnfs\n{"checkouts":[]}\n')
	local function trim(text: string?): string?
		return if text ~= nil then string.match(text, "^%s*(.-)%s*$") else nil
	end
	check("ovnfs look: omp's JSON ends where ovnfs's starts", trim(omp_text) == "[]" and trim(answer.text) == '{"checkouts":[]}' and answer.why == nil)
	local _, _, _, missing = Probe.read_worktrees(head .. "@@ ovnfs-missing\n")
	check("ovnfs look: not installed is no error", missing.text == nil and missing.why == nil)
	local _, _, _, failed = Probe.read_worktrees(head .. "@@ ovnfs-failed ovnfs did not answer in 5 seconds\n")
	check("ovnfs look: a failure keeps its words", failed.text == nil and failed.why == "ovnfs did not answer in 5 seconds")

	local function row(name: string, extra: string): string
		return '{"name":"' .. name .. '","id":"ID' .. name .. '","path":"/Users/me/checkouts/' .. name .. '","source":"/r","base":"b_1","git":true,"dirty":false,"created":"2026-12-18T13:59:38Z","touched":"2026-12-18T15:06:35.17Z"' .. extra .. "}"
	end
	local text = '{"snapshots":[],"checkouts":['
		.. table.concat({
			row("gone", ',"session":"S-gone"'),
			row("anon", ""),
			row("live", ',"session":"S-live"'),
			row("sub", ',"session":"S-sub"'),
			row("landed", ',"session":"S-gone","stale":"2026-12-19T15:36:13Z","purge":"2026-12-20T15:36:13Z"'),
			'{"name":"other","id":"IDo","path":"/Users/me/checkouts/other","source":"/r-other","session":"S-gone","touched":"2026-12-18T15:06:35Z"}',
			'{"name":"wt","id":"IDw","path":"/Users/me/checkouts/wt","source":"/r-wt/feature","touched":"2026-12-18T15:06:35Z"}',
			'{"name":"above","id":"IDa","path":"/Users/me/checkouts/above","source":"/","touched":"2026-12-18T15:06:35Z"}',
		}, ",")
		.. "]}"
	local listed = assert(Probe.ovnfs_checkouts(text, json))
	check("ovnfs list: every checkout, with ovnfs's stale mark", #listed == 8 and listed[1].session == "S-gone" and listed[2].session == nil and not listed[1].stale and listed[5].stale)
	check("ovnfs list: junk or a row without its id is no list", Probe.ovnfs_checkouts("[", json) == nil and Probe.ovnfs_checkouts("[]", json) == nil
		and Probe.ovnfs_checkouts('{"checkouts":[{"name":"x","path":"/x","source":"/r","touched":"t"}]}', json) == nil)

	local repo = { common = "/r/.git" }
	local porcelain = Probe.porcelain("worktree /r\n\nworktree /r-wt/feature\n")
	local candidates = Probe.ovnfs_candidates("/r", repo, porcelain, listed, { ["S-live"] = true })
	local names: { string } = {}
	for _, entry in candidates do
		table.insert(names, entry.name)
	end
	check("candidates: this repo's and its worktrees' checkouts, not stale, with no live pane session", table.concat(names, " ") == "gone anon sub wt", table.concat(names, " "))
	check("candidates: a folder above a project without Git is not its source", #Probe.ovnfs_candidates("/r/sub", {}, {}, listed, {}) == 0)
	local ghost = Probe.ovnfs_candidates("/r", repo, Probe.porcelain("worktree /r\n\nworktree /r-wt/feature\nprunable gitdir file points to non-existent location\n"), listed, { ["S-live"] = true })
	check("candidates: a prunable Git record is no source: another repo may use that folder now", #ghost == 3 and ghost[3].name == "sub")
	local _, _, unread = Probe.read_checkouts("@@ agent S-sub\n@@ agents-failed cannot read /s/x\n@@ files gone\n")
	check("checkout look: an unread session folder is reported", unread == "cannot read /s/x")

	local agents, files = Probe.read_checkouts("@@ agent S-sub\n@@ agent other-sub\n@@ files gone\nlib/a.luau\nlib/b.luau\n@@ files anon\n@@ files-failed wt ovnfs did not answer in 5 seconds\n")
	check("checkout look: subagent sessions and changed paths", agents["S-sub"] == true and agents["other-sub"] == true and #files.gone.files == 2 and #files.anon.files == 0 and files.wt.why == "ovnfs did not answer in 5 seconds")
	local rows = Probe.ovnfs_leftovers(candidates, agents, files)
	local found: { [string]: Probe.Leftover } = {}
	for _, entry in rows do
		found[(entry.checkout :: Probe.Checkout).name] = entry
	end
	check("leftovers: a live subagent's checkout is no leftover", found.sub == nil and found.gone ~= nil and found.anon ~= nil and found.wt ~= nil)
	local gone = found.gone.checkout :: Probe.Checkout
	check("leftovers: what the removal needs and what it loses", found.gone.how == "ovnfs" and found.gone.kind == "ovnfs-checkout" and gone.id == "IDgone" and gone.touched == "2026-12-18T15:06:35.17Z" and #gone.files == 2 and gone.more == 0 and gone.files_why == nil)
	check("leftovers: the reason says whether a session is recorded", found.gone.reason:find("No pane runs", 1, true) ~= nil and found.anon.reason:find("No omp session is recorded", 1, true) ~= nil)
	check("leftovers: a failed diff says why there is no list", (found.wt.checkout :: Probe.Checkout).files_why == "ovnfs did not answer in 5 seconds")
	local many: { string } = {}
	for i = 1, Probe.CHECKOUT_FILES + 3 do
		table.insert(many, "f" .. i)
	end
	local capped = Probe.ovnfs_leftovers({ listed[1] }, {}, { gone = { files = many } })[1].checkout :: Probe.Checkout
	check("leftovers: the page gets the first paths and how many more", #capped.files == Probe.CHECKOUT_FILES and capped.more == 3)

	-- omp names the same mount as an ovnfs leftover, and Git as a prunable entry.
	local omp = assert(Probe.omp_worktrees('[{"path":"/Users/me/checkouts/gone","kind":"ovnfs","parentRepo":"/r","orphanReason":"source repository missing"},'
		.. '{"path":"/Users/me/checkouts/landed","kind":"task-isolation","orphanReason":"leftover"},'
		.. '{"path":"/m/omp-only","kind":"ovnfs","parentRepo":"/r","orphanReason":"source repository missing"}]', json))
	local git = Probe.porcelain("worktree /r\n\nworktree /Users/me/checkouts/landed\nprunable\n")
	local owners = { ["/Users/me/checkouts/landed"] = repo }
	local all = Probe.orphans("/r", repo, omp, git, owners, { listed = listed, rows = rows })
	local paths: { string } = {}
	for _, entry in all do
		table.insert(paths, entry.path .. ":" .. tostring(entry.kind))
	end
	check("orphans: ovnfs's list wins for its mounts, and none becomes a Git removal",
		table.concat(paths, " ") == "/Users/me/checkouts/anon:ovnfs-checkout /Users/me/checkouts/gone:ovnfs-checkout /Users/me/checkouts/wt:ovnfs-checkout /m/omp-only:ovnfs",
		table.concat(paths, " "))
	local public = json.decode(encode(Probe.public_orphans(all)))
	check("orphans: the page gets the checkout", public[1].checkout ~= nil and public[1].checkout.name == "anon" and public[1].checkout.id == "IDanon")

	local stamp = Probe.stamp(gone)
	local how, why, args = Probe.removal(all, "/Users/me/checkouts/gone", stamp)
	check("removal: the checkout the page showed, by name, id and touched time", how == "ovnfs" and why == nil and args ~= nil and table.concat(args, " ") == "gone IDgone 2026-12-18T15:06:35.17Z")
	local later, later_why = Probe.removal(all, "/Users/me/checkouts/gone", "IDgone@2026-12-18T15:00:00Z")
	check("removal: a checkout that changed since the page showed it stays", later == nil and (later_why or ""):find("changed since", 1, true) ~= nil)
	check("removal: a request without the page's stamp stays", Probe.removal(all, "/Users/me/checkouts/gone") == nil)
	check("removal: a mount only omp names is still not Simul's", Probe.removal(all, "/m/omp-only") == nil)
	check("removal: a landed checkout is no leftover", Probe.removal(all, "/Users/me/checkouts/landed", "x") == nil)
	-- The page confirmed a checkout; the fresh look finds only a stale Git
	-- record at that path.
	local record = Probe.orphans("/r", repo, {}, Probe.porcelain("worktree /r\n\nworktree /Users/me/checkouts/gone\nprunable\n"), {}, { listed = {}, rows = {} })
	check("removal: the fresh look has a Git record there", Probe.removal(record, "/Users/me/checkouts/gone") == "prunable")
	local swapped, swapped_why = Probe.removal(record, "/Users/me/checkouts/gone", stamp)
	check("removal: the page's checkout request never removes a Git record", swapped == nil and (swapped_why or ""):find("not the ovnfs checkout", 1, true) ~= nil)
end

-- The published Probe ----------------------------------------------------------

do
	local files = Probe.shadowed(CWD, p.loaded, function(path: string): boolean
		return path == CWD .. "/CLAUDE.md" or path == MINE
	end)
	local changes = { { at = 5, text = "skill list grew", tokens = 250 } }
	local orphans = { { path = "/w/t1", reason = "leftover" } }
	local made = Probe.make(5000, "18.18.3", { parsed = p, shadowed = files, changes = changes, orphans = orphans }, nil)
	check("make: a good probe", made.ok and made.at == 5000 and made.omp == "18.18.3" and made.total == 12345 and made.window == 1000000 and made.model == "fixture-model" and made.busy == nil and made.error == nil)
	check("make: files, changes and orphans", made.files ~= nil and #made.files.loaded == 2 and #made.files.shadowed == 1 and made.files.shadowed[1].by == MINE and made.files.tokens[MINE] == p.tokens[MINE] and #(made.changes :: any) == 1 and #(made.orphans :: any) == 1)
	local failed = Probe.make(6000, nil, { error = "omp took too long" }, (function(): Probe.ProbeValue
		local before = table.clone(made)
		before.busy, before.note = true, "old note"
		return before
	end)())
	check("make: a failed probe keeps the last numbers", not failed.ok and failed.error == "omp took too long" and failed.at == 6000 and failed.total == 12345 and failed.omp == "18.18.3")
	check("make: and clears busy and the old note", failed.busy == nil and failed.note == nil)
	check("make: a failed probe keeps the last orphans when the look failed", #(failed.orphans :: any) == 1)
	local fresh = Probe.make(7000, nil, { error = "no omp" }, nil)
	check("make: a first probe that failed has no numbers", not fresh.ok and fresh.total == nil and fresh.parts == nil and fresh.at == 7000)
	local rescanned = Probe.make(8000, "18.18.3", { parsed = p, orphans = {} }, made)
	check("make: a new orphan list replaces the old", #(rescanned.orphans :: any) == 0)
	local unread = Probe.make(8100, "18.18.3", { parsed = p, orphans = {}, ovnfs_error = "ovnfs did not answer in 5 seconds" }, made)
	local kept = Probe.make(8200, nil, { error = "no omp" }, unread)
	local read = Probe.make(8300, "18.18.3", { parsed = p, orphans = {} }, unread)
	check("make: why ovnfs could not be read goes with the orphans", unread.ovnfs_error == "ovnfs did not answer in 5 seconds" and kept.ovnfs_error == unread.ovnfs_error and read.ovnfs_error == nil)
	local based = Probe.make(9000, "19.0.1", { parsed = (function(): Probe.Parsed
		local copy = table.clone(p)
		copy.baseline = 9000
		return copy
	end)(), config_here = true }, nil)
	check("make: the baseline and whether the folder has config of its own", based.baseline == 9000 and based.config_here == true)
	check("config: a folder's own skills or MCP file is config of its own",
		Probe.config_here("/p", function(path: string): boolean return path == "/p/.omp/mcp.json" end)
			and Probe.config_here("/p", function(path: string): boolean return path == "/p/.agents/skills" end))
	check("config: a bare .agents/bin or .omp/AGENTS.md is not",
		not Probe.config_here("/p", function(path: string): boolean return path == "/p/.agents/bin" or path == "/p/.omp/AGENTS.md" end))
end

T.done()
