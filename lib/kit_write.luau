--!nonstrict
local Edit = require("./textedit")
local Model = require("./kit_model")
local Write = {}
local labels = { move = "Move to…", ["file-in"] = "File in…", remove = "Remove", delete = "Delete", replace = "Replace",
	edit = "Edit fields", deny = "Deny", lift = "Lift deny", ["other-list"] = "Other list…", ["new-list"] = "New list…", ["new-bundle"] = "New bundle…" }
Write.labels = labels

local function buffer(value)
	local buf = { text = "", cursor = 0 }
	Edit.set(buf, value or "")
	return buf
end

function Write.item(st, key)
	return key and st.model.items[st.model.by_key[key]]
end

function Write.picks(st)
	local items = {}
	for _, key in st.picked or {} do
		local item = Write.item(st, key)
		if item then table.insert(items, item) end
	end
	return items
end

function Write.pick_set(items)
	local learned, shelf = 0, 0
	for _, item in items do
		if item.group.kind == "learned" then learned += 1 end
		if item.group.kind == "shelf" then shelf += 1 end
	end
	local count = #items
	return if learned == count then "file-in" elseif learned == 0 then "move" else nil,
		shelf == count, learned == 0 and shelf == 0
end

function Write.pick_token(st, items)
	local indexes = {}
	for i, item in items do indexes[i] = tostring(item.index) end
	return st.stamp .. ":" .. table.concat(indexes, ",")
end

function Write.can_item(item)
	return item.path:sub(1, 1) == "/" and (item.kind == "skill" or item.kind == "rule" or item.kind == "mcp"
		or item.kind == "agent" or item.kind == "command")
end

function Write.can_move(item)
	local kind = item.group.kind
	return Write.can_item(item) and (kind == "shelf" or kind == "sphere" or kind == "global" or kind == "learned")
end

function Write.can_deny(item)
	return Write.can_item(item) and item.group.kind ~= "shelf"
end

local function item_request(item, op)
	return { op = op, kind = item.kind, path = item.path, name = item.name }
end

local function picks_request(items, op)
	if #items == 1 then return item_request(items[1], op) end
	local refs = {}
	for _, item in items do table.insert(refs, { name = item.name, path = item.path, kind = item.kind }) end
	return { op = op, items = refs }
end

local function fields_sheet(kind, item)
	return { kind = kind, item = item and item.key, buffers = {}, order = {}, original = {}, values = {}, presence = {},
		spheres = {}, conditions = {}, original_conditions = {}, condition_id = 0 }
end

local function add_field(sheet, name, text)
	sheet.buffers[name] = buffer(text)
	sheet.original[name] = text or ""
	table.insert(sheet.order, name)
end

local function add_condition(sheet, text, from_file)
	sheet.condition_id += 1
	local key = "regex-" .. sheet.condition_id
	sheet.buffers[key] = buffer(text)
	table.insert(sheet.conditions, key)
	if from_file then sheet.original_conditions[key] = text end
end

local function patterns(sheet, keep_original_empty)
	local values = {}
	for _, key in sheet.conditions do
		local text = sheet.buffers[key].text
		if text ~= "" or keep_original_empty and sheet.original_conditions[key] == "" then table.insert(values, text) end
	end
	return values
end

function Write.conditions_changed(sheet)
	for key, text in sheet.original_conditions do
		local field = sheet.buffers[key]
		if not field or field.text ~= text then return true end
	end
	for _, key in sheet.conditions do
		if sheet.original_conditions[key] == nil and sheet.buffers[key].text ~= "" then return true end
	end
	return false
end

function Write.has_input(sheet)
	if not sheet then return false end
	for _, key in sheet.order do
		if sheet.buffers[key].text ~= sheet.original[key] then return true end
	end
	return sheet.restricted == true or next(sheet.spheres) ~= nil or Write.conditions_changed(sheet)
end

local function validate_regex(st, sheet)
	sheet.regex_generation = (sheet.regex_generation or 0) + 1
	local generation = sheet.regex_generation
	if #sheet.conditions == 0 then sheet.bad_regex = nil; return end
	local function current()
		return st.active and st.write_sheet == sheet and sheet.regex_generation == generation
	end
	local function check()
		if not current() then return end
		local condition = {}
		for i, key in sheet.conditions do condition[i] = sheet.buffers[key].text end
		st.write_cli("regex", { "-" }, { condition = condition, validate = true }, function(raw)
			if not current() or not raw or not raw.invalid then return end
			sheet.bad_regex = {}
			for _, i in raw.invalid do sheet.bad_regex[sheet.conditions[i]] = true end
			sheet.path_filters = {}
			for _, i in raw.filters or {} do sheet.path_filters[sheet.conditions[i]] = true end
			st.callbacks.render()
		end)
	end
	if st.api.timer then st.api.timer(250, check) else check() end
end

function Write.resume_edit(st)
	local sheet = st.write_sheet
	if sheet and sheet.rule then validate_regex(st, sheet) end
end

local function request(st, cmd, args, input, done)
	if st.write_busy then return end
	st.write_busy, st.write_error = true, nil
	st.write_cli(cmd, args, input, function(raw, why)
		st.write_busy = nil
		st.write_error = why
		done(raw, why)
		if st.active then st.callbacks.render() end
	end)
end

local function persist(st)
	return not st.callbacks.save or st.callbacks.save()
end

function Write.restore(st)
	if not st.recover_id or st.write_busy then return false end
	request(st, "recover", { st.recover_id }, nil, function(raw, why)
		if not why and raw then
			if raw.phase == "pending" then st.recovery = raw
			elseif st.recover_op == "undo" and raw.phase == "done" and type(raw.undo) == "string" and not raw.parent then
				st.recover_id = raw.undo
				persist(st)
				Write.restore(st)
				return
			else
				if raw.phase == "done" and st.recover_op == "apply" and not raw.parent then st.undo = { id = raw.id, op = raw.op }
				elseif st.undo and (raw.phase == "undone" and raw.id == st.undo.id or raw.phase == "done" and raw.parent == st.undo.id) then st.undo = nil end
				st.recover_id, st.recover_op = nil, nil
				persist(st)
			end
		end
		st.write_scan()
	end)
	return true
end

local function plan(st, draft)
	st.manual_edit = nil
	local form = if Write.has_input(st.write_sheet) then st.write_sheet else nil
	st.draft_request, st.draft, st.write_sheet, st.write_focus = draft, nil, nil, nil
	st.callbacks.focus("main.app")
	request(st, "plan", { "-" }, draft, function(raw, why)
		if raw and raw.phase == "planned" then st.draft = raw
		elseif form and why and not why:find("No local consent", 1, true) then
			st.write_sheet, st.draft_request = form, nil
		end
		if raw and raw.manualEdit then st.manual_edit = raw.manualEdit end
		if st.draft and not st.wide then st.selected = nil end
	end)
end

local function change(st, cmd, id, choice)
	local args = { id }
	if choice then table.insert(args, choice) end
	table.insert(args, "--yes")
	local function perform()
		st.visit += 1
		st.recover_id = id
		st.recover_op = if cmd == "recover" then st.recover_op else cmd
		if not persist(st) then
			st.recover_id, st.recover_op = nil, nil
			st.write_error = "Kit cannot save the journal reference"
			st.callbacks.render()
			return
		end
		request(st, cmd, args, nil, function(raw, why)
			if not why and raw then
				if raw.phase == "done" and (cmd == "apply" or cmd == "recover" and st.recover_op == "apply" and not raw.parent and choice ~= "put-back") then
					st.undo = { id = id, op = raw.op }
				elseif st.undo and (cmd == "undo" and id == st.undo.id or cmd == "recover" and raw.parent == st.undo.id) then st.undo = nil end
				st.draft, st.draft_request, st.recovery, st.recover_id, st.picked = nil, nil, nil, nil, nil
				st.recover_op = nil
			elseif cmd == "apply" and raw and raw.actions and table.find(raw.actions, "Review new reach") and st.draft_request then
				st.recover_id, st.recover_op = nil, nil
				persist(st)
				plan(st, st.draft_request)
				return
			else st.recover_id = raw and type(raw.id) == "string" and raw.id or id end
			persist(st)
			st.write_scan()
		end)
	end
	if not st.callbacks.check_write then perform(); return end
	st.write_busy = true
	st.callbacks.check_write(function(status)
		if not st.active or status ~= "ready" then
			st.write_busy = nil
			if st.active then st.write_error = status; st.callbacks.render() end
			return
		end
		st.write_cli("--version", {}, nil, function(raw, why)
			st.write_busy = nil
			if not st.active then return end
			if raw and not why then perform()
			else st.write_error = why or "Update the Simul CLI on this host"; st.callbacks.render() end
		end)
	end)
end

local form_actions = {
	edit = { ["kit-w-add-regex"] = true, ["kit-w-drop-regex"] = true, ["kit-w-try"] = true, ["kit-w-review"] = true },
	move = { ["kit-w-target"] = true, ["kit-w-new-bundle"] = true },
	["file-in"] = { ["kit-w-target"] = true, ["kit-w-new-bundle"] = true },
	cell = { ["kit-w-deny"] = true, ["kit-w-lift"] = true, ["kit-w-edit-limits"] = true, ["kit-w-new-list"] = true, ["kit-w-other-list"] = true },
	["new-list"] = { ["kit-w-restricted"] = true, ["kit-w-review"] = true },
	["new-bundle"] = { ["kit-w-sphere"] = true, ["kit-w-review"] = true },
	consent = { ["kit-w-grant"] = true },
}

function Write.act(st, act, value, row_item)
	if st.recover_id and act ~= "kit-w-recover" and act ~= "kit-w-recover-choice" then return true end
	if not act:match("^kit%-w%-") then return false end
	if st.write_busy then return true end
	local sheet = st.write_sheet
	if sheet and act ~= "kit-w-close" and not form_actions[sheet.kind][act] then return true end
	local item = row_item or Write.item(st, st.selected)
	if act == "kit-w-clear" then
		st.write_sheet, st.write_focus, st.picked, st.draft, st.draft_request, st.write_error, st.manual_edit = nil, nil, nil, nil, nil, nil, nil
		st.callbacks.focus("main.app")
	elseif act == "kit-w-close" then
		st.write_sheet, st.write_focus, st.write_error = nil, nil, nil
		st.callbacks.focus("main.app")
	elseif act == "kit-w-pick" and row_item and Write.can_move(row_item) then
		local picks = st.picked or {}
		local index = table.find(picks, row_item.key)
		if index then table.remove(picks, index)
		elseif #picks < 24 then table.insert(picks, row_item.key)
		else st.write_error = "Pick no more than 24 items"; return true end
		st.picked = if #picks > 0 then picks else nil
	elseif act:match("^kit%-w%-picks%-") then
		local items = Write.picks(st)
		if #items == 0 then return true end
		if #items ~= #st.picked then st.write_error = "A picked item is no longer in Kit"; return true end
		local op, delete, remove = Write.pick_set(items)
		if act == "kit-w-picks-move" and op then
			st.write_sheet = fields_sheet(op)
			st.write_sheet.items = table.clone(st.picked)
		elseif act == "kit-w-picks-delete" and delete and value == Write.pick_token(st, items) then plan(st, picks_request(items, "delete"))
		elseif act == "kit-w-picks-remove" and remove then plan(st, picks_request(items, "remove")) end
	elseif act == "kit-w-move" and item and Write.can_move(item) then
		st.write_sheet = fields_sheet(if item.group.kind == "learned" then "file-in" else "move", item)
	elseif act == "kit-w-target" and sheet then
		local sources = {}
		if sheet.items then
			for _, key in sheet.items do
				local source = Write.item(st, key)
				if not source then st.write_error = "A picked item is no longer in Kit"; return true end
				table.insert(sources, source)
			end
		else
			local source = Write.item(st, sheet.item)
			if source then sources[1] = source end
		end
		local bundle
		for _, b in st.model.bundles do if b.path == value then bundle = b; break end end
		if #sources > 0 and bundle and (bundle.kind == "sphere" or bundle.kind == "global" or bundle.kind == "shelf") then
			for _, source in sources do if bundle.path == source.group.path then return true end end
			local draft = picks_request(sources, if bundle.kind == "shelf" then "remove" else sheet.kind)
			if bundle.kind ~= "shelf" then draft.destination = bundle.path end
			plan(st, draft)
		end
	elseif act == "kit-w-replace" and st.draft_request and st.write_error and st.write_error:find("use Replace", 1, true) then
		local draft = table.clone(st.draft_request)
		if draft.op == "file-in" then draft.replace = true else draft.op = "replace" end
		plan(st, draft)
	elseif act == "kit-w-delete" and row_item and row_item.group.kind == "shelf" then
		plan(st, item_request(row_item, "delete"))
	elseif act == "kit-w-remove" and item and Write.can_move(item) then
		plan(st, item_request(item, "remove"))
	elseif act == "kit-w-edit" and item and Write.can_move(item) then
		st.selected, st.cursor_key = item.key, item.key
		st.write_sheet = fields_sheet("edit", item)
		request(st, "fields", { "-" }, item_request(item, "edit"), function(raw)
			if not raw or not raw.fields then return end
			local edit = st.write_sheet
			for _, field in raw.fields do
				edit.values[field.key] = field.value
				edit.presence[field.key] = field.present == true
				if field.key == "condition" then
					edit.rule = true
					if type(field.value) == "table" then
						for _, text in field.value do if type(text) == "string" then add_condition(edit, text, true) end end
					elseif type(field.value) == "string" then add_condition(edit, field.value, true) end
					add_field(edit, "try", "")
				else
					local text = if type(field.value) == "table" then st.api.json.encode(field.value)
						elseif type(field.value) == "number" then tostring(field.value) elseif type(field.value) == "string" then field.value else field.display
					add_field(edit, field.key, text)
				end
			end
			if edit.rule then validate_regex(st, edit) end
		end)
	elseif act == "kit-w-add-regex" and sheet and sheet.rule then add_condition(sheet, "")
	elseif act == "kit-w-drop-regex" and sheet and sheet.buffers[value] and value:match("^regex%-") then
		local i = table.find(sheet.conditions, value)
		if i then table.remove(sheet.conditions, i); sheet.buffers[value] = nil end
		st.write_focus, sheet.test, st.write_error = nil, nil, nil
		st.callbacks.focus("main.app")
		if sheet.bad_regex then sheet.bad_regex[value] = nil end
		validate_regex(st, sheet)
	elseif act == "kit-w-try" and sheet and sheet.rule then
		local condition = patterns(sheet)
		if #condition == 0 then st.write_error = "Add a regular expression first"; return true end
		local text, generation = sheet.buffers.try.text, sheet.regex_generation
		request(st, "regex", { "-" }, { condition = condition, text = text }, function(raw, why)
			if sheet.buffers.try.text == text and sheet.regex_generation == generation then
				sheet.test = if why then nil elseif raw.match then "Matches"
					elseif raw.pathFilters then "Path filters apply to files from edits and writes, not this text." else "Does not match"
			end
		end)
	elseif act == "kit-w-new-bundle" then
		st.write_sheet = fields_sheet("new-bundle")
		add_field(st.write_sheet, "name", "")
		add_field(st.write_sheet, "path", "")
	elseif act == "kit-w-cell" and item and Write.can_deny(item) then
		local col = st.model.columns[tonumber(value) or 0]
		if not col then return true end
		st.write_sheet = fields_sheet("cell", item)
		st.write_sheet.column = col.name
		local cell = Model.cell(item, col)
		st.write_sheet.list = cell.list
		st.write_sheet.limits = if cell.manual then cell.reason else nil
	elseif (act == "kit-w-deny" or act == "kit-w-lift") and sheet then
		local source = Write.item(st, sheet.item)
		if not source then return true end
		if sheet.limits then return true end
		local draft = item_request(source, if act == "kit-w-lift" then "lift" else "deny")
		draft.spheres = { sheet.column }
		if act == "kit-w-lift" then draft.list = sheet.list end
		plan(st, draft)
	elseif act == "kit-w-edit-limits" and sheet and sheet.limits and st.model.policy_path then
		st.callbacks.open(st.model.policy_path)
	elseif act == "kit-w-other-list" and sheet then
		local source = Write.item(st, sheet.item)
		if sheet.limits and value == sheet.list then
			if st.model.policy_path then st.callbacks.open(st.model.policy_path) end
			return true
		end
		if not source then return true end
		local draft = item_request(source, "other-list")
		draft.list, draft.spheres = value, { sheet.column }
		plan(st, draft)
	elseif act == "kit-w-new-list" and sheet then
		sheet.kind = "new-list"
		add_field(sheet, "name", "")
	elseif act == "kit-w-restricted" and sheet then sheet.restricted = not sheet.restricted
	elseif act == "kit-w-sphere" and sheet then sheet.spheres[value] = not sheet.spheres[value] or nil
	elseif act == "kit-w-consent" then
		local target = if item and Write.can_move(item) then item.group.path else nil
		if type(value) == "string" and value ~= "" then
			for _, bundle in st.model.bundles do if bundle.path == value then target = value; break end end
		end
		if not target then return true end
		st.write_sheet = fields_sheet("consent")
		st.write_sheet.target = target
		if st.write_error and st.write_error:find("No local consent", 1, true) then st.write_sheet.retry = st.draft_request end
	elseif act == "kit-w-review" and sheet then
		local b = sheet.buffers
		if sheet.kind == "new-bundle" then
			local draft = { op = "new-bundle" }
			if b.path.text ~= "" then draft.destination = b.path.text else draft.name = b.name.text end
			if draft.destination and draft.destination:sub(1, 2) == "~/" then draft.destination = st.model.home .. draft.destination:sub(2) end
			for sphere in sheet.spheres do
				draft.spheres = draft.spheres or {}
				table.insert(draft.spheres, sphere)
			end
			if draft.spheres then table.sort(draft.spheres) end
			plan(st, draft)
		elseif sheet.kind == "new-list" then
			local source = Write.item(st, sheet.item)
			if not source then return true end
			local draft = item_request(source, "new-list")
			draft.list, draft.spheres, draft.restricted = b.name.text, { sheet.column }, sheet.restricted
			plan(st, draft)
		elseif sheet.kind == "edit" then
			local source = Write.item(st, sheet.item)
			if not source then return true end
			local draft = item_request(source, "edit")
			draft.fields, draft.expected, draft.expectedPresent = {}, {}, {}
			for _, key in sheet.order do
				local buf = b[key]
				if key == "try" or buf.text == sheet.original[key] then continue end
				local text = buf.text
				draft.expected[key] = sheet.values[key]
				draft.expectedPresent[key] = sheet.presence[key]
				if key == "name" and text == "" then st.write_error = "Enter an item name"; return true end
				if text == "" then draft.fields[key] = st.api.json.null
				elseif key == "timeout" then draft.fields[key] = tonumber(text) or text
				elseif key == "args" or key == "globs" or key == "scope" and text:match("^%s*%[") then
					local ok, parsed = pcall(st.api.json.decode, text)
					if not ok or type(parsed) ~= "table" then st.write_error = "Enter a JSON list for " .. key; return true end
					draft.fields[key] = parsed
				else draft.fields[key] = text end
			end
			if sheet.rule and Write.conditions_changed(sheet) then
				local next_patterns, before = patterns(sheet, true), sheet.values.condition
				draft.expected.condition = before
				draft.expectedPresent.condition = sheet.presence.condition
				draft.fields.condition = if #next_patterns == 0 then st.api.json.null
					elseif #next_patterns == 1 and type(before) == "string" then next_patterns[1] else next_patterns
			end
			if next(draft.fields) == nil then st.write_error = "Change a field first"; return true end
			plan(st, draft)
		end
	elseif act == "kit-w-grant" and sheet and value == sheet.target then
		request(st, "consent", { "grant", "-", "--yes" }, { kind = "plain", target = sheet.target }, function(raw, why)
			if why or not raw or not raw.receipt then return end
			st.write_sheet = nil
			st.undo = { target = sheet.target, op = "consent", receipt = raw.receipt }
			persist(st)
			st.write_scan()
			if sheet.retry then plan(st, sheet.retry) end
		end)
	elseif act == "kit-w-apply" and st.draft and value == st.draft.id then change(st, "apply", value)
	elseif act == "kit-w-undo" and st.undo and value == (st.undo.receipt or st.undo.id) then
		if st.undo.receipt then
			request(st, "consent", { "undo", st.undo.receipt, "--yes" }, nil, function(_, why)
				if not why then st.undo = nil; persist(st); st.write_scan() end
			end)
		else change(st, "undo", st.undo.id) end
	elseif act == "kit-w-done" then st.undo, st.write_error, st.recovery, st.recover_id = nil, nil, nil, nil; persist(st)
	elseif act == "kit-w-recover" and st.recover_id then
		request(st, "recover", { st.recover_id }, nil, function(raw)
			if raw and raw.actions and #raw.actions > 0 then st.recovery = raw
			elseif raw and raw.phase == "done" and st.recover_op == "undo" and raw.id == (st.undo and st.undo.id) and type(raw.undo) ~= "string" then
				st.recover_id, st.recover_op = nil, nil
				st.write_error = "Undo did not start. Review the error before you try again."
			elseif raw and raw.phase == "done" then
				if type(raw.undo) == "string" and st.recover_op == "undo" then
					st.recover_id = raw.undo
					Write.act(st, "kit-w-recover")
				else st.recovery = { id = raw.id, actions = { "finish" } } end
			elseif raw and raw.phase then st.recover_id, st.recover_op = nil, nil; st.write_error = "There is no unfinished change to recover" end
			persist(st)
		end)
	elseif act == "kit-w-recover-choice" and st.recovery then change(st, "recover", st.recovery.id, if value == "finish Undo" then "finish" else value)
	elseif act == "kit-w-copy-edit" and st.manual_edit then st.callbacks.copy(st.api.json.encode(st.manual_edit))
	end
	return true
end

function Write.event(st, ev)
	local sheet = st.write_sheet
	if not sheet or not ev.id then return false end
	local name = ev.id:match("%.kit%-write%.field%-(.-)%.editor$")
	local buf = name and sheet.buffers[name]
	if not buf then return false end
	if ev.ev == "focus" then st.write_focus = name; return true end
	if ev.ev ~= "edit" then return false end
	if Edit.native(buf, ev, true) == "changed" then
		sheet.test, st.write_error = nil, nil
		if name:match("^regex%-") then validate_regex(st, sheet) end
	end
	return true
end

function Write.key(st, key, item)
	local plain = not key.alt and not key.meta and not key.ctrl
	if plain and key.name == "escape" then
		if st.write_sheet then return Write.act(st, "kit-w-close") end
		if st.draft_request or st.picked then return Write.act(st, "kit-w-clear") end
	end
	if st.write_sheet then
		local buf = st.write_focus and st.write_sheet.buffers[st.write_focus]
		if buf and key.name ~= "enter" and #(key.text or "") <= 2048 then
			if Edit.key(buf, key) == "changed" then
				st.write_sheet.test, st.write_error = nil, nil
				if st.write_focus:match("^regex%-") then validate_regex(st, st.write_sheet) end
			end
		end
		return plain
	end
	if not plain then return false end
	if key.name == "space" and item and Write.can_move(item) then return Write.act(st, "kit-w-pick", nil, item) end
	if st.undo and key.name == "u" then return Write.act(st, "kit-w-undo", st.undo.receipt or st.undo.id) end
	if st.picked and key.name == "m" then return Write.act(st, "kit-w-picks-move") end
	if st.picked and key.name == "x" then return Write.act(st, "kit-w-picks-remove") end
	if item and key.name == "m" then return Write.act(st, "kit-w-move", nil, item) end
	if item and key.name == "x" then return Write.act(st, "kit-w-remove", nil, item) end
	return false
end

return Write
