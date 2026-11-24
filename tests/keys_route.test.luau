--!nonstrict
-- Run with: luau tests/keys_route.test.luau
-- Check the inverse of help-to-handler tests: every plain key that performs
-- an action must have help in its own scope, not merely somewhere in KEYS.
local C = require("../lib/contracts")
local Keys = require("../lib/keys")
local Route = require("../lib/route")
local sample = require("./samples/model")

local failures = 0
local function check(name, ok, detail)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function context(over)
	local ctx = {
		list = sample.list, now = sample.now, stale = false,
		settings = { actions = C.default_actions() },
		past = { ["/work/ledger-app"] = {
			{ file = "/s/one.jsonl", title = "One", at = 2 },
			{ file = "/s/two.jsonl", title = "Two", at = 1 },
		} },
		ui = {
			view = "agents", lane = "needs", cursor = { needs = 101, projects = 101 },
			drafts = {}, gen = "keys-route", counter = 1,
		},
	}
	for k, v in over or {} do ctx.ui[k] = v end
	return ctx
end

local cases = {}
local function add(name, ctx, surface)
	table.insert(cases, { name = name, state = Route.state(ctx), surface = surface })
end

-- Cover the actual sample agents in both views, with and without an open card.
-- The samples include needs-you, working, idle, parked and outdated agents.
for _, view in { "agents", "projects" } do
	add(view .. "/empty", context({ view = view, cursor = {} }))
	for _, agent in sample.list.agents do
		for _, opened in { false, true } do
			local ctx = context({ view = view, lane = agent.lane,
				cursor = { [agent.lane] = agent.pane, projects = agent.pane } })
			if opened then ctx.ui.open, ctx.ui.open_in_projects = agent.pane, agent.pane end
			add(view .. "/" .. agent.pane .. "/" .. tostring(opened), ctx)
		end
	end
	local past = context({ view = view, cursor = {}, cursor_file = "/s/one.jsonl" })
	add(view .. "/past", past)
	local held = context({ view = view })
	held.held = { ["101"] = {} }
	add(view .. "/undo", held)
	local focus = context({ view = view })
	focus.settings.domain_focus = true
	add(view .. "/focus-enabled", focus, "focus-rest")
	for _, panel in { false, true } do
		focus = context({ view = view, search_open = true, focus_panel = panel, layers_open = panel or nil })
		focus.settings.domain_focus = true
		add(view .. "/focus-search/" .. tostring(panel), focus, if panel then "focus" else "search")
	end
	add(view .. "/search", context({ view = view, search_open = true }), "search")
end

for _, flag in { "snoozed", "undrawn" } do
	local ctx = context({ lane = "idle", cursor = { idle = 108 }, open = 108 })
	ctx.list = copy(sample.list)
	for _, agent in ctx.list.agents do
		if agent.pane == 108 then agent[flag] = true end
	end
	add("card/" .. flag, ctx)
end
-- Crew routing needs only these State flags, as in the synthetic State matrix
-- in route.test.luau; no crew renderer or live pane is needed here.
local crew = Route.state(context({ open = 101 }))
crew.crew = true
table.insert(cases, { name = "card/crew", state = crew })

for _, enabled in { false, true } do
	for page = 1, (if enabled then 4 else 3) do
		local ctx = context({ sheet = Route.sheet("settings") })
		ctx.settings.domain_focus = enabled
		Route.extra(ctx.ui.sheet).page = page
		add("settings/" .. tostring(enabled) .. "/" .. page, ctx, "settings")
	end
end
for _, field in { "quick", "model", "folder" } do
	local ctx = context({ sheet = Route.sheet("settings") })
	Route.extra(ctx.ui.sheet).field = field
	add("settings/field/" .. field, ctx, "settings-" .. field)
end
for _, kind in { "keys", "sessions", "close", "interrupt", "restart", "bring" } do
	for _, cancel in { false, true } do
		local ctx = context({ sheet = Route.sheet(kind, 105), open = 101, search_open = true })
		ctx.ui.sheet.cancel = cancel
		add("sheet/" .. kind .. "/" .. tostring(cancel), ctx, kind)
	end
end

for _, step in { "question", "review", "hidden", "custom", "note" } do
	for _, touch in { false, true } do
		local ctx = context({ cursor = { needs = 102 }, open = 102, return_touch = touch })
		ctx.list = copy(sample.list)
		for _, agent in ctx.list.agents do
			if agent.pane == 102 then
				agent.dialog.live = { step = step, multi = true, picked = { false, false }, other = true, submit = "Next" }
			end
		end
		add("dialog/" .. step .. "/" .. tostring(touch), ctx)
		ctx.ui.ask_keys = { pane = 102, question = "Push tag v2.4.0 to origin?", at = 1 }
		add("dialog-keys/" .. step .. "/" .. tostring(touch), ctx, "answer")
	end
end

for _, touch in { false, true } do
	for _, text in { "", "A draft" } do
		for _, choosing in { false, true } do
			local pane = if choosing then 105 else 101
			local ctx = context({ open = pane, editing = pane, return_touch = touch,
				lane = if choosing then "working" else "needs",
				cursor = { [if choosing then "working" else "needs"] = pane },
				drafts = { [tostring(pane)] = { pane = pane, buf = { text = text, cursor = #text }, state = "draft", at = 0 } },
			})
			if choosing then ctx.ui.choosing = pane end
			add("editor/" .. tostring(touch) .. "/" .. text .. "/" .. tostring(choosing), ctx, "editor")
		end
	end
end

for _, edit in { false, true } do
	local ctx = context({ view = "projects", page = { name = "ledger-app" } })
	if edit then ctx.ui.page.edit = { field = "title", title = { text = "Ledger", cursor = 6 } } end
	add("page/" .. tostring(edit), ctx, if edit then "page-edit" else "page")
end
for _, naming in { false, true } do
	for _, filter in { "", "ledger" } do
		local ctx = context({ sheet = Route.sheet("new") })
		local extra = Route.extra(ctx.ui.sheet)
		extra.step, extra.naming, extra.filter = 1, naming, { text = filter, cursor = #filter }
		add("new/choose/" .. tostring(naming) .. "/" .. filter, ctx, "new")
	end
end
for _, touch in { false, true } do
	for _, text in { "", "Start here" } do
		for _, fresh in { "existing", "project", "temp" } do
			local ctx = context({ sheet = Route.sheet("new"), return_touch = touch })
			local extra = Route.extra(ctx.ui.sheet)
			extra.step = 2
			extra.form = { cwd = "/work/ledger-app", prompt = { text = text, cursor = #text } }
			if fresh ~= "existing" then extra.form.fresh = { kind = fresh, cwd = "/work/new", name = "new", git = true } end
			add("new/prompt/" .. tostring(touch) .. "/" .. fresh .. "/" .. text, ctx, "new")
		end
	end
end

local CAPS = { ["⏎"] = "enter", ["esc"] = "escape", ["⇥"] = "tab", ["⌫"] = "backspace",
	["space"] = " ", ["↑"] = "up", ["↓"] = "down", ["←"] = "left", ["→"] = "right" }
local MODIFIERS = { ["⌃"] = true, ["⌥"] = true, ["⌘"] = true, ["⇧"] = true }
local function token(cap, upper)
	if CAPS[cap] ~= nil then return CAPS[cap] end
	if #cap == 1 then return if upper then string.upper(cap) else cap end
	return nil
end

local function lists(row, wanted)
	-- A letter in a modifier chord does not document the plain letter; an
	-- `(also ...)` key in the label still does.
	local chord = false
	for _, cap in row.keys do if MODIFIERS[cap] then chord = true end end
	if not chord then
		for _, cap in row.keys do
			if token(cap, row.upper) == wanted then return true end
		end
	end
	for also in string.gmatch(row.label, "%(also ([^)]+)%)") do
		-- In "also j/k", the slash separates alternatives; it is not a cap.
		for cap in string.gmatch(also, "[^%s/]+") do
			if token(cap, false) == wanted then return true end
		end
	end
	return false
end

local function matching_scope(state, row)
	if state.sheet ~= nil then
		local scopes = { settings = "settings sheet", keys = "keys sheet", sessions = "session explorer", new = "new agent sheet" }
		return row.scope == (scopes[state.sheet] or "confirm sheets")
	elseif state.page then
		-- Page's source comment explicitly retains n, ? and , from the views.
		return row.scope == "page" or (not state.page_edit and
			((row.scope == "views" and (row.act == "sheet-keys" or row.act == "sheet-settings"))
			or (row.scope == "projects" and row.act == "new-here")))
	elseif Route.holds(state, "focus-panel") then
		return row.scope == "focus"
	elseif state.editing then
		return row.scope == "editor" or row.scope == "focus"
	elseif state.asking then
		-- Dialog keys leave 1, 2, /, , and ? with the view underneath.
		return row.scope == "answer" or row.scope == "views"
			or (row.scope == "cards" and string.sub(row.when or "", 1, 6) == "dialog")
	end
	return row.scope == "views" or row.scope == state.view or row.scope == "cards" or row.scope == "focus"
end

local function documented(state, wanted, rows)
	for _, row in rows or Keys do
		if matching_scope(state, row) and Route.holds(state, row.when)
			and lists(Route.binding(row, state.return_sends ~= false, state.omp_keys), wanted) then
			return true
		end
	end
	return false
end

local keys = {}
local printable = {}
for byte = 32, 126 do
	local char = string.char(byte)
	printable[char] = true
	table.insert(keys, { name = char, text = char, token = char })
end
for byte = string.byte("a"), string.byte("z") do
	local char = string.char(byte)
	-- Both event forms occur in route tests: shifted text and name-only.
	table.insert(keys, { name = char, text = string.upper(char), shift = true, token = string.upper(char) })
	table.insert(keys, { name = char, shift = true, token = string.upper(char) })
end
for _, name in { "enter", "escape", "tab", "backspace", "space", "up", "down", "left", "right" } do
	table.insert(keys, { name = name, text = if name == "space" then " " else nil, token = if name == "space" then " " else name })
end

local edit_keys = table.clone(printable)
for _, name in { "tab", "backspace", "up", "down", "left", "right" } do edit_keys[name] = true end
local reply_edit_keys = table.clone(edit_keys)
reply_edit_keys.enter = true -- A touch editor can still insert a new line while choosing a send mode.

-- Deliberately undocumented text-entry keys, limited to the exact forwarding
-- command. A new shortcut using any of these keys must still appear in KEYS.
local ALLOW = {
	{ surface = "search", act = "search-edit", keys = edit_keys,
		reason = "The search field accepts ordinary typing and caret/editing keys, not roster shortcuts." },
	{ surface = "editor", act = "edit", keys = reply_edit_keys,
		reason = "The reply field accepts ordinary typing, new lines and caret/editing keys; KEYS lists its commands." },
	{ surface = "page-edit", act = "page-key", keys = edit_keys,
		reason = "The logo path field accepts ordinary typing and caret/editing keys." },
	{ surface = "focus", act = "fc-type", keys = edit_keys,
		reason = "The areas panel forwards ordinary typing and backspace to the search field." },
	{ surface = "new", act = "new-backspace", keys = { backspace = true },
		reason = "A nonempty first message deletes text; KEYS advertises Back only while the message is empty." },

	-- Tab in a settings field moves the page, as the pages row (⇥ Next page)
	-- says outside a field; the field's own rows replace that row in the dock.
	{ surface = "settings-model", act = "settings-page", keys = { tab = true }, reason = "the page row's ⇥, kept while a field is open" },
	{ surface = "settings-folder", act = "settings-page", keys = { tab = true }, reason = "the page row's ⇥, kept while a field is open" },
	-- Focus reads `e` by name or text, so a keyboard that sends Shift+e as a
	-- name-only event toggles too; KEYS lists the key once, as `e`.
	{ surface = "focus-rest", act = "focus-toggle-all", keys = { E = true }, reason = "e read without Shift" },
	{ surface = "focus", act = "focus-toggle-all", keys = { E = true }, reason = "e read without Shift" },
	-- With Return set to new lines, a dialog's Return picks the option under
	-- the cursor, as omp's own dialog does; its row names ⌘⏎ for sending.
	{ surface = "answer", act = "dialog-pick", keys = { enter = true }, reason = "omp's own Return-picks when Return does not send" },
}
local function allowed(case, command, wanted)
	for _, entry in ALLOW do
		if entry.surface == case.surface and entry.act == command.act and entry.keys[wanted] then
			entry.used = true
			return true
		end
	end
	return false
end

-- Test the checker independently of Route.rows, whose omissions must not hide
-- a route. In particular, a views comma cannot cover a settings-sheet comma.
local settings = Route.state(context({ sheet = Route.sheet("settings") }))
check("scope check rejects a views-only settings comma", not documented(settings, ",", {
	{ scope = "views", keys = { "," }, label = "Settings", when = "always" },
}))
check("also text documents settings j/k", lists({ keys = { "↑", "↓" }, label = "Choose (also j/k)" }, "j")
	and lists({ keys = { "↑", "↓" }, label = "Choose (also j/k)" }, "k"))
check("also separator does not document slash", not lists({ keys = { "↑", "↓" }, label = "Choose (also j/k)" }, "/"))
check("modifier caps do not document plain letters", not lists({ keys = { "⌃", "j" }, label = "A chord" }, "j"))
check("upper flag documents shifted letters only", lists({ keys = { "s" }, upper = true, label = "Wake" }, "S")
	and not lists({ keys = { "s" }, upper = true, label = "Wake" }, "s"))

local total = 0
for _, case in cases do
	local missing, seen = {}, {}
	local acted = 0
	for _, key in keys do
		local event = table.clone(key)
		event.token = nil
		local command = Route.key(case.state, event)
		if command ~= nil and command.act ~= "none" and command.act ~= "field-key" then
			acted += 1
			total += 1
			local identity = key.token .. ":" .. command.act
			if not seen[identity] then
				seen[identity] = true
				if not documented(case.state, key.token) and not allowed(case, command, key.token) then
					table.insert(missing, string.format("%q -> %s", key.token, command.act))
				end
			end
		end
	end
	check(case.name .. " routes only documented plain keys", acted > 0 and #missing == 0, table.concat(missing, "; "))
end
for _, entry in ALLOW do
	check("allow-list entry still needed: " .. entry.surface .. "/" .. entry.act, entry.used == true, entry.reason)
end
if failures > 0 then error(tostring(failures) .. " keys-route checks failed") end
print(string.format("keys-route checks passed (%d states, %d key events, %d commands)", #cases, #cases * #keys, total))
