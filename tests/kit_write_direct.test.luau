--!nonstrict
-- A direct gesture as one call: the ID saved before it, a CLI that does not know it, a call with no answer, and
-- the presses that wait behind a write.
local Edit = require("../spheres/lib/textedit")
local Model = require("../spheres/lib/kit_model")
local Write = require("../spheres/lib/kit_write")

local bundle = { kind = "sphere", path = "/alpha/.agents", label = "Alpha" }

local function fixture(count)
	local items, by_key, by_name = {}, {}, {}
	for i = 1, count do
		local item = { index = i, kind = "skill", name = "skill-" .. i, group = bundle, path = `{bundle.path}/skills/skill-{i}/SKILL.md` }
		item.key = Model.key(item)
		items[i], by_key[item.key] = item, i
		item.same_name = { item }
		by_name["skill\0" .. item.name] = item.same_name
	end
	local calls, saved, clock = {}, {}, { at = 0 }
	local st
	st = {
		stamp = 3, visit = 0, writes = 0, active = true, field_drafts = {},
		model = { columns = {}, bundles = { bundle }, home = "/home", items = items, by_key = by_key, by_name = by_name },
		api = { now = function() return clock.at end, json = { null = {} } },
		callbacks = { focus = function() end, render = function() end,
			save = function() table.insert(saved, st.recover_id or false); return true end },
		write = {}, write_scan = function() end,
		write_cli = function(cmd, args, input, done)
			table.insert(calls, { cmd = cmd, args = args, input = input, done = done, saved = saved[#saved] })
		end,
	}
	return st, calls, clock
end

local function direct_id(call)
	for _, arg in call.args do
		local id = arg:match("^%-%-direct=(.+)$")
		if id then return id end
	end
	return nil
end
local function written(call, id)
	call.done({ phase = "done", id = id, op = "delete", effect = "hash", surprises = {}, selection = { call.input }, warnings = {},
		steps = {}, before = { projects = {} }, after = { projects = {} } })
end
local function delete(st, i) Write.act(st, "kit-w-delete", nil, st.model.items[i]) end

do
	local st, calls = fixture(1)
	delete(st, 1)
	local id = direct_id(calls[1])
	assert(#calls == 1 and calls[1].cmd == "plan" and calls[1].input.op == "delete")
	assert(id and id:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") and id == id:lower())
	assert(calls[1].saved == id and st.recover_id == id, "the ID is saved before the call that writes")
	assert(Write.pending_item(st, st.model.items[1]) == "delete")
	written(calls[1], id)
	assert(#calls == 1 and st.undo.id == id and st.recover_id == nil and st.write.plan == nil)
	print("ok one call plans and writes a direct gesture")
end

do
	local st, calls = fixture(0)
	st.drafts = {}
	st.model.default_kit_folder = "/home/app/kit"
	st.callbacks.projects = function() return { "/home/a", "/home/app", "/home/other" } end
	Write.act(st, "kit-w-setup-folder")
	Write.act(st, "kit-w-review")
	local call = calls[1]
	assert(call.input.projects[1] == "/home/app" and #call.input.projects == 1)
	local warning = "You cannot move /home/app with Move folder while the Kit folder is here."
	call.done({ phase = "planned", id = direct_id(call), effect = "hash", op = "setup-folder",
		kitFolder = { path = "/home/app/kit" }, warnings = { warning }, surprises = { warning } })
	assert(#calls == 1 and st.write.plan.warnings[1] == warning and not st.recover_id)
	Write.act(st, "kit-w-clear")
	assert(#calls == 1 and not st.write.plan and not st.undo)
	print("ok a project from the roster can keep Kit setup for review")
end

do
	local function pick(occupied)
		local st, calls = fixture(0)
		st.drafts = {}
		st.model.kit_folder = "/home/kit"
		st.model.bundles = { { kind = "sphere", path = bundle.path, ownSphere = "alpha", exists = true, adoptable = true } }
		if occupied then table.insert(st.model.bundles, { kind = "sphere", path = "/home/kit/bundles/alpha" }) end
		Write.act(st, "kit-w-adopt-folder")
		Write.act(st, "kit-w-folder-pick", bundle.path)
		return st, calls
	end
	local st, calls = pick(true)
	local form = st.write.form
	assert(#calls == 0 and form.target == bundle.path and form.buffers.name.text == "alpha")
	Write.act(st, "kit-w-review")
	assert(#calls == 0, "an occupied name cannot start a move")
	Edit.set(form.buffers.name, "alternate")
	Write.act(st, "kit-w-folder-pick", bundle.path)
	assert(st.write.form == form and form.buffers.name.text == "alternate", "a late pick cannot replace the name")
	Write.act(st, "kit-w-close")
	assert(#calls == 0 and not st.undo)
	Write.act(st, "kit-w-resume")
	Write.act(st, "kit-w-review")
	assert(#calls == 1 and direct_id(calls[1]) and calls[1].input.path == bundle.path
		and calls[1].input.name == "alternate" and calls[1].input.ownSphere == "alpha")
	local why = "The bundle name or path is already in use: /home/kit/bundles/alternate"
	calls[1].done({ refused = why, field = "name" }, why)
	assert(st.write.form == form and form.buffers.name.text == "alternate" and not st.recover_id)
	st.model.bundles[1].ownSphere = "different"
	Write.act(st, "kit-w-review")
	assert(#calls == 1, "a stale name choice cannot adopt another sphere's bundle")

	st, calls = pick(false)
	assert(#calls == 1 and direct_id(calls[1]) and calls[1].input.name == "alpha", "a free default goes straight to the planner")
	why = "The bundle name or path is already in use: /home/kit/bundles/alpha"
	calls[1].done({ refused = why, field = "name" }, why)
	assert(st.write.form.target == bundle.path and st.write.form.buffers.name.text == "alpha" and st.write.error == why)
	Write.act(st, "kit-w-close")
	assert(#calls == 1 and not st.write.form and not st.undo)
	print("ok an own bundle asks for a storage name only on collision")
end

do
	local st, calls = fixture(1)
	delete(st, 1)
	-- An older CLI ignores `--direct` and answers with a draft of its own.
	calls[1].done({ phase = "planned", id = "older", effect = "hash", op = "delete", surprises = {}, selection = { calls[1].input },
		warnings = {}, steps = {}, before = { projects = {} }, after = { projects = {} } })
	assert(#calls == 2 and calls[2].cmd == "apply" and calls[2].args[1] == "older" and calls[2].args[2] == "hash")
	assert(st.recover_id == "older")
	calls[2].done({ phase = "done", id = "older", op = "delete" })
	assert(st.undo.id == "older" and st.recover_id == nil)
	print("ok a CLI without --direct plans, and the draft applies")
end

do
	local st, calls = fixture(1)
	delete(st, 1)
	calls[1].done({ phase = "planned", id = direct_id(calls[1]), effect = "hash", op = "delete", surprises = { "Codex loses it" },
		selection = { calls[1].input }, warnings = {}, steps = {}, before = { projects = {} }, after = { projects = {} } })
	assert(#calls == 1 and st.recover_id == nil and st.write.plan ~= nil and not st.write.auto)
	assert(Write.pending_item(st, st.model.items[1]) == nil, "the mark goes when the change waits for the reader")
	print("ok a surprise waits in a draft with nothing to recover")
end

do
	local st, calls = fixture(1)
	delete(st, 1)
	local id = direct_id(calls[1])
	calls[1].done(nil, "The check took too long")
	assert(calls[2].cmd == "recover" and calls[2].args[1] == id)
	calls[2].done({ missing = true, refused = "No Kit operation" }, "No Kit operation")
	assert(st.recover_id == nil and st.write.request == nil and st.write.error == "The check took too long")
	assert(Write.pending_item(st, st.model.items[1]) == nil)
	print("ok a call with no answer that wrote nothing leaves no Recover")
end

do
	local st, calls, clock = fixture(4)
	delete(st, 1)
	local id = direct_id(calls[1])
	delete(st, 2)
	delete(st, 3)
	delete(st, 4)
	delete(st, 4) -- A second press takes it back.
	assert(#calls == 1 and select(2, Write.pending_item(st, st.model.items[2])) == true)
	assert(Write.pending_item(st, st.model.items[4]) == nil)
	written(calls[1], id)
	st.optimistic = nil -- the scan that shows the change
	Write.run_cell_queue(st)
	assert(#calls == 2 and calls[2].input.op == "delete" and calls[2].input.path == st.model.items[2].path)
	-- The second write removes the third item from the page: its waiting press goes with it.
	written(calls[2], direct_id(calls[2]))
	st.optimistic = nil
	st.model.by_key[st.model.items[3].key] = nil
	Write.run_cell_queue(st)
	assert(#calls == 2 and st.cell_queue == nil)
	-- A press that waited too long is dropped.
	delete(st, 1)
	delete(st, 2)
	written(calls[3], direct_id(calls[3]))
	st.optimistic = nil
	clock.at = 61000
	Write.run_cell_queue(st)
	assert(#calls == 3 and st.cell_queue == nil)
	print("ok a verb pressed during a write waits its turn")
end

do
	local st, calls = fixture(1)
	delete(st, 1)
	local function buffer(text)
		local buf = { text = "", cursor = 0 }
		Edit.set(buf, text)
		return buf
	end
	st.fields = { item = st.model.items[1].key, order = { "name", "description" }, conditions = {}, errors = {}, lists = {},
		buffers = { name = buffer("renamed"), description = buffer("Newer text") },
		original = { name = "skill-1", description = "Old text" }, values = { name = "skill-1", description = "Old text" },
		presence = { name = true, description = true }, writes = 0 }
	for _, field in { "name", "description" } do
		st.fields.focus = field
		Write.leave_field(st)
	end
	assert(#calls == 1)
	written(calls[1], direct_id(calls[1]))
	st.selected = st.model.items[1].key
	Write.sync_fields(st)
	assert(#calls == 2 and calls[2].input.fields.name == "renamed")
	written(calls[2], direct_id(calls[2]))
	Write.sync_fields(st)
	assert(#calls == 3 and calls[3].input.fields.description == "Newer text", "each field left during a write saves")
	print("ok two fields left during a write both save")
end

local function typed(text)
	local buf = { text = "", cursor = 0 }
	Edit.set(buf, text)
	return buf
end

-- The open item's fields, with a new name and a new description typed.
local function open_fields(st)
	st.selected = st.model.items[1].key
	st.fields = { item = st.selected, order = { "name", "description" }, conditions = {}, errors = {}, lists = {},
		buffers = { name = typed("renamed"), description = typed("Newer text") },
		original = { name = "skill-1", description = "Old text" }, values = { name = "skill-1", description = "Old text" },
		presence = { name = true, description = true }, writes = 0 }
end

local function leave(st, field)
	st.fields.focus = field
	Write.leave_field(st)
end

local function refocus(st, name)
	st.callbacks.reveal = function() end
	Write.event(st, { ev = "focus", id = "main.kit-fields.field-" .. name .. ".editor" })
end

do
	local st, calls = fixture(2)
	open_fields(st)
	delete(st, 2)
	leave(st, "description")
	refocus(st, "description")
	Write.key(st, { name = "!", text = "!" })
	written(calls[1], direct_id(calls[1]))
	Write.sync_fields(st)
	assert(#calls == 1 and st.fields.focus == "description" and st.field_drafts[st.selected].description.text == "Newer text!",
		"returning to the field keeps the new draft and cancels its waiting save")
	Write.leave_field(st)
	assert(calls[2].input.fields.description == "Newer text!" and calls[2].input.expected.description == "Old text")
	print("ok a refocused field saves only on the next leave")
end

do
	local st, calls = fixture(2)
	open_fields(st)
	delete(st, 2)
	leave(st, "description")
	leave(st, "name")
	st.callbacks.reveal = function() end
	st.fields.want = "description"
	Write.focus_wanted(st)
	written(calls[1], direct_id(calls[1]))
	Write.sync_fields(st)
	assert(calls[2].input.fields.name == "renamed" and st.fields.focus == "description",
		"opening a field from Kit cancels only that field's save")
	print("ok a different field still saves after Kit restores the caret")
end

for _, back in { "try", "regex-2" } do
	local st, calls = fixture(2)
	local item = st.model.items[1]
	st.model.by_key[item.key] = nil
	item.kind = "rule"
	item.key = Model.key(item)
	st.model.by_key[item.key], st.selected = 1, item.key
	delete(st, 2)
	Write.load_fields(st, item)
	calls[2].done({ fields = { { key = "condition", value = { "one", "two" }, present = true } } })
	refocus(st, "regex-1")
	Write.key(st, { name = "x", text = "x" })
	if back == "regex-2" then refocus(st, "try") end
	Write.leave_field(st)
	refocus(st, back)
	Write.key(st, { name = "y", text = "y" })
	local before = #calls
	written(calls[1], direct_id(calls[1]))
	Write.sync_fields(st)
	local second = if back == "try" then "two" else "twoy"
	local texts = st.field_drafts[item.key].condition.texts
	assert(#calls == before and st.fields.focus == back and texts[1] == "onex" and texts[2] == second,
		"the whole condition stays a draft while the reader types in " .. back)
	Write.leave_field(st)
	local save = calls[before + 1].input.fields.condition
	assert(save[1] == "onex" and save[2] == second, "leaving the group saves both patterns, not the trial text")
	print("ok returning to " .. back .. " takes back the condition save")
end

-- The reply of a rename, with what the journal keeps of it.
local function renamed_reply(st, id)
	local old = st.model.items[1]
	return { phase = "done", id = id, op = "edit", effect = "hash", surprises = {}, warnings = {}, steps = {},
		before = { projects = {} }, after = { projects = {} }, selection = { { kind = old.kind, path = old.path, name = old.name } },
		renamed = { path = `{bundle.path}/skills/renamed/SKILL.md`, name = "renamed" } }
end

local function renamed_key(st)
	return Model.key({ kind = "skill", path = `{bundle.path}/skills/renamed/SKILL.md`, name = "renamed" })
end

do
	local st, calls = fixture(1)
	local old = st.model.items[1].key
	open_fields(st)
	st.field_drafts[old] = { description = { text = "Typed and not saved" } }
	leave(st, "name")
	local id = direct_id(calls[1])
	-- The CLI wrote, and its reply was lost.
	calls[1].done(nil, "The command ended")
	assert(calls[2].cmd == "recover")
	calls[2].done(renamed_reply(st, id))
	local new = renamed_key(st)
	assert(st.selected == new and st.field_drafts[old] == nil and st.field_drafts[new].description.text == "Typed and not saved",
		"the typed text goes with the item under its new name")
	assert(st.undo.id == id)
	print("ok a rename recovered from the journal keeps the item open with its typed text")
end

do
	local st, calls = fixture(2)
	open_fields(st)
	delete(st, 2)
	leave(st, "name")
	leave(st, "description")
	assert(#calls == 1)
	written(calls[1], direct_id(calls[1]))
	Write.sync_fields(st)
	assert(#calls == 2 and calls[2].input.fields.name == "renamed")
	calls[2].done(renamed_reply(st, direct_id(calls[2])))
	-- The scan shows the item under its new name.
	local item = st.model.items[1]
	st.model.by_key[item.key] = nil
	item.name, item.path = "renamed", `{bundle.path}/skills/renamed/SKILL.md`
	item.key = renamed_key(st)
	st.model.by_key[item.key] = 1
	st.optimistic = nil
	Write.sync_fields(st)
	assert(#calls == 3 and calls[3].cmd == "plan" and calls[3].input.path == item.path
		and calls[3].input.fields.description == "Newer text", "the description left before the rename saves after it")
	print("ok a field waiting to save goes with a renamed item")
end

do
	local st, calls = fixture(3)
	delete(st, 1)
	delete(st, 3)
	written(calls[1], direct_id(calls[1]))
	st.optimistic = nil
	-- The scan drops the first row, so the waiting item moves up.
	local waiting = st.model.items[3]
	st.model.items = { st.model.items[2], waiting }
	st.model.by_key = {}
	for i, item in st.model.items do item.index, st.model.by_key[item.key] = i, i end
	Write.run_cell_queue(st)
	assert(#calls == 2 and calls[2].input.op == "delete" and calls[2].input.path == waiting.path)
	print("ok a waiting Delete takes its own item after a scan moves the rows")
end

do
	local st, calls = fixture(2)
	st.undo = { id = "last", op = "delete" }
	Write.act(st, "kit-w-undo", "last")
	assert(#calls == 1 and calls[1].cmd == "undo")
	delete(st, 2)
	assert(st.cell_queue ~= nil, "a press during Undo waits")
	calls[1].done({ id = "last", phase = "done", refused = "Changed again by edit", code = "undo-refused" }, "Changed again by edit")
	assert(st.cell_queue == nil)
	print("ok a refused Undo drops what waited behind it")
end

do
	local st, calls = fixture(1)
	local draft = { op = "delete", kind = "skill", path = st.model.items[1].path, name = "skill-1" }
	st.write = { consent_retry = draft, consent_direct = true }
	st.recover_id, st.recover_op = "started", "apply"
	Write.restore(st)
	assert(#calls == 1 and calls[1].cmd == "recover" and calls[1].args[1] == "started", "the journal answers before a retry")
	written({ input = draft, done = calls[1].done }, "started")
	assert(#calls == 1 and st.write.consent_retry == nil and st.undo.id == "started")

	st, calls = fixture(1)
	st.write = { consent_retry = draft, consent_direct = true }
	st.recover_id, st.recover_op = "never", "apply"
	Write.restore(st)
	calls[1].done({ missing = true, refused = "No Kit operation" }, "No Kit operation")
	assert(#calls == 2 and calls[2].cmd == "plan" and direct_id(calls[2]) ~= nil and calls[2].input == draft)
	print("ok a consent retry runs again only when the journal holds no write")
end

do
	local st, calls = fixture(2)
	local item = st.model.items[1]
	item.project_denies = { { lift = true, project = "/alpha/one", list = "One" }, { lift = true, project = "/alpha/two", list = "Two" } }
	local function allow(i)
		local value = Write.project_value(st, item, Write.project_lift_value(item.project_denies[i]))
		Write.act(st, "kit-w-project-lift", value, item)
	end
	delete(st, 2)
	allow(1)
	allow(2)
	assert(#st.cell_queue == 2, "each project's Allow waits on its own")
	written(calls[1], direct_id(calls[1]))
	st.optimistic = nil
	Write.run_cell_queue(st)
	assert(calls[2].input.inProjects[1] == "/alpha/one")
	-- A second project's Allow while the first runs is no repeat of it.
	st.cell_queue = nil
	allow(2)
	assert(#st.cell_queue == 1 and st.cell_queue[1].draft.inProjects[1] == "/alpha/two")
	print("ok two projects' Allow of one item both wait")
end

do
	local st, calls = fixture(2)
	local function save_description()
		open_fields(st)
		leave(st, "description")
		return calls[#calls]
	end
	assert(save_description().input.checkLoads == nil)
	calls[1].done(nil, "stop")
	calls[2].done({ missing = true, refused = "No Kit operation" }, "No Kit operation")
	-- omp found a second skill of this name, which Kit's CLI may not see.
	st.model.items[2].name = st.model.items[1].name
	assert(save_description().input.checkLoads == true, "a namesake asks for the full check")
	print("ok a skill with a namesake asks omp to check a new description")
end

do
	-- A refusal ends the field saves that wait too: the text stays in its field, not saved.
	local st, calls = fixture(1)
	open_fields(st)
	st.undo = { id = "last", op = "delete" }
	Write.act(st, "kit-w-undo", "last")
	leave(st, "description")
	calls[1].done({ id = "last", phase = "done", refused = "Changed again by edit", code = "undo-refused" }, "Changed again by edit")
	Write.sync_fields(st)
	-- Kit reads the fields again after the Undo; no save plans.
	assert((calls[2] == nil or calls[2].cmd == "fields") and st.fields.unsaved == nil and st.fields.buffers.description.text == "Newer text",
		"no field saves behind a refusal")
	print("ok a refusal drops a waiting field save and keeps its text")
end

-- The reader goes to the next item, whose fields Kit reads.
local function go_on(st, calls)
	st.selected = st.model.items[2].key
	Write.leave_fields(st)
	Write.sync_fields(st)
	assert(calls[#calls].cmd == "fields" and st.fields.item == st.selected)
	calls[#calls].done({ fields = { { key = "description", value = "Two", present = true } } })
end

do
	local st, calls = fixture(3)
	local focused = 0
	delete(st, 3)
	open_fields(st)
	local sheet, key = st.fields, st.selected
	st.field_drafts[key] = { description = { text = "Newer text", value = "Old text", present = true } }
	leave(st, "description")
	st.fields.buffers.name = typed("skill-1")
	go_on(st, calls)
	assert(#calls == 2 and st.left_fields[1] == sheet, "the save waits behind the next item")
	st.fields.focus = "description"
	st.callbacks.focus = function() focused += 1 end
	written(calls[1], direct_id(calls[1]))
	st.optimistic = nil
	Write.sync_fields(st)
	assert(#calls == 3 and calls[3].input.path == st.model.items[1].path and calls[3].input.fields.description == "Newer text"
		and calls[3].input.expected.description == "Old text", "a field left before the next item saves")
	assert(focused == 0 and st.fields.focus == "description", "the save leaves the caret in the field in use")
	-- Back while it saves: the same fields, with their mark.
	st.selected = key
	Write.sync_fields(st)
	assert(st.fields == sheet and sheet.saving == "description" and st.left_fields == nil)
	written(calls[3], direct_id(calls[3]))
	assert(sheet.saving == nil and sheet.original.description == "Newer text" and st.field_drafts[key] == nil)
	print("ok a waiting field saves after the reader opens another item")
end

do
	-- Two fields wait, the first a rename: the second follows the item to its new name.
	local st, calls = fixture(3)
	delete(st, 3)
	open_fields(st)
	leave(st, "name")
	leave(st, "description")
	go_on(st, calls)
	written(calls[1], direct_id(calls[1]))
	st.optimistic = nil
	Write.sync_fields(st)
	assert(calls[3].input.fields.name == "renamed")
	calls[3].done(renamed_reply(st, direct_id(calls[3])))
	-- The row has the new name before the scan after the write answers.
	local item = st.model.items[1]
	assert(item.name == "renamed" and item.key == renamed_key(st) and st.model.by_key[item.key] == 1)
	st.pending, st.optimistic = "full", nil
	local before = #calls
	Write.sync_fields(st)
	local save
	for i = before + 1, #calls do if calls[i].cmd == "plan" then save = calls[i] end end
	assert(save and save.input.path == item.path and save.input.fields.description == "Newer text")
	written(save, direct_id(save))
	st.optimistic = nil
	Write.sync_fields(st)
	assert(st.left_fields == nil)
	print("ok two fields of an item the reader left both save, across its rename")
end

do
	-- A press that waits behind a rename of its item runs under the new name.
	local st, calls = fixture(2)
	open_fields(st)
	leave(st, "name")
	delete(st, 1)
	calls[1].done(renamed_reply(st, direct_id(calls[1])))
	st.optimistic = nil
	Write.run_cell_queue(st)
	local press = calls[#calls]
	assert(press.input.op == "delete" and press.input.path == st.model.items[1].path and press.input.name == "renamed", "the press follows the rename")
	print("ok a press that waits follows its item's rename")
end

do
	-- After a rename the rows show the old name for a moment: a row opened then gives a second sheet, and after the
	-- rename's Undo both are one item's. Only the newer text saves.
	local st, calls = fixture(3)
	delete(st, 3)
	open_fields(st)
	local key, renamed = st.selected, renamed_key(st)
	leave(st, "description")
	Write.moved(st, key, renamed, "renamed", "skill")
	st.selected = nil
	Write.leave_fields(st)
	open_fields(st)
	st.fields.buffers.name, st.fields.buffers.description = typed("skill-1"), typed("Newest text")
	leave(st, "description")
	Write.moved(st, renamed, key, "skill-1", "skill")
	assert(st.left_fields == nil and #st.fields.unsaved == 1, "one item has one sheet")
	go_on(st, calls)
	written(calls[1], direct_id(calls[1]))
	st.optimistic = nil
	Write.sync_fields(st)
	written(calls[#calls], direct_id(calls[#calls]))
	st.optimistic = nil
	Write.sync_fields(st)
	local saves = {}
	for _, call in calls do if call.cmd == "plan" and call.input.op == "edit" then table.insert(saves, call.input.fields.description) end end
	assert(#saves == 1 and saves[1] == "Newest text", "an older text never saves after a newer one")
	print("ok two sheets of one item become one, with the newer text")
end

for _, case in { "saves", "a sheet", "a refusal" } do
	local st, calls = fixture(3)
	local rule = st.model.items[1]
	delete(st, 3)
	st.selected = rule.key
	st.fields = { item = rule.key, rule = true, order = {}, conditions = {}, original_conditions = {}, errors = {}, lists = {}, buffers = {},
		original = {}, values = { alwaysApply = false }, presence = { alwaysApply = false }, writes = 0 }
	Write.act(st, "kit-w-always", "on", rule)
	assert(st.fields.always_queued == true)
	go_on(st, calls)
	if case == "a sheet" then Write.drop_waiting(st) end
	written(calls[1], direct_id(calls[1]))
	st.optimistic = nil
	Write.sync_fields(st)
	local save = calls[#calls]
	if case == "a sheet" then assert(save.cmd ~= "plan")
	else
		assert(save.cmd == "plan" and save.input.path == rule.path and save.input.fields.alwaysApply == true)
		if case == "a refusal" then save.done({ refused = "No", field = "alwaysApply" }, "No") else written(save, direct_id(save)) end
	end
	local draft = st.field_drafts[rule.key]
	assert((draft and draft.alwaysApply and draft.alwaysApply.on) == (if case == "saves" then nil else true), "a switch that did not save says so")
	print("ok Always pressed before the next item: " .. case)
end

do
	-- The first rename writes `name` into the file: the second rename, typed meanwhile, expects it there.
	local st, calls = fixture(1)
	open_fields(st)
	st.fields.presence.name = false
	leave(st, "name")
	st.fields.buffers.name = typed("again")
	leave(st, "name")
	calls[1].done(renamed_reply(st, direct_id(calls[1])))
	local item = st.model.items[1]
	st.model.by_key[item.key] = nil
	item.name, item.path = "renamed", `{bundle.path}/skills/renamed/SKILL.md`
	item.key = renamed_key(st)
	st.model.by_key[item.key], st.optimistic = 1, nil
	Write.sync_fields(st)
	assert(calls[2].input.fields.name == "again" and calls[2].input.expectedPresent.name == true
		and calls[2].input.expected.name == "renamed")
	print("ok a rename waiting behind a rename expects the name the first one wrote")
end

do
	-- Turn on and a description save are two gestures: the save's flight neither takes the button nor drops the press.
	local WriteView = require("../spheres/lib/kit_write_view")
	local st, calls = fixture(1)
	local item = st.model.items[1]
	item.disabled = true
	open_fields(st)
	leave(st, "description")
	local function button(key, _, act)
		return { p = { key = key, class = "", attrs = {}, actions = if act then { click = act } else nil }, c = {} }
	end
	local turn_on = WriteView.verbs(st, item, button, false, false)[1]
	assert(turn_on.p.key == "fix" and turn_on.p.actions ~= nil and turn_on.p.attrs["aria-disabled"] == nil, "Turn on stays a button")
	Write.act(st, "kit-w-on", nil, item)
	assert(st.cell_queue and #st.cell_queue == 1, "Turn on waits behind the save")
	written(calls[1], direct_id(calls[1]))
	st.optimistic = nil
	Write.run_cell_queue(st)
	assert(#calls == 2 and calls[2].input.fields.enabled ~= nil)
	-- While Turn on itself runs, its button takes no second press.
	assert(WriteView.verbs(st, item, button, false, false)[1].p.actions == nil)
	print("ok Turn on waits behind another edit of the same item")
end

-- A name typed while a rename runs follows the item through every end of the rename and of its Undo: it sits
-- under the name the file has, and its save expects that name.
do
	local function reply(st, extra)
		local out = renamed_reply(st, extra.id)
		out.selection = { { kind = "skill", path = `{bundle.path}/skills/skill-1/SKILL.md`, name = "skill-1" } }
		for key, value in extra do out[key] = value end
		return out
	end
	-- The inverse's journal names the rename that it takes back (`op` counts how often).
	local function undone(st, id, parent) return reply(st, { id = id, parent = parent, op = "undo-edit" }) end
	local function renaming()
		local st, calls = fixture(1)
		st.project_drafts = {}
		open_fields(st)
		leave(st, "name")
		local old = st.model.items[1].key
		st.field_drafts[old] = { name = { text = "go-again", value = "skill-1", present = true } }
		st.project_drafts[old] = "/typed"
		return st, calls, direct_id(calls[1]), old
	end
	local function renamed()
		local st, calls, id, old = renaming()
		calls[#calls].done(reply(st, { id = id }))
		return st, calls, id, old
	end
	local function reload(st) st.write, st.write_busy, st.fields, st.optimistic, st.recovery = {}, nil, nil, nil, nil end
	local function last(calls, cmd)
		assert(calls[#calls].cmd == cmd, `expected {cmd}, got {calls[#calls].cmd}`)
		return calls[#calls]
	end
	local function pending(st, id, extra)
		local out = reply(st, { id = id, phase = "pending", actions = { "finish", "put-back" } })
		for key, value in extra or {} do out[key] = value end
		return out
	end
	local function recovered_undo(st, calls, id, choice)
		last(calls, "recover").done(reply(st, { id = id, undo = "u1" }))
		last(calls, "recover").done(pending(st, "u1", { parent = id, op = "undo-edit" }))
		Write.act(st, "kit-w-recover-choice", choice)
	end

	local cases = {
		{ "the direct reply", "new", function()
			return renamed()
		end },
		{ "Apply", "new", function()
			local st, calls, id, old = renaming()
			calls[1].done(reply(st, { id = id, phase = "planned", effect = "hash", surprises = { "Loses one" } }))
			Write.act(st, "kit-w-apply", id .. ":hash")
			last(calls, "apply").done(reply(st, { id = id }))
			return st, calls, id, old
		end },
		{ "Recover, finish", "new", function()
			local st, calls, id, old = renaming()
			calls[1].done(nil, "The command ended")
			last(calls, "recover").done(pending(st, id))
			Write.act(st, "kit-w-recover-choice", "finish")
			last(calls, "recover").done(reply(st, { id = id }))
			return st, calls, id, old
		end },
		{ "Recover, put back", "old", function()
			local st, calls, id, old = renaming()
			calls[1].done(nil, "The command ended")
			last(calls, "recover").done(pending(st, id))
			Write.act(st, "kit-w-recover-choice", "put-back")
			last(calls, "recover").done(undone(st, "u1", id))
			return st, calls, id, old
		end },
		{ "a reload during the rename", "new", function()
			local st, calls, id, old = renaming()
			reload(st)
			Write.restore(st)
			last(calls, "recover").done(reply(st, { id = id }))
			return st, calls, id, old
		end },
		{ "Undo", "old", function()
			local st, calls, id, old = renamed()
			Write.act(st, "kit-w-undo", id)
			last(calls, "undo").done(undone(st, "u1", id))
			return st, calls, id, old
		end },
		{ "an exact Undo", "old", function()
			local st, calls, id, old = renamed()
			Write.undo_source(st, id, nil, true)
			last(calls, "undo").done(undone(st, "u1", id))
			return st, calls, id, old
		end },
		{ "Undo from Recent changes, after a later change", "old", function()
			local st, calls, id, old = renamed()
			st.undo = { id = "later", op = "delete" }
			st.history = { entries = { { id = id, op = "edit", at = 1 } } }
			Write.act(st, "kit-w-history-undo", id)
			last(calls, "undo").done(undone(st, "u1", id))
			return st, calls, id, old
		end },
		{ "a recovered Undo, finish", "old", function()
			local st, calls, id, old = renamed()
			Write.act(st, "kit-w-undo", id)
			last(calls, "undo").done(nil, "The command ended")
			Write.restore(st)
			recovered_undo(st, calls, id, "finish")
			last(calls, "recover").done(undone(st, "u1", id))
			return st, calls, id, old
		end },
		{ "a recovered Undo, put back", "new", function()
			local st, calls, id, old = renamed()
			Write.act(st, "kit-w-undo", id)
			last(calls, "undo").done(nil, "The command ended")
			Write.restore(st)
			recovered_undo(st, calls, id, "put-back")
			last(calls, "recover").done(reply(st, { id = "r1", parent = "u1", op = "undo-undo-edit" }))
			return st, calls, id, old
		end },
		{ "a reload during the Undo", "old", function()
			local st, calls, id, old = renamed()
			Write.act(st, "kit-w-undo", id)
			reload(st)
			Write.restore(st)
			last(calls, "recover").done(reply(st, { id = id, undo = "u1" }))
			last(calls, "recover").done(undone(st, "u1", id))
			return st, calls, id, old
		end },
	}

	for _, case in cases do
		local label, expected, run = case[1], case[2], case[3]
		local st, calls, _, old = run()
		local new = renamed_key(st)
		local key, other = if expected == "new" then new else old, if expected == "new" then old else new
		local typed = st.field_drafts[key] and st.field_drafts[key].name
		assert(typed and typed.text == "go-again" and st.field_drafts[other] == nil, `{label}: the typed name follows the item`)
		assert(st.project_drafts[key] == "/typed" and st.project_drafts[other] == nil, `{label}: the typed folder follows it`)
		-- The scan shows what is on disk; the item opens, and the typed name saves.
		local disk = if expected == "new" then "renamed" else "skill-1"
		local item = st.model.items[1]
		item.name, item.path, item.key = disk, `{bundle.path}/skills/{disk}/SKILL.md`, key
		table.clear(st.model.by_key)
		st.model.by_key[key] = 1
		reload(st)
		st.recover_id, st.recover_op, st.selected = nil, nil, key
		Write.sync_fields(st)
		last(calls, "fields").done({ fields = { { key = "name", value = disk, present = true },
			{ key = "description", value = "Old text", present = true } } })
		assert(st.fields.buffers.name.text == "go-again", `{label}: the field shows the typed name`)
		st.fields.focus = "name"
		Write.leave_field(st)
		local save = last(calls, "plan").input
		assert(save.expected.name == disk and save.expectedPresent.name == true and save.fields.name == "go-again",
			`{label}: the save expects {disk}, got {save.expected.name}`)
		print(`ok a typed name after {label}`)
	end

	-- Another window undid the rename, and other items have both names now: this Undo changes nothing.
	do
		local st, calls, id, old = renamed()
		local new = renamed_key(st)
		st.project_drafts[old] = "/first"
		Write.act(st, "kit-w-undo", id)
		last(calls, "undo").done(reply(st, { id = id, phase = "undone", undo = "u1" }))
		assert(st.project_drafts[old] == "/first" and st.project_drafts[new] == "/typed" and st.field_drafts[new].name.text == "go-again",
			"an Undo that changes nothing moves no typed text")
		print("ok an Undo that another window ran moves no typed text")
	end

	-- An MCP server's name is its key: the text typed for it after a rename stays, and the next read gives what it expects.
	do
		local st = fixture(1)
		st.project_drafts = {}
		st.field_drafts = { a = { name = { text = "c", value = nil, present = false } } }
		Write.moved(st, "a", "b", "b", "mcp")
		local draft = st.field_drafts.b and st.field_drafts.b.name
		assert(draft and draft.text == "c" and draft.rebase and st.field_drafts.a == nil, "a second MCP name stays after the first one saves")
		Write.moved(st, "b", "c", "c", "mcp")
		assert(st.field_drafts.c == nil and st.field_drafts.b == nil, "a saved MCP name leaves no draft")
		print("ok a second name for an MCP server stays")
		st.field_drafts = { a = { name = { text = "one", value = "a", present = true } }, b = { name = { text = "two", value = "b", present = true } } }
		st.project_drafts = { a = "/one", b = "/two" }
		Write.moved(st, "b", "a", "a", "skill")
		assert(st.field_drafts.a.name.text == "one" and st.field_drafts.a.name.value == "a" and st.field_drafts.b.name.text == "two"
			and st.project_drafts.a == "/one" and st.project_drafts.b == "/two", "typed text never replaces what waits for another item")
		print("ok typed text never replaces another item's")
	end
end


do
	local function buffer(text)
		local buf = { text = "", cursor = 0 }
		Edit.set(buf, text)
		return buf
	end
	-- A New bundle draft set aside in the foot.
	local function set_aside_draft()
		local st, calls = fixture(1)
		local parked = { kind = "new-bundle", buffers = { name = buffer("Demos") }, order = { "name" },
			original = { name = "" }, spheres = {} }
		st.drafts, st.write = {}, { parked = parked }
		return st, calls, parked
	end
	local function save_description(st, from, to)
		local item = st.model.items[1]
		st.fields = { item = item.key, order = { "description" }, conditions = {}, errors = {}, lists = {},
			buffers = { description = buffer(to) }, original = { description = from }, values = { description = from },
			presence = { description = true } }
		st.selected = item.key
		assert(Write.commit_field(st, "description"))
	end
	local function surprised(call)
		call.done({ phase = "planned", id = direct_id(call), effect = "hash", op = "edit", surprises = { "Codex loses it" },
			selection = { call.input }, warnings = {}, steps = {}, before = { projects = {} }, after = { projects = {} } })
	end

	local st, calls, parked = set_aside_draft()
	save_description(st, "old", "new")
	written(calls[1], direct_id(calls[1]))
	assert(st.write.parked == parked, "a field save keeps the draft that was set aside")
	print("ok a field save keeps the parked draft")

	st, calls, parked = set_aside_draft()
	save_description(st, "old", "new")
	surprised(calls[1])
	local id = st.write.plan.id
	Write.act(st, "kit-w-apply", id .. ":hash")
	assert(#calls == 2 and calls[2].cmd == "apply" and calls[2].args[1] == id, "Apply works beside a parked draft")
	written({ input = calls[1].input, done = calls[2].done }, id)
	assert(st.write.parked == parked)

	st, calls, parked = set_aside_draft()
	save_description(st, "old", "new")
	surprised(calls[1])
	Write.act(st, "kit-w-clear")
	assert(st.write.plan == nil and st.write.request == nil and st.write.parked == parked, "Cancel takes the plan alone")
	print("ok a surprise beside a parked draft can be applied and cancelled")

	st, calls, parked = set_aside_draft()
	assert(Write.secret_move(st, { path = "/omp/mcp.json", server = "one", ["in"] = "env", key = "TOKEN", line = 1 }))
	calls[1].done({ draft = { op = "secret-move", id = "secret" } })
	assert(st.write.plan.id == "secret" and st.write.parked == parked)
	print("ok Move to secrets keeps the parked draft")

	st, calls = fixture(1)
	delete(st, 1)
	Write.local_change(st, "Dismiss skill-1", {})
	written(calls[1], direct_id(calls[1]))
	assert(st.local_undo and st.local_undo.what == "Dismiss skill-1", "a set-aside made during a write keeps its Undo")

	st, calls = fixture(1)
	Write.local_change(st, "Dismiss skill-1", {})
	delete(st, 1)
	written(calls[1], direct_id(calls[1]))
	assert(st.local_undo == nil, "a later change still takes an older set-aside's Undo")

	-- The same while the gesture takes the last change back with its Undo.
	for _, older in { false, true } do
		st, calls = fixture(1)
		local item = st.model.items[1]
		st.undo = { id = "last", op = "edit", gesture = { name = item.name, kind = item.kind, path = item.path,
			fields = { description = true }, before = { description = "old" }, after = { description = "new" } } }
		if older then Write.local_change(st, "Dismiss skill-1", {}) end
		save_description(st, "new", "old")
		assert(calls[1].cmd == "undo")
		if not older then Write.local_change(st, "Dismiss skill-1", {}) end
		calls[1].done({ id = "last", phase = "undone" })
		assert((st.local_undo ~= nil) == not older, "an exact Undo keeps only a newer set-aside")
	end
	print("ok only a set-aside older than the write loses its Undo")
end

do
	local function buffer(text)
		local buf = { text = "", cursor = 0 }
		Edit.set(buf, text)
		return buf
	end
	local function bundle_draft(name)
		return { kind = "new-bundle", buffers = { name = buffer(name) }, order = { "name" }, original = { name = "" }, spheres = {} }
	end
	local function save_description(st)
		local item = st.model.items[1]
		st.fields = { item = item.key, order = { "description" }, conditions = {}, errors = {}, lists = {},
			buffers = { description = buffer("new") }, original = { description = "old" }, values = { description = "old" },
			presence = { description = true } }
		st.selected = item.key
		assert(Write.commit_field(st, "description"))
	end

	local st, calls = fixture(1)
	local parked = bundle_draft("Demos")
	st.drafts, st.write = {}, { parked = parked }
	save_description(st)
	delete(st, 1)
	written(calls[1], direct_id(calls[1]))
	st.optimistic = nil
	Write.run_cell_queue(st)
	assert(#calls == 2 and calls[2].input.op == "delete" and st.write.parked == parked, "a waiting Delete runs beside a parked draft")
	print("ok a waiting Delete runs beside a parked draft")

	-- Always pressed behind a write, on the open rule and on one the reader left.
	for _, left in { false, true } do
		st, calls = fixture(1)
		local item = st.model.items[1]
		item.kind = "rule"
		item.key = Model.key(item)
		st.model.by_key = { [item.key] = 1 }
		st.drafts, st.write = {}, { parked = parked }
		local sheet = { item = item.key, rule = true, order = {}, conditions = {}, errors = {}, lists = {}, buffers = {},
			original = {}, values = { alwaysApply = false }, presence = {}, always_queued = true }
		if left then st.left_fields = { sheet } else st.fields, st.selected = sheet, item.key end
		st.model.columns, st.writes = {}, 0
		Write.sync_fields(st)
		assert(#calls >= 1 and calls[#calls].cmd == "plan" and calls[#calls].input.fields.alwaysApply == true
			and st.write.parked == parked, "a waiting Always runs beside a parked draft")
	end
	print("ok a waiting Always runs beside a parked draft")

	-- A second typed form closed over a parked draft keeps the first one.
	st = fixture(1)
	local other = bundle_draft("Folder")
	other.kind = "init-existing"
	st.drafts, st.write = {}, { parked = parked, form = other }
	Write.act(st, "kit-w-close")
	assert(st.write.parked == other and st.drafts["new-bundle"] == parked, "the replaced draft waits for its sheet")
	print("ok a second typed form keeps the parked draft")
end
