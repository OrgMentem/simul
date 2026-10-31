--!nonstrict
-- Run with: luau tests/route.test.luau
local C = require("../lib/contracts")
local Keys = require("../lib/keys")
local Route = require("../lib/route")
local sample = require("./samples/model")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function act_of(command): string
	return if command == nil then "nil" else command.act
end

-- A view context for the sample list: `pane` selected in `lane`.
local function make(over)
	over = over or {}
	local ui = {
		view = over.view or "agents",
		lane = over.lane or "needs",
		cursor = over.cursor or { needs = 101 },
		drafts = over.drafts or {},
		sheet = over.sheet,
		editing = over.editing,
		open = over.open,
		gen = "g1",
		counter = 1,
	}
	return { list = over.list or sample.list, ui = ui, settings = { quick = C.QUICK }, now = sample.now, stale = false }
end

local function draft(pane: number, text: string, state: string?)
	return {
		pane = pane,
		identity = { pane = pane, cwd = "/work", state = "idle", since = 1 },
		buf = { text = text, cursor = #text },
		state = state or "draft",
		at = 0,
	}
end

local function route(ctx, key)
	return Route.key(Route.state(ctx), key)
end

-- Sending: only ⌘⏎ in the editor makes a send command ----------------------------
do
	local ctx = make({ editing = 101, open = 101, drafts = { ["101"] = draft(101, "go ahead") } })
	local state = Route.state(ctx)
	check("⌘⏎ in the editor sends", act_of(Route.key(state, { name = "enter", meta = true })) == "send")

	local others = {
		{ name = "enter" }, { name = "enter", shift = true }, { name = "enter", alt = true }, { name = "enter", ctrl = true },
		{ name = "tab" }, { name = "tab", shift = true }, { name = "escape" }, { name = "space", text = " " },
		{ name = "1", alt = true }, { name = "2", alt = true }, { name = "3", alt = true }, { name = "4", alt = true },
		{ name = "1", alt = true, text = "¡" }, { name = "4", text = "¢" },
		{ name = "a", text = "a" }, { name = "x", text = "X", shift = true }, { name = "left" }, { name = "backspace" },
		{ name = "a", meta = true }, { name = "x", meta = true }, { name = "z", meta = true }, { name = "paste", text = "pasted" },
		{ name = "j", meta = true, alt = true }, { name = "enter", meta = true, alt = true }, { name = "enter", meta = true, ctrl = true },
	}
	local sent = {}
	for _, key in others do
		if act_of(Route.key(state, key)) == "send" then
			table.insert(sent, (key.name or "?") .. (if key.meta then "+meta" else "") .. (if key.alt then "+alt" else ""))
		end
	end
	check("no other key in the editor sends", #sent == 0, table.concat(sent, ", "))
	check("esc leaves the editor", act_of(Route.key(state, { name = "escape" })) == "leave-editor")
	check("⇥ in the editor goes to the editor", act_of(Route.key(state, { name = "tab" })) == "edit")
	check("⌥n in the editor goes to the editor", act_of(Route.key(state, { name = "2", alt = true })) == "edit")
	check("a letter types", act_of(Route.key(state, { name = "x", text = "x" })) == "edit")

	local empty = make({ editing = 101, open = 101, drafts = { ["101"] = draft(101, "   ") } })
	check("⌘⏎ on a blank draft sends nothing", act_of(route(empty, { name = "enter", meta = true })) ~= "send")
	local flying = make({ editing = 101, open = 101, drafts = { ["101"] = draft(101, "hi", "confirming") } })
	check("⌘⏎ while a send is on its way sends nothing", act_of(route(flying, { name = "enter", meta = true })) ~= "send")
	check("an unowned chord in the editor goes back to Tern", route(ctx, { name = "j", meta = true, alt = true }) == nil)
	check("⌘c in the editor goes back to Tern", route(ctx, { name = "c", meta = true }) == nil)
end

-- Outside the editor no key sends -----------------------------------------------------
do
	local ctx = make({ open = 101, drafts = { ["101"] = draft(101, "hi there") } })
	local sent = false
	for _, key in { { name = "enter" }, { name = "enter", meta = true }, { name = "tab" }, { name = "1", alt = true }, { name = "s", text = "s" } } do
		if act_of(route(ctx, key)) == "send" then
			sent = true
		end
	end
	check("only the editor makes a send command", not sent)
end

-- The view keys -----------------------------------------------------------------------
do
	local ctx = make()
	check("j and ↓ step to the next card", act_of(route(ctx, { name = "j", text = "j" })) == "step-card" and act_of(route(ctx, { name = "down" })) == "step-card")
	check("k and ↑ step to the previous card", route(ctx, { name = "k", text = "k" }).n == -1 and route(ctx, { name = "up" }).n == -1)
	check("l and → step to the next lane", route(ctx, { name = "l", text = "l" }).act == "step-lane" and route(ctx, { name = "right" }).n == 1)
	check("h and ← step to the previous lane", route(ctx, { name = "h", text = "h" }).n == -1 and route(ctx, { name = "left" }).n == -1)
	check("⏎ jumps", act_of(route(ctx, { name = "enter" })) == "jump")
	check("1 and 2 switch the view", act_of(route(ctx, { name = "1", text = "1" })) == "view-agents" and act_of(route(ctx, { name = "2", text = "2" })) == "view-projects")
	check(", and ? open the sheets", act_of(route(ctx, { name = ",", text = "," })) == "sheet-settings" and act_of(route(ctx, { name = "/", text = "?", shift = true })) == "sheet-keys")
	check("n opens a new agent", act_of(route(ctx, { name = "n", text = "n" })) == "sheet-new")

	local nothing = make({ cursor = {} })
	check("⏎ with no card selected is not the block's", route(nothing, { name = "enter" }) == nil)
	check("j still moves with no card selected", act_of(route(nothing, { name = "j", text = "j" })) == "step-card")
end

-- ⇥ replies only when the selected agent can take a reply -----------------------------
do
	check("⇥ replies to an idle agent", act_of(route(make({ cursor = { needs = 101 } }), { name = "tab" })) == "reply")
	check("⇥ is not the block's for a waiting agent", route(make({ cursor = { needs = 102 } }), { name = "tab" }) == nil)
	check("⇥ is not the block's for a working agent", route(make({ lane = "working", cursor = { working = 105 } }), { name = "tab" }) == nil)
	check("⇥ is not the block's for a parked agent", route(make({ lane = "fleet", cursor = { fleet = 110 } }), { name = "tab" }) == nil)
	check("⇥ is not the block's for an exited agent", route(make({ lane = "fleet", cursor = { fleet = 111 } }), { name = "tab" }) == nil)
	check("⌥1 sends a quick reply to an idle agent", route(make(), { name = "1", alt = true }).act == "quick" and route(make(), { name = "3", alt = true }).n == 3)
	check("⌥1 on a working agent goes back to Tern", route(make({ lane = "working", cursor = { working = 105 } }), { name = "1", alt = true }) == nil)
	check("⌥1 in the projects view goes back to Tern", route(make({ view = "projects", cursor = { projects = 101 } }), { name = "1", alt = true }) == nil)
	check("⌥5 is not a quick reply", route(make(), { name = "5", alt = true }) == nil)
end

-- x, b, i, X, r, n and esc follow `when` ---------------------------------------------------
do
	local needs = make({ cursor = { needs = 101 }, open = 101 })
	local working = make({ lane = "working", cursor = { working = 105 } })
	local parked = make({ lane = "fleet", cursor = { fleet = 110 } })
	local idle = make({ lane = "idle", cursor = { idle = 109 } })
	local x = { name = "x", text = "x" }
	check("x dismisses a needs-you card", act_of(route(needs, x)) == "dismiss")
	check("x does nothing on a working card", route(working, x) == nil)
	local b = { name = "b", text = "b" }
	check("b brings a parked agent back", act_of(route(parked, b)) == "unpark")
	check("b does nothing on an idle agent", route(idle, b) == nil)
	local i = { name = "i", text = "i" }
	check("i interrupts a working agent", act_of(route(working, i)) == "sheet-interrupt")
	check("i does nothing on an idle agent", route(idle, i) == nil)
	local upper = { name = "x", text = "X", shift = true }
	check("X closes the selected agent", act_of(route(working, upper)) == "sheet-close" and act_of(route(parked, upper)) == "sheet-close")
	check("X with nothing selected is not the block's", route(make({ cursor = {} }), upper) == nil)
	check("a plain x is not X", act_of(route(parked, x)) ~= "sheet-close")
	local r = { name = "r", text = "r" }
	check("r reviews the restart while an agent runs an older omp", act_of(route(needs, r)) == "sheet-restart")
	local current = table.clone(sample.list)
	current.facts = table.clone(sample.list.facts)
	current.facts.outdated = 0
	check("r does nothing when every agent is current", route(make({ list = current }), r) == nil)
	check("esc closes an open card", act_of(route(needs, { name = "escape" })) == "close-card")
	check("esc with no card open is not the block's", route(make({ cursor = { needs = 101 } }), { name = "escape" }) == nil)
	check("n opens a new agent anywhere", act_of(route(parked, { name = "n", text = "n" })) == "sheet-new")
end

-- The projects view has its own keys -------------------------------------------------------
do
	local ctx = make({ view = "projects", cursor = { projects = 101 } })
	check("j and k move in the projects view", act_of(route(ctx, { name = "j", text = "j" })) == "step-card" and act_of(route(ctx, { name = "k", text = "k" })) == "step-card")
	check("⏎ jumps in the projects view", act_of(route(ctx, { name = "enter" })) == "jump")
	check("n opens a new agent in this project", act_of(route(ctx, { name = "n", text = "n" })) == "sheet-new")
	check("the lane keys are not the projects view's", route(ctx, { name = "h", text = "h" }) == nil and route(ctx, { name = "l", text = "l" }) == nil)
	check("the card keys are not the projects view's", route(ctx, { name = "x", text = "x" }) == nil and route(ctx, { name = "tab" }) == nil)
end

-- Unowned chords go back to Tern -------------------------------------------------------------
do
	local ctx = make({ open = 101 })
	local chords = {
		{ name = "j", alt = true, meta = true },
		{ name = "j", ctrl = true, alt = true, meta = true },
		{ name = "m", ctrl = true, alt = true, meta = true },
		{ name = "j", meta = true },
		{ name = "enter", meta = true },
		{ name = "x", ctrl = true },
		{ name = "1", ctrl = true, alt = true, meta = true },
	}
	local taken = {}
	for _, key in chords do
		if route(ctx, key) ~= nil then
			table.insert(taken, key.name)
		end
	end
	check("an unowned ⌘ chord gives nil", #taken == 0, table.concat(taken, ", "))
	local sheet = make({ sheet = Route.sheet("settings") })
	check("an unowned ⌘ chord gives nil under a sheet", route(sheet, { name = "j", alt = true, meta = true }) == nil)
	check("an unowned plain key under a sheet is consumed", act_of(route(sheet, { name = "z", text = "z" })) == "none")
end

-- A sheet takes keys first -----------------------------------------------------------------------
do
	local settings = make({ sheet = Route.sheet("settings"), open = 101 })
	check("j moves the settings rows, not the cards", act_of(route(settings, { name = "j", text = "j" })) == "sheet-move")
	check("x under a sheet dismisses nothing", act_of(route(settings, { name = "x", text = "x" })) == "none")
	check("⏎ changes the row", act_of(route(settings, { name = "enter" })) == "sheet-change")
	check("esc closes the settings sheet", act_of(route(settings, { name = "escape" })) == "sheet-cancel")
	check(", closes the settings sheet", act_of(route(settings, { name = ",", text = "," })) == "sheet-cancel")
	check("⇥ does not reply under a sheet", act_of(route(settings, { name = "tab" })) ~= "reply")

	local editing_quick = Route.sheet("settings")
	editing_quick.field = "quick"
	local quick = make({ sheet = editing_quick })
	check("a quick reply being edited takes typing", act_of(route(quick, { name = "a", text = "a" })) == "field-key")
	check("a quick reply being edited takes ⏎", act_of(route(quick, { name = "enter" })) == "field-key")
	check("esc still leaves a quick reply being edited", act_of(route(quick, { name = "escape" })) == "sheet-cancel")
	check("⇥ goes to the quick reply's other field", act_of(route(quick, { name = "tab" })) == "sheet-field" and route(quick, { name = "tab", shift = true }).n == -1)

	local keys = make({ sheet = Route.sheet("keys") })
	check("esc and ? close the keys sheet", act_of(route(keys, { name = "escape" })) == "sheet-cancel" and act_of(route(keys, { name = "/", text = "?", shift = true })) == "sheet-cancel")

	local new = Route.sheet("new")
	new.field = "prompt"
	local form = make({ sheet = new })
	check("⌘⏎ starts the new agent", act_of(route(form, { name = "enter", meta = true })) == "sheet-confirm")
	check("⇥ moves to the next field", route(form, { name = "tab" }).n == 1 and route(form, { name = "tab", shift = true }).n == -1)
	check("a prompt takes typing", act_of(route(form, { name = "q", text = "q" })) == "field-key")
	new.field = nil
	check("the project rows take j and ⏎", act_of(route(form, { name = "j", text = "j" })) == "sheet-move" and act_of(route(form, { name = "enter" })) == "sheet-change")
end

-- Confirmations start on Cancel; ⇥ ← → switch ---------------------------------------------------
do
	for _, kind in { "close", "interrupt", "restart" } do
		local sheet = Route.sheet(kind, 105)
		sheet.identity = { pane = 105, cwd = "/work/radar-kit", session = 5, state = "working", since = 1 }
		if kind == "restart" then
			Route.extra(sheet).targets = Route.targets(sample.list)
		end
		check(kind .. " starts on Cancel", sheet.cancel == true)
		check(kind .. " on Cancel makes no action", Route.outcome(sheet, sample.list) == nil)
		local ctx = make({ sheet = sheet })
		check(kind .. ": ⏎ on Cancel asks for the chosen button", act_of(route(ctx, { name = "enter" })) == "sheet-confirm")
		check(kind .. ": esc cancels", act_of(route(ctx, { name = "escape" })) == "sheet-cancel")
		local moves = {}
		for _, key in { { name = "tab" }, { name = "right" }, { name = "left" } } do
			table.insert(moves, act_of(route(ctx, key)))
		end
		check(kind .. ": ⇥ ← → switch", table.concat(moves, ",") == "sheet-toggle,sheet-toggle,sheet-toggle")
		Route.toggle(sheet)
		check(kind .. ": a switch leaves Cancel", sheet.cancel == false)
		local outcome = Route.outcome(sheet, sample.list)
		check(kind .. " confirmed makes one action", outcome ~= nil and outcome.act == kind)
		Route.toggle(sheet)
		check(kind .. ": switching back returns to Cancel", sheet.cancel == true and Route.outcome(sheet, sample.list) == nil)
	end
	local close = Route.sheet("close", 105)
	close.identity = { pane = 105, cwd = "/work/radar-kit", session = 5, state = "working", since = 1 }
	close.cancel = false
	local outcome = Route.outcome(close, sample.list)
	check("a confirmed close names the pane and the identity the block saw", outcome ~= nil and outcome.pane == 105 and outcome.identity.state == "working")

	local restart = Route.sheet("restart")
	Route.extra(restart).targets = Route.targets(sample.list)
	restart.cancel = false
	local restarted = Route.outcome(restart, sample.list)
	check("a confirmed restart lists the idle agents on an older omp", restarted ~= nil and #restarted.payload.targets == 1 and restarted.payload.targets[1].pane == 108)

	local empty_restart = Route.sheet("restart")
	Route.extra(empty_restart).targets = Route.targets({ agents = {} })
	empty_restart.cancel = false
	check("a restart with nothing to restart makes no action", Route.outcome(empty_restart, sample.list) == nil)
	local settings = Route.sheet("settings")
	check("a settings sheet never confirms an action", Route.outcome(settings, sample.list) == nil)
	check("a settings sheet has no Cancel to start on", Route.confirmation("settings") == false and Route.confirmation("close") == true)
end

-- The new-agent form ---------------------------------------------------------------------------------
do
	local sheet = Route.sheet("new")
	local extra = Route.extra(sheet)
	extra.form = { path = { text = "/work/ledger-app", cursor = 0 }, prompt = { text = "  ", cursor = 0 } }
	check("a start needs a prompt", Route.outcome(sheet, sample.list) == nil)
	extra.form.prompt.text = " review the inbox "
	local outcome = Route.outcome(sheet, sample.list)
	check("a start carries the directory and the prompt", outcome ~= nil and outcome.act == "start" and outcome.payload.cwd == "/work/ledger-app" and outcome.payload.prompt == "review the inbox")
	extra.form.path.text = ""
	check("a start needs a directory", Route.outcome(sheet, sample.list) == nil)
end

-- The row cursor -------------------------------------------------------------------------------------
do
	local sheet = Route.sheet("settings")
	Route.move(sheet, -1, 9)
	check("the row cursor stops at the first row", sheet.sel == 1)
	Route.move(sheet, 20, 9)
	check("the row cursor stops at the last row", sheet.sel == 9)
	Route.move(sheet, 1, 0)
	check("a sheet with no rows keeps the cursor on 1", sheet.sel == 1)
end

-- The rows the dock and the keys sheet show ---------------------------------------------------------
do
	local function has(rows, act: string): boolean
		for _, row in rows do
			if row.act == act then
				return true
			end
		end
		return false
	end
	local working = Route.rows(Route.state(make({ lane = "working", cursor = { working = 105 } })))
	check("a working card offers interrupt, not dismiss", has(working, "sheet-interrupt") and not has(working, "dismiss"))
	check("the views' keys are always valid", has(working, "view-agents") and has(working, "sheet-keys") and has(working, "sheet-settings"))
	local idle = Route.rows(Route.state(make()))
	check("a needs-you idle card offers reply and dismiss", has(idle, "reply") and has(idle, "dismiss") and not has(idle, "send"))
	local typed = make({ drafts = { ["101"] = draft(101, "hello") } })
	check("send shows while the draft has text", has(Route.rows(Route.state(typed)), "send"))
	check("send does not show for a draft being sent", not has(Route.rows(Route.state(make({ drafts = { ["101"] = draft(101, "hello", "queued") } }))), "send"))
	local editing = Route.rows(Route.state(make({ editing = 101, open = 101, drafts = { ["101"] = draft(101, "hello") } })))
	check("the editor's keys replace the view's while it has the focus", has(editing, "send") and has(editing, "leave-editor") and not has(editing, "dismiss"))
	local sheet_rows = Route.rows(Route.state(make({ sheet = Route.sheet("close", 105) })))
	check("an open confirmation shows only its own keys", has(sheet_rows, "sheet-confirm") and has(sheet_rows, "sheet-cancel") and not has(sheet_rows, "view-agents"))
	local behind = Route.rows(Route.state(make({ sheet = Route.sheet("keys") })), true)
	check("behind a sheet the rows of the view under it count", has(behind, "view-agents") and not has(behind, "sheet-cancel"))
	local global = false
	for _, row in Route.rows(Route.state(make())) do
		if row.scope == "global" then
			global = true
		end
	end
	check("global chords are never in the dock", not global)
	-- A `when` the router does not know would silently never hold: with every
	-- flag set and each sheet open in turn, every row's `when` holds once.
	local unknown = {}
	for _, row in Keys do
		local seen = false
		for _, kind in { "settings", "keys", "restart", "close", "interrupt", "new" } do
			local full = {
				view = "agents", sheet = kind, cancel = true, field = "quick", editing = true, card = true, open = true,
				needs = true, can_send = true, working = true, parked = true, outdated = true, draft = true,
			}
			if Route.holds(full, row.when) then
				seen = true
			end
		end
		if not seen then
			table.insert(unknown, table.concat(row.keys, "+") .. " " .. tostring(row.when))
		end
	end
	check("every `when` of the KEYS table is understood", #unknown == 0, table.concat(unknown, "; "))
end

-- A double tap: a click soon after a tap opened a card jumps to that card ------------------
do
	local tap = { pane = 7, at = 1000 }
	check("a card tap soon after jumps to the opened card, wherever it lands", Route.second_tap(tap, "card", "9", 1200) == 7 and Route.second_tap(tap, "card", "7", 1200) == 7)
	check("a button of the opened card soon after jumps instead of acting", Route.second_tap(tap, "quick", "7:2", 1200) == 7 and Route.second_tap(tap, "dismiss", "7", 1200) == 7 and Route.second_tap(tap, "sheet-close", "7", 1200) == 7)
	check("a button of another card is no second tap", Route.second_tap(tap, "quick", "8:2", 1200) == nil and Route.second_tap(tap, "dismiss", "70", 1200) == nil)
	check("a tab or a bar button is no second tap", Route.second_tap(tap, "lane", "working", 1200) == nil and Route.second_tap(tap, "sheet-settings", nil, 1200) == nil)
	check("a click after the window is a tap of its own", Route.second_tap(tap, "card", "7", 1000 + Route.DOUBLE_MS + 1) == nil and Route.second_tap(tap, "card", "7", 1000 + Route.DOUBLE_MS) == 7)
	check("no opened card, no second tap", Route.second_tap(nil, "card", "7", 1000) == nil)
end

-- An editor takes keys only while it is rendered (S1) --------------------------------------------
do
	local function editing_of(pane: number, lane: string, over)
		local options = over or {}
		return make({
			editing = pane, lane = lane, cursor = { [lane] = pane }, open = options.open or pane, view = options.view,
			drafts = { [tostring(pane)] = draft(pane, "typing") },
		})
	end
	check("an idle agent in the needs lane takes the editor", Route.state(editing_of(101, "needs")).editing == true)
	check("a waiting agent's editor takes no keys", Route.state(editing_of(102, "needs")).editing == false)
	check("a working agent's editor takes no keys", Route.state(editing_of(105, "working")).editing == false)
	-- An idle loop member (idle state, working lane) waits on its partner: its card has no editor.
	check("an idle loop member's editor takes no keys", Route.state(editing_of(107, "working")).editing == false)
	check("a closed card's editor takes no keys", Route.state(editing_of(101, "needs", { open = 103 })).editing == false)
	check("the projects view shows no editor", Route.state(editing_of(101, "needs", { view = "projects" })).editing == false)
	local stale = editing_of(107, "working")
	check("keys of a stale editor go to the view, not into the draft", act_of(route(stale, { name = "j", text = "j" })) == "step-card")
	check("⇥ on an idle loop member starts no edit", route(make({ lane = "working", cursor = { working = 107 } }), { name = "tab" }) == nil)
end

-- A reload never loses typed text (S2) -------------------------------------------------------------
do
	check("a send with neither record nor ack is lost on reload", Route.lost("sending", false, false) == true)
	check("a send in flight keeps its record's answer coming", Route.lost("confirming", true, false) == false)
	check("a send with an ack is not lost", Route.lost("queued", false, true) == false)
	check("a plain draft is never lost", Route.lost("draft", false, false) == false)
	check("a sent draft is never lost", Route.lost("sent", false, false) == false)
end

-- The restart review is frozen when it opens (S4) --------------------------------------------------
do
	local sheet = Route.sheet("restart")
	Route.extra(sheet).targets = Route.targets(sample.list)
	sheet.cancel = false
	local later = table.clone(sample.list)
	later.agents = {}
	for _, agent in sample.list.agents do
		local copy = table.clone(agent)
		if copy.pane == 108 then
			copy.state = "working"
		elseif copy.pane == 109 then
			copy.omp = { version = "0.69.0", latest = "0.70.0", outdated = true }
		end
		table.insert(later.agents, copy)
	end
	local outcome = Route.outcome(sheet, later)
	check("a confirm sends the targets of the opening, not of now", outcome ~= nil and #outcome.payload.targets == 1 and outcome.payload.targets[1].pane == 108)
	check("a target carries the identity the sheet showed", outcome.payload.targets[1].identity.state == "idle" and outcome.payload.targets[1].identity.since ~= nil)
	check("a target carries nothing but its pane and identity", outcome.payload.targets[1].title == nil)
	check("the targets are the idle agents on an older omp", #Route.targets(sample.list) == 1 and Route.targets(sample.list)[1].pane == 108)
	check("a pane (a card's older omp pill) keeps that agent alone, and a pane that cannot restart gives none", #Route.targets(sample.list, 108) == 1 and Route.targets(sample.list, 108)[1].pane == 108 and #Route.targets(sample.list, 105) == 0)
	check("an idle loop member counts as idle for a restart", (function()
		local list = table.clone(sample.list)
		list.agents = { { pane = 107, lane = "working", state = "idle", since = 1, omp = { outdated = true } } }
		return #Route.restartable(list) == 1
	end)())
end

-- A start in flight is asked once (S6) ------------------------------------------------------------------
do
	local sheet = Route.sheet("new")
	local extra = Route.extra(sheet)
	extra.form = { path = { text = "/work/ledger-app", cursor = 0 }, prompt = { text = "review", cursor = 0 } }
	check("a ready form asks for a start", Route.outcome(sheet, sample.list) ~= nil)
	extra.pending = "5.g.1"
	check("a start in flight makes no second action", Route.outcome(sheet, sample.list) == nil)
	extra.pending, extra.error = nil, "no such directory"
	check("after a failed start both fields still make a start", Route.outcome(sheet, sample.list) ~= nil)
end

if failures > 0 then
	error(string.format("%d route check(s) failed", failures))
end
print("all checks passed")
