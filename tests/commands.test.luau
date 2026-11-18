--!nonstrict
-- Run with: luau tests/commands.test.luau
-- The surfaces come from a real omp 18.18.8 in a Tern 0.9.14 sandbox
-- (tests/samples/commands.luau, 2026-11-11).
local Commands = require("../lib/commands")
local json = require("./helpers/json")
local samples = require("./samples/commands")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function tree(name: string): any
	return json.decode((samples :: any)[name])
end

-- What the window does: the rows after the send, then the outcome.
local function outcome(name: string, text: string, main: any, after: string?, dock: any?, layer: any?, settled: boolean?, beside: boolean?)
	local rows, rebuilt = Commands.new_rows(main, after)
	return Commands.outcome(name, text, {
		rows = rows,
		rebuilt = rebuilt,
		beside = beside == true,
		working = Commands.working(dock),
		opened = Commands.opened(layer),
		settled = settled == true,
	})
end

-- Parsing.
local name, args = Commands.parse("  /Handoff keep the plan  ")
check("parse: name in lower case, the rest trimmed", name == "handoff" and args == "keep the plan")
check("parse: a bare command has no rest", select(2, Commands.parse("/compact")) == "" and Commands.parse("/compact") == "compact")
check("parse: a path or a word is no command", Commands.parse("/tmp/x is a path") == nil and Commands.parse("hello /btw") == nil and Commands.parse("/skill:writing go") == "skill:writing")
check("parse: a name runs into other text", Commands.parse("/btw?") == nil)

-- What the roster does before a send.
check("check: a handoff to a working agent waits for its turn to end", Commands.check("/handoff", true) == "hold")
check("check: a compaction too", Commands.check("/compact soft", true) == "hold")
check("check: restoring context waits for the turn to end", Commands.check("/simul-uncompact full", true) == "hold")
check("check: the old restore command also waits", Commands.check("/radar-uncompact full", true) == "hold") -- rename transition (Agent Radar → Simul): remove in phase 3
check("check: an idle agent takes them now", Commands.check("/handoff", false) == "send")
check("check: a side question goes beside the turn", Commands.check("/btw what now?", true) == "send")
local verdict, why = Commands.check("/model haiku", false)
check("check: /model with a name is refused, with /switch named", verdict == "refuse" and why ~= nil and string.find(why, "/switch haiku", 1, true) ~= nil)
check("check: bare /model is sent", Commands.check("/model", true) == "send")
check("check: plain text is sent", Commands.check("hello", true) == "send")

-- The baseline is the newest top-level row.
check("baseline: the newest row", Commands.baseline(tree("typed_before")) == "1u")
check("baseline: a read of every region", Commands.baseline({ main = tree("typed_before") }) == "1u")
check("baseline: no transcript, none", Commands.baseline(nil) == nil and Commands.baseline({ id = "main", k = "col" }) == nil)

-- A handoff to a working agent: omp refuses it with a warning.
local refused = outcome("handoff", "/handoff", tree("refused"), "x", nil, nil, false, true)
check("refused: failed, in omp's words, also beside a turn", refused.state == "failed" and refused.detail == "Wait for the current response to finish or abort it before handing off.", refused.detail)

-- A handoff with nothing to hand off: omp's error.
local failed = outcome("handoff", "/handoff", tree("failed"), "z")
check("failed: omp's error", failed.state == "failed" and failed.detail == "Handoff failed: Nothing to hand off (already compacted)", failed.detail)

-- A handoff on its way: nothing new in the transcript, the loader in the dock.
local running = outcome("handoff", "/handoff", tree("running_main"), "2n", tree("running_dock"))
check("running: pending, the loader's words without the key hint", running.state == "pending" and running.detail == "Generating handoff…", running.detail)
local quiet = outcome("handoff", "/handoff", tree("running_main"), "2n", nil, nil, false)
check("running: no loader yet, Simul's own words", quiet.state == "pending" and quiet.detail == Commands.running("handoff"))

-- The handoff done: omp drew the transcript again, so the send's row is gone,
-- and the compaction is among the newest rows.
local done = outcome("handoff", "/handoff", tree("handed_off"), "2n")
check("handed off: sent, with the tokens", done.state == "sent" and done.detail == "context handed off · 66K → 10K tokens", done.detail)

-- /switch: a toast, its first sentence.
local switched = outcome("switch", "/switch openai-codex/gpt-6.1-terra", tree("switched"), "2k")
check("switch: the toast's first sentence", switched.state == "sent" and switched.detail == "Session-only model: openai-codex/gpt-6.1-terra.", switched.detail)

-- Bare /model: the picker in the layer.
local picked = outcome("model", "/model", tree("switch_before"), "2k", nil, tree("picker_layer"))
check("model: omp opened its picker", picked.state == "sent" and picked.detail == "omp opened Models in its pane", picked.detail)

-- /model haiku went to the model as a message.
local typed = outcome("model", "/model haiku", tree("typed"), "1u")
check("typed: says omp sent the text to the model", typed.state == "sent" and typed.detail ~= nil and string.find(typed.detail, "sent the text to the model", 1, true) ~= nil, typed.detail)

-- Nothing shows: pending, then run once settled.
local nothing = outcome("usage", "/usage", tree("typed"), "1x")
check("nothing: pending at first", nothing.state == "pending" and nothing.detail == nil)
check("nothing: run once settled", outcome("usage", "/usage", tree("typed"), "1x", nil, nil, true).state == "sent")
-- A turn's own label is no command's progress.
local turn = outcome("usage", "/usage", tree("typed"), "1x", tree("turn_dock"))
check("a turn's Working… is not shown as the command's", turn.state == "pending" and turn.detail == nil)
check("working: a turn's label", Commands.working(tree("turn_dock")) == "Working…")

-- An automatic compaction's own warnings are not the command's failure.
local auto = { id = "main", k = "col", c = {
	{ id = "0", k = "card", p = { role = "omp.user" } },
	{ id = "a", k = "row", p = { role = "omp.notice.warning" }, c = { { id = "a.1", k = "text", p = { spans = { { t = "compaction: snapcompact: kept history alone exceeds the context budget." } } } } } },
} }
check("auto compaction warnings are skipped", outcome("usage", "/usage", auto, "0", nil, nil, true).detail == "ran in omp")

-- A turn's own notice is not a command's sent beside it; the toast is.
local beside = { id = "main", k = "col", c = {
	{ id = "0", k = "card", p = { role = "omp.user" } },
	{ id = "w", k = "row", p = { role = "omp.notice.warning" }, c = { { id = "w.1", k = "text", p = { spans = { { t = "Fallback: the provider is busy, using another model." } } } } } },
	{ id = "t", k = "toast", p = { role = "omp.toast.status", text = "Session-only model: x/y. Use M." } },
} }
local aside = outcome("switch", "/switch x/y", beside, "0", nil, nil, false, true)
check("beside a turn: its notice is skipped, the toast counts", aside.state == "sent" and aside.detail == "Session-only model: x/y.", aside.detail)
check("at the prompt: a new notice is the command's", outcome("switch", "/switch x/y", beside, "0").state == "failed")
check("beside a turn: a notice naming a model is no /model failure", outcome("model", "/model", beside, "0", nil, tree("picker_layer"), false, true).detail == "omp opened Models in its pane")

-- No baseline (its read failed): no row can be told new.
check("no baseline: old rows are not the outcome", outcome("switch", "/switch x", tree("failed"), nil, nil, nil, true).detail == "ran in omp")
-- The transcript drawn again: only a compaction counts, and only for a
-- context command.
local redrawn = outcome("switch", "/switch x", tree("handed_off"), "gone", nil, nil, true)
check("drawn again: another command's look ignores the old rows", redrawn.detail == "ran in omp", redrawn.detail)
check("drawn again: an old notice is no failure", outcome("handoff", "/handoff", tree("failed"), "gone", nil, nil, true).state == "sent")

-- A text with runs of space matches its message as drawn.
local spaced = { id = "main", k = "col", c = {
	{ id = "0", k = "card", p = { role = "omp.assistant" } },
	{ id = "u", k = "card", p = { role = "omp.user" }, c = { { id = "u.t", k = "md", p = { text = "/frob  two\n  lines" } } } },
} }
check("typed: runs of space still match", string.find(outcome("frob", "/frob  two\n  lines", spaced, "0").detail or "", "sent the text to the model", 1, true) ~= nil)

-- omp's icons are private-use characters: left out.
local icon = { id = "main", k = "col", c = { { id = "0", k = "card" }, { id = "t", k = "toast", p = { role = "omp.toast.status", text = "Saved \u{F0635} M. Next." } } } }
check("icons are left out", outcome("x", "/x", icon, "0").detail == "Saved M.", outcome("x", "/x", icon, "0").detail)

-- Rows: after the send, at most ROWS.
local many = { id = "main", k = "col", c = {} }
for i = 1, 20 do
	table.insert(many.c, { id = tostring(i), k = "row" })
end
local rows, rebuilt = Commands.new_rows(many, "17")
check("rows: those after the send", #rows == 3 and rows[1].id == "18" and rows[3].id == "20" and not rebuilt)
local gone, redrew = Commands.new_rows(many, "nope")
check("rows: the send's row gone, the newest ROWS, drawn again", #gone == Commands.ROWS and gone[#gone].id == "20" and redrew)
check("rows: no baseline, none", #(Commands.new_rows(many, nil)) == 0)

-- The feeds' slash-command catalog (FEED.md §4.8): a list's facts carry the
-- sorted, de-duplicated union over its live agents' feeds.
local turns = { panes = {
	["1"] = { feed = { commands = { { name = "b-skill", source = "skill" }, { name = "a-ext", source = "extension" } } } },
	["2"] = { feed = { commands = { { name = "a-ext", source = "extension" }, { name = "c-prompt", source = "prompt" } } } },
	["3"] = { feed = { commands = { { name = "parked", source = "skill" } } } },
	["4"] = { feed = { commands = { { name = "exited", source = "skill" } } } },
	["5"] = { feed = {} },
} }
local listed = { { pane = 1, state = "working" }, { pane = 2, state = "idle" },
	{ pane = 3, state = "parked" }, { pane = 4, state = "exited" }, { pane = 5, state = "idle" } }
local union = Commands.union(listed, turns)
check("list: the feeds' names, sorted and once",
	union ~= nil and table.concat(union, ",") == "a-ext,b-skill,c-prompt", union and table.concat(union, ","))
check("list: no feed with the field is nil", Commands.union({ { pane = 5, state = "idle" } }, turns) == nil)
local empty = Commands.union({ { pane = 1, state = "working" } }, { panes = { ["1"] = { feed = { commands = {} } } } })
check("list: an empty catalog is an empty list, not nil", empty ~= nil and #empty == 0)
check("list: names that are not a command, and bad rows, are left out",
	table.concat(Commands.union({ { pane = 1, state = "idle" } },
		{ panes = { ["1"] = { feed = { commands = { { name = "/slash" }, { name = "ok:one" }, { name = 3 }, { source = "skill" } } } } } }) or {}, ",") == "ok:one")
local many_names = {}
for i = 1, 250 do table.insert(many_names, string.format("c%03d", i)) end
check("list: at most 200 names", #(Commands.join({ many_names }) or {}) == 200)
check("list: joining nothing is nil", Commands.join({ nil, nil }) == nil)
check("name: a command name's shape",
	Commands.name("a-1_b:c.d") == "a-1_b:c.d" and Commands.name("/a") == nil
		and Commands.name(string.rep("a", 65)) == nil and Commands.name("") == nil and Commands.name(false) == nil)

-- omp's continue shortcut (`c` or `.` alone): sent once omp works on the turn
-- again; a message that is only `c` (a /guided-goal interview) went to the
-- model; another message holding a `c` is not it.
local function look(rows: { any }, working: string?): any
	return { rows = rows, rebuilt = false, beside = false, working = working, opened = nil, settled = false }
end
local function user_row(id: string, text: string): any
	return { id = id, k = "card", p = { role = "omp.user" }, c = { { id = id .. ".tools", k = "row", p = { role = "omp.user.tools" }, c = { { id = id .. ".t", k = "text", p = { spans = { { t = "06:39 PM" } } } } } }, { id = id .. ".1", k = "md", p = { text = text } } } }
end
check("continue: omp's working label is it going on", Commands.outcome("continue", "c", look({}, "Working…")).detail == "omp continues")
check("continue: a new assistant row is it going on", Commands.outcome("continue", "c", look({ { id = "a", k = "col", p = { role = "omp.assistant" } } })).state == "sent")
check("continue: nothing yet waits", Commands.outcome("continue", ".", look({})).state == "pending")
check("continue: a lone c as your message went to the model", Commands.outcome("continue", "c", look({ user_row("u", "c") })).detail == "omp sent it to the model as a message")
check("continue: another message with a c in it is not it", Commands.outcome("continue", "c", look({ user_row("u", "check the cache") })).state == "pending")

if failures > 0 then
	print(failures .. " check(s) failed")
end
