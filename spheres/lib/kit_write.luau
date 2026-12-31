--!nonstrict
local Edit = require("./textedit")
local Model = require("./kit_model")
local Paths = require("./move_paths")
local Write = {}
local labels = { move = "Move to…", remove = "Move to the Shelf", delete = "Delete", ["remove-link"] = "Remove link", replace = "Replace",
	edit = "Edit", deny = "Deny", lift = "Lift deny", allow = "Allow", ["other-list"] = "Other list…", ["new-list"] = "New list…",
	["new-bundle"] = "New bundle…" }
labels["file-in"] = labels.move -- Old journal entries can still be undone.
labels["break-link"] = "Break link"
labels.relink = "Use template"
labels["new-sphere"] = "Set up project"
labels["setup-folder"], labels["adopt-bundle"], labels["init-existing"] = "Set up Kit folder", "Move to Kit", "Use existing Kit folder"
labels["source-add"], labels["source-adopt"], labels["source-update"], labels["source-remove"], labels["source-clash"] =
	"Add source", "Move to Kit", "Update source", "Remove source", "Change skill order"
labels["source-attach"] = "Also use"
labels["source-detach"] = "Stop using"
labels["attach-bundle"] = "Also use"
labels["detach-bundle"] = "Stop using"
labels["bundle-projects"], labels["project-attach"] = "Use in project", "Use bundle"
labels["move-learned"] = "Move learned skill"
labels["restore-policy"] = "Restore spheres file"
labels["secret-store"], labels["secret-move"], labels["secret-keychain"], labels["secret-add-recipient"] =
	"Store as secret", "Move to secrets", "Use Keychain entry", "Add a host"
Write.labels = labels

local function buffer(value)
	local buf = { text = "", cursor = 0 }
	Edit.set(buf, value or "")
	return buf
end

function Write.item(st, key)
	return key and st.model.items[st.model.by_key[key]]
end

local function now(st)
	return if st.api and st.api.now then st.api.now() else 0
end

-- A cell or chip that names its result shows that result at once, breathing, until the write and the
-- scan after it end (C11). `st.optimistic` is the change in flight; `st.cell_queue` holds cells clicked
-- while it runs, which apply in turn. A mark older than this cap draws the scan's state again.
local OPTIMISTIC_MS = 60 * 1000
local READY_MS = 60 * 1000

-- The result a pending change gives the item in the column, and whether it waits in the queue:
-- "open" or "deny", or nil.
function Write.pending_cell(st, item, col)
	local function matches(row)
		return row.path == item.path and row.name == item.name and row.kind == item.kind
	end
	local flight = st.optimistic
	if flight and now(st) - flight.at < OPTIMISTIC_MS and matches(flight) and table.find(flight.spheres, col.name) then
		return flight.after
	end
	for _, row in st.cell_queue or {} do
		if matches(row) and row.column == col.name and now(st) - row.at < OPTIMISTIC_MS then return row.after, true end
	end
	return nil
end

-- What a quick click on this cell changes now: "deny" an open cell, "open" a lift of a list's deny or a Give,
-- and the list that the lift takes the item out of.
-- A Give waits only if it needs no sheet. Remember which change and destination the press meant.
local function quick_result(st, item, col)
	if Write.left_out(item, col) then
		local _, give, destination = Write.give_count(st, item, col)
		if give then return "open", nil, give, destination end
		return nil
	end
	local cell = Model.cell(item, col)
	if cell.manual then return nil end
	if cell.tone == "open" then return "deny" end
	if cell.tone == "deny" and cell.list ~= nil then return "open", cell.list end
	return nil
end

Write.quick_result = quick_result

-- Whether the cell or chip takes a click: it gives the item to a sphere that does not get it (the second
-- result), or denies or lifts there.
function Write.cell_takes(st, item, col)
	if Write.left_out(item, col) then
		local count, quick = Write.give_count(st, item, col)
		return count > 0 and (not st.write_busy or quick ~= nil and Write.queues(st)), count > 0
	end
	return Write.can_deny(item), false
end

-- Kit's own write runs: a direct change, an Apply or an Undo. A gesture made meanwhile waits its turn.
function Write.queues(st)
	local flight = st.optimistic
	return st.write_busy == true and (flight ~= nil and not flight.done
		or st.recover_id ~= nil and (st.recover_op == "apply" or st.recover_op == "undo"))
end

-- What a direct change does, as its button names it: its op, but Turn on and Make conditional apart from the
-- other edits, which have no button of their own.
local function verb_of(st, draft)
	local fields = draft.op == "edit" and draft.fields
	if fields and fields.enabled ~= nil then return "on" end
	if fields and fields.alwaysApply == st.api.json.null then return "conditional" end
	return draft.op
end

-- The verb of a direct change that takes this item, in flight or queued (`queued` second): its row, pane and
-- buttons show it at once.
function Write.pending_item(st, item)
	local flight = st.optimistic
	if flight and flight.items and now(st) - flight.at < OPTIMISTIC_MS and table.find(flight.items, item.key) then return flight.op end
	for _, row in st.cell_queue or {} do
		if row.op and row.key == item.key and now(st) - row.at < OPTIMISTIC_MS then return row.op, true end
	end
	return nil
end

-- What waits behind a write goes: the presses, and the fields left meanwhile. Their typed text stays, and shows
-- as not saved.
function Write.drop_waiting(st)
	st.cell_queue = nil
	local function drop(sheet)
		if sheet.always_queued ~= nil then Write.keep_always(st, sheet.item, sheet.always_queued) end
		sheet.unsaved, sheet.always_queued = nil, nil
	end
	if st.fields then drop(st.fields) end
	-- Fields that save now stay for the answer.
	local saving = {}
	for _, sheet in st.left_fields or {} do
		drop(sheet)
		if sheet.saving then table.insert(saving, sheet) end
	end
	st.left_fields = if #saving > 0 then saving else nil
end

-- A switch holds no text: its press that did not save stays as a draft, so the field says so.
function Write.keep_always(st, key, on)
	st.field_drafts = st.field_drafts or {}
	local drafts = st.field_drafts[key] or {}
	drafts.alwaysApply = { on = on }
	st.field_drafts[key] = drafts
end

-- The fields of the item `key`, open or left with something that still saves (`Write.leave_fields`).
local function sheet_of(st, key)
	if st.fields and st.fields.item == key then return st.fields end
	for _, sheet in st.left_fields or {} do if sheet.item == key then return sheet end end
	return nil
end

local function waits(sheet)
	return sheet.unsaved ~= nil or sheet.always_queued ~= nil or sheet.saving ~= nil
end

local function forget_left(st, sheet)
	local at = table.find(st.left_fields or {}, sheet)
	if at then table.remove(st.left_fields, at) end
	if st.left_fields and #st.left_fields == 0 then st.left_fields = nil end
end

-- Every regex and Try on text leave and save together, even if the rows change before the save runs.
local function save_name(name)
	return if name:match("^regex%-") then "try" else name
end

-- An item has one sheet: what `old`, a sheet left before, waits to save saves from `sheet`, with its newer text
-- (`field_drafts`). A row opened by its old name just after a rename gives a second sheet.
local function absorb(st, sheet, old)
	forget_left(st, old)
	local focus = sheet.focus and save_name(sheet.focus)
	for _, name in old.unsaved or {} do
		if name == focus then continue end
		sheet.unsaved = sheet.unsaved or {}
		if not table.find(sheet.unsaved, name) then table.insert(sheet.unsaved, name) end
	end
	if sheet.always_queued == nil then sheet.always_queued = old.always_queued end
end

-- The reader leaves the open item. What its fields save, or wait to, goes on behind the next item: the sheet
-- stays in `left_fields` until that ends (`run_left`), and comes back when the item opens again.
function Write.leave_fields(st)
	local sheet = st.fields
	st.fields = nil
	if not sheet or sheet.loading or not waits(sheet) then return end
	local old = sheet_of(st, sheet.item)
	if old then absorb(st, sheet, old) end
	sheet.focus, sheet.want, sheet.reload = nil, nil, nil
	st.left_fields = st.left_fields or {}
	table.insert(st.left_fields, sheet)
end

-- A click on a cell while a change runs waits its turn instead of being lost; a second click on a waiting cell
-- takes it back out. The scan after the change drains the queue.
local function enqueue_cell(st, item, value)
	local col = st.model.columns[tonumber(value) or 0]
	local flight = st.optimistic
	if not col or not Write.queues(st) or not (Write.can_deny(item) or Write.left_out(item, col)) then return end
	if flight and not flight.done and flight.path == item.path and flight.name == item.name and flight.kind == item.kind
		and table.find(flight.spheres, col.name) then return end
	local queue = st.cell_queue or {}
	for i, row in queue do
		if row.key == item.key and row.column == col.name then
			table.remove(queue, i)
			st.cell_queue = if #queue > 0 then queue else nil
			return
		end
	end
	local after, list, give, destination = quick_result(st, item, col)
	if not after then return end
	table.insert(queue, { key = item.key, path = item.path, name = item.name, kind = item.kind, column = col.name,
		after = after, list = list, give = give, destination = destination, at = now(st) })
	st.cell_queue = queue
end

-- Defined below: a queued press plans through them.
local project_draft: any
local plan: any

-- The direct verbs that wait behind a write, as the cells do: what the press changes (its row's and button's
-- mark) and whether the item still offers it.
local QUEUED = {
	["kit-w-delete"] = { op = "delete", offered = function(item) return Write.can_item(item) end },
	["kit-w-move"] = { op = "move", offered = function(item) return Write.can_move(item) or Write.handoff_reason(item) ~= nil end },
	["kit-w-shelf"] = { op = "remove", offered = function(item) return Write.can_move(item) and item.group.kind ~= "shelf" end },
	["kit-w-on"] = { op = "on", offered = function(item) return item.disabled == true and Write.can_edit(item) end },
	["kit-w-conditional"] = { op = "conditional", offered = function(item) return item.kind == "rule" and Write.can_edit(item) end },
}
local PROJECT_ACTS = { ["kit-w-project-off"] = true, ["kit-w-project-on"] = true, ["kit-w-project-lift"] = true }

-- A direct verb pressed while a write runs waits with the cells; a second press takes it back out. The press that
-- repeats the change in flight does nothing.
local function enqueue_verb(st, act, value, item)
	if not item then return end
	local row = { act = act, key = item.key, path = item.path, name = item.name, kind = item.kind, at = now(st) }
	if PROJECT_ACTS[act] then
		local draft = project_draft(st, item, act, value)
		if not draft then return end
		row.draft, row.op, row.verb = draft, draft.op, act ~= "kit-w-project-lift"
		row.project, row.list = draft.inProjects[1], draft.list
	elseif act == "kit-w-cell-allow" then
		-- The hold menu's Allow on a restricted cell: a cell's gesture, which the cell shows while it waits.
		local col = st.model.columns[tonumber(value) or 0]
		if not col then return end
		row.column, row.after = col.name, "open"
	else
		local verb = QUEUED[act]
		if not verb or not verb.offered(item) then return end
		row.op = verb.op
	end
	local flight = st.optimistic
	if flight and not flight.done and row.op and flight.op == row.op and flight.project == row.project and flight.list == row.list
		and table.find(flight.items or {}, item.key) then return end
	local queue = st.cell_queue or {}
	for i, other in queue do
		if other.key == item.key and other.act == act and other.column == row.column and other.project == row.project
			and other.list == row.list then
			table.remove(queue, i)
			st.cell_queue = if #queue > 0 then queue else nil
			return
		end
	end
	table.insert(queue, row)
	st.cell_queue = queue
end

-- What a waiting press does now, or nil when the item no longer offers it: the click asked for that state.
local function queued_run(st, item, row)
	if row.draft then
		local draft = row.draft
		if not Write.can_deny(item) then return nil end
		if not row.verb then
			local found = false
			for _, entry in item.project_denies or {} do
				if entry.lift and entry.project == draft.inProjects[1] and entry.list == draft.list then found = true; break end
			end
			if not found then return nil end
		end
		-- The check that offered the verb went with the write: Kit checks the folder as it plans.
		return function()
			if row.verb then st.project_verb, st.project_error = draft.inProjects[1], nil end
			plan(st, table.clone(draft), nil, true)
		end
	end
	local col
	for _, each in st.model.columns do if each.name == row.column then col = each; break end end
	if row.act == "kit-w-cell-allow" then
		local cell = col and Model.cell(item, col)
		if not cell or cell.tone ~= "restricted" or not cell.list then return nil end
		return function() Write.act(st, row.act, tostring(col.index), item) end
	elseif row.act then
		if not QUEUED[row.act].offered(item) then return nil end
		return function() Write.act(st, row.act, nil, item) end
	end
	if not col then return nil end
	local after, list, give, destination = quick_result(st, item, col)
	if after ~= row.after or list ~= row.list or give ~= row.give or destination ~= row.destination then return nil end
	return function() Write.act(st, "kit-w-cell-quick", tostring(col.index), item) end
end

-- Runs a change that waited. It starts by itself, so it leaves the caret where the reader types by then.
local function unattended(st, run, ...)
	st.unattended = true
	local started = run(...)
	st.unattended = nil
	return started
end

-- The next waiting press, once no change, draft or sheet needs the page. One whose target no longer offers it,
-- or that waited too long, is dropped.
function Write.run_cell_queue(st)
	local queue = st.cell_queue
	if not queue or not st.model then return end
	local write = st.write
	if st.write_busy or st.recover_id or st.recovery or st.consent_pending or write.form or write.plan or write.request then return end
	while #queue > 0 do
		local row = table.remove(queue, 1)
		local item = Write.item(st, row.key)
		local run = item and now(st) - row.at < OPTIMISTIC_MS and queued_run(st, item, row)
		if run then
			if #queue == 0 then st.cell_queue = nil end
			unattended(st, run)
			return
		end
	end
	st.cell_queue = nil
end

function Write.picks(st)
	local items = {}
	for _, key in st.write.picked or {} do
		local item = Write.item(st, key)
		if item and Write.can_move(item) then table.insert(items, item) end
	end
	return items
end

-- One change moves or deletes this many items at most (engine/cli.ts `plan`).
Write.MOST_PICKS = 24

-- A selection is open: a phone's Select, also with no pick yet, or picks of either kind.
function Write.selecting(st)
	return not st.write.parked and (st.selecting == true or (st.write.picked ~= nil and #st.write.picked > 0) or st.chip_extra ~= nil)
end

-- The keys of a change stay with the selection: they never take the item under the cursor, or the open one,
-- beside a pick. A Select with no pick yet leaves them to an open item.
function Write.selection_first(st)
	return st.write.picked ~= nil or st.chip_extra ~= nil or (not st.selected and Write.selecting(st))
end

-- After a scan: `picked` holds the picks that can move and `chip_extra` the ones that cannot, and an item's
-- owner can change between scans. A pick that the scan no longer finds stays only in `picked`, whose verbs say so.
function Write.sort_picks(st)
	if not (st.write.picked or st.chip_extra) then return end
	local picked, extra = {}, {}
	for _, keys in { st.write.picked or {}, st.chip_extra or {} } do
		for _, key in keys do
			local item = Write.item(st, key)
			local to = if item then (if Write.can_move(item) then picked else extra) elseif keys == st.write.picked then picked else nil
			if to and not table.find(to, key) then table.insert(to, key) end
		end
	end
	st.write.picked, st.chip_extra = if #picked > 0 then picked else nil, if #extra > 0 then extra else nil
end

-- The picks that the open review can set aside: Keep takes new skills, Dismiss takes faults. Neither moves
-- the item, so a phone's picks that cannot move (`chip_extra`) count too.
function Write.seen_picks(st)
	local items = {}
	for _, keys in { st.write.picked or {}, st.chip_extra or {} } do
		for _, key in keys do
			local item = Write.item(st, key)
			if item and Model.can_leave(st, item) then table.insert(items, item) end
		end
	end
	return items
end

-- A recovery or a consent must be chosen: esc does not close its sheet.
function Write.must_choose(st): boolean
	return (st.recover_id or st.recovery or st.consent_pending) and true or false
end

-- Drafts and problems need a decision. A direct change leaves only Undo in the foot.
function Write.hold_sheet(st)
	local w = st.write
	if w.form or (st.write_busy and (w.auto or not w.plan)) then return false end
	if Write.must_choose(st) then return true end
	return w.request ~= nil or w.plan ~= nil or w.error ~= nil
end

function Write.pick_token(st, items)
	local indexes = {}
	for i, item in items do indexes[i] = tostring(item.index) end
	return st.stamp .. ":" .. table.concat(indexes, ",")
end

function Write.can_item(item)
	return not item.read_only and item.path:sub(1, 1) == "/" and (item.kind == "skill" or item.kind == "rule" or item.kind == "mcp"
		or item.kind == "agent" or item.kind == "command")
end

-- The same answer feeds hold rows, the inspector, picks and the keyboard.
-- Learned skills have their own journal route out of omp's folder.
function Write.handoff_reason(item)
	local group, owner = item.group, item.owner or item.group.owner
	if group.managedSource then return "Installed by a Git source" end
	if group.kind == "spheres" then return "Installed by Spheres" end
	if group.kind == "package" or (owner and owner.kind == "package") then return "Installed by omp" end
	if group.kind == "outside" then return "Project or package source" end
	if not Write.can_item(item) then return item.unavailable or "Kit cannot change this source" end
	if group.kind == "learned" and item.kind ~= "skill" then return "Installed by omp" end
	if owner then
		if owner.kind == "unmanaged" and (not owner.reason or owner.reason == "No consent on this host" or group.kind == "learned") then return nil end
		if owner.kind == "chezmoi" or owner.kind == "skills-cli" or owner.kind == "unknown" or owner.writable == false then
			return Model.owner(owner)
		end
	end
	return nil
end

function Write.can_move(item)
	return Write.handoff_reason(item) == nil
end

function Write.delete_label(item)
	return if item.owner and item.owner.link then labels["remove-link"] else labels.delete
end

function Write.can_deny(item)
	return Write.can_item(item) and item.group.kind ~= "shelf"
end

-- The sphere does not get the item, so no deny or list changes anything there: it is absent, or on the Shelf.
function Write.left_out(item, col)
	return item.group.kind == "shelf" or Model.cell(item, col).tone == "absent"
end

-- Give: what a tap on the cell, chip or hold row of a sphere that does not get the item can do there. `use`: the
-- item's bundle, which the sphere can also use (a bundle of spheres or the Kit, not the Shelf, Global, Learned, a
-- package or an outside folder); `home`: the sphere's own bundle, where the item can move. A Git source's bundle
-- joins the sphere through its source (`Write.use_source`, kit_sources).
local function give_ways(st, item, col)
	local model = st.model
	if model.managed_on or item.read_only or not Write.left_out(item, col) or Model.attached_fault(model, item, col) then
		return nil, nil
	end
	local group = item.group
	local use = if group.kind == "sphere" and group.exists ~= false and not Model.attached(model, item, col)
		and (not group.managedSource or (Write.use_source ~= nil and st.sources ~= nil and st.sources.by_bundle[group.path] ~= nil))
		then group else nil
	local home = col.home
	if home and (home.path == group.path or not Write.can_move(item)) then home = nil end
	return use, home
end

local function use_blocked(st, use)
	return use.managedSource and Write.use_source_blocked and Write.use_source_blocked(st)
end

-- Count the choices without building their hints for every cell. Only a single runnable choice also
-- returns its action and destination: a blocked source needs a sheet even when it is the only choice.
function Write.give_count(st, item, col)
	local use, home = give_ways(st, item, col)
	if use and home then return 2 end
	if home then return 1, "move", home.path end
	if not use then return 0 end
	if use_blocked(st, use) then return 1 end
	return 1, if use.managedSource then "source" else "use", use.path
end

-- Give's choices, each named by its effect: Also use brings the bundle's other items too; Move takes the item
-- from every sphere that gets it now and does not use the sphere's own bundle.
function Write.give_choices(st, item, col)
	local use, home = give_ways(st, item, col)
	local model, out = st.model, {}
	if use then
		local n = 0
		for _, other in model.items do
			if other.group == use and Model.cell(other, col).tone == "absent" then n += 1 end
		end
		-- A Git source's bundle joins through its Use in, which cannot start over picks or another change: the row
		-- says why and takes no tap (C17).
		local blocked = use_blocked(st, use)
		table.insert(out, { key = "use", text = "Also use " .. use.label .. " in " .. col.name, act = if blocked then nil else "kit-w-give-use",
			icon = "plus", hint = blocked or ("+" .. tostring(n) .. (if n == 1 then " item" else " items")) })
	end
	if home then
		local lose, where = {}, Model.short(home.path, model.home)
		for _, other in model.columns do
			local tone = Model.cell(item, other).tone
			if other ~= col and (tone == "open" or tone == "namespace") and other.home ~= home and not other.bundles_by_path[where] then
				table.insert(lose, other.name)
			end
		end
		local who = if #lose > 3 then tostring(#lose) .. " spheres" else table.concat(lose, ", ")
		table.insert(out, { key = "move", text = "Move to " .. col.name .. "'s bundle", act = "kit-w-give-move", icon = "arrow-right",
			hint = if #lose == 0 then nil else who .. (if #lose == 1 then " loses it" else " lose it") })
	end
	return out
end

-- Its fields show in its details and save in place: not on the Shelf or in Learned, not a command.
function Write.can_edit(item)
	local kind = item.group.kind
	return not item.group.managedSource and Write.can_item(item) and (kind == "sphere" or kind == "global") and item.kind ~= "command"
end

-- The folder the project field names, absolute and spelled as the planner spells it (no empty or `.`
-- parts, `..` takes the part before it), when it is a folder on this host.
local function project_folder(st)
	local path = st.project.text
	if path:sub(1, 2) == "~/" then path = st.model.home .. path:sub(2) end
	if path:sub(1, 1) ~= "/" then return nil end
	path = Model.normal(path)
	-- A draw asks this, so an ovnfs mount that stands still must not hold it.
	local fs = require("./mount_fs").of(st.api)
	if fs then
		local misses = fs.misses
		local ok, found = pcall(fs.exists, path .. "/.")
		if fs.misses ~= misses then fs.wait(st.callbacks.render) end
		if not ok or not found then return nil end
	end
	return path
end

-- A sphere's projects folder, or a folder above one: not a project of its
-- own, and the sphere's chip is where that deny is.
local function sphere_root(st, path)
	for _, col in st.model.columns do
		if Paths.under(col.project, path) then return true end
	end
	return false
end

-- Another host manages the Kit, or the owner edits the spheres file by hand.
function Write.read_only(st)
	return st.model ~= nil and (st.model.managed_on ~= nil and st.model.managed_on ~= false)
		or st.callbacks.read_only ~= nil and st.callbacks.read_only() == true
end

function Write.can_attach(bundle)
	return bundle.kind == "sphere" and not bundle.managedSource and bundle.plainDirectory == true
end

-- The project roster may spell /private/tmp as /tmp. Use the scan's spelling for changes.
function Write.assignment_label(st, path)
	return Model.short(Paths.canon(path), st.model.home)
end

local function project_bundle(st, path)
	local key = Paths.canon(path)
	for _, b in st.model.bundles do
		if b.kind == "sphere" and not b.managedSource and Paths.canon(b.path) == key then return b end
	end
	return nil
end

local function assigned(bundle, project)
	if not bundle.projects then return nil end
	local key = Paths.canon(project)
	for _, folder in bundle.projects do
		if Paths.canon(folder) == key then return folder end
	end
	return nil
end

local function project_path(st, text)
	if text:sub(1, 2) == "~/" then text = st.model.home .. text:sub(2) end
	return if text:sub(1, 1) == "/" then Model.normal(text) else nil
end

local function project_problem(st, path)
	if not path then return "Enter an absolute project folder path" end
	if path == "/" or Paths.under(st.model.home, path) or sphere_root(st, path) then
		return "Choose one project, not a folder that holds projects"
	end
	return nil
end

-- The project change for the folder the field names, as soon as it names a folder: Off by default,
-- and Kit checks that folder as it plans (`inProjects`). A check of this folder decides instead: Off
-- where omp loads the item, On where a list that only this project's entry uses denies it
-- (`projectLists` of the check), none where it is off for another reason. A folder whose entry the
-- Projects list already shows offers its Turn on there.
function Write.project_action(st, item)
	local path = project_folder(st)
	if not path then return nil end
	-- A sphere's own folder takes no new deny here (its chip does), but a deny it has lifts.
	local root = sphere_root(st, path)
	local result = st.project_result
	if result and result.checked and result.item_path == item.path and result.kind == item.kind and result.name == item.name
		and st.project.text == result.typed then
		local cell = result.cell
		if cell.tone == "open" then return if root then nil else { act = "kit-w-project-off", path = result.path } end
		local list = cell.list
		if cell.tone == "deny" and not cell.manual and list and table.find(result.own_lists or {}, list) then
			return { act = "kit-w-project-on", path = result.path, list = list }
		end
		return nil
	end
	if root then return nil end
	for _, entry in item.project_denies or {} do
		if entry.project == path then return nil end
	end
	return { act = "kit-w-project-off", path = path }
end

-- The value of `kit-w-project-lift` for a project entry row (`item.project_denies`): the list's byte length,
-- `:`, the list, then the folder. A list or a folder can hold any character, so no separator alone is safe.
function Write.project_lift_value(entry)
	return #entry.list .. ":" .. entry.list .. entry.project
end

-- A project control's value: the scan's stamp and the item, then what the control names (the
-- checked folder, or a lift value). A late tap after another scan, item or check does nothing.
function Write.project_value(st, item, target)
	return st.stamp .. ":" .. item.index .. ":" .. target
end

local verbs = { move = "Move", ["file-in"] = "Move", remove = "Move", delete = "Delete",
	edit = "Edit", ["new-bundle"] = "New bundle", ["new-list"] = "New list", ["other-list"] = "Other list" }

-- The verb a request's own control named, when it says more than its op ("Turn on" is an edit). A Recent
-- changes row's request names it (`verb`), as its JSON drops a value that was set to null.
local function request_verb(req)
	if not req then return nil end
	if req.verb or req.op ~= "edit" or type(req.fields) ~= "table" then return req.verb end
	local key, value = next(req.fields)
	if key == nil or next(req.fields, key) ~= nil then return nil end
	if key == "enabled" then return if value == false then "Turn off" else "Turn on" end
	if key == "alwaysApply" then return if value == true then "Always on" else "Always off" end
	return nil
end

-- The spheres of the plan's `loses` as a subject, "web, ops lose"; more than three show their count unless `full`.
local function losers(lost, full)
	local names = {}
	for _, row in lost do table.insert(names, row.sphere) end
	local who = if #names > 3 and not full then #names .. " spheres" else table.concat(names, ", ")
	return who .. (if #names == 1 then " loses " else " lose ")
end

-- The spheres that lose named items in a move or a delete, as one phrase: "web, ops lose them".
local function loss_phrase(draft, count, full)
	local lost = draft.loses
	if not lost or #lost == 0 then return nil end
	local all = true
	for _, row in lost do
		if row.items < count then all = false end
	end
	return losers(lost, full) .. (if count == 1 then "it" elseif all then "them" else "some")
end

-- A source change: its spheres, then the skills they get or lose.
local function source_line(draft, full)
	local source = draft.source
	if draft.op == "source-remove" then
		local lost = draft.loses
		if not lost or #lost == 0 then return "Remove " .. source.name end
		local count, same = lost[1].items, true
		for _, row in lost do if row.items ~= count then same = false end end
		return "Remove " .. source.name .. " · " .. losers(lost, full)
			.. (if not same then "skills" elseif count == 1 then "1 skill" else count .. " skills")
	end
	local at = source.detachSpheres or source.attachSpheres or source.spheres or {}
	local line = (labels[draft.op] or "Change") .. " " .. source.name
		.. (if #at > 0 then " in " .. table.concat(at, ", ") else "")
	if draft.op == "source-detach" then return line end
	local names = {}
	for _, skill in source.skills or {} do table.insert(names, skill.name) end
	if #names == 0 then return line end
	return line .. " · " .. (if #names > 3 then #names .. " skills" else table.concat(names, ", "))
end

-- A change in one line, "<verb> <item> <where> · <effect>": a draft starts with it, and after Apply the line beside
-- Undo and its Recent changes row repeat it. `request`: what was asked, the planned one unless given. `full`: name
-- every sphere that loses the items.
function Write.summary(st, draft, request, full)
	local req = request or st.write.request
	local verb = request_verb(req) or verbs[draft.op] or labels[draft.op] or draft.op or "Change"
	if type(draft.secret) == "table" then
		local item = draft.secret.item
		local what = draft.secret.name or (item and item.server and item.key and item.server .. " · " .. item.key)
		return verb .. (if what then " " .. what else "")
	end
	if draft.source then return source_line(draft, full) end
	-- An allow names its one sphere, the other holders that keep the deny, and a pattern it allows.
	local allow = draft.reach
	if draft.op == "allow" and allow and type(allow.item) == "string" then
		local selected = draft.selection or {}
		local name = (selected[1] and selected[1].name) or allow.item:match("^[^:]+:(.*)$") or allow.item
		local line = "Allow " .. name .. (if type(allow.allowIn) == "string" then " in " .. allow.allowIn else "")
		local kept = {}
		for _, holder in allow.kept or {} do table.insert(kept, Model.short(holder, st.model.home)) end
		if #kept > 0 then
			line ..= " · " .. table.concat(kept, ", ") .. (if #kept == 1 then " keeps the deny" else " keep the deny")
		end
		for _, entry in allow.opens or {} do
			if entry ~= allow.item then line ..= " · by pattern " .. entry end
		end
		return line
	end
	if draft.op == "attach-bundle" or draft.op == "detach-bundle" then
		local bundle = draft.destination or (req and req.destination)
		local project = req and req.inProjects and req.inProjects[1]
		if project then
			local action = if draft.op == "detach-bundle" then labels["detach-bundle"] else "Use"
			local what = bundle and Write.assignment_label(st, bundle)
			if not what then
				-- The start of a new project adds or takes off several bundles at once.
				local names = {}
				for _, row in draft.selection or {} do table.insert(names, row.name) end
				what = if #names > 0 then table.concat(names, ", ") else "bundle"
			end
			return action .. " " .. what .. " in " .. Write.assignment_label(st, project)
		end
		bundle = bundle or "bundle"
		for _, b in st.model.bundles do if b.path == bundle then bundle = b.label; break end end
		local spheres = if req and req.op == "attach-bundle" and type(req.spheres) == "table" then table.concat(req.spheres, ", ") else nil
		return verb .. " " .. Model.short(bundle, st.model.home) .. (if spheres then " in " .. spheres else "")
	end
	if type(draft.restore) == "table" and type(draft.restore.commit) == "string" then
		return verb .. " from " .. draft.restore.commit:sub(1, 7)
	end
	if draft.op == "relink" and draft.proposal and draft.proposal.link then
		verb = "Use " .. draft.proposal.link.sphere .. " for " .. draft.proposal.sphere.name
	end
	if draft.op == "adopt-bundle" then
		local name = draft.kitFolder and draft.kitFolder.path and draft.kitFolder.path:match("([^/]+)$")
		return if name then "Move " .. name .. " to Kit" else verb
	end
	local target = draft.destination or (draft.kitFolder and draft.kitFolder.path)
	if target then for _, b in st.model.bundles do if b.path == target then target = b.label; break end end end
	local selected = draft.selection or {}
	local names = if #selected > 1 then tostring(#selected) .. " items" elseif selected[1] then selected[1].name else nil
	if draft.op == "remove-link" then return "Remove link " .. (names or "item") .. " · the repository stays" end
	if draft.op == "delete" then
		return "Delete " .. (names or "item") .. " · "
			.. (loss_phrase(draft, #selected, full) or "no sphere had " .. (if #selected > 1 then "them" else "it"))
	end
	local reach = draft.reach
	local where
	if reach and not target then
		if not names and type(reach.item) == "string" then names = reach.item:match("^[^:]+:(.*)$") or reach.item end
		-- Only the spheres whose reach the change turns: a list can stay on another.
		local spheres = {}
		for _, change in reach.spheres or {} do
			local before, after = change.before, change.after
			if type(change.sphere) == "string" and (not before or not after or before.open ~= after.open) then
				table.insert(spheres, change.sphere)
			end
		end
		if names and #spheres > 0 then where = table.concat(spheres, ", ") end
	end
	local loss = if draft.op == "move" or draft.op == "file-in" or draft.op == "remove" then loss_phrase(draft, #selected, full) else nil
	return verb .. (if names then " " .. names else "")
		.. (if target then " → " .. Model.short(target, st.model.home) elseif where then " in " .. where else "")
		.. (if loss then " · " .. loss else "")
end

-- Names the change beside its Undo. With more than three spheres losing items the line counts them, and `full`
-- (its title) names each.
function Write.name_undo(st, draft)
	st.undo.what = Write.summary(st, draft)
	st.undo.full = if draft.loses and #draft.loses > 3 then Write.summary(st, draft, nil, true) else nil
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

local sheets = 0
local function fields_sheet(kind, item)
	sheets += 1
	return { kind = kind, item = item and item.key, serial = sheets, buffers = {}, order = {}, original = {}, values = {}, presence = {},
		spheres = {}, conditions = {}, original_conditions = {}, condition_id = 0, lists = {}, errors = {} }
end

-- A path choice names its sheet and scan too. A click from another sheet or before a rescan does nothing.
local function choice_token(st, sheet)
	return tostring(sheet.serial) .. ":" .. tostring(st.stamp)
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

-- A form that holds typed text, by its sheet kind and target. Closed without
-- a send (esc, the phone's pull, a tap outside), it waits in `st.drafts`
-- (memory only) and opening the same sheet for the same target shows it
-- again; Review change or Discard draft clears it. Choice sheets, consent
-- and Undo hold no text and have no key.
function Write.draft_key(sheet)
	local kind = sheet and sheet.kind
	if kind == "new-list" then return "new-list\0" .. sheet.item .. "\0" .. sheet.column
	elseif kind == "adopt-bundle" then return if sheet.target then "adopt-bundle\0" .. sheet.target else nil
	elseif kind == "bundle-projects" then return "bundle-projects\0" .. sheet.target
	elseif kind == "new-bundle" or kind == "setup-folder" or kind == "init-existing" then return kind end
	return nil
end

local function keep(st, sheet, typed)
	local key = Write.draft_key(sheet)
	if key then st.drafts[key] = if typed then sheet else nil end
end

-- Opens `sheet`, or the draft its kind and target left. A parked draft of
-- another target leaves the bar and waits for its own sheet.
local function reopen(st, sheet)
	local key, parked = Write.draft_key(sheet), st.write.parked
	local kept = key and (if parked and Write.draft_key(parked) == key then parked else st.drafts[key])
	if parked then
		keep(st, parked, true)
		st.write.parked = nil
	end
	st.write.form = kept or sheet
	return kept ~= nil
end

local function validate_regex(st, sheet)
	sheet.regex_generation = (sheet.regex_generation or 0) + 1
	local generation = sheet.regex_generation
	if #sheet.conditions == 0 then sheet.bad_regex = nil; return end
	local function current()
		return st.active and (st.write.form == sheet or st.fields == sheet) and sheet.regex_generation == generation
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
	local sheet = st.fields
	if sheet and sheet.rule then validate_regex(st, sheet) end
end

local function bundle_name(name)
	return name ~= nil and #name <= 32 and name:match("^[a-z0-9][a-z0-9_%-]*$") ~= nil
end

-- A bundle in the Kit folder already has this name.
local function kit_bundle(st, name)
	local folder = st.model.kit_folder
	if not folder then return false end
	local path = folder .. "/bundles/" .. name
	for _, bundle in st.model.bundles do
		if bundle.path == path then return true end
	end
	return false
end

-- What a form sheet still needs before its verb can run, live as the reader types: the verb stays
-- off with this as its title, and the field shows it once it holds text.
function Write.form_problem(st, sheet)
	local b, kind = sheet.buffers, sheet.kind
	local function absolute(text)
		return text:sub(1, 1) == "/" or text:sub(1, 2) == "~/"
	end
	if kind == "setup-folder" or kind == "init-existing" then
		if not absolute(b.folder.text) then return "Enter an absolute folder path", "folder" end
	elseif kind == "bundle-projects" then
		local bundle = project_bundle(st, sheet.target)
		if not bundle or not Write.can_attach(bundle) then return "This project cannot use this bundle", "project" end
		local path = project_path(st, b.project.text)
		local problem = project_problem(st, path)
		if problem then return problem, "project" end
		if assigned(bundle, path) then return "This project already uses the bundle", "project" end
	elseif kind == "new-bundle" then
		if b.path.text ~= "" then
			if not absolute(b.path.text) then return "Enter an absolute folder path", "path" end
		elseif b.name.text == "" then return "Enter a bundle name", "name"
		elseif not bundle_name(b.name.text) then
			return "Use lowercase letters, numbers, dashes or underscores", "name"
		end
	elseif kind == "new-list" then
		if b.name.text == "" then return "Enter a list name", "name" end
	elseif kind == "adopt-bundle" and sheet.target then
		if b.name.text == "" then return "Enter a bundle name", "name" end
		if not bundle_name(b.name.text) then return "Use up to 32 lowercase letters, numbers, dashes or underscores", "name" end
		local bundle = project_bundle(st, sheet.target)
		if not bundle or not bundle.adoptable or not bundle.exists or bundle.adoptBlock or bundle.ownSphere ~= sheet.ownSphere then
			return "The bundle changed. Choose the bundle again.", "name"
		end
		if kit_bundle(st, b.name.text) then return "Kit already has a bundle with this name", "name" end
	end
	return nil
end

function Write.owner_result(st)
	local owner = st.write.owner_result
	return owner and st.write.error == owner.reason and owner or nil
end

-- Generate the command from the current item, never from the menu event.
function Write.owner_command(item)
	local owner = item.owner or item.group.owner
	if not owner or item.owner_stale then return nil end
	if owner.kind == "chezmoi" then return "chezmoi edit -- '" .. item.path:gsub("'", "'\\''") .. "'" end
	if owner.kind == "skills-cli" then
		local name = item.path:match("/([^/]+)/SKILL%.md$")
		if not name or name:find("%c") then return nil end
		if not name:match("^[%w_][%w_.-]*$") then
			name = (if name:sub(1, 1) == "-" then "-- " else "") .. "'" .. name:gsub("'", "'\\''") .. "'"
		end
		return "npx skills remove --global " .. name
	end
	return nil
end

function Write.owner_draft(st)
	local write, owner = st.write, Write.owner_result(st)
	return owner and owner.replan and not (st.recover_id or st.recovery or st.consent_pending or write.form or write.plan)
		and write.request or nil
end

-- An edit to the chezmoi source can change a managed answer. Of the unknown
-- causes, only a timeout can pass without a change on the host.
function Write.owner_recheck(owner)
	return owner ~= nil and (owner.status == "managed" or owner.cause == "timeout")
end

-- The host verifies the file and its mode. Restrict the native opener to
-- ordinary text paths, not a scheme, a file location suffix or a program.
local text_suffixes = { conf = true, ini = true, json = true, jsonc = true, md = true, tmpl = true,
	toml = true, txt = true, yaml = true, yml = true }

local function text_source(source)
	return type(source) == "string" and source:match("^/[^/]") and not source:find("[:#?%%\\%c]")
		and text_suffixes[(source:match("%.([^./]+)$") or ""):lower()]
end

function Write.owner_source(st)
	if st.write_busy then return nil end
	local form = st.write.form
	if form and form.kind == "handoff" then
		local item = Write.item(st, form.item)
		if not item or item.owner_stale or not Write.handoff_reason(item) then return nil end
		local owner = item.owner or item.group.owner
		if owner and owner.kind == "skills-cli" then return nil end
		local source = (owner and owner.source) or item.path
		return if text_source(source) then source else nil
	end
	local open = st.owner_open
	return open and open.result == Write.owner_result(st) and open.path or nil
end

local function request(st, cmd, args, input, done)
	if st.write_busy then return end
	local write, visit = st.write, st.visit
	st.write_busy, write.error, write.owner_result, write.refusal, st.owner_open = true, nil, nil, nil, nil
	st.write_cli(cmd, args, input, function(raw, why)
		st.write_busy = nil
		if st.write ~= write then return end
		write.error = why
		-- A refusal needs the reader: nothing that waits runs after it. An exact Undo's only sends its gesture to a plan.
		if why and not table.find(args, "--if-exact") then Write.drop_waiting(st) end
		-- A refusal that names where the reader can fix it gets a button that opens that place.
		local actions = why and raw and type(raw.target) == "string" and raw.target:match("^/") and raw.actions or {}
		for _, action in actions do
			if action == "Open source" or action == "Open in editor" then write.refusal = { target = raw.target, label = action }; break end
		end
		-- `plan` and the rebuild at `apply` refuse an item with a plaintext secret: file and line, never the value.
		local finding = why and raw and raw.code == "plaintext-secret" and raw.finding
		write.plaintext = if type(finding) == "table" and type(finding.path) == "string" and type(finding.line) == "number"
			then { path = finding.path, line = finding.line, category = finding.category,
				server = finding.server, ["in"] = finding["in"], key = finding.key } else nil
		local evidence = why and raw and raw.chezmoiOwner
		if type(evidence) == "table" and (evidence.status == "managed" or evidence.status == "unknown") and type(evidence.path) == "string" then
			local owner = { status = evidence.status, path = evidence.path, reason = why, replan = cmd == "plan",
				cause = if type(evidence.cause) == "string" then evidence.cause else nil }
			write.owner_result = owner
			local source = evidence.source
			if st.active and st.visit == visit and owner.status == "managed" and text_source(source) then
				st.owner_open = { result = owner, path = source }
			end
		end
		done(raw, why)
		if st.callbacks.save then st.callbacks.save() end
		if st.active then st.callbacks.render() end
	end)
end

local function persist(st)
	return not st.callbacks.save or st.callbacks.save()
end

local function show_kept_folders(st, raw)
	if raw.keptFolders and #raw.keptFolders > 0 then
		st.write.error = "Kept folder: " .. table.concat(raw.keptFolders, " · ")
	end
end

local function kept_closes_undo(raw, id)
	return id ~= nil and raw.phase == "kept" and (raw.id == id or raw.parent == id)
end

local function kept_notice(st, raw)
	if not raw or not raw.kept or #raw.kept == 0 then return end
	-- `retained` says what each path is: a hidden copy, or an entry that Kit put in the Trash.
	local said, lines, other = {}, {}, {}
	for _, notice in raw.retained or {} do said[notice.path] = notice.message end
	for _, file in raw.kept do
		if said[file] then table.insert(lines, said[file]) else table.insert(other, file) end
	end
	if #other > 0 then table.insert(lines, "Kept changed files at " .. table.concat(other, ", ")) end
	st.write.error = table.concat(lines, " · ")
	if st.model then
		for _, file in raw.kept do table.insert(st.model.notices, { path = file, message = said[file] or "Kit kept the original" }) end
	end
end

-- Undo stays until the next change. A Move to Kit closes only after omp checks a project, and a Kit folder set
-- up keeps its old Shelf until it closes: once another change takes their Undo, Kit closes them in the
-- background (`Write.close_late`). Until then Recent changes still offers them.
local LATE_CLOSE = { ["adopt-bundle"] = true, ["setup-folder"] = true }

local function same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for key, value in a do
		if not same(value, b[key]) then return false end
	end
	for key in b do
		if a[key] == nil then return false end
	end
	return true
end

-- What a gesture changes, in a form that says whether another takes it back (`Write.inverse`): a cell's deny or
-- allow in one sphere, a field's values, one item's move between bundles. Nil for any other change.
local CELL_OPS = { deny = false, lift = true, allow = true }
local function gesture_of(st, draft)
	if draft.items or draft.inProjects or not draft.path then return nil end
	-- A lift that names its list is "Lift for every sphere using …": not one cell turned back, and it drafts.
	if draft.op == "lift" and draft.list then return nil end
	local out = { name = draft.name, kind = draft.kind, path = draft.path }
	local open = CELL_OPS[draft.op]
	if open ~= nil then
		if not draft.spheres or #draft.spheres ~= 1 then return nil end
		out.cell, out.open = draft.spheres[1], open or draft.action == "remove"
	elseif draft.op == "edit" and draft.fields and draft.fields.name == nil then
		out.fields, out.before, out.after = {}, {}, {}
		for key, value in draft.fields do
			out.fields[key] = true
			if value ~= st.api.json.null then out.after[key] = value end
			if draft.expectedPresent and draft.expectedPresent[key] then out.before[key] = draft.expected[key] end
		end
	elseif draft.op == "move" or draft.op == "remove" then
		local item = Write.item(st, Model.key(draft))
		local to = draft.destination
		if not to and draft.op == "remove" then
			for _, bundle in st.model.bundles do
				if bundle.kind == "shelf" then to = bundle.path; break end
			end
		end
		if not item or not to then return nil end
		out.from, out.to, out.path = item.group.path, to, nil
	else return nil end
	return out
end

-- Whether `gesture` takes back exactly the change `last`: the same item and sphere or folder, turned back.
function Write.inverse(last, gesture)
	if not last or not gesture or last.name ~= gesture.name or last.kind ~= gesture.kind or last.path ~= gesture.path then return false end
	if gesture.cell then return last.cell == gesture.cell and last.open ~= gesture.open end
	if gesture.fields then
		return last.fields ~= nil and same(last.fields, gesture.fields) and same(last.before, gesture.after) and same(last.after, gesture.before)
	end
	return gesture.to ~= nil and last.from == gesture.to and last.to == gesture.from
end

-- The gesture of the change just applied, for the next one to take back. A change that left the named cell as it
-- was is none. A lift can open its list's item in more spheres than the one the gesture named: then only Undo,
-- which names the change, takes it back.
local function applied_gesture(st, raw, plan)
	local source = raw.source
	if source and (raw.op == "source-attach" or raw.op == "source-detach") then
		local spheres = source.attachSpheres or source.detachSpheres
		return if spheres and #spheres == 1 then { source = source.id, sphere = spheres[1], on = raw.op == "source-attach" } else nil
	end
	local gesture = plan and st.write.gesture
	if gesture and gesture.cell then
		for _, row in plan.reach and plan.reach.spheres or {} do
			local before, after = row.before, row.after
			local turned = not before or not after or before.open ~= after.open
			if (row.sphere == gesture.cell) ~= turned then return nil end
		end
	end
	return gesture
end

-- Another change takes the Undo: a change that closes late (`LATE_CLOSE`) waits for `Write.close_late`.
local function close_later(st, next_id)
	local last = st.undo
	if last and last.id and last.id ~= next_id and LATE_CLOSE[last.op] and not table.find(st.closing or {}, last.id) then
		st.closing = st.closing or {}
		table.insert(st.closing, last.id)
	end
end

-- A rename, or its Undo, gave the item at key `from` the key `to` and on disk the name `name`: what the reader
-- typed for it goes along, never over what waits for another item there. A typed name that differs still waits, and expects what the file now holds, which
-- the next read gives (`rebase`): for an MCP server none, since its name is its key.
-- `path`: where the item is now, when the rows do not have it yet.
function Write.moved(st, from, to, name, kind, path)
	if path and st.model then Model.rename(st.model, from, path, name) end
	-- So do the picks.
	for _, keys in { st.write.picked or {}, st.chip_extra or {} } do
		local at = table.find(keys, from)
		if at then
			if table.find(keys, to) then table.remove(keys, at) else keys[at] = to end
		end
	end
	-- So does a press that waits (`cell_queue`).
	for _, row in if path then st.cell_queue or {} else {} do
		if row.key == from then
			row.key, row.path, row.name = to, path, name
			if row.draft then row.draft.path, row.draft.name = path, name end
		end
	end
	local went = st.field_drafts and st.field_drafts[from] ~= nil and st.field_drafts[to] == nil
	for _, drafts in { st.field_drafts or {}, st.project_drafts or {} } do
		if drafts[from] ~= nil and drafts[to] == nil then drafts[to], drafts[from] = drafts[from], nil end
	end
	local typed = if went then st.field_drafts[to] else nil
	local draft = typed and typed.name
	if draft then
		if draft.text:match("^%s*(.-)%s*$") ~= name then
			draft.value, draft.present, draft.error, draft.conflict, draft.rebase = nil, nil, nil, nil, true
		else
			typed.name = nil
			if not next(typed) then st.field_drafts[to] = nil end
		end
	end
	if st.selected == from then st.selected, st.cursor_key = to, to
	elseif st.cursor_key == from then st.cursor_key = to end
	-- The open fields go along, with what waits to save (`unsaved`, `always_queued`).
	local sheet, other = sheet_of(st, from), sheet_of(st, to)
	if sheet and other == st.fields and other then absorb(st, other, sheet)
	elseif sheet then
		if other then absorb(st, sheet, other) end
		sheet.item = to
		-- A refusal of a name spoke of the place the item had.
		sheet.errors.name = nil
		-- Fields read at the old place are read again at the new one.
		if sheet == st.fields and (sheet.loading or sheet.load_error) then st.fields = nil end
		if kind ~= "mcp" then
			-- A field that holds the name it had follows it; what the reader typed over it stays, the old name included.
			local buf = sheet.buffers.name
			local typed_back = sheet.focus == "name" or sheet.saving == "name" or sheet.unsaved and table.find(sheet.unsaved, "name")
			if buf and buf.text == sheet.original.name and not typed_back then Edit.set(buf, name) end
			sheet.original.name, sheet.values.name, sheet.presence.name = name, name, true
		end
	end
end

-- Every reply of a change, its Undo or a recovery of either passes here: when it says that a rename is now on
-- disk, or gone from it, the item's typed text follows. An Undo's journal names the rename that it takes back,
-- so the count of `undo-` on its `op` says which way the disk went.
local function follow_rename(st, raw)
	local renamed, from = raw.renamed, raw.selection and raw.selection[1]
	if not (renamed and from and type(renamed.path) == "string" and type(renamed.name) == "string") then return end
	local old = Model.key(from)
	local new = Model.key({ kind = from.kind, path = renamed.path, name = renamed.name })
	-- Recovery kept the disk as it is: the next full scan says which of the two names the item has.
	if raw.phase == "kept" then st.either = { old, new }; return end
	-- A journal with an Undo of its own is not the last word: that Undo's reply is.
	if raw.phase ~= "undone" and (raw.phase ~= "done" or type(raw.undo) == "string") then return end
	local op, undos = tostring(raw.op), 0
	while op:sub(1, 5) == "undo-" do op, undos = op:sub(6), undos + 1 end
	if (undos % 2 == 1) ~= (raw.phase == "undone") then Write.moved(st, new, old, from.name, from.kind, from.path)
	else Write.moved(st, old, new, renamed.name, from.kind, renamed.path) end
end

local function applied(st, raw)
	local plan = st.write.plan
	local mine = plan and plan.id == raw.id
	-- A change in the journal is the newest: its Undo replaces a set-aside's.
	if st.local_undo and st.local_undo.older then st.local_undo = nil end
	close_later(st, raw.id)
	if not raw.closed then
		st.undo = { id = raw.id, op = raw.op, gesture = applied_gesture(st, raw, if mine then plan else nil) }
		-- A gesture that named its effect (Give) names it again beside Undo.
		if not st.write.source_only and mine and st.model then
			if st.write.what then st.undo.what = st.write.what else Write.name_undo(st, plan) end
		end
	elseif st.undo and st.undo.id == raw.id then st.undo = nil end
	st.write = { source_only = st.write.source_only, parked = st.write.parked }
	if st.git then st.git.result = nil end
	-- A phone's picks of items that cannot move go with the others: Undo takes the foot.
	st.chip_extra, st.selecting = nil, nil
	-- Consent lets this host write the Kit; a host that does not manage it writes nothing there.
	if raw.op == "init-existing" and raw.kitFolder and raw.kitFolder.consent and not (st.model and st.model.managed_on) then
		st.write.form = fields_sheet("consent")
		st.write.form.target = raw.kitFolder.path
		st.write.form.missing = raw.kitFolder.missing
	end
end

-- A gesture's change that never wrote: its request goes and its form comes back, as for a plan that never
-- answered (kit_state).
local function drop_unwritten(st)
	local w = st.write
	w.auto = nil
	if not w.request or w.plan then return false end
	w.form, w.pending, w.request, w.quick_cell, w.name_form = w.pending, nil, nil, nil, nil
	return true
end

-- `failed`: why the call that would have written did not answer. The journal says whether it wrote.
function Write.restore(st, failed)
	if st.consent_pending and not st.write_busy then Write.restore_consent(st); return true end
	-- A consent retry runs again only after the journal says that its write never started.
	if not st.recover_id then
		if st.write.consent_retry and not st.write_busy then Write.resume_consent_draft(st); return true end
		return false
	end
	if st.write_busy then return false end
	request(st, "recover", { st.recover_id }, nil, function(raw, why)
		-- A call that just gave no answer (`failed`) shows why instead of running again.
		local started = raw ~= nil and raw.phase ~= nil and raw.phase ~= "planned" and not (raw.missing or raw.retryable)
		if started or failed and not (raw and raw.retryable) then st.write.consent_retry, st.write.consent_direct = nil, nil end
		if not why and raw then
			follow_rename(st, raw)
			if raw.phase == "pending" or raw.actions and #raw.actions > 0 then st.recovery = raw
			elseif st.recover_op == "undo" and raw.phase == "done" and type(raw.undo) == "string" and not raw.parent then
				st.recover_id = raw.undo
				persist(st)
				Write.restore(st)
				return
			else
				if raw.phase == "done" and st.recover_op == "apply" and not raw.parent then
					applied(st, raw)
				elseif st.undo and (kept_closes_undo(raw, st.undo.id) or raw.op ~= "restore-new-sphere-folders"
					and (raw.phase == "undone" and raw.id == st.undo.id or raw.phase == "done" and raw.parent == st.undo.id)) then st.undo = nil end
				st.recover_id, st.recover_op = nil, nil
				kept_notice(st, raw)
				show_kept_folders(st, raw)
				persist(st)
			end
		elseif raw and raw.missing then
			st.recovery, st.recover_id, st.recover_op = nil, nil, nil
			if drop_unwritten(st) or failed then st.write.error = failed end
			persist(st)
			if st.write.consent_retry then Write.resume_consent_draft(st); return end
		elseif raw and raw.retryable and st.api and st.api.timer then
			-- The call that writes still holds the journal: ask again once it ends.
			st.write.error = nil
			st.api.timer(500, function()
				if st.active and st.recover_id then Write.restore(st, failed) end
			end)
			return
		end
		-- A planned journal wrote nothing.
		if raw and not why and raw.phase == "planned" and not st.recover_id then
			if drop_unwritten(st) or failed then st.write.error = failed end
			persist(st)
			if st.write.consent_retry then Write.resume_consent_draft(st); return end
		end
		st.write_scan()
	end)
	return true
end

local function cell_choices(st, item, col, cell)
	local form = fields_sheet("cell", item)
	form.column, form.list, form.tone = col.name, cell.list, cell.tone
	form.limits = if cell.manual then cell.reason else nil
	form.why = if cell.label == "Varies by project" then col.name .. " has no projects folder, so it varies by project"
		elseif cell.tone == "unknown" then cell.reason else nil
	st.write.form = form
end

local function restore_pending(st)
	local write = st.write
	write.form, write.pending, write.request = write.pending, nil, nil
end

-- Choice sheets that start a plan and show its plain refusal, instead of the bar.
local refusal_sheets = { ["adopt-bundle"] = true, move = true, cell = true, give = true,
	["bundle-projects"] = true, ["project-attach"] = true }

-- `change` runs a journal command; a direct plan with no surprise applies through it.
local change
local writable: any, begin_write: any, settled: any
local CANNOT_SAVE = "Kit cannot save the journal reference"
local consent_sheet

-- A field's edit as it went to the planner, by its draft (`commit_field`): which field, the text
-- the reader had then, and the value it saves. A consent retry plans the same draft again.
local field_commits = setmetatable({}, { __mode = "k" })

-- Applies a planned change.
local function apply_plan(st, id, effect, complete, auto)
	if auto then st.write.auto = true end
	change(st, "apply", id, effect, nil, complete)
end

-- The gesture takes back the last change: that change's Undo runs (about 1 s, not a new plan), only if the disk
-- still holds what it wrote. Kit refuses it before any write, and then `fallback` plans the gesture, with no word.
-- `ended` hears whether the Undo ran when no plan follows.
local function undo_instead(st, flight, ended, fallback)
	local id = st.undo.id
	st.write.form, st.write_focus = nil, nil
	if not st.unattended then st.callbacks.focus("main.app") end
	if flight then flight.at = now(st); st.optimistic = flight end
	change(st, "undo", id, nil, true, function(raw, why)
		if raw and not why then
			ended(true)
			if st.local_undo and st.local_undo.older then st.local_undo = nil end
			if flight then flight.done = true end
			return
		end
		if st.optimistic == flight then st.optimistic = nil end
		if raw and raw.id == id and not raw.retryable then fallback()
		else
			ended(false)
			Write.drop_waiting(st)
		end
	end)
end

-- `direct`: the gesture named its result (a cell, Delete, Move to a bundle, a field left). One call plans it and,
-- when nothing surprises, writes it (`--direct`), and Undo takes it back; a change with surprises
-- waits in the bar with those lines and Apply. A direct gesture that takes back the last change runs its Undo
-- instead (`undo_instead`); `opts.planned` asks for the plan after that Undo was refused.
-- `opts.what`: the line beside Undo, when the gesture named more than the plan does; `opts.flight`: the cell
-- that shows its result at once (`Write.pending_cell`) for an op that is no deny or lift.
function plan(st, draft, quick_cell, direct, opts)
	-- A source change leaves only its result (`source_only`), which Kit.save skips and the next act
	-- drops (`Write.act`). An edit left in a field or a learned skill's Move reaches here without an
	-- act: its draft and sheets (consent among them) must not join that state, or they go with it.
	if st.write.source_only and not st.recover_id then st.write = {} end
	local write = st.write
	local form = write.form
	-- Keep requested project scope with the form, not the old check result.
	draft.projects = draft.projects or (form and form.projects)
	local result = st.project_result
	if result and result.checked then
		for _, ref in draft.items or { draft } do
			if ref.path == result.item_path and ref.kind == result.kind and ref.name == result.name then
				if not draft.projects or not table.find(draft.projects, result.path) then
					draft.projects = if draft.projects then table.clone(draft.projects) else {}
					table.insert(draft.projects, result.path)
				end
				break
			end
		end
	end
	-- A deny or lift that a cell or chip named shows its result there at once (`Write.pending_cell`).
	local flight = if direct and (draft.op == "deny" or draft.op == "lift" or draft.op == "allow") and type(draft.spheres) == "table"
		and not draft.inProjects then { path = draft.path, name = draft.name, kind = draft.kind, spheres = draft.spheres,
			after = if draft.op == "deny" then "deny" else "open", at = now(st) } else opts and opts.flight
	-- Any other direct change shows on the rows of the items it takes (`Write.pending_item`).
	if direct and not flight then
		local items = {}
		for _, ref in draft.items or { draft } do
			if ref.kind and ref.path then table.insert(items, Model.key(ref)) end
		end
		flight = { op = verb_of(st, draft), items = items, spheres = {}, at = now(st), project = draft.inProjects and draft.inProjects[1],
			list = draft.list }
	end
	-- An edit of an item's fields: its field shows that it saves, and its refusal goes back to the field it names.
	local commit = field_commits[draft]
	local saving = commit and sheet_of(st, commit.item)
	if saving then saving.saving = commit.key end
	-- The field no longer saves; a sheet left before goes once nothing in it waits.
	local function unmark()
		if not saving then return end
		saving.saving = nil
		if not waits(saving) then forget_left(st, saving) end
	end
	local gesture = gesture_of(st, draft)
	if direct and not (opts and opts.planned) and st.undo and st.undo.id and not (st.write_busy or st.recover_id or st.recovery
		or st.consent_pending or write.request) and Write.inverse(st.undo.gesture, gesture) then
		undo_instead(st, flight, function(undone)
			if undone and commit then Write.field_saved(st, commit) end
			unmark()
		end, function()
			plan(st, draft, quick_cell, direct, { what = opts and opts.what, flight = opts and opts.flight, planned = true })
		end)
		return
	end
	write.manual = nil
	write.consentTarget, write.consentTargets = nil, nil
	write.quick_cell, write.gesture = quick_cell, gesture
	write.what = opts and opts.what
	if Write.has_input(form) then
		form.projects, write.pending = draft.projects, form
	end
	write.request, write.plan, write.form, write.stale, st.write_focus = draft, nil, nil, nil, nil
	persist(st)
	-- The plan after a refused Undo starts by itself too.
	if not (st.unattended or opts and opts.planned) then st.callbacks.focus("main.app") end
	-- A learned skill's move is this plan request: the CLI's `move-learned` verb takes no `--direct`.
	local input = if draft.op == "move-learned" then { op = "file-in", name = draft.name, learnedSphere = draft.sphere } else draft
	if flight then flight.at = now(st) end
	if flight then st.optimistic = flight end
	-- The end of the write: the field and the marks follow it.
	local function landed(done)
		if done and done.phase == "done" then
			if commit then Write.field_saved(st, commit) end
			if flight then flight.done = true end
		elseif flight and st.optimistic == flight then st.optimistic = nil; Write.drop_waiting(st) end
		unmark()
	end
	local function replied(raw, why)
		if raw and write.consent_retry == draft then write.consent_retry, write.consent_direct = nil, nil end
		if flight and st.optimistic == flight then st.optimistic = nil end
		-- A field left in the item's details: its own refusal shows at that field (C17), now or when
		-- the item opens again.
		if commit then
			unmark()
			if why and raw and type(raw.field) == "string" and not (raw.consentTarget or raw.chezmoiOwner) then
				write.request, write.error = nil, nil
				Write.field_refused(st, commit, raw.field, why, raw.fieldChanged == true)
				return
			end
		end
		-- A project verb: omp's check of the folder, part of the plan, shows no change there. The
		-- folder is the normalized one the plan names; the item must turn the way the verb asked.
		local project = draft.inProjects and draft.inProjects[1]
		local verb = project and draft.path and st.project_verb == project
		if verb then st.project_verb = nil end
		if verb and raw and not why and raw.phase == "planned" then
			local turned, on = false, draft.op == "lift"
			for _, change in raw.changes or {} do
				if change.project == project then
					for _, row in change.items or {} do
						if row.name == draft.name and row.kind == draft.kind and row.path == draft.path and (row.after == "on") == on then turned = true end
					end
				end
			end
			if not turned then
				write.request, write.plan = nil, nil
				Write.drop_waiting(st)
				st.project_error = "omp shows no change for " .. draft.name .. " in " .. Model.short(project, st.model.home)
				return
			end
		end
		-- The scan may not have seen a name that the planner finds occupied.
		local name_form = write.name_form
		-- The paths draft of a Move to Kit, kept while Kit plans Also use for it.
		local paths = write.paths_plan
		write.name_form, write.paths_plan = nil, nil
		-- Also use did not plan: the paths draft stands, as it was. A refusal that needs the reader
		-- (consent, an open Undo entry, an owner such as chezmoi, a secret) shows as for any draft.
		if paths and (why or not raw or raw.phase ~= "planned")
			and not (raw and (raw.consentTarget or raw.chezmoiOwner or raw.code or raw.manualEdit)) then
			write.plan, write.request, write.error = paths.plan, paths.request, nil
			return
		end
		if raw and not why and raw.phase == "planned" then
			write.plan, write.quick_cell = raw, nil
			-- A CLI without `--direct` answers with the draft: it applies as before.
			if direct and type(raw.surprises) == "table" and #raw.surprises == 0 and type(raw.effect) == "string"
				and not st.recover_id and not st.recovery then
				-- The item's sheet stays open: its chip shows the result, and the foot shows Undo. The field
				-- keeps its text, not "Not saved yet", and the cell its pending mark until the scan after.
				if flight then st.optimistic = flight end
				if saving then saving.saving = commit.key end
				apply_plan(st, raw.id, raw.effect, landed, true)
				return
			end
			-- A draft or a refusal needs the reader: nothing that waits applies behind it.
			Write.drop_waiting(st)
			-- Kit proved that Also use loads the same items in the same order: it drafts that
			-- instead, with a command of its own, and keeps this draft if that one refuses.
			local folder = raw.kitFolder
			if draft.op == "adopt-bundle" and draft.alsoUse == nil and folder and folder.convert and not folder.alsoUse then
				local converted = table.clone(draft)
				converted.alsoUse = true
				write.paths_plan = { plan = raw, request = draft }
				plan(st, converted)
				return
			end
		elseif write.pending and why and not (raw and raw.consentTarget) then
			restore_pending(st)
		elseif name_form and why and not (raw and raw.consentTarget) and (not name_form.ownSphere or raw and raw.field == "name") then
			write.form, write.request = name_form, nil
		elseif form and refusal_sheets[form.kind] and why
			and not (raw and (raw.consentTarget or raw.chezmoiOwner or raw.code or raw.manualEdit)) then
			-- A choice sheet keeps a plain refusal: the reader sees it where they chose.
			write.form, write.request = form, nil
		end
		if Write.owner_result(st) then return end
		write.consentTarget, write.consentTargets = raw and raw.consentTarget, raw and raw.consentTargets
		if raw and raw.manualEdit then write.manual = raw.manualEdit end
		if write.plan or write.form or st.write ~= write then return end
		-- The first change to a plain folder asks once (decision 20.2): the
		-- refusal opens the question, and the answer plans this draft again.
		-- Not over a recovery, which owns the page: there the bar keeps the
		-- refusal and its button.
		if write.consentTarget then
			if not st.recover_id and not st.recovery then consent_sheet(st, draft, direct) end
		elseif quick_cell and why then
			-- A restricted default list sends the original cell back to its choices.
			local item = Write.item(st, quick_cell.item)
			if not item then return end
			for _, col in st.model.columns do
				if col.name == quick_cell.column then
					write.request, write.quick_cell = nil, nil
					cell_choices(st, item, col, Model.cell(item, col))
					break
				end
			end
		end
	end
	local function send() request(st, "plan", { "-" }, input, replied) end
	if not direct or st.write_busy or st.recover_id or st.recovery or st.consent_pending then send(); return end
	writable(st, function()
		local id = require("./kit_cli").operation_id()
		if not begin_write(st, id, "apply") then
			write.error = CANNOT_SAVE
			replied(nil, CANNOT_SAVE)
			st.callbacks.render()
			return
		end
		write.auto = true
		request(st, "plan", { "-", "--direct=" .. id, "--yes" }, input, function(raw, why)
			if raw and raw.phase and raw.phase ~= "planned" then
				-- Written, or stopped part way: the reply reads as Apply's.
				st.project_verb = nil
				if write.consent_retry == draft then write.consent_retry, write.consent_direct = nil, nil end
				if raw.phase == "done" and not why then write.plan = raw end
				if flight then st.optimistic = flight end
				settled(st, "apply", id, nil, nil, landed)(raw, why)
			elseif raw then
				-- Nothing was written: a draft with its surprises, a refusal or a question.
				if st.recover_id == id then st.recover_id, st.recover_op = nil, nil end
				write.auto = nil
				replied(raw, why)
				-- The scan whose reply came during the call was dropped as old: it runs again.
				if st.next_scan and not st.write_busy then st.write_scan(true) end
			else
				-- No answer: the journal says whether Kit wrote.
				unmark()
				if flight and st.optimistic == flight then st.optimistic = nil; Write.drop_waiting(st) end
				Write.restore(st, why)
			end
		end)
	end, function(why)
		-- Kit cannot write now: the draft, and Apply says why.
		if why then send() else drop_unwritten(st); if flight and st.optimistic == flight then st.optimistic = nil end end
	end)
end

-- Give runs one choice: Also use plans the attachment (a Git source's goes through its source), Move plans the
-- move into the sphere's own bundle. Each applies at once when nothing surprises, with Undo, and the cell shows
-- the sphere getting the item until the scan after.
local function give_run(st, item, col, row)
	local flight = { path = item.path, name = item.name, kind = item.kind, spheres = { col.name }, after = "open" }
	if row.key == "use" then
		local source = item.group.managedSource and st.sources and st.sources.by_bundle[item.group.path]
		if source then
			st.write.form = nil
			Write.use_source(st, source.id, col.name)
			return
		end
		plan(st, { op = "attach-bundle", destination = item.group.path, spheres = { col.name } }, nil, true,
			{ what = labels["attach-bundle"] .. " " .. item.group.label .. " in " .. col.name .. " · " .. row.hint, flight = flight })
	elseif col.home then
		local draft = item_request(item, "move")
		draft.destination = col.home.path
		plan(st, draft, nil, true, { what = "Move " .. item.name .. " → " .. col.name .. (if row.hint then " · " .. row.hint else ""),
			flight = flight })
	end
end

-- A tap on a sphere that does not get the item: its one way applies at once; two ways open a sheet that names
-- each effect. A draft that waits keeps its place, so the sheet opens then too. No way: the tap does nothing.
local function give(st, item, col)
	local rows = Write.give_choices(st, item, col)
	-- One way that cannot run now opens the sheet, where its row says why.
	if #rows == 1 and rows[1].act and not st.write.request then give_run(st, item, col, rows[1])
	elseif #rows > 0 then
		local form = fields_sheet("give", item)
		form.column = col.name
		st.write.form = form
	end
end

-- Spheres file history: draft commit C's snapshot as the live file.
function Write.restore_policy(st, commit)
	plan(st, { op = "restore-policy", commit = commit })
end

function Write.propose_learned(st, notice)
	plan(st, { op = "move-learned", name = notice.skill, sphere = notice.sphere }, nil, true)
end

-- The consent question for the folders the last refusal named: one Allow grants them all (decision 20.2).
-- `retry` is the draft that Allow plans again.
function consent_sheet(st, retry, direct)
	local write = st.write
	write.form = fields_sheet("consent")
	write.form.target, write.form.targets, write.form.retry, write.form.direct = write.consentTarget, write.consentTargets, retry, direct
	write.error = nil
end

function Write.resume_consent_draft(st)
	st.write_scan()
	plan(st, st.write.consent_retry, st.write.quick_cell, st.write.consent_direct)
end

-- A consent call that answered without its operation or receipt.
local NO_CONSENT = "Kit could not record the consent. Update the Simul CLI on this host"

function Write.restore_consent(st)
	local pending = st.consent_pending
	if not pending then return end
	local grant = pending.action == "grant"
	local args = if grant then { "grant", "-", "--yes" } else { "undo", pending.receipt, "--yes" }
	local input = if grant then { kind = "plain", target = pending.target, with = pending.with, operation = pending.operation } else nil
	request(st, "consent", args, input, function(raw, why)
		if not raw or raw.retryable then st.write_scan(); return end
		st.consent_pending = nil
		if grant then
			if why or not raw.receipt then
				local owner = Write.owner_result(st)
				local sheet = st.write.form
				if not owner and sheet and sheet.kind == "consent" and sheet.target == pending.target then
					-- The refusal stays in the sheet beside Allow, which asks again (C17).
					st.write.error = why or NO_CONSENT
				elseif not owner or st.write.pending then
					restore_pending(st)
					Write.resume_edit(st)
				else
					st.write.form, st.write.request = nil, pending.retry
					owner.replan = pending.retry ~= nil
				end
			else
				st.write.form = nil
				close_later(st)
				st.undo = { target = pending.target, op = "consent", receipt = raw.receipt }
				st.write.consent_retry, st.write.consent_direct = pending.retry, pending.direct
				persist(st)
				if pending.retry and st.active then Write.resume_consent_draft(st); return end
			end
		elseif not why and st.undo and st.undo.receipt == pending.receipt then st.undo = nil end
		persist(st)
		st.write_scan()
	end)
end

local function consent_change(st, pending)
	st.consent_pending = pending
	if persist(st) then Write.restore_consent(st)
	else
		st.consent_pending = nil
		st.write.error = "Kit cannot save the consent reference"
		st.callbacks.render()
	end
end

-- Before a write: Spheres' presence, which runs for every change, and the CLI's version. `go` writes; `stop`
-- gets the reason, or nil when the page was left meanwhile.
function writable(st, go, stop)
	local write, visit = st.write, st.visit
	local function current()
		if st.active and st.write == write and st.visit == visit then return true end
		st.write_busy = nil
		if st.active then st.write_scan(); st.callbacks.render() end
		return false
	end
	if not st.callbacks.check_write then go(); return end
	st.write_busy = true
	st.callbacks.check_write(function(status)
		if not current() then stop(nil); return end
		if status ~= "ready" then
			st.write_busy, write.error = nil, status
			stop(status)
			st.release_check()
			st.callbacks.render()
			return
		end
		-- The CLI's own version check costs a Bun start; this page's CLI does not change until a reload,
		-- which makes a new page state.
		if st.write_ready_at and now(st) - st.write_ready_at < READY_MS then
			st.write_busy = nil
			go()
			return
		end
		st.write_cli("--version", {}, nil, function(raw, why)
			if not current() then stop(nil); return end
			st.write_busy = nil
			if raw and not why then
				st.write_ready_at = now(st)
				go()
			else
				st.write.error = why or "Update the Simul CLI on this host"
				stop(st.write.error)
				st.callbacks.render()
			end
		end)
	end)
end

-- The operation is saved before the call that can write it, so a reload or a crash finds it (`Write.restore`).
function begin_write(st, id, op)
	st.recover_id, st.recover_op = id, op
	-- A set-aside made while this write runs is newer than it, and keeps its Undo.
	if st.local_undo then st.local_undo.older = true end
	if persist(st) then return true end
	st.recover_id, st.recover_op = nil, nil
	return false
end

-- The page's part of a journal command's reply.
function settled(st, cmd, id, choice, exact, complete)
	local write = st.write
	return function(raw, why)
		-- A write can change shared lists or source order, even for a different item. Drop the old
		-- answer, but repeat a pending check or one made during this write against the new rows.
		local check = st.project_pending or (st.project_result and st.project_result.during == id and st.project_result)
		st.project_pending = if check and check.typed == st.project.text then { restart = true, typed = check.typed } else nil
		st.project_result, st.project_error, st.project_next = nil, nil, nil
		local again = if cmd == "recover" and choice == "put-back" and st.write.stage_again then st.write.request else nil
		local owner = Write.owner_result(st)
		-- An Undo of a change that another window undid already changed nothing now.
		local idle = cmd == "undo" and raw and raw.id == id and raw.phase == "undone"
		if not why and raw and not idle then follow_rename(st, raw) end
		if not why and raw and raw.phase == "pending" then
			st.recovery, st.recover_id = raw, raw.id
		elseif not why and raw then
			local from_apply = cmd == "apply" or cmd == "recover" and st.recover_op == "apply"
			if from_apply and raw.phase == "done" and not raw.parent and choice ~= "put-back" then
				applied(st, raw)
			elseif st.undo and (kept_closes_undo(raw, st.undo.id) or raw.op ~= "restore-new-sphere-folders"
				and (cmd == "undo" and id == st.undo.id or cmd == "recover" and raw.parent == st.undo.id)) then
				st.undo = nil
			end
			if from_apply and choice == "put-back" then st.write = { source_only = write.source_only, parked = write.parked } end
			st.recovery, st.recover_id = nil, nil
			st.recover_op = nil
			kept_notice(st, raw)
			show_kept_folders(st, raw)
			if again then plan(st, again); return end
		elseif owner and cmd == "apply" and raw.phase == "planned" then
			st.recover_id, st.recover_op = nil, nil
			write.plan, write.stale = nil, nil
			if write.pending then restore_pending(st) end
			owner.replan = true
		elseif owner and cmd == "undo" and (raw.phase == "planned" or raw.phase == "done" and raw.id == id) then
			-- No unfinished write. Keep the original Undo available.
			st.recover_id, st.recover_op = nil, nil
		elseif cmd == "undo" and raw and (raw.retryable or raw.id == id and (exact or raw.code == "undo-refused")) then
			-- Refused before any write: there is nothing to recover. An exact Undo's gesture then plans instead.
			st.recover_id, st.recover_op = nil, nil
			if exact and not raw.retryable then write.error = nil end
			-- Another window undid it: nothing is left to take back.
			if raw.phase == "undone" and st.undo and st.undo.id == id then st.undo = nil end
		elseif cmd == "apply" and raw and raw.actions and table.find(raw.actions, "Review draft") then
			st.recover_id, st.recover_op = nil, nil
			st.write.plan, st.write.stale = raw.draft, nil
			if not raw.draft and st.write.pending then restore_pending(st) end
		elseif raw and raw.missing then st.recovery, st.recover_id, st.recover_op = nil, nil, nil
		elseif raw and raw.phase == "planned" then
			st.recover_id, st.recover_op = nil, nil
			-- Consent withdrawn since the draft: the refusal asks again, and Allow plans the draft again.
			if cmd == "apply" and raw.consentTarget and not owner then
				write.consentTarget, write.consentTargets, write.plan = raw.consentTarget, raw.consentTargets, nil
				consent_sheet(st, write.request, true)
			end
		else
			st.recover_id = if cmd == "recover" and not st.write.stage_again then id else raw and type(raw.id) == "string" and raw.id or id
			st.write.stage_again = raw and raw.actions and table.find(raw.actions, "Stage again") ~= nil or st.write.stage_again
		end
		if complete then complete(raw, why) end
		persist(st)
		st.write_scan()
	end
end

-- `exact`: an Undo that Kit runs only if the disk still holds what the change wrote.
function change(st, cmd, id, choice, exact, complete)
	local args = { id }
	if choice then table.insert(args, choice) end
	table.insert(args, "--yes")
	if exact then table.insert(args, "--if-exact") end
	writable(st, function()
		-- Reads that began before the write are old.
		st.visit += 1
		st.writes += 1
		if not begin_write(st, id, if cmd == "recover" then st.recover_op else cmd) then
			st.write.error = CANNOT_SAVE
			if complete then complete(nil, st.write.error) end
			st.callbacks.render()
			return
		end
		request(st, cmd, args, nil, settled(st, cmd, id, choice, exact, complete))
	end, function(why)
		if complete then complete(nil, why) end
	end)
end

function Write.apply_source(st, draft, complete)
	st.write = { source_only = true }
	change(st, "apply", draft.id, draft.effect, nil, complete)
end

function Write.undo_source(st, id, complete, exact)
	st.write = { source_only = true }
	change(st, "undo", id, nil, exact, complete)
end

function Write.recover_source(st, id)
	st.write = { source_only = true }
	st.recover_id, st.recover_op = id, "apply"
	persist(st)
	return Write.restore(st)
end

local function source_op(op)
	return type(op) == "string" and op:match("^source%-") ~= nil
end

-- A source Undo replaces st.write, so it waits while an item draft or picks would be lost.
local function draft_open(write)
	return not write.source_only and (write.parked or write.form or write.request or write.plan or write.picked and next(write.picked)) ~= nil
end

function Write.source_end_blocked(st)
	return st.undo ~= nil and source_op(st.undo.op) and draft_open(st.write)
end
local SOURCE_END_BLOCKED = "Finish or discard the draft and clear the picks before you undo the source change"
local RECOVER_BLOCKED = "Finish or discard the draft and clear the picks before you recover that change"

local function move_target(bundle, learned)
	return not bundle.managedSource and (bundle.kind == "sphere" or bundle.kind == "global" or bundle.kind == "shelf" and not learned)
end

function Write.can_replace(st)
	local req, why = st.write.request, st.write.error
	if not req or not req.destination or req.items or Write.owner_result(st)
		or (req.op ~= "move" and req.op ~= "file-in") or not (why and why:find("use Replace", 1, true)) then return false end
	for _, bundle in st.model.bundles do
		if bundle.path == req.destination and bundle.managedSource then return false end
	end
	local item = if req.path and req.kind and req.name then Write.item(st, Model.key(req)) else nil
	return not item or not item.group.managedSource
end

-- Direct assignments lead, even if those projects no longer appear in the roster.
-- Standalone Kit knows the scanned project folders but has no roster.
local function project_choices(st, sheet, out)
	local token = choice_token(st, sheet) .. "\31"
	if sheet.kind == "project-attach" then
		for i, bundle in st.model.bundles do
			if Write.can_attach(bundle) and not assigned(bundle, sheet.project) then
				table.insert(out, { key = "bundle" .. i, text = bundle.label, icon = "box", count = #bundle.rows,
					path = Write.assignment_label(st, bundle.path), act = "kit-w-bundle-attach=" .. token .. bundle.path })
			end
		end
		return
	end
	local bundle = project_bundle(st, sheet.target)
	if not bundle then return end
	local query = Paths.canon(sheet.buffers.project.text):lower()
	local seen = {}
	local function add(path, detach)
		local key = Paths.canon(path)
		if seen[key] then return end
		seen[key] = true
		local short = Model.short(key, st.model.home)
		if query ~= "" and not short:lower():find(query, 1, true) and not key:lower():find(query, 1, true) then return end
		if not detach and project_problem(st, path) then return end
		table.insert(out, { key = "project" .. (#out + 1), text = short, icon = "folder",
			hint = if detach then labels["detach-bundle"] else "Use",
			act = (if detach then "kit-w-bundle-detach=" else "kit-w-bundle-attach=") .. token .. path })
	end
	for _, path in bundle.projects or {} do add(path, true) end
	if sheet.detach_only or not Write.can_attach(bundle) then return end
	if st.callbacks.projects then
		for _, path in st.callbacks.projects() do add(path) end
	end
	for _, col in st.model.columns do
		for _, path in col.folders or {} do add(path) end
	end
	for _, b in st.model.bundles do
		for _, path in b.projects or {} do add(path) end
	end
end

-- The rows of a sheet that offers a choice: where an item moves, which bundle
-- to give, what a cell does. A row with no `act` is the current place. The
-- view draws them and the keys walk them, so both read one list.
function Write.choices(st, sheet)
	local out = {}
	local function choice(key, text, act, icon, hint)
		table.insert(out, { key = key, text = text, act = act, icon = icon, hint = hint })
	end
	local kind = sheet.kind
	if kind == "bundle-projects" or kind == "project-attach" then
		project_choices(st, sheet, out)
	elseif kind == "move" or kind == "file-in" then
		local sources, learned = {}, false
		for _, key in sheet.items or { sheet.item } do
			local source = Write.item(st, key)
			if source then
				sources[source.group.path] = true
				learned = learned or source.group.kind == "learned"
			end
		end
		-- The sphere in view's own bundle and the Shelf lead: the digits take the first rows.
		local column = st.model.columns[st.column]
		local own = column and (column.own or column.home)
		local function rank(bundle)
			return if own and bundle.path == own.path then 1 elseif bundle.kind == "shelf" then 2 else 3
		end
		for place = 1, 3 do
			for i, bundle in st.model.bundles do
				if rank(bundle) ~= place or not move_target(bundle, learned) then continue end
				local current = sources[bundle.path]
				local who = if current then "Current" elseif bundle.kind == "global" then "Every agent on this host"
					elseif bundle.kind == "shelf" then "No sphere" elseif bundle.exists == false then "Makes " .. Model.short(bundle.path, st.model.home)
					elseif bundle.spheres and #bundle.spheres > 0 then table.concat(bundle.spheres, " + ") else "No sphere"
				choice("to" .. i, bundle.label, if current then nil else "kit-w-target=" .. choice_token(st, sheet) .. "\31" .. bundle.path,
					if bundle.kind == "global" then "laptop" else "box", who)
			end
		end
		choice("new", labels["new-bundle"], "kit-w-new-bundle", "plus")
	elseif kind == "adopt-bundle" and not sheet.target then
		for _, bundle in st.model.bundles do
			if not bundle.managedSource and bundle.adoptable and bundle.exists and not bundle.adoptBlock then
				choice("give" .. (#out + 1), bundle.ownSphere or bundle.label, "kit-w-folder-pick=" .. bundle.path, "box", Model.short(bundle.path, st.model.home))
			end
		end
	elseif kind == "cell" and Write.item(st, sheet.item) then
		local item = Write.item(st, sheet.item)
		local restricted, denied = sheet.tone == "restricted", sheet.tone == "deny"
		-- A cell that a list closes offers only what opens it: Allow here applies at once (`allow`), and only
		-- a list that other spheres share also offers its lift for all of them, which drafts. A pattern deny
		-- cannot open one item: its reason shows above, and the file is where to change it.
		if sheet.list and (restricted or (denied and not sheet.limits)) then
			choice("allow", "Allow in " .. sheet.column, "kit-w-allow", "check")
		end
		if denied and sheet.list and not sheet.limits then
			local shared = false
			for _, col in st.model.columns do
				local other = if col.name ~= sheet.column then Model.cell(item, col) else nil
				if other and other.tone == "deny" and other.list == sheet.list then shared = true; break end
			end
			if shared then choice("lift", "Lift for every sphere using " .. sheet.list, "kit-w-lift", "list") end
		end
		if sheet.limits then
			choice("limits", if restricted then "Edit restriction in spheres…" else "Edit list in spheres…",
				st.model.policy_path and "kit-w-edit-limits", "pen")
		end
		-- Lists to deny in: not for a cell that is closed already. Another sphere's own `Off in …` list is
		-- that sphere's, not a choice here (the scan leaves out the project lists).
		if not (restricted or denied) then
			choice("deny", labels.deny, "kit-w-deny", "slash-circle")
			local own = {}
			for _, col in st.model.columns do
				if col.name ~= sheet.column then own["Off in " .. col.name] = true end
			end
			for i, list in st.lists do
				if not own[list] then choice("list" .. i, list, "kit-w-other-list=" .. list, "list", "Other list…") end
			end
			choice("new-list", labels["new-list"], "kit-w-new-list", "plus")
		end
	elseif kind == "give" then
		local item, col = Write.item(st, sheet.item), nil
		for _, each in st.model.columns do if each.name == sheet.column then col = each; break end end
		if item and col then return Write.give_choices(st, item, col) end
	end
	return out
end

-- The choices that take a digit, in order: those a press can take, up to nine.
function Write.digit_rows(rows)
	local out = {}
	for _, row in rows do
		if row.act then
			table.insert(out, row)
			if #out == 9 then break end
		end
	end
	return out
end

-- A record Kit keeps on this host (a fault dismissed, a learned skill kept, a suggestion set aside) has an
-- Undo of its own: no journal, no CLI. The foot names it; `record` says what to put back (`st.restore_record`).
-- The next change in the journal or another set-aside ends it.
function Write.local_change(st, what, record)
	st.local_undo = { what = what, record = record }
end

function Write.local_undo(st)
	local undo = st.local_undo
	if undo then
		-- A write that fails raises here, and the Undo stays.
		st.restore_record(undo.record)
		st.local_undo = nil
		if st.active then st.callbacks.render() end
	end
	return true
end

-- Recent changes on this host (`kit history`), in a sheet over Kit. Each row undoes its change; one that a later
-- change touched, or whose files changed on disk, says so instead.
function Write.open_history(st)
	local history = st.history or {}
	st.history = history
	history.loading = true
	st.write_cli("history", {}, nil, function(raw, why)
		if st.history ~= history then return end
		history.loading = nil
		if raw and not why and type(raw.entries) == "table" then history.entries = raw.entries
		else history.error = why or "Update the Simul CLI on this host" end
		if st.active then st.callbacks.render() end
	end)
end

local function undo_entry(st, id)
	local history = st.history
	local entry
	for _, row in history and history.entries or {} do
		if row.id == id then entry = row; break end
	end
	if not entry or entry.blocked or history.busy or st.write_busy or st.recover_id or st.recovery or st.consent_pending then return end
	if source_op(entry.op) and draft_open(st.write) then history.error = SOURCE_END_BLOCKED; return end
	if type(entry.op) == "string" and entry.op:match("^secret%-") then st.secrets = st.secrets or {}; st.secrets.stale = true end
	history.busy, history.error = id, nil
	local function done(_, why)
		if st.history ~= history then return end
		history.busy, history.error = nil, why
		-- A recovery has the foot: the list would cover it.
		if st.recover_id or st.recovery then st.history = nil else Write.open_history(st) end
	end
	if source_op(entry.op) then Write.undo_source(st, id, done) else change(st, "undo", id, nil, nil, done) end
end

-- A change that stopped part way, which any page of this host can finish (`kit history`). The page first asks what
-- the journal allows now: another page may have finished it since the list was read.
local function recover_entry(st, id)
	local history = st.history
	local entry
	for _, row in history and history.entries or {} do
		if row.id == id then entry = row; break end
	end
	if not entry or not entry.recover or entry.blocked or history.busy or st.write_busy or st.recover_id or st.recovery
		or st.consent_pending then return end
	if draft_open(st.write) then history.error = RECOVER_BLOCKED; return end
	history.busy, history.error = id, nil
	st.write_cli("recover", { id }, nil, function(raw, why)
		if st.history ~= history then return end
		history.busy = nil
		if why or not raw then history.error = why or "Update the Simul CLI on this host"
		elseif not (st.write_busy or st.recover_id or st.recovery) then
			if raw.actions and #raw.actions > 0 then
				-- A source's details, where the list may have opened from, would lie under the recovery.
				st.history, st.sources.form = nil, nil
				if source_op(entry.op) then st.write = { source_only = true } end
				st.recover_id, st.recover_op, st.recovery = id, entry.recover, raw
				persist(st)
			else
				history.error = "This change no longer waits for recovery"
				Write.open_history(st)
			end
		end
		if st.active then st.callbacks.render() end
	end)
end

-- Closes each change in `st.closing` (`LATE_CLOSE`), after a full scan. `done` checks as many projects as fit in
-- its time and says how many are left: Kit goes on while that number falls. One that cannot pass now is tried
-- again on the next visit.
function Write.close_late(st)
	if st.closing_busy or st.write_busy or st.recover_id or st.recovery or not st.active then return end
	local id
	for _, each in st.closing or {} do
		if not st.close_tried[each] then id = each; break end
	end
	if not id then return end
	st.closing_busy = true
	local function close(before)
		st.write_cli("done", { id, "--yes" }, nil, function(raw, why)
			local remaining = raw and type(raw.remaining) == "number" and raw.remaining or nil
			if why and remaining and remaining > 0 and (not before or remaining < before) then close(remaining); return end
			st.closing_busy, st.close_tried[id] = nil, true
			-- Closed, or an entry that no longer can be: undone, or gone.
			if not why or raw and (raw.missing or raw.phase == "undone") then
				table.remove(st.closing, table.find(st.closing, id))
				if #st.closing == 0 then st.closing = nil end
				if st.undo and st.undo.id == id then st.undo = nil end
				if not why then kept_notice(st, raw) end
			end
			persist(st)
			Write.close_late(st)
			if st.active then st.callbacks.render() end
		end)
	end
	close(nil)
end

-- In-place fields. An item that `can_edit` shows its fields in its details (`fields` reads them from
-- the file). Each saves on its own when the reader leaves it or presses ⏎: an edit through the direct
-- path, which applies at once when it surprises no one and keeps its draft when it does. `st.fields`
-- holds one item's values, its typed text, its errors and the field in use (`focus`). Lists (`args`,
-- `globs`, a list `scope`) show one entry per line. The regular expressions of a rule and the Try text
-- are one field: moving between them saves nothing.
local LIST_FIELDS = { args = true, globs = true }
local MULTILINE = { description = true, question = true }
local FIELD_PATH = "main.app.body.kit.kit-item.body.ib.cols.rest.kit-fields.field-%s.editor"

-- A field Kit opens itself sends no focus event. Both paths take back a waiting save, not the draft
-- or a save already in flight, and keep the caret in view when the keyboard rises.
local function caret_to(st, name, id)
	local sheet = st.fields
	sheet.focus = name
	if sheet.unsaved then
		local at = table.find(sheet.unsaved, save_name(name))
		if at then
			table.remove(sheet.unsaved, at)
			if #sheet.unsaved == 0 then sheet.unsaved = nil end
		end
	end
	st.caret = id or string.format(FIELD_PATH, name)
	st.project_focus, st.find = nil, nil
	st.callbacks.reveal(st.caret, "nearest")
	st.callbacks.focus(st.caret)
end
local FIELD_ACTS = { ["kit-w-add-regex"] = true, ["kit-w-drop-regex"] = true, ["kit-w-try"] = true,
	["kit-w-field-leave"] = true, ["kit-w-field-mine"] = true, ["kit-w-add-field"] = true, ["kit-w-field-save"] = true }
Write.FIELD_ACTS = FIELD_ACTS

function Write.fields(st, item)
	local sheet = st.fields
	return if sheet and item and sheet.item == item.key then sheet else nil
end

local function condition_part(name)
	return save_name(name) == "try"
end

local function field_text(sheet, name)
	local buf = sheet.buffers[name]
	return if buf then buf.text else ""
end

-- An MCP server's kind: `http` with a URL or an HTTP type, `stdio` with a
-- command, else neither yet.
local function transport(sheet)
	local kind = string.lower(field_text(sheet, "type"))
	if field_text(sheet, "url") ~= "" or kind == "http" or kind == "sse" or kind == "streamable-http" then return "http" end
	return if field_text(sheet, "command") ~= "" then "stdio" else nil
end

-- A field that shows even when blank: an item's name and description, and
-- what starts an MCP server (both, while neither is set).
local function required_field(sheet, kind, name)
	if kind ~= "mcp" then return name == "name" or name == "description" end
	local server = transport(sheet)
	return (name == "command" and server ~= "http") or (name == "url" and server ~= "stdio")
end

local function field_set(sheet, name)
	if name == "alwaysApply" then return Write.always(sheet) end
	if name == "condition" then return #sheet.conditions > 0 or sheet.errors.try ~= nil end
	local buf = sheet.buffers[name]
	if not buf then return false end
	return buf.text ~= "" or buf.text ~= (sheet.original[name] or "") or sheet.errors[name] ~= nil
		or (sheet.mine ~= nil and sheet.mine.key == name)
end

-- The fields the details show: the required ones and those with a value. A
-- shown field stays until the item opens again (`sheet.shown` carries over a
-- read), so a cleared field never leaves while the reader is at it.
local function show_fields(sheet, kind)
	local names = { "alwaysApply", "condition" }
	for _, name in sheet.order do table.insert(names, name) end
	for _, name in names do
		if name == "try" or (not sheet.rule and (name == "alwaysApply" or name == "condition")) then continue end
		if required_field(sheet, kind, name) or field_set(sheet, name) then sheet.shown[name] = true end
	end
	for _, key in sheet.conditions do
		if sheet.buffers[key].text ~= "" then sheet.shown.try = true; break end
	end
end

-- The optional fields Add field offers: those of this kind (and, for an MCP
-- server, of its transport) that do not show.
function Write.optional_fields(sheet, kind)
	local names = {}
	if sheet.rule then names = { "alwaysApply", "condition", "question", "scope", "globs", "interruptMode" }
	elseif kind == "mcp" then
		local server = transport(sheet)
		names = if server == "http" then { "command", "args", "type", "timeout" }
			elseif server == "stdio" then { "args", "url", "type", "timeout" }
			else { "args", "type", "timeout" }
	end
	local out = {}
	for _, name in names do
		local exists = sheet.buffers[name] ~= nil or (sheet.rule and (name == "alwaysApply" or name == "condition"))
		if exists and not (sheet.shown and sheet.shown[name]) then table.insert(out, name) end
	end
	return out
end

-- Lists take a line for each entry; a description or a question takes ⇧⏎ for a line.
function Write.multiline(sheet, name)
	return sheet.lists[name] == true or MULTILINE[name] == true
end

-- What a field needs before it can save, live as the reader types.
function Write.field_problem(sheet, name)
	local buf = sheet.buffers[name]
	if not buf or buf.text == sheet.original[name] then return nil end
	if name == "name" and buf.text == "" then return "Enter a name" end
	if name == "timeout" and buf.text ~= "" then
		local n = tonumber(buf.text)
		if not n or n <= 0 then return "Enter a positive number of milliseconds" end
	end
	return nil
end

-- Field drafts: text typed in an item's fields that did not save yet, by item key and field
-- (`condition` for a rule's regular expressions), with the value the field held when the text began
-- (`value`, `present`), which its save expects on disk. They outlive the item's details, Kit and a
-- reload (Kit.save keeps `st.field_drafts`) and come back in the field, never saved by themselves.
-- `conflict`: the file changed before the text saved, so the field shows the file and offers the text
-- (`kit-w-field-mine`); `error`: the planner's refusal at that field.
local CHANGED = "This changed on disk. Kit shows the new value."

local function item_drafts(st, key, make)
	st.field_drafts = st.field_drafts or {}
	local drafts = st.field_drafts[key]
	if not drafts and make then
		drafts = {}
		st.field_drafts[key] = drafts
	end
	return drafts
end

local function drop_draft(st, item_key, key)
	local drafts = item_drafts(st, item_key)
	if not drafts then return end
	drafts[key] = nil
	if next(drafts) == nil then st.field_drafts[item_key] = nil end
end

local function condition_texts(sheet)
	local out = {}
	for i, key in sheet.conditions do out[i] = sheet.buffers[key].text end
	return out
end

-- The rule's rows hold `texts`, one each: rows from the file keep their place, so a changed or
-- missing one counts as a change (`conditions_changed`).
local function set_conditions(sheet, texts)
	for i, text in texts do
		local key = sheet.conditions[i]
		if key then Edit.set(sheet.buffers[key], text) else add_condition(sheet, text) end
	end
	for i = #sheet.conditions, #texts + 1, -1 do
		sheet.buffers[sheet.conditions[i]] = nil
		table.remove(sheet.conditions, i)
	end
end

-- Whether a rule's rows `texts` differ from the file's rows `file`, as `conditions_changed` counts it.
local function texts_changed(file, texts)
	for i, text in file do if texts[i] ~= text then return true end end
	for i = #file + 1, #texts do if texts[i] ~= "" then return true end end
	return false
end

-- Records the field's text as a draft while it differs from the file, else drops its draft.
local function note_draft(st, sheet, name)
	-- `try` holds no field's text, and the Always switch holds none at all: its draft is the press that waits.
	if name == "try" or name == "alwaysApply" then return end
	local key = if name == "condition" or name:match("^regex%-") then "condition" else name
	local dirty = if key == "condition" then Write.conditions_changed(sheet)
		else sheet.buffers[key] ~= nil and sheet.buffers[key].text ~= sheet.original[key]
	-- Typing the original back while a save runs is an edit against what that save will write.
	if dirty or sheet.saving == key then
		item_drafts(st, sheet.item, true)[key] = { text = if key ~= "condition" then sheet.buffers[key].text else nil,
			texts = if key == "condition" then condition_texts(sheet) else nil, value = sheet.values[key], present = sheet.presence[key] }
	else drop_draft(st, sheet.item, key) end
	persist(st)
end

-- An edit saved: a draft with more text since then now expects what the save wrote.
function Write.field_saved(st, commit)
	local value = commit.value
	local present = value ~= nil and value ~= st.api.json.null
	if not present then value = nil end
	local drafts = item_drafts(st, commit.item)
	local draft = drafts and drafts[commit.key]
	if draft then draft.value, draft.present, draft.error, draft.conflict, draft.rebase = value, present, nil, nil, nil end
	local sheet = sheet_of(st, commit.item)
	-- Fields that Kit still reads, or could not read, show the draft against the file once they are read.
	if not sheet or sheet.loading or sheet.load_error then persist(st); return end
	sheet.values[commit.key], sheet.presence[commit.key] = value, present
	if commit.key ~= "condition" then sheet.original[commit.key] = commit.text
	else
		table.clear(sheet.original_conditions)
		for i, text in commit.texts do sheet.original_conditions[sheet.conditions[i] or "saved-" .. i] = text end
	end
	local waits = false
	if draft then
		if commit.key == "alwaysApply" then waits = draft.on ~= (value == true)
		elseif commit.key == "condition" then waits = Write.conditions_changed(sheet)
		else waits = sheet.buffers[commit.key].text ~= commit.text end
		if not waits then drop_draft(st, commit.item, commit.key) end
	end
	persist(st)
end

-- The planner refused an edit at a field: the refusal shows there now, or when the item opens again.
function Write.field_refused(st, commit, field, why, changed)
	local sheet = st.fields
	local open = sheet and sheet.item == commit.item and not sheet.loading
	-- The text in the field now, which may have grown since the save started, is the draft to keep.
	if open then note_draft(st, sheet, commit.key) end
	local drafts = item_drafts(st, commit.item)
	-- A switch whose refusal has no place to show, unless a newer press waits as not saved.
	if commit.key == "alwaysApply" and (changed or not open) and not (drafts and drafts.alwaysApply) then
		Write.keep_always(st, commit.item, commit.value == true)
	end
	local key = if field == "condition" then "condition" else field
	local draft = drafts and drafts[key]
	if changed then
		if draft then draft.conflict, draft.error = true, nil end
		local item = open and Write.item(st, commit.item)
		if item then Write.load_fields(st, item) end
	else
		if draft then draft.error = why end
		if open then sheet.errors[if key == "condition" then sheet.conditions[1] or "try" else key] = why end
	end
	persist(st)
end

-- How a list shows in its field: one entry a line, or the JSON list when a line cannot hold an entry
-- as it is (empty, a space at either end, a line break, or a first entry that reads as JSON).
local function list_text(value)
	local quoted, plain = {}, true
	for i, entry in value do
		if type(entry) ~= "string" then return nil end
		if entry == "" or entry:find("^%s") or entry:find("%s$") or entry:find("[\r\n]") or (i == 1 and entry:find("^%[")) then plain = false end
		quoted[i] = '"' .. entry:gsub('[%c"\\]', function(c)
			return if c == '"' then '\\"' elseif c == "\\" then "\\\\" elseif c == "\n" then "\\n" elseif c == "\t" then "\\t"
				elseif c == "\r" then "\\r" else string.format("\\u%04x", string.byte(c))
		end) .. '"'
	end
	return if plain then table.concat(value, "\n") else "[" .. table.concat(quoted, ", ") .. "]"
end

-- The texts a rule's condition value holds, in order.
local function value_texts(value)
	if type(value) == "string" then return { value } end
	local out = {}
	if type(value) == "table" then for _, text in value do if type(text) == "string" then table.insert(out, text) end end end
	return out
end

local function same_texts(a, b)
	if #a ~= #b then return false end
	for i, text in a do if b[i] ~= text then return false end end
	return true
end

-- (Re)reads the item's fields. A draft of a field comes back in it with the value it expects; one
-- whose file changed first shows the file, says so, and keeps the text one tap away. A read sheet
-- stays shown and in use while Kit reads the file again (`shown.reload`): the reader types on, and a
-- field left meanwhile saves once the new values are in. At the swap a field whose file value did not
-- change keeps its buffer, caret and unsaved text.
function Write.load_fields(st, item)
	local previous = Write.fields(st, item)
	local shown = if previous and not previous.loading and not previous.load_error then previous else nil
	local sheet = fields_sheet("fields", item)
	sheet.writes = st.writes
	sheet.shown = if previous and previous.shown then table.clone(previous.shown) else {}
	if shown then shown.reload = sheet
	else
		sheet.loading = true
		if previous then sheet.focus, sheet.want, sheet.unsaved = previous.focus, previous.want, previous.unsaved end
		st.fields = sheet
	end
	st.write_cli("fields", { "-" }, item_request(item, "edit"), function(raw, why)
		if shown then
			if st.fields ~= shown or shown.reload ~= sheet then return end
			-- What the reader did while Kit read: the field in use, a caret asked for, a field left.
			shown.reload = nil
			sheet.focus, sheet.want, sheet.unsaved, sheet.always_queued = shown.focus, shown.want, shown.unsaved, shown.always_queued
			-- What the reader opened while Kit read.
			sheet.adding = shown.adding
			for name in shown.shown or {} do sheet.shown[name] = true end
			st.fields = sheet
		elseif st.fields ~= sheet then return end
		sheet.loading = nil
		if why or not raw or type(raw.fields) ~= "table" then
			sheet.load_error = why or "Kit cannot read the fields of this item"
			if sheet.always_queued ~= nil then Write.keep_always(st, sheet.item, sheet.always_queued) end
			sheet.focus, sheet.unsaved, sheet.always_queued = nil, nil, nil
		else
			for _, field in raw.fields do
				local key = field.key
				sheet.values[key] = field.value
				sheet.presence[key] = field.present == true
				if key == "condition" then
					sheet.rule = true
					if type(field.value) == "table" then
						for _, text in field.value do if type(text) == "string" then add_condition(sheet, text, true) end end
					elseif type(field.value) == "string" then add_condition(sheet, field.value, true) end
					add_field(sheet, "try", "")
				elseif key == "alwaysApply" then
					-- A switch, not a text field: it reads `values` (`Write.always`).
					sheet.always_want = nil
				else
					local value = field.value
					local list = LIST_FIELDS[key] or type(value) == "table"
					if list then sheet.lists[key] = true end
					add_field(sheet, key, if type(value) == "table" then list_text(value) or field.display
						elseif type(value) == "number" or type(value) == "string" then tostring(value) else field.display)
				end
			end
			local same_rule = shown and shown.rule and sheet.rule
				and same_texts(value_texts(shown.values.condition), value_texts(sheet.values.condition))
			local drafts = item_drafts(st, item.key)
			for key, draft in drafts or {} do
				local buf = sheet.buffers[key]
				draft.hidden = nil
				if draft.rebase then draft.value, draft.present, draft.rebase = sheet.values[key], sheet.presence[key] == true, nil end
				if key == "alwaysApply" and sheet.rule then
					if draft.on == (sheet.values.alwaysApply == true) then drafts[key] = nil
					else sheet.shown.alwaysApply = true end
				elseif key == "condition" and sheet.rule and type(draft.texts) == "table" then
					if not texts_changed(condition_texts(sheet), draft.texts) then drafts[key] = nil
					elseif draft.conflict then
						sheet.errors[sheet.conditions[1] or "try"], sheet.mine = CHANGED, { key = key, texts = draft.texts }
					else
						set_conditions(sheet, draft.texts)
						sheet.values[key], sheet.presence[key] = draft.value, draft.present == true
						if draft.error then sheet.errors[sheet.conditions[1] or "try"] = draft.error end
					end
				elseif buf and type(draft.text) == "string" and key ~= "try" then
					if draft.text == sheet.original[key] then drafts[key] = nil
					elseif draft.conflict then sheet.errors[key], sheet.mine = CHANGED, { key = key, text = draft.text }
					else
						-- The field in use keeps its own buffer, caret and all.
						local kept = shown and shown.buffers[key]
						sheet.buffers[key] = if kept and kept.text == draft.text then kept else buffer(draft.text)
						sheet.values[key], sheet.presence[key] = draft.value, draft.present == true
						if draft.error then sheet.errors[key] = draft.error end
					end
				elseif key == "try" or key == "alwaysApply" then drafts[key] = nil
				-- Text for a field that the file does not offer now waits: the field can come back.
				else draft.hidden = true end
			end
			if drafts and next(drafts) == nil then st.field_drafts[item.key] = nil end
			if shown then
				-- A field whose file value is the one it showed keeps the reader's buffer as it is, unless
				-- its save found the file changed (`mine`): then it shows the file.
				local mine = sheet.mine and sheet.mine.key
				for _, key in sheet.order do
					local kept = shown.buffers[key]
					if kept and key ~= mine and sheet.original[key] == shown.original[key] then
						sheet.buffers[key] = kept
						sheet.errors[key] = sheet.errors[key] or shown.errors[key]
					end
				end
				if sheet.buffers.try == shown.buffers.try then sheet.test = shown.test end
				if same_rule and mine ~= "condition" then
					-- The rule's rows as the reader has them: added rows, the row in use and its caret.
					for _, key in sheet.conditions do sheet.buffers[key] = nil end
					sheet.conditions, sheet.original_conditions, sheet.condition_id =
						shown.conditions, shown.original_conditions, shown.condition_id
					for _, key in sheet.conditions do
						sheet.buffers[key] = shown.buffers[key]
						sheet.errors[key] = sheet.errors[key] or shown.errors[key]
					end
					sheet.bad_regex, sheet.path_filters = shown.bad_regex, shown.path_filters
				end
			end
			if sheet.focus and not sheet.buffers[sheet.focus] then sheet.focus = nil end
			if sheet.rule then validate_regex(st, sheet) end
			show_fields(sheet, item.kind)
		end
		if sheet.want then Write.focus_wanted(st) end
		-- A field left while Kit read saves now; a write since the read starts another.
		if shown or waits(sheet) then Write.sync_fields(st) end
		if st.active then st.callbacks.render() end
	end)
end

-- Defined below: they save what the reader left.
local set_always: any

-- Saves the next thing that waits in the fields of an item the reader left; true when a write starts. What
-- cannot save stays a draft, which the field shows when the item opens again.
local function run_left(st)
	local write = st.write
	if not st.left_fields or not st.model or st.provisional or not Write.ready(st) or write.form or write.request or write.plan then return false end
	while st.left_fields do
		local sheet = st.left_fields[1]
		local item = Write.item(st, sheet.item)
		-- After a rename the rows still hold the old name: the scan on its way brings the item.
		if not item and (st.pending or st.next_scan) then return false end
		if item and Write.can_edit(item) and sheet.unsaved then
			local name = table.remove(sheet.unsaved, 1)
			if #sheet.unsaved == 0 then sheet.unsaved = nil end
			if unattended(st, Write.commit_field, st, name, sheet) then return true end
		elseif item and Write.can_edit(item) and sheet.always_queued ~= nil and not (write.picked and #write.picked > 0) then
			local on = sheet.always_queued
			sheet.always_queued = nil
			if on ~= Write.always(sheet) then
				unattended(st, set_always, st, item, on, sheet.values.alwaysApply, sheet.presence.alwaysApply == true, sheet)
				return true
			end
		else
			if sheet.always_queued ~= nil then Write.keep_always(st, sheet.item, sheet.always_queued) end
			forget_left(st, sheet)
		end
	end
	return false
end

-- The open item's fields, read again after a write (`st.writes`) and dropped when no editable item is open.
-- What waits in the fields of an item the reader left saves first.
function Write.sync_fields(st)
	local item = st.model and not st.model.managed_on and Write.item(st, st.selected)
	if item and not Write.can_edit(item) then item = nil end
	if st.fields and not (item and st.fields.item == item.key) then Write.leave_fields(st) end
	if item then
		for _, left in st.left_fields or {} do
			if left.item == item.key then
				if st.fields then absorb(st, st.fields, left) else st.fields = left; forget_left(st, left) end
				break
			end
		end
	end
	run_left(st)
	if not item then return end
	local sheet = st.fields
	if not sheet then Write.load_fields(st, item)
	elseif sheet.loading or sheet.reload or sheet.saving or st.write_busy or st.recover_id then return
	elseif sheet.unsaved and not st.write.form then
		-- A field left while another write ran saves now; one that starts no write gives way to the next.
		local name = table.remove(sheet.unsaved, 1)
		if #sheet.unsaved == 0 then sheet.unsaved = nil end
		if not unattended(st, Write.commit_field, st, name) then Write.sync_fields(st) end
	elseif sheet.always_queued ~= nil then
		-- Always pressed while that write ran: saved now, if it still changes the switch.
		local on = sheet.always_queued
		sheet.always_queued = nil
		if on ~= Write.always(sheet) then unattended(st, Write.act, st, "kit-w-always", if on then "on" else "off", item) end
	elseif sheet.writes ~= st.writes then Write.load_fields(st, item) end
end

-- The field a review notice names: the description (a scan notice, or omp's blank description), the rule's
-- regular expressions, else the first one.
local function fault_field(st, item)
	local notice = (item.notice or ""):lower()
	if notice:find("description", 1, true) then return "description" end
	if notice:find("regular expression", 1, true) then return "condition" end
	for _, index in item.proactive or {} do
		local n = st.model.row_notices[index]
		if n.kind == "broken-skill" and n.category == "blank-description" then return "description" end
	end
	return true
end
Write.fault_field = fault_field

-- Always (a rule's `alwaysApply`) saves when it is pressed, through the direct path: on, or off, which takes
-- the key out of the file. `expected`/`present`: the value the file holds now. With the item's fields open,
-- the switch shows the new state at once and a refusal shows under it (`field_commits`).
-- `left`: the fields of an item the reader left.
function set_always(st, item, on, expected, present, left)
	local draft = item_request(item, "edit")
	draft.fields = { alwaysApply = if on then true else st.api.json.null }
	draft.expected, draft.expectedPresent = { alwaysApply = expected }, { alwaysApply = present }
	local sheet = left or st.fields
	drop_draft(st, item.key, "alwaysApply")
	if sheet and sheet.item == item.key and not sheet.loading then
		field_commits[draft] = { item = item.key, key = "alwaysApply", value = draft.fields.alwaysApply }
		sheet.always_want, sheet.errors.alwaysApply = on, nil
	end
	plan(st, draft, nil, true)
end

-- The open rule's Always as the switch shows it: the value it waits to save (`always_queued`), the value it
-- saves while that write runs, else the file's.
function Write.always(sheet)
	if sheet.always_queued ~= nil then return sheet.always_queued end
	if sheet.saving == "alwaysApply" and sheet.always_want ~= nil then return sheet.always_want end
	return sheet.values.alwaysApply == true
end

-- Kit can start a write now: no write or recovery runs and no consent waits.
function Write.ready(st)
	return not (st.write_busy or st.recover_id or st.recovery or st.consent_pending)
end

-- A press runs now, or waits behind the write that runs (`enqueue_verb`). A control whose act writes is off
-- otherwise, so no press is lost.
function Write.takes(st)
	return Write.ready(st) or Write.queues(st)
end

-- Always pressed (the switch, or Turn off Always under Globs). While a write or a recovery runs, the press waits
-- in `always_queued` and the switch shows it; `sync_fields` saves it once Kit can write. A draft or a sheet that
-- waits for the reader says so under the switch (C17): nothing is dropped without a word.
local function always_act(st, value, item)
	local sheet = st.fields
	if not (item and sheet and sheet.item == item.key and sheet.rule and not sheet.loading) then return true end
	drop_draft(st, item.key, "alwaysApply")
	local current = if sheet.saving == "alwaysApply" and sheet.always_want ~= nil then sheet.always_want else sheet.values.alwaysApply == true
	local on = if value == "on" then true elseif value == "off" then false else not Write.always(sheet)
	if st.write_busy or st.recover_id or sheet.saving ~= nil or sheet.reload then
		sheet.always_queued = if on ~= current then on else nil
		return true
	end
	local w = st.write
	if st.recovery or st.consent_pending or w.form or w.request or w.parked and not st.unattended or w.plan or (w.picked and #w.picked > 0) then
		-- The foot's own verbs differ: picks have Clear picks, a set-aside draft Resume and Discard.
		sheet.errors.alwaysApply = if st.recovery or st.consent_pending or w.form or w.request or w.plan then "Apply or cancel the draft in the foot first"
			elseif w.parked and not st.unattended then "Resume or discard the waiting draft first"
			else "Clear the picks first"
		return true
	end
	sheet.always_queued = nil
	if on ~= current then set_always(st, item, on, sheet.values.alwaysApply, sheet.presence.alwaysApply == true) end
	return true
end

-- Always is on and a glob or a condition is saved or typed: omp loads the rule in every session anyway.
function Write.always_conflict(sheet)
	if not sheet.rule or not Write.always(sheet) then return false end
	if sheet.buffers.globs and sheet.buffers.globs.text:match("%S") then return true end
	for _, key in sheet.conditions do
		if sheet.buffers[key].text:match("%S") then return true end
	end
	return false
end

-- Puts the caret in the field `sheet.want` names once the fields are read.
function Write.focus_wanted(st)
	local sheet = st.fields
	local want = sheet and sheet.want
	if not want or sheet.loading then return end
	sheet.want = nil
	local name = if want == "condition" then sheet.conditions[1] elseif type(want) == "string" and sheet.buffers[want] then want
		else sheet.order[1]
	if not name or name == "try" then return end
	sheet.shown = sheet.shown or {}
	sheet.shown[if condition_part(name) then "condition" else name] = true
	-- Make conditional: the switch it turned off stays in view beside Globs.
	if want == "globs" then sheet.shown.alwaysApply = true end
	caret_to(st, name)
end
local focus_wanted = Write.focus_wanted

-- The value a field saves: a list from its lines (or the JSON list the field shows when a line cannot
-- hold an entry, `list_text`), a number for a timeout, nothing for an empty field. Nil and the problem
-- when a JSON list does not read.
local function field_value(st, sheet, name, text)
	if sheet.lists[name] then
		if text:find("^%s*%[") then
			local ok, parsed = pcall(st.api.json.decode, text)
			if not ok or type(parsed) ~= "table" then return nil, "Enter one entry a line, or a JSON list of text" end
			for i, entry in parsed do
				if type(i) ~= "number" or type(entry) ~= "string" then return nil, "Enter one entry a line, or a JSON list of text" end
			end
			return if #parsed > 0 then parsed else st.api.json.null
		end
		local out = {}
		for line in (text .. "\n"):gmatch("(.-)\n") do
			local entry = line:match("^%s*(.-)%s*$")
			if entry ~= "" then table.insert(out, entry) end
		end
		return if #out > 0 then out else st.api.json.null
	end
	if text == "" then return st.api.json.null end
	if name == "timeout" then return tonumber(text) end
	return text
end

-- Saves one field when it changed; false when nothing starts (no change, a problem, a write running).
-- `left`: the fields of an item the reader left.
function Write.commit_field(st, name, left)
	local sheet = left or st.fields
	local item = sheet and Write.item(st, sheet.item)
	if not item or sheet.loading or sheet.load_error or st.write.form then return false end
	-- While a write runs or Kit reads the fields again, the save waits: for its turn, and the values it must expect.
	if st.write_busy or st.recover_id or sheet.reload then
		name = save_name(name)
		sheet.unsaved = sheet.unsaved or {}
		if not table.find(sheet.unsaved, name) then table.insert(sheet.unsaved, name) end
		return false
	end
	local key = if condition_part(name) then "condition" else name
	local draft = item_request(item, "edit")
	draft.fields, draft.expected, draft.expectedPresent = {}, {}, {}
	-- What goes to the planner, kept apart from the field, where the reader can type on.
	local commit = { item = item.key, key = key }
	if key == "condition" then
		if not sheet.rule or not Write.conditions_changed(sheet) or (sheet.bad_regex and next(sheet.bad_regex)) then return false end
		local next_patterns, before = patterns(sheet, true), sheet.values.condition
		draft.fields.condition = if #next_patterns == 0 then st.api.json.null
			elseif #next_patterns == 1 and type(before) == "string" then next_patterns[1] else next_patterns
		commit.texts = condition_texts(sheet)
	else
		local buf = sheet.buffers[key]
		if not buf or buf.text == sheet.original[key] then return false end
		local problem = Write.field_problem(sheet, key)
		local value
		if not problem then value, problem = field_value(st, sheet, key, buf.text) end
		if problem then sheet.errors[key] = problem; return false end
		draft.fields[key], commit.text = value, buf.text
	end
	commit.value = draft.fields[key]
	draft.expected[key], draft.expectedPresent[key] = sheet.values[key], sheet.presence[key]
	-- The CLI asks omp nothing about a new description of a skill with no namesake, and it knows only its own
	-- inventory. The page holds what omp found too: it says when there is one.
	if item.kind == "skill" then
		for _, other in st.model.items do
			if other.kind == "skill" and other.name == item.name and other.path ~= item.path then draft.checkLoads = true; break end
		end
	end
	-- A draft in the foot waits for Apply or Cancel; a field's earlier draft gives way to this one.
	local waiting = st.write.request
	if waiting and not (waiting.op == "edit" and waiting.path == item.path and waiting.name == item.name) then
		sheet.errors[if key == "condition" then sheet.conditions[1] or name else key] = "Apply or cancel the draft in the foot first"
		return false
	end
	field_commits[draft] = commit
	plan(st, draft, nil, true)
	return true
end

-- The reader leaves the field in use: it saves. A move between the parts of a rule's condition does not.
function Write.leave_field(st, to)
	local sheet = st.fields
	local name = sheet and sheet.focus
	if not name or (to and condition_part(name) and condition_part(to)) then return false end
	sheet.focus = nil
	return Write.commit_field(st, name)
end

local function field_act(st, act, value)
	local sheet = st.fields
	if not sheet or sheet.loading then return true end
	if act == "kit-w-add-field" then
		if not value then sheet.adding = not sheet.adding or nil; return true end
		local name = value
		if name == "condition" and sheet.rule then
			if #sheet.conditions == 0 then add_condition(sheet, "") end
			name = sheet.conditions[1]
		elseif name ~= "alwaysApply" and not sheet.buffers[name] then return true end
		sheet.adding, sheet.shown = nil, sheet.shown or {}
		sheet.shown[value] = true
		-- The switch opens off; a text field opens with the caret.
		if name == "alwaysApply" then return true end
		Write.leave_field(st, name)
		caret_to(st, name)
	elseif act == "kit-w-field-save" and value then
		-- Save beside "Not saved yet": the field's text, or the rule's conditions (`try` stands for them).
		Write.commit_field(st, if value == "condition" then "try" else value)
	elseif act == "kit-w-field-leave" then
		if sheet.focus then Write.leave_field(st); st.callbacks.focus("main.app") end
	elseif act == "kit-w-field-mine" and sheet.mine and sheet.mine.key == "condition" and sheet.rule and sheet.mine.texts then
		-- The rule's rows the reader had before the file changed: back in place, saved when they leave them.
		set_conditions(sheet, sheet.mine.texts)
		for _, key in sheet.conditions do sheet.errors[key] = nil end
		sheet.mine, sheet.errors.try, sheet.test = nil, nil, nil
		validate_regex(st, sheet)
		note_draft(st, sheet, "condition")
		local key = sheet.conditions[1]
		if key then caret_to(st, key) end
	elseif act == "kit-w-field-mine" and sheet.mine and sheet.buffers[sheet.mine.key] then
		-- The text the reader typed before the file changed: back in the field, saved when they leave it.
		local key = sheet.mine.key
		Edit.set(sheet.buffers[key], sheet.mine.text)
		sheet.mine, sheet.errors[key] = nil, nil
		note_draft(st, sheet, key)
		caret_to(st, key)
	elseif act == "kit-w-add-regex" and sheet.rule then
		add_condition(sheet, "")
		local key = sheet.conditions[#sheet.conditions]
		Write.leave_field(st, key)
		caret_to(st, key)
	elseif act == "kit-w-drop-regex" and sheet.rule and type(value) == "string" and sheet.buffers[value] and value:match("^regex%-") then
		-- The × names its result: the condition saves without the row.
		local i = table.find(sheet.conditions, value)
		if i then table.remove(sheet.conditions, i); sheet.buffers[value] = nil end
		if sheet.bad_regex then sheet.bad_regex[value] = nil end
		sheet.errors[value], sheet.test = nil, nil
		if sheet.focus == value then sheet.focus = nil end
		st.callbacks.focus("main.app")
		validate_regex(st, sheet)
		note_draft(st, sheet, "condition")
		Write.commit_field(st, "try")
	elseif act == "kit-w-try" and sheet.rule then
		local condition = patterns(sheet)
		if #condition == 0 then sheet.test = "Add a regular expression first"; return true end
		local text, generation = sheet.buffers.try.text, sheet.regex_generation
		request(st, "regex", { "-" }, { condition = condition, text = text }, function(raw, why)
			if sheet.buffers.try.text == text and sheet.regex_generation == generation then
				sheet.test = if why then nil elseif raw.match then "Matches"
					elseif raw.pathFilters then "Path filters apply to files from edits and writes, not this text." else "Does not match"
			end
		end)
	end
	return true
end

-- A key in the field in use. ⏎ saves and leaves (⌘⏎ in a list, where ⏎ starts the next entry; ⇧⏎
-- adds a line to a description or a question); esc leaves, and leaving saves.
local function field_key(st, key)
	local sheet = st.fields
	local name = sheet.focus
	local buf = name and sheet.buffers[name]
	local plain = not key.alt and not key.meta and not key.ctrl
	-- A field in use takes every plain key: none falls through to Kit's shortcuts.
	if not buf then return plain end
	if plain and key.name == "escape" then
		Write.leave_field(st)
		st.callbacks.focus("main.app")
		return true
	end
	local multiline = Write.multiline(sheet, name)
	if key.name == "enter" and not key.ctrl and not key.alt then
		local line = if sheet.lists[name] then not key.meta else key.shift and multiline
		if not line then
			if name == "try" then return field_act(st, "kit-w-try") end
			Write.leave_field(st)
			st.callbacks.focus("main.app")
			return true
		end
	end
	if #(key.text or "") > 2048 then return plain end
	local result = Edit.key(buf, key, multiline)
	if result == "changed" then
		sheet.errors[name], sheet.test = nil, nil
		if name:match("^regex%-") then validate_regex(st, sheet) end
		note_draft(st, sheet, name)
	end
	return plain or result ~= nil
end

local form_actions = {
	handoff = { ["kit-w-owner-copy"] = true },
	move = { ["kit-w-target"] = true, ["kit-w-new-bundle"] = true },
	cell = { ["kit-w-deny"] = true, ["kit-w-lift"] = true, ["kit-w-allow"] = true, ["kit-w-edit-limits"] = true, ["kit-w-new-list"] = true,
		["kit-w-other-list"] = true },
	give = { ["kit-w-give-use"] = true, ["kit-w-give-move"] = true },
	["new-list"] = { ["kit-w-restricted"] = true, ["kit-w-review"] = true },
	["new-bundle"] = { ["kit-w-sphere"] = true, ["kit-w-review"] = true },
	["bundle-projects"] = { ["kit-w-bundle-attach"] = true, ["kit-w-bundle-detach"] = true, ["kit-w-review"] = true },
	["project-attach"] = { ["kit-w-bundle-attach"] = true },
	consent = { ["kit-w-grant"] = true },
	["setup-folder"] = { ["kit-w-review"] = true },
	["init-existing"] = { ["kit-w-review"] = true },
	["adopt-bundle"] = { ["kit-w-folder-pick"] = true, ["kit-w-review"] = true, ["kit-w-adopt-open"] = true },
}
-- The column a cell act names, when the item is absent there (no deny or list changes anything there).
local function absent_column(st, item, value)
	local col = st.model.columns[tonumber(value) or 0]
	return if col and Write.left_out(item, col) then col else nil
end

-- A sphere with the old name is a candidate, never an automatic reconnection.
function Write.returned_template(st, col)
	local link = col and col.basedOn
	if link and link.state == "missing" then
		for _, other in st.model.columns do if other.name == link.sphere then return other.name end end
	end
	return nil
end

-- The request a project control names (`Write.project_value`), or nil when the control is not offered now.
function project_draft(st, item, act, value)
	if not Write.can_deny(item) then return nil end
	if act == "kit-w-project-lift" then
		-- A project entry that the scan found (`project_denies`), named by `Write.project_lift_value`, whose
		-- list only that entry uses and names the item: no check needed.
		for _, entry in item.project_denies or {} do
			if entry.lift and Write.project_value(st, item, Write.project_lift_value(entry)) == value then
				local draft = item_request(item, "lift")
				draft.inProjects, draft.projects, draft.list = { entry.project }, { entry.project }, entry.list
				return draft
			end
		end
		return nil
	end
	-- The project check names the folder; its project entry holds the deny (`inProjects`).
	local result = Write.project_action(st, item)
	if not result or result.act ~= act or value ~= Write.project_value(st, item, result.path) then return nil end
	local draft = item_request(item, if act == "kit-w-project-on" then "lift" else "deny")
	-- Kit checks that folder, so the result shows whether the item turned.
	draft.inProjects, draft.projects = { result.path }, { result.path }
	if act == "kit-w-project-on" then draft.list = result.list end
	return draft
end

-- Both pickers plan the same one-folder change. Even a routine attachment waits for Apply.
local function plan_assignment(st, project, path, detach)
	if Write.read_only(st) then st.write.error = "Kit is read only"; return end
	local bundle = project_bundle(st, path)
	local why
	if not bundle then why = "This bundle is no longer in Kit"
	elseif detach then
		project = assigned(bundle, project)
		if not project then why = "This project no longer lists the bundle" end
	elseif not Write.can_attach(bundle) then why = "This project cannot use this bundle"
	elseif assigned(bundle, project) then why = "This project already uses the bundle"
	else why = project_problem(st, project) end
	if why then st.write.error = why; return end
	plan(st, { op = if detach then "detach-bundle" else "attach-bundle", destination = bundle.path, inProjects = { project } })
end

function Write.act(st, act, value, row_item)
	-- Always never stops at the guards below: it saves now or waits (`always_act`).
	if act == "kit-w-always" then return always_act(st, value, row_item or Write.item(st, st.selected)) end
	if act == "kit-w-history" then
		st.history = nil
		Write.open_history(st)
		return true
	end
	if act == "kit-w-history-close" then st.history = nil; return true end
	if act == "kit-w-history-recover" then
		recover_entry(st, value)
		return true
	end
	if act == "kit-w-history-undo" then
		undo_entry(st, value)
		persist(st)
		return true
	end
	-- A cell or a direct verb pressed while Kit writes waits its turn. A field's own acts, Fix, Rename and
	-- Details change only the page, so they pass; a field's save waits too (`commit_field`).
	local reads = FIELD_ACTS[act] or act == "kit-w-fix" or act == "kit-w-rename" or act == "kit-w-details"
	if st.write_busy and act:match("^kit%-w%-") and not reads then
		if act == "kit-w-cell-quick" then
			if row_item then enqueue_cell(st, row_item, value) end
		elseif Write.queues(st) then enqueue_verb(st, act, value, row_item or Write.item(st, st.selected)) end
		return true
	end
	if st.recover_id and not (st.write_busy and reads)
		and act ~= "kit-w-recover" and act ~= "kit-w-recover-choice" and act ~= "kit-w-stage-again" then return true end
	if not act:match("^kit%-w%-") then return false end
	if FIELD_ACTS[act] then return field_act(st, act, value) end
	if act:match("^kit%-w%-secret") then return Write.secret_act(st, act, value, row_item) end
	-- After a secret change the next full scan reads the status again.
	if (act == "kit-w-apply" and Write.secret_draft(st)) or (act == "kit-w-undo" and st.undo and type(st.undo.op) == "string"
		and st.undo.op:match("^secret%-")) or (act == "kit-w-recover-choice" and st.recovery and type(st.recovery.op) == "string"
		and st.recovery.op:find("secret-", 1, true)) then st.secrets = st.secrets or {}; st.secrets.stale = true end
	if st.consent_pending then
		if act == "kit-w-recover-consent" then Write.restore_consent(st)
		elseif act == "kit-w-close" then
			st.write.form, st.write_focus = nil, nil
			persist(st)
		end
		return true
	end
	-- Source failures stay visible until the next ordinary write. They must
	-- not become part of a durable draft when that next write starts.
	if st.write.source_only and not st.recover_id then st.write = {} end
	local sheet = st.write.form
	if sheet and sheet.kind == "file-in" then sheet.kind = "move" end
	local write = st.write
	if not sheet and write.pending and write.request and act ~= "kit-w-clear" and act ~= "kit-w-apply"
		and act ~= "kit-w-consent" and act ~= "kit-w-review-stale" and act ~= "kit-w-copy-edit" and act ~= "kit-w-open-edit"
		and act ~= "kit-w-owner-retry"
		and act ~= "kit-w-recover" and act ~= "kit-w-recover-choice" and act ~= "kit-w-stage-again" and act ~= "kit-w-details"
		and act ~= "kit-w-refusal-open" then return true end
	-- A form with typed text opens over a parked draft: each keeps its own (`reopen`).
	-- A press that waited was taken before the draft was in its way: it runs. So does the
	-- close of an error's sheet (a refused Undo), which keeps the draft.
	if write.parked and not st.unattended and not sheet and not write.request and not write.plan and act ~= "kit-w-resume" and act ~= "kit-w-discard"
		and act ~= "kit-w-undo" and act ~= "kit-w-recover" and act ~= "kit-w-recover-choice"
		and act ~= "kit-w-new-bundle" and act ~= "kit-w-setup-folder" and act ~= "kit-w-init-existing"
		and act ~= "kit-w-bundle-projects" and act ~= "kit-w-project-attach" and act ~= "kit-w-project-detach"
		and not (act == "kit-w-clear" and write.error) then return true end
	if sheet and act ~= "kit-w-close" and act ~= "kit-w-refusal-open" and not form_actions[sheet.kind][act] then return true end
	local item = row_item or Write.item(st, st.selected)
	if act == "kit-w-break-link" or act == "kit-w-relink" then
		local col = st.model and st.model.columns[st.column]
		if col and col.basedOn and not write.request and not sheet then
			local parent = Write.returned_template(st, col)
			local projects = if col.project then { col.project } else nil
			if act == "kit-w-break-link" and value == col.name then
				plan(st, { op = "break-link", name = col.name, projects = projects })
			elseif act == "kit-w-relink" and parent and value == col.name .. ":" .. parent then
				plan(st, { op = "relink", name = col.name, template = parent, projects = projects })
			end
		end
	elseif act == "kit-w-clear" then
		-- Cancel draft takes back the draft alone: its picks stay for another verb (esc, the phone's
		-- pull), and so does closing a refusal. With neither it is Clear picks.
		local draft = write.request ~= nil or write.plan ~= nil or write.error ~= nil
		st.write = { form = write.pending, picked = if draft then write.picked else nil, parked = write.parked }
		if not draft then st.selecting, st.chip_extra = nil, nil end
		st.write_focus = nil
		Write.resume_edit(st)
		st.callbacks.focus("main.app")
	elseif act == "kit-w-close" then
		if sheet and sheet.kind == "consent" then
			if sheet.retry then st.write = { form = write.pending, parked = write.parked }; Write.resume_edit(st)
			else write.form = nil end
		elseif sheet and sheet.kind == "journal" then write.form = nil
		elseif Write.has_input(sheet) then
			if write.parked then keep(st, write.parked, true) end
			keep(st, sheet, true)
			st.write = { parked = sheet, picked = write.picked }
		else
			keep(st, sheet, false)
			st.write = { picked = write.picked, parked = write.parked }
		end
		st.write_focus = nil
		st.callbacks.focus("main.app")
	elseif act == "kit-w-resume" and write.parked then
		st.write = { form = write.parked }
		Write.resume_edit(st)
	elseif act == "kit-w-discard" and write.parked then
		keep(st, write.parked, false)
		st.write = {}
	elseif act == "kit-w-pick" and row_item and Write.can_move(row_item) then
		local picks = st.write.picked or {}
		local index = table.find(picks, row_item.key)
		if index then table.remove(picks, index)
		elseif #picks < Write.MOST_PICKS then table.insert(picks, row_item.key)
		else st.write.error = "Pick no more than " .. Write.MOST_PICKS .. " items"; return true end
		st.write.picked = if #picks > 0 then picks else nil
	elseif act:match("^kit%-w%-picks%-") then
		local items = Write.picks(st)
		if #items == 0 then return true end
		if #items ~= #st.write.picked then
			-- The others stay picked: the next press takes them.
			st.write.picked = {}
			for i, picked in items do st.write.picked[i] = picked.key end
			st.write.error = "A picked item is no longer in Kit"
			return true
		end
		-- A scan can bring more: an owner that let an item go makes its pick one that can move (`sort_picks`).
		if #items > Write.MOST_PICKS then
			st.write.error = "Pick no more than " .. Write.MOST_PICKS .. " items to move or delete"
			return true
		end
		-- The picks stay until their change applies (`applied`): closing the sheet or the draft keeps them.
		if act == "kit-w-picks-move" then
			st.write.form = fields_sheet("move")
			st.write.form.items = table.clone(st.write.picked)
		elseif act == "kit-w-picks-delete" and value == Write.pick_token(st, items) then
			plan(st, picks_request(items, "delete"), nil, true)
		end
	elseif (act == "kit-w-move" and item) or (act == "kit-w-delete" and row_item) then
		if act == "kit-w-delete" and item.owner and item.owner.link then
			plan(st, item_request(item, "remove-link"))
		elseif Write.handoff_reason(item) then
			write.form = fields_sheet("handoff", item)
			write.form.moving = act == "kit-w-move"
		elseif act == "kit-w-move" then write.form = fields_sheet("move", item)
		else plan(st, item_request(item, "delete"), nil, true) end
	elseif act == "kit-w-owner-copy" and sheet then
		local source = Write.item(st, sheet.item)
		local command = source and Write.owner_command(source)
		if command and value == tostring(st.stamp) then st.callbacks.copy(command) end
	elseif act == "kit-w-bundle-projects" and st.full_at and not write.request and not Write.read_only(st) then
		local bundle = project_bundle(st, value)
		if not bundle or not (Write.can_attach(bundle) or bundle.projects) then return true end
		local form = fields_sheet("bundle-projects")
		form.target, form.detach_only = bundle.path, not Write.can_attach(bundle)
		add_field(form, "project", "")
		reopen(st, form)
		if st.find then st.find = nil; st.callbacks.focus("main.app") end
	elseif (act == "kit-w-project-attach" or act == "kit-w-project-detach") and type(value) == "table"
		and not write.request and not Write.read_only(st) then
		local project = project_path(st, value.project)
		if act == "kit-w-project-detach" then
			-- Prefer the scan's project path. Let the planner resolve links and
			-- remove entries that the inventory no longer accepts.
			local bundle = project_bundle(st, value.bundle)
			local folder = bundle and assigned(bundle, project) or project
			plan(st, { op = "detach-bundle", destination = value.bundle, inProjects = { folder } })
		else
			local problem = project_problem(st, project)
			if problem then write.error = problem
			else
				local form = fields_sheet("project-attach")
				form.project = project
				reopen(st, form)
			end
		end
	elseif (act == "kit-w-bundle-attach" or act == "kit-w-bundle-detach") and sheet then
		local token, path = (value or ""):match("^(.-)\31(.*)$")
		if token ~= choice_token(st, sheet) then return true end
		keep(st, sheet, false)
		plan_assignment(st, sheet.project or path, sheet.target or path, act == "kit-w-bundle-detach")
	elseif act == "kit-w-target" and sheet then
		local token, destination = (value or ""):match("^(.-)\31(.*)$")
		if token ~= choice_token(st, sheet) then return true end
		local sources = {}
		if sheet.items then
			for _, key in sheet.items do
				local source = Write.item(st, key)
				if not source then st.write.error = "A picked item is no longer in Kit"; return true end
				table.insert(sources, source)
			end
		else
			local source = Write.item(st, sheet.item)
			if source then sources[1] = source end
		end
		local bundle
		for _, b in st.model.bundles do if b.path == destination then bundle = b; break end end
		if #sources > 0 and bundle then
			for _, source in sources do
				if not Write.can_move(source) or bundle.path == source.group.path or not move_target(bundle, source.group.kind == "learned") then return true end
			end
			local draft = picks_request(sources, if bundle.kind == "shelf" then "remove" else "move")
			draft.destination = bundle.path
			plan(st, draft, nil, true)
		end
	elseif act == "kit-w-replace" and Write.can_replace(st) then
		local draft = table.clone(write.request)
		draft.op = "replace"
		draft.replace = nil
		plan(st, draft)
	elseif (act == "kit-w-fix" or act == "kit-w-rename") and item and Write.can_edit(item) then
		-- A review row's Fix: the item's details, with the caret in the field at fault. Rename (a Lost
		-- item): the caret in its name.
		st.open_item(item)
		if st.fields then
			st.fields.want = if act == "kit-w-rename" then "name" else fault_field(st, item)
			focus_wanted(st)
		end
	elseif act == "kit-w-on" and item and item.disabled and Write.can_edit(item) and item.kind ~= "agent" then
		-- Turn on: `enabled: false` leaves the file (front matter or the server's entry), and Undo puts it back.
		local draft = item_request(item, "edit")
		draft.fields, draft.expected, draft.expectedPresent = { enabled = st.api.json.null }, { enabled = false }, { enabled = true }
		plan(st, draft, nil, true)
	elseif act == "kit-w-shelf" and item and Write.can_move(item) and item.group.kind ~= "shelf" then
		plan(st, item_request(item, "remove"), nil, true)
	elseif act == "kit-w-conditional" and item and item.kind == "rule" and Write.can_edit(item) then
		-- Make conditional (a rule that puts its sphere over budget): Always goes off at once, and the caret
		-- waits in Globs for the files that should load it.
		st.open_item(item)
		local fields = st.fields
		if fields then
			fields.shown = fields.shown or {}
			fields.shown.alwaysApply = true
		end
		local loaded = fields ~= nil and not fields.loading
		set_always(st, item, false, if loaded then fields.values.alwaysApply else true,
			if loaded then fields.presence.alwaysApply == true else true)
		if st.fields then
			st.fields.want = "globs"
			focus_wanted(st)
		end
	elseif act == "kit-w-opens-folder" and st.model.kit_folder then st.callbacks.open(st.model.kit_folder)
	elseif (act == "kit-w-setup-folder" and st.model.default_kit_folder) or act == "kit-w-init-existing" then
		local kind = if act == "kit-w-setup-folder" then "setup-folder" else "init-existing"
		local form = fields_sheet(kind)
		add_field(form, "folder", if kind == "setup-folder" then Model.short(st.model.default_kit_folder, st.model.home) else "")
		reopen(st, form)
	elseif act == "kit-w-adopt-folder" and st.model.kit_folder then
		st.write.form = fields_sheet("adopt-bundle")
	elseif act == "kit-w-folder-pick" and sheet and sheet.kind == "adopt-bundle" and not sheet.target then
		for _, bundle in st.model.bundles do
			if bundle.path == value and not bundle.managedSource and bundle.adoptable and bundle.exists and not bundle.adoptBlock then
				local name = bundle.ownSphere or bundle.path:match("/([^/]+)$")
				local valid = bundle_name(name)
				local form = fields_sheet(sheet.kind)
				form.target, form.ownSphere = bundle.path, bundle.ownSphere
				add_field(form, "name", if valid then name else "")
				local key = Write.draft_key(form)
				local kept = st.drafts[key] or (write.parked and Write.draft_key(write.parked) == key)
				if valid and not kit_bundle(st, name) and not kept then
					write.name_form = form
					plan(st, { op = sheet.kind, path = bundle.path, ownSphere = bundle.ownSphere, name = name }, nil, true)
				else reopen(st, form) end
				break
			end
		end
	elseif act == "kit-w-adopt-open" and sheet and sheet.kind == "adopt-bundle" then
		for _, bundle in st.model.bundles do
			if bundle.adoptBlock and bundle.adoptBlock.target == value then st.callbacks.open(value); break end
		end
	elseif act == "kit-w-refusal-open" and write.refusal then
		st.callbacks.open(write.refusal.target)
	elseif act == "kit-w-details" and write.plan then
		write.details = not write.details or nil
	elseif act == "kit-w-stage-again" and write.stage_again and st.recover_id then
		change(st, "recover", st.recover_id, "put-back")
	elseif act == "kit-w-new-bundle" then
		local form = fields_sheet("new-bundle")
		add_field(form, "name", "")
		add_field(form, "path", "")
		reopen(st, form)
	elseif act == "kit-w-cell-choices" and item then
		-- The cell's choices, without a change (`o`): a sphere that does not get the item shows Give's, also
		-- where a click would take the only one.
		local col = st.model.columns[tonumber(value) or 0]
		if col and Write.left_out(item, col) then
			if Write.give_count(st, item, col) > 0 then
				local form = fields_sheet("give", item)
				form.column = col.name
				st.write.form = form
			end
		elseif col and Write.can_deny(item) then
			cell_choices(st, item, col, Model.cell(item, col))
		end
	elseif (act == "kit-w-cell" or act == "kit-w-cell-quick") and item and absent_column(st, item, value) then
		-- A sphere that does not get the item: a deny would change nothing there, so the tap gives it instead.
		-- A cell that already shows a change in flight takes no second tap.
		local col = absent_column(st, item, value)
		if not Write.pending_cell(st, item, col) then give(st, item, col) end
	elseif (act == "kit-w-give-use" or act == "kit-w-give-move") and sheet then
		local source, col = Write.item(st, sheet.item), nil
		for _, each in st.model.columns do if each.name == sheet.column then col = each; break end end
		if not (source and col) then return true end
		for _, row in Write.give_choices(st, source, col) do
			if row.act == act then give_run(st, source, col, row); break end
		end
	elseif (act == "kit-w-cell" or act == "kit-w-cell-quick") and item and Write.can_deny(item) then
		-- A cell or chip names its result and applies when nothing surprises.
		local quick = act == "kit-w-cell-quick"
		local col = st.model.columns[tonumber(value) or 0]
		if not col then return true end
		local cell = Model.cell(item, col)
		local lift = cell.tone == "deny" and cell.list ~= nil
		local waiting = write.request
		if quick and waiting and (waiting.op == "deny" or waiting.op == "lift" or waiting.op == "allow") and waiting.path == item.path
			and waiting.name == item.name and waiting.kind == item.kind and waiting.spheres and waiting.spheres[1] == col.name then
			-- A second click on the cell takes its draft back. The picks stay.
			st.write = { picked = write.picked, parked = write.parked }
			st.write_focus = nil
		elseif quick and not waiting and not cell.manual and (cell.tone == "open" or lift) then
			-- A denied cell opens in this sphere only: other spheres that deny the same list keep the deny.
			local draft = item_request(item, if lift then "allow" else "deny")
			draft.spheres = { col.name }
			if lift then draft.list = cell.list end
			plan(st, draft, { item = item.key, column = col.name }, quick)
		else
			-- Another draft waits, or the cell needs a choice: a click replaces nothing.
			cell_choices(st, item, col, cell)
		end
	elseif (act == "kit-w-deny" or act == "kit-w-lift") and sheet then
		local source = Write.item(st, sheet.item)
		if not source then return true end
		if sheet.limits then return true end
		local draft = item_request(source, if act == "kit-w-lift" then "lift" else "deny")
		draft.spheres = { sheet.column }
		if act == "kit-w-lift" then draft.list = sheet.list end
		plan(st, draft, nil, true)
	elseif act == "kit-w-cell-allow" and item and Write.can_deny(item) then
		-- The hold menu's Allow on a cell that a restricted list closes: it names its result, so it applies
		-- unless the plan finds a surprise; a refusal opens the cell's choices with the reason.
		local col = st.model.columns[tonumber(value) or 0]
		local cell = col and Model.cell(item, col)
		if not cell or write.request or cell.tone ~= "restricted" or not cell.list then return true end
		local draft = item_request(item, "allow")
		draft.spheres, draft.list = { col.name }, cell.list
		plan(st, draft, { item = item.key, column = col.name }, true)
	elseif act == "kit-w-allow" and sheet and sheet.list then
		-- Restricted or denied here: opens the item in this sphere only (an exact own list), with Undo.
		local source = Write.item(st, sheet.item)
		if not source then return true end
		local draft = item_request(source, "allow")
		draft.spheres, draft.list = { sheet.column }, sheet.list
		plan(st, draft, nil, true)
	elseif PROJECT_ACTS[act] and item then
		local draft = project_draft(st, item, act, value)
		if not draft then return true end
		-- The verb on a checked folder says when omp shows no change there; an entry the scan found needs no check.
		if act ~= "kit-w-project-lift" then st.project_verb, st.project_error = draft.inProjects[1], nil end
		plan(st, draft, nil, true)
	elseif act == "kit-w-edit-limits" and sheet and sheet.limits and st.model.policy_path then
		st.callbacks.open(st.model.policy_path)
	elseif act == "kit-w-other-list" and sheet then
		local source = Write.item(st, sheet.item)
		if not source then return true end
		local draft = item_request(source, "other-list")
		-- "add": without it, a list that holds the item loses the item.
		draft.list, draft.spheres, draft.action = value, { sheet.column }, "add"
		plan(st, draft, nil, true)
	elseif act == "kit-w-new-list" and sheet then
		sheet.kind = "new-list"
		add_field(sheet, "name", "")
		reopen(st, sheet)
	elseif act == "kit-w-restricted" and sheet then sheet.restricted = not sheet.restricted
	elseif act == "kit-w-sphere" and sheet then sheet.spheres[value] = not sheet.spheres[value] or nil
	elseif act == "kit-w-consent" and not Write.owner_result(st) then
		local target = if item and Write.can_move(item) then item.group.path else nil
		if write.consentTarget then
			if value ~= write.consentTarget then return true end
			target = write.consentTarget
		end
		if not target then return true end
		st.write.form = fields_sheet("consent")
		if Write.has_input(sheet) then write.pending = sheet end
		st.write.form.target = target
		if write.consentTarget then st.write.form.retry, st.write.form.targets = st.write.request, write.consentTargets end
	elseif act == "kit-w-review" and sheet then
		-- The send: a failed plan opens the form again, and closing it keeps it again. The form's verb
		-- is off while `form_problem` names what it needs.
		if Write.form_problem(st, sheet) then return true end
		keep(st, sheet, false)
		local b = sheet.buffers
		if sheet.kind == "bundle-projects" then
			plan_assignment(st, project_path(st, b.project.text), sheet.target, false)
		elseif sheet.kind == "setup-folder" or sheet.kind == "init-existing" then
			local folder = b.folder.text
			if folder:sub(1, 2) == "~/" then folder = st.model.home .. folder:sub(2) end
			local draft = { op = sheet.kind, destination = folder }
			if sheet.kind == "setup-folder" and st.callbacks.projects then
				-- The roster knows projects outside the spheres file. Send only the enclosing project.
				local dest, enclosing = Model.normal(folder), nil
				for _, project in st.callbacks.projects() do
					if Paths.under(dest, project) and (not enclosing or #project > #enclosing) then enclosing = project end
				end
				if enclosing then draft.projects = { enclosing } end
			end
			plan(st, draft, nil, sheet.kind == "setup-folder")
		elseif sheet.kind == "adopt-bundle" and sheet.target then
			plan(st, { op = sheet.kind, path = sheet.target, ownSphere = sheet.ownSphere, name = b.name.text }, nil, true)
		elseif sheet.kind == "new-bundle" then
			local draft = { op = "new-bundle" }
			if b.path.text ~= "" then draft.destination = b.path.text else draft.name = b.name.text end
			if draft.destination and draft.destination:sub(1, 2) == "~/" then draft.destination = st.model.home .. draft.destination:sub(2) end
			for sphere in sheet.spheres do
				draft.spheres = draft.spheres or {}
				table.insert(draft.spheres, sphere)
			end
			if draft.spheres then table.sort(draft.spheres) end
			plan(st, draft, nil, true)
		elseif sheet.kind == "new-list" then
			local source = Write.item(st, sheet.item)
			if not source then return true end
			local draft = item_request(source, "new-list")
			draft.list, draft.spheres, draft.restricted = b.name.text, { sheet.column }, sheet.restricted
			plan(st, draft, nil, true)
		end
	elseif act == "kit-w-grant" and sheet and value == sheet.target then
		request(st, "consent", { "prepare" }, nil, function(raw, why)
			-- A refusal (`request` keeps it in `write.error`) shows in the sheet beside Allow (C17).
			if why then return end
			if not raw or type(raw.operation) ~= "string" then st.write.error = NO_CONSENT; return end
			local others = {}
			for _, folder in sheet.targets or {} do if folder ~= sheet.target then table.insert(others, folder) end end
			consent_change(st, { action = "grant", operation = raw.operation, target = sheet.target, with = if #others > 0 then others else nil,
				retry = sheet.retry, direct = sheet.direct })
		end)
	elseif act == "kit-w-owner-retry" then
		local draft = Write.owner_draft(st)
		if draft and Write.owner_recheck(Write.owner_result(st)) then plan(st, draft, write.quick_cell) end
	elseif act == "kit-w-apply" and not Write.owner_result(st) and write.plan and type(write.plan.effect) == "string"
		and value == write.plan.id .. ":" .. write.plan.effect then
		if write.request and write.request.inProjects and write.request.destination and Write.read_only(st) then
			write.error = "Kit is read only"
			return true
		end
		local commit = write.request and field_commits[write.request]
		apply_plan(st, write.plan.id, write.plan.effect, if commit then function(done)
			if done and done.phase == "done" then Write.field_saved(st, commit) end
		end else nil)
	elseif act == "kit-w-review-stale" and write.request then plan(st, write.request)
	elseif act == "kit-w-undo" and Write.source_end_blocked(st) then write.error = SOURCE_END_BLOCKED
	elseif act == "kit-w-undo" and st.undo and value == (st.undo.receipt or st.undo.id) then
		if st.undo.receipt then
			consent_change(st, { action = "undo", receipt = st.undo.receipt })
		elseif source_op(st.undo.op) then Write.undo_source(st, st.undo.id)
		else change(st, "undo", st.undo.id) end
	elseif act == "kit-w-recover" and st.recover_id then
		request(st, "recover", { st.recover_id }, nil, function(raw, why)
			if raw and raw.missing then st.recovery, st.recover_id, st.recover_op = nil, nil, nil
			elseif why then
				-- The journal was read and its recovery refused, which can repeat: the page lets go, under the
				-- reason. Recent changes still offers what is unfinished.
				if raw and raw.phase then st.recovery, st.recover_id, st.recover_op = nil, nil, nil end
			elseif raw and raw.actions and #raw.actions > 0 then st.recovery = raw
			elseif raw and raw.phase == "done" and st.recover_op == "undo" and raw.id == st.recover_id and not raw.parent
				and type(raw.undo) ~= "string" then
				st.recover_id, st.recover_op = nil, nil
				Write.drop_waiting(st)
				st.write.error = "Undo did not start. Review the error before you try again."
			elseif raw and raw.phase == "done" then
				if type(raw.undo) == "string" and st.recover_op == "undo" then
					st.recover_id = raw.undo
					Write.act(st, "kit-w-recover")
				else st.recovery = { id = raw.id, actions = { "finish" } } end
			elseif raw and raw.phase == "undone" and st.recover_op == "undo" and raw.id == st.recover_id and not raw.parent then
				-- The Undo ran, and only its reply was lost. One from Recent changes leaves the last change's Undo.
				follow_rename(st, raw)
				if st.undo and st.undo.id == raw.id then st.undo = nil end
				st.recover_id, st.recover_op = nil, nil
			elseif raw and raw.phase then
				st.recover_id, st.recover_op = nil, nil
				Write.drop_waiting(st)
				st.write.error = "There is no unfinished change to recover"
			end
			persist(st)
			-- A scan that answered meanwhile did not count, and what waits runs only after one.
			if not st.recover_id then st.write_scan() end
		end)
	elseif act == "kit-w-recover-choice" and st.recovery then change(st, "recover", st.recovery.id, if value == "finish Undo" then "finish" else value)
	elseif act == "kit-w-copy-edit" and st.write.manual then
		-- A restore of a hand-owned file copies its whole text; a list edit copies its edits.
		local manual = st.write.manual
		st.callbacks.copy(if type(manual.text) == "string" then manual.text else st.api.json.encode(manual))
	elseif act == "kit-w-open-edit" and st.write.manual and type(st.write.manual.target) == "string" then
		st.callbacks.open(st.write.manual.target)
	end
	persist(st)
	return true
end

-- Secrets (slice 8, dev/kit/secrets-contract.md). The status, the open
-- form and its typed value live in `st.secrets`, which Kit.save never
-- keeps; a value goes to the CLI on stdin only and never into a draft.
Write.SECRET_STATES = { set = "Secret · set", keychain = "Secret · Keychain", ["not-readable"] = "Secret not readable on this host" }
Write.SECRET_REASONS = {
	["no-key"] = "This host has no Kit key. Set up secrets on this host.",
	["no-sops"] = "This host needs sops 3.12 or later. Install or update sops.",
	["no-store"] = "The Kit folder has no secrets file.",
	["missing-name"] = "The secrets file has no entry with this name.",
	["not-recipient"] = "This host's key cannot read the secrets file. On a host that has a key, select Add a host.",
	["not-mac"] = "Keychain entries are only on a Mac.",
	["no-entry"] = "The Keychain entry does not exist.",
}
local SECRET_RANK = { set = 1, keychain = 1, ["not-readable"] = 2 }
local SECRET_FIELDS = { store = { "name", "key", "value" }, keychain = { "service", "account" }, ["add-host"] = { "recipient" } }
Write.SECRET_FIELDS = SECRET_FIELDS

local function secrets(st)
	st.secrets = st.secrets or {}
	return st.secrets
end

function Write.secret_draft(st)
	local plan = st.write.plan
	return plan and type(plan.op) == "string" and plan.op:match("^secret%-") and not st.recover_id and plan or nil
end

function Write.secret_item(st, item)
	local by_item = st.secrets and st.secrets.by_item
	return by_item and item.kind == "mcp" and by_item[item.path .. "\0" .. item.name] or nil
end

function Write.secret_key(st)
	local status = st.secrets and st.secrets.status
	return status and status.key
end

-- Why this host cannot write a secret (an old tool, a classic age key), or why the status itself was refused.
function Write.secret_problem(st)
	local sec = st.secrets
	return sec and (sec.error or sec.status and sec.status.problem)
end

-- Whether a finding is the field that `field` names; a `field` without a server names none, so any matches.
local function same_field(finding, field)
	return not (field and field.server) or finding.server == field.server and finding["in"] == field["in"] and finding.key == field.key
end

-- Detector findings of the status: by file, line and field, or all of an MCP server.
function Write.secret_finding(st, path, line, field)
	local status = st.secrets and st.secrets.status
	for _, finding in (status and status.findings) or {} do
		if finding.path == path and finding.line == line and same_field(finding, field) then return finding end
	end
	return nil
end

-- The value of an action on one finding. Fields of compact JSON share a line, so it names the field too;
-- `%`, `:` and `/` in a name are encoded.
function Write.secret_value(finding)
	local value = finding.path .. ":" .. tostring(finding.line)
	if not (finding.server and finding["in"] and finding.key) then return value end
	local function part(name) return (name:gsub("[%%:/]", function(c) return string.format("%%%02X", string.byte(c)) end)) end
	return value .. ":" .. finding["in"] .. ":" .. part(finding.server) .. ":" .. part(finding.key)
end

function Write.secret_findings(st, item)
	local status, out = st.secrets and st.secrets.status, {}
	if item.kind ~= "mcp" then return out end
	for _, finding in (status and status.findings) or {} do
		if finding.path == item.path and finding.server == item.name then table.insert(out, finding) end
	end
	return out
end

local function needs_status(data)
	for _, item in data.items do if item.kind == "mcp" then return true end end
	for _, notice in data.notices do if notice.kind == "rule-secret" then return true end end
	return false
end
Write.needs_status = needs_status

function Write.secret_status(st, data)
	-- From a scan: once a visit (Kit.leave drops it), and again after a secret change.
	if data and (st.secrets and not st.secrets.stale or not needs_status(data)) then return end
	local sec = secrets(st)
	if sec.loading then return end
	sec.loading, sec.stale = true, nil
	st.write_cli("secret", { "status" }, {}, function(raw, why)
		sec.loading = nil
		if st.secrets ~= sec then return end
		if raw and not why and type(raw.items) == "table" then
			sec.status = { key = raw.key, store = raw.store, tools = raw.tools, problem = raw.problem,
				findings = if type(raw.findings) == "table" then raw.findings else {} }
			sec.by_item, sec.error = {}, nil
			for _, entry in raw.items do
				if type(entry.path) == "string" and type(entry.server) == "string" and Write.SECRET_STATES[entry.state] then
					local key = entry.path .. "\0" .. entry.server
					local old = sec.by_item[key]
					if not old or SECRET_RANK[entry.state] > SECRET_RANK[old.state] then sec.by_item[key] = entry end
				end
			end
		else sec.error = why end
		if st.active then st.callbacks.render() end
	end)
end

local function finding_ref(finding)
	if not (finding and finding.server and finding["in"] and finding.key) then return nil end
	return { path = finding.path, server = finding.server, ["in"] = finding["in"], key = finding.key }
end

-- The status finding, or the plaintext-secret refusal of the open draft:
-- that one names the server field when the value is already in the file.
function Write.secret_target(st, path, line, field)
	local finding = Write.secret_finding(st, path, line, field)
	if finding and finding.server then return finding end
	local plaintext = st.write.plaintext
	if plaintext and plaintext.path == path and plaintext.line == line and plaintext.server and same_field(plaintext, field) then return plaintext end
	return finding
end

local function finding_value(st, value)
	local path, line, group, server, key = (value or ""):match("^(/.*):(%d+):(%a+):([^:/]*):([^:/]*)$")
	if not path then
		path, line = (value or ""):match("^(/.*):(%d+)$")
		return path and Write.secret_target(st, path, tonumber(line))
	end
	local function name(part) return (part:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)) end
	return Write.secret_target(st, path, tonumber(line), { server = name(server), ["in"] = group, key = name(key) })
end

local function open_form(st, kind, extra)
	local form = { kind = kind, buffers = {} }
	for _, name in SECRET_FIELDS[kind] do form.buffers[name] = buffer("") end
	for k, v in extra or {} do form[k] = v end
	secrets(st).form, st.proactive_panel, st.write.error = form, nil, nil
	st.callbacks.focus("main.app")
end

-- A secret verb returns a normal Kit draft; Apply, Undo and recovery are the
-- existing commands. The draft holds no value: only names, file and line.
local function secret_draft(st, verb, input)
	request(st, "secret", { verb }, input, function(raw, why)
		if why or not raw or type(raw.draft) ~= "table" then return end
		local sec = secrets(st)
		sec.form = nil
		st.write = { request = { op = raw.draft.op, secret = true }, plan = raw.draft, picked = st.write.picked, parked = st.write.parked }
	end)
end

-- Move one current MCP field to secrets (the Git sheet passes a finding it
-- matched on file, line, server, group and key).
function Write.secret_move(st, finding)
	local ref = finding_ref(finding)
	if not ref then return false end
	st.proactive_panel = nil
	secret_draft(st, "move", { item = ref })
	return true
end

function Write.secret_act(st, act, value, row_item)
	local sec = secrets(st)
	local form = sec.form
	if act == "kit-w-secret-close" then
		sec.form, st.write.error = nil, nil
		st.callbacks.focus("main.app")
	elseif act == "kit-w-secret-review" then
		local finding = finding_value(st, value)
		if finding then
			st.proactive_panel = { kind = "rule-secret", path = finding.path, line = finding.line, category = finding.category,
				server = finding.server, ["in"] = finding["in"], key = finding.key }
		end
	elseif act == "kit-w-secret-move" then
		local ref = finding_ref(finding_value(st, value))
		if ref then
			st.proactive_panel = nil
			secret_draft(st, "move", { item = ref })
		end
	elseif act == "kit-w-secret-keychain" then
		local finding = finding_value(st, value)
		local ref = finding_ref(finding)
		if ref then open_form(st, "keychain", { item = ref, line = finding.line }) end
	elseif act == "kit-w-secret-store" then
		local item = row_item or Write.item(st, st.selected)
		if item and item.kind == "mcp" and Write.can_item(item) then
			open_form(st, "store", { item = { path = item.path, server = item.name, ["in"] = "env" } })
		end
	elseif act == "kit-w-secret-host" then open_form(st, "add-host")
	elseif act == "kit-w-secret-open" then
		local plaintext = st.write.plaintext
		if plaintext and value == plaintext.path and value:sub(1, 1) == "/" then st.callbacks.open(value) end
	elseif act == "kit-w-secret-setup" then
		request(st, "secret", { "init-key" }, {}, function(raw, why)
			if why or not raw or type(raw.key) ~= "table" then return end
			sec.status = sec.status or { findings = {} }
			sec.status.key = raw.key
			Write.secret_status(st)
		end)
	elseif act == "kit-w-secret-ok" and form then
		local text = {}
		for name, buf in form.buffers do text[name] = buf.text end
		if form.kind == "store" then
			if text.name == "" or text.key == "" or text.value == "" then return true end
			local item = table.clone(form.item)
			item.key = text.key
			-- The request goes on stdin (Kit.command); `store` refuses a request file with a value.
			secret_draft(st, "store", { name = text.name, value = text.value, item = item })
		elseif form.kind == "keychain" then
			if text.service == "" or text.account == "" then return true end
			secret_draft(st, "keychain", { item = form.item, service = text.service, account = text.account })
		elseif form.kind == "add-host" and text.recipient ~= "" then
			secret_draft(st, "add-recipient", { recipient = text.recipient })
		end
	end
	return true
end

-- The value field shows one dot for each character. Tern's native edits
-- address that shown text, so its offsets are character offsets here; a
-- pasted dot is the mask, never part of a value.
local function masked_edit(buf, ev)
	local n = utf8.len(buf.text) or #buf.text
	if type(ev.from) ~= "number" or type(ev.to) ~= "number" or (type(ev.len) == "number" and ev.len ~= n) then return end
	local text = (if type(ev.text) == "string" then ev.text else ""):gsub("[\r\n]", "")
	if text:find("•", 1, true) then return end
	local from, to = math.clamp(ev.from, 0, n), math.clamp(ev.to, 0, n)
	if to < from then from, to = to, from end
	local function at(i) return utf8.offset(buf.text, i + 1) or #buf.text + 1 end
	buf.text = buf.text:sub(1, at(from) - 1) .. text .. buf.text:sub(at(to))
	buf.cursor, buf.anchor = from + (utf8.len(text) or #text), nil
end

function Write.secret_event(st, ev)
	local form = st.secrets and st.secrets.form
	if not form or type(ev.id) ~= "string" then return false end
	local name = ev.id:match("%.kit%-secret%.field%-(.-)%.editor$")
	local buf = name and form.buffers[name]
	if not buf then return false end
	-- Tern places a caret, selects and edits natively only in the field it
	-- has focused: answer the tap's focus event with the focus op.
	if ev.ev == "focus" then form.focus = name; st.callbacks.focus(ev.id)
	elseif ev.ev == "edit" then
		if name == "value" then masked_edit(buf, ev) else Edit.native(buf, ev, true) end
		st.write.error = nil
	end
	return true
end

function Write.event(st, ev)
	if Write.secret_event(st, ev) then return true end
	local fields = st.fields
	local in_place = fields and type(ev.id) == "string" and ev.id:match("%.kit%-fields%.field%-(.-)%.editor$")
	if in_place then
		local buf = fields.buffers[in_place]
		if not buf or fields.loading then return true end
		if ev.ev == "focus" then
			if fields.focus ~= in_place then Write.leave_field(st, in_place) end
			caret_to(st, in_place, ev.id)
		elseif ev.ev == "edit" and Edit.native(buf, ev, not Write.multiline(fields, in_place)) == "changed" then
			fields.errors[in_place], fields.test = nil, nil
			if in_place:match("^regex%-") then validate_regex(st, fields) end
			note_draft(st, fields, in_place)
			-- A field that grew by a line stays above the keyboard.
			st.callbacks.reveal(ev.id, "nearest")
		end
		return true
	end
	-- Add a regex and Add field's picks keep the keyboard up on a phone: each
	-- button is a field (`U.keep_tap`).
	if fields and ev.ev == "focus" and type(ev.id) == "string" then
		if ev.id:match("%.keep%-kit%-w%-add%-regex%.editor$") then return field_act(st, "kit-w-add-regex") end
		local added = ev.id:match("%.keep%-kit%-w%-add%-field=([%w%-]+)%.editor$")
		if added then return field_act(st, "kit-w-add-field", added) end
	end
	local sheet = st.write.form
	if not sheet or not ev.id then return false end
	local name = ev.id:match("%.kit%-write%.field%-(.-)%.editor$")
	local buf = name and sheet.buffers[name]
	if not buf then return false end
	if ev.ev == "focus" then st.write_focus, sheet.choice = name, nil; st.callbacks.focus(ev.id); return true end
	if ev.ev ~= "edit" then return false end
	if Edit.native(buf, ev, true) == "changed" then
		sheet.test, st.write.error = nil, nil
		if name:match("^regex%-") then validate_regex(st, sheet) end
		persist(st)
	end
	return true
end

function Write.key(st, key, item)
	local plain = not key.alt and not key.meta and not key.ctrl
	local secret_form = st.secrets and st.secrets.form
	if secret_form then
		if plain and key.name == "escape" then return Write.secret_act(st, "kit-w-secret-close") end
		if plain and key.name == "enter" then return Write.secret_act(st, "kit-w-secret-ok") end
		local buf = secret_form.focus and secret_form.buffers[secret_form.focus]
		if buf and #(key.text or "") <= 2048 and Edit.key(buf, key) == "changed" then st.write.error = nil end
		return plain
	end
	if st.fields and st.fields.focus and not st.write.form then
		local handled = field_key(st, key)
		if handled ~= false then return handled end
	end
	if plain and key.name == "escape" then
		if st.write.form then return Write.act(st, "kit-w-close") end
		if st.write.request or st.write.picked then return Write.act(st, "kit-w-clear") end
	end
	if st.write.form then
		local buf = st.write_focus and st.write.form.buffers[st.write_focus]
		-- ⏎ in a form's field runs its verb, once `form_problem` names nothing.
		if buf and plain and key.name == "enter" then return Write.act(st, "kit-w-review") end
		if buf and key.name ~= "enter" and #(key.text or "") <= 2048 then
			if Edit.key(buf, key) == "changed" then
				st.write.form.test, st.write.error = nil, nil
				persist(st)
			end
		end
		-- Outside a field, the arrows walk the choices and Return takes one; a digit takes the
		-- row with that cap (`Write.digit_rows`).
		if not buf and plain then
			local form = st.write.form
			local rows = Write.choices(st, form)
			local name = key.name or key.text
			local digit = not key.shift and string.match(name, "^[1-9]$")
			if digit then
				local row = Write.digit_rows(rows)[tonumber(digit)]
				if row and not st.held then
					local act, value = row.act:match("^([^=]+)=(.*)$")
					return Write.act(st, act or row.act, value)
				end
				return true
			end
			local step = if name == "down" or name == "j" then 1 elseif name == "up" or name == "k" then -1 else nil
			-- The cursor is the choice itself (`form.choice`, its act), not its
			-- place: a scan can add a bundle above it between two keys.
			local at = 0
			for i, row in rows do if row.act and row.act == form.choice then at = i; break end end
			if step and #rows > 0 then
				local i = if at > 0 then at elseif step == 1 then 0 else #rows + 1
				for _ = 1, #rows do
					i = (i + step - 1) % #rows + 1
					if rows[i].act then
						form.choice = rows[i].act
						st.callbacks.reveal("layer.scrim.kit-write.body.kit-write." .. rows[i].key, "nearest")
						break
					end
				end
				persist(st)
			elseif name == "enter" then
				if at == 0 then form.choice = nil; return plain end
				local act, value = form.choice:match("^([^=]+)=(.*)$")
				return Write.act(st, act or form.choice, value)
			end
		end
		return plain
	end
	-- A set-aside is this host's own record, also where another host manages the Kit.
	if plain and st.local_undo and key.name == "u" then return Write.local_undo(st) end
	if not plain or st.model.managed_on then return false end
	if key.name == "space" and item and Write.can_move(item) then return Write.act(st, "kit-w-pick", nil, item) end
	if st.undo and key.name == "u" then return Write.act(st, "kit-w-undo", st.undo.receipt or st.undo.id) end
	-- The bar of the picks names what these keys act on.
	local picked = st.write.picked
	local delete = key.name == "backspace" or key.name == "delete"
	-- With no pick that can move, the bar's Move and Delete are off, and so are the keys.
	if not picked and (delete or key.name == "m") and Write.selection_first(st) then return true end
	if picked and key.name == "m" then return Write.act(st, "kit-w-picks-move") end
	if item and key.name == "m" then return Write.act(st, "kit-w-move", nil, item) end
	if delete then
		if picked then return Write.act(st, "kit-w-picks-delete", Write.pick_token(st, Write.picks(st))) end
		if item then return Write.act(st, "kit-w-delete", nil, item) end
	end
	return false
end

return Write
