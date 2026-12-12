--!nonstrict
-- Run with: luau tests/commands.test.luau
-- The captured surfaces come from tests/samples/commands.luau. The handoff
-- cases use omp 19's command-controller notices and native compaction label.
local Commands = require("../lib/commands")
local json = require("./helpers/json")
local samples = require("./samples/commands")

local T = require("./helpers/check")
local check = T.check

local function tree(name: string): any
	return json.decode((samples :: any)[name])
end

-- What the window does: the rows after the send, then the outcome.
local function outcome(name: string, text: string, main: any, after: string?, dock: any?, layer: any?, settled: boolean?, beside: boolean?, previous: string?)
	local rows, rebuilt = Commands.new_rows(main, after)
	return Commands.outcome(name, text, {
		rows = rows,
		rebuilt = rebuilt,
		previous = previous,
		beside = beside == true,
		working = Commands.working(dock),
		handing_off = Commands.handing_off(dock),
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
for _, text in { "/handoff", "/handoff focus on tests", "/compact handoff", "/compact HANDOFF\tfocus on tests",
	"/compact handoff\u{A0}focus", "\u{FEFF}/compact\u{2009}handoff\u{3000}focus" } do
	check("check: send now, working or idle: " .. text, Commands.check(text, true) == "send" and Commands.check(text, false) == "send")
end
for _, text in { "/compact", "/compact soft", "/compact remote", "/compact snapcompact", "/compact handoffs",
	"/compact handoff\u{200B}focus", "/compact focus on handoff", "/shake", "/simul-uncompact full" } do
	check("check: hold only while working: " .. text, Commands.check(text, true) == "hold" and Commands.check(text, false) == "send")
end
check("check: a side question goes beside the turn", Commands.check("/btw what now?", true) == "send")
local verdict, why = Commands.check("/model haiku", false)
check("check: /model with a name is refused, with /switch named", verdict == "refuse" and why ~= nil and string.find(why, "/switch haiku", 1, true) ~= nil)
check("check: bare /model is sent", Commands.check("/model", true) == "send")
check("check: plain text is sent", Commands.check("hello", true) == "send")

-- The baseline is the newest top-level row.
check("baseline: the newest row", Commands.baseline(tree("typed_before")) == "1u")
check("baseline: a read of every region", Commands.baseline({ main = tree("typed_before") }) == "1u")
check("baseline: no transcript, none", Commands.baseline(nil) == nil and Commands.baseline({ id = "main", k = "col" }) == nil)

-- omp 19.1 starts a handoff with a loader in its dock (its turn's label may
-- come first); a start toast counts too. Both spellings use omp's compaction
-- errors and completion toast.
local function status(id, words)
	return { id = id, k = "toast", p = { role = "omp.toast.status", text = words } }
end
local function notice(role, words)
	return { id = "error", k = "row", p = { role = role }, c = { { k = "text", p = { spans = { { t = words } } } } } }
end
local function divider(label)
	return { id = "cut", k = "section", p = { role = "omp.compaction", head = {
		{ t = label }, { t = " · 66K" }, { t = " → " }, { t = "10K tokens" },
	} } }
end
for _, text in { "/handoff keep the plan", "/compact handoff keep the plan" } do
	local command = Commands.parse(text)
	local function receipt(rows, after, previous)
		return outcome(command, text, { k = "col", c = rows }, after or "base", tree("turn_dock"), tree("picker_layer"), true, true, previous)
	end
	local base = { id = "base", k = "card" }
	local started = status("start", "Compacting context in the background… (esc to cancel)")
	local complete = status("end", "Compaction complete")
	local handed = divider("Handed-off")
	local noise = { base, status("switch", "Session-only model: x/y."),
		notice("omp.notice.warning", "The tool could not handle compact input"), divider("Soft-compacted"),
		{ id = "note", k = "text", p = { text = "Compaction complete" } },
		{ id = "reply", k = "col", p = { role = "omp.assistant" } } }
	local quiet = receipt(noise)
	check(text .. ": the turn, picker, other toasts and end of the turn prove nothing",
		quiet.state == "pending" and quiet.detail == Commands.running("handoff"), quiet.detail)
	table.insert(noise, started)
	local running = receipt(noise)
	check(text .. ": the start toast is progress, even after the turn settles",
		running.state == "pending" and running.detail == Commands.HANDOFF_PROGRESS, running.detail)
	for _, refusal in {
		notice("omp.notice.warning", "Context compaction is already in progress"),
		notice("omp.notice.warning", "Nothing to compact (no messages yet)"),
		notice("omp.notice.error", "Compaction failed: Nothing to compact (session too small)"),
		notice("omp.notice.error", "Compaction cancelled"),
	} do
		local refused = receipt({ base, started, refusal, handed, complete })
		check(text .. ": a refusal wins over another handoff's completion",
			refused.state == "failed" and refused.detail == Commands.text_of(refusal, Commands.TEXT), refused.detail)
	end
	local done = receipt({ base, started, complete })
	check(text .. ": the completion toast ends it, with no words", done.state == "sent" and done.detail == nil)
	check(text .. ": an earlier completion is not the new handoff's", receipt({ base, complete, started }).state == "pending")
	local cut = receipt({ base, started, handed })
	check(text .. ": a fresh handoff divider ends it, with no words (the context line shows it)", cut.state == "sent" and cut.detail == nil)
	check(text .. ": a rebuild can erase this command's refusal and show the first handoff's result",
		receipt({ handed, complete }, "gone").state == "pending" and receipt({ started, handed, complete }, "gone").state == "pending")
	local rebuilt = receipt({ handed, complete }, "gone", running.detail)
	check(text .. ": an observed start and completion survive separate polls", rebuilt.state == "sent" and rebuilt.detail == nil)
end

-- omp 19's TUI handoff, as a sandbox omp 19.2.0 drew it (2026-11-26): no
-- start toast; while it writes the summary the dock's `omp.working` row holds
-- an `omp.working.label` "Compacting context in the background…" (Tern lists
-- the agent idle); then a redrawn transcript (new ids) with an
-- `omp.compaction` "Handed-off · 12K → 7.6K tokens" and the toast
-- "Compaction complete". FAULTS, 2026-11-25: the card waited out its 300 s
-- and said the handoff was not confirmed.
do
	local function working(id, words)
		return { id = id, k = "row", p = { role = "omp.working" }, c = {
			{ k = "text", p = { role = "omp.working.sep", text = "·" } },
			{ k = "shimmer", p = { role = "omp.working.label", text = words } },
			{ k = "row", p = { role = "omp.working.stop" }, c = { { k = "text", p = { text = "Stop" } } } },
		} }
	end
	local alone = { id = "dock", k = "col", c = { working("w", "Compacting context in the background…") } }
	local beside = { id = "dock", k = "col", c = { working("t", "Working…"), working("w", "Compacting context in the background…") } }
	check("handing_off: omp's label", Commands.handing_off(alone) and Commands.working(alone) == "Compacting context in the background…")
	check("handing_off: the label behind a turn's", Commands.handing_off(beside) and Commands.working(beside) == "Working…")
	check("handing_off: a turn alone is not a handoff", not Commands.handing_off(tree("turn_dock")))
	check("handing_off: a foreground /compact is not a handoff",
		not Commands.handing_off({ id = "dock", k = "col", c = { working("w", "Compacting context…") } }))
	local base = { id = "base", k = "card" }
	local writing = outcome("handoff", "/handoff", { k = "col", c = { base } }, "base", alone)
	check("handoff: the dock label is the start", writing.state == "pending" and writing.detail == Commands.HANDOFF_PROGRESS, writing.detail)
	local redrawn = { k = "col", c = { { id = "3~1", k = "col", p = { role = "omp.assistant" } }, divider("Handed-off"), status("5~1", "Compaction complete") } }
	local done = outcome("handoff", "/handoff", redrawn, "base", nil, nil, true, false, writing.detail)
	check("handoff: the redraw ends it, with no words", done.state == "sent" and done.detail == nil, done.detail)
end

-- omp 19.5's handoff, as a sandbox omp 19.5.1 drew it (Tern 0.9.53,
-- 2026-12-12; tests/samples/commands.luau): its own words after the
-- method's icon. Idle, the working label says "Handing off in the
-- background…"; beside a turn the label stays "Working…" and the hud's
-- compaction row names the handoff. Then a redrawn transcript, its divider
-- headed "Handed off · 6.7K → 7K tokens", and the toast "Handed off".
-- COMPAC, 2026-12-12: the card waited out its 300 s, then said "Delivery
-- not confirmed" for a handoff omp ended in 24 s.
do
	local idle_dock, busy_dock = tree("handoff_19_5_dock"), tree("handoff_19_5_busy_dock")
	check("19.5 handing_off: the idle label", Commands.handing_off(idle_dock) and Commands.working(idle_dock) == "Handing off in the background…", Commands.working(idle_dock))
	check("19.5 handing_off: the hud row beside a turn, whose label stays first",
		Commands.handing_off(busy_dock) and Commands.working(busy_dock) == "Working…", Commands.working(busy_dock))
	check("19.5 handing_off: a turn alone is not a handoff", not Commands.handing_off(tree("turn_dock")))
	for _, case in {
		{ name = "idle", before = "handoff_19_5_before", dock = idle_dock, after = "handoff_19_5_after", beside = false },
		{ name = "beside a turn", before = "handoff_19_5_busy_before", dock = busy_dock, after = "handoff_19_5_busy_after", beside = true },
	} do
		local base = Commands.baseline(tree(case.before))
		local writing = outcome("handoff", "/handoff", tree(case.before), base, case.dock, nil, false, case.beside)
		check("19.5 handoff " .. case.name .. ": the dock is the start",
			writing.state == "pending" and writing.detail == Commands.HANDOFF_PROGRESS, writing.detail)
		local done = outcome("handoff", "/handoff", tree(case.after), base, nil, nil, true, case.beside, writing.detail)
		check("19.5 handoff " .. case.name .. ": the redraw with omp's toast ends it, with no words",
			done.state == "sent" and done.detail == nil, done.detail)
		local unseen = outcome("handoff", "/handoff", tree(case.after), base, nil, nil, true, case.beside, Commands.running("handoff"))
		check("19.5 handoff " .. case.name .. ": a redraw with no start seen is not this send's", unseen.state == "pending", unseen.detail)
	end
	-- The divider ends a handoff whose transcript was not drawn again.
	local after = tree("handoff_19_5_after")
	local cut = { k = "col", c = { { id = "base", k = "card" }, after.c[#after.c - 1] } }
	local divided = outcome("handoff", "/handoff", cut, "base", nil, nil, true, false, Commands.HANDOFF_PROGRESS)
	check("19.5 handoff: omp's Handed off divider ends it", divided.state == "sent" and divided.detail == nil, divided.detail)
	-- A session with nothing new to compact: omp refuses with a warning.
	local refused = tree("handoff_19_5_refused")
	local small = outcome("handoff", "/handoff", refused, refused.c[#refused.c - 1].id, nil, nil, true)
	check("19.5 handoff: omp's refusal is the outcome, in its words",
		small.state == "failed" and small.detail == "Nothing to compact (session too small)", small.detail)
	-- omp's other symbol presets: an emoji before the words, or none.
	local base = { id = "base", k = "card" }
	local function emoji_toast(words)
		return { id = "t", k = "toast", p = { role = "omp.toast.status", text = "\u{1F91D} " .. words } }
	end
	local emoji_dock = { id = "dock", k = "col", c = { { id = "w", k = "row", p = { role = "omp.working" }, c = {
		{ k = "shimmer", p = { role = "omp.working.label", spans = { { s = "muted", t = "\u{1F91D} Handing off in the background…" } } } } } } } }
	check("19.5 handing_off: an emoji before the label", Commands.handing_off(emoji_dock))
	local plain_done = outcome("handoff", "/handoff", { k = "col", c = { base, emoji_toast("Handed off") } }, "base", nil, nil, true, false, Commands.HANDOFF_PROGRESS)
	check("19.5 handoff: an emoji before omp's toast still ends it", plain_done.state == "sent", plain_done.detail)
	for _, words in { "\u{F2B5} Handoff failed: provider overloaded", "\u{1F91D} Handoff cancelled", "Already compacted" } do
		local row = { id = "n", k = "row", p = { role = "omp.notice.error" }, c = { { k = "text", p = { text = words } } } }
		local failed = outcome("handoff", "/handoff", { k = "col", c = { base, row } }, "base", emoji_dock, nil, false, false, Commands.HANDOFF_PROGRESS)
		check("19.5 handoff: omp's failure is the outcome: " .. words, failed.state == "failed" and failed.detail == Commands.text_of(row, Commands.TEXT), failed.detail)
	end
	local auto = { id = "dock", k = "col", c = { { id = "w", k = "row", p = { role = "omp.working" }, c = {
		{ k = "shimmer", p = { role = "omp.working.label", spans = { { s = "muted icon", t = "\u{F2B5}" }, { s = "muted", t = "Handing off automatically in the background…" } } } } } } } }
	check("19.5 handing_off: omp's automatic handoff is not a card's", not Commands.handing_off(auto))
end

-- /switch: its toast is the success; the context line shows the new model.
local switched = outcome("switch", "/switch openai-codex/gpt-6.1-terra", tree("switched"), "2k")
check("switch: the toast is a success with no words", switched.state == "sent" and switched.detail == nil, switched.detail)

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
local skipped = outcome("usage", "/usage", auto, "0", nil, nil, true)
check("auto compaction warnings are skipped", skipped.state == "sent" and skipped.detail == nil)

-- A turn's own notice is not a command's sent beside it; the toast is.
local beside = { id = "main", k = "col", c = {
	{ id = "0", k = "card", p = { role = "omp.user" } },
	{ id = "w", k = "row", p = { role = "omp.notice.warning" }, c = { { id = "w.1", k = "text", p = { spans = { { t = "Fallback: the provider is busy, using another model." } } } } } },
	{ id = "t", k = "toast", p = { role = "omp.toast.status", text = "Session-only model: x/y. Use M." } },
} }
local aside = outcome("switch", "/switch x/y", beside, "0", nil, nil, false, true)
check("beside a turn: its notice is skipped, the toast counts", aside.state == "sent" and aside.detail == nil, aside.detail)
check("at the prompt: a new notice is the command's", outcome("switch", "/switch x/y", beside, "0").state == "failed")
check("beside a turn: a notice naming a model is no /model failure", outcome("model", "/model", beside, "0", nil, tree("picker_layer"), false, true).detail == "omp opened Models in its pane")

-- No baseline (its read failed): no row can be told new.
local unknown = outcome("switch", "/switch x", tree("failed"), nil, nil, nil, true)
check("no baseline: old rows are not the outcome", unknown.state == "sent" and unknown.detail == nil)
-- The transcript drawn again: only a compaction counts, and only for a
-- context command.
local redrawn = outcome("switch", "/switch x", tree("handed_off"), "gone", nil, nil, true)
check("drawn again: another command's look ignores the old rows", redrawn.state == "sent" and redrawn.detail == nil, redrawn.detail)
check("drawn again: an old notice does not resolve a handoff", outcome("handoff", "/handoff", tree("failed"), "gone", nil, nil, true).state == "pending")

-- A text with runs of space matches its message as drawn.
local spaced = { id = "main", k = "col", c = {
	{ id = "0", k = "card", p = { role = "omp.assistant" } },
	{ id = "u", k = "card", p = { role = "omp.user" }, c = { { id = "u.t", k = "md", p = { text = "/frob  two\n  lines" } } } },
} }
check("typed: runs of space still match", string.find(outcome("frob", "/frob  two\n  lines", spaced, "0").detail or "", "sent the text to the model", 1, true) ~= nil)

-- A text from omp keeps its words, without omp's icons (private-use
-- characters); a line in omp's accent colour is its success line, so no words.
local icon = { id = "main", k = "col", c = { { id = "0", k = "card" }, { id = "t", k = "text", p = { spans = { { t = "Saved \u{F0635} M. Next." } } } } } }
check("a text from omp keeps its words, icons left out", outcome("x", "/x", icon, "0").detail == "Saved M. Next.", outcome("x", "/x", icon, "0").detail)
local fresh = { id = "main", k = "col", c = { { id = "0", k = "card" }, { id = "t", k = "text", p = { spans = { { s = "accent icon", t = "\u{F00C}" }, { s = "accent", t = "New session started" } } } } } }
local started_new = outcome("new", "/new", fresh, "0")
check("omp's accent success line is a success with no words", started_new.state == "sent" and started_new.detail == nil, started_new.detail)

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
local going = Commands.outcome("continue", "c", look({}, "Working…"))
check("continue: omp's working label is it going on, with no words", going.state == "sent" and going.detail == nil)
check("continue: a new assistant row is it going on", Commands.outcome("continue", "c", look({ { id = "a", k = "col", p = { role = "omp.assistant" } } })).state == "sent")
check("continue: nothing yet waits", Commands.outcome("continue", ".", look({})).state == "pending")
check("continue: a lone c as your message went to the model", Commands.outcome("continue", "c", look({ user_row("u", "c") })).detail == "omp sent it to the model as a message")
check("continue: another message with a c in it is not it", Commands.outcome("continue", "c", look({ user_row("u", "check the cache") })).state == "pending")

-- lib/handoffs.luau: a roster's handoff moves its card only once omp shows it started.
do
	local Handoffs = require("../lib/handoffs")
	local function acks(detail: string?)
		return { schema = 1, acks = { a1 = { status = "confirming", detail = detail,
			dispatch = { pane = 7, state = "confirming", command = { name = "handoff", text = "/handoff", at = 1 } } } } }
	end
	Handoffs.note("k", acks("omp is handing off the context"))
	check("handoffs: a handoff omp has not shown starting does not count", not Handoffs.running(7))
	Handoffs.note("k", acks(Commands.HANDOFF_PROGRESS))
	check("handoffs: a started handoff counts, from its send", Handoffs.running(7) == 1)
	Handoffs.note("k", nil)
	check("handoffs: acks gone, nothing counts", not Handoffs.running(7))
end

-- lib/links.luau: an idle agent with a handoff omp works on sits in working, not needs.
do
	local L = require("../lib/links")
	local a = { pane = 3, state = "idle", since = 1, title = "A: t", project = "p", cwd = "/p", hands = {}, lane = "needs",
		seen = false, dismissed = false, alert = false, omp_session = "s3", handing_off = 5 }
	check("links: a handing-off idle agent is placed in working", L.place_all({ [3] = a }, 10, {})[3].lane == "working")
end

T.done()
