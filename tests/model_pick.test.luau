--!nonstrict
-- Run with: luau tests/model_pick.test.luau
-- The classifier model row (lib/model_pick.luau): reading omp's catalogue,
-- the filter over roles and models, and the typing from ⏎ to a saved value.
local Pick = require("../lib/model_pick")
local C = require("../lib/contracts")

local T = require("./helpers/check")
local check = T.check

-- A JSON decoder for the one shape `omp models --json` prints in these tests.
local function decode(text: string): any
	if text == "not json" then error("bad json") end
	local models = {}
	for kind, selector, name in string.gmatch(text, '{"kind":"(%w*)","selector":"([^"]*)","name":"([^"]*)"}') do
		table.insert(models, { kind = if kind ~= "" then kind else nil, selector = selector, name = name })
	end
	return { models = models }
end
local function out(rows: { { string } }): string
	local parts = {}
	for _, r in rows do
		table.insert(parts, string.format('{"kind":"%s","selector":"%s","name":"%s"}', r[1], r[2], r[3]))
	end
	return "[" .. table.concat(parts, ",") .. "]"
end

local parsed = Pick.parse(out({
	{ "chat", "anthropic/claude-sonnet-5-5", "Claude Sonnet 5.5" },
	{ "image", "openai/gpt-image-2", "GPT Image 2" },
	{ "chat", "bad model id", "Spaces" },
	{ "", "mistral/codestral-latest", "Codestral" },
}), decode)
check("parse: chat models (and rows with no kind) with a valid selector, a lowercase search text",
	parsed ~= nil and #parsed == 2 and parsed[1].selector == "anthropic/claude-sonnet-5-5" and parsed[1].hay == "anthropic/claude-sonnet-5-5 claude sonnet 5.5"
		and parsed[2].selector == "mistral/codestral-latest")
check("parse: output that is not omp's list is nil", Pick.parse("not json", decode) == nil and Pick.parse("x", function() return { other = 1 } end) == nil)

local roles = Pick.roles({ task = "openai-codex/gpt-6.1-sol", default = "anthropic/claude-opus-5-5", commit = "openai-codex/gpt-6-luna", ["bad role"] = "x" })
local names = {}
for _, r in roles do table.insert(names, r[1]) end
check("roles: smol first even when omp sets none, then default, then the rest by name; a bad name is left out",
	table.concat(names, ",") == "smol,default,commit,task" and roles[1][2] == "Not set in omp", table.concat(names, ","))

local list = {}
local function model(selector: string, name: string)
	table.insert(list, { selector = selector, name = name, hay = string.lower(selector .. " " .. name) })
end
model("nanogpt/gemmasonnetish-27b", "Other")
model("nanogpt/gemma-distill", "Sonnet Distill")
model("openrouter/~anthropic/claude-sonnet-latest", "Claude Sonnet Latest")
model("anthropic/claude-sonnet-5-5", "Claude Sonnet 5.5")
model("cursor/sonnet-fast", "Fast")
for i = 1, 40 do
	model("nanogpt/model-" .. i, "Filler " .. i)
end

local function values(rows: { Pick.Row }): string
	local parts = {}
	for _, r in rows do table.insert(parts, r.section .. ":" .. r.value) end
	return table.concat(parts, " ")
end

local rows, more = Pick.matches(roles, list, "")
check("matches: an empty filter lists every role and no model", values(rows) == "roles:@smol roles:@default roles:@commit roles:@task" and more == 0, values(rows))

rows, more = Pick.matches(roles, list, "sonnet")
check("matches: a part of the id starting with the word first, then the name, then anywhere; catalogue order within each",
	values(rows) == "models:openrouter/~anthropic/claude-sonnet-latest models:anthropic/claude-sonnet-5-5 models:cursor/sonnet-fast models:nanogpt/gemma-distill models:nanogpt/gemmasonnetish-27b typed:sonnet", values(rows))

rows = Pick.matches(roles, list, "luna")
check("matches: a role matches by the model it names", values(rows) == "roles:@commit typed:luna", values(rows))

rows, more = Pick.matches(roles, list, "model")
check("matches: at most 8 models, and how many more match", #rows == 9 and rows[8].section == "models" and more == 32 and rows[9].section == "typed", tostring(more))

rows = Pick.matches(roles, list, "anthropic/claude-sonnet-5-5")
check("matches: no typed row when a row holds exactly what was typed", values(rows) == "models:anthropic/claude-sonnet-5-5", values(rows))
local crowded = {}
for i = 1, 9 do
	table.insert(crowded, { selector = "zz/foo-" .. i, name = "Foo " .. i, hay = "zz/foo-" .. i .. " foo " .. i })
end
table.insert(crowded, { selector = "zz/foo", name = "Foo", hay = "zz/foo foo" })
rows, more = Pick.matches({}, crowded, "zz/foo")
check("matches: the exact model comes first even when the limit is full of longer ids, and no typed row repeats it",
	rows[1].value == "zz/foo" and #rows == 8 and rows[8].section == "models" and more == 2, values(rows))
rows = Pick.matches(roles, list, "two words")
check("matches: no typed row for text that is not a selector", values(rows) == "", values(rows))
rows = Pick.matches(roles, nil, "@task")
check("matches: roles before the catalogue has arrived", values(rows) == "roles:@task", values(rows))

-- The typing, from ⏎ on the row to a saved value.
local saved: { string } = {}
local focused: { string } = {}
local api: Pick.Api = {
	set = function(v) table.insert(saved, v) end,
	focus = function(path) table.insert(focused, path or "main.app") end,
	reveal = function() end,
	rerender = function() end,
	fixture = function() return list end,
}
local sheet: any = { kind = "settings", sel = 1 }
local function key(name: string, text: string?)
	return Pick.key(sheet, { name = name, text = text or (if #name == 1 then name else nil) }, api, function() end)
end
local function type_text(text: string)
	for ch in string.gmatch(text, ".") do key(ch, ch) end
end
-- What the row draws: the rows the keys move over (Pick.row keeps them).
local function draw()
	sheet.pick.rows, sheet.pick.more = Pick.matches(roles, list, sheet.pick.buf.text)
end

Pick.begin(sheet, 11, api)
check("begin: the row's field has the typing with an empty filter", sheet.field == "model" and sheet.sel == 11 and sheet.pick.buf.text == ""
	and focused[#focused] == Pick.editor_path(11) and Pick.field_path(sheet) == "layer.scrim.sheet.content.body.inner.row-11.r.combo.mpf.editor")
type_text("sonnet")
draw()
key("down")
key("enter")
check("⏎ saves the row at the cursor (↓ moved it to the second) and ends the typing", saved[#saved] == "anthropic/claude-sonnet-5-5" and sheet.field == nil and focused[#focused] == "main.app", saved[#saved])

Pick.begin(sheet, 11, api)
type_text("x y")
draw()
local before = #saved
key("enter")
check("⏎ on text that is no role or model saves nothing and marks the field", #saved == before and sheet.field == "model" and sheet.pick.bad == true)
check("esc is the sheet's: the field leaves it to close the sheet", key("escape") == false and sheet.field == "model")

-- The typing ends without ⏎ (esc, the phone's pull, a tap outside, another
-- tab: the sheet calls `leave`): text that names nothing saves nothing, and
-- stays as the row's draft, red, for the next tap or ⏎.
check("leave: text that names nothing says why", Pick.leave(sheet, api) == Pick.BAD)
check("leave: the typing ends and nothing is saved", sheet.field == nil and sheet.pick == nil and #saved == before)
local reopened: any = { kind = "settings", sel = 1 }
Pick.begin(reopened, 11, api)
check("reopen: the text comes back red, with the caret at its end", reopened.pick.buf.text == "x y" and reopened.pick.buf.cursor == 3 and reopened.pick.bad == true, reopened.pick.buf.text)
Pick.leave(reopened, api)
local other_api: Pick.Api = { set = api.set, focus = api.focus, reveal = api.reveal, rerender = api.rerender, fixture = api.fixture }
local other: any = { kind = "settings", sel = 1 }
Pick.begin(other, 11, other_api)
check("another roster's row opens empty", other.pick.buf.text == "")
Pick.stop(other, other_api)
-- A tap elsewhere in the sheet ends the typing as `leave` does.
Pick.begin(sheet, 11, api)
check("the kept text is the one the row shows", sheet.pick.buf.text == "x y")
local noticed: string? = nil
api.notice = function(text: string) noticed = text end
Pick.focus(sheet, "layer.scrim.sheet.content.body.inner.row-3.r", api)
check("a tap on another row ends the typing and says why nothing was saved", sheet.field == nil and noticed ~= nil and string.find(noticed, Pick.BAD, 1, true) ~= nil, noticed)
api.notice = nil
Pick.begin(sheet, 11, api)
sheet.pick.buf = { text = "@task", cursor = 5 }
draw()
check("leave: a role typed in full saves as ⏎ would", Pick.leave(sheet, api) == nil and saved[#saved] == "@task" and sheet.field == nil)
Pick.begin(sheet, 11, api)
check("after a save the row opens empty", sheet.pick.buf.text == "" and sheet.pick.bad == nil)
draw()
local count = #saved
check("leave: an untouched empty filter changes nothing", Pick.leave(sheet, api) == nil and #saved == count)
Pick.begin(sheet, 11, api)
draw()
key("down")
local want = sheet.pick.rows[sheet.pick.cur].value
check("leave: a row the arrows chose saves as ⏎ would", sheet.pick.cur == 2 and Pick.leave(sheet, api) == nil and #saved == count + 1 and saved[#saved] == want, saved[#saved])

do
	local ctx = { ui = {}, settings = {}, model_roles = { task = "test/a" } }
	Pick.begin(sheet, 11, api)
	Pick.row(ctx, sheet, 11, "Model", "")
	key("down")
	ctx.model_roles.default = "test/b"
	Pick.row(ctx, sheet, 11, "Model", "")
	check("a role refresh keeps the role chosen with the arrows", Pick.leave(sheet, api) == nil and saved[#saved] == "@task")

	Pick.begin(sheet, 11, api)
	Pick.row(ctx, sheet, 11, "Model", "")
	key("down")
	ctx.model_roles.default = nil
	Pick.row(ctx, sheet, 11, "Model", "")
	local prior = #saved
	check("a vanished role does not save its replacement on blur", Pick.leave(sheet, api) == nil and #saved == prior)
end

-- A part of a name that matches several rows: the typing ends with no row
-- chosen, so nothing is saved, and the filter stays for the next tap.
Pick.begin(sheet, 11, api)
type_text("sonnet")
draw()
count = #saved
check("leave: a part of a name saves none of the rows it matches", #sheet.pick.rows > 1 and Pick.leave(sheet, api) == Pick.UNCHOSEN and #saved == count)
Pick.begin(sheet, 11, api)
check("reopen: that filter comes back, not red", sheet.pick.buf.text == "sonnet" and sheet.pick.bad == nil, sheet.pick.buf.text)
draw()
key("down")
type_text("-5")
draw()
check("leave: a row the arrows chose for an earlier filter is no choice", Pick.leave(sheet, api) == Pick.UNCHOSEN and #saved == count)
Pick.begin(sheet, 11, api)
Pick.stop(sheet, api)

-- A full outbox takes nothing: the text stays, at the field or as its draft.
local full: Pick.Api = { set = function() return false end, focus = api.focus, reveal = api.reveal, rerender = api.rerender, fixture = api.fixture }
Pick.begin(sheet, 11, full)
sheet.pick.buf = { text = "@task", cursor = 5 }
draw()
check("⏎ that the outbox does not take keeps the typing", Pick.commit(sheet, full) == false and sheet.field == "model" and sheet.pick.buf.text == "@task")
check("leave: a value the outbox does not take says why", Pick.leave(sheet, full) == Pick.BUSY and sheet.field == nil)
Pick.begin(sheet, 11, full)
check("reopen: that value comes back, not red", sheet.pick.buf.text == "@task" and sheet.pick.bad == nil, sheet.pick.buf.text)
Pick.stop(sheet, full)

Pick.begin(sheet, 11, api)
type_text("@review")
draw()
key("enter")
check("⏎ on a role omp does not list saves what was typed", saved[#saved] == "@review", saved[#saved])

Pick.toggle_off("@review", api)
check("off, then back to the model it had", saved[#saved] == "off")
Pick.toggle_off("off", api)
check("back from off: the model before", saved[#saved] == "@review")

check("Contracts.read_model: a role, a model or off; else the default",
	C.read_model("@task") == "@task" and C.read_model("off") == "off" and C.read_model("a/b:high") == "a/b:high" and C.read_model("a b") == C.CLASSIFY.model and C.read_model(nil) == C.CLASSIFY.model)

-- A failed read of omp's catalogue: the next may start RETRY_S later, not
-- CATALOGUE_S later (simul-3ea3ecbe619ab903).
do
	require("../lib/store").get = function() return { bin = "/fixture/omp" } end
	local runs, status = 0, 1
	getfenv(Pick.prefetch).tern = {
		process = { run = function(_argv, _opts, done)
			runs += 1
			done({ status = status, stdout = out({ { "chat", "a/b", "B" } }), stderr = "" })
		end },
		json = { decode = decode },
		log = { warn = function() end },
	}
	local live: Pick.Api = { set = api.set, focus = api.focus, reveal = api.reveal, rerender = api.rerender, fixture = function() return nil end }
	Pick.use(nil, nil)
	local now = os.time()
	Pick.prefetch(live, now)
	local _, _, failed = Pick.catalogue()
	check("a failed read says so", runs == 1 and failed == "Cannot read model list")
	Pick.prefetch(live, now + 1)
	check("no second read straight after a failure", runs == 1)
	status = 0
	Pick.prefetch(live, now + Pick.RETRY_S + 1)
	local got, _, still = Pick.catalogue()
	check("a read again RETRY_S after a failure, well before CATALOGUE_S", runs == 2 and got ~= nil and still == nil and Pick.RETRY_S < Pick.CATALOGUE_S)
	Pick.prefetch(live, now + Pick.RETRY_S + 2)
	check("a good list stays fresh", runs == 2)
	-- The clock went back: the last good read is "in the future", so a read
	-- starts and fails. Its retry must not wait for that good read's time.
	status = 1
	Pick.use({ { selector = "a/b", name = "B" } } :: any, os.time() + 20)
	Pick.prefetch(live, now)
	check("a read after the clock went back", runs == 3)
	status = 0
	Pick.prefetch(live, now + Pick.RETRY_S + 1)
	check("its retry follows RETRY_S, not the older good read", runs == 4)
	getfenv(Pick.prefetch).tern = nil
end

do
	-- A model that no role resolves to has no `to` line: the chip's children
	-- must still reach Tern as a list (0.361.2 failed the whole view with
	-- "`c` must be a list").
	local row = Pick.row({ ui = {}, settings = { classify_model = "anthropic/claude-sonnet-5-5" }, model_roles = {} }, { kind = "settings", sel = 1 }, 19, "Model", "")
	local chip = row.c[2].c[1].c[1].c[1]
	check("a chip without a role target sends its children as a list",
		chip.p.key == "preview" and #chip.c == 2 and chip.c[2].k == "icon" and next(chip.c, 2) == nil)
end

T.done()
