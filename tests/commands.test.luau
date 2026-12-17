--!nonstrict
-- Run with: luau tests/commands.test.luau
-- The captured surfaces come from tests/samples/commands.luau. A command's
-- outcome comes from the feed (tests/actions.test.luau); omp's surface gives
-- only the card's words.
local Commands = require("../lib/commands")
local json = require("./helpers/json")
local samples = require("./samples/commands")

local T = require("./helpers/check")
local check = T.check

local function tree(name: string): any
	return json.decode((samples :: any)[name])
end

-- Parsing.
local name, args = Commands.parse("  /Handoff keep the plan  ")
check("parse: name in lower case, the rest trimmed", name == "handoff" and args == "keep the plan")
check("parse: a bare command has no rest", select(2, Commands.parse("/compact")) == "" and Commands.parse("/compact") == "compact")
check("parse: a path or a word is no command", Commands.parse("/tmp/x is a path") == nil and Commands.parse("hello /btw") == nil and Commands.parse("/skill:writing go") == "skill:writing")
check("parse: a name runs into other text", Commands.parse("/btw?") == nil)
-- omp splits a command at its first space or `:` (omp's parseSlashCommand):
-- the builtins Simul treats on their own take the colon form; an
-- extension's name keeps its colon.
for _, case in {
	{ "/switch:anthropic/claude-haiku-4-5", "switch", "anthropic/claude-haiku-4-5" },
	{ "/compact:soft keep it ", "compact", "soft keep it" }, { "/Handoff:focus", "handoff", "focus" },
	{ "/btw:  why now", "btw", "why now" }, { "/model:haiku", "model:haiku", "" }, { "/shake:", "shake", "" },
	{ "/skill:writing go", "skill:writing", "go" }, { "/frob:x", "frob:x", "" },
} do
	local n, a = Commands.parse(case[1])
	check("parse: " .. case[1] .. " is " .. case[2] .. " with " .. case[3], n == case[2] and a == case[3], tostring(n) .. "|" .. a)
end

-- lib/contracts.luau `slash_bounds`: a name that runs into other text past
-- a colon ends before the colon; a name that ends at a space or the end
-- keeps its bounds, colon and all.
do
	local C = require("../lib/contracts")
	local function bounds(text: string): string
		local first, last = C.slash_bounds(text)
		return tostring(first) .. "," .. tostring(last)
	end
	for _, case in {
		{ "/switch:anthropic/claude-x", "1,7", "switch", "anthropic/claude-x" },
		{ " /btw:why?", "2,5", "btw", "why?" },
		{ "/skill:writing args", "1,14", "skill:writing", "args" },
		{ "/compact:soft", "1,13", "compact", "soft" },
		{ "/handoff", "1,8", "handoff", "" },
	} do
		local n, a = Commands.parse(case[1])
		check("bounds: " .. case[1] .. " is " .. case[2], bounds(case[1]) == case[2] and C.is_slash(case[1]), bounds(case[1]))
		check("bounds: " .. case[1] .. " parses as " .. case[3] .. " with " .. case[4], n == case[3] and a == case[4], tostring(n) .. "|" .. a)
	end
	for _, text in { "/btw?", "/tmp/x is a path", "see /btw", "/:x", "/path:12. Please inspect this line.", "/tmp/x:12",
		"/model:haiku.", "/Switch:x/y" } do
		check("bounds: " .. text .. " is no command", C.slash_bounds(text) == nil and not C.is_slash(text))
	end
end

-- What Simul sends for a compaction: omp's /handoff alias for a handoff,
-- else /compact and its arguments, with no space at either end.
local function wire(text: string): string?
	local name, args = Commands.parse(text)
	return Commands.compaction_wire(name, args)
end
for _, case in {
	{ "/handoff", "/handoff" }, { " /handoff keep the plan\u{3000}", "/handoff keep the plan" },
	{ "/compact handoff", "/handoff" }, { "/compact HANDOFF\tfocus on tests", "/handoff focus on tests" },
	{ "/compact", "/compact" }, { "/compact soft", "/compact soft" }, { "\u{FEFF}/Compact\u{2009}soft\u{A0}keep it ", "/compact soft\u{A0}keep it" },
	{ "/compact handoffs", "/compact handoffs" }, { "/compact:soft keep", "/compact soft keep" }, { "/compact:handoff go", "/handoff go" },
	{ "/handoff:focus", "/handoff focus" },
} do
	check("wire: " .. case[1] .. " goes as " .. case[2], wire(case[1]) == case[2], tostring(wire(case[1])))
end
check("wire: another command has none", wire("/shake") == nil and wire("/model") == nil and wire("hello") == nil)

-- Every other slash command goes as typed, trimmed only at both ends as
-- omp's composer trims it: newlines and indentation inside it stay. A
-- compaction goes as above. omp fingerprints the text after its own trim,
-- Unicode spaces too.
for _, case in {
	{ " /Switch\u{A0}anthropic/claude-haiku-4-5\u{A0}", "/Switch\u{A0}anthropic/claude-haiku-4-5" },
	{ "/usage\u{3000}", "/usage" }, { "/frob\ttwo  words\n", "/frob\ttwo  words" },
	{ "\n/frob one\n  two\n\tthree \n", "/frob one\n  two\n\tthree" }, { "/switch:x/y:high ", "/switch:x/y:high" },
	{ "/btw:why\u{A0}now ", "/btw:why\u{A0}now" },
	{ "\u{FEFF}/compact\u{2009}handoff", "/handoff" }, { "/compact soft ", "/compact soft" }, { "/compact:soft", "/compact soft" },
} do
	check("canonical: " .. case[1] .. " goes as " .. case[2], Commands.wire(case[1]) == case[2], tostring(Commands.wire(case[1])))
end
check("canonical: a text that is no command has none", Commands.wire("hello") == nil and Commands.wire("/tmp/x is a path") == nil)

-- The method a sent compaction asks for, by the feed writer's rule
-- (omp/simul-feed.ts `compactionAsked`): a run must have asked the same.
-- Except `/handoff --local`: it compacts nothing and claims no run (nil),
-- though the writer records `asked` "handoff" for it.
for _, case in {
	{ "/handoff", "handoff" }, { "/handoff keep the plan", "handoff" }, { "/compact soft", "soft" },
	{ "/compact SOFT keep it", "soft" }, { "/compact remote", "remote" }, { "/compact soft\u{A0}keep", "soft" },
	{ "/compact", nil }, { "/compact softer", nil }, { "/compact handoffs", nil }, { "/compact focus on soft", nil },
	{ "/model", nil }, { "/compact:remote", "remote" }, { "/handoff:focus", "handoff" },
	{ "/handoff --local", nil }, { "/handoff: --local", nil }, { "/handoff --local keep", "handoff" },
} do
	check("asked: " .. case[1] .. " asks " .. tostring(case[2]), Commands.asked(case[1]) == case[2], tostring(Commands.asked(case[1])))
end

-- What the roster does before a send.
for _, text in { "/handoff", "/handoff focus on tests", "/compact handoff", "/compact HANDOFF\tfocus on tests",
	"/compact handoff\u{A0}focus", "\u{FEFF}/compact\u{2009}handoff\u{3000}focus", "/compact:handoff", "/handoff:focus" } do
	check("check: send now, working or idle: " .. text, Commands.check(text, true) == "send" and Commands.check(text, false) == "send")
end
for _, text in { "/compact", "/compact soft", "/compact remote", "/compact snapcompact", "/compact handoffs",
	"/compact handoff\u{200B}focus", "/compact focus on handoff", "/shake", "/simul-uncompact full", "/compact:soft", "/shake:all" } do
	check("check: hold only while working: " .. text, Commands.check(text, true) == "hold" and Commands.check(text, false) == "send")
end
check("check: a side question goes beside the turn", Commands.check("/btw what now?", true) == "send")
local verdict, why = Commands.check("/model haiku", false)
check("check: /model with a name is refused, with /switch named", verdict == "refuse" and why ~= nil and string.find(why, "/switch haiku", 1, true) ~= nil)
check("check: bare /model is sent", Commands.check("/model", true) == "send")
check("check: /model:haiku goes to omp unchanged", Commands.check("/model:haiku", false) == "send" and Commands.wire("/model:haiku") == "/model:haiku")
for _, case in {
	{ "/handoff --local", true }, { "/handoff: --local", true }, { " /Handoff   --local ", true },
	{ "/handoff --local keep", false }, { "/handoff", false }, { "/compact --local", false },
} do
	check("local handoff: " .. case[1], Commands.is_local_handoff(Commands.wire(case[1])) == case[2])
end
for _, case in {
	{ "anthropic/claude-x", true }, { "claude-x", true }, { "Claude-X:high", true }, { "anthropic/CLAUDE-X:low --fast", true },
	{ "claude-y", false }, { "openai/claude-x", false }, { "default", false }, { "", false },
} do
	check("switch names: " .. case[1], Commands.switch_names(case[1], "anthropic/claude-x") == case[2])
end
check("switch names: no feed model names nothing", not Commands.switch_names("claude-x", nil))
check("check: plain text is sent", Commands.check("hello", true) == "send")

-- The baseline is the newest top-level row.
check("baseline: the newest row", Commands.baseline(tree("typed_before")) == "1u")
check("baseline: a read of every region", Commands.baseline({ main = tree("typed_before") }) == "1u")
check("baseline: no transcript, none", Commands.baseline(nil) == nil and Commands.baseline({ id = "main", k = "col" }) == nil)

-- The card's words from omp: bare /model's picker in the layer, and a text
-- without omp's icons (private-use characters).
check("opened: omp's picker", Commands.opened(tree("picker_layer")) == "Models")
check("opened: nothing open", Commands.opened(nil) == nil and Commands.opened({ id = "layer", k = "col", c = {} }) == nil)
local icon = { id = "t", k = "text", p = { spans = { { t = "Saved \u{F0635} M." }, { s = "accent icon", t = "\u{F00C}" }, { t = " Next." } } } }
check("text: omp's words, icons left out", Commands.text_of(icon, Commands.TEXT) == "Saved M. Next.", Commands.text_of(icon, Commands.TEXT))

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
