--!nonstrict
local U = require("../spheres/lib/view_ui")
local Write = require("../spheres/lib/kit_write")
local View = require("../spheres/lib/kit_write_view")

local learned = { kind = "learned", path = "/omp/managed-skills", label = "Learned" }
local source = { kind = "sphere", path = "/alpha/.agents", label = "Alpha" }
local target = { kind = "sphere", path = "/beta/.agents", label = "Beta" }
local shelf = { kind = "shelf", path = "/home/shelf", label = "Shelf" }
local global = { kind = "global", path = "/omp", label = "Global" }

-- Taps the Move sheet's row for a folder, as drawn now.
local function move_to(st, path)
	for _, row in Write.choices(st, st.write.form) do
		local value = row.act and row.act:match("^kit%-w%-target=(.*)$")
		if value and value:match("\31(.*)$") == path then Write.act(st, "kit-w-target", value) end
	end
end

local function fixture(picked)
	local items, by_key = {}, {}
	for i, group in { learned, learned, source, shelf, shelf, source } do
		local name = "skill-" .. i
		local folder = group.path .. (if group.kind == "learned" then "/" else "/skills/")
		items[i] = { key = name, index = i, kind = "skill", name = name, group = group, path = folder .. name .. "/SKILL.md" }
		by_key[name] = i
	end
	local keys = {}
	for _, i in picked do table.insert(keys, items[i].key) end
	local calls = {}
	local st = {
		stamp = 3, visit = 0, writes = 0, active = true, model = {
			columns = {}, bundles = { learned, source, target, shelf, global }, home = "/home", items = items, by_key = by_key,
		},
		callbacks = { focus = function() end, render = function() end },
		write = { picked = keys }, write_scan = function() end,
		write_cli = function(cmd, args, input, done)
			table.insert(calls, { cmd = cmd, args = args, input = input })
			if cmd == "plan" then
				done({ phase = "planned", id = "draft", effect = "hash", op = input.op, selection = input.items or { input },
					destination = input.destination, warnings = {}, steps = {}, before = { projects = {} }, after = { projects = {} } })
			else done({ phase = "done", id = "draft", op = "move" }) end
		end,
	}
	return st, calls
end

local function button(key, label, act)
	return U.el("button", { key = key, text = label, actions = { click = act } })
end

local function text(node, value)
	if node.p and node.p.text == value then return node end
	for _, child in node.c or {} do
		local found = text(child, value)
		if found then return found end
	end
	return nil
end

for _, selection in { { 1, 2 }, { 1, 3 } } do
	local st, calls = fixture(selection)
	Write.act(st, "kit-w-picks-move")
	assert(st.write.form.kind == "move" and #calls == 0)
	local choices = {}
	for _, row in Write.choices(st, st.write.form) do choices[row.text] = row.act or "Current" end
	assert(not choices.Learned and not choices.Shelf and choices.Global and choices.Beta)
	if selection[2] == 3 then assert(choices.Alpha == "Current") end
	move_to(st, shelf.path)
	assert(#calls == 0 and st.write.form.kind == "move")
	move_to(st, target.path)
	local req = calls[1].input
	assert(req.op == "move" and req.destination == target.path and #req.items == 2)
	assert(req.items[1].path == st.model.items[selection[1]].path and req.items[2].path == st.model.items[selection[2]].path)
	local bar = View.bar(st, button)
	assert(text(bar, "Move · 2 items → Beta"))
	assert(text(bar, "Apply").p.actions.click == "kit-w-apply=draft:hash")
	Write.act(st, "kit-w-apply", "draft:old")
	assert(#calls == 1)
	Write.act(st, "kit-w-apply", "draft:hash")
	assert(calls[2].cmd == "apply" and calls[2].args[1] == "draft" and calls[2].args[2] == "hash")
end
print("ok Learned and mixed picks share a Move draft and require the reviewed effect")

local regular, regular_calls = fixture({ 3, 6 })
Write.act(regular, "kit-w-picks-move")
move_to(regular, shelf.path)
assert(regular_calls[1].input.op == "remove" and regular_calls[1].input.destination == shelf.path)
print("ok ordinary picks can still move to the Shelf")

local deletes, delete_calls = fixture({ 3, 4, 1 })
local trash = text(View.bar(deletes, button), "Delete").p.actions.click
local token = trash:match("=(.*)$")
Write.act(deletes, "kit-w-pick", nil, deletes.model.items[1])
Write.act(deletes, "kit-w-picks-delete", token)
assert(#delete_calls == 0)
Write.act(deletes, "kit-w-pick", nil, deletes.model.items[1])
Write.act(deletes, "kit-w-picks-delete", "old:" .. token)
assert(#delete_calls == 0)
Write.act(deletes, "kit-w-picks-delete", token)
assert(delete_calls[1].input.op == "delete" and #delete_calls[1].input.items == 3 and #delete_calls == 1)
-- The picks wait with their draft: Cancel draft (esc, the phone's pull) leaves them for another verb.
assert(deletes.write.picked and #deletes.write.picked == 3)
print("ok bulk Delete requires current picks and accepts a mix of Shelf, Learned and bundle items")
Write.act(deletes, "kit-w-clear")
assert(deletes.write.plan == nil and deletes.write.request == nil and #deletes.write.picked == 3)
Write.act(deletes, "kit-w-clear")
assert(deletes.write.picked == nil)
print("ok Cancel draft keeps the picks, and Clear picks then drops them")

local closing, closing_calls = fixture({ 1, 3 })
Write.act(closing, "kit-w-picks-move")
Write.act(closing, "kit-w-close")
assert(closing.write.form == nil and #closing.write.picked == 2 and #closing_calls == 0)
Write.act(closing, "kit-w-picks-move")
move_to(closing, target.path)
Write.act(closing, "kit-w-apply", "draft:hash")
assert(closing_calls[2].cmd == "apply" and closing.write.picked == nil)
print("ok closing the Move sheet keeps the picks, and they go once their move applies")

local permission = fixture({})
permission.undo = { op = "consent", target = "/home/target", receipt = "permission-receipt" }
permission.write.error = "Another owner manages this file"
local bar = View.bar(permission, button)
assert(text(bar, "Folder permission · ~/target"))
assert(text(bar, "Undo").p.actions.click == "kit-w-undo=permission-receipt")
print("ok the permission receipt does not claim that Kit can change the folder")

-- A change that only waits for Undo is one line, which a phone draws slim
-- (kit.css); it keeps the whole path, and a phone ends it with an ellipsis.
local phone = fixture({})
phone.undo = { op = "consent", target = "/home/a/b/c/skills", receipt = "permission-receipt" }
local line, slim = View.bar(phone, button)
assert(slim == true and text(line, "Folder permission · ~/a/b/c/skills") and not text(line, "Keep"))
-- A request with no plan yet holds Cancel draft: not the line that Find may hide.
phone.write.request = { op = "move" }
local busy_line, busy_slim = View.bar(phone, button)
assert(not busy_slim and text(busy_line, "Folder permission · ~/a/b/c/skills"))
print("ok an Undo line is slim only with nothing else in the bar")

-- Projects that share an item change or a reason share one line. A project with one row
-- from omp's check and one estimate shows no count line; omp's note on providers shows none.
local function project(path, count, checked, unchecked)
	return { path = path, count = count, tokens = count * 10, checked = checked, unchecked = unchecked }
end
local providers = "Executable providers are not checked"
local reason = "A project source links to the changed files; its planned files are unchecked"
local function draft_bar(paths, extra_after)
	local st = fixture({})
	local before, after, changes = {}, {}, {}
	for _, path in paths do
		table.insert(before, project(path, 5, true, providers))
		table.insert(after, project(path, 4, true, providers))
		table.insert(changes, { project = path, items = { { kind = "skill", name = "x", path = "/a/skills/x/SKILL.md", before = "on", after = "not present" } } })
	end
	table.insert(before, project("/home/d", 5, true, providers))
	table.insert(after, extra_after)
	table.insert(changes, { project = "/home/d", estimate = true, items = { { kind = "mcp", name = "x", path = "/a/mcp.json", before = "disabled in file", after = "not present" } } })
	st.write.request = { op = "remove" }
	st.write.plan = { id = "draft", effect = "hash", op = "remove", selection = { { name = "x" } }, destination = shelf.path,
		warnings = {}, steps = {}, before = { projects = before }, after = { projects = after }, changes = changes }
	return View.bar(st, button), st
end
local function has_text(node, pattern)
	if node.p and type(node.p.text) == "string" and node.p.text:find(pattern, 1, true) then return true end
	for _, child in node.c or {} do if has_text(child, pattern) then return true end end
	return false
end
local grouped = draft_bar({ "/home/a", "/home/b", "/home/c" }, project("/home/d", 6, nil, reason))
assert(text(grouped, "3 projects · x: on → not present"))
assert(text(grouped, "~/d · Estimate · x: disabled in file → not present"))
assert(text(grouped, "~/d · Not checked after the change: " .. reason))
assert(text(grouped, "~/a: 5 → 4 items · ≈50 → ≈40 tokens"))
assert(not has_text(grouped, "~/d: ") and not has_text(grouped, providers) and not text(grouped, "Details"))
local many, many_st = draft_bar({ "/home/a", "/home/b", "/home/c", "/home/e" }, project("/home/d", 6, nil, reason))
assert(text(many, "4 projects · x: on → not present") and text(many, "Details") and not has_text(many, "5 → 4 items"))
many_st.write.details = true
assert(text(View.bar(many_st, button), "~/e: 5 → 4 items · ≈50 → ≈40 tokens"))
print("ok a draft shares lines across projects and compares counts of one kind of check")

-- A draft with no surprise applies at once, and the line beside Undo names who loses the items.
local function direct_fixture(picked, plan_extra)
	local st, calls = fixture(picked)
	st.write_cli = function(cmd, args, input, done)
		table.insert(calls, { cmd = cmd, args = args, input = input })
		if cmd == "plan" or cmd == "move-learned" then
			local raw = { phase = "planned", id = "draft", effect = "hash", op = if cmd == "plan" then input.op else "file-in",
				selection = if cmd == "plan" then input.items or { input } else { st.model.items[1] },
				destination = if cmd == "plan" then input.destination else target.path, warnings = {}, steps = {},
				before = { projects = {} }, after = { projects = {} }, surprises = {} }
			for key, value in plan_extra do raw[key] = value end
			done(raw)
		else done({ phase = "done", id = "draft", op = calls[#calls - 1].input and calls[#calls - 1].input.op or "file-in" }) end
	end
	return st, calls
end

local lose = { loses = { { sphere = "web", items = 2 }, { sphere = "ops", items = 2 } } }
local moving, moving_calls = direct_fixture({ 3, 6 }, lose)
Write.act(moving, "kit-w-picks-move")
move_to(moving, target.path)
assert(moving_calls[2] and moving_calls[2].cmd == "apply" and moving.write.plan == nil)
assert(moving.undo.what == "Move · 2 items → Beta · web, ops lose them", moving.undo.what)
assert(View.undo_line(moving) == moving.undo.what)

local gone, gone_calls = direct_fixture({ 3, 6 }, lose)
local delete_token = text(View.bar(gone, button), "Delete").p.actions.click:match("=(.*)$")
Write.act(gone, "kit-w-picks-delete", delete_token)
assert(gone_calls[2] and gone_calls[2].cmd == "apply")
assert(gone.undo.what == "Deleted 2 items · web, ops lose them", gone.undo.what)
print("ok picks Move and Delete with no surprise apply at once and name who loses them")

local filed, filed_calls = direct_fixture({}, { loses = { { sphere = "web", items = 1 } }, lostReach = { "web", "Other" }, shadowing = {} })
Write.propose_learned(filed, { skill = "skill-1", sphere = "beta" })
assert(filed_calls[1].cmd == "move-learned" and filed_calls[2] and filed_calls[2].cmd == "apply")
assert(filed.undo.what == "Move · skill-1 → Beta · web loses it", filed.undo.what)
print("ok a learned Move with no surprise applies at once")

local held, held_calls = direct_fixture({ 3, 6 }, { surprises = { "c: another skill named skill-3 loads there" } })
Write.act(held, "kit-w-picks-move")
move_to(held, target.path)
assert(#held_calls == 1 and held.write.plan and #held.write.picked == 2)
print("ok a surprise keeps the picks' draft")

-- Moving an item back to the bundle it came from takes the move back: its Undo, not a new plan.
do
	local st, calls = fixture({})
	st.active = true
	st.write_cli = function(cmd, args, input, done)
		table.insert(calls, { cmd = cmd, args = args, input = input })
		if cmd == "plan" then
			done({ phase = "planned", id = "moved", effect = "hash", op = input.op, surprises = {}, selection = { input },
				destination = input.destination, warnings = {}, steps = {}, before = { projects = {} }, after = { projects = {} } })
		else done({ phase = "done", id = "moved", op = "move" }) end
	end
	local Model = require("../spheres/lib/kit_model")
	local item = st.model.items[3]
	local function found() st.model.by_key[Model.key(item)] = 3 end
	found()
	Write.act(st, "kit-w-move", nil, item)
	move_to(st, target.path)
	assert(calls[#calls].cmd == "apply" and st.undo.id == "moved")
	-- The scan after the move finds the item in Beta.
	item.group = target
	item.path = target.path .. "/skills/" .. item.name .. "/SKILL.md"
	found()
	st.write = {}
	Write.act(st, "kit-w-move", nil, item)
	move_to(st, source.path)
	local last = calls[#calls]
	assert(last.cmd == "undo" and last.args[1] == "moved" and table.find(last.args, "--if-exact") and st.undo == nil)
	-- Moving it on to Global is a new change.
	item.group, item.path = source, source.path .. "/skills/" .. item.name .. "/SKILL.md"
	found()
	st.write = {}
	Write.act(st, "kit-w-move", nil, item)
	move_to(st, global.path)
	assert(calls[#calls].cmd == "apply")
	print("ok Move back to the bundle it came from runs the move's Undo")
end

-- A destination captured from the sheet of other picks, or before a rescan, moves nothing.
do
	local st, calls = fixture({ 3, 6 })
	local function captured()
		for _, row in Write.choices(st, st.write.form) do
			if row.text == "Beta" then return row.act:match("^kit%-w%-target=(.*)$") end
		end
	end
	Write.act(st, "kit-w-picks-move")
	local old = captured()
	Write.act(st, "kit-w-close")
	st.write = { picked = { "skill-3", "skill-6" } }
	Write.act(st, "kit-w-picks-move")
	Write.act(st, "kit-w-target", old)
	assert(#calls == 0, "a stale destination planned a move")
	old = captured()
	st.stamp += 1
	Write.act(st, "kit-w-target", old)
	assert(#calls == 0, "a destination from before a rescan planned a move")
	Write.act(st, "kit-w-target", captured())
	assert(calls[1].input.destination == target.path)
	print("ok a Move destination is bound to the sheet and scan that drew it")
end
