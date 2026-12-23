--!nonstrict
-- A direct gesture as one call: the ID saved before it, a CLI that does not know it, a call with no answer, and
-- the presses that wait behind a write.
local Edit = require("../spheres/lib/textedit")
local Model = require("../spheres/lib/kit_model")
local Write = require("../spheres/lib/kit_write")

local bundle = { kind = "sphere", path = "/alpha/.agents", label = "Alpha" }

local function fixture(count)
	local items, by_key = {}, {}
	for i = 1, count do
		local item = { index = i, kind = "skill", name = "skill-" .. i, group = bundle, path = `{bundle.path}/skills/skill-{i}/SKILL.md` }
		item.key = Model.key(item)
		items[i], by_key[item.key] = item, i
	end
	local calls, saved, clock = {}, {}, { at = 0 }
	local st
	st = {
		stamp = 3, visit = 0, writes = 0, active = true, field_drafts = {},
		model = { columns = {}, bundles = { bundle }, home = "/home", items = items, by_key = by_key },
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
