--!nonstrict
-- Run with: bash tests/reload_state.test.sh
local H = require("./focus_runtime")
local Reply = require("../../lib/reply")
local TextEdit = require("../../lib/textedit")
local Kit = require("../../lib/kit_state")
local Arena = require("../../lib/kit_arena")
local Write = require("../../lib/kit_write")
local Sheets = require("../../lib/v_sheets")
local Update = require("../../lib/update")
local C = require("../../lib/contracts")
local sample = require("../samples/model")
local T = require("./check")

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for key, child in value do out[key] = copy(child) end
	return out
end

return { run = function(R)
	local now = os.time()
	local list = copy(sample.list)
	list.at = now
	local function pane(id)
		local cx = table.clone(H.cx)
		cx.pane = id
		local roster, saved
		cx.save = function() saved = copy(H.block.save(roster)) end
		return function()
			roster = H.block.init(cx, {}, saved)
			R.adopt(roster, copy(list), now)
			return roster
		end
	end
	local open_roster, open_other = pane(900), pane(901)
	local roster, other = open_roster(), open_other()
	local ui = roster.ui
	ui.view, ui.lane, ui.open, ui.open_in_projects, ui.cursor.projects = "projects", "idle", 101, true, 101
	R.perform(roster, "sheet-settings", nil)
	local reply = Reply.draft(ui, list.agents[2], now)
	local second = Reply.draft(ui, list.agents[3], now)
	Reply.replace(reply, "Keep both readers for a week.")
	Reply.replace(second, "Try the narrow layout first.")
	other.ui.sheet = { kind = "new", sel = 1, step = 2, filter = { text = "", cursor = 0 },
		form = { cwd = "/work/ledger-app", prompt = { text = "Check the migration plan.", cursor = 25 } } }

	-- Reload as soon as the installer starts, before the input hook can save.
	Update.act = function(_, act)
		assert(act == "update-run")
		local old_row
		for i, field in Sheets.SETTINGS do
			if field.name == "update_check" then old_row = i; break end
		end
		table.insert(Sheets.SETTINGS, 1, table.remove(Sheets.SETTINGS, assert(old_row)))
		roster, other = open_roster(), open_other()
		return true
	end
	R.perform(roster, "update-run", nil)
	ui = roster.ui
	T.check("the Projects view, lane and open card survive an update", ui.view == "projects" and ui.lane == "idle" and ui.open == 101 and ui.open_in_projects)
	T.check("Settings reopens on the moved Updates row", ui.sheet ~= nil and ui.sheet.kind == "settings"
		and Sheets.page(ui.sheet) == Sheets.ALERTS and Sheets.SETTINGS[ui.sheet.sel].name == "update_check")
	T.check("each agent keeps its unsent draft", ui.drafts["101"].buf.text == "Keep both readers for a week."
		and ui.drafts["104"].buf.text == "Try the narrow layout first.")
	T.check("another roster keeps its unsent new-agent prompt", other.ui.sheet.kind == "new"
		and other.ui.sheet.form.prompt.text == "Check the migration plan.")

	-- A receipt can arrive on the timer, with no input hook to save it.
	local record = assert(Reply.action(ui, ui.drafts["101"], roster.pane, now))
	table.insert(roster.outbox, record)
	R.absorb(roster, record.id, { status = "sent", gen = record.gen, at = now })
	roster = open_roster()
	T.check("an acknowledged reply does not come back", roster.ui.drafts["101"] == nil
		and roster.ui.drafts["104"].buf.text == "Try the narrow layout first.")
	H.block.event(roster, { ev = "action", act = "clear", value = "104" }, roster.cx)
	roster.cx.save() -- Tern saves by itself after each event.
	T.check("a cleared reply does not come back", open_roster().ui.drafts["104"] == nil)

	local start = { act = "start", id = "start", gen = other.ui.gen, at = now }
	other.ui.sheet.pending = start.id
	table.insert(other.outbox, start)
	R.absorb(other, start.id, { status = "done", gen = start.gen, at = now })
	T.check("a prompt that started an agent does not come back", open_other().ui.sheet == nil)

	-- The Apply callback can arrive after Projects replaces Kit.
	roster = open_roster()
	roster.ui.view, roster.ui.arena_kit = "projects", true
	local kit = Kit.init(roster.ui, H.api, nil, { render = function() end,
		save = function() roster.cx:save(); return true end })
	local complete
	kit.active, kit.recover_id, kit.recover_op = true, "applied-off-page", "apply"
	kit.write_cli = function(_, _, _, done) complete = done end
	kit.write_scan = function() end
	assert(Write.restore(kit))
	Arena.leave(roster.ui, false)
	complete({ phase = "done", id = "applied-off-page", op = "move" })
	roster = open_roster()
	local hidden, record = roster.ui.arena_kit, roster.restored_kit_view
	T.check("reload in Projects keeps the Undo from a write that finished off-page",
		not hidden and record and record.undo and record.undo.id == "applied-off-page" and not record.recover_id)

	-- That block takes the old one's place only when nothing waits there that
	-- its saved state does not carry.
	do
		local cx = table.clone(H.cx)
		cx.pane = 940
		local old = H.block.init(cx, {}, nil)
		R.adopt(old, copy(list), now)
		local function renews()
			old.outbox = {}
			R.perform(old, "omp-screen", "models:/work")
			for _, record in old.outbox do
				if record.act == "omp-screen" then return record.payload.renew end
			end
			return nil
		end
		local draft = Reply.draft(old.ui, list.agents[2], now)
		T.check("an idle block can be replaced", renews() == true)
		old.ui.after_dialog = { ["101"] = { act = "cmd", value = "101:compact", label = "Compact context", at = now } }
		T.check("not with a command picked for after an answer", renews() == false)
		old.ui.after_dialog = nil
		draft.resend = { before = { buf = { text = "" } } }
		T.check("nor with an unstarted edit", renews() == false)
		draft.resend = nil
		require("../../lib/form_drafts").put(old.ui, "settings:model", "half typed")
		T.check("nor with a setting that was not saved", renews() == false)
	end

	-- A new block in place of an old one of this host (lib/omp_card.luau `renew`).
	Reply.replace(Reply.draft(roster.ui, list.agents[2], now), "Not sent yet.")
	roster.ui.page = { name = "ledger-app" }
	local function block(id, args, saved)
		local cx = table.clone(H.cx)
		cx.pane = id
		return H.block.init(cx, args, saved)
	end
	local fresh = block(950, { "take", "900" })
	T.check("a new roster takes the old one's reply, view and project page",
		Reply.draft(fresh.ui, list.agents[2], now).buf.text == "Not sent yet." and fresh.ui.view == roster.ui.view and fresh.ui.page.name == "ledger-app")
	Reply.replace(Reply.draft(fresh.ui, list.agents[2], now), "Later.")
	local again = block(950, { "take", "900" }, copy(H.block.save(fresh)))
	T.check("its own saved state wins on the next reload", Reply.draft(again.ui, list.agents[2], now).buf.text == "Later.")
	T.check("an old roster that is gone gives a plain new one", block(951, { "take", "77777" }).ui.page == nil)

	-- Tern drops a block's saved state with its pane, so the layer choices also
	-- outlive the block (lib/layer_choices.luau). kv holds a copy, as Tern's does,
	-- and Tern saves a block right after its init and each event.
	local refused = {} -- kv keys whose write fails, as with a full disk
	H.tern.kv.set = function(key, value)
		if refused[key] then error("no space left on device") end
		H.values[key] = copy(value)
	end
	local function mount(id, saved)
		local live = block(id, {}, saved)
		H.block.save(live)
		return live
	end
	local function press(live, act, value)
		H.block.event(live, { ev = "action", act = act, value = value }, live.cx)
		return copy(H.block.save(live))
	end
	local function view(ui, id) return (ui.layer_views or {})[id] or {} end
	H.values[C.LAYER_CHOICES_KEY] = nil
	local first, kept = mount(960), nil
	press(first, "view-projects")
	-- A new pane after each choice, so one that did not go out shows at once.
	for i, case in {
		{ "a layer you turned on", "layer", "git", function(ui) return ui.layers.git == true end },
		{ "a layer you turned off", "layer", "agents", function(ui) return (ui.layers_off or {}).agents == true end },
		{ "the layers' order", "layer-view", "git:order:git,agents", function(ui) return table.concat(ui.layer_order or {}, ",") == "git,agents" end },
		{ "a card's shape", "layer-view", "git:shape:bars", function(ui) return view(ui, "git").shape == "bars" end },
		{ "a second choice in the same sheet", "layer-view", "git:shape:table", function(ui) return view(ui, "git").shape == "table" end },
		{ "a layer's option", "layer-view", "usage:opt:window=30d", function(ui) return (view(ui, "usage").opts or {}).window == "30d" end },
		{ "a layer card's sort", "vm-lines", "git:pick:project", function(ui) return ((ui.vm_lines or {}).git or {}).key == "project" end },
		{ "the projects' sort", "layers", "sort:name", function(ui) return ui.vm_sort == "name" end },
		{ "the grouping", "pivot", "layer", function(ui) return ui.pivot == "layer" end },
	} do
		kept = press(first, case[2], case[3])
		T.check("a new Simul has " .. case[1], case[4](mount(960 + i).ui))
	end
	-- As the sheet's box sets it. Without `layer_schema` a new pane takes the
	-- row for an old one and adds the last session's line.
	require("../../lib/layer_views").set(first.ui, "agents", "row", "needs")
	kept = copy(H.block.save(first))
	T.check("a new Simul has just the lines you left in Agents' row", table.concat(view(mount(969).ui, "agents").row or {}, ",") == "needs")

	-- Side by side, each keeps its own; the last change counts, not the last reload.
	local second = mount(970)
	press(second, "layer", "git")
	T.check("an open Simul keeps its own layers", first.ui.layers.git == true)
	mount(960, kept)
	T.check("a reload does not bring older layer choices into a new Simul", mount(971).ui.layers.git == nil)

	-- Choices saved with a block before Simul shared them.
	H.values[C.LAYER_CHOICES_KEY] = nil
	mount(972)
	mount(960, kept)
	T.check("choices from before an update reach a new Simul, past an empty pane", mount(973).ui.layers.git == true)

	-- A write that fails goes again later, but never over a newer choice. The
	-- stamp goes first (lib/kv.luau), so the disk can fill before or after it.
	local Kv = require("../../lib/kv")
	local KEY = C.LAYER_CHOICES_KEY
	local STAMP = Kv.stamp_key(KEY)
	for i, key in { KEY, STAMP } do
		local where = if i == 1 then " (value refused)" else " (stamp refused)"
		local id = 980 + i * 10
		local function on(live, name) return live.ui.layers[name] == true end
		local function start()
			refused[key] = nil
			H.values[KEY], H.values[STAMP] = nil, nil
			return mount(id), mount(id + 1)
		end

		local one, two = start()
		refused[key] = true
		press(one, "layer", "git")
		H.block.save(two)
		T.check("a refused write leaves kv as it was" .. where, H.values[KEY] == nil)
		refused[key] = nil
		H.block.save(two)
		T.check("a refused choice goes out with the next save of any pane" .. where, on(mount(id + 2), "git"))

		one, two = start()
		refused[key] = true
		press(one, "layer", "git")
		refused[key] = nil
		press(two, "layer", "health")
		H.block.save(one)
		local fresh = mount(id + 2)
		T.check("a refused choice does not replace a newer one" .. where, on(fresh, "health") and not on(fresh, "git"))

		one, two = start()
		refused[key] = true
		press(one, "layer", "git")
		press(two, "layer", "health")
		refused[key] = nil
		H.block.save(one)
		fresh = mount(id + 2)
		T.check("of two refused choices the newer one goes out" .. where, on(fresh, "health") and not on(fresh, "git"))

		-- Tern's app can run its own copy of the blocks beside the daemon's.
		one = start()
		refused[key] = true
		press(one, "layer", "git")
		refused[key] = nil
		H.values[STAMP] = { w = "another copy", n = 1 }
		H.values[KEY] = { layers = { "health" }, layers_off = {}, layer_schema = 2 }
		H.block.save(one)
		fresh = mount(id + 2)
		T.check("a refused choice does not replace one of another copy of Simul" .. where, on(fresh, "health") and not on(fresh, "git"))
		press(one, "layer", "usage")
		T.check("and the pane's next choice goes out" .. where, on(mount(id + 2), "usage"))

		-- Another process put back an old kv.json, and Kv.check repairs it.
		one = start()
		press(one, "layer", "git")
		H.values[KEY], H.values[STAMP] = nil, nil
		refused[key] = true
		press(one, "layer", "health")
		refused[key] = nil
		Kv.check(H.tern)
		H.block.save(one)
		T.check("a repair of an older write does not drop a refused choice" .. where, on(mount(id + 2), "health"))

		-- The same, with a save before the repair.
		one = start()
		press(one, "layer", "git")
		refused[key] = true
		press(one, "layer", "health")
		refused[key] = nil
		H.values[KEY], H.values[STAMP] = nil, nil
		H.block.save(one)
		Kv.check(H.tern)
		T.check("an old kv.json put back does not drop a refused choice" .. where, on(mount(id + 2), "health"))

		-- Another copy's older choices are in kv before the write fails.
		one = start()
		H.values[STAMP] = { w = "another copy", n = 1 }
		H.values[KEY] = { layers = { "health" }, layers_off = {}, layer_schema = 2 }
		refused[key] = true
		press(one, "layer", "git")
		refused[key] = nil
		H.block.save(one)
		T.check("a refused choice replaces an older one of another copy" .. where, on(mount(id + 2), "git"))

		-- The first write after an update fails, then another pane's goes through.
		_, two = start()
		refused[key] = true
		one = mount(id, kept)
		refused[key] = nil
		press(two, "layer", "health")
		press(one, "layer", "usage")
		T.check("a choice right after a refused first write goes out" .. where, on(mount(id + 2), "usage"))

		-- A choice still to write is newer than what a reloaded pane opened with.
		one = start()
		refused[key] = true
		press(one, "layer", "health")
		mount(id + 1, kept)
		refused[key] = nil
		H.block.save(one)
		fresh = mount(id + 2)
		T.check("a reload does not replace a refused choice" .. where, on(fresh, "health") and not on(fresh, "git"))
	end

	-- An unreadable kv, which refuses writes too, holds back the write and not
	-- the choice; what a pane opened with still does not replace a record.
	local get = H.tern.kv.get
	local function unreadable(on)
		refused[KEY], refused[STAMP] = on, on
		H.tern.kv.get = if on then function(key)
			if key == KEY or key == STAMP then error("input/output error") end
			return get(key)
		end else get
	end
	H.values[KEY] = { layers = { "health" }, layers_off = {}, layer_schema = 2 }
	H.values[STAMP] = { w = "another copy", n = 1 }
	unreadable(true)
	local one = mount(1010, kept)
	unreadable(false)
	H.block.save(one)
	T.check("a reload while kv could not be read does not replace a newer choice", mount(1011).ui.layers.git == nil)
	unreadable(true)
	press(one, "layer", "usage")
	unreadable(false)
	H.block.save(one)
	T.check("a choice made while kv could not be read goes out later", mount(1012).ui.layers.usage == true)

	-- A take-back on its way survives the reload: its answer returns the text.
	local open = pane(902)
	local queued = open()
	local d = Reply.draft(queued.ui, list.agents[2], now)
	d.flights = { { id = "900.g.1", text = "Also run the linter.", mode = "steer", state = "queued", at = now } }
	table.insert(queued.outbox, { id = "902.g.2", gen = queued.ui.gen, act = "recall", pane = d.pane, at = now,
		identity = d.identity, payload = { draft = "900.g.1", text = "Also run the linter." } })
	queued.cx.save()
	H.values[C.out_key(902)] = { schema = C.SCHEMA, block = 902, gen = queued.ui.gen, records = copy(queued.outbox) }
	queued = open()
	R.absorb(queued, "902.g.2", { status = "done", gen = queued.ui.gen, at = now })
	local back = queued.ui.drafts[tostring(d.pane)]
	T.check("a take-back answered after a reload returns the message", back.flights == nil and back.buf.text == "Also run the linter.")
	back = open().ui.drafts[tostring(d.pane)]
	T.check("a second reload keeps the message in the field, not the queue", back.flights == nil and back.buf.text == "Also run the linter.")

	-- A close can also finish on a timer with no event to save the result.
	do
		local reopen = pane(906)
		local closing = reopen()
		local draft = Reply.draft(closing.ui, list.agents[2], now)
		Reply.replace(draft, "Discard on close.")
		local id = "906.g.1"
		table.insert(closing.outbox, { id = id, gen = closing.ui.gen, act = "close", pane = draft.pane, at = now })
		closing.closing[id] = { pane = draft.pane, asked = true }
		closing.cx.save()
		R.absorb(closing, id, { status = "done", gen = "w", at = now })
		T.check("a reload after a confirmed close does not restore the discarded draft",
			Reply.draft(reopen().ui, list.agents[2], now).buf.text == "")
	end

	-- One nobody answers is given up: the pencil works again.
	local lost = pane(903)
	local stuck = lost()
	local held = Reply.draft(stuck.ui, list.agents[3], now)
	held.flights = { { id = "900.h.1", text = "Also run the linter.", mode = "steer", state = "queued", at = now } }
	H.values[C.ack_key(903)] = { schema = C.SCHEMA, gen = "w", rev = 1, at = now, acks = { ["900.h.1"] = { status = "queued", gen = "w", at = now } } }
	H.values[C.out_key(903)] = { schema = C.SCHEMA, block = 903, gen = "old", records = {
		{ id = "903.h.2", gen = "old", act = "recall", pane = held.pane, at = now - 60, identity = held.identity,
			payload = { draft = "900.h.1", text = "Also run the linter." } } } }
	R.adopt_outbox(stuck)
	local function asked()
		for _, r in stuck.outbox do if r.id == "903.h.2" then return true end end
		return false
	end
	local adopted = held.recalling == "900.h.1" and asked()
	R.look(stuck)
	T.check("a take-back nobody answers is given up", adopted and held.recalling == nil and not asked(), tostring(held.recalling))

	-- A queued send to another window's agent keeps its record over a reload,
	-- so the window's later word still arrives.
	local away = copy(list)
	local worker
	for _, agent in away.agents do
		if agent.state == "working" then worker = agent break end
	end
	worker.window = "W2"
	local cx = table.clone(H.cx)
	cx.pane = 904
	local kept, sent
	cx.save = function() kept = copy(H.block.save(sent)) end
	sent = H.block.init(cx, {}, nil)
	R.adopt(sent, copy(away), now)
	local target = worker.pane
	TextEdit.set(Reply.draft(sent.ui, worker, now).buf, "Also check the docs.")
	R.send(sent, target, nil, "steer")
	local record = sent.outbox[#sent.outbox]
	local key = C.window_ack_key(904, "W2")
	local queued_ack = { status = "queued", gen = "w", at = now, dispatch = { draft = record.id, state = "queued" } }
	H.values[key] = { schema = C.SCHEMA, window = "w", gen = "w", acks = { [record.id] = queued_ack } }
	R.absorb(sent, record.id, queued_ack)
	local queued_row = sent.ui.drafts[tostring(target)].flights
	cx.save()
	sent = H.block.init(cx, {}, kept)
	R.adopt(sent, copy(away), now)
	H.values[key].acks[record.id] = { status = "sent", gen = "w", at = now + 1, dispatch = { draft = record.id, state = "sent" } }
	R.acks(sent, now + 1)
	local after = sent.ui.drafts[tostring(target)]
	T.check("a send queued in another window settles after a reload", queued_row ~= nil and after.flights == nil, after.flights ~= nil and after.flights[1].state or "")

	-- The saved field still says sending. Only the home receipt remains
	-- when the block comes back, and omp already holds the steer.
	do
		local context = table.clone(H.cx)
		context.pane = 908
		local live = R.init(context, nil)
		R.adopt(live, copy(list), now)
		local agent = copy(worker)
		agent.window = nil
		local draft = Reply.draft(live.ui, agent, now)
		Reply.replace(draft, "Check the notes.")
		local first = assert(Reply.action(live.ui, draft, live.pane, now, nil, nil, "steer"))
		local home, out = C.ack_key(live.pane), C.out_key(live.pane)
		H.values[out] = nil
		H.values[home] = { schema = C.SCHEMA, gen = "w", acks = {
			[first.id] = { status = "queued", gen = "w", at = now, dispatch = { draft = first.id, state = "queued" } },
		} }
		live = R.init(context, copy(H.block.save(live)))
		R.adopt_outbox(live)
		R.adopt(live, copy(list), now)
		R.acks(live, now)
		draft = live.ui.drafts[tostring(agent.pane)]
		local row = draft.flights and draft.flights[1]
		T.check("a queued receipt alone frees the restored field and pins the steer",
			row and row.id == first.id and row.state == "queued" and row.text == "Check the notes." and draft.buf.text == "")
		Reply.insert(draft, "Check the examples too.")
		R.send(live, agent.pane, nil, "steer")
		local next_send = live.outbox[#live.outbox]
		T.check("the restored field accepts a second reply without replaying the first",
			next_send and next_send.act == "send" and next_send.id ~= first.id and next_send.payload.text == "Check the examples too."
				and draft.flights[1] == row)
		H.values[home], H.values[out] = nil, nil
	end

	-- A remote key can keep its last progress after the window closes.
	do
		local context = table.clone(H.cx)
		context.pane = 907
		local home, remote = C.ack_key(context.pane), C.window_ack_key(context.pane, "W2")
		local beat = C.win_key("W2")
		local function sending(state, text)
			H.values[home], H.values[remote], H.values[beat] = nil, nil, nil
			local live = R.init(context, nil)
			R.adopt(live, copy(away), now)
			local draft = Reply.draft(live.ui, worker, now)
			Reply.replace(draft, text)
			local record = assert(Reply.action(live.ui, draft, live.pane, now, nil, nil, if state == "queued" then "steer" else nil))
			record.window = "W2"
			live.outbox = { record }
			R.flush(live)
			local dispatch = { draft = record.id, state = state, deadline = now + C.TIME.receipt_timeout_s }
			local progress = { status = state, at = now, gen = "w", dispatch = dispatch }
			H.values[remote] = { schema = C.SCHEMA, gen = "w", window = "W2", acks = { [record.id] = progress } }
			return live, draft, record, progress
		end
		local stale = now + C.TIME.remote_making_s + 1
		local live, draft, action, progress = sending("queued", "Check the last change.")
		progress.dispatch.receipt = now
		H.values[beat] = { schema = C.SCHEMA, gen = "w", window = "W2", at = stale }
		R.acks(live, stale)
		local row = draft.flights[1]
		T.check("a live window can hold a steer past the receipt deadline", row.state == "queued" and #live.outbox == 1)
		local wake = stale + C.TIME.summary_stale_s + 1
		R.acks(live, wake)
		T.check("one stale beat after sleep does not retire a held receipt", #live.outbox == 1 and row.state == "queued")
		local gone = wake + C.TIME.heartbeat_s
		R.acks(live, gone)
		T.check("a stopped window releases the slot and keeps the uncertain steer",
			#live.outbox == 0 and #H.values[C.out_key(live.pane)].records == 0
				and row.state == "unconfirmed" and row.text == "Check the last change.")
		R.acks(live, gone + 1)
		table.insert(live.outbox, { id = "907.g.next", gen = live.ui.gen, act = "read", pane = target, window = "W2", at = gone })
		R.acks(live, gone + 2)
		T.check("reading that window again cannot put the steer back in flight", row.state == "unconfirmed")
		H.values[remote].acks[action.id] = { status = "sent", gen = "w", at = gone + 3, dispatch = { draft = action.id, state = "sent" } }
		R.acks(live, gone + 3)
		T.check("the window's late receipt still settles the uncertain steer", draft.flights == nil and draft.last_sent == row.text)

		live, draft, action = sending("sending", "Review it.")
		R.acks(live, stale)
		T.check("an abandoned dispatch does not hold the field", #live.outbox == 0 and draft.state == "unconfirmed" and draft.buf.text == "Review it.")
		Reply.replace(draft, "")
		Reply.replace(draft, "Review it.")
		H.values[home] = { schema = C.SCHEMA, gen = "w", acks = {
			[action.id] = { status = "sent", gen = "w", at = stale + 1, dispatch = { draft = action.id, state = "sent" } },
		} }
		R.acks(live, stale + 1)
		T.check("a late answer after a move leaves a new draft of the same words", draft.state == "draft" and draft.buf.text == "Review it.")

		live, draft, action, progress = sending("confirming", "/compact")
		progress.dispatch.command = { name = "compact", text = "/compact", at = now }
		progress.dispatch.deadline = stale + 60
		R.acks(live, stale)
		T.check("an accepted command has its own wait", #live.outbox == 1 and draft.state == "confirming")
		Reply.insert(draft, "Next question.")
		progress.at = stale + 30
		R.acks(live, stale + 100)
		T.check("command progress renews the wait", #live.outbox == 1)
		R.acks(live, progress.at + C.TIME.remote_making_s + 1)
		T.check("a stalled command leaves newer typing and keeps the uncertain command above it",
			#live.outbox == 0 and draft.buf.text == "Next question." and draft.flights[1].text == "/compact"
				and draft.flights[1].state == "unconfirmed")

		live, draft, action = sending("sending", "Read this first.")
		local get = H.tern.kv.get
		H.tern.kv.get = function(k)
			if k == remote then error("input/output error") end
			return get(k)
		end
		R.acks(live, stale)
		H.tern.kv.get = get
		T.check("an unreadable key does not end a send", #live.outbox == 1 and draft.state == "sending")
		H.values[home] = { schema = C.SCHEMA, gen = "w", acks = {
			[action.id] = { status = "sent", gen = "w", at = now, dispatch = { draft = action.id, state = "sent" } },
		} }
		R.acks(live, stale + 1)
		T.check("a final answer after a move wins over old progress in the other key",
			#live.outbox == 0 and draft.state == "sent" and draft.buf.text == "")
		H.values[home], H.values[remote], H.values[beat] = nil, nil, nil
	end

	-- Cancel can finish on either side of a move into the agent's window.
	do
		local context = table.clone(H.cx)
		context.pane = 905
		local home, remote = C.ack_key(context.pane), C.window_ack_key(context.pane, "W2")
		H.values[home] = { schema = C.SCHEMA, acks = { ["905.g.2"] = { status = "done", gen = "g", at = now } } }
		H.values[remote] = { schema = C.SCHEMA, acks = { ["905.g.1"] = { status = "done", gen = "g", at = now } } }
		local restored, saved
		context.save = function() saved = copy(H.block.save(restored)) end
		restored = R.init(context, { forms = {
			{ pane = 101, words = "Before the move", cancel_window = "W2", cancel_id = "905.g.1" },
			{ pane = 102, words = "After the move", cancel_window = "W2", cancel_id = "905.g.2" },
			{ pane = 103, words = "Keep this edit", cancel_window = "W2", cancel_id = "905.g.3" },
		} })
		R.adopt_outbox(restored)
		H.values[home], H.values[remote] = nil, nil
		T.check("reload after a move discards only edits whose Cancel finished in either window",
			saved ~= nil and #saved.forms == 1 and saved.forms[1].words == "Keep this edit" and saved.forms[1].cancel_id == nil)
	end

	-- A refused old stop leaves the newer "interrupt and send" waiting.
	local busy
	for _, agent in list.agents do
		if agent.state == "working" then busy = agent break end
	end
	cx = table.clone(H.cx)
	cx.pane = 910
	cx.save = function() end
	local stopper = H.block.init(cx, {}, nil)
	R.adopt(stopper, copy(list), now)
	table.clear(stopper.outbox)
	R.perform(stopper, "interrupt", tostring(busy.pane))
	TextEdit.set(Reply.draft(stopper.ui, busy, now).buf, "Do this instead.")
	R.send(stopper, busy.pane, nil, "interrupt")
	local stops = {}
	for _, r in stopper.outbox do
		if r.act == "interrupt" then table.insert(stops, r.id) end
	end
	R.absorb(stopper, stops[1], { status = "refused", gen = "w", at = now, detail = "it waited too long" })
	R.absorb(stopper, stops[2], { status = "done", gen = "w", at = now })
	for _, agent in stopper.list.agents do
		if agent.pane == busy.pane then agent.state, agent.lane, agent.since = "idle", "needs", now end
	end
	R.stopped(stopper)
	H.clock += 1000
	R.stopped(stopper)
	local sends = 0
	for _, r in stopper.outbox do
		if r.act == "send" then sends += 1 end
	end
	T.check("a refused old stop leaves the newer interrupt and send", #stops == 2 and sends == 1, tostring(sends))

	-- A reload does not shorten the other window's admission period. After
	-- it, a lost receipt means unconfirmed, never `not sent`.
	for i, case in { { "W2", 25 }, { "W2", 60 }, { nil, 25 }, { nil, 60 } } do
		local window, wait = case[1], case[2]
		local where = copy(list)
		local agent
		for _, a in where.agents do
			if a.pane == busy.pane then agent = a break end
		end
		agent.window = window
		cx = table.clone(H.cx)
		cx.pane = 910 + i
		local saved_row, gone
		cx.save = function() saved_row = copy(H.block.save(gone)) end
		gone = H.block.init(cx, {}, nil)
		R.adopt(gone, copy(where), now)
		TextEdit.set(Reply.draft(gone.ui, agent, now).buf, "Also check the docs.")
		R.send(gone, agent.pane, nil, "steer")
		local sent_record = gone.outbox[#gone.outbox]
		R.absorb(gone, sent_record.id, { status = "queued", gen = "w", at = now, dispatch = { draft = sent_record.id, state = "queued" } })
		cx.save()
		H.values[if window ~= nil then C.window_ack_key(cx.pane, window) else C.ack_key(cx.pane)] = nil
		gone = H.block.init(cx, {}, saved_row)
		R.adopt(gone, copy(where), now)
		R.acks(gone, now + wait)
		local row = gone.ui.drafts[tostring(agent.pane)].flights[1]
		local said = gone.ui.notice and gone.ui.notice.text or ""
		if window ~= nil and wait <= C.TIME.list_stale_s then
			T.check("a remote send stays queued during admission after reload", row.state == "queued" and #gone.outbox == 1)
			R.acks(gone, now + C.TIME.list_stale_s + 1)
			said = gone.ui.notice and gone.ui.notice.text or ""
		end
		T.check("a queued send with no ack left is unconfirmed (" .. (window or "home") .. ", first look at " .. wait .. " s)",
			row.state == "unconfirmed" and not string.find(said, "ot sent", 1, true), row.state .. " / " .. tostring(row.detail) .. " / " .. said)
	end

	-- A restart or a folder move gives an agent a new pane (`moves_v1`): its
	-- saved draft follows it, and text typed in the new card stays.
	local Moves = require("../../lib/moves")
	for i, typed in { "", "Newer words." } do
		H.values[Moves.KEY] = nil
		cx = table.clone(H.cx)
		cx.pane = 930 + i
		local saved_row, block
		cx.save = function() saved_row = copy(H.block.save(block)) end
		block = H.block.init(cx, {}, nil)
		R.adopt(block, copy(list), now)
		Reply.replace(Reply.draft(block.ui, list.agents[2], now), "Older words.")
		local moved = copy(list)
		for _, a in moved.agents do
			if a.pane == 101 then a.pane = 7777 end
		end
		if typed ~= "" then
			R.adopt(block, copy(moved), now)
			Reply.replace(Reply.draft(block.ui, moved.agents[2], now), typed)
		end
		H.values[Moves.KEY] = Moves.record(nil, 101, 7777, os.time(), nil)
		R.adopt(block, copy(moved), os.time())
		local draft = block.ui.drafts["7777"]
		local want = if typed == "" then "Older words." else "Older words.\n" .. typed
		T.check("a draft follows its agent's new pane (" .. i .. ")", draft ~= nil and draft.buf.text == want
			and draft.pane == 7777 and block.ui.drafts["101"] == nil, draft and draft.buf.text)
		local kept = saved_row ~= nil and saved_row.drafts[1] or nil
		T.check("the saved draft is under the new pane (" .. i .. ")", kept ~= nil and kept.pane == 7777 and kept.text == want)
	end
	-- A password typed for a form's field does not move with the reply.
	for i, typed in { "", "Newer words." } do
		H.values[Moves.KEY] = nil
		cx = table.clone(H.cx)
		cx.pane = 940 + i
		local block = H.block.init(cx, {}, nil)
		R.adopt(block, copy(list), now)
		local held = Reply.blank(list.agents[2], now)
		Reply.replace(held, "hunter2")
		held.secret, held.asked_by = true, { question = "Which key?" }
		block.ui.fields["101 key"] = held
		local moved = copy(list)
		for _, a in moved.agents do
			if a.pane == 101 then a.pane = 7777 end
		end
		if typed ~= "" then
			R.adopt(block, copy(moved), now)
			Reply.replace(Reply.draft(block.ui, moved.agents[2], now), typed)
		end
		H.values[Moves.KEY] = Moves.record(nil, 101, 7777, os.time(), nil)
		R.adopt(block, copy(moved), os.time())
		local draft = block.ui.drafts["7777"]
		local text = if draft ~= nil then draft.buf.text else ""
		T.check("a password does not move into a reply (" .. i .. ")", text == typed and block.ui.drafts["101"] == nil
			and (draft == nil or draft.flights == nil), text)
	end
	-- Text that goes later by itself takes no old text with it, and the old
	-- card's own hold ends with why.
	local Cold = require("../../lib/v_cold")
	local gone = "Not sent: the agent left the list"
	local serial = 0
	local function restarted(prepare)
		H.values[Moves.KEY] = nil
		serial += 1
		cx = table.clone(H.cx)
		cx.pane = 950 + serial
		local block = H.block.init(cx, {}, nil)
		R.adopt(block, copy(list), now)
		local old = Reply.draft(block.ui, list.agents[2], now)
		Reply.replace(old, "First message.")
		local moved = copy(list)
		for _, a in moved.agents do
			if a.pane == 101 then a.pane = 7777 end
		end
		R.adopt(block, copy(moved), now)
		local new = Reply.draft(block.ui, moved.agents[2], now)
		Reply.replace(new, "/compact")
		prepare(old, new)
		local function record()
			H.values[Moves.KEY] = Moves.record(nil, 101, 7777, os.time(), nil)
			R.adopt(block, copy(moved), os.time())
		end
		return block, old, new, record
	end
	for name, hold in {
		["held for the turn's end"] = function(_, new) new.after_turn = true end,
		["held for a stop"] = function(_, new) new.stopping = true end,
		["with a resend under way"] = function(_, new) new.resend = { going = os.time() } end,
		["with a resend on the old card"] = function(old) old.resend = { going = os.time() } end,
	} do
		local block, old, new, record = restarted(hold)
		record()
		T.check("the old text waits, " .. name, new.buf.text == "/compact" and block.ui.drafts["101"] == old, new.buf.text)
		new.after_turn, new.stopping, new.resend, old.resend = nil, nil, nil, nil
		record()
		T.check("and then moves, " .. name, new.buf.text == "First message.\n/compact" and block.ui.drafts["101"] == nil, new.buf.text)
	end
	-- An open message edit on the new card: Cancel leaves the old words.
	do
		local Resend = require("../../lib/resend")
		local block, old, new, record = restarted(function(_, new)
			Resend.start(new, "An earlier message.", "1.000")
		end)
		record()
		T.check("the old text waits for an open edit", block.ui.drafts["101"] == old)
		Resend.cancel(new)
		record()
		T.check("Cancel after a carry keeps the old words", new.buf.text == "First message.\n/compact", new.buf.text)
	end
	for _, side in { 101, 7777 } do
		local pending = Cold.pending
		Cold.pending = function(_, pane) return pane == side end
		local block, _, new, record = restarted(function() end)
		record()
		T.check("the old text waits for a cold cache's hold on pane " .. side, new.buf.text == "/compact" and block.ui.drafts["101"] ~= nil)
		Cold.pending = pending
	end
	for _, held in { "after_turn", "stopping" } do
		local block, _, new, record = restarted(function(old, new)
			old[held] = true
			Reply.clear(new)
		end)
		record()
		local draft = block.ui.drafts["7777"]
		T.check("a carried " .. held .. " text holds no more, and says so", draft ~= nil and draft.buf.text == "First message."
			and draft.after_turn == nil and draft.stopping == nil and draft.state == "failed" and draft.detail == gone, draft and draft.detail)
	end
	-- A failed send's warning stays with its text beside newer words.
	local block, _, new, record = restarted(function(old)
		old.state, old.detail = "unconfirmed", "Delivery not confirmed"
	end)
	record()
	T.check("the old text keeps its warning", new.state == "unconfirmed" and new.detail == "Delivery not confirmed", new.state)
	for _, case in {
		{ "draft", "failed", "failed" }, { "failed", "unconfirmed", "unconfirmed" }, { "unconfirmed", "failed", "unconfirmed" },
	} do
		local _, old_draft, new_draft, move = restarted(function(old, new)
			old.state, old.detail = case[1], "of the old text"
			new.state, new.detail = case[2], "of the new text"
		end)
		move()
		T.check("a card that takes the old text warns: " .. case[1] .. " and " .. case[2], new_draft.buf.text == "First message.\n/compact"
			and new_draft.state == case[3] and new_draft.detail == (if old_draft.state == case[3] then "of the old text" else "of the new text"), new_draft.state .. " " .. tostring(new_draft.detail))
	end
	-- The old pane can leave the list before the restart records the move.
	for name, hold in {
		["held"] = function(old) old.after_turn = true end,
		["resent"] = function(old) old.resend = { going = os.time(), ready = true } end,
	} do
		local block, old = restarted(hold)
		R.stopped(block)
		T.check("a " .. name .. " text waits over one list without its pane", old.state ~= "failed"
			and (old.after_turn == true or old.resend ~= nil), old.detail)
		block.absent[101] = os.time() - 3600
		R.stopped(block)
		T.check("a " .. name .. " text whose pane closed says so", old.after_turn == nil and old.resend == nil
			and old.state == "failed" and old.detail == gone, old.detail)
		local said = block.ui.notice and block.ui.notice.text
		T.check("and a notice names the " .. name .. " text, whose card is gone", said == "Not sent, the agent left the list: First message.", said)
	end
	H.values[Moves.KEY] = nil

	-- One list without a pane is not the end of its agent.
	local Daemon = require("../../lib/daemon_panes")
	local Gone = require("../../lib/gone")
	local without = copy(list)
	for i, a in without.agents do
		if a.pane == 101 then table.remove(without.agents, i); break end
	end
	local function holding(mutate)
		serial += 1
		cx = table.clone(H.cx)
		cx.pane = 950 + serial
		local block = H.block.init(cx, {}, nil)
		local first = copy(list)
		if mutate then mutate(first.agents[2]) end
		R.adopt(block, first, now)
		local draft = Reply.draft(block.ui, first.agents[2], now)
		return block, draft, first
	end

	local block, draft = holding()
	draft.flights = { { id = "x", text = "A queued follow-up.", mode = "follow_up", state = "not_sent", at = now } }
	R.adopt(block, copy(without), now)
	local kept = block.ui.drafts["101"]
	T.check("queued rows stay over a list without their agent", kept ~= nil and kept.flights ~= nil and #kept.flights == 1)

	H.values[Daemon.KEY] = { panes = { 101 } }
	block, draft = holding()
	Reply.replace(draft, "/compact")
	draft.after_turn = true
	R.adopt(block, copy(without), now)
	R.stopped(block)
	T.check("a held text waits over one list without its pane", draft.after_turn == true and draft.state ~= "failed")
	local renders = 0
	for _ = 1, 20 do
		if R.look(block) then renders += 1 end
	end
	T.check("a waiting hold with a missing pane asks for no render", renders == 0, tostring(renders))
	block.absent[101] = os.time() - Gone.GRACE_S
	R.stopped(block)
	T.check("and while the daemon holds the pane", draft.after_turn == true, draft.detail)
	block.absent[101] = os.time() - Gone.LIMIT_S
	R.look(block)
	T.check("but not for ever, with no new list", draft.after_turn == nil and draft.detail == gone, draft.detail)
	H.values[Daemon.KEY] = { panes = { 104 } }
	block, draft = holding()
	Reply.replace(draft, "/compact")
	draft.after_turn = true
	R.adopt(block, copy(without), now)
	R.stopped(block)
	block.absent[101] = os.time() - Gone.GRACE_S
	R.stopped(block)
	T.check("a pane the daemon dropped is gone", draft.after_turn == nil and draft.detail == gone, draft.detail)
	H.values[Daemon.KEY] = nil
	local none = { agents = {} }
	local absent = { [101] = 0 }
	T.check("an empty list alone says nothing", not Gone.is(absent, none, 101, Gone.GRACE_S, H.tern)
		and Gone.is(absent, none, 101, Gone.LIMIT_S, H.tern))

	-- Back after the absence: the same session keeps the hold, an unnamed one
	-- cannot take it.
	for name, session in { ["the same session"] = "s1", ["no session"] = false } do
		local first
		block, draft, first = holding(function(agent)
			agent.exact_session = session or nil
			agent.state, agent.lane = "working", "working"
		end)
		Reply.replace(draft, "/compact")
		draft.after_turn, draft.held_session = true, session or nil
		R.adopt(block, copy(without), now)
		R.stopped(block)
		R.adopt(block, copy(first), now)
		R.stopped(block)
		T.check("an agent that comes back with " .. name, (draft.after_turn == true) == (session ~= false), draft.detail)
	end

	do
		local first
		block, draft, first = holding(function(agent)
			agent.exact_session = "s1"
			agent.state, agent.lane = "working", "working"
		end)
		Reply.replace(draft, "/compact")
		draft.after_turn, draft.held_session = true, "s1"
		R.adopt(block, copy(without), now)
		R.stopped(block)
		R.adopt(block, copy(first), now)
		R.stopped(block)
		local unnamed = copy(first)
		unnamed.agents[2].exact_session = nil
		R.adopt(block, unnamed, now)
		R.stopped(block)
		T.check("a proven return forgets the absence", draft.after_turn == true and draft.missed == nil, draft.detail)
	end

	-- A release that adds a settings row keeps the quick action you edit.
	local ViewState = require("../../lib/view_state")
	local rows = Sheets.layout()
	local count = #string.split(rows, ",")
	local saved_view = ViewState.dump({ sheet = { kind = "settings", sel = count + 2, page = 4, edit = { label = { text = "typed", cursor = 5 } } },
		drafts = {} }, nil, nil, rows)
	local restored = { drafts = {} }
	ViewState.restore(saved_view, restored, "added:1," .. rows)
	T.check("an unsaved quick action edit moves with the rows", restored.sheet ~= nil and restored.sheet.sel == count + 3
		and restored.sheet.edit ~= nil and restored.sheet.edit.label.text == "typed")

	do
		local Drafts = require("../../lib/form_drafts")
		local original = H.values.settings
		local context = table.clone(H.cx)
		context.pane = 960
		local function load(saved)
			local current = H.block.init(context, {}, copy(saved))
			R.adopt(current, copy(list), now)
			return current
		end
		local function editing(actions, row)
			H.values.settings = { actions = copy(actions) }
			local current = load(nil)
			R.perform(current, "sheet-settings")
			R.perform(current, "settings-page", tostring(Sheets.REPLIES))
			R.perform(current, "qa-edit", tostring(row))
			TextEdit.set(current.ui.sheet.edit.label, "Release")
			TextEdit.set(current.ui.sheet.edit.prompt, "Tag the release.")
			return current
		end
		local function writes(current)
			for _, rec in current.outbox do
				if rec.act == "settings" then return rec end
			end
			return nil
		end
		local actions = {}
		for i = 1, 6 do table.insert(actions, C.action("Step " .. i, "Run step " .. i, { "turn" })) end
		for _, result in { "unhandled", "applied", "acknowledged" } do
			local current = editing(actions, 7)
			R.perform(current, "sheet-change")
			local sent = assert(writes(current))
			local saved = H.block.save(current)
			if result == "applied" then
				H.values.settings.actions = copy(sent.payload.value)
				-- A later reorder is not a reason to add the action again.
				table.insert(H.values.settings.actions, 1, table.remove(H.values.settings.actions))
			elseif result == "acknowledged" then
				H.values[C.ack_key(context.pane)] = { schema = C.SCHEMA, acks = {
					[sent.id] = { status = "done", at = now, gen = "window" },
				} }
			end
			current = load(saved)
			T.check("reload never replays a quick save: " .. result, writes(current) == nil
				and #H.values[C.out_key(context.pane)].records == 0)
			if result == "unhandled" then
				T.check("a lost quick save has a notice", current.ui.notice ~= nil)
				current = load(H.block.save(current))
				R.perform(current, "qa-edit", "7")
				local sheet = current.ui.sheet
				T.check("Add action recovers the pending text after reload", sheet.edit.label.text == "Release"
					and sheet.edit.prompt.text == "Tag the release." and sheet.qa_error ~= nil)
				R.perform(current, "sheet-change")
				T.check("only a deliberate retry adds the action", writes(current) ~= nil and #current.settings.actions == 7
					and current.settings.actions[7].label == "Release")
			else
				T.check("no retry draft for a confirmed save: " .. result, not Drafts.holds(current.ui))
			end
			H.values[C.ack_key(context.pane)] = nil
		end

		local current = editing(actions, 6)
		local saved = H.block.save(current)
		H.values.settings.actions = { actions[5], actions[6] }
		current = load(saved)
		local sheet = current.ui.sheet
		T.check("the quick editor follows its action past removed rows", sheet.field == "quick" and sheet.sel == count + 2
			and sheet.qa_count == 2 and sheet.edit.prompt.text == "Tag the release." and Sheets.field_path(sheet) ~= nil)
		R.perform(current, "sheet-change")
		T.check("the moved editor saves only its own row", current.settings.actions[1].label == actions[5].label
			and current.settings.actions[2].label == "Release" and #current.settings.actions == 2)

		H.values.settings.actions = { actions[1], actions[2] }
		current = load(saved)
		T.check("a missing action never attaches the editor to another row", current.ui.sheet.edit == nil
			and current.ui.notice ~= nil and writes(current) == nil)
		R.perform(current, "qa-edit", "3")
		T.check("Add action holds the orphaned edit", current.ui.sheet.edit.prompt.text == "Tag the release."
			and current.ui.sheet.edit.was == nil and current.ui.sheet.qa_error ~= nil)
		H.values.settings = original
	end

	-- A Send of the field while "interrupt and send" waits ends that wait: what
	-- you type next stays in the field when the turn ends.
	for _, mode in { "steer", "follow_up", "command" } do
		local first
		block, draft, first = holding(function(agent)
			agent.state, agent.lane = "working", "working"
		end)
		block.ui.view, block.ui.lane, block.ui.open = "agents", "working", 101
		Reply.replace(draft, "stop and do X")
		R.send(block, 101, nil, "interrupt")
		T.check("interrupt and send waits (" .. mode .. ")", draft.stopping == true)
		if mode == "command" then
			Reply.replace(draft, "/compact")
			R.send(block, 101, nil, nil)
			T.check("a command held for the turn's end replaces the stop's wait", draft.after_turn == true and draft.stopping == nil)
		else
			R.send(block, 101, nil, mode)
			Reply.insert(draft, " unfinished")
			T.check("a Send as " .. mode .. " ends the wait", draft.stopping == nil and draft.state == "sending", draft.state)
			local record
			for _, r in block.outbox do
				if r.act == "send" then record = r end
			end
			R.absorb(block, record.id, { status = "queued", gen = record.gen, at = now, dispatch = { draft = record.id, state = "queued" } })
			local idle = copy(first)
			for _, a in idle.agents do
				if a.pane == 101 then a.state, a.lane = "idle", "idle" end
			end
			R.adopt(block, idle, now)
			R.stopped(block)
			local sends = 0
			for _, r in block.outbox do
				if r.act == "send" and r.id ~= record.id then sends += 1 end
			end
			T.check("the turn's end sends nothing you did not send (" .. mode .. ")", sends == 0 and string.find(draft.buf.text, "unfinished", 1, true) ~= nil, draft.buf.text)
		end
	end

	-- The cold cache takes a Send too: the stop's wait ends with it.
	do
		local Cold = require("../../lib/v_cold")
		local hold = Cold.hold
		block, draft = holding(function(agent)
			agent.state, agent.lane = "working", "working"
		end)
		Reply.replace(draft, "stop and do X")
		R.send(block, 101, nil, "interrupt")
		Cold.hold = function() return true end
		R.send(block, 101, nil, "steer")
		Cold.hold = hold
		T.check("a Send the cold cache holds ends the stop's wait", draft.stopping == nil and draft.after_turn == nil)
	end

	-- A quick action still on its way at the turn's end: the waiting message
	-- goes after its ack, and not never.
	for _, answered in { true, false } do
		local first
		block, draft, first = holding(function(agent)
			agent.state, agent.lane = "working", "working"
		end)
		block.ui.view, block.ui.lane, block.ui.open = "agents", "working", 101
		Reply.replace(draft, "stop and do X")
		R.send(block, 101, nil, "interrupt")
		R.send(block, 101, "continue", "steer")
		local quick
		for _, r in block.outbox do
			if r.act == "send" then quick = r end
		end
		local idle = copy(first)
		for _, a in idle.agents do
			if a.pane == 101 then a.state, a.lane = "idle", "idle" end
		end
		R.adopt(block, idle, now)
		R.stopped(block)
		T.check("the wait stands while the quick action is on its way", draft.stopping == true and draft.waits_at ~= nil, draft.detail)
		local function sent()
			local n = 0
			for _, r in block.outbox do
				if r.act == "send" and r.id ~= quick.id and r.payload.text == "stop and do X" then n += 1 end
			end
			return n
		end
		if answered then
			R.absorb(block, quick.id, { status = "sent", gen = quick.gen, at = now })
			R.stopped(block)
			H.clock += C.TIME.settle_ms + C.TIME.feed_again_ms
			R.stopped(block)
			T.check("and then the message goes", sent() == 1 and draft.stopping == nil, tostring(sent()))
		else
			draft.waits_at = os.time() - 3600
			R.stopped(block)
			T.check("an outcome that never comes ends the wait", sent() == 0 and draft.stopping == nil and draft.waits_at == nil
				and string.find(block.ui.notice.text, "was not sent", 1, true) ~= nil)
		end
	end

	-- A missing pane draws nothing while nothing changes, also with a stop's
	-- limit running or a resend ready; a new hold starts its own wait.
	for _, name in { "stop", "resend" } do
		block, draft = holding(function(agent)
			agent.state, agent.lane = "working", "working"
		end)
		Reply.replace(draft, "stop and do X")
		if name == "stop" then
			draft.waits_at = 1
			R.send(block, 101, nil, "interrupt")
			T.check("a new hold starts its own wait", draft.stopping == true and draft.waits_at == nil)
			draft.stop_at = os.time() - C.TIME.stop_wait_s
		else
			draft.resend = { going = os.time(), ready = true, before = { buf = { text = "" } } }
		end
		R.adopt(block, copy(without), now)
		R.stopped(block)
		local drawn = 0
		for _ = 1, 20 do
			if R.look(block) then drawn += 1 end
		end
		T.check("a missing pane with a " .. name .. " asks for no render", drawn == 0, tostring(drawn))
	end

	-- An emptied edit still holds the reply it was put above, also when its
	-- agent is gone.
	block, draft = holding()
	draft.resend = { before = { buf = { text = "earlier reply" } } }
	R.adopt(block, copy(without), now)
	T.check("an emptied edit's draft stays without its agent", block.ui.drafts["101"] == draft)
	H.values[Moves.KEY] = Moves.record(nil, 101, 7777, os.time(), nil)
	local elsewhere = copy(list)
	for _, a in elsewhere.agents do
		if a.pane == 101 then a.pane = 7777 end
	end
	R.adopt(block, elsewhere, os.time())
	T.check("and moves with it", block.ui.drafts["7777"] == draft and block.ui.drafts["101"] == nil)
	H.values[Moves.KEY] = nil

	-- Each way a resend ends on its own asks for a render.
	for name, resend in {
		["no rewind"] = { going = os.time() - 20 },
		["no key"] = { going = os.time(), ready = true },
		["a turn that does not stop"] = { going = os.time() - 120, ready = true, key = "k" },
	} do
		block, draft = holding(function(agent)
			if name == "a turn that does not stop" then agent.state, agent.lane = "working", "working" end
			if name == "no key" then agent.state, agent.lane = "idle", "idle" end
		end)
		Reply.replace(draft, "the edit")
		draft.resend = resend
		T.check("a resend that ends (" .. name .. ") asks for a render", R.stopped(block) == true and draft.state == "failed", draft.detail)
	end

	-- The pencil of a row waits for a send on its way: no text joins it.
	block, draft = holding()
	Reply.replace(draft, "on its way")
	draft.id, draft.state, draft.sent_text = "s.9", "sending", "on its way"
	draft.flights = { { id = "f", text = "a row", state = "not_sent", at = now } }
	R.perform(block, "recall", "101:f", nil, nil)
	T.check("a row is not taken back over a send on its way", draft.buf.text == "on its way" and #draft.flights == 1
		and block.ui.notice.text == "Your last reply is still on its way", draft.buf.text)

	T.done()
end }
