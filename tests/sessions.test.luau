--!nonstrict
-- Run with: luau tests/sessions.test.luau
-- The explorer keeps the common sheet head and foot, including empty and
-- loading lists and every summary state. Requiring Sessions first also
-- covers its render-time access to the sheet builders.
local Sessions = require("../lib/v_sessions")
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Route = require("../lib/route")
local U = require("../lib/ui")
local sample = require("./samples/model")
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local cwd = "/work/ledger-app"
local sheet = Sessions.open({ ui = {} }, cwd)
local ctx = {
	ui = { view = "projects", cursor = {}, drafts = {}, sheet = sheet },
	settings = { actions = C.default_actions() }, now = sample.now,
}
local function render()
	return Sessions.render(ctx, sheet)
end
local unloaded = render()
check("unloaded list has an inert resume", Fake.act(Fake.by_key(unloaded, "resume")) == nil
	and Fake.has_class(Fake.by_key(unloaded, "resume"), "is-off") and Fake.text(Fake.by_key(unloaded, "detail")) == "No past sessions")
ctx.past = { [cwd] = {
	{ file = "/s/ledger-1.jsonl", title = "Ship the ledger", at = sample.now - 120 },
	{ file = "/s/ledger-2.jsonl", title = "Audit the tables", at = sample.now - 3600 },
} }
local reading = render()
check("loaded list enables resume", Fake.act(Fake.by_key(reading, "resume")) == "sheet-change"
	and not Fake.has_class(Fake.by_key(reading, "resume"), "is-off"))
check("head names the folder and count", Fake.by_key(reading, "sheet").p.head == "ledger-app · past sessions"
	and Fake.by_key(reading, "sheet").p.meta == "2 sessions, newest first")
local wait = Fake.by_key(Fake.by_key(reading, "none"), "wait")
check("summary waits for the host with a spinner", wait ~= nil and wait.p.title == "Reading the session"
	and Fake.find(wait, function(n) return n.k == "spinner" end) ~= nil)

ctx.summaries = { ["/s/ledger-1.jsonl"] = false }
check("missing summary keeps its message", Fake.by_key(render(), "none").p.text == "No summary")
local files = {}
for i = 1, 14 do files[i] = "lib/file" .. i .. ".luau" end
ctx.summaries["/s/ledger-1.jsonl"] = {
	started = sample.now - 1800, ended = sample.now - 120, turns = 4, model = "test-model",
	prompt = string.rep("é", 1201), outcome = "```sh\npwd\n```", files = files, more = true,
}
local full = render()
check("full summary keeps its text and file controls", Fake.by_key(full, "prompt").p.text == string.rep("é", 1200) .. "…"
	and Fake.act(Fake.by_key(full, "f1")) == "session-glimpse=" .. cwd .. "/lib/file1.luau"
	and Fake.by_key(full, "f13") == nil and Fake.by_key(full, "more").p.text == "+2+ more")
local function outcome(root)
	return Fake.find(Fake.by_key(root, "outcome"), function(n) return n.k == "md" end)
end
local md = outcome(full)
check("the last reply uses native Markdown in the session folder", md.p.text == "```sh\npwd\n```"
	and md.p.cwd == cwd and md.p.icons == true and md.p.head == "always" and md.p.run ~= false)
ctx.summaries["/s/ledger-1.jsonl"].outcome_cut = true
check("a cut last reply never offers Run", outcome(render()).p.run == false)

Sessions.act(ctx, sheet, "sessions-pick", "/s/ledger-2.jsonl")
local selected = render()
check("phone selection shows its detail and keeps the pane key", Route.extra(sheet).detail == true
	and Fake.by_key(selected, "d2") ~= nil and Fake.has_class(Fake.by_key(selected, "row-2"), "is-sel")
	and Fake.act(Fake.by_key(selected, "back")) == "sessions-back"
	and Fake.act(Fake.by_key(selected, "row-1")) == "sessions-pick=/s/ledger-1.jsonl")
Sessions.act(ctx, sheet, "sessions-back", nil)
check("back returns to the list", not Fake.has_class(render(), "is-detail"))

-- The list is made again from the live store while the sheet is open: a
-- session that finishes joins it at the top, a claimed one leaves it. The
-- selection stays on its session, so Resume resumes the one the user chose.
local past = ctx.past[cwd]
table.insert(past, 1, { file = "/s/ledger-0.jsonl", title = "Just finished", at = sample.now - 10 })
local after = render()
check("a session that joins the list keeps the selection on its session", sheet.sel == 3
	and Fake.has_class(Fake.by_key(after, "row-3"), "is-sel") and Sessions.selected(ctx, sheet).file == "/s/ledger-2.jsonl")
Sessions.move(ctx, sheet, -1)
check("a move steps from the session's row", Sessions.selected(ctx, sheet).file == "/s/ledger-1.jsonl")
table.remove(past, 1)
check("a session that leaves the list keeps the selection on its session", Sessions.selected(ctx, sheet).file == "/s/ledger-1.jsonl" and sheet.sel == 1)
Sessions.act(ctx, sheet, "sessions-pick", "/s/claimed.jsonl")
check("a tap on a session that left the list changes nothing", Sessions.selected(ctx, sheet).file == "/s/ledger-1.jsonl" and Route.extra(sheet).detail == false)

local resumed = Sessions.facts({ file = "/s/r.jsonl", title = "r", at = sample.now }, { started = sample.now - 259200, ended = sample.now }, sample.now)
check("a resumed session's days are a span, not a run", string.find(resumed, "spanned 3 d", 1, true) ~= nil and string.find(resumed, "ran ", 1, true) == nil, resumed)

local Sheets = require("../lib/v_sheets")
local layer = Sheets.render(ctx)
local wrapper = Fake.by_key(layer, "scrim")
local overlay = Fake.by_key(wrapper, "sheet")
check("the sessions sheet closes through its modal backdrop", Fake.has_class(wrapper, "is-sessions")
	and overlay.k == "overlay" and overlay.p.modal == true and overlay.p.actions.outside == "sheet-cancel")

T.done()
