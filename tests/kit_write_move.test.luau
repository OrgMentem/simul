--!nonstrict
local U = require("../spheres/lib/view_ui")
local Write = require("../spheres/lib/kit_write")
local View = require("../spheres/lib/kit_write_view")

local learned = { kind = "learned", path = "/omp/managed-skills", label = "Learned" }
local source = { kind = "sphere", path = "/alpha/.agents", label = "Alpha" }
local target = { kind = "sphere", path = "/beta/.agents", label = "Beta" }
local shelf = { kind = "shelf", path = "/home/shelf", label = "Shelf" }
local global = { kind = "global", path = "/omp", label = "Global" }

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
			bundles = { learned, source, target, shelf, global }, home = "/home", items = items, by_key = by_key,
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
	Write.act(st, "kit-w-target", shelf.path)
	assert(#calls == 0 and st.write.form.kind == "move")
	Write.act(st, "kit-w-target", target.path)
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
Write.act(regular, "kit-w-target", shelf.path)
assert(regular_calls[1].input.op == "remove" and regular_calls[1].input.destination == shelf.path)
print("ok ordinary picks can still move to the Shelf")

local deletes, delete_calls = fixture({ 4, 5 })
local trash = text(View.bar(deletes, button), "Delete").p.actions.click
local token = trash:match("=(.*)$")
Write.act(deletes, "kit-w-pick", nil, deletes.model.items[1])
assert(not text(View.bar(deletes, button), "Delete"))
Write.act(deletes, "kit-w-picks-delete", Write.pick_token(deletes, Write.picks(deletes)))
assert(#delete_calls == 0)
Write.act(deletes, "kit-w-pick", nil, deletes.model.items[1])
Write.act(deletes, "kit-w-picks-delete", "old:" .. token)
assert(#delete_calls == 0)
Write.act(deletes, "kit-w-picks-delete", token)
assert(delete_calls[1].input.op == "delete" and #delete_calls[1].input.items == 2)
print("ok bulk Delete requires a current selection of only Shelf items")

local permission = fixture({})
permission.undo = { op = "consent", target = "/home/target", receipt = "permission-receipt" }
permission.write.error = "Another owner manages this file"
local bar = View.bar(permission, button)
assert(text(bar, "Folder permission · ~/target"))
assert(text(bar, "Undo").p.actions.click == "kit-w-undo=permission-receipt")
print("ok the permission receipt does not claim that Kit can change the folder")

-- A phone's foot: one line, a short path whole and a long path by its last two folders.
local phone = fixture({})
phone.phone = true
phone.undo = { op = "consent", target = "/home/target", receipt = "permission-receipt" }
local line, slim = View.bar(phone, button)
assert(slim == true and text(line, "Folder permission · ~/target") and text(line, "Keep"))
phone.undo.target = "/home/a/b/c/skills"
assert(text(View.bar(phone, button), "Folder permission · …/c/skills"))
-- An item's sheet has the room for the whole path.
local sheet_line, sheet_slim = View.bar(phone, button, true)
assert(not sheet_slim and text(sheet_line, "Folder permission · ~/a/b/c/skills"))
-- A request with no plan yet holds Cancel draft: not the line that Find may hide.
phone.write.request = { op = "move" }
local busy_line, busy_slim = View.bar(phone, button)
assert(not busy_slim and text(busy_line, "Folder permission · ~/a/b/c/skills"))
print("ok a phone's Undo line is one line only in the foot, with nothing else in the bar")
