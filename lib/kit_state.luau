--!nonstrict
local Model = require("./kit_model")
local Edit = require("./textedit")
local Kv = require("./kv")
local Cli = require("./kit_cli")
local Write = require("./kit_write")
local Sources = require("./kit_sources")
local Git = require("./kit_git")
local StartBudget = require("./start_budget")
local Walk = require("./kit_walk")
local Kit = {}
local states = setmetatable({}, { __mode = "k" })
local write_records
local SEEN = "kit_reviewed_v1"
local LEFT = "kit_faults_left_v1"
local TOUR_SEEN = "kit_tour_seen_v1"
local MAX_OUTPUT = 4 * 1024 * 1024
-- The last full scan's reply, in the plugin's data folder: a page that opens
-- with no rows shows it while it checks again. Raise CACHE_V when a reply
-- changes in a way that this page could not read from an older one.
local CACHE_FILE, CACHE_V = "/kit-last-scan.json", 1
local WATCH_MS = 10000
-- A page that opens again keeps its last omp check this long when the light
-- scan finds no change; past it, the page checks with omp again. The light
-- scan reads what Kit itself scans, not every source omp finds on its own
-- (a project's own folders, a Git remote), so the time stays short.
local FRESH_MS = 2 * 60 * 1000
-- What decides which Kit a scan reads: the cache holds the reply of one of them.
local CACHE_ENV = { "OMP_PROFILE", "PI_PROFILE", "PI_CODING_AGENT_DIR", "PI_CONFIG_DIR",
	"XDG_CONFIG_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME", "SIMUL_SPHERES" }
-- A probe is a light scan that turns into a full one when it finds a change.
local RANK = { light = 1, probe = 2, full = 3 }
local FIND = "main.app.row.kit-find.field.editor"
Kit.ROW_STEP = 300
-- The table's rows (kit_view `grid`), the top of the list, and a sphere
-- heading's reveal target (kit_view `headings`), past the fixed names.
local ROWS = "main.app.body.kit.matrix.grid.rows"
local TOP = ROWS .. ".top"
local REACH = ROWS .. ".headings.cells.c%d.reach"
-- A group folds only when it is long: past FOLD_OVER skills (or rows, for a
-- group without a bundle) it shows FOLD_SHOW and folds the rest.
local FOLD_OVER, FOLD_SHOW = 20, 12

local function cli(st, args, timeout, done, stdin)
	local api = st.api
	local ok = pcall(api.process.run, Cli.argv(api, args), { timeout_ms = timeout, env = Cli.env(api), stdin = stdin }, done)
	if not ok then done({ status = 1, stderr = "Kit cannot start Bun on this host" }) end
end

local scan, watch

local function result(st, res)
	if res.status ~= 0 then
		return nil, if res.timed_out then "The check took too long" else string.sub((res.stderr or ""):match("[^\r\n]+") or "The check did not complete", 1, 240)
	end
	if #res.stdout > MAX_OUTPUT then return nil, "Kit received too much data" end
	local ok, raw = pcall(st.api.json.decode, res.stdout)
	if not ok or type(raw) ~= "table" or raw.version ~= 1 then return nil, "Update the Simul CLI on this host" end
	return raw
end

function Kit.command(api, cmd, args, input, done)
	local argv = if cmd == "source" or cmd == "secret" then { cmd, args[1], "-", "--json" } elseif cmd == "git" then args else { cmd, "--json", "--view" }
	if cmd ~= "source" and cmd ~= "secret" and cmd ~= "git" then for _, arg in args do table.insert(argv, arg) end end
	local timeout = if cmd == "regex" then 2000
		elseif cmd == "plan" or cmd == "apply" or cmd == "source" or cmd == "secret" or cmd == "git" then 60000 else 30000
	local st = { api = api }
	cli(st, argv, timeout, function(res)
		local ok, raw = pcall(api.json.decode, if #(res.stdout or "") <= MAX_OUTPUT then res.stdout or "" else "")
		if ok and type(raw) == "table" and raw.version == 1 then done(raw, raw.refused)
		else local _, why = result(st, res); done(nil, why or "Update the Simul CLI on this host") end
	end, if input then api.json.encode(input) else nil)
end

function Kit.waiting_updates(api, cwd, done)
	cli({ api = api }, { "waiting-updates", "--project", cwd, "--json" }, 12000, function(res)
		-- This command returns a count and notices, not the versioned Kit write reply.
		if res.status ~= 0 or #res.stdout > MAX_OUTPUT then done(nil); return end
		local ok, raw = pcall(api.json.decode, res.stdout)
		done(if ok and type(raw) == "table" and type(raw.notices) == "table" and raw.count == #raw.notices then raw.notices else nil)
	end)
end

local function mark(st)
	st.dirty = true
end

function Kit.get(ui) return states[ui] end

function Kit.init(ui, api, saved, callbacks)
	if states[ui] then return states[ui] end
	saved = if type(saved) == "table" then saved else {}
	local st = { api = api, callbacks = callbacks, query = { text = "", cursor = 0 }, project = { text = "", cursor = 0 },
		folds = {}, column = 1, column_name = saved.sphere, only = saved.only == true, by_kind = saved.by_kind == true,
		phone_bundles = saved.phone_bundles == true or nil,
		hide_shelf = saved.hide_shelf == true, restoring = saved.item, cursor_key = saved.cursor, selected = nil, limit = Kit.ROW_STEP,
		-- The review shows one list: "new" (learned skills to file) or "fault".
		-- A record from before the split holds `true`; `progress` resolves it.
		review = if saved.review == "new" or saved.review == "fault" or saved.review == true then saved.review else nil,
		-- `visit` changes with each open and each write; `writes` and `opens`
		-- count them apart, so a scan knows which one came since it started.
		seen = {}, left = {}, stamp = 0, visit = 0, writes = 0, opens = 0, dirty = true, review_count = 0,
		-- Typed text of sheets closed without a send, by sheet kind and target
		-- (kit_sources, kit_write). Memory only: Kit.save leaves it out, so a
		-- reload drops these drafts.
		drafts = {},
		-- Text typed in an item's fields that did not save, with the value each field held then
		-- (kit_write `note_draft`). Kit.save keeps it, so a reload brings it back in the field.
		field_drafts = if type(saved.field_drafts) == "table" then saved.field_drafts else {},
		-- A project folder that the reader typed or picked for an item and that is not its default, by item key.
		project_drafts = if type(saved.project_drafts) == "table" then saved.project_drafts else {} }
	if type(saved.query) == "string" then Edit.set(st.query, string.sub(saved.query, 1, 240)) end
	st.undo, st.recover_id, st.recover_op = saved.undo, saved.recover_id, saved.recover_op
	st.consent_pending = saved.consent_pending
	-- Changes to close in the background (`Write.close_late`), and a set-aside's Undo.
	st.closing = if type(saved.closing) == "table" then saved.closing else nil
	st.close_tried = {}
	st.local_undo = saved.local_undo
	st.restore_record = function(record)
		local fault, changes = record.fault, record.records
		if not changes then
			-- An Undo that a version before 0.470.2 saved: one record inside the other.
			changes = {}
			while record do
				table.insert(changes, { key = record.key, stamp = record.previous })
				table.insert(changes, { key = record.back, stamp = record.back_stamp })
				record = record.before
			end
		end
		write_records(st, fault, changes)
	end
	-- Installing Spheres for Kit reloads every plugin: the asked form survives it.
	local queued = saved.queued
	if queued == "kit-w-setup-folder" or queued == "kit-w-init-existing"
		or type(queued) == "table" and type(queued.project) == "string" and (queued.act == "kit-w-project-attach"
			or queued.act == "kit-w-project-detach" and type(queued.bundle) == "string") then
		st.queued = queued
	end
	st.write = if saved.source_recovery and st.recover_id then { source_only = true }
		elseif type(saved.write) == "table" then saved.write else {}
	-- An earlier version's journal review has no sheet now.
	st.write.openUndo = nil
	if st.write.form and st.write.form.kind == "journal" then st.write.form = nil end
	-- A reload while Kit drafted Also use for a Move to Kit keeps the paths draft it had.
	local paths = st.write.paths_plan
	if paths and not st.write.plan then st.write.plan, st.write.request, st.write.paths_plan = paths.plan, paths.request, nil end
	if st.write.plan then st.write.stale = true end
	-- A plan that was running at the reload never answered: it wrote nothing (an apply keeps
	-- `recover_id`), and it would hold an empty "Planning the change" sheet. It goes; its form comes
	-- back, and an edit's typed text stays in its field (`field_drafts`). A consent retry plans again.
	local w = st.write
	if w.request and not (w.plan or w.error or w.form or w.consent_retry or st.consent_pending or st.recover_id) then
		w.form, w.pending, w.request, w.quick_cell, w.name_form = w.pending, nil, nil, nil, nil
	end
	-- The check that a timer change asked for during a write starts once no write runs. A full
	-- scan that the write's end started already covers it.
	st.release_check = function()
		if not st.held_check or not st.active or st.write_busy then return end
		st.held_check = nil
		if st.pending ~= "full" then scan(st) end
	end
	st.write_cli = function(cmd, args, input, done)
		Kit.command(api, cmd, args, input, function(...)
			done(...)
			st.release_check()
		end)
	end
	-- `kit_write` opens an item for a verb (a queued Make conditional) by the same path as a press.
	st.open_item = function(item) Kit.open_item(st, item) end
	Sources.init(st, saved.source_draft)
	Git.init(st)
	states[ui] = st
	return st
end

function Kit.save(st)
	if not st then return nil end
	local col = st.model and st.model.columns[st.column]
	return { sphere = col and col.name or st.column_name, only = st.only, by_kind = st.by_kind, phone_bundles = st.phone_bundles,
		hide_shelf = st.hide_shelf, item = st.selected or st.restoring, cursor = st.cursor_key, review = st.review, query = st.query.text,
		undo = st.undo, local_undo = st.local_undo, closing = st.closing, recover_id = st.recover_id, recover_op = st.recover_op, consent_pending = st.consent_pending, queued = st.queued,
		field_drafts = if next(st.field_drafts) then st.field_drafts else nil,
		project_drafts = if next(st.project_drafts) then st.project_drafts else nil,
		write = if not st.write.source_only then st.write else nil,
		source_recovery = if st.write.source_only and st.recover_id then true else nil, source_draft = st.sources.lease }
end

local function merge_scan(st, data, light)
	local old = st.model
	local measured = {}
	if light then
		for _, col in old.columns do
			if col.checked and (not col.estimated or col.remoteDependent) then measured[col.name] = col end
		end
	end
	local function keep_owner(item, previous)
		if not previous or not previous.owner then return end
		local source = previous.owner.source
		if previous.owner.kind == "chezmoi" then
			if item.resolvedPath ~= previous.resolvedPath and item.owner and item.owner.kind == "stow" then return end
			item.owner_consented = item.owner and item.owner.kind == "consented"
			item.owner = previous.owner
			if item.resolvedPath ~= previous.resolvedPath then item.owner_stale = true; return end
		elseif not light or not source or not item.owner or item.owner.source ~= source or item.owner.kind ~= previous.owner.kind then
			return
		end
		local stamp = source and st.owner_sources and st.owner_sources[source]
		item.owner_stale = not light or previous.owner_stale or (stamp and data.ownerSources and stamp ~= data.ownerSources[source])
	end
	local index, keep = {}, {}
	for i, item in data.items do
		local key = Model.key(item)
		local previous = old.items[old.by_key[key]]
		if light then
			index[key] = i
			if previous and item.mtime == previous.mtime and item.bytes == previous.bytes and item.resolvedPath == previous.resolvedPath then
				keep[key] = true
			end
		end
		keep_owner(item, previous)
	end
	local bundles = {}
	for _, bundle in old.bundles do bundles[bundle.path] = bundle end
	for _, bundle in data.bundles do
		keep_owner(bundle, bundles[bundle.path])
	end
	if not next(measured) then return end
	for _, item in old.items do
		if #data.items >= 3000 then break end
		if item.discovered and not index[item.key] then
			local copy = table.clone(item)
			-- Its deny indexes point into the old reply's `projectEntries`; the next full scan names them again.
			copy.projectDeny, copy.projectLift, copy.projectDenyMore = nil, nil, nil
			keep_owner(copy, item)
			table.insert(data.items, copy)
			index[item.key], keep[item.key] = #data.items, true
		end
	end
	-- Each unchanged item: its index in the old reply and in this one.
	local kept_at = {}
	for id, item in old.items do
		if keep[item.key] then kept_at[tostring(id)] = tostring(index[item.key]) end
	end
	for _, col in data.columns do
		local previous = measured[col.name]
		if not previous or previous.project ~= col.project then continue end
		col.checked, col.estimated, col.stale = not previous.estimated, previous.estimated, true
		col.remoteDependent = col.remoteDependent or previous.remoteDependent
		col.bundles, col.cells = previous.bundles, {}
		col.reason = "What loads changed since the last check"
		-- Decision 29: only the changed items read Unknown until the check ends. An
		-- unchanged item keeps its cell, and one the sphere did not get (no cell)
		-- keeps that too (`known`, kit_model `Model.cell`), through further light scans.
		col.known = {}
		for id, at in kept_at do
			if previous.stale and not previous.known[id] then continue end
			col.known[at] = true
			local raw_cell = previous.raw_cells[id]
			if raw_cell then col.cells[at] = raw_cell end
		end
	end
end

-- A form asked for from a project or Settings: it
-- opens once a scan has loaded the model, before the tour, which waits. Rows
-- from disk or estimates are not that scan.
local function run_queued(st)
	local asked = st.queued
	if not asked or not st.model or st.provisional or not st.active then return end
	-- A write or a grant that still runs would refuse the form; its scan reply opens it.
	if st.write_busy or st.recover_id or st.recovery or st.consent_pending then return end
	-- A project request waits for any draft and the full scan after a write.
	-- Otherwise the picker can offer a bundle that Apply just added.
	if type(asked) == "table" and (not st.full_at or st.write.request or st.write.plan or Write.hold_sheet(st)) then return end
	-- A tour that began before the scan comes back after the form.
	if st.tour then st.tour_pending = true end
	st.queued, st.tour, st.tip, st.display = nil, nil, nil, nil
	-- The asked form replaces an open one; a form with typed text keeps it as its draft.
	if st.write.form then Kit.act(st, "kit-w-close") end
	if type(asked) == "table" then Kit.act(st, asked.act, asked) else Kit.act(st, asked) end
end

function Kit.queue(st, act, project, bundle)
	if not st then return end
	st.queued = if project then { act = act, project = project, bundle = bundle } else act
	run_queued(st)
	if st.queued and st.callbacks.save then st.callbacks.save() end
	st.callbacks.render()
end

-- The item that `key` names after a change moved it (Move to…, Move to Kit):
-- the one of its kind and name that the rows `prior` did not have. None when two moved, or two came:
-- which is which is a guess.
local function moved_from(st, key, prior)
	if not prior or prior[key] == nil or st.model.by_key[key] ~= nil then return nil end
	local parts = string.split(key, "\0")
	local kind, name = parts[1], parts[#parts]
	for other in prior do
		if other ~= key and st.model.by_key[other] == nil then
			local each = string.split(other, "\0")
			if each[1] == kind and each[#each] == name then return nil end
		end
	end
	local found
	for _, item in st.model.by_name[kind .. "\0" .. name] or {} do
		if prior[item.key] == nil then
			if found then return nil end
			found = item.key
		end
	end
	return found
end

-- Since the rows before this reply; else since the last full scan, because a light scan can show the new row
-- beside the old one before the full scan drops the old.
local function moved_to(st, key)
	return moved_from(st, key, st.prior_keys) or moved_from(st, key, st.full_keys)
end

-- An item renamed in its file keeps its path: the one item of its kind there. An MCP server does not, since
-- its name is its key in a file that holds several.
local function renamed_in_place(st, key)
	if st.model.by_key[key] then return nil end
	local parts = string.split(key, "\0")
	local kind, path = parts[1], parts[2]
	if kind == "mcp" then return nil end
	local found
	for _, item in st.model.items do
		if item.kind == kind and item.path == path then
			if found then return nil end
			found = item.key
		end
	end
	-- An item that was listed beside this key is another item, not its new name.
	if found and st.prior_keys and st.prior_keys[found] and (not st.full_keys or st.full_keys[found]) then return nil end
	return found
end

-- The item is gone or has no editor, or its file did not offer the field (`draft.hidden`).
-- A scan never drops this text: it comes back, or goes when the reader discards it.
function Kit.kept_text(st)
	local out = {}
	if not st.model or st.provisional or st.write_busy or st.recover_id then return out end
	for key, drafts in st.field_drafts do
		local item = Write.item(st, key)
		local editable, fields = item and Write.can_edit(item), {}
		for field, draft in drafts do
			if not editable or draft.hidden then
				table.insert(fields, { field = field, text = draft.text or draft.texts and table.concat(draft.texts, " | ") })
			end
		end
		if #fields == 0 then continue end
		table.sort(fields, function(a, b) return a.field < b.field end)
		local parts = string.split(key, "\0")
		table.insert(out, { key = key, name = parts[#parts], fields = fields })
	end
	table.sort(out, function(a, b) return a.key < b.key end)
	return out
end

function Kit.read_marks(st)
	local keys = require("./move_keys")
	local macos = st.api.runtime and st.api.runtime.os == "macos"
	local ok, records = pcall(st.api.kv.get, SEEN)
	if ok then st.seen = if type(records) == "table" then keys.kit_view(records, false, macos) else {} end
	ok, records = pcall(st.api.kv.get, LEFT)
	if ok then st.left = if type(records) == "table" then keys.kit_view(records, true, macos) else {} end
end

-- `mode`: "full" or "light" for a scan; "cache" for the last full reply from
-- disk and "paint" for a light reply before the first full one. Those two only
-- show rows: they start no other check and change no state of their own.
local settle, settle_budget, project_check
local function receive(st, data, mode)
	local light, shown = mode == "light", mode == "cache" or mode == "paint"
	-- A hidden page starts no reads of its own: the next open does.
	local quiet = shown or not st.active
	-- A folder move can rekey marks while this page stays open in another window.
	if st.model and not quiet then Kit.read_marks(st) end
	-- The rows before this reply and those of the last full scan, so the cursor and typed text can follow an item
	-- that a change moved (`moved_to`).
	st.prior_keys = st.model and st.model.by_key
	if not st.light_rows then st.full_keys = st.prior_keys end
	st.light_rows = light or nil
	local owner_before = st.model and (st.model.managed_on or false)
	st.model = Model.load(data)
	-- The Kit changed hands (Manage here, or another host took it): a change asked for under the
	-- old owner does not run under the new one. Queued cells, a pending mark and a draft or refusal
	-- go; typed text stays parked. The source verbs follow the owner (kit_sources `managed`).
	if owner_before ~= nil and owner_before ~= (st.model.managed_on or false) then
		st.optimistic = nil
		Write.drop_waiting(st)
		local write = st.write
		if not st.recover_id and not st.recovery and not st.consent_pending and (write.request or write.plan or write.error or write.form) then
			st.write = { parked = write.parked or (if Write.has_input(write.form) then write.form else nil) }
			if st.callbacks.save then st.callbacks.save() end
		end
		if not quiet then Sources.refresh_after(st) end
	end
	Write.sort_picks(st)
	-- The scan after a change shows its result: the pending mark on its cell goes.
	if mode == "full" and st.optimistic and st.optimistic.done then st.optimistic = nil end
	if not shown and st.undo and data.closedAdoptions and table.find(data.closedAdoptions, st.undo.id) then
		st.undo = nil
		if st.callbacks.save then st.callbacks.save() end
	end
	-- What the reader typed follows a move or a rename. A scan that does not list its item keeps field text
	-- (`Kit.kept_text`); the project folder of an item that a full scan no longer finds goes.
	-- While a write or a recovery runs, the scan can show a new name before the reply has moved the text to it.
	if not shown and not (st.write_busy or st.recover_id) then
		local either = mode == "full" and st.either
		if either then
			st.either = nil
			local old, new = either[1], either[2]
			if not st.model.by_key[old] then old, new = new, old end
			local item = st.model.by_key[old] and st.model.items[st.model.by_key[old]]
			if item and not st.model.by_key[new] then Write.moved(st, new, old, item.name, item.kind) end
		end
		-- An item that a change moved to another bundle: its details stay open, and what the reader typed goes along.
		local held = { [st.selected or ""] = true, [st.fields and st.fields.item or ""] = true }
		for _, sheet in st.left_fields or {} do held[sheet.item] = true end
		for _, row in st.cell_queue or {} do held[row.key] = true end
		for _, drafts in { st.field_drafts, st.project_drafts } do
			for key in drafts do held[key] = true end
		end
		for key in held do
			local to = moved_to(st, key) or renamed_in_place(st, key)
			local item = to and st.model.items[st.model.by_key[to]]
			if item then Write.moved(st, key, to, item.name, item.kind, item.path) end
		end
		for key in if mode == "full" then st.project_drafts else {} do
			if not st.model.by_key[key] then st.project_drafts[key] = nil end
		end
	end
	st.fingerprint, st.reach, st.lists = data.fingerprint, data.reach, data.lists or {}
	st.owner_sources = {}
	if data.ownerSources then
		for _, rows in { data.items, data.bundles } do
			for _, row in rows do
				local source = row.owner and row.owner.source
				if source then st.owner_sources[source] = data.ownerSources[source] end
			end
		end
	end
	if not quiet then
		if data.sourceSupport then Sources.refresh(st, light) end
		if not light then Write.secret_status(st, data) end
		Git.refresh(st, light)
	end
	-- `provisional`: "cache" (the last check, from disk) or "paint" (estimates).
	if mode ~= "light" then st.provisional = if shown then mode else nil end
	st.stamp += 1
	-- A failed first full scan keeps its error under estimates: no full scan runs then.
	if not (light and st.provisional) then st.error = nil end
	-- A sheet with nothing left to show closes: it does not open by itself when text is kept again.
	if st.drafts_ask and #Kit.kept_text(st) == 0 then st.drafts_ask = nil end
	settle(st)
	run_queued(st)
	-- Cells clicked during a change apply only after a full check: a light reply can keep old cells.
	if mode == "full" and not quiet then
		-- A sheet drawn meanwhile dropped them (`V.walk`).
		Write.run_cell_queue(st)
		Write.close_late(st)
	end
end

-- The budget sheet closes once its sphere is gone or under its budget; estimates have no say.
function settle_budget(st)
	local panel = st.proactive_panel
	if type(panel) == "table" and panel.kind == "budget" and not st.provisional and not st.model.cost_warnings[panel.sphere] then
		st.proactive_panel = nil
	end
end

local function close_project(st)
	st.project_focus, st.project_pending, st.project_next = nil, nil, nil
	st.project_result, st.project_error = nil, nil
end

local function close_item(st)
	Write.leave_fields(st)
	close_project(st)
	st.selected, st.projects_open, st.why, st.caret = nil, nil, nil, nil
end

local function can_check_project(st, item)
	return item and st.model.omp.status == "ready" and item.group.kind ~= "shelf" and item.kind ~= "extension"
end

-- The sphere column and the open item for the current model: after a scan,
-- and on an open that keeps the rows it has.
function settle(st)
	for i, col in st.model.columns do if col.name == st.column_name then st.column = i; break end end
	st.column = math.clamp(st.column, 1, math.max(1, #st.model.columns))
	settle_budget(st)
	local key = st.selected or st.restoring
	local item = Write.item(st, key)
	local restoring = st.restoring
	local checks = can_check_project(st, item)
	-- A scan is not a press outside the field: keep the draft without saving it. Never move
	-- the reader's typing to the row that takes its place, or to an earlier set of picks.
	if st.project_focus and not checks or st.fields and st.fields.focus and not (item and Write.can_edit(item)) then
		st.caret, st.focus, st.input_lost = nil, nil, true
		if not item then st.cursor_key = nil end
		st.callbacks.focus("main.app")
	end
	if not item then close_item(st)
	else
		st.selected = key
		if not checks then close_project(st) end
	end
	-- Rows from disk or estimates can lack an item that only omp finds: the
	-- full scan opens it again.
	st.restoring = if st.provisional and not item then key else nil
	-- An open, or a sphere asked for before the rows came: its column into view once.
	if st.reveal_column then
		st.reveal_column = nil
		st.callbacks.reveal(string.format(REACH, st.column), "nearest")
	end
	local current = st.model.columns[st.column]
	if restoring and item then
		local first = Model.project_spheres(st.model, item, st.column)[1] or current
		Edit.set(st.project, st.project_drafts[item.key]
			or first and Model.short(first.project or "", st.model.home) or "")
	end
	-- The open item's fields: read once it opens, and again after a write.
	Write.sync_fields(st)
	mark(st)
end

local function select_sphere(st, sphere)
	st.column_name, st.only = sphere, true
	if st.model then
		for i, col in st.model.columns do if col.name == sphere then st.column = i; break end end
		st.callbacks.reveal(string.format(REACH, st.column), "nearest")
	else st.reveal_column = true end
	mark(st)
end

local function cache_key(api)
	local env = Cli.env(api)
	local parts = { if env then env.HOME else api.getenv("HOME") or "" }
	for _, name in CACHE_ENV do table.insert(parts, name .. "=" .. ((env and env[name]) or api.getenv(name) or "")) end
	return table.concat(parts, "\n")
end

local function cache_path(api)
	local dir = api.plugin and api.plugin.data
	return if dir and api.fs then dir .. CACHE_FILE else nil
end

-- Notices whose text the page never shows (Model.load drops it): an MCP
-- server's start error can hold a token, so the file never gets that text.
local UNSHOWN_TEXT = { ["broken-skill"] = true, ["rule-secret"] = true, ["mcp-start-failure"] = true }

-- Before `receive`: Model.load links rows into the reply, which JSON cannot hold.
local function save_cache(st, data)
	local file = cache_path(st.api)
	if not file then return end
	local notices = {}
	for i, notice in data.notices do
		if UNSHOWN_TEXT[notice.kind] then
			notice = table.clone(notice)
			notice.message = nil
		end
		notices[i] = notice
	end
	local copy = table.clone(data)
	copy.notices = notices
	pcall(function()
		st.api.fs.write(file, st.api.json.encode({ v = CACHE_V, key = cache_key(st.api), reply = copy }))
	end)
end

local function complete(data, mode)
	return type(data) == "table" and type(data.columns) == "table" and type(data.items) == "table" and type(data.bundles) == "table"
		and type(data.notices) == "table" and (mode == "light" or mode == "probe" or type(data.omp) == "table")
end

local function load_cache(st)
	local file = cache_path(st.api)
	if not file then return nil end
	local read, text = pcall(st.api.fs.read, file, MAX_OUTPUT + 4096)
	if not read then return nil end
	local ok, raw = pcall(st.api.json.decode, text)
	if not ok or type(raw) ~= "table" or raw.v ~= CACHE_V or raw.key ~= cache_key(st.api) then return nil end
	local data = raw.reply
	return if complete(data, "cache") and data.version == 1 then data else nil
end

-- A project page needs only the items and their bundle paths, not a new scan.
function Kit.snapshot(ui, api)
	local st = states[ui]
	if st and st.model then return st.model end
	return if api then load_cache({ api = api }) else nil
end

local function now(st)
	return if st.api.now then st.api.now() else 0
end

-- Rows from a full scan of this visit or one before it, with no change the
-- light scan has found since.
local function fresh(st)
	if not st.model or st.provisional or st.error or not st.full_at or st.unverified then return false end
	if now(st) - st.full_at >= FRESH_MS then return false end
	for _, col in st.model.columns do if col.stale or col.remoteDependent then return false end end
	return true
end

local function queue(st, mode)
	if not st.next_scan or RANK[mode] > RANK[st.next_scan] then st.next_scan = mode end
end

local function scan_args(st, mode, budget)
	local light = mode ~= "full"
	local args = { "scan", if light then "--refresh" else "--reach", "--json" }
	if light and mode ~= "paint" and st.fingerprint then table.insert(args, st.fingerprint) end
	local input
	if light and mode ~= "paint" and st.owner_sources and next(st.owner_sources) then
		table.insert(args, "--owner-sources")
		input = st.api.json.encode(st.owner_sources)
	end
	if budget then table.insert(args, "--start-budget"); table.insert(args, budget) end
	if st.callbacks.start_probes then
		local probes = st.callbacks.start_probes()
		if probes then table.insert(args, "--start-probes"); table.insert(args, st.api.json.encode(probes)) end
	end
	return args, input
end

-- One reply of a scan that started in this visit's write state. A probe that
-- finds a change asks for a full scan and shows nothing of its own. A timer
-- scan that finds one shows it at once, with the last check for the items
-- that did not change, and asks for a full scan. Its fingerprint is the new
-- one, so a full scan that fails runs again only after the next change.
local function apply(st, data, mode)
	if (mode == "light" or mode == "probe") and data.unchanged then
		-- A probe comes from an open, and a leave dropped what these read: read them again.
		local light = mode == "light"
		if data.sourceSupport then Sources.refresh(st, light) end
		Git.refresh(st, light)
		-- The rows still hold, so a failed timer check says nothing now. A failed full scan stays.
		if st.light_error then st.error, st.light_error = nil, nil end
		if not light and st.needs_secrets then Write.secret_status(st) end
		return
	end
	if mode == "probe" then queue(st, "full"); return end
	if not complete(data, mode) then st.light_error, st.error = nil, "Update the Simul CLI on this host"; return end
	local light = mode == "light"
	if light and not st.model then return end
	data.omp = data.omp or st.model.omp
	-- Only the start context changed (a probe began or ended): the rows, the columns and any
	-- check error stay; the costs and the fingerprint follow the reply.
	local same = light and data.reach ~= nil and data.reach == st.reach
	if same and st.owner_sources then
		for source, stamp in st.owner_sources do
			if not data.ownerSources or data.ownerSources[source] ~= stamp then same = false; break end
		end
	end
	if same then
		Model.set_context(st.model, data)
		settle_budget(st)
		-- The folders to pick follow the projects folder, which the reach leaves out.
		for _, col in data.columns do
			for _, mine in st.model.columns do
				if mine.name == col.name then mine.folders = col.folders end
			end
		end
		st.fingerprint = data.fingerprint
		if data.sourceSupport then Sources.refresh(st, true) end
		Git.refresh(st, true)
		return
	end
	if light then merge_scan(st, data, true)
	elseif st.model then
		for _, notice in data.notices do
			if notice.ownerCheckFailed then merge_scan(st, data, false); break end
		end
	end
	if light then
		-- A write that runs would drop the scan: its end starts it (`st.write_cli`).
		if st.write_busy then st.held_check = true else queue(st, "full") end
		if st.write.plan then st.write.stale = true end
	end
	if mode == "full" then
		st.held_check = nil
		-- `sourcesUnverified`: the scan could not stamp every project source omp reads.
		st.full_at, st.needs_secrets, st.unverified = now(st), Write.needs_status(data), data.sourcesUnverified == true
		save_cache(st, data)
	end
	receive(st, data, mode)
end

-- The rows at once, before the full scan: the light scan's estimates, about
-- a sixth of its time. A model from anywhere else wins.
local function paint(st)
	local opens, writes = st.opens, st.writes
	local args = scan_args(st, "paint", st.callbacks.budget and st.callbacks.budget())
	cli(st, args, 30000, function(res)
		-- Only beside a full scan that still runs: one that failed keeps its error.
		if st.model or not st.active or st.pending ~= "full" or st.opens ~= opens or st.writes ~= writes then return end
		local data = result(st, res)
		if not data or data.unchanged or not complete(data, "light") then return end
		data.omp = { status = "checking" }
		receive(st, data, "paint")
		st.callbacks.render()
	end)
end

-- `mode`: "full" (default), "light" (the timer) or "probe" (an open). One
-- scan runs at a time: a probe or full scan asked for meanwhile waits for it.
function scan(st, mode)
	mode = mode or "full"
	if not st.active or st.write_busy then return end
	local budget = st.callbacks.budget and st.callbacks.budget()
	if mode ~= "full" and st.scan_budget ~= budget then mode = "full" end
	if st.pending then
		if mode ~= "light" then queue(st, mode) end
		return
	end
	-- This scan answers what a full scan was asked for before it.
	if mode == "full" then st.next_scan = nil end
	local writes, opens = st.writes, st.opens
	st.pending, st.scan_budget = mode, budget
	local args, input = scan_args(st, mode, budget)
	cli(st, args, 30000, function(res)
		st.pending = nil
		local data, why = result(st, res)
		-- A write since the start makes the reply old: it wants a full scan,
		-- which could not start while this one ran or while Kit was hidden.
		-- So does one that runs now: the reply can show a rename that this page does not know yet.
		if writes ~= st.writes or st.write_busy and st.recover_id then
			queue(st, "full")
		else
			if not st.active then
				-- Taken in quietly; the next open shows it and probes for changes.
				if data and mode == "full" then apply(st, data, mode) end
			elseif data then
				apply(st, data, mode)
				-- A reply from before this visit: the light scan says whether it still holds.
				if opens ~= st.opens and mode ~= "probe" then queue(st, if fresh(st) then "probe" else "full") end
			elseif mode == "probe" or opens ~= st.opens then
				-- A failed probe, or a scan from before this visit that failed: check again now.
				queue(st, "full")
			else
				st.light_error = mode == "light" and (st.error == nil or st.light_error) or nil
				st.error = why or "Update the Simul CLI on this host"
				-- The check after a change failed: its pending marks and the cells clicked behind it go.
				if mode == "full" then st.optimistic = nil; Write.drop_waiting(st) end
			end
		end
		-- A hidden Kit keeps what waits for the next open.
		if not st.active then return end
		watch(st.api)
		-- While a write runs no scan starts: the one asked for waits for the end of the write.
		local next_mode = if st.write_busy then nil else st.next_scan
		if next_mode then st.next_scan = nil end
		if next_mode then scan(st, next_mode) end
		-- A write can change which sphere supplies a folder. It clears full_at until a
		-- full scan succeeds. Keep the request through failures without moving the caret.
		local pending = st.project_pending
		if pending and pending.restart and st.full_at and not st.pending and not st.write_busy then
			st.project_pending = nil
			local item = Write.item(st, st.selected)
			if can_check_project(st, item) and pending.typed == st.project.text then project_check(st, item, true) end
		end
		st.callbacks.render()
	end, input)
end

-- Arm the next light scan before working: Tern holds due timers through a
-- pause but does not finish a callback that exceeded its budget. Replace a
-- stalled chain on open or on a scan reply, even on older clients.
local watching = setmetatable({}, { __mode = "k" })
function watch(api)
	if not api.timer then return end
	local at = if api.now then api.now() else 0
	local chain = watching[api]
	if chain and at - chain.beat < 3 * WATCH_MS then return end
	chain = { beat = at }
	watching[api] = chain
	local function tick()
		if watching[api] ~= chain then return end
		chain.beat = if api.now then api.now() else 0
		local active = false
		for _, st in states do
			if st.active and st.api == api then
				if not active then
					active = true
					api.timer(WATCH_MS, tick)
				end
				if st.callbacks.timed then st.callbacks.timed("kit.tick", scan, st, "light") else scan(st, "light") end
			end
		end
		if not active then watching[api] = nil end
	end
	api.timer(WATCH_MS, tick)
end

function Kit.enter(st)
	if st.entered then return end
	st.entered = true
	st.tour_pending = st.api.kv.get(TOUR_SEEN) ~= 1
end

Kit.read_only = Write.read_only

-- The tour starts with the choice of a sphere: it waits for the scan and the
-- first one, and stays off while Kit is read only.
local function tour_blocked(st)
	local write, model = st.write, st.model
	return model == nil or #model.columns == 0 or Kit.read_only(st) or st.queued or Sources.screen(st) or Git.screen(st) or st.write_busy or st.recover_id or st.recovery or st.consent_pending
		or write.form or write.request or write.plan or write.pending or write.parked or write.consent_retry
		or st.proactive_panel or (st.secrets and st.secrets.form)
		or (write.picked and #write.picked > 0)
end

function Kit.can_start_tour(st)
	return not tour_blocked(st)
end

function Kit.tour_step(st)
	if tour_blocked(st) then return nil end
	if st.tour_pending and not (st.display or st.tip or st.find or st.project_focus or st.selected or st.restoring) then
		st.tour_pending = nil
		st.tour = if st.api.kv.get(TOUR_SEEN) ~= 1 then 1 else nil
	end
	return st.tour
end

local function end_tour(st)
	st.tour, st.tour_pending = nil, nil
	Kv.shared(st.api, TOUR_SEEN, 1)
end

function Kit.open(st, sphere)
	if sphere then select_sphere(st, sphere) end
	if st.active then return end
	st.active = true
	st.reveal_column = true
	Kit.read_marks(st)
	st.visit += 1
	st.opens += 1
	st.close_tried = {}
	-- `unwritten`: Kit refused before any write, so what the page read before still holds.
	st.write_scan = function(unwritten)
		-- A refused Undo's gesture already plans (`undo_instead`): its write goes on, and the scan follows it.
		local busy = st.write_busy
		if not unwritten then
			if not busy then st.visit += 1 end
			st.writes += 1
			st.full_at = nil
			if st.callbacks.policy_changed then st.callbacks.policy_changed() end
		end
		-- A write that ends while Kit is hidden checks at the next open.
		if st.active and not busy then scan(st) else queue(st, "full") end
	end
	watch(st.api)
	Write.resume_edit(st)
	-- No rows yet: the last full reply on disk, at once, while the checks below run.
	if not st.model then
		local cached = load_cache(st)
		if cached and not pcall(receive, st, cached, "cache") then st.model, st.provisional = nil, nil end
	end
	if st.model then
		settle(st)
		-- A return that keeps its rows gets no scan reply: a form asked for meanwhile opens here.
		run_queued(st)
	end
	if Write.restore(st) or st.pending then return end
	local waiting = st.next_scan
	st.next_scan = nil
	if not st.model then paint(st) end
	scan(st, if waiting ~= "full" and fresh(st) then "probe" else "full")
end

function Kit.leave(st)
	if not st then return end
	st.drafts_ask = nil
	-- Text in a field that did not save waits in its draft (kit_write `note_draft`) and is back in the field on
	-- the next visit, not saved on the way out. Undo stays until the next change.
	Sources.leave(st)
	Git.leave(st)
	st.entered, st.tour, st.tour_pending = nil, nil, nil
	st.active, st.display, st.tip, st.find, st.project_focus, st.add_menu = nil, nil, nil, nil, nil, nil
	st.selected, st.project_result, st.project_pending, st.owner_open = nil, nil, nil, nil
	st.input_lost, st.project_next = nil, nil
	st.proactive_panel, st.selecting, st.chip_extra = nil, nil, nil
	-- What waited to save shows as not saved on the next visit.
	Write.drop_waiting(st)
	st.write_focus, st.fields, st.left_fields = nil, nil, nil
	st.secrets, st.history = nil, nil
	-- A form asked for from outside Kit belongs to that visit, as do cells clicked during a change.
	st.queued = nil
	st.keys, st.focus, st.walk, st.body_walk, st.shown = nil, nil, nil, nil, nil
end

-- The phone groups by kind (its loadout) unless its own choice is Bundle and
-- the Mac's grouping is not Kind. `Kit.loadout`: the loadout draws now (a
-- review keeps its rows).
function Kit.loadout_view(st)
	return not st.phone_bundles or st.by_kind == true
end

function Kit.loadout(st)
	return not st.review and Kit.loadout_view(st)
end

-- A review is one list: it never folds, so the phone, which hides its
-- group's head, always shows its rows.
function Kit.folded(st, source)
	if st.query.text ~= "" or source.kind == "review" then return false end
	local fold = st.folds[source.path]
	return fold == 0 or (fold == nil and source.kind == "rest")
end


function Kit.progress(st)
	if not st.model or not st.dirty then return end
	st.dirty = false
	-- The cursor's place in the rows drawn before, for when its item leaves the view.
	local cursor_at
	if st.cursor_key then
		for i, item in st.visible or {} do if item.key == st.cursor_key then cursor_at = i; break end end
		if not st.provisional then st.cursor_key = moved_to(st, st.cursor_key) or st.cursor_key end
	end
	st.new, st.faults = Model.review(st.model, st.seen, st.left)
	st.review_count = st.new + st.faults
	if st.review == true then st.review = if st.new > 0 or st.faults == 0 then "new" else "fault" end
	st.groups = Model.groups(st)
	st.visible = {}
	st.layout_generation = (st.layout_generation or 0) + 1
	local flattened = {}
	-- The fold hides only plain items: a fault, a new skill or a closed state
	-- for the sphere in view always shows, in its place.
	local col = st.model.columns[st.column]
	for gi, group in st.groups do
		local fold = st.folds[group.source.path]
		local collapse = Kit.folded(st, group.source)
		local split_skills = group.source.kind ~= nil and group.source.kind ~= "rest" and group.source.kind ~= "review" and st.query.text == ""
		local marks = {}
		local total = 0
		for i, item in group.rows do
			marks[i] = Model.marked(st, item, col)
			if not marks[i] and (not split_skills or item.kind == "skill") then total += 1 end
		end
		local long = st.query.text == "" and total > FOLD_OVER
		-- The fold's row ends the items it folds (a bundle's skills), after the marked ones.
		local shown, plain, hidden, absent, more_at = 0, 0, 0, 0, nil
		for i, item in group.rows do
			local counted = not marks[i] and (not split_skills or item.kind == "skill")
			if collapse then
				hidden = #group.rows
				break
			elseif not fold and long and counted and plain >= FOLD_SHOW then
				hidden += 1
				if Model.out(st.model, item, col) then absent += 1 end
			else
				table.insert(flattened, { group = gi, item = item })
				shown += 1
				if counted then plain += 1 end
				if not split_skills or item.kind == "skill" then more_at = #flattened + 1 end
			end
		end
		if shown == 0 and hidden == 0 then table.insert(flattened, { group = gi }) end
		-- A whole-group fold uses its heading; a partial fold sits between kinds.
		-- `absent`: the hidden items the phone lists under "Not loaded" instead.
		if hidden > 0 and not collapse then
			table.insert(flattened, more_at, { group = gi, more = hidden, absent = absent })
		elseif fold == true and long and group.source.kind ~= "rest" then
			table.insert(flattened, { group = gi, more = 0, full = true })
		elseif collapse then
			table.insert(flattened, { group = gi })
		end
	end
	-- The matrix is a plain grid, not a virtual list: draw at most `limit`
	-- rows and end with a row that shows the next step. The rows only grow,
	-- so the scroll position and the cursor stay where they are.
	if st.cursor_key then
		for i, row in flattened do
			if row.item and row.item.key == st.cursor_key then
				st.limit = math.max(st.limit, math.ceil(i / Kit.ROW_STEP) * Kit.ROW_STEP)
				break
			end
		end
	end
	st.rows = {}
	for i = 1, math.min(#flattened, st.limit) do
		local row = flattened[i]
		table.insert(st.rows, row)
		if row.item then
			row.item.shown_at = st.layout_generation
			table.insert(st.visible, row.item)
		end
	end
	st.hidden_rows = #flattened - #st.rows
	-- Rows from disk or estimates can lack the cursor's row: the full scan finds it.
	if st.cursor_key and not st.provisional and st.cursor_key ~= st.selected then
		for _, item in st.visible do if item.key == st.cursor_key then return end end
		-- Its item left the view (deleted, or a change the view hides): the
		-- cursor keeps its place, so the next key acts on the row now there.
		local at = cursor_at and st.visible[math.min(cursor_at, #st.visible)]
		st.cursor_key = if at then at.key else nil
	end
end

-- Learned skills to file and faults left as they are keep a record each,
-- with 512 entries each, so a fault never pushes a learned skill back in.
-- The faults' record also holds possible secrets called not a secret and
-- stack suggestions set aside (Not now).
-- `changes`: { key, stamp } each; no stamp drops the record. They are one
-- write, so one that fails (it raises) changes nothing. `room`: the oldest
-- other records go to stay within the limit, or nothing is written and the
-- result is nil when these alone pass it. Undo asks for no room.
-- Returns the changes that put every record back as it was.
local RECORDS = 512
function write_records(st, fault, changes, room)
	local name = if fault then LEFT else SEEN
	-- A lost write of this VM goes back first, and a failed read writes nothing
	-- (lib/kv.luau `fresh`): the records built on either would drop one.
	local ok, raw = Kv.fresh(st.api, name)
	if not ok then error(raw, 0) end
	local records = Kv.shallow(if type(raw) == "table" then raw else (if fault then st.left else st.seen))
	-- Neither an absolute path nor a fault key can be "~ids". Keep stamps
	-- readable by older versions, but commit their identities with them.
	local ids = records["~ids"] or {}
	records["~ids"] = nil
	local next_ids = { serial = tonumber(ids.serial) or 0 }
	local undo, ours, size = {}, {}, 0
	local keys = require("./move_keys")
	local macos = st.api.runtime and st.api.runtime.os == "macos"
	local moves
	local locations = {}
	for key in records do
		size += 1
		local id = ids[key]
		if type(id) == "number" then
			next_ids[key] = id
			if not room then locations[id] = key end
		end
	end
	for _, change in changes do
		local key, stamp = keys.kit_stored(records, fault, change.key, macos), change.stamp
		-- A conflict leaves the original choice in place. Only look for a
		-- missing dismissal or Keep, never an entry evicted to make room.
		if change.id then
			key = locations[change.id]
			if not key or records[key] ~= change.applied then continue end
		elseif not room and records[key] == nil and (change.applied ~= nil or stamp == nil) then
			moves = moves or st.api.kv.get(require("./folder_move").KEY) or {}
			key = keys.kit_undo(moves, fault, records, key, change.applied, macos)
			if not key then continue end
		end
		if not ours[key] then
			ours[key] = true
			table.insert(undo, { key = key, stamp = records[key], applied = stamp, previous_id = next_ids[key] })
		end
		size += (if stamp ~= nil then 1 else 0) - (if records[key] ~= nil then 1 else 0)
		records[key] = stamp
		next_ids[key] = if stamp ~= nil then change.previous_id else nil
	end
	if room and size > RECORDS then
		local others = {}
		for key, stamp in records do
			if not ours[key] then table.insert(others, { key = key, stamp = stamp, at = if type(stamp) == "number" then stamp else 0 }) end
		end
		if #others < size - RECORDS then return nil end
		table.sort(others, function(a, b) return if a.at ~= b.at then a.at < b.at else a.key < b.key end)
		for i = 1, size - RECORDS do
			records[others[i].key] = nil
			local key = others[i].key
			table.insert(undo, { key = key, stamp = others[i].stamp, previous_id = next_ids[key] })
			next_ids[key] = nil
		end
	end
	if room then
		for _, change in undo do
			if change.applied == nil then continue end
			next_ids.serial += 1
			change.id = next_ids.serial
			next_ids[change.key] = change.id
		end
	end
	records["~ids"] = next_ids
	Kv.shared(st.api, name, records)
	local view = keys.kit_view(records, fault, macos)
	if fault then st.left = view else st.seen = view end
	mark(st)
	return undo
end

-- A set-aside applies at once; the foot names it with Undo (kit_write `local_change`), which puts all of its
-- records back as they were. False, with nothing written, when they do not fit the limit.
local function set_aside(st, fault, changes, what)
	local undo = write_records(st, fault, changes, true)
	if not undo then return false end
	Write.local_change(st, what, { fault = fault, records = undo })
	return true
end

local function item_value(st, value)
	local stamp, index = string.match(value or "", "^(%d+):(%d+)$")
	return if tonumber(stamp) == st.stamp then st.model.items[tonumber(index)] else nil
end

-- The project field starts at the projects folder of the first sphere that
-- gets the item (the one in view first), unless the reader typed another one.
local function starting_project(st, item)
	local first = Model.project_spheres(st.model, item, st.column)[1] or st.model.columns[st.column]
	return first and Model.short(first.project or "", st.model.home) or ""
end

local function default_project(st, item)
	Edit.set(st.project, st.project_drafts[item.key] or starting_project(st, item))
end

-- The folder field changed by the reader's hand: what differs from its start stays with the item.
local function note_project(st)
	local item = st.selected and st.model and st.model.items[st.model.by_key[st.selected]]
	if not item then return end
	local text = st.project.text
	if st.project_pending and text ~= st.project_pending.typed then st.project_pending, st.project_next = nil, nil end
	st.project_drafts[item.key] = if text ~= starting_project(st, item) then text else nil
end

-- Find's words changed: the list starts again at its top, where the first match is.
local function query_changed(st)
	st.limit, st.cursor_key = Kit.ROW_STEP, nil
	st.callbacks.reveal(TOP, "start")
	mark(st)
end

local function select_item(st, item)
	st.cursor_key, st.project_focus, st.tip, st.display, st.find, st.input_lost = item.key, nil, nil, nil, nil, nil
	-- A tap on the open item, in the table beside it, keeps what is typed in its details.
	if st.selected ~= item.key then
		close_item(st)
		st.selected = item.key
		default_project(st, item)
	end
	st.callbacks.focus("main.app")
	Write.sync_fields(st)
end
Kit.open_item = select_item

-- Runs one check `job`. One runs at a time: a pick while it runs waits (`project_next`, the last pick
-- only) and drops its answer.
local function run_check(st, job)
	local item, ticket, path, path_text = job.item, job.ticket, job.path, job.typed
	st.project_running = true
	local args = if job.sphere then { "discover", "--sphere", job.sphere, "--project", path, "--json" }
		else { "discover", "--project", path, "--json" }
	cli(st, args, 12000, function(res)
		local queued = st.project_next
		st.project_running, st.project_next = nil, nil
		if queued and st.active and st.project_pending == queued.ticket then run_check(st, queued) end
		if not st.active or st.project_pending ~= ticket then return end
		st.project_pending = nil
		local data, why = result(st, res)
		if data and type(data.cells) == "table" then
			-- The folder as the field names it: the policy and a draft spell a folder below home that way, where
			-- omp's reply can give its real path (/private/tmp for /tmp).
			st.project_result = { path = path, cell = Model.project_cell(st.model, item, data), during = ticket.during,
				item_path = item.path, kind = item.kind, name = item.name, checked = data.status == "checked", typed = path_text,
				own_lists = if type(data.projectLists) == "table" then data.projectLists else {} }
		else st.project_error = why end
		st.callbacks.render()
	end)
end

-- Prefer the sphere whose projects folder holds the path. Without a column, ask omp for the folder alone.
-- A new check drops the answer of an earlier one.
function project_check(st, item, restart)
	local path_text = st.project.text
	local path = path_text
	if path:sub(1, 2) == "~/" then path = st.model.home .. path:sub(2) end
	if path:sub(1, 1) ~= "/" then st.project_pending, st.project_error = nil, "Enter an absolute project folder path"; return end
	if not st.full_at then
		-- Enter and folder picks replace the waiting path, not the need for fresh columns.
		st.project_pending, st.project_error, st.project_next = { restart = true, typed = path_text }, nil, nil
		if st.pending ~= "full" then scan(st) end
		return
	end
	path = Model.normal(path)
	local col = Model.folder_sphere(st.model, path) or st.model.columns[st.column]
	local ticket = { typed = path_text, during = st.recover_id }
	st.project_pending, st.project_error = ticket, nil
	if not restart then st.project_focus = nil; st.callbacks.focus("main.app") end
	local job = { item = item, ticket = ticket, path = path, typed = path_text, sphere = col and col.name }
	if st.project_running then st.project_next = job else run_check(st, job) end
end

-- `top`: the phone's list of spheres, whose list starts again at its top. The
-- Mac's table instead brings the sphere's column into view, as its body
-- scrolls sideways.
local function change_column(st, i, only, top)
	local col = st.model.columns[i]
	if not col then return end
	st.column, st.column_name, st.only = i, col.name, only
	if top then st.callbacks.reveal(TOP, "start")
	else st.callbacks.reveal(string.format(REACH, i), "nearest") end
	mark(st)
end

-- Brings the row of `item` into view.
local function reveal_row(st, item)
	for _, row in st.rows do
		if row.item == item then
			st.callbacks.reveal(ROWS .. ".g" .. row.group .. ".r" .. item.index .. ".n.reach")
			break
		end
	end
end

local function cursor(st, dir)
	Kit.progress(st)
	local i = 0
	for index, item in st.visible do if item.key == st.cursor_key then i = index; break end end
	if i > 0 and dir == 1 and not st.visible[i + 1] and st.hidden_rows > 0 then
		st.limit += Kit.ROW_STEP
		mark(st)
		Kit.progress(st)
	end
	local item = st.visible[if i == 0 then 1 else math.clamp(i + dir, 1, math.max(1, #st.visible))]
	if not item then return end
	st.cursor_key, st.input_lost = item.key, nil
	-- Beside the matrix, the open item follows the cursor: one highlight, one item.
	if st.selected and st.selected ~= item.key and not st.write.form then
		Write.leave_field(st)
		close_item(st)
		st.selected = item.key
		default_project(st, item)
		Write.sync_fields(st)
	end
	reveal_row(st, item)
end

-- A suggestion that makes a change (move a learned skill, deny an unused one): never on a Kit
-- that another host manages, where the CLI refuses every change.
function Kit.can_propose(st)
	return not ((st.model and st.model.managed_on) or st.write_busy or st.recover_id or st.recovery
		or st.consent_pending or st.write.form or st.write.request or st.write.parked or st.write.picked)
end

function Kit.unused_target(st, notice)
	if st.review then return nil end
	local item = st.model.items[notice.item]
	if not item or not Write.can_deny(item) then return nil end
	for _, col in st.model.columns do
		if col.name == notice.sphere and (not st.only or col.index == st.column) then
			if Model.cell(item, col).tone == "open" then return item, col end
			return nil
		end
	end
	return nil
end

function Kit.act(st, act, value)
	-- A press outside the phone's Undo line folds it into the history button (kit_write `outside`).
	-- It comes with every such press, so nothing else follows it.
	if act == "kit-undo-fold" then st.undo_folded = true; return true end
	if act == "kit-new-sphere" then
		if st.model and #st.model.columns == 0 and not Kit.read_only(st) and st.callbacks.new_sphere then st.callbacks.new_sphere() end
		return true
	end
	if st.tour and not tour_blocked(st) then
		if act == "kit-tour-dismiss" then end_tour(st)
		elseif act == "kit-tour-back" and st.tour > 1 then st.tour -= 1
		elseif act == "kit-tour-next" then
			if st.tour < 3 then st.tour += 1 else end_tour(st) end
		end
		return true
	end
	if act == "kit-keys-close" then st.keys = nil; return true end
	if st.tip then
		if act == "kit-info-close" then st.tip = nil
		elseif act == "kit-tour-show" and not tour_blocked(st) then
			st.tip, st.tour_pending, st.tour = nil, nil, 1
		end
		return true
	end
	if not st.active and act ~= "kit-display" and act ~= "kit-display-stay" and act ~= "kit-info" and act ~= "kit-outside" then
		return false
	end
	if act == "kit-display-stay" then return true end
	-- A click in a field's text: the focus event does the rest, and the details around it take no click. The menus
	-- go, as with any other click.
	if act == "kit-field-stay" then st.display, st.add_menu = nil, nil; return true end
	-- The + menu goes with any other tap.
	if act == "kit-add" then
		st.add_menu, st.display = not st.add_menu or nil, nil
		if st.find then st.find = nil; st.callbacks.focus("main.app") end
		return true
	end
	st.add_menu = nil
	-- Any other tap leaves the item's field in use, and leaving saves it (kit_write `leave_field`).
	if not Write.FIELD_ACTS[act] then Write.leave_field(st) end
	-- Manage this Kit on this host: a confirm, then `kit owner claim`, then a new scan.
	if act == "kit-owner-claim" then
		if st.model and st.model.managed_on and not st.model.delivered and not st.owner_claim then st.owner_claim, st.owner_claim_error = true, nil end
		return true
	elseif act == "kit-owner-claim-no" then
		if st.owner_claim == true then st.owner_claim = nil end
		return true
	elseif act == "kit-owner-claim-yes" then
		if st.owner_claim ~= true then return true end
		st.owner_claim = "busy"
		st.write_cli("owner", { "claim", "--yes" }, nil, function(_, why)
			st.owner_claim, st.owner_claim_error = nil, why
			if not why then scan(st) end
			if st.active then st.callbacks.render() end
		end)
		return true
	end
	-- The CLI refuses these too; the page offers none of them. A host key
	-- belongs to this host: another host's Kit still sets one up to be added.
	-- Use existing Kit folder only links this host to the copy, so it stays open too.
	local form, req = st.write.form, st.write.request
	local host_local = act == "kit-w-init-existing" or (form and form.kind == "init-existing") or (req and req.op == "init-existing")
	if st.model and st.model.managed_on and act:match("^kit%-[wsg]%-") and act ~= "kit-w-opens-folder" and not host_local
		and act ~= "kit-s-detail" and act ~= "kit-s-close" and act ~= "kit-s-open-skill" and act ~= "kit-w-secret-review"
		and act ~= "kit-w-secret-setup" and act ~= "kit-w-secret-close" then return true end
	if st.model and Git.act(st, act, value) then return true end
	if st.model and Sources.act(st, act, value) then return true end
	local panel = st.proactive_panel
	if panel and act ~= "kit-sphere" and act ~= "kit-proactive-close" and act ~= "kit-proactive-file" and act ~= "kit-proactive-skill"
		and act ~= "kit-heavy" and act ~= "kit-stack-later" and not act:match("^kit%-w%-secret")
		and not (panel == "suggestions" and act == "kit-proactive") then return true end
	-- Undo of a set-aside (Dismiss, Keep in Learned, Not a secret, Not now): local, at once.
	if act == "kit-undo-local" then return Write.local_undo(st) end
	local learned = st.write.request and st.write.request.op == "move-learned"
	if learned and not st.recover_id and st.write.plan and not st.write.form and act:sub(1, 6) ~= "kit-w-" then return true end
	if st.display and act ~= "kit-display" and act ~= "kit-group" and act ~= "kit-group-phone" and act ~= "kit-shelf" and act ~= "kit-find"
		and act ~= "kit-info" and act ~= "kit-start-budget" then
		st.display = nil
		if act:sub(1, 4) == "kit-" and not act:match("^kit%-find%-") and not ({
			["kit-w-opens-folder"] = true, ["kit-w-setup-folder"] = true, ["kit-w-adopt-folder"] = true, ["kit-w-init-existing"] = true,
			["kit-w-new-bundle"] = true, ["kit-w-history"] = true,
		})[act] then return true end
	end
	if act:sub(1, 4) ~= "kit-" then return false end
	if act == "kit-owner-open" then
		local source = Write.owner_source(st)
		if source and value == source then st.callbacks.open(source) end
		return true
	end
	if st.model and act:match("^kit%-w%-") then
		if st.project_focus then st.project_focus = nil; st.callbacks.focus("main.app") end
		if act == "kit-w-cell-row" or act == "kit-w-cell-pick" then
			local id, column = (value or ""):match("^(%d+:%d+):(%d+)$")
			local item = id and item_value(st, id)
			-- On the Mac a click on a cell drafts a plain deny or lift at once;
			-- a tap on the phone's cell (`kit-w-cell-pick`) opens the choices,
			-- since a finger also scrolls there.
			if item then return Write.act(st, if act == "kit-w-cell-pick" then "kit-w-cell" else "kit-w-cell-quick", column, item) end
			return true
		end
		local directed = act == "kit-w-pick" or act:match("^kit%-w%-row%-")
		if directed then
			local item = item_value(st, value)
			if not item then return true end
			if act == "kit-w-pick" then st.input_lost = nil end
			-- A review row's Fix opens the item with the caret in the field at fault; Rename, in its name.
			if act == "kit-w-row-fix" or act == "kit-w-row-rename" then select_item(st, item) end
			return Write.act(st, act:gsub("%-row%-", "-"), nil, item)
		end
		local handled = Write.act(st, act, value)
		if st.queued and act == "kit-w-clear" then run_queued(st) end
		return handled
	end
	if st.write.form then return true end
	-- Tern feedback 68: the press that chooses a hold row also sends outside to
	-- a sheet it opens. Wait for that press to finish before opening the sheet.
	if act == "kit-chip-hold" and value then
		local inner, rest = value:match("^([^=]+)=(.*)$")
		if inner == "kit-chip-cell" or inner == "kit-w-row-move" or inner == "kit-w-row-delete" or inner == "kit-row"
			or inner == "kit-w-bundle-projects" then
			local visit = st.visit
			st.api.timer(250, function()
				if st.active and st.visit == visit then Kit.act(st, inner, rest); st.callbacks.render() end
			end)
		end
		return true
	end
	if st.model and (act == "kit-chip-select" or act == "kit-chip-clear" or act == "kit-chip-cell" or act == "kit-chip-allow"
		or act == "kit-chip-pick") then
		-- A held chip's Deny or Allow is a cell's gesture: it waits behind a write that runs, as a cell does.
		local cell = (act == "kit-chip-cell" or act == "kit-chip-allow") and Write.queues(st)
		if st.model.managed_on or (st.write.request and not cell) or st.write.parked
			or (act == "kit-chip-pick" and st.write_busy) then return true end
		if act == "kit-chip-select" and not value then st.selecting = true; return true end
		if act == "kit-chip-clear" then
			st.chip_extra, st.selecting, st.write.picked = nil, nil, nil
			return true
		end
		local id, column = (value or ""):match("^(%d+:%d+):?(%d*)$")
		local item = id and item_value(st, id)
		if not item then return true end
		if act == "kit-chip-cell" or act == "kit-chip-allow" then
			st.chip_extra, st.write.picked = nil, nil
			return Write.act(st, if act == "kit-chip-allow" then "kit-w-cell-allow" else "kit-w-cell-quick", column, item)
		end
		st.selecting, st.input_lost = true, nil
		if Write.can_move(item) then return Write.act(st, "kit-w-pick", nil, item) end
		local extra = st.chip_extra or {}
		local at = table.find(extra, item.key)
		if at then table.remove(extra, at) else table.insert(extra, item.key) end
		st.chip_extra = if #extra > 0 then extra else nil
		return true
	end
	if act == "kit-proactive-close" then st.proactive_panel = nil
	elseif act == "kit-proactive-file" then
		if type(panel) == "table" and panel.kind == "rule-secret" then
			st.callbacks.open(if panel.line then panel.path .. ":" .. tostring(panel.line) else panel.path)
		end
	elseif act == "kit-proactive-line" and st.model then
		-- A possible secret: its file in the editor, at its line (Tern reads `path:line`).
		local stamp, index = (value or ""):match("^(%d+):(%d+)$")
		local notice = tonumber(stamp) == st.stamp and st.model.row_notices[tonumber(index)]
		if notice and notice.kind == "rule-secret" and notice.path:sub(1, 1) == "/" then
			st.callbacks.open(notice.path .. (if notice.line then ":" .. tostring(notice.line) else ""))
		end
	elseif act == "kit-secret-no" and st.model then
		-- Not a secret: the notice goes until the rule's file changes; Undo brings it back.
		local stamp, index, n = (value or ""):match("^(%d+):(%d+):(%d+)$")
		local item = tonumber(stamp) == st.stamp and st.model.items[tonumber(index)]
		local notice = item and st.model.row_notices[tonumber(n)]
		if item and item.mtime and notice and notice.kind == "rule-secret" and notice.path == item.path then
			set_aside(st, true, { { key = Model.notice_key(notice), stamp = item.mtime } }, "Mark " .. item.name .. " as not a secret")
		end
	elseif act == "kit-stack-later" and st.model then
		-- Not now: the suggestion goes in its sphere until the package's version changes; Undo brings it back.
		-- `sheet`: the Review skills sheet's own suggestion.
		local stamp, index = (value or ""):match("^(%d+):(%d+)$")
		local notice = if value == "sheet" and type(panel) == "table" then panel
			else tonumber(stamp) == st.stamp and st.model.row_notices[tonumber(index)]
		if st.proactive_panel == "suggestions" then st.proactive_panel = nil end
		if notice and notice.kind == "stack-skills" then
			if type(panel) == "table" and panel.kind == "stack-skills" then st.proactive_panel = nil end
			set_aside(st, true, { { key = notice.left_key, stamp = if st.api.now then st.api.now() else os.time() * 1000 } },
				"Set aside " .. notice.stack .. " in " .. notice.sphere)
		end
	elseif act == "kit-heavy" and st.model then
		-- What puts a sphere over its start budget (kit_view `cost_warning`): open it, Shelf it, deny it in
		-- the sphere, or make a rule conditional. From the phone's budget sheet the sheet closes for the result.
		local verb, id, column = (value or ""):match("^(%a+):(%d+:%d+):?(%d*)$")
		local item = id and item_value(st, id)
		if not item then return true end
		st.proactive_panel = nil
		if verb == "open" then select_item(st, item)
		elseif verb == "shelf" then Write.act(st, "kit-w-shelf", nil, item)
		elseif verb == "deny" then Write.act(st, "kit-w-cell-quick", column, item)
		elseif verb == "conditional" then
			-- The write opens the rule itself: the change before it keeps as this one applies (kit_write `apply_plan`).
			st.project_result, st.project_error, st.project_pending = nil, nil, nil
			Write.act(st, "kit-w-conditional", nil, item)
		end
	elseif act == "kit-proactive-skill" then
		local skill = type(panel) == "table" and panel.kind == "stack-skills" and panel.skills[tonumber(value) or 0]
		if skill and skill.path:sub(1, 1) == "/" and skill.path:sub(-9) == "/SKILL.md" then st.callbacks.open(skill.path) end
	elseif act == "kit-cost" and st.model then
		-- The sphere row's name opens the list it picks a sphere from.
		st.proactive_panel = "cost"
	elseif act == "kit-sphere" and st.model then
		-- A row of that list: that sphere, with Find and the review as they are.
		-- By name: a scan can reorder the spheres while the sheet is open.
		st.proactive_panel = nil
		for _, col in st.model.columns do
			-- The Mac, which draws the same tree, keeps all its columns.
			if col.name == value then change_column(st, col.index, false, true); break end
		end
	elseif act == "kit-proactive" and st.model then
		local stamp, index = (value or ""):match("^(%d+):(%d+)$")
		local notice = tonumber(stamp) == st.stamp and st.model.row_notices[tonumber(index)]
		if not notice then return true end
		-- A verb of the phone's list of suggestions closes the list for its result.
		if st.proactive_panel == "suggestions" then st.proactive_panel = nil end
		if notice.kind == "stack-skills" then
			local col = st.only and st.model.columns[st.column]
			if col and col.name ~= notice.sphere then return true end
			if notice.input or notice.existing_source then
				-- Use in and the source review draft a change: none here while another host manages Kit.
				if not st.model.managed_on then Sources.review_stack(st, notice) end
			else
				st.find, st.proactive_panel = nil, notice
				st.callbacks.focus("main.app")
			end
		elseif notice.kind == "unused-skill" then
			local item, col = Kit.unused_target(st, notice)
			if item and Kit.can_propose(st) then
				-- From the item's own details, it stays open for the result.
				if st.selected ~= item.key then close_item(st) else close_project(st) end
				st.find = nil
				Write.act(st, "kit-w-cell-quick", tostring(col.index), item)
			end
		elseif notice.path:sub(1, 1) ~= "/" then return true
		elseif notice.kind == "broken-skill" then st.callbacks.open(notice.path)
		elseif notice.kind == "rule-secret" or notice.kind == "mcp-start-failure" then
			st.find = nil
			st.proactive_panel = notice
			st.callbacks.focus("main.app")
		elseif notice.kind == "learned-skill" and Kit.can_propose(st) then
			close_item(st)
			st.find = nil
			Write.propose_learned(st, notice)
		end
	elseif act == "kit-start-budget" and st.display and st.callbacks.set_budget then
		if StartBudget.valid(value) and value ~= st.callbacks.budget() then st.callbacks.set_budget(value); scan(st) end
	elseif act == "kit-refresh" then scan(st)
	elseif act == "kit-drafts-review" then st.drafts_ask = true
	elseif act == "kit-drafts-keep" then st.drafts_ask = nil
	elseif act == "kit-drafts-discard" then
		-- Only what the sheet showed: a scan since then can have changed the list.
		if not st.drafts_ask or tonumber(value) ~= st.stamp then return true end
		for _, kept in Kit.kept_text(st) do
			local drafts = st.field_drafts[kept.key]
			for _, row in kept.fields do drafts[row.field] = nil end
			if not next(drafts) then st.field_drafts[kept.key] = nil end
		end
		st.drafts_ask = nil
		if st.callbacks.save then st.callbacks.save() end
		mark(st)
	elseif act == "kit-find" then
		-- Find alone takes the typing: the Projects path keeps its text and lets go of the keys.
		st.find, st.display, st.project_focus = true, nil, nil; st.callbacks.focus(FIND)
	elseif act == "kit-find-close" then st.find = nil; st.callbacks.focus("main.app")
	elseif act == "kit-find-clear" then Edit.set(st.query, ""); query_changed(st); st.callbacks.focus(if st.find then FIND else "main.app")
	elseif act == "kit-display" then
		if st.find then st.find = nil; st.callbacks.focus("main.app") end
		st.display = not st.display or nil
	elseif act == "kit-info" and st.display then st.tip, st.display = true, nil
	elseif not st.model then return true
	elseif act == "kit-group-phone" then
		-- The phone groups by kind (its loadout) or by bundle, which also takes the Mac's grouping off kind.
		if Kit.loadout_view(st) then st.phone_bundles, st.by_kind = true, false else st.phone_bundles = nil end
		st.callbacks.reveal(TOP, "start")
		mark(st)
	elseif act == "kit-group" or act == "kit-shelf" then
		if act == "kit-group" then st.by_kind = not st.by_kind else st.hide_shelf = not st.hide_shelf end
		st.callbacks.reveal(TOP, "start")
		mark(st)
	elseif act == "kit-notice-open" then
		-- A file in the faults list that Kit cannot read: open it to fix it.
		local stamp, index = string.match(value or "", "^(%d+):(%d+)$")
		local notice = st.review == "fault" and tonumber(stamp) == st.stamp and st.model.orphans and st.model.orphans[tonumber(index)]
		if notice and notice.path and notice.path:sub(1, 1) == "/" then st.callbacks.open(notice.path) end
	elseif act == "kit-other" then
		for _, bundle in st.model.bundles do
			if bundle.path == value and bundle.other then st.callbacks.open(bundle.path); break end
		end
	elseif act == "kit-review" then
		local mode = if value == "fault" then "fault" else "new"
		close_item(st)
		st.review, st.limit, st.cursor_key = if st.review == mode then nil else mode, Kit.ROW_STEP, nil
		if not st.find then st.callbacks.focus("main.app") end
		Write.sync_fields(st)
		st.callbacks.reveal(TOP, "start")
		mark(st)
	elseif act == "kit-row" then local item = item_value(st, value); if item then select_item(st, item) end
	elseif act == "kit-close" then
		close_item(st)
		st.callbacks.focus("main.app")
		-- What waited in its fields saves now when no write runs.
		Write.sync_fields(st)
	elseif act == "kit-seen" then
		-- Dismiss (a fault) and Keep in Learned (a new skill) apply at once, with Undo in the foot.
		local item = item_value(st, value)
		if item and item.mtime then
			if st.review == "fault" then
				if Model.can_leave(st, item) then
					set_aside(st, true, { { key = Model.seen_key(item), stamp = item.mtime } }, "Dismiss " .. item.name)
					close_item(st)
				end
			elseif Model.can_leave(st, item) then
				set_aside(st, false, { { key = item.path, stamp = item.mtime } }, "Keep " .. item.name .. " in Learned")
				close_item(st)
			end
		end
	elseif act == "kit-seen-picks" then
		-- Keep of the picked new skills, or Dismiss of the picked faults: at once, with one Undo for all of them.
		local items = Write.seen_picks(st)
		if #items > 0 and value == Write.pick_token(st, items) then
			local fault = st.review == "fault"
			local what = if fault then "Dismiss " .. (if #items == 1 then items[1].name else #items .. " faults")
				else "Keep " .. (if #items == 1 then items[1].name else #items .. " skills") .. " in Learned"
			local changes = {}
			for _, item in items do
				table.insert(changes, { key = if fault then Model.seen_key(item) else item.path, stamp = item.mtime })
			end
			if set_aside(st, fault, changes, what) then
				st.write.picked, st.selecting, st.chip_extra = nil, nil, nil
				close_item(st)
			else st.write.error = "Pick no more than " .. RECORDS .. " items" end
		end
	elseif act == "kit-open" or act == "kit-source" or act == "kit-copy-command" or act == "kit-ask" then
		local item = item_value(st, value)
		if item and st.selected == item.key and (not item.owner_stale or act == "kit-ask") then
			if act == "kit-copy-command" then
				local command = Write.owner_command(item)
				if command then st.callbacks.copy(command) end
			elseif act == "kit-ask" then
				local brief = "Inspect this Kit item without changing files. Explain what supplies it and how a new omp session uses it.\n\n"
					.. item.kind .. ": " .. item.name .. "\nSource: " .. item.path
				if st.callbacks.ask then
					close_item(st)
					st.callbacks.ask(brief)
				else st.callbacks.copy(brief) end
			else
				local path = if act == "kit-source" then (item.owner and item.owner.source) or item.path else item.path
				if path:sub(1, 1) == "/" then st.callbacks.open(path) end
			end
		end
	elseif act == "kit-suggest" then st.proactive_panel = "suggestions"; st.callbacks.focus("main.app")
	elseif act == "kit-budget" and st.model and st.model.columns[st.column] then
		st.proactive_panel = { kind = "budget", sphere = st.model.columns[st.column].name }
		st.callbacks.focus("main.app")
	elseif act == "kit-projects" then
		st.projects_open = not st.projects_open or nil
		if not st.projects_open and st.project_focus then st.project_focus = nil; st.callbacks.focus("main.app") end
	elseif act == "kit-why" then
		local item = item_value(st, value)
		if item then st.why = if st.why ~= item.key then item.key else nil end
	elseif act == "kit-project-pick" then
		-- A folder from a sphere's projects folder (`folders` of its column): the field takes it and omp checks it.
		local item = st.selected and st.model.items[st.model.by_key[st.selected]]
		local col = nil
		for _, column in st.model.columns do
			if column.folders and table.find(column.folders, value) then col = column; break end
		end
		if item and col and st.model.omp.status == "ready" then
			Edit.set(st.project, Model.short(value, st.model.home))
			note_project(st)
			project_check(st, item)
		end
	elseif act == "kit-column" then
		close_item(st)
		local i = tonumber(value)
		if i then change_column(st, i, not (st.only and st.column == i)) end
	elseif act == "kit-column-step" then
		local i = st.column + (tonumber(value) or 0)
		change_column(st, math.clamp(i, 1, math.max(1, #st.model.columns)), true)
	elseif act == "kit-column-all" then st.only = false; mark(st)
	elseif act == "kit-rows-more" then st.limit += Kit.ROW_STEP; mark(st)
	elseif act == "kit-not-loaded" then st.not_loaded_open = not st.not_loaded_open
	-- A kind's fold in the phone's loadout.
	elseif act == "kit-loadout-more" and value then
		st.loadout_open = st.loadout_open or {}
		st.loadout_open[value] = not st.loadout_open[value] or nil
	elseif act == "kit-fold" then
		Kit.progress(st)
		local g = st.groups[tonumber(value) or 0]
		if g then
			local id = g.source.path
			st.folds[id] = if st.folds[id] == true then nil else true
			if g.source.kind == "rest" and st.folds[id] == nil then st.folds[id] = 0 end
			mark(st)
		end
	elseif act == "kit-fold-group" then
		Kit.progress(st)
		local g = st.groups[tonumber(value) or 0]
		if g then
			local id = g.source.path
			local collapsed = st.folds[id] == 0 or (st.folds[id] == nil and g.source.kind == "rest")
			st.folds[id] = if collapsed then (if g.source.kind == "rest" then true else nil) else 0
			mark(st)
		end
	elseif act == "kit-cursor-down" or act == "kit-cursor-up" then cursor(st, if act == "kit-cursor-down" then 1 else -1)
	elseif act == "kit-cursor-open" then
		Kit.progress(st)
		for _, item in st.visible do if item.key == st.cursor_key then select_item(st, item); break end end
	elseif act == "kit-review-next" then
		-- Faults, new learned skills, all items. A review with no row is skipped, as Find leaves some.
		Kit.progress(st)
		local on = st.review
		local function shows(review)
			local as = setmetatable({ review = review }, { __index = st })
			return #Model.groups(as) > 0 or #Model.orphans_matching(as) > 0
		end
		local to = if not on and shows("fault") then "fault" elseif on ~= "new" and shows("new") then "new" else on
		if to then return Kit.act(st, "kit-review", to) end
	elseif act == "kit-x" or act == "kit-o" then
		-- The marked cell: the cursor's row (the open item) in the chosen sphere. With no sphere chosen, the
		-- key only chooses the one that is marked. A row that the list does not draw (Find, a review, a fold,
		-- the hidden Shelf) has no cell to see, so the key does nothing. Nor does it beside a selection.
		if Write.selection_first(st) then return true end
		Kit.progress(st)
		local item = Write.item(st, st.selected or st.cursor_key)
		local drawn = false
		for _, row in st.visible or {} do if item and row.key == item.key then drawn = true; break end end
		if not drawn then return true end
		if not st.only then change_column(st, st.column, true); return true end
		local col = st.model.columns[st.column]
		if not col then return true end
		if act == "kit-o" then return Write.act(st, "kit-w-cell-choices", tostring(col.index), item) end
		-- The same path as a click on the cell, which does nothing where the cell takes none.
		if Write.cell_takes(st, item, col) then
			return Kit.act(st, "kit-w-cell-row", st.stamp .. ":" .. item.index .. ":" .. col.index)
		end
	end
	return true
end

function Kit.event(st, ev)
	if not st or not st.entered and not st.active then return false end
	-- A press or a tap elsewhere takes the keyboard's focus with it (`kbd`: Kit's own press).
	if st.focus and not ev.kbd and (ev.ev == "action" and ev.act ~= "kit-undo-fold"
		or ev.ev == "focus" and ev.id ~= (Walk.find(st.walk, st.focus.id) or {}).path) then st.focus = nil end
	if ev.ev == "action" and type(ev.act) == "string" then
		local act, value = ev.act:match("^([^=]+)=(.*)$")
		if act then return Kit.act(st, act, value) end
		return Kit.act(st, ev.act, ev.value)
	end
	if not st.active then return false end
	-- The Select bar's Find is a field too, so a phone's keyboard opens on its first tap.
	if ev.ev == "focus" and (ev.id == FIND or ev.id:match("%.chipbar%.find%.field%.editor$")) then return Kit.act(st, "kit-find") end
	if ev.ev == "focus" and ev.id == "main.app.row.kit-find.x.keep-kit-find-clear.editor" then return Kit.act(st, "kit-find-clear") end
	if type(ev.id) ~= "string" then return false end
	if Git.event(st, ev) then return true end
	if Sources.event(st, ev) then return true end
	if Write.event(st, ev) then return true end
	local project = ev.id:match("%.project%-field%.project$") ~= nil
	if project and not can_check_project(st, Write.item(st, st.selected)) then return true end
	if project and ev.ev == "focus" then
		Write.leave_field(st)
		st.project_focus, st.caret, st.find = true, ev.id, nil
		-- With the focus, so no reveal-only frame drops the caret.
		st.callbacks.reveal(ev.id, "nearest")
		st.callbacks.focus(ev.id)
		return true
	end
	if ev.ev ~= "edit" or (not project and ev.id ~= FIND) then return false end
	local buf = if project then st.project else st.query
	if Edit.native(buf, ev, true) == "changed" then
		-- A new folder: the verb follows it, and an earlier answer for another folder goes.
		if project then st.project_error = nil; note_project(st) else query_changed(st) end
	end
	return true
end

-- A keyboard that rises under the field with the caret, or a resize, brings that field back into view.
-- The host's resize hook calls it: the drawing must not follow the pane's size (tests/client_size.test.sh).
function Kit.resized(st)
	if st.caret and ((st.fields and st.fields.focus) or st.project_focus) then st.callbacks.reveal(st.caret, "center") end
end

-- An Enter, space, x, o or digit that follows the same key within this is a held key; a sheet takes no ⏎
-- for this long after it shows.
local HELD_MS, SHOWN_MS = 600, 300

local function now_ms(st)
	return if st.api.now then st.api.now() else nil
end

-- Whether this key repeats the one before it. A key held down sends a stream of them.
local function held_key(st, name)
	local at = now_ms(st)
	local held = at ~= nil and st.last_key == name and at - st.last_key_at < HELD_MS
	st.last_key, st.last_key_at = name, at
	return held
end

-- Notes the key (`st.held`: it repeats the one before, as a key held down does). True when it repeats a key that
-- a sheet took and that sheet has gone: the repeat reaches neither the host nor the page below.
function Kit.repeats(st, key)
	local held = held_key(st, key.name)
	st.held = held
	local sheet = st.walk ~= nil and st.walk.sheet == true
	if held and not sheet and st.sheet_key == key.name then return true end
	st.sheet_key = if sheet then key.name else nil
	return false
end

-- A sheet that just showed takes no ⏎: the press was meant for what it covers.
local function just_shown(st)
	local walk, at = st.walk, now_ms(st)
	return walk ~= nil and walk.sheet and at ~= nil and walk.since ~= nil and at - walk.since < SHOWN_MS
end

-- Presses a control as a click does; a field takes the caret.
local function press(st, entry)
	if entry.field then Kit.event(st, { ev = "focus", id = entry.path, kbd = true })
	else Kit.event(st, { ev = "action", act = entry.act, kbd = true }) end
end

-- Tab leaves the field that has the caret, which saves it as a click elsewhere does. Returns where it was.
local function leave_caret(st)
	local git = st.git.form
	-- The Git remote takes the typing with or without a caret: left, it saves as on a click elsewhere.
	if git and git.screen == "repo" and git.remote_dirty then Kit.act(st, "kit-g-remote") end
	Sources.leave_ref(st)
	local caret = Walk.caret(st)
	if not caret then return nil end
	if st.find then Kit.act(st, "kit-find-close"); return nil end
	if st.project_focus then st.project_focus = nil
	elseif st.write.form and st.write_focus then st.write_focus = nil
	elseif st.secrets and st.secrets.form and st.secrets.form.focus then st.secrets.form.focus = nil
	elseif st.fields and st.fields.focus then Write.leave_field(st)
	elseif st.sources.form and st.sources.form.focus then st.sources.form.focus = nil
	elseif st.git.form then st.git.form.focus = nil end
	st.callbacks.focus("main.app")
	return caret
end

-- The keyboard's focus: Tab and ⇧Tab walk the controls of what the reader is on (`st.walk`, from the last
-- render), ⏎ or space presses the one with the ring, ⏎ presses a sheet's main button and ⌘⏎ its danger
-- button. The arrows also walk an open menu (the + menu, Kit display). Returns true when the key was the focus's. `Kit.repeats` saw the
-- key first.
function Kit.walk_key(st, key)
	local name, held = key.name, st.held
	if key.ctrl or key.alt then return false end
	local walk, focus = st.walk, st.focus
	local menu = walk ~= nil and walk.menu == true
	local arrow = menu and not key.meta and (name == "j" or name == "k" or name == "up" or name == "down")
	if name == "tab" or arrow then
		if key.meta or not walk or (st.display or st.add_menu) and not menu then return false end
		-- A sheet holds the walk, also while it has no control.
		if #walk.list == 0 then return walk.sheet == true end
		local back = if arrow then name == "k" or name == "up" else key.shift == true
		local entry = Walk.move(st, back, leave_caret(st))
		if st.write.form then st.write.form.choice = nil end
		-- A menu's rows and the foot's buttons are always in view.
		if not (menu or entry.fixed) then st.callbacks.reveal(entry.path, "nearest") end
		return true
	end
	local caret = Walk.caret(st)
	-- A menu closes with its ring at once.
	if name == "escape" and focus and not focus.gone and not caret and not menu and not key.meta and not key.shift then
		st.focus = nil
		return true
	end
	if name == "enter" and walk and walk.sheet and (held or just_shown(st)) then return true end
	if (name == "enter" or name == "space") and not key.shift then
		local enter = name == "enter"
		if caret then return false end
		if key.meta then
			if not (enter and walk and walk.danger) then return false end
			press(st, walk.danger)
			return true
		end
		if focus then
			-- Its control went: this press takes no other one.
			if focus.gone then st.focus = nil; return true end
			local entry = Walk.find(walk, focus.id)
			if entry and not held then press(st, entry) end
			return true
		end
		if enter and walk and walk.main and not Walk.typed_remote(st) then press(st, walk.main); return true end
		return false
	end
	if focus and (focus.gone or not caret and (name == "j" or name == "k" or name == "up" or name == "down")) then
		st.focus = nil
	end
	return false
end

function Kit.key(st, key, bound)
	if not st or not st.entered and not st.active or type(key) ~= "table" then return false end
	local name = key.name
	local plain = not key.alt and not key.meta and not key.ctrl
	if Kit.repeats(st, key) then return true end
	if st.tour and not tour_blocked(st) then
		if plain and name == "enter" and (st.held or just_shown(st)) then return true end
		if plain and name == "escape" then Kit.act(st, "kit-tour-dismiss")
		elseif plain and (name == "right" or name == "enter") then Kit.act(st, "kit-tour-next")
		elseif plain and name == "left" then Kit.act(st, "kit-tour-back") end
		return plain
	end
	if st.active and Kit.walk_key(st, key) then return true end
	if st.keys then
		if plain and (name == "escape" or key.text == "?") then st.keys = nil end
		return plain
	end
	if st.tip then
		if plain and name == "escape" then Kit.act(st, "kit-info-close") end
		return plain
	end
	if not st.active then
		if plain and name == "escape" and st.display then st.display = nil; return true end
		return false
	end
	-- Manage this Kit here? closes on esc like every Kit sheet; on the phone esc is its pull.
	if plain and name == "escape" and st.owner_claim then Kit.act(st, "kit-owner-claim-no"); return true end
	-- Esc is the sheet's only while it shows: a form or Recent changes over it takes its own.
	if plain and name == "escape" and st.drafts_shown then Kit.act(st, "kit-drafts-keep"); return true end
	-- Recent changes closes on esc; no key in it undoes.
	if st.history then
		if plain and name == "escape" then st.history = nil end
		return plain and name ~= "tab"
	end
	if Git.key(st, key) then return true end
	if Sources.key(st, key) then return true end
	if st.proactive_panel then
		if plain and name == "escape" then st.proactive_panel = nil end
		return plain and name ~= "tab"
	end
	if st.model and not st.model.managed_on and Write.hold_sheet(st) and not (st.secrets and st.secrets.form) then
		if plain and name == "escape" and not Write.must_choose(st) then Kit.act(st, "kit-w-clear") end
		return plain and name ~= "tab"
	end
	if plain and name == "escape" and st.add_menu then st.add_menu = nil; return true end
	if st.model and (st.write.form or not (st.find or st.project_focus or st.display)) then
		if st.input_lost and plain and not st.write.form and not Walk.caret(st)
			and (name == "backspace" or name == "delete" or name == "m" or name == "u"
				or name == "space" or name == "x" or name == "o") then return true end
		-- A verb key acts on the open item: it is the one the reader sees.
		local item = Write.item(st, st.selected or st.cursor_key)
		if Write.key(st, key, item) then return true end
	end
	if plain and name == "escape" then
		-- Kit display and Find open over the open item: esc closes the top one first.
		if st.display then st.display = nil
		elseif st.find then Kit.act(st, "kit-find-close")
		elseif st.selected then Kit.act(st, "kit-close")
		elseif st.selecting or st.chip_extra then Kit.act(st, "kit-chip-clear")
		elseif st.query.text ~= "" then Kit.act(st, "kit-find-clear")
		elseif st.review then Kit.act(st, "kit-review", st.review)
		elseif st.only then Kit.act(st, "kit-column-all")
		elseif st.cursor_key then st.cursor_key = nil end
		-- At Kit's base state esc stays in Kit: only the page's own controls leave it.
		return true
	end
	if st.project_focus or st.find then
		if plain and name == "enter" and st.find then
			Kit.act(st, "kit-find-close")
			if st.query.text == "" then return true end
			-- The cursor goes to the first match. The only match opens, and an open item follows the cursor.
			Kit.progress(st)
			local first = st.visible[1]
			if first then
				st.cursor_key, st.input_lost = first.key, nil
				reveal_row(st, first)
				if st.selected or #st.visible == 1 and st.hidden_rows == 0 then select_item(st, first) end
			end
			return true
		end
		if plain and name == "enter" then
			local item = st.selected and st.model.items[st.model.by_key[st.selected]]
			if item and st.model.omp.status == "ready" then project_check(st, item) end
			return true
		end
		if name ~= "enter" and #(key.text or "") <= 2048 then
			local buf = if st.project_focus then st.project else st.query
			if Edit.key(buf, key) == "changed" then
				if st.project_focus then st.project_error = nil; note_project(st) else query_changed(st) end
			end
		end
		return true
	end
	-- A host with no keys sheet of its own (`own_keys`: its other keys) gets Kit's.
	if st.callbacks.own_keys and plain and key.text == "?" then st.keys = true; return true end
	if bound then
		-- A held x or o would turn the cell off and on again (`walk_key` saw the key).
		if st.held and (bound.act == "kit-x" or bound.act == "kit-o") then return true end
		if bound.act == "kit-display" then
			if st.held then return true end
			Kit.act(st, "kit-display")
			if st.display then st.focus = { id = "kit-group", scope = "display", stamp = st.stamp } end
			return true
		end
		if bound.act == "kit-add" then
			-- The + menu, where it can open (`V.add`); a held key would close it again.
			if st.held or not st.model or st.model.managed_on or st.review or not Sources.idle(st) then return true end
			Kit.act(st, "kit-add")
			if st.add_menu then st.focus = { id = "kit-s-new", scope = "menu", stamp = st.stamp } end
			return true
		end
		return Kit.act(st, bound.act, bound.value)
	end
	return false
end

return Kit
