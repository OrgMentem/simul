--!nonstrict
local U = require("./view_ui")
local Model = require("./kit_model")
local Write = require("./kit_write")
local V = {}
local label = Write.labels
local field_labels = { description = "Description", name = "Name", path = "Path (optional)", globs = "Globs",
	scope = "Scope", question = "Question", interruptMode = "Interrupt mode",
	command = "Command", args = "Arguments", url = "URL", type = "Type", timeout = "Timeout (ms)", try = "Try on text" }
field_labels.folder = "Kit folder"
-- The placeholder of an empty list field: one entry per line.
local list_hint = { args = "One argument per line", globs = "One glob per line", scope = "One scope per line" }
-- Fields that hold paths, commands or patterns draw in mono.
local mono = { folder = true, path = true, scope = true, globs = true, command = true, args = true, url = true }

-- Pick controls keep their ring beside the item's kind icon; on a phone the
-- icon is the control and kit.css shows the ring only while a pick is on. A
-- source skill cannot move independently of its source draft.
function V.pick(st, item, icon)
	local glyph = U.el("span", { key = "k", class = "kit-pk-k" }, { U.icon(icon) })
	local act, keys = "kit-w-pick=", st.write.picked
	if not Write.can_move(item) and st.review and st.selecting then
		-- A phone's Select in a review also takes an item that cannot move, for Keep or Dismiss.
		act, keys = "kit-chip-pick=", st.chip_extra
	elseif st.sources.by_bundle[item.group.path] or not Write.can_move(item) then
		return U.el("span", { key = "kind", class = "kit-pk-k" }, { U.icon(icon) })
	end
	local on = keys ~= nil and table.find(keys, item.key) ~= nil
	local label = (if on then "Unpick " else "Pick ") .. item.name
	-- Kit drops a pick made while it writes (`Write.act`): the ring draws as off.
	local off = st.write_busy == true
	return U.el("button", { key = "pick", class = "kit-pick" .. (if on then " is-on" else "") .. (if off then " is-wait" else ""), title = label,
		attrs = { ["aria-label"] = label, ["aria-pressed"] = tostring(on), ["aria-disabled"] = if off then "true" else nil },
		actions = { click = act .. st.stamp .. ":" .. item.index },
	}, { U.el("span", { key = "r", class = "kit-pk-r" }, { U.icon("check") }), glyph })
end

function V.mark(st, item)
	local plan = st.write.plan
	local target = plan and plan.destination
	if not target or not plan.selection then return nil end
	local involved = false
	for _, ref in plan.selection do
		if ref.path == item.path and ref.name == item.name and ref.kind == item.kind then involved = true; break end
	end
	if not involved then return nil end
	local name = Model.short(target, st.model.home)
	for _, b in st.model.bundles do if b.path == target then name = b.label; break end end
	return U.div("kit-tag kit-draft-mark", { U.icon("arrow-right"), U.text("", name, "label") }, "change")
end

-- "open" or "deny" for a cell whose change waits: a draft's staged result, or, with `true` second,
-- a change in flight or in the queue that the cell shows at once (`Write.pending_cell`).
function V.deny_mark(st, item, col)
	local pending = Write.pending_cell(st, item, col)
	if pending then return pending, true end
	local reach = st.write.plan and st.write.plan.reach
	if not reach or not reach.projects or reach.item ~= item.kind .. ":" .. item.name then return nil end
	for _, project in reach.projects do
		if project.path ~= col.project then continue end
		for _, cell in project.cells do
			if cell.path == item.path then return if cell.after then "open" else "deny" end
		end
		break
	end
	return nil
end

-- A fault's fixing verb, which leads its review row, its phone line and its details' foot: Turn on (off in
-- its file: the edit takes `enabled: false` out), Fix (a blank description, or a field a scan notice names:
-- the caret in that field) and Rename (Lost: another item took the name; the caret in Name).
-- The act is nil, and the control off, while Kit cannot take it (`Write.ready`), so no press is lost.
function V.fix(st, item)
	if st.model.managed_on or not Write.can_edit(item) then return nil end
	local value = "=" .. st.stamp .. ":" .. item.index
	local takes = Write.takes(st)
	local function verb(label, act) return label, if takes then act .. value else nil end
	if item.disabled and item.kind ~= "agent" then return verb("Turn on", "kit-w-row-on") end
	if item.notice or Write.fault_field(st, item) == "description" then return verb("Fix", "kit-w-row-fix") end
	if item.fault_label == "Lost" then return verb("Rename", "kit-w-row-rename") end
	return nil
end

-- A verb that Kit has taken for this item breathes until the change shows (C11): while it runs it takes no second
-- press, and while it waits a press takes it back.
local function taken(st, item, node, ...)
	local op, queued = Write.pending_item(st, item)
	if not op or not table.find({ ... }, op) then return node end
	node.p.class ..= " kit-taken"
	if not queued then
		node.p.class ..= " is-flying"
		node.p.actions = nil
		node.p.attrs["aria-disabled"] = "true"
	end
	return node
end

function V.verbs(st, item, button, row, review)
	local out = {}
	if st.model.managed_on or item.read_only then return out end
	-- The verb that fixes a fault comes first in a review row. The details show the fields that Fix and Rename
	-- put the caret in, so only Turn on leads their foot.
	local fix_label, fix = V.fix(st, item)
	if fix_label and (review or (not row and fix_label == "Turn on")) then
		table.insert(out, taken(st, item, button("fix", fix_label, fix), "on"))
	end
	-- It names its item, as Delete does: a press that lands after the cursor moved on still takes this one.
	local move = button("move", label.move, "kit-w-row-move=" .. st.stamp .. ":" .. item.index)
	local reason = Write.handoff_reason(item)
	if reason then move.p.title = label.move .. " · " .. reason end
	table.insert(out, taken(st, item, move, "move", "remove"))
	return out
end

function V.add_delete(st, item, button, acts)
	if st.model.managed_on or item.read_only then return end
	local verb, reason = Write.delete_label(item), Write.handoff_reason(item)
	local node = button("delete", verb, "kit-w-row-delete=" .. st.stamp .. ":" .. item.index, "kit-del")
	node.p.attrs["aria-label"] = verb .. " " .. item.name
	node.p.title = node.p.attrs["aria-label"] .. " (⌫)" .. (if reason then " · " .. reason else "")
	table.insert(acts, taken(st, item, node, "delete"))
end

local function nodes(...)
	local out = {}
	for i = 1, select("#", ...) do
		local node = select(i, ...)
		if node ~= nil then table.insert(out, node) end
	end
	return out
end

-- A button that opens a field: its tap keeps a phone's keyboard up, and its click is its own, or the details around
-- it would leave the field that just opened (`kit-w-field-leave`).
local function field_tap(node, act)
	node = U.keep_tap(node, act)
	node.p.actions = { click = "kit-field-stay" }
	return node
end

-- The item's fields in its details that have a value or are required (kit_write `show_fields`), each one
-- a field that saves when the reader leaves it (`commit_field`), then Add field for the rest. While Kit
-- reads them, the description shows as text. Errors sit under their field.
function V.fields(st, item, button, editor, read_only)
	local sheet = Write.fields(st, item)
	if not sheet or sheet.loading then
		return if item.description then read_only("Description", item.description, "description") else nil
	end
	if sheet.load_error then return U.text("kit-write-error", sheet.load_error, "fields-error") end
	local kids = {}
	local function under(key, text, class)
		table.insert(kids, U.text(class or "kit-write-error", text, key))
	end
	local function problem(name)
		return sheet.errors[name] or Write.field_problem(sheet, name)
	end
	local visible = sheet.shown or {}
	-- A save that was dropped (a sheet opened over it, a refusal), or text kept from before: the field says so,
	-- with the button that saves it.
	local function unsaved(name, label, act)
		table.insert(kids, U.div("kit-acts kit-links", { U.text("kit-note-text", "Not saved yet", "t"),
			button("save", label, act, "kit-link") }, "unsaved-" .. name))
	end
	-- A glob or a condition does nothing while Always is on: the question waits under Globs, or
	-- under the conditions of a rule that shows no globs.
	local function always_question()
		if not Write.always_conflict(sheet) then return end
		table.insert(kids, U.div("kit-always-q", { U.text("kit-note-text", "Always is on: every session loads this rule, so its globs and conditions do nothing.", "t"),
			button("always-off", "Turn off Always", "kit-w-always=off", "kit-link") }, "always-q"))
	end
	for _, name in sheet.order do
		local typed = st.field_drafts and st.field_drafts[sheet.item]
		local dropped = typed and typed.alwaysApply
		if name == "try" and (visible.alwaysApply or sheet.errors.alwaysApply or dropped) then
			-- Always leads a rule's own fields: a switch that saves when pressed.
			local on = Write.always(sheet)
			local saving = sheet.saving == "alwaysApply" or sheet.always_queued ~= nil
			table.insert(kids, U.el("div", { key = "field-always", class = "kit-field kit-always" .. (if sheet.errors.alwaysApply then " is-bad" else "")
				.. (if saving then " is-pending" else ""),
				title = if on then "omp loads this rule in every session" else "omp loads this rule when a glob or condition matches",
				attrs = { role = "switch", ["aria-checked"] = tostring(on), ["aria-label"] = "Always" },
				actions = { click = "kit-w-always=" .. (if on then "off" else "on") } }, {
				U.text("kit-fl", "Always", "label"), U.node("switch", { key = "sw", on = on, aria = "Always" }) }))
			if sheet.errors.alwaysApply then under("error-always", sheet.errors.alwaysApply)
			elseif dropped and not saving and dropped.on ~= on then
				unsaved("always", if dropped.on then "Turn on" else "Turn off", "kit-w-always=" .. (if dropped.on then "on" else "off"))
			end
		end
		if name ~= "try" then
			if not visible[name] then continue end
			local why = problem(name)
			local node = editor(sheet.buffers[name], "editor", list_hint[name] and sheet.lists[name] and list_hint[name]
				or field_labels[name] or name, mono[name] == true)
			-- A field that saves, or waits to, breathes on its label.
			local saving = sheet.saving == name or sheet.unsaved ~= nil and table.find(sheet.unsaved, name) ~= nil
				and sheet.buffers[name].text ~= sheet.original[name]
			table.insert(kids, U.div("kit-field" .. (if why then " is-bad" else "") .. (if sheet.focus == name then " is-on" else "")
				.. (if saving then " is-pending" else ""), {
				U.text("kit-fl", field_labels[name] or name, "label"), node }, "field-" .. name))
			if why then under("error-" .. name, why)
			elseif sheet.focus ~= name and not saving and sheet.buffers[name].text ~= sheet.original[name] then
				-- Text kept from before (another item, a visit, a reload): it saves when the reader leaves the field.
				unsaved(name, "Save", "kit-w-field-save=" .. name)
			end
			if sheet.mine and sheet.mine.key == name then
				table.insert(kids, U.div("kit-acts kit-links", { button("mine", "Use my text", "kit-w-field-mine", "kit-link") }, "mine-" .. name))
			end
			if name == "globs" then always_question() end
		elseif visible.condition then
			table.insert(kids, U.text("kit-fl", "Condition", "condition"))
			if sheet.mine and sheet.mine.key == "condition" then
				table.insert(kids, U.div("kit-acts kit-links", { button("mine", "Use my text", "kit-w-field-mine", "kit-link") }, "mine-condition"))
			end
			for _, key in sheet.conditions do
				local bad = sheet.bad_regex and sheet.bad_regex[key]
				local path_filter = sheet.path_filters and sheet.path_filters[key]
				table.insert(kids, U.div("kit-cond-l" .. (if bad or sheet.errors[key] then " is-bad" else ""), {
					editor(sheet.buffers[key], "editor", if path_filter then "Path filter" else "Regular expression", true),
					button("drop", "Remove regular expression", "kit-w-drop-regex=" .. key, "kit-cond-x", "x"),
				}, "field-" .. key))
				if bad then under("bad-" .. key, "This regular expression does not compile.") end
				if sheet.errors[key] then under("error-" .. key, sheet.errors[key]) end
				if path_filter then under("path-filter-" .. key, "Path filter for edits and writes", "kit-note-text") end
			end
			local waits, part, failed = sheet.saving == "condition", false, sheet.errors.try ~= nil
			for _, key in sheet.conditions do
				part = part or sheet.focus == key
				failed = failed or sheet.errors[key] ~= nil or (sheet.bad_regex and sheet.bad_regex[key]) == true
			end
			for _, name in sheet.unsaved or {} do waits = waits or name == "try" or name:match("^regex%-") ~= nil end
			if not (waits or part or failed) and Write.conditions_changed(sheet) then
				unsaved("condition", "Save", "kit-w-field-save=condition")
			end
			-- The tester needs a regex to test; once it shows, it stays.
			local tester = visible.try == true or sheet.buffers.try.text ~= ""
			for _, key in sheet.conditions do tester = tester or sheet.buffers[key].text ~= "" end
			table.insert(kids, U.div("kit-seg", nodes(
				field_tap(button("add-regex", "Add a regex", "kit-w-add-regex", "kit-quiet"), "kit-w-add-regex"),
				if tester then button("try", "Try on text", if not st.write_busy then "kit-w-try" else nil) else nil
			), "regex-actions"))
			if tester then
				table.insert(kids, U.div("kit-field", { editor(sheet.buffers.try, "editor", "Text to check") }, "field-try"))
				if sheet.test then under("match", sheet.test, "kit-note-text") end
			end
			if not visible.globs then always_question() end
		end
	end
	local missing = Write.optional_fields(sheet, item.kind)
	if #missing > 0 then
		local add = button("add-field", "Add field", "kit-w-add-field", "kit-quiet kit-add")
		add.p.attrs["aria-expanded"] = tostring(sheet.adding == true)
		table.insert(add.c, 1, U.icon("plus"))
		table.insert(kids, U.div("kit-seg", { add }, "add-field"))
		if sheet.adding then
			local choices = {}
			for _, name in missing do
				local act = "kit-w-add-field=" .. name
				local text = if name == "alwaysApply" then "Always" elseif name == "condition" then "Condition"
					else field_labels[name] or name
				local choice = button(name, text, act, "sph-kit-chip")
				-- A text field opens with the caret: its pick is a field, so a phone's keyboard comes up.
				table.insert(choices, if name == "alwaysApply" then choice else field_tap(choice, act))
			end
			table.insert(kids, U.div("kit-chips", choices, "add-choices"))
		end
	end
	return U.div("kit-ib kit-fields", kids, "kit-fields")
end

-- omp's check never runs executable providers, so a checked row always says so. As a draft line it would show in every draft.
local PROVIDERS = "Executable providers are not checked"
local function unchecked_reason(row)
	return if row.unchecked ~= PROVIDERS then row.unchecked else nil
end

-- Counts compare only rows of one kind: omp's check against omp's check, an estimate against an estimate.
local function same_check(before, after)
	return (before.checked == true) == (after.checked == true)
end

-- One or two projects by name; more by their number.
local function projects_text(folders)
	return if #folders <= 2 then table.concat(folders, ", ") else tostring(#folders) .. " projects"
end

local function change_count(before, after)
	-- The noun takes the after count's form: "3 → 1 item".
	return (before and before.count or 0) .. " → " .. U.plural(after and after.count or 0, "item", "items") .. " · "
		.. Model.tokens(before and before.tokens or 0) .. " → " .. Model.tokens(after and after.tokens or 0) .. " tokens"
end

function V.project(st, col)
	local draft = st.write.plan
	if not draft or not col.project then return nil end
	for i, project in draft.after.projects do
		if project.path == col.project then
			local before = draft.before.projects[i]
			if same_check(before, project) and (before.count ~= project.count or before.tokens ~= project.tokens) then
				local estimated = before.unchecked and not before.checked or project.unchecked and not project.checked
				return (if estimated then "Estimate · " else "") .. change_count(before, project)
			end
			break
		end
	end
	return nil
end
local function folder_draft(st)
	local draft = st.write.plan
	return draft and draft.kitFolder and not st.recover_id and draft
end

-- A warning names a folder by its full path ("Git: /Users/…/repo. …"); show it from `~`.
local function home_short(text, home)
	if type(home) ~= "string" or home == "" then return text end
	return (text:gsub(home:gsub("%p", "%%%0") .. "/", "~/"))
end

local function learned_draft(st)
	local req = st.write.request
	return req and req.op == "move-learned" and not st.recover_id and st.write.plan
end

local function apply_button(draft, button, ready, text)
	local danger = draft.op == "delete" or draft.op == "remove-link"
	return button("apply", text or "Apply", if ready and draft.effect then "kit-w-apply=" .. draft.id .. ":" .. draft.effect else nil, if danger then "is-danger kit-del" else "is-primary")
end

local unknown_causes = {
	["no-chezmoi"] = "Kit cannot find the chezmoi program.",
	["no-sandbox"] = "Kit cannot run chezmoi safely on this computer.",
	timeout = "chezmoi took too long to answer.",
	["needs-program"] = "chezmoi must start another program to answer, such as a password manager or age.",
	rule = "A chezmoi rule for this path uses a template, a pattern or a link.",
}

local function error_text(st, button, controls)
	local owner = Write.owner_result(st)
	if not owner then return home_short(st.write.error, st.model and st.model.home) end
	local source = Write.owner_source(st)
	if source then table.insert(controls, button("owner-source", "Open source", "kit-owner-open=" .. source)) end
	if not st.write_busy and Write.owner_draft(st) and Write.owner_recheck(owner) then
		table.insert(controls, button("owner-retry", "Check again", "kit-w-owner-retry"))
	end
	return if owner.status == "managed" then "chezmoi manages this path. Edit its source instead."
		else "Kit could not check this path with chezmoi. " .. (unknown_causes[owner.cause] or "chezmoi did not give a complete answer."),
		Model.short(owner.path, st.model.home)
end

local function review_learned(st, draft, button, overlay)
	local req, kids = st.write.request, {}
	local function field(label, text, key)
		table.insert(kids, U.div("kit-field", { U.text("kit-fl", label, "label"), U.text("kit-ro", text, "value") }, key))
	end
	field("Skill", req.name, "skill")
	field("From", "Learned", "from")
	field("To", req.sphere .. " · Own bundle", "to")
	field("No longer loads in", if #draft.lostReach > 0 then table.concat(draft.lostReach, ", ") else "None", "reach")
	local shadowing = {}
	for i, path in draft.shadowing do shadowing[i] = Model.short(path, st.model.home) end
	field("Shadowing", if #shadowing > 0 then table.concat(shadowing, "\n") else "None found", "shadowing")
	-- Why it did not apply at once.
	for i, line in draft.surprises or {} do
		table.insert(kids, U.text("kit-ro", home_short(line, st.model.home), "warning-" .. i))
	end
	local busy = st.write_busy
	local cancel = if not busy then "kit-w-clear" else nil
	local foot = { apply_button(draft, button, not busy and not Write.owner_result(st)) }
	if busy then table.insert(foot, U.wait_spinner("Apply")) end
	if st.write.stale then table.insert(kids, U.text("kit-ro", "The scan changed. Apply checks this draft again.", "stale")) end
	if st.write.error then
		local text, path = error_text(st, button, foot)
		table.insert(kids, U.text("kit-write-error", text, "error"))
		if path then table.insert(kids, U.text("kit-ro is-mono", path, "owner-path")) end
	end
	return overlay("kit-learned-move", label["move-learned"], "pen", cancel, kids, foot)
end

-- Kit's check of what loads reads neither kind (kitFolder.unchecked).
local UNREAD = { prompts = "prompts", providers = ".ts providers" }
-- The planner says this of every adoption; the verdict names what Kit checked instead.
local OTHER_UNCHECKED = "Other projects are unchecked"

-- A folder draft answers three questions: what moves where, what stays, and
-- whether agents keep their items. The attachment order, Also use and the
-- steps wait under Details. No counts: a change shows as the items it changes.
local function review_folder(st, draft, button, overlay)
	local kids, foot = {}, {}
	local folder, adoption = draft.kitFolder, draft.op == "adopt-bundle"
	local function short(path) return Model.short(path, st.model.home) end
	local function add(text, key, class) table.insert(kids, U.text(class or "kit-note-text", text, key)) end
	local function field(name, values, key, class)
		local row = { U.text("kit-fl", name, "label") }
		for i, value in values do table.insert(row, U.text(class or "kit-ro", value, "v" .. i)) end
		table.insert(kids, U.div("kit-field", row, key))
	end
	if adoption then
		add("Kit moves the files into the Kit folder and leaves links at the old paths.", "lede")
		field("From", { short(folder.source) }, "from", "kit-ro is-mono")
		field("To", { short(folder.path) }, "to", "kit-ro is-mono")
		if folder.moves and #folder.moves > 0 then field("Moves", { table.concat(folder.moves, " · ") }, "moves") end
		if folder.stays and #folder.stays > 0 then
			local prefix, rows = folder.source .. "/", {}
			for _, stay in folder.stays do
				local name = if stay.path:sub(1, #prefix) == prefix then stay.path:sub(#prefix + 1) else short(stay.path)
				table.insert(rows, name .. ": " .. stay.why)
			end
			field("Stays", rows, "stays")
		end
	else
		if folder.source then field("From", { short(folder.source) }, "from", "kit-ro is-mono") end
		field(if folder.source then "To" else "Kit folder", { short(folder.path) }, "to", "kit-ro is-mono")
	end
	-- Agents: the items that change, else one line that none do; then what Kit could not check.
	local changes = {}
	for _, change in draft.changes or {} do
		for _, item in change.items do
			table.insert(changes, short(change.project) .. " · " .. (if change.estimate then "Estimate · " else "")
				.. item.name .. ": " .. item.before .. " → " .. item.after .. (if item.shadowedBy then " · " .. short(item.shadowedBy) else ""))
		end
	end
	local checked, missing, causes = 0, {}, {}
	local function miss(why, name)
		if not missing[why] then missing[why] = {}; table.insert(causes, why) end
		table.insert(missing[why], name)
	end
	for i, after in draft.after.projects do
		local before = draft.before.projects[i]
		if after.checked and before.checked then checked += 1
		else miss((not after.checked and after.unchecked) or (not before.checked and before.unchecked) or "omp did not check it", short(after.path)) end
	end
	-- Kit checks the projects it names; "Other projects are unchecked" says it named only some.
	local notes, sampled = {}, false
	-- Why it did not apply at once, beyond the warnings: a Delete that loses its Undo, a skill that omp renames.
	local said = { table.unpack(draft.warnings) }
	for _, line in draft.surprises or {} do
		if not table.find(said, line) then table.insert(said, line) end
	end
	for _, warning in said do
		local sphere = warning:match("^(.-): no projects folder to check what loads$")
		if sphere then miss("no projects folder", sphere)
		elseif warning == OTHER_UNCHECKED then sampled = true
		else table.insert(notes, home_short(warning, st.model.home)) end
	end
	local agents = { U.text("kit-fl", "Agents", "label") }
	for i, line in changes do table.insert(agents, U.text("kit-ro", line, "change" .. i)) end
	if #changes > 0 and sampled then table.insert(agents, U.text("kit-note-text", "Other projects are unchecked.", "sampled")) end
	if #changes == 0 and checked > 0 then
		table.insert(agents, U.div("kit-lg", { U.el("span", { key = "m", class = "kit-lg-m" }, { U.icon("check") }),
			U.text("kit-lg-t", "Same items" .. (if #causes > 0 or sampled then " in the checked projects" else ""), "t") }, "same"))
	end
	for i, why in causes do
		table.insert(agents, U.text("kit-note-text", "Not checked · " .. table.concat(missing[why], ", ") .. ": " .. why, "unchecked" .. i))
	end
	local unread = {}
	for _, kind in folder.unchecked or {} do table.insert(unread, UNREAD[kind] or kind) end
	if #unread > 0 then
		table.insert(agents, U.text("kit-note-text", "Kit's check does not read " .. table.concat(unread, " or ") .. ". They move unchanged.", "unread"))
	end
	if #agents > 1 then table.insert(kids, U.div("kit-field", agents, "agents")) end
	for i, note in notes do add(note, "note" .. i) end
	-- Details: what changes in the spheres file and on disk, for the reader who wants it.
	local details = {}
	local also = adoption and folder.alsoUse
	local function order(paths)
		local names = {}
		for _, path in paths or {} do table.insert(names, short(path)) end
		return if #names == 0 then "No bundles" else table.concat(names, " · ")
	end
	for i, after in draft.after.projects do
		local from, to = order(draft.before.projects[i].bundles), order(after.bundles)
		if from ~= to then table.insert(details, short(after.path) .. ": " .. from .. " → " .. to) end
	end
	-- What Kit writes outside the Kit folder stays in view: the links this host makes, the commands it runs.
	local links, commands = {}, {}
	for _, step in draft.steps do
		if draft.op == "init-existing" and step.target then table.insert(links, short(step.paths[1]) .. " → " .. short(step.target))
		elseif step.command then table.insert(commands, table.concat(step.command, " ")) end
	end
	if #links > 0 then field("Links", links, "links", "kit-ro is-mono") end
	if #commands > 0 then field("Runs", commands, "commands", "kit-ro is-mono") end
	if also or #details > 0 then
		local open = st.write.details == true
		table.insert(kids, button("details", if open then "Hide details" else "Details", "kit-w-details", "kit-quiet"))
		if open and also then add("Spheres that list this folder get it through Also use.", "also") end
		if open then for i, text in details do add(text, "detail" .. i, "kit-folder-path") end end
	end
	if st.write.stale then add("The scan changed. Apply checks this draft again.", "stale") end
	if st.write.error then
		local text, path = error_text(st, button, foot)
		add(text, "error", "kit-write-error")
		if path then add(path, "owner-path", "kit-folder-path") end
	end
	if st.write_busy then table.insert(kids, U.wait_spinner("Kit")) end
	table.insert(foot, apply_button(draft, button, not st.write_busy and not Write.owner_result(st), if adoption then "Move" else nil))
	local name = adoption and draft.selection and draft.selection[1] and draft.selection[1].name
	return overlay("kit-write", if name then "Move " .. name .. " to Kit" else label[draft.op], "pen",
		if not st.write_busy then "kit-w-clear" else nil, { U.div("kit-ib", kids, "kit-folder") }, foot, false)
end

local function secret_line(st, item)
	for _, finding in Write.secret_findings(st, { kind = "mcp", path = item.path, name = item.server }) do
		if finding.key == item.key and finding["in"] == item["in"] then return finding.line end
	end
	return nil
end

-- A plan or Apply refused for a plaintext secret offers the secret actions.
-- Move needs the status finding that names the server field.
local function plaintext_controls(st, button, lines, controls)
	local plaintext = st.write.plaintext
	if not plaintext then return end
	table.insert(lines, U.text("kit-folder-path", Model.short(plaintext.path, st.model.home) .. " · Line " .. plaintext.line
		.. (if type(plaintext.category) == "string" then " · " .. U.sentence((plaintext.category:gsub("-", " "))) else ""), "plaintext"))
	local busy = st.write_busy
	local finding = Write.secret_target(st, plaintext.path, plaintext.line)
	local key = Write.secret_key(st)
	table.insert(controls, button("secret-open", "Open in editor", if not busy then "kit-w-secret-open=" .. plaintext.path else nil))
	if key and not key.present then
		table.insert(controls, button("secret-setup", "Set up secrets on this host", if not busy then "kit-w-secret-setup" else nil))
		return
	end
	local item = Write.item(st, st.selected)
	table.insert(controls, button("secret-store", "Store as secret",
		if not busy and item and item.kind == "mcp" then "kit-w-secret-store" else nil))
	table.insert(controls, button("secret-move", "Move to secrets",
		if not busy and finding and finding.server then "kit-w-secret-move=" .. Write.secret_value(finding) else nil, "is-primary"))
end

-- A secret draft names the file, the line and the field; never a value.
local function review_secret(st, draft, button, overlay)
	local kids = {}
	local function field(label_text, text, key, mono)
		table.insert(kids, U.div("kit-field", { U.text("kit-fl", label_text, "label"), U.text("kit-ro" .. (if mono then " is-mono" else ""), text, "value") }, key))
	end
	local secret = draft.secret
	local item = secret.item
	if item then
		local line = secret_line(st, item)
		field("File", Model.short(item.path, st.model.home) .. (if line then " · Line " .. line else ""), "file", true)
		field("Server", item.server .. " · " .. item["in"] .. " · " .. item.key, "server")
	end
	if secret.name then field("Secret name", secret.name, "name", true) end
	if secret.keychain then
		field("Keychain entry", secret.keychain.service .. " · " .. secret.keychain.account, "keychain", true)
	end
	if secret.recipient then field("Recipient", secret.recipient, "recipient", true) end
	for i, step in draft.steps or {} do
		for j, path in step.paths or {} do
			table.insert(kids, U.text("kit-folder-path", Model.short(path, st.model.home), "step" .. i .. "-" .. j))
		end
	end
	for i, warning in draft.warnings or {} do table.insert(kids, U.text("kit-ro", warning, "warning-" .. i)) end
	local busy = st.write_busy
	local cancel = if not busy then "kit-w-clear" else nil
	local foot = { apply_button(draft, button, not busy and not Write.owner_result(st)) }
	if busy then table.insert(foot, U.wait_spinner("Apply")) end
	if st.write.stale then table.insert(kids, U.text("kit-ro", "The scan changed. Apply checks this draft again.", "stale")) end
	if st.write.error then
		local text, path = error_text(st, button, foot)
		table.insert(kids, U.text("kit-write-error", text, "error"))
		if path then table.insert(kids, U.text("kit-ro is-mono", path, "owner-path")) end
	end
	return overlay("kit-secret-draft", label[draft.op] or "Secret", "lock", cancel, kids, foot)
end

local secret_titles = { store = label["secret-store"], keychain = label["secret-keychain"], ["add-host"] = label["secret-add-recipient"] }
local secret_fields = { name = "Secret name", key = "Env variable", value = "Value", service = "Service", account = "Account",
	recipient = "Recipient of the other host" }
local secret_notes = {
	store = "Kit encrypts the value into the Kit folder's secrets file and puts a reference in the server's env.",
	keychain = "Kit checks that the Keychain entry exists, never its value.",
	["add-host"] = "On the other host, select Set up secrets on this host and copy its recipient.",
}

-- The value field draws one dot per character; the text never enters a node.
local function masked(buf)
	local n = utf8.len(buf.text) or #buf.text
	return U.node("editor", { key = "editor", role = "kit-in-m", text = string.rep("•", n), cursor = buf.cursor,
		placeholder = "Paste or type the value" })
end

local function secret_form(st, form, button, overlay, editor)
	local kids = { U.text("kit-note-text", secret_notes[form.kind], "note") }
	local item = form.item
	if item then
		table.insert(kids, U.div("kit-field", { U.text("kit-fl", "File", "label"), U.text("kit-ro is-mono",
			Model.short(item.path, st.model.home) .. (if form.line then " · Line " .. form.line else ""), "value") }, "file"))
		table.insert(kids, U.div("kit-field", { U.text("kit-fl", "Server", "label"), U.text("kit-ro",
			item.server .. (if item.key then " · " .. item["in"] .. " · " .. item.key else ""), "value") }, "server"))
	end
	for _, name in Write.SECRET_FIELDS[form.kind] do
		local buf = form.buffers[name]
		table.insert(kids, U.div("kit-field", { U.text("kit-fl", secret_fields[name], "label"),
			if name == "value" then masked(buf) else editor(buf, "editor", secret_fields[name], name ~= "account" and name ~= "service") }, "field-" .. name))
	end
	local busy = st.write_busy
	if busy then table.insert(kids, U.wait_spinner("Kit")) end
	if st.write.error then table.insert(kids, U.text("kit-write-error", st.write.error, "error")) end
	local close = if not busy then "kit-w-secret-close" else nil
	-- The button is off until each field holds text, and its title names the first that does not.
	local empty = nil
	for _, name in Write.SECRET_FIELDS[form.kind] do
		if empty == nil and form.buffers[name].text == "" then empty = name end
	end
	local review = button("ok", "Review change", if not busy and empty == nil then "kit-w-secret-ok" else nil, "is-primary")
	if empty then review.p.title = "Fill in " .. secret_fields[empty] end
	local foot = { review }
	return overlay("kit-secret", secret_titles[form.kind], "lock", close, { U.div("kit-ib", kids, "kit-secret") }, foot, true)
end

function V.bar(st, button, place, ny)
	if place == "foot" then
		if Write.hold_sheet(st) then return nil end
		if st.write_busy and st.write.request then
			return U.div("sph-kit-bar", { U.wait_spinner("Kit") }, "kbar")
		end
	end
	local parked = st.write.parked
	local dk = if ny then " kit-only-dk" else ""
	local dk_lines, dk_controls = 0, 0
	if st.write.form or folder_draft(st) or learned_draft(st) or Write.secret_draft(st) then return nil end
	local draft, req = st.write.plan, st.write.request
	local items = if st.write.picked then Write.picks(st) else {}
	-- A selection with no pick that can move: a Mac pane has no Done of the phone's bar, so its bar ends it.
	local empty = place == "foot" and #items == 0 and not req and (st.chip_extra ~= nil or not st.selected) and Write.selecting(st)
	if not (req or parked or empty or st.consent_pending or #items > 0 or st.undo or st.local_undo or st.write_busy or st.write.error
		or st.recover_id or st.recovery) then return nil end
	local kids, lines, controls = {}, {}, {}
	-- A change that only waits for Undo: a phone draws it as one line (kit.css).
	local slim = false
	-- A one-item draft (`surprises` from the plan) shows its headline and its surprises; the
	-- rest (lists, project rows, counts, paths) waits under Details.
	local compact = draft and type(draft.surprises) == "table"
	local open = st.write.details == true
	local holding, held = false, 0
	-- Each line is its own block: a tone only adds its look.
	local function line(text, tone)
		if holding then
			held += 1
			if not open then return end
		end
		table.insert(lines, U.text("kit-draft-t" .. (if tone then " " .. tone else ""), text, "line" .. #lines))
	end
	local action = if st.write_busy then nil else true
	-- A change that waits for recovery refuses the picks and the parked draft (`Write.act`): their buttons are off.
	local free = not (st.recover_id or st.consent_pending)
	local owner = Write.owner_result(st)
	local changed = not owner and draft and st.write.error and st.write.error:find("The draft changed", 1, true)
	if changed then line(st.write.error, "kit-write-error") end
	if empty then
		table.insert(kids, button("clear", "Done", "kit-chip-clear", "sph-kit-bar-x", "x"))
		local extra = #(st.chip_extra or {})
		line(if extra > 0 then extra .. " picked · cannot move" else "Pick items")
	end
	if (req or #items > 0) and place ~= "sheet" then
		table.insert(kids, button("clear", if req then "Cancel draft" else "Clear picks", if action and free then "kit-w-clear" else nil, "sph-kit-bar-x", "x"))
	end
	if draft then
		line(Write.summary(st, draft), "kit-strong")
		if compact then
			for _, text in draft.surprises do line(home_short(text, st.model.home), "kit-strong") end
			holding = true
		end
		-- The headline counts more than three spheres that lose items: Details names them.
		if draft.loses and #draft.loses > 3 then
			local names = {}
			for _, row in draft.loses do table.insert(names, row.sphere) end
			line("Lose items: " .. table.concat(names, ", "))
		end
	end
	if draft and draft.op == "break-link" then line("Keep the current policy without its template.") end
	-- Restore: the reach of each sphere the restored file changes.
	if draft and type(draft.restore) == "table" then
		local function reach(r)
			if not r then return "No sphere" end
			local parts = {}
			if #(r.bundles or {}) > 0 then table.insert(parts, "Uses " .. table.concat(r.bundles, ", ")) end
			if #(r.allow or {}) > 0 then table.insert(parts, "Allows " .. table.concat(r.allow, ", ")) end
			if #(r.deny or {}) > 0 then table.insert(parts, "Denies " .. table.concat(r.deny, ", ")) end
			return if #parts == 0 then "Nothing" else table.concat(parts, " · ")
		end
		-- What the restore adds to and takes from one list of a sphere's reach.
		local function changes(parts, before, after, gain, lose)
			local had, has = {}, {}
			for _, name in before or {} do had[name] = true end
			for _, name in after or {} do has[name] = true end
			local added, removed = {}, {}
			for _, name in after or {} do if not had[name] then table.insert(added, name) end end
			for _, name in before or {} do if not has[name] then table.insert(removed, name) end end
			if #added > 0 then table.insert(parts, gain .. " " .. table.concat(added, ", ")) end
			if #removed > 0 then table.insert(parts, lose .. " " .. table.concat(removed, ", ")) end
		end
		-- The Mac's line has both full reaches. A phone has no room for them: its
		-- line names only what changes (kit.css shows one of the two).
		for _, sphere in draft.restore.spheres or {} do
			local before, after = sphere.before, sphere.after
			line(sphere.name .. ": " .. reach(before) .. " → " .. reach(after), "kit-only-dk")
			if not before then line(sphere.name .. ": New sphere · " .. reach(after), "kit-only-ph")
			elseif not after then line(sphere.name .. ": No sphere after the restore", "kit-only-ph")
			else
				local parts = {}
				changes(parts, before.bundles, after.bundles, "Uses", "Stops using")
				changes(parts, before.allow, after.allow, "Allows", "Stops allowing")
				changes(parts, before.deny, after.deny, "Denies", "Stops denying")
				if before.projects_folder ~= after.projects_folder then
					table.insert(parts, "Projects folder " .. (if after.projects_folder then Model.short(after.projects_folder, st.model.home) else "none"))
				end
				if #parts > 0 then line(sphere.name .. ": " .. table.concat(parts, " · "), "kit-only-ph") end
			end
		end
		if #(draft.restore.spheres or {}) == 0 then line("No sphere changes its reach.") end
	end
	if draft then
		local attachments = draft.reach and draft.reach.attachments
		if attachments and #attachments > 0 then line("Attach list " .. draft.reach.list .. " to " .. table.concat(attachments, ", ")) end
		for _, change in (draft.reach and draft.reach.policyChanges) or (draft.proposal and draft.proposal.policyChanges) or {} do
			local scope = if type(change.sphere) == "string" then change.sphere else "Outside spheres"
			local action_text = if change.pattern then "adds deny pattern " elseif change.after.open then "policy allows " else "policy denies "
			line(scope .. ": " .. action_text .. change.member .. " · Not checked", "kit-strong")
		end
		for _, change in (draft.proposal and draft.proposal.patternChanges) or {} do
			line(change.sphere .. ": " .. Model.pattern_change(change), "kit-strong")
		end
		for _, change in (draft.proposal and draft.proposal.sourceChanges) or {} do
			local name = if change.project then Model.short(change.project, st.model.home) else change.sphere
			line((if name then name .. ": " else "") .. Model.source_change(change, st.model.home, true), "kit-strong")
		end
		for _, order in (draft.proposal and draft.proposal.sourceOrders) or {} do
			local scope = if order.project then Model.short(order.project, st.model.home) else order.sphere
			local title, before, after = Model.source_order(order, st.model.home, true)
			line((if scope then scope .. ": " else "") .. title, "kit-strong")
			line(before)
			line(after)
		end
		-- Projects that share a line share it once: the same item change, the same reason a check did not run.
		local shared, shared_order = {}, {}
		local function share(text, folder)
			if not shared[text] then shared[text] = {}; table.insert(shared_order, text) end
			table.insert(shared[text], folder)
		end
		-- A project's items, grouped by how they change.
		for _, change in draft.changes or {} do
			local groups, order = {}, {}
			for _, item in change.items do
				local how = item.before .. " → " .. item.after
					.. (if item.shadowedBy then " by " .. Model.short(item.shadowedBy, st.model.home) else "")
				if not groups[how] then groups[how] = {}; table.insert(order, how) end
				table.insert(groups[how], item.name)
			end
			local parts = {}
			for _, how in order do table.insert(parts, table.concat(groups[how], ", ") .. ": " .. how) end
			share((if change.estimate then "Estimate · " else "") .. table.concat(parts, " · "), Model.short(change.project, st.model.home))
		end
		local counts = {}
		for i, project in draft.after.projects do
			local before = draft.before.projects[i]
			local folder = Model.short(project.path, st.model.home)
			local was, now = unchecked_reason(before), unchecked_reason(project)
			if was or now then
				share(if was == now then "Not checked: " .. now
					elseif not was then "Not checked after the change: " .. now
					elseif not now then "Not checked before the change: " .. was
					else "Not checked: " .. was .. " → " .. now, folder)
			end
			if same_check(before, project) and (before.count ~= project.count or before.tokens ~= project.tokens) then
				table.insert(counts, folder .. ": " .. (if (before.unchecked and not before.checked) or (project.unchecked and not project.checked) then "Estimate · " else "") .. change_count(before, project))
			end
		end
		for _, text in shared_order do line(projects_text(shared[text]) .. " · " .. text) end
		-- Many count lines wait under Details.
		if #counts <= 3 or open or compact then for _, text in counts do line(text) end end
		if #counts > 3 and not compact then table.insert(controls, button("details", if open then "Hide details" else "Details", "kit-w-details", "kit-quiet")) end
		if draft.op == "remove-link" then
			local link = draft.steps[1]
			line(Model.short(link.paths[1], st.model.home) .. " → " .. Model.short(link.target, st.model.home))
		elseif #draft.after.projects == 0 and not draft.kitFolder then line("Kit has no projects folder to check for this draft.") end
		for _, warning in draft.warnings do
			-- A surprise already shows above Details.
			if compact and table.find(draft.surprises, warning) then continue end
			line(if warning == "This leaves Learned. Every sphere that did not deny it had it."
				then "New sessions that do not use this bundle may lose the moved Learned skills." else home_short(warning, st.model.home))
		end
		if draft.reach then
			for _, copy in draft.reach.copies do line(Model.short(copy, st.model.home)) end
		end
		for _, step in draft.steps do
			if step.command then line(table.concat(step.command, " ")) end
		end
		holding = false
		if held > 0 then table.insert(controls, button("details", if open then "Hide details" else "Details", "kit-w-details", "kit-quiet")) end
		if st.write.stale and not owner and not st.recover_id then line("The scan changed. Apply checks this draft again.") end
		-- A direct change with no surprise applies at once: no Apply while that runs.
		local verb = if draft.op == "remove-link" then label[draft.op] .. " " .. draft.selection[1].name
			elseif draft.op == "delete" then "Delete " .. (if #(draft.selection or {}) > 1
			then tostring(#draft.selection) .. " items" else (draft.selection and draft.selection[1] and draft.selection[1].name or "")) else nil
		if not st.recover_id and not (st.write.auto and st.write_busy) then table.insert(controls, apply_button(draft, button, action and not owner, verb)) end
	elseif parked then
		-- Kit takes no other change until then (`Write.act`).
		if free then
			line("Resume or discard the draft before you change Kit", if ny then "kit-only-dk" else nil)
			if ny then dk_lines += 1 end
		end
		table.insert(controls, button("resume", "Resume draft", if action and free then "kit-w-resume" else nil, "is-primary" .. dk))
		table.insert(controls, button("discard", "Discard draft", if action and free then "kit-w-discard" else nil, dk))
		if ny then dk_controls += 2 end
	elseif #items > 0 and not (req and owner) then
		local hidden = 0
		for _, item in items do if item.shown_at ~= st.layout_generation then hidden += 1 end end
		if hidden > 0 then line(tostring(hidden) .. (if hidden == 1 then " pick outside this view" else " picks outside this view")) end
		local fits = #items <= Write.MOST_PICKS
		line(tostring(#items) .. " picked" .. (if fits then "" else " · move or delete " .. Write.MOST_PICKS .. " at most"))
		table.insert(controls, button("move", label.move, if fits and free then "kit-w-picks-move" else nil))
		local seen = Write.seen_picks(st)
		if #seen > 0 then
			table.insert(controls, button("seen", if st.review == "new" then "Keep in Learned" else "Dismiss",
				"kit-seen-picks=" .. Write.pick_token(st, seen), "kit-quiet"))
		end
		table.insert(controls, button("delete", "Delete", if fits and free then "kit-w-picks-delete=" .. Write.pick_token(st, items) else nil, "kit-del"))
	end
	if st.write.error then
		if st.write.stage_again and st.recover_id then table.insert(controls, button("stage-again", "Stage again", "kit-w-stage-again")) end
		if not changed then
			local text, path = error_text(st, button, controls)
			line(text, "kit-write-error")
			if path then line(path, "kit-folder-path") end
		end
		if st.write.refusal then table.insert(controls, button("refusal-open", st.write.refusal.label, "kit-w-refusal-open")) end
		plaintext_controls(st, button, lines, controls)
		if Write.can_replace(st) then table.insert(controls, button("replace", "Replace", "kit-w-replace")) end
		if st.write.manual then table.insert(controls, button("copy", "Copy edit", "kit-w-copy-edit")) end
		if st.write.manual and type(st.write.manual.text) == "string" and type(st.write.manual.target) == "string" then
			table.insert(controls, button("open-edit", "Open in editor", "kit-w-open-edit"))
		end
		if not owner and req and st.write.consentTarget then
			table.insert(controls, button("consent", "Allow changes…", "kit-w-consent=" .. st.write.consentTarget))
		elseif not owner and req and not draft and st.write.error:find("The draft changed", 1, true) then
			table.insert(controls, button("review", "Review draft", "kit-w-review-stale"))
		end
	end
	if st.recovery then
		local choices = { finish = "Finish", ["finish Undo"] = "Finish Undo", keep = "Keep disk as it is", ["put-back"] = "Put back", ["cancel-put-back"] = "Cancel Put back" }
		for _, choice in st.recovery.actions do table.insert(controls, button("recover-" .. choice, choices[choice], "kit-w-recover-choice=" .. choice)) end
	elseif st.recover_id and not st.write_busy then
		-- `recover_id` guards every write while it runs; Recover… is for one that a reload or a failure left.
		table.insert(controls, button("recover", "Recover…", "kit-w-recover"))
	end
	-- Recent changes: every change that Kit can still undo, from the line beside the last one.
	local function history_button()
		return button("history", "Recent changes", "kit-w-history", "sph-kit-bar-x", "history")
	end
	if st.consent_pending and not st.write_busy then
		table.insert(controls, button("recover-consent", "Recover consent", "kit-w-recover-consent", "is-primary"))
	elseif st.local_undo and not st.recover_id and not draft and #items == 0 and not req then
		-- A set-aside (Dismiss, Keep in Learned, Not a secret, Not now) is the newest change: its Undo is local.
		slim = #kids == 0 and #lines == dk_lines and #controls == dk_controls and not st.write.error
		line(st.local_undo.what)
		table.insert(controls, button("undo", "Undo", "kit-undo-local", "kit-undo"))
		if st.undo then table.insert(controls, history_button()) end
	elseif st.undo and not st.recover_id and not draft and #items == 0 and not (req and owner) then
		-- While items are picked the bar is theirs; Undo returns when they clear.
		-- One line only when the bar holds nothing else: a request's Cancel draft must stay in view.
		slim = #kids == 0 and #lines == dk_lines and #controls == dk_controls and not st.write.error
		line(V.undo_line(st))
		local node = lines[#lines]
		if st.undo.full and node then
			node.p.title = st.undo.full
			node.p.attrs = node.p.attrs or {}
			node.p.attrs["aria-label"] = st.undo.full
		end
		local action = action and not Write.source_end_blocked(st)
		local undo_id = st.undo.receipt or st.undo.id
		table.insert(controls, button("undo", "Undo", if action and undo_id then "kit-w-undo=" .. undo_id else nil, "kit-undo"))
		table.insert(controls, history_button())
	end
	if place == "sheet" then
		if st.write_busy then table.insert(controls, U.wait_spinner("Kit")) end
		return lines, controls
	end
	local mac_only = (dk_lines > 0 or dk_controls > 0) and #kids == 0 and #lines == dk_lines and #controls == dk_controls and not st.write_busy
	if #lines > 0 then
		table.insert(kids, U.div("kit-draft", if draft then { U.icon("pen"), U.div("kit-draft-lines", lines, "lines") }
			else { U.div("kit-draft-lines", lines, "lines") }, "draft"))
	end
	if st.write_busy then table.insert(controls, U.wait_spinner("Kit")) end
	for _, control in controls do table.insert(kids, control) end
	return U.div("sph-kit-bar" .. (if req or #items > 0 then " is-live" else "") .. (if slim then " is-slim" else "") .. (if mac_only then " kit-only-dk" else ""), kids, "kbar"), slim
end

-- The one bar of a host that does not manage the Kit: a set-aside is this host's own record, so its Undo works there.
function V.local_bar(st, button)
	if not st.local_undo then return nil end
	return U.div("sph-kit-bar is-slim", { U.div("kit-draft", { U.div("kit-draft-lines", { U.text("kit-draft-t", st.local_undo.what, "line0") }, "lines") }, "draft"),
		button("undo", "Undo", "kit-undo-local", "kit-undo") }, "kbar")
end

-- The line beside Undo names the change.
function V.undo_line(st)
	if st.undo.target then return "Allow changes in " .. Model.short(st.undo.target, st.model.home) end
	return st.undo.what or ((label[st.undo.op] or st.undo.op):gsub("…$", ""))
end

local function blocked_text(st, row)
	if row.blocked == "later" and row.by then return "Changed again by " .. Write.summary(st, row.by.draft, row.by.request or {}) end
	if row.blocked == "changed" then return "Changed on disk" end
	if row.blocked == "newest" then return "Undo only as the newest change" end
	if row.blocked == "access" then return "No write access" end
	if row.blocked == "managed" then return "Managed on " .. row.host end
	return "Finish the last change first"
end

-- Recent changes on this host, newest first, each with its Undo or why it has none. A phone has no tooltip, so
-- a row names every sphere that loses an item, also when the line beside Undo only counted them.
function V.history(st, button, overlay)
	local history = st.history
	local rows = {}
	-- A set-aside (Dismiss, Keep in Learned, Not a secret, Not now) is the newest change and is not in the journal.
	if st.local_undo then
		table.insert(rows, U.div("kit-hist-row", { U.div("kit-hist-line", { U.text("kit-hist-t", st.local_undo.what, "t") }, "line"),
			button("local", "Undo", "kit-undo-local", "kit-hist-undo") }, "local"))
	end
	for i, row in history.entries or {} do
		local mine = st.undo and st.undo.id == row.id
		local line = if mine and st.undo.what then st.undo.full or st.undo.what
			else Write.summary(st, row.draft, row.request or {}, true)
		local text = { U.text("kit-hist-t", line, "t") }
		local side
		if row.recover and not row.blocked then
			table.insert(text, U.text("kit-hist-why", if row.recover == "undo" then "Undo stopped before it finished"
				else "Stopped before it finished", "why"))
		end
		if row.blocked then table.insert(text, U.text("kit-hist-why", blocked_text(st, row), "why"))
		elseif history.busy == row.id then side = U.wait_spinner(if row.recover then "Recover" else "Undo")
		elseif row.recover then
			-- A page that already holds a recovery has its own bar for it, one at a time.
			if not (st.recover_id or st.recovery or st.consent_pending) then
				side = button("u" .. i, "Recover…", if not (st.write_busy or history.busy) then "kit-w-history-recover=" .. row.id else nil,
					"kit-hist-undo")
				side.p.attrs["aria-label"] = "Recover " .. line
			end
		else
			side = button("u" .. i, "Undo", if not (st.write_busy or history.busy) then "kit-w-history-undo=" .. row.id else nil, "kit-hist-undo")
			side.p.attrs["aria-label"] = "Undo " .. line
		end
		table.insert(rows, U.div("kit-hist-row", { U.div("kit-hist-line", text, "line"), side }, "r" .. row.id))
	end
	if history.error then table.insert(rows, U.text("kit-write-error", history.error, "error")) end
	if not history.entries then
		if history.loading then table.insert(rows, U.wait_spinner("Recent changes")) end
	elseif #history.entries == 0 and not st.local_undo then table.insert(rows, U.text("kit-ro", "No change to undo on this host.", "none")) end
	return overlay("kit-history", "Recent changes", "history", "kit-w-history-close", { U.div("kit-ib", rows, "ib") }, {})
end

function V.sheet(st, button, overlay, field)
	local secret = st.secrets and st.secrets.form
	if secret then return secret_form(st, secret, button, overlay, field) end
	local sheet = st.write.form
	local secret_plan = not sheet and Write.secret_draft(st)
	if secret_plan then return review_secret(st, secret_plan, button, overlay) end
	if not sheet then
		local learned = learned_draft(st)
		if learned then return review_learned(st, learned, button, overlay) end
		local draft = folder_draft(st)
		if draft then return review_folder(st, draft, button, overlay) end
		return nil
	end
	local kind = if sheet.kind == "file-in" then "move" else sheet.kind
	local item = Write.item(st, sheet.item)
	-- Kit takes no write action while a call runs, so closing waits with the rest.
	local close = if not st.write_busy then "kit-w-close" else nil
	-- A sheet has no Cancel: esc, the phone's pull and a tap outside close it (a form with
	-- typed text keeps its draft, kit_write `reopen`). The foot holds only verbs.
	local kids, foot = {}, {}
	local function add(text, key, class) table.insert(kids, U.text(class or "kit-note-text", text, key)) end
	local assignment = kind == "project-attach" or kind == "bundle-projects"
	local function choices()
		local rows = Write.choices(st, sheet)
		local digits = Write.digit_rows(rows)
		for _, row in rows do
			local digit = table.find(digits, row)
			local hint = if row.count then U.plural(row.count, "item", "items") else row.hint or ""
			local title = if assignment then (if row.path then row.path .. " · " .. hint else hint .. " · " .. row.text) else row.text
			local text = U.text("sph-value", row.text, "title")
			if row.path then text = U.div("kit-off-t", { text, U.text("kit-off-why", row.path, "path") }, "bundle") end
			table.insert(kids, U.el("button", { key = row.key, title = title,
				attrs = if assignment then { ["aria-label"] = title } else nil,
				class = "sph-choice-row" .. (if assignment then " kit-assignment" else "")
					.. (if row.act then "" else " is-current") .. (if row.act and row.act == sheet.choice then " is-cur" else ""),
				actions = row.act and { click = row.act } or nil }, nodes(U.icon(row.icon), text,
					U.text("kit-o kit-to-w", hint, "hint"),
					-- The digit that takes the row.
					if digit then U.keycap({ keys = { tostring(digit) } }) else nil)))
		end
		return #rows
	end
	if kind == "handoff" then
		local reason = item and Write.handoff_reason(item)
		if not reason or item.owner_stale then
			add("The source changed. Close this sheet and check the item again.", "changed")
		else
			add(reason, "owner", "kit-ro")
			local owner = item.owner or item.group.owner
			local command = Write.owner_command(item)
			local source = Write.owner_source(st)
			if owner and owner.link then
				add("Move only this link in the file manager. Leave the repository in place.", "how")
				add(Model.short(owner.link, st.model.home), "link", "kit-folder-path")
			elseif owner and owner.kind == "skills-cli" then
				add(if sheet.moving then "Remove the skill with npx skills before installing it elsewhere."
					else "Run this command in a terminal to remove the skill.", "how")
			end
			if command then
				add(command, "command", "kit-ro is-mono")
				table.insert(foot, button("copy", "Copy", "kit-w-owner-copy=" .. st.stamp, "is-primary"))
			elseif not (owner and owner.link) then
				add(Model.short(source or item.path, st.model.home), "path", "kit-folder-path")
			end
			if source then table.insert(foot, button("open", "Open source", "kit-owner-open=" .. source)) end
		end
		local verb = if sheet.moving then "Move" elseif item then Write.delete_label(item) else label.delete
		return overlay("kit-write", verb .. (if item then " " .. item.name else ""), "box", close, { U.div("kit-ib", kids, "kit-write") }, foot)
	elseif kind == "move" then
		choices()
	elseif assignment then
		add(Write.assignment_label(st, sheet.project or sheet.target), "target", "kit-folder-path")
		if kind == "bundle-projects" and not sheet.detach_only then
			local buf = sheet.buffers.project
			local problem = Write.form_problem(st, sheet)
			local bad = problem and (buf.text:sub(1, 1) == "/" or buf.text:sub(1, 2) == "~/")
			table.insert(kids, U.div("kit-field" .. (if bad then " is-bad" else ""), {
				U.text("kit-fl", "Project folder", "label"),
				field(buf, "editor", "Search or enter a path", true),
			}, "field-project"))
			if bad then add(problem, "problem", "kit-write-error") end
			-- The arrows give Return to a row; the field gives it to Review.
			if not problem then
				table.insert(foot, button("review", "Review change", "kit-w-review", if sheet.choice then nil else "is-primary"))
			end
		end
	elseif kind == "adopt-bundle" and not sheet.target then
		add("Kit moves the bundle's files into the Kit folder and leaves links at the old paths. Agents keep their items.", "lede")
		local shown = choices()
		-- A bundle with nothing to move shows why, and opens where its items live.
		for i, bundle in st.model.bundles do
			local block = bundle.adoptBlock
			if not (block and bundle.adoptable and bundle.exists and not bundle.managedSource) then continue end
			shown += 1
			local why = if block.why == "empty" then "It has no Kit items."
				elseif block.target then "Its items are links into " .. Model.short(block.target, st.model.home) .. ". Edit them there."
				else "Its items are links to other folders. Edit them there."
			local row = { U.icon("box"), U.div("kit-off-t", { U.text("sph-value", bundle.ownSphere or bundle.label, "name"),
				U.text("kit-off-why", why, "why") }, "t") }
			if block.target then table.insert(row, button("open", "Open", "kit-w-adopt-open=" .. block.target, "kit-off-open")) end
			table.insert(kids, U.div("kit-off", row, "off" .. i))
		end
		if shown == 0 then add("No bundle outside the Kit folder can move", "none") end
	elseif kind == "cell" and item then
		add(item.name .. " · " .. sheet.column, "item", "kit-strong")
		if sheet.limits then add(sheet.limits, "restriction") end
		if sheet.why then add(sheet.why, "why") end
		choices()
	elseif kind == "give" and item then
		add(item.name, "item", "kit-strong")
		choices()
	elseif kind == "consent" then
		local targets = sheet.targets or { sheet.target }
		add(if #targets > 1 then "Kit changes files in these folders only after you allow it on this host. It asks once."
			else "Kit changes files in this folder only after you allow it on this host. It asks once.", "consent")
		for i, target in targets do add(Model.short(target, st.model.home), if i == 1 then "path" else "path" .. i, "kit-folder-path") end
		if sheet.missing and #sheet.missing > 0 then
			add("This host still needs", "needs", "kit-strong")
			for i, path in sheet.missing do add(Model.short(path, st.model.home), "need" .. i, "kit-folder-path") end
		end
		if st.consent_pending then
			table.insert(foot, button("recover-consent", "Recover consent", if not st.write_busy then "kit-w-recover-consent" else nil, "is-primary"))
		else table.insert(foot, button("grant", "Allow", if not st.write_busy then "kit-w-grant=" .. sheet.target else nil, "is-primary")) end
	else
		local missing = kind == "new-list" and not item
		if missing then add("Kit cannot find this item. Copy your text to keep it.", "missing", "kit-write-error") end
		if kind == "adopt-bundle" and sheet.target then
			add("Name the bundle in the Kit folder.", "lede")
			add(Model.short(sheet.target, st.model.home), "source", "kit-folder-path")
		end
		-- What the verb still needs, live: under its field once that holds text, and as the verb's title.
		local problem, at = Write.form_problem(st, sheet)
		for _, name in sheet.order do
			local bad = problem and at == name and sheet.buffers[name].text ~= ""
			table.insert(kids, U.div("kit-field" .. (if bad then " is-bad" else ""), {
				U.text("kit-fl", field_labels[name], "label"),
				field(sheet.buffers[name], "editor", field_labels[name], mono[name] == true),
			}, "field-" .. name))
			if bad then add(problem, "problem-" .. name, "kit-write-error") end
		end
		if kind == "new-bundle" then
			add("Who gets it", "reach", "kit-fl")
			local spheres = {}
			for i, col in st.model.columns do
				table.insert(spheres, button("s" .. i, col.name, "kit-w-sphere=" .. col.name, nil, nil, sheet.spheres[col.name] == true))
			end
			table.insert(kids, U.div("kit-seg", spheres, "spheres"))
		elseif kind == "new-list" then
			table.insert(kids, U.div("kit-seg", { button("restricted", "Restricted", "kit-w-restricted", nil, nil, sheet.restricted == true) }, "restriction"))
		end
		-- A new list, bundle or Kit folder names its result: its verb makes it, and Undo takes it back.
		-- Move to Kit and Use existing Kit folder show their draft first.
		local verb = if Write.owner_recheck(Write.owner_result(st)) then "Check again"
			elseif kind == "new-list" or kind == "new-bundle" then "Create" elseif kind == "setup-folder" then "Set up" else "Review change"
		local review = button("review", verb, if not st.write_busy and #sheet.order > 0 and not missing and not problem then "kit-w-review" else nil, "is-primary")
		if problem then review.p.title = problem end
		table.insert(foot, review)
	end
	if st.write_busy then table.insert(kids, U.wait_spinner("Kit")) end
	if st.write.error then
		local text, path = error_text(st, button, foot)
		add(text, "error", "kit-write-error")
		if path then add(path, "owner-path", "kit-folder-path") end
		if st.write.refusal then table.insert(foot, 1, button("refusal-open", st.write.refusal.label, "kit-w-refusal-open")) end
		plaintext_controls(st, button, kids, foot)
	end
	-- Keep a refusal above a long list of choices, next to the folder.
	if assignment and choices() == 0 then
		if kind == "project-attach" then add("No other bundles available", "none")
		elseif sheet.detach_only then add("No projects use this bundle", "none")
		elseif sheet.buffers.project.text ~= "" and not sheet.buffers.project.text:match("^~?/") then
			add("No matching project. Enter an absolute path or a path starting with ~/.", "none")
		end
	end
	local form = U.div("kit-ib", kids, "kit-write")
	local several = kind == "consent" and sheet.targets and #sheet.targets > 1
	local title = if sheet.detach_only then label["detach-bundle"] elseif kind == "give" then "Give to " .. sheet.column else label[kind] or (if kind == "cell" then "Who gets it"
		elseif several then "Let Kit change these folders" else "Let Kit change this folder")
	return overlay("kit-write", title, if assignment then "folder" elseif kind == "move" then "arrow-right" elseif kind == "give" then "plus" else "pen", close, { form }, foot,
		kind == "move" or kind == "cell" or kind == "give")
end

return V
