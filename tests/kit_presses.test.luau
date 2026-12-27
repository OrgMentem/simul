--!nonstrict
-- Presses made while a write plans, runs or waits for recovery, on the drawn page: none is lost without a sign.
local Kit = require("../lib/kit_state")
local View = require("../lib/kit_view")
local Write = require("../lib/kit_write")

local calls, inputs, count = {}, {}, 0
local api = { plugin = { id = "spheres", dir = "/s" }, getenv = function() return nil end,
	kv = { get = function() return 1 end, set = function() end },
	json = { null = {}, encode = function(v) count += 1; inputs["t" .. count] = v; return "t" .. count end,
		decode = function(t) return inputs[t] end },
	process = { run = function(argv, _, done) table.insert(calls, { argv = argv, done = done }) end } }

local function call(word)
	for i, c in calls do if table.find(c.argv, word) then return table.remove(calls, i) end end
	error("no call " .. word)
end
local function answer(word, raw) call(word).done({ status = 0, stdout = api.json.encode(raw) }) end

local function scan(denied)
	local items, cells = {}, {}
	for i, name in { "one", "two" } do
		items[i] = { name = name, kind = "skill", path = "/h/a/.agents/skills/" .. name .. "/SKILL.md", bundle = "/h/a/.agents" }
		cells[tostring(i)] = if denied then { state = "closed", list = "L" } else { state = "open" }
	end
	return { version = 1, home = "/h", notices = {}, omp = { status = "ready", version = "1" },
		bundles = { { kind = "sphere", path = "/h/a/.agents", owner = { kind = "consented" } } }, items = items,
		columns = { { name = "a", project = "/h/a", checked = true, cells = cells } } }
end

local function page(denied, raw)
	table.clear(calls)
	local st = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end, open = function() end })
	Kit.open(st)
	answer("--reach", raw or scan(denied))
	return st
end

local function draw(st)
	View.body(st)
	return View.sheet(st)
end

-- The button with this label, as drawn: its action, or false when it is off.
local function button(tree, label)
	if type(tree) ~= "table" then return nil end
	local p = tree.p
	if p and p.title == label or p and p.attrs and p.attrs["aria-label"] == label then return p.actions and p.actions.click or false end
	for _, child in tree.c or {} do
		local found = button(child, label)
		if found ~= nil then return found end
	end
	return nil
end

local function planned(id, surprises)
	return { version = 1, id = id, op = "deny", effect = "h", phase = "planned", surprises = surprises,
		selection = { { kind = "skill", name = "one", path = "/h/a/.agents/skills/one/SKILL.md" } }, warnings = {}, steps = {},
		before = { projects = {} }, after = { projects = {} } }
end

-- A direct deny of the first item that plans now.
local function deny(st)
	Kit.act(st, "kit-w-cell-row", st.stamp .. ":1:1")
	draw(st)
	for _, c in calls do
		for _, arg in c.argv do
			local id = arg:match("^%-%-direct=(.+)$")
			if id then return id end
		end
	end
	error("no direct plan")
end

local function done(st, id, raw)
	local reply = planned(id, {})
	reply.phase = "done"
	answer("plan", reply)
	answer("--reach", raw or scan())
	draw(st)
end

for _, open in { "the Spheres list", "the Kit hint", "the display menu" } do
	local st = page()
	local id = deny(st)
	if open == "the Spheres list" then Kit.act(st, "kit-cost", "pick")
	else
		Kit.act(st, "kit-display")
		if open == "the Kit hint" then Kit.act(st, "kit-info") end
	end
	draw(st)
	answer("plan", planned(id, { "Codex loses it" }))
	draw(st)
	Kit.act(st, "kit-w-apply", id .. ":h")
	assert(st.write_busy, "Apply on the draft sheet starts, over " .. open)
	print("ok the draft sheet takes its press over " .. open)
end

-- The first control with this act (a prefix), as drawn.
local function control(tree, act, hold)
	if type(tree) ~= "table" then return nil end
	local click = tree.p and tree.p.actions and tree.p.actions.click
	if click and click:sub(1, #act) == act and (not hold or tree.p.actions.hold) then return tree end
	for _, child in tree.c or {} do
		local found = control(child, act, hold)
		if found then return found end
	end
	return nil
end

do
	local function off(st, act)
		local node = assert(control(View.body(st), act) or control({ c = View.footer(st) }, act), "no control " .. act)
		return node.p.attrs["aria-disabled"] == "true"
	end
	local function cell(st) return "kit-w-cell-pick=" .. st.stamp .. ":2:" end

	local st = page()
	assert(not off(st, "kit-w-pick=") and not off(st, "kit-chip-select"), "the pick ring and Select take a press")
	deny(st)
	assert(off(st, "kit-w-pick=") and off(st, "kit-chip-select"), "both are off during a write")
	Kit.act(st, "kit-w-pick", st.stamp .. ":2")
	Kit.act(st, "kit-chip-select")
	assert(not st.write.picked and not st.cell_queue and not st.selecting, "and neither acts or waits")

	-- A phone's row has a cell where the sphere does not get the item as it is.
	st = page(true)
	assert(not off(st, cell(st)), "the phone's cell takes a tap")
	deny(st)
	assert(off(st, cell(st)), "and is off during a write")
	Kit.act(st, "kit-w-cell-pick", st.stamp .. ":2:1")
	assert(not st.write.form and not st.cell_queue, "its tap neither acts nor waits")
	print("ok a control that Kit drops during a write draws as off")

	st = page()
	Kit.act(st, "kit-row", st.stamp .. ":2")
	draw(st)
	deny(st)
	local link = assert(control(View.body(st), "kit-w-cell-pick=" .. st.stamp .. ":2:"), "no Other list…")
	assert(link.p.attrs["aria-disabled"] == "true", "Other list… is off during a write")
	print("ok Other list… draws as off during a write")

	st = page()
	local id = deny(st)
	answer("plan", planned(id, { "Codex loses it" }))
	draw(st)
	Kit.act(st, "kit-w-apply", id .. ":h")
	Kit.act(st, "kit-w-details")
	assert(st.write.details, "Details opens while Apply runs")
	print("ok Details opens while Apply runs")
end

do
	local st = page()
	Kit.act(st, "kit-w-pick", st.stamp .. ":1")
	local tree = draw(st)
	Kit.act(st, "kit-w-picks-delete", Write.pick_token(st, Write.picks(st)))
	call("plan").done({ status = 1, stdout = "" })
	call("recover").done({ status = 1, timed_out = true, stdout = "" })
	tree = draw(st)
	assert(st.recover_id and button(tree, "Recover…"), "the recovery sheet shows")
	assert(button(tree, "Move to…") == false and button(tree, "Delete") == false, "its pick verbs are off")
	print("ok the recovery sheet offers no pick verb that it would refuse")
end

do
	local st = page()
	done(st, deny(st))
	Kit.act(st, "kit-w-undo", st.undo.id)
	local id = st.undo.id
	call("undo").done({ status = 1, timed_out = true, stdout = "" })
	Kit.act(st, "kit-w-recover")
	answer("recover", { version = 1, phase = "undone", id = id, op = "deny" })
	assert(st.undo == nil and st.recover_id == nil and st.write.error == nil, "the change is undone: no Undo stays")
	print("ok Recover after a lost Undo reply drops the Undo line")
end

-- A press made while Recover asks what a lost Undo did waits. The scan after the lost reply answers meanwhile.
for _, case in {
	{ name = "the Undo ran", raw = { phase = "undone" }, runs = true },
	{ name = "the Undo of an older change ran", raw = { phase = "undone" }, runs = true, newer = true },
	{ name = "the Undo did not start", raw = { phase = "done" }, says = "Undo did not start" },
	{ name = "the Undo of an older change did not start", raw = { phase = "done" }, says = "Undo did not start", newer = true },
	{ name = "nothing is unfinished", raw = { phase = "planned" }, says = "There is no unfinished change" },
} do
	local st = page()
	done(st, deny(st))
	local id = st.undo.id
	Kit.act(st, "kit-w-undo", id)
	call("undo").done({ status = 1, timed_out = true, stdout = "" })
	Kit.act(st, "kit-w-recover")
	Kit.act(st, "kit-w-cell-row", st.stamp .. ":2:1")
	assert(st.cell_queue and #st.cell_queue == 1, "the press waits: " .. case.name)
	if case.newer then st.undo = { id = "newer", op = "deny" } end
	answer("--reach", scan())
	local raw = case.raw
	raw.version, raw.id, raw.op = 1, id, "deny"
	answer("recover", raw)
	assert(st.pending == "full", "a full check starts: " .. case.name)
	assert(not case.newer or st.undo and st.undo.id == "newer", "the last change keeps its Undo")
	answer("--reach", scan())
	assert(st.cell_queue == nil, "nothing waits: " .. case.name)
	local ran = false
	for _, c in calls do if table.find(c.argv, "plan") then ran = true end end
	assert(ran == (case.runs == true), "the press " .. (if case.runs then "runs" else "goes") .. ": " .. case.name)
	assert(if case.says then st.write.error and st.write.error:find(case.says, 1, true) else st.write.error == nil,
		"the message stays: " .. case.name)
	print("ok a press made during Recover " .. (if case.runs then "runs" else "goes") .. " when " .. case.name)
end

do
	local st = page()
	done(st, deny(st))
	local id = st.undo.id
	Kit.act(st, "kit-w-undo", id)
	call("undo").done({ status = 1, timed_out = true, stdout = "" })
	Kit.act(st, "kit-w-recover")
	local function refuse(phase)
		call("recover").done({ status = 1, stdout = api.json.encode({ version = 1, refused = "The journal cannot be read", phase = phase, actions = {} }) })
	end
	refuse(nil)
	assert(st.recover_id == id and st.write.error == "The journal cannot be read", "a refusal keeps the recovery and says why")
	assert(button(draw(st), "Recover…"), "and offers Recover again")
	-- The journal was read: the same refusal would come each time.
	Kit.act(st, "kit-w-recover")
	refuse("pending")
	assert(st.recover_id == nil and st.write.error == "The journal cannot be read", "one that would repeat frees the page and says why")
	print("ok a refused Recover says why, and holds the page only where it can still end")
end

local function body(st) return View.body(st) end

do
	local st = page()
	Kit.act(st, "kit-chip-select")
	local function chip() return assert(control(body(st), "kit-chip-pick=" .. st.stamp .. ":2"), "no chip") end
	assert(not chip().p.attrs["aria-disabled"], "a chip in Select mode takes a tap")
	deny(st)
	assert(chip().p.attrs["aria-disabled"] == "true", "and draws as off during a write")
	print("ok a chip in Select mode draws as off during a write")

	-- An Undo holds no request, and an item that cannot move has no other guard.
	st = page()
	st.model.items[2].read_only = true
	st.write_busy = true
	Kit.act(st, "kit-chip-pick", st.stamp .. ":2")
	assert(not st.chip_extra and not st.write.picked and not st.selecting, "a chip pick drawn as off does not act")
	print("ok a chip pick does not act while Kit writes")

	st = page()
	st.write = { parked = { kind = "new-bundle", buffers = {} } }
	local function bar() return { c = View.footer(st) } end
	assert(button(bar(), "Resume draft") and button(bar(), "Discard draft"), "a parked draft offers both")
	local function says(node, words)
		if type(node) ~= "table" then return false end
		if node.p and node.p.text == words then return true end
		for _, child in node.c or {} do if says(child, words) then return true end end
		return false
	end
	assert(says(bar(), "Resume or discard the draft before you change Kit"), "a parked draft says that it holds the table")
	st.write_busy = true
	assert(button(bar(), "Resume draft") == false and button(bar(), "Discard draft") == false, "both are off while Kit writes")
	print("ok a parked draft's buttons are off while Kit writes")

	st = page()
	-- A deny that a pattern holds: the hold menu has Change… for it.
	st.model.columns[1].cells["2"] = { tone = "deny", label = "Denied", manual = true, reason = "A hand-written pattern closes it" }
	local function menu()
		local ids = {}
		for _, row in assert(control(body(st), "kit-row=" .. st.stamp .. ":2").p.actions.hold, "no hold menu") do
			table.insert(ids, row.id:match("^[^=]+=[^=]+"))
		end
		return ids
	end
	local rows = menu()
	assert(table.find(rows, "kit-chip-hold=kit-chip-cell") and table.find(rows, "kit-chip-select=" .. st.stamp .. ":2"),
		"the menu offers Change… and Select")
	st.write_busy = true
	rows = menu()
	assert(not table.find(rows, "kit-chip-hold=kit-chip-cell") and not table.find(rows, "kit-chip-select=" .. st.stamp .. ":2"),
		"and neither while Kit writes")
	print("ok the hold menu offers no Change… or Select while Kit writes")
end

do
	local function give_scan(ways)
		local raw = scan()
		local shared = { kind = "sphere", path = "/h/shared", owner = { kind = if ways == "use" then "chezmoi" else "consented" } }
		table.insert(raw.bundles, shared)
		raw.items[2].bundle, raw.items[2].path = shared.path, shared.path .. "/skills/two/SKILL.md"
		raw.columns[1].cells["2"] = nil
		if ways == "move" then raw.columns[1].bundles = { shared.path } end
		return raw
	end
	local function give_row(st)
		local chip = assert(control(body(st), "kit-row=" .. st.stamp .. ":2", true), "no hold menu")
		for _, row in chip.p.actions.hold do if row.label:find("Give to ", 1, true) then return row end end
		return nil
	end
	local st = page(nil, give_scan("both"))
	Kit.act(st, "kit-not-loaded")
	assert(give_row(st).label == "Give to a…", "the idle menu offers both ways")
	deny(st)
	assert(not give_row(st), "no two-way Give in the hold menu during a write")
	Kit.act(st, "kit-chip-cell", st.stamp .. ":2:1")
	assert(not st.cell_queue and not st.write.form, "a late press cannot queue a choice")
	local group = st.model.items[2].group
	group.managedSource = true
	st.sources.by_bundle[group.path] = { id = "source", name = "shared", commit = "abcd1234", ref = { kind = "commit" } }
	Kit.act(st, "kit-chip-cell", st.stamp .. ":2:1")
	assert(not give_row(st) and not st.cell_queue, "a blocked source's only choice cannot run either")
	print("ok no Give that needs a sheet waits behind a write")

	for _, after in { "use", "both", "move" } do
		st = page(nil, give_scan("use"))
		Kit.act(st, "kit-not-loaded")
		local id = deny(st)
		local row = assert(give_row(st), "one runnable Give stays in the hold menu")
		Kit.event(st, { ev = "action", act = row.id })
		assert(Write.pending_cell(st, st.model.items[2], st.model.columns[1]) == "open", "the Give waits")
		done(st, id, give_scan(after))
		assert(not st.cell_queue and not st.write.form, "the scan never opens a choice sheet")
		if after == "use" then
			local draft = st.write.request
			assert(draft.op == "attach-bundle" and draft.destination == "/h/shared" and draft.spheres[1] == "a",
				"the queued Give still attaches the same bundle")
		else
			assert(not st.write.request and not st.write_busy, "a new choice or a different operation cancels the Give")
		end
		print("ok a waiting Give rechecks its action after the scan: " .. after)
	end
end

do
	local function stopped(id) return { version = 1, entries = { { id = id, op = "deny", recover = "apply",
		draft = { op = "deny", selection = { { name = "one" } } }, request = { op = "deny", spheres = { "a" } } } } } end
	local function history(st) Kit.act(st, "kit-w-history"); answer("history", stopped("p1")) end
	local function recover(st) return control(View.sheet(st), "kit-w-history-recover=p1") end

	-- Two pages of one host read the list; neither holds the change.
	local st = page()
	history(st)
	local press = assert(recover(st), "a stopped change has Recover in Recent changes").p.actions.click
	Kit.act(st, "kit-w-history-recover", "p1")
	answer("recover", { version = 1, id = "p1", op = "deny", phase = "pending", actions = { "finish", "keep" } })
	assert(st.recover_id == "p1" and st.recovery and not st.history, "the page takes the change")
	assert(control(View.sheet(st), "kit-w-recover-choice=finish"), "and its bar offers the choices")
	Kit.act(st, "kit-w-history")
	answer("history", stopped("p1"))
	assert(not recover(st), "the page that holds a change offers it once, in its bar")
	print("ok a stopped change is recovered from Recent changes, once on each page")

	st = page()
	history(st)
	assert(press == "kit-w-history-recover=p1")
	Kit.act(st, "kit-w-history-recover", "p1")
	answer("recover", { version = 1, id = "p1", op = "deny", phase = "done", actions = {} })
	assert(not st.recover_id and st.history and st.history.error == "This change no longer waits for recovery",
		"the second page hears that another finished it")
	answer("history", { version = 1, entries = {} })
	assert(st.history.error, "and keeps the answer beside the new list")
	print("ok a change that another page recovered says so")
end

do
	-- The list can be opened from a source's details, which the recovery must not leave under its sheet.
	local function take(op)
		local st = page()
		st.sources.form = { screen = "detail", id = "s" }
		Kit.act(st, "kit-w-history")
		answer("history", { version = 1, entries = { { id = "p1", op = op, recover = "apply",
			draft = { op = op }, request = { op = op } } } })
		Kit.act(st, "kit-w-history-recover", "p1")
		answer("recover", { version = 1, id = "p1", op = op, phase = "pending", actions = { "finish" } })
		return st
	end
	local st = take("source-update")
	assert(st.recovery and not st.sources.form, "Recover closes the source's details")
	print("ok Recover closes a source's details")

	-- An Undo from the details that stopped part way keeps them open.
	st.sources.form = { screen = "detail", id = "s" }
	local before = #calls
	Kit.act(st, "kit-w-recover-choice", "finish")
	assert(#calls == before + 1, "a recovery's choice passes a source form")
	print("ok a recovery's buttons work over a source's details")

	st = take("secret-store")
	assert(not (st.secrets and st.secrets.stale), "an unfinished secret change is not read again yet")
	Kit.act(st, "kit-w-recover-choice", "finish")
	assert(st.secrets and st.secrets.stale, "the choice makes the secret status stale")
	print("ok a secret recovery reads the status again after the choice")
end
