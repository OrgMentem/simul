--!nonstrict
-- Edit spheres keeps interaction state in each roster. The file owns the data;
-- the writer evaluates access and captures the inverse on its final attempt.
local Access = require("./sphere_access")
local Edits = require("./sphere_edits")
local Inventory = require("./inventory")
local J = require("./ojson")
local Choices = require("./sphere_choices")
local Spheres = require("./spheres")
local Store = require("./spheres_file")
local Signals = require("./sphere_signals")
local Suggest = require("./sphere_suggest")
local Text = require("./textedit")
local Kv = require("./kv")
local LogoFiles = require("./logo_files")
local LogoImage = require("./logo_image")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Mode = {}
local states = setmetatable({}, { __mode = "k" })
local TOUR_SEEN = "spheres_tour_seen_v1"
-- The Undo steps: one list in kv for every Edit spheres of this plugin,
-- because they all edit one file and the list outlives a reload. Each step
-- keeps the JSON values it changed (Edits.diff) under its own id, and Undo
-- after a reload checks every value against the latest file. Each change
-- to the list reads the stored list and applies one operation to it: add a
-- step, remove one step by its id, or end the steps that a finished folder
-- move made stale. A write from another process that had not read the list
-- yet can still drop an operation, so for RECENT_MS this VM applies its own
-- operations again; `gone` keeps the ids that left the list, so a removed
-- step does not come back.
local UNDO_KEY = "spheres_undo_v1"
local UNDO_STEPS, UNDO_BYTES, UNDO_GONE, RECENT_MS = 10, 32768, 64, 30000
-- `list`: the steps every Edit spheres of this VM shows (st.undo), refreshed
-- in place. `ops`: this VM's own inverses by step id, more exact than the
-- stored data. `recent`: this VM's operations of the last RECENT_MS.
local Undo = { text = nil, list = {}, ops = {}, recent = {}, n = 0, moves = nil, pending = nil }
local BAR = "main.app.row."
local FIELD = "layer.scrim.sheet.body.inner."
Mode.OTHER, Mode.NEW, Mode.AUTO, Mode.TARGETS = "-", "+", "~", "*"
Mode.STRIP = 6
Mode.INLINE = 2
Mode.FIND_PATH = BAR .. "find.field"

function Mode.get(ui)
	return states[ui]
end

function Mode.label(group)
	return if group == Mode.OTHER then "Other" else group
end

function Mode.segment(value)
	return (string.gsub(value, "[^%w%-_]", function(c) return string.format("%%%02X", string.byte(c)) end))
end

local function equal_array(a, b, same_item)
	if a == b then return true end
	if not a or not b or #a ~= #b then return false end
	for i, item in a do
		if not (if same_item then same_item(item, b[i]) else item == b[i]) then return false end
	end
	return true
end

local function equal_keys(a, b)
	if a == b then return true end
	for key in a or {} do if not b or b[key] == nil then return false end end
	for key in b or {} do if not a or a[key] == nil then return false end end
	return true
end

local function equal_values(a, b)
	if a == b then return true end
	for key, value in a or {} do if not b or b[key] ~= value then return false end end
	for key, value in b or {} do if not a or a[key] ~= value then return false end end
	return true
end

local function cache_value(cache, path, now)
	if not cache.pending[path] and now < (cache.until_at[path] or 0) then return cache.values[path] end
	return nil
end

local function trim(text)
	return string.match(text, "^%s*(.-)%s*$")
end

local function same(a, b)
	return a ~= nil and b ~= nil and a.kind == b.kind and a.value == b.value
end

function Mode.signal_text(add, home)
	if add.kind == "folder" or add.kind == "projects_folder" then return Spheres.short(add.value, home) end
	local kata = string.match(add.value, "^kata:(.+)$")
	return if kata then "kata project " .. kata else add.value
end

function Mode.reason(view)
	-- A link the resolver cannot read says so in words, as the name step does.
	if view.link_issue then return Store.link_text(view.link_issue) end
	if not view.writable then return view.readonly or "Cannot write the spheres file" end
	local invalid = view.reg.problems[1]
	if invalid then return "The spheres file has an invalid value at " .. invalid.at end
	return nil
end

local function buffer(value)
	local buf = {}
	Text.set(buf, value or "")
	return buf
end

local function now_ms()
	return if tern then tern.now() else 0
end

-- Whether kv could be read, and the stored list's text. A lost write of this
-- VM goes back first (lib/kv.luau `fresh`): a change then builds on it.
local function stored_undo()
	local ok, text = Kv.fresh(tern, UNDO_KEY)
	return ok, if ok and type(text) == "string" then text else nil
end

local function strings(value)
	local out = {}
	for _, item in (if J.is_arr(value) then value.items else {}) do
		if type(item) == "string" then table.insert(out, item) end
	end
	return out
end

-- The ids of the finished folder moves in this plugin's records, as the
-- move views read them (lib/folder_move.luau); nil when kv cannot be read.
local function finished_moves()
	local ids = {}
	local FolderMove = require("./folder_move")
	local ok, view, parked = pcall(function() return tern.kv.get(FolderMove.KEY), tern.kv.get(FolderMove.PARKED) end)
	if not ok then return nil end
	local function add(r)
		if type(r) == "table" and type(r.id) == "string" and r.phase == "finished" and type(r.disk) == "table"
			and r.disk.outcome == "success" and not table.find(ids, r.id) then table.insert(ids, r.id) end
	end
	if type(view) == "table" then
		add(view.active)
		for _, r in (if type(view.records) == "table" then view.records else {}) do add(r) end
	end
	add(parked)
	return ids
end

-- The stored list: rows { id, at, json } oldest first, and the ids of the
-- steps that left it and of the moves it has seen.
local function read_undo(text)
	local saved = if text then J.decode(text) else nil
	local steps = J.get(saved, "steps")
	local stack = { text = text, rows = {}, gone = strings(J.get(saved, "gone")), moves = strings(J.get(saved, "moves")) }
	for _, row in (if J.is_arr(steps) then steps.items else {}) do
		local id = J.get(row, "id")
		if type(id) == "string" and type(J.get(row, "label")) == "string" then
			table.insert(stack.rows, { id = id, at = J.number(J.get(row, "at")) or 0, json = row })
		end
	end
	return stack
end

-- The steps of `stack` that this VM can undo, into Undo.list in place.
local function show_undo(stack)
	Undo.text = stack.text
	table.clear(Undo.list)
	local live = {}
	for _, r in stack.rows do
		live[r.id] = true
		local row = r.json
		local item, dismiss = { id = r.id, label = J.get(row, "label") }, J.get(row, "dismiss")
		if type(dismiss) == "string" then
			item.dismiss, item.previous = dismiss, J.get(row, "previous") == true
		else
			local changes = Edits.decode_changes(J.get(row, "changes"))
			item.op = Undo.ops[r.id] or (if changes then Edits.revert(changes) else nil)
			local rename = J.get(row, "rename")
			item.rename = if J.is_arr(rename) and #rename.items == 2 then { rename.items[1], rename.items[2] } else nil
		end
		if item.dismiss or item.op then table.insert(Undo.list, item) end
	end
	for id in Undo.ops do
		if not live[id] then Undo.ops[id] = nil end
	end
end

local function drop_step(stack, i)
	table.insert(stack.gone, table.remove(stack.rows, i).id)
	if #stack.gone > UNDO_GONE then table.remove(stack.gone, 1) end
end

-- One of this VM's operations on a stored list. A step comes back only
-- while it has not left the list and no move it did not see has finished.
local function replay(stack, op)
	local at = nil
	for i, r in stack.rows do
		if r.id == op.id then at = i; break end
	end
	if op.kind == "remove" then
		if at then drop_step(stack, at) end
		return
	end
	if at or table.find(stack.gone, op.id) then return end
	for _, id in stack.moves do
		if not op.moves[id] then return end
	end
	local pos = #stack.rows + 1
	while pos > 1 and stack.rows[pos - 1].at > op.row.at do pos -= 1 end
	table.insert(stack.rows, pos, op.row)
end

-- Reads the stored list, applies `change` to it and writes it back when it
-- differs. Each write first ends the steps older than a finished folder
-- move the list has not seen, and applies this VM's recent operations
-- again where another write dropped them.
local function update_undo(change)
	-- A failed read is not an empty list: nothing is written, and the next
	-- look applies this VM's recent operations (`Undo.pending`).
	local read, stored = stored_undo()
	local moves = if read then finished_moves() else nil
	Undo.pending = moves == nil
	if moves == nil then return end
	local stack = read_undo(stored)
	for _, id in moves do
		if not table.find(stack.moves, id) then
			for i = #stack.rows, 1, -1 do drop_step(stack, i) end
			break
		end
	end
	stack.moves, Undo.moves = moves, moves
	local now = now_ms()
	for i = #Undo.recent, 1, -1 do
		if now > Undo.recent[i].until_ms then table.remove(Undo.recent, i) end
	end
	for _, op in Undo.recent do replay(stack, op) end
	if change then change(stack) end
	local bytes, cut = 0, 0
	for i = #stack.rows, 1, -1 do
		bytes += #J.encode(stack.rows[i].json)
		if #stack.rows - i >= UNDO_STEPS or bytes > UNDO_BYTES then cut = i; break end
	end
	for i = cut, 1, -1 do drop_step(stack, i) end
	local rows = J.arr()
	for _, r in stack.rows do table.insert(rows.items, r.json) end
	local out = J.obj()
	J.set(out, "steps", rows)
	J.set(out, "gone", J.arr(table.clone(stack.gone)))
	J.set(out, "moves", J.arr(table.clone(stack.moves)))
	local text = J.encode(out)
	if text ~= stack.text and (stack.text ~= nil or #stack.rows > 0) then
		pcall(Kv.shared, tern, UNDO_KEY, text)
		stack.text = text
	end
	show_undo(stack)
end

local function undo_op(op)
	op.until_ms = now_ms() + RECENT_MS
	local function seen(moves)
		op.moves = {}
		for _, id in moves do op.moves[id] = true end
	end
	update_undo(function(stack)
		if op.kind == "push" then seen(stack.moves) end
		replay(stack, op)
	end)
	-- Not applied: it goes in later, against the moves the last read saw.
	if op.kind == "push" and op.moves == nil then seen(Undo.moves or {}) end
	table.insert(Undo.recent, op)
end

-- The list as stored, once it changed: this VM's recent operations go in
-- again where a write from another process dropped them.
local function refresh_undo()
	local read, text = stored_undo()
	if not read or (text == Undo.text and not Undo.pending) then return end
	if #Undo.recent > 0 then update_undo(nil) else show_undo(read_undo(text)) end
end

-- Drops this VM's Edit spheres as a reload does; kv keeps the Undo steps.
function Mode.forget()
	table.clear(states)
	Undo.text, Undo.moves, Undo.pending = nil, nil, nil
	table.clear(Undo.list)
	table.clear(Undo.ops)
	table.clear(Undo.recent)
end

local function pick(st, id, on)
	if on then
		if st.picked[id] then return end
		st.picked[id] = true
		table.insert(st.picks, id)
	elseif st.picked[id] then
		st.picked[id] = nil
		table.remove(st.picks, table.find(st.picks, id))
	end
	st.target_cache = nil
end

local function clear(st)
	table.clear(st.picked)
	table.clear(st.picks)
	st.draft, st.target_cache = nil, nil
end

local function checkout(path, home)
	local normal = Spheres.norm(path, home)
	return if normal then Spheres.place_key(normal) else nil
end

local function known(st, projects, evidence)
	local cards, roots = {}, {}
	for path, entry in evidence or {} do roots[path] = { primary = entry.primary } end
	for index, fact in projects do
		local id = "pk:" .. Mode.segment(fact.id)
		local chosen = st.entry_pending and st.entry_path or st.checkouts[id]
		local root, reason = Inventory.checkout(fact, chosen, st.home)
		if chosen == st.entry_path and reason ~= "Selected checkout" and st.checkouts[id] then
			root, reason = Inventory.checkout(fact, st.checkouts[id], st.home)
		end
		if root == nil then continue end
		local card = {
			id = id, path = root, menu_path = root, project = fact.project, index = index,
			inventory = fact, checkout_reason = reason,
		}
		table.insert(cards, card)
		for _, dir in fact.folders do
			roots[dir] = roots[dir] or { primary = if fact.primary ~= dir then fact.primary else nil }
			roots[dir].card = card
		end
		if st.entry_pending and chosen == st.entry_path and reason == "Selected checkout" then
			pick(st, id, true)
			st.entry_pending, st.entry_path = nil, nil
			st.checkouts[id], st.folds = root, {}
		end
	end
	return cards, roots
end

-- A fresh scan does not replace the board when its displayed facts agree.
local function same_card(a, b)
	if a.id ~= b.id or a.menu_path ~= b.menu_path or a.index ~= b.index or a.checkout_reason ~= b.checkout_reason
		or a.project.cwd ~= b.project.cwd or a.project.repo ~= b.project.repo or a.project.color ~= b.project.color then return false end
	local x, y = a.inventory, b.inventory
	return x == y or (x.source == y.source and x.disambiguate == y.disambiguate
		and equal_array(x.folders, y.folders) and equal_values(x.branches, y.branches)
		and equal_array(x.panes, y.panes, function(p, q)
			return p.pane == q.pane and p.state == q.state and p.cwd == q.cwd and p.checkout == q.checkout
				and p.parked == q.parked and p.session == q.session and p.window == q.window
		end))
end

local function same_roots(a, b)
	if not equal_keys(a, b) then return false end
	for path, entry in a do
		local old = b[path]
		if entry.primary ~= old.primary or (entry.card and entry.card.id) ~= (old.card and old.card.id) then return false end
	end
	return true
end

local function record(st, path, entry, facts, paths, markers, path_unknown, markers_pending, old)
	-- The last key: the primary checkout, also of an ovnfs checkout's source.
	local keys = facts.project_keys
	local root, primary = keys[1], if #keys > 1 then keys[#keys] else nil
	if old and old.counterpart == entry.primary and old.path_unknown == path_unknown and old.markers_pending == markers_pending
		and equal_values(paths, old.paths) and equal_values(markers, old.marker_paths)
		and equal_array(facts.anchors, old.facts.anchors) and equal_array(facts.project_keys, old.facts.project_keys)
		and equal_array(facts.root_entries, old.facts.root_entries) and facts.kata_project == old.facts.kata_project then
		return old
	end
	return {
		id = path, path = path, root = root, primary = primary,
		key = Edits.key(root, primary, st.home), facts = facts, markers_pending = markers_pending,
		path_unknown = path_unknown,
		paths = paths, marker_paths = markers,
		counterpart = entry.primary,
	}
end

local function collect(st, reg)
	local match = st.match_reg
	local snap = { reg = reg, match = match, cards = {}, by_id = {}, by_root = {}, projects = {} :: { Access.Project },
		names = {}, suggestions = {}, members = {}, paths = st.match_paths }
	for _, sphere in reg.spheres do snap.names[sphere.name] = sphere end
	local by_path = {}
	for path, entry in st.roots do
		local base = st.records[path]
		if base == nil or base.counterpart ~= entry.primary then
			base = entry.fallback
			if not base then
				local facts = { anchors = { path }, project_keys = { path } }
				if entry.primary and entry.primary ~= path then
					table.insert(facts.anchors, entry.primary)
					table.insert(facts.project_keys, entry.primary)
				end
				base = record(st, path, entry, facts, nil, nil, true, true)
				entry.fallback = base
			end
		end
		local p = st.snap and st.snap.by_path[path]
		local sig, unknown = Signals.of(base.root), not Signals.available(base.root)
		if not p or p.base ~= base or p.signals ~= sig or p.signals_unknown ~= unknown then
			p = table.clone(base)
			p.base, p.signals, p.signals_unknown = base, sig, unknown
			if sig then
				p.facts = table.clone(p.facts)
				p.facts.remotes, p.facts.kata_project = sig.remotes, sig.kata
			end
		end
		by_path[path] = p
		-- These anchors may share a root yet have different folder matches
		-- or depend on different symbolic links. Check each known anchor.
		table.insert(snap.projects, p)
		if entry.card then
			local root = Spheres.short(p.root, st.home)
			snap.by_root[root] = snap.by_root[root] or entry.card
		end
	end
	snap.by_path = by_path
	for _, p in st.raw do
		local rec = by_path[p.path]
		local card = st.snap and st.snap.match == match and st.snap.by_id[p.id]
		if not card or card.record ~= rec or not same_card(p, card) then
			local which = Spheres.which(rec.facts, match, st.home)
			local pin
			for _, k in rec.facts.project_keys do
				pin = match.placements[k]
				if pin ~= nil then break end
			end
			card = table.clone(rec)
			card.id, card.project, card.index, card.menu_path, card.record = p.id, p.project, p.index, p.menu_path, rec
			card.inventory, card.checkout_reason = p.inventory, p.checkout_reason
			card.group, card.pin, card.which = which.display or Mode.OTHER, pin, which
			card.incomplete = rec.path_unknown or rec.signals_unknown or rec.markers_pending
		end
		if not card.incomplete then
			local members = snap.members[card.group]
			if members == nil then members = {}; snap.members[card.group] = members end
			table.insert(members, card)
		end
		snap.by_id[p.id], snap.by_root[Spheres.short(card.root, st.home)] = card, card
		table.insert(snap.cards, card)
	end
	return snap
end

local function suggestions(st)
	local input: { Signals.Project } = {}
	for _, card in st.snap.cards do
		local p = if card.incomplete then { id = card.id, root = card.root, primary = card.primary, key = card.key } else card
		table.insert(input, p)
	end
	st.snap.suggestions = Suggest.list(input, st.snap.reg, function(root)
		return if Signals.available(root) then Signals.of(root) else nil
	end, st.dismissed)
end

local function policy_registry(reg, resolve)
	local unknown = false
	local resolved = Spheres.canonical(reg, function(path)
		local real = resolve(path)
		if real == nil then unknown = true end
		return real
	end, true)
	return resolved, unknown
end

local function match_registry(reg, resolve)
	local observed = {}
	local match = Spheres.canonical(reg, function(path)
		local target = resolve(path)
		observed[path] = target or false
		return target
	end)
	return match, observed
end

local function probe_record(st, path, entry, reg, roots, resolve, marker_cache, resolve_marker, old)
	local paths, unknown = {}, false
	local function observe(raw)
		local value = paths[raw]
		if value == nil then
			value = resolve(raw) or false
			paths[raw] = value
			if not value then unknown = true end
		end
		return value or nil
	end
	local cwd = observe(path) or path
	local primary = if entry.primary then observe(entry.primary) or entry.primary else nil
	local fs = st.io.facts_fs or st.io.fs
	local misses = fs.misses
	local facts, marker_paths = Spheres.project_facts(cwd, primary, fs, reg, roots, resolve_marker, true)
	-- A checkout whose files are not read yet: no write counts on this card.
	if fs.misses ~= misses then
		unknown = true
		fs.wait(st.paths_changed)
	end
	local function resolve_derived(array)
		for i, raw in array do
			if raw ~= path and raw ~= entry.primary then array[i] = observe(raw) or raw end
		end
		if array[2] == array[1] then table.remove(array, 2) end
	end
	resolve_derived(facts.project_keys)
	resolve_derived(facts.anchors)
	local markers_pending = false
	for marker, value in marker_paths or {} do
		if marker_cache.values[marker] ~= value then markers_pending = true; break end
	end
	if facts.root_entries then table.sort(facts.root_entries) end
	return record(st, path, entry, facts, paths, marker_paths, unknown, markers_pending, old)
end

-- Resolve paths and markers in batches. Build membership facts outside
-- the view. Always probe the marker signals a person can draft.
local function want(st)
	st.polling = true
	local known, source = st.roots, st.source_reg
	local reg = table.clone(st.view.reg)
	reg.has_remotes = false
	reg.markers = table.clone(reg.markers)
	reg.markers[".obsidian"] = true
	local roots, updates, cursor, match, observed = {}, {}, nil, nil, nil
	if st.paths_changed == nil then
		st.paths_changed = function()
			if states[st.ui] ~= st then return end
			st.next_probe = 0
			st.render()
		end
		st.signals_changed = function()
			if states[st.ui] ~= st then return end
			st.signal_revision += 1
			st.render()
		end
	end
	local function batch()
		if states[st.ui] ~= st then return end
		if known ~= st.roots or source ~= st.source_reg then
			st.polling, st.next_probe = false, 0
			st.render()
			return
		end
		local now, real, markers, requested = st.io.now(), {}, {}, {} :: { Signals.Project }
		local function resolve(path)
			return Store.lookup_path(st.real, path, now, real)
		end
		-- Warm the same resolver for the policy side of the next write.
		if cursor == nil then match, observed = match_registry(source, resolve) end
		local finished = false
		for _ = 1, 24 do
			local path, entry = next(known, cursor)
			cursor = path
			if path == nil then finished = true; break end
			local r = probe_record(st, path, entry, reg, roots, resolve, st.marker_paths, function(marker)
				return Store.lookup_path(st.marker_paths, marker, now, markers)
			end, st.records[path])
			if st.records[path] ~= r then updates[path] = r end
			table.insert(requested, r)
		end
		-- A folder preview can wait for a path of this batch, even if it did not move.
		Store.refresh_paths(st.io, st.real, real, false, st.paths_changed, true, if #real > 0 then function()
			if states[st.ui] == st and (st.sheet and st.sheet.kind == "new" or st.draft and st.draft.folder) then st.render() end
		end else nil)
		Store.refresh_paths(st.io, st.marker_paths, markers, true, st.paths_changed, true)
		Signals.want(requested, st.signals_changed)
		if finished then
			st.polling = false
			local paths_changed = not equal_values(st.match_paths, observed)
			local changed = next(updates) or paths_changed or not equal_keys(st.prepared_markers, reg.markers)
			if changed then
				for path, r in updates do st.records[path] = r end
				if paths_changed then st.match_reg, st.match_paths = match, observed end
				st.prepared_markers = reg.markers
				st.signal_revision += 1
			end
			if changed or st.next_probe == 0 then st.render() end
		else
			tern.timer(0, batch)
		end
	end
	tern.timer(0, batch)
end
-- A finished folder move ends the Undo steps that predate it, once: the
-- list keeps the moves it has seen, so a pane that sees an old move for the
-- first time leaves the newer steps.
function Mode.after_folder_move(_ui)
	update_undo(nil)
end

-- Another page can dismiss or restore a suggestion.
local function refresh_dismissed(st)
	local now, was = Suggest.dismissed(), st.dismissed
	local same = true
	for id in now do same = same and was[id] == true end
	for id in was do same = same and now[id] == true end
	if same then return end
	st.dismissed = now
	if st.snap then suggestions(st) end
end

function Mode.sync(st, ctx)
	refresh_undo()
	refresh_dismissed(st)
	local view = st.source.view(ctx, st.io, st.home)
	st.view, st.reason = view, Mode.reason(view)
	st.discovery = ctx.settings.discovery or "off"
	local projects, evidence, inventory = st.source.projects(ctx, view.reg, st.home, view.effective_text or view.text)
	st.inventory = inventory
	local changed = st.raw == nil
	if changed or st.projects ~= projects or st.evidence ~= evidence or st.entry_changed then
		st.projects, st.evidence, st.entry_changed = projects, evidence, nil
		do
			local raw, roots = known(st, projects, evidence)
			if changed or not equal_array(raw, st.raw, same_card) then
				st.raw, changed = raw, true
			end
			if st.roots == nil or not same_roots(roots, st.roots) then
				for path in st.records do if not roots[path] then st.records[path] = nil end end
				st.roots, changed = roots, true
			end
		end
	end
	local file_changed = st.source_reg ~= view.reg and (st.text ~= view.text or st.file_exists ~= view.exists
		or st.effective_text ~= view.effective_text or st.seed ~= ctx.settings.project_root or st.seed_roots ~= ctx.roots_env
		or st.source_reg == nil or st.source_reg.present ~= view.reg.present)
	if file_changed then
		st.entries = Store.seed_entries(ctx.settings.project_root, ctx.roots_env, st.home)
		st.effective_text = view.effective_text
		st.source_reg, st.seed, st.seed_roots = view.reg, ctx.settings.project_root, ctx.roots_env
		st.match_reg, st.match_paths = match_registry(view.reg, function(path) return st.real.values[path] or nil end)
	end
	if changed or file_changed or st.seen_revision ~= st.signal_revision then
		st.snap = collect(st, view.reg)
		st.seen_revision, st.text, st.file_exists = st.signal_revision, view.text, view.exists
		for i = #st.picks, 1, -1 do
			local id = st.picks[i]
			if st.snap.by_id[id] == nil then pick(st, id, false) end
		end
		suggestions(st)
	end
	if not st.polling and (changed or file_changed or st.next_probe == nil or ctx.now_ms >= st.next_probe) then
		st.next_probe = ctx.now_ms + Store.PATH_MS
		want(st)
	end
	local sheet = st.sheet
	if sheet and sheet.kind == "edit" then
		-- The fields are back with their text, so that warning is over.
		if sheet.unsaved and not st.reason then sheet.unsaved, st.error = nil, nil end
		Mode.rebase(st, sheet)
	elseif sheet and sheet.kind == "new" then
		Mode.check_folder(st, sheet)
	end
	if st.draft and st.draft.folder then
		if st.preview and st.preview.real ~= Mode.draft_folder(st, st.draft.folder) then
			st.preview, st.target_cache = nil, nil
		end
		Mode.check_folder(st, nil)
	end
end

function Mode.open(ctx, source, render, focus, cwd, name, current)
	local ui = ctx.ui
	local st = states[ui]
	if st == nil then
		local seen = tern and tern.kv.get(TOUR_SEEN) == 1
		-- A move that finished while no pane looked (a reload) ends the
		-- steps it made stale before a new pane shows them.
		update_undo(nil)
		st = {
			ui = ui, source = source, home = source.home(), picked = {}, picks = {}, checkouts = {}, undo = Undo.list, folds = {}, more = {}, hidden_open = {}, query = buffer(),
			dismissed = Suggest.dismissed(), io = Store.io(), real = Store.path_cache(), marker_paths = Store.path_cache(),
			records = {}, signal_revision = 0, tour = if seen then nil else 1,
		}
		states[ui] = st
	end
	st.render, st.focus, st.current = render, focus, current
	local path = checkout(cwd, st.home)
	if path then
		clear(st)
		st.entry_path, st.entry_pending, st.entry_changed = path, true, true
	end
	Mode.sync(st, ctx)
	if path then
		for _, id in st.picks do
			local card = st.snap.by_id[id]
			if card then st.folds[card.group] = nil end
		end
	end
	return st
end

local function parse(tree, home)
	return Spheres.read(J.encode(tree), home)
end

local function draft_op(draft)
	if draft == nil then return nil end
	if draft.remove then return { kind = "auto_remove", sphere = draft.remove, add = draft.add } end
	if not draft.target then return nil end
	local add = { kind = "auto_add", sphere = draft.target, add = draft.add }
	return if draft.new then { kind = "batch", ops = { { kind = "create", name = draft.target }, add } } else add
end

local function group_for(facts, reg, home)
	return Spheres.which(facts, reg, home).display or Mode.OTHER
end

-- The board's path answers, except for a typed folder checked separately.
local function snap_resolver(st, folder, real)
	local snap = st.snap
	return function(path)
		if path == folder then return real end
		local known = snap.paths and snap.paths[path]
		if known ~= nil then return known or nil end
		return st.real and st.real.values[path] or nil
	end
end

-- Whether an edit from the file `before` to `after` (both read) moves a
-- card of the board that is not in `named`.
local function moves_unnamed(st, before, after, named, folder, real)
	local resolve = snap_resolver(st, folder, real)
	local from, to = Spheres.canonical(before, resolve), Spheres.canonical(after, resolve)
	for _, card in st.snap.cards do
		if not named[card.id] and group_for(card.facts, from, st.home) ~= group_for(card.facts, to, st.home) then return true end
	end
	return false
end

local function preview_of(st, draft)
	local snap = st.snap
	local out = { draft = draft, snap = snap, count = 0, moves = {}, groups = {}, matches = {}, keys = {} }
	if not draft then return out end
	if draft.folder then
		out.real = Mode.draft_folder(st, draft.folder)
		if out.real == nil then out.pending = true; return out end
		if not out.real then out.error = "Cannot follow the links of this folder."; return out end
	end
	local resolve = snap_resolver(st, draft.folder, out.real)
	local op = draft_op(draft)
	local after
	if op then
		local tree = J.copy(snap.reg.tree) or Spheres.fresh()
		local inverse, why = Edits.apply(tree, op, st.home)
		if inverse then
			after = Spheres.canonical(parse(tree, st.home), resolve)
		elseif why then out.error = why end
	end
	-- Use the same matcher for an unarmed signal and for the committed file.
	local add = draft.add
	local real = if add.kind == "folder" then resolve(add.value) else nil
	if real then add = { kind = "folder", value = real } end
	local probe = {
		home = st.home, spheres = { { name = "match", auto_adds = { add } } }, placements = {},
		has_remotes = add.kind == "remote",
	}
	for _, card in snap.cards do
		if group_for(card.facts, probe, st.home) ~= Mode.OTHER then
			out.matches[card.id] = true
			table.insert(out.keys, card.id)
		end
		if after then
			local group = group_for(card.facts, after, st.home)
			if group ~= card.group then
				out.count += 1
				out.moves[card.id], out.groups[group], out.groups[card.group] = group, true, true
			end
		end
	end
	return out
end

function Mode.preview(st)
	local last = st.preview
	if last and last.draft == st.draft and last.snap == st.snap then return last end
	st.preview = preview_of(st, st.draft)
	return st.preview
end

-- Whether a previewed auto-add moves only what the person named: no
-- project, or only `origin` (the card the signal came from) and the picks.
-- Anything else is a surprise that keeps the draft and its count.
local function only_named(st, preview, origin)
	if preview.error then return false end
	for id in preview.moves do
		if id ~= origin and not st.picked[id] then return false end
	end
	return true
end

function Mode.targets(st)
	local snap, draft = st.snap, st.draft
	local last = st.target_cache
	if last and last.snap == snap and last.draft == draft then return last.value end
	local out, scores = {}, {}
	st.target_cache = { snap = snap, draft = draft, value = out }
	if draft and draft.remove then return out end
	local data = if draft then Mode.preview(st).keys else st.picks
	local current, pinned, other_pinned, orgs, markers, score = nil, false, true, {}, {}, 0
	local function shared(card, build)
		local sig = card.signals
		if not sig then return end
		for _, o in sig.orgs do
			if build then orgs[o] = true elseif orgs[o] then score += 1 end
		end
		for _, m in sig.markers do
			if build then markers[m] = true elseif markers[m] then score += 1 end
		end
	end
	for i, id in data do
		local card = snap.by_id[id]
		if i == 1 then current = card.group elseif current ~= card.group then current = nil end
		pinned = pinned or card.pin ~= nil
		other_pinned = other_pinned and card.pin ~= nil
		shared(card, true)
	end
	if not draft and pinned then table.insert(out, { key = Mode.AUTO, label = "Auto", icon = "wand", lead = true }) end
	for at, sphere in snap.reg.spheres do
		local name = sphere.name
		score = 0
		for _, card in snap.members[name] or {} do shared(card, false) end
		table.insert(scores, { name = name, score = score, at = at })
	end
	table.sort(scores, function(a, b) return if a.score == b.score then a.at < b.at else a.score > b.score end)
	for _, r in scores do
		local armed = draft ~= nil and not draft.new and draft.target == r.name
		table.insert(out, { key = r.name, label = r.name, sphere = true, lead = armed, current = not draft and current == r.name })
	end
	if not draft then table.insert(out, { key = Mode.OTHER, label = "Other", current = current == Mode.OTHER and other_pinned }) end
	table.insert(out, {
		key = Mode.NEW, label = if draft and draft.new then draft.target else "New", icon = "plus", lead = draft and draft.new,
	})
	return out
end

function Mode.choices(st)
	local out, current, q = {}, nil, string.lower(st.sheet.field.text)
	for _, t in Mode.targets(st) do
		if string.find(string.lower(t.label), q, 1, true) then
			if t.current then current = t else table.insert(out, t) end
		end
	end
	if current then table.insert(out, current) end
	return out
end

local function hit_id(hit)
	return (hit.sphere or "") .. "|" .. hit.add.kind .. "|" .. hit.add.value
end

function Mode.card_signals(st, card)
	if card.hits then return card.hits end
	local out, seen = {}, {}
	local function add(signal, sphere, wins)
		local hit = { add = signal, sphere = sphere, wins = wins }
		hit.id = hit_id(hit)
		if not seen[hit.id] then table.insert(out, hit); seen[hit.id] = true end
	end
	local explained = Spheres.explain(card.facts, st.snap.match or st.snap.reg, st.home)
	for order = 1, 3 do
		for _, h in explained do
			local rank = if h.winning then 1 elseif h.sphere == card.group then 2 else 3
			if h.value and rank == order then
				local signal = { kind = h.kind, value = h.value }
				seen[hit_id({ add = signal })] = true
				local raw, resolved
				if h.kind == "folder" or h.kind == "projects_folder" then
					for i, sphere in st.snap.reg.spheres do
						if sphere.name == h.sphere then
							raw = sphere
							resolved = (st.snap.match or st.snap.reg).spheres[i]
							break
						end
					end
				end
				if raw and h.kind == "folder" then
					local winning = h.winning
					for i, item in resolved.auto_adds do
						if item.kind == "folder" and item.value == h.value then
							add(raw.auto_adds[i], h.sphere, winning)
							winning = false
						end
					end
				else
					if raw then signal.value = Spheres.projects_folder(raw, st.home) end
					add(signal, h.sphere, h.winning)
				end
			end
		end
	end
	add({ kind = "folder", value = Spheres.norm(card.key, st.home) })
	local sig = card.signals
	if sig then
		for _, org in sig.orgs do add({ kind = "remote", value = org }) end
		for _, marker in sig.markers do
			if marker == ".obsidian" then add({ kind = "marker", value = marker }) end
		end
		if sig.kata then add({ kind = "marker", value = "kata:" .. sig.kata }) end
	end
	card.hits = out
	return out
end

local function err(st, control, text)
	st.error = { control = control, text = text }
	st.error_seq = (st.error_seq or 0) + 1
end

-- A new Undo step: `op` is this VM's inverse; kv keeps `changes` (or the
-- dismissed suggestion) for a reload and the other panes.
local function push(item)
	Undo.n += 1
	local now = now_ms()
	local id = string.format("%x-%x-%06x", math.floor(now), Undo.n, math.random(0, 0xffffff))
	local row = J.obj()
	J.set(row, "id", id)
	J.set(row, "at", J.num(now))
	J.set(row, "label", item.label)
	if item.dismiss then
		J.set(row, "dismiss", item.dismiss)
		if item.previous then J.set(row, "previous", true) end
	else
		if item.changes then J.set(row, "changes", Edits.encode_changes(item.changes)) end
		if item.rename then J.set(row, "rename", J.arr({ item.rename[1], item.rename[2] })) end
		-- A step too large to keep stays this VM's own until a reload.
		if #J.encode(row) > UNDO_BYTES then J.del(row, "changes") end
		Undo.ops[id] = item.op
	end
	undo_op({ kind = "push", id = id, row = { id = id, at = now, json = row } })
end

local function pop(id)
	Undo.ops[id] = nil
	undo_op({ kind = "remove", id = id })
end

local function unknown_project(p)
	return { id = p.id, root = p.root, key = p.key, identity_incomplete = true, incomplete = true,
		facts = { anchors = {}, project_keys = {} } }
end

-- Ask whether the edit could lift a deny without trusting any cached match.
local function can_lift(st, before, after)
	local incomplete = st.inventory and #st.inventory.gaps > 0
	local first = st.snap.projects[1] or (if incomplete then { id = "inventory", root = st.home, key = st.home } else nil)
	-- With no project at all, the check still has the folders of the project entries.
	return Access.opened(before, after, if first then { unknown_project(first) } else {}, st.home, true).status ~= "safe"
end

local PREFLIGHT_MS = 2500
local PREFLIGHT_CHECKOUTS = 64
local PREFLIGHT_PATHS = 256

-- Whether an edit compares its projects with the placement keys of the file.
-- An Undo step (restore) can.
local function checks_placements(op)
	if op.kind == "batch" then
		for _, step in op.ops do if checks_placements(step) then return true end end
		return false
	end
	return op.kind == "place" or op.kind == "auto" or op.kind == "delete" or op.kind == "restore"
end

-- Use private caches: neither a previous render nor a probe that happened
-- to be in flight when the person pressed the control proves freshness.
local function prepare(st, request, deadline, done)
	local sample = { bytes = request.bytes, after_bytes = J.encode(request.after.tree), known = request.known,
		real = Store.path_cache(), markers = Store.path_cache(), signals = Signals.new(tern), records = {}, marker_kinds = {} }
	local finished = false
	local function deliver(timed_out)
		if finished or states[st.ui] ~= st then return end
		finished, sample.timed_out = true, timed_out or st.io.now() >= deadline
		done(sample)
	end
	if st.io.now() >= deadline then deliver(true); return end
	tern.timer(deadline - st.io.now(), function() deliver(true) end)
	local function refresh(cache, paths, markers, complete)
		local first = 1
		local function batch()
			if finished or states[st.ui] ~= st then return end
			if st.io.now() >= deadline then deliver(true); return end
			if first > #paths then complete(); return end
			local last = math.min(first + PREFLIGHT_PATHS - 1, #paths)
			local chunk = if first == 1 and last == #paths then paths else table.move(paths, first, last, 1, {})
			first = last + 1
			Store.refresh_paths(st.io, cache, chunk, markers, nil, nil, function()
				if first > #paths then batch() else tern.timer(0, batch) end
			end)
		end
		batch()
	end
	tern.timer(0, function()
		if finished or states[st.ui] ~= st then return end
		local now = st.io.now()
		local function want(cache, pending, path, limit)
			if #pending < (limit or PREFLIGHT_PATHS) then Store.lookup_path(cache, path, now, pending) end
			return cache.values[path] or nil
		end
		local reg = table.clone(request.before)
		reg.has_remotes, reg.markers = false, sample.marker_kinds
		local need_signals = request.before.has_remotes or request.after.has_remotes
		local checkout_paths, seen, paths = {}, {}, {}
		-- A placement edit must check every possible alias. Read the keys in
		-- batches instead of counting them against the optional path budget.
		-- Other edits leave them alone: one can be in a mount that stands still.
		for path in request.extra do Store.lookup_path(sample.real, path, now, paths) end
		if request.placements and next(request.extra) ~= nil then
			for path in request.before.placements do Store.lookup_path(sample.real, path, now, paths) end
		end
		local limit = #paths + PREFLIGHT_PATHS
		local function resolve(path) return want(sample.real, paths, path, limit) end
		for _, policy in if request.checkouts then { request.before, request.after } else {} do
			Spheres.canonical(policy, resolve, true)
			for marker in policy.markers do
				reg.markers[marker] = true
				if string.sub(marker, 1, 5) == "kata:" then need_signals = true end
			end
		end
		if request.checkouts then
			local function include(path)
				local entry = sample.known[path]
				if not entry or seen[path] or #checkout_paths >= PREFLIGHT_CHECKOUTS then return end
				seen[path] = true
				table.insert(checkout_paths, path)
				resolve(path)
				if entry.primary then resolve(entry.primary) end
			end
			for _, id in st.picks do
				local card = st.snap.by_id[id]
				if card then include(card.path) end
			end
			for _, card in st.snap.cards do include(card.path) end
			for path in sample.known do
				if #checkout_paths >= PREFLIGHT_CHECKOUTS then break end
				include(path)
			end
		end
		local function scan(gather, complete)
			local roots, pos = {}, 1
			local function batch()
				if finished or states[st.ui] ~= st then return end
				for i = pos, math.min(#checkout_paths, pos + 15) do
					local path = checkout_paths[i]
					local rec = probe_record(st, path, sample.known[path], reg, roots, gather.real, sample.markers, gather.marker)
					sample.records[path] = rec
					pos += 1
				end
				if pos <= #checkout_paths then tern.timer(0, batch) else complete() end
			end
			tern.timer(0, batch)
		end
		refresh(sample.real, paths, false, function()
			local derived, markers = {}, {}
			if request.create_path then
				-- The strict lookup tests existence. A file has a path but
				-- no "/."; a folder that does not exist yet is allowed.
				Store.lookup_path(sample.markers, request.create_path, now, markers)
				Store.lookup_path(sample.markers, request.create_path .. "/.", now, markers)
			end
			scan({ real = function(path) return want(sample.real, derived, path) end,
				marker = function(path) return want(sample.markers, markers, path) end }, function()
				refresh(sample.real, derived, false, function()
					refresh(sample.markers, markers, true, function()
						scan({ real = function(path) return sample.real.values[path] or nil end,
							marker = function(path) return sample.markers.values[path] or nil end }, function()
							local roots = {}
							if need_signals then
								for _, rec in sample.records do table.insert(roots, rec) end
							end
							sample.signals.want(roots, nil, function() deliver(false) end)
						end)
					end)
				end)
			end)
		end)
	end)
end

local function access_projects(st, before, after, sample, now, resolve)
	local out = {}
	local need_remotes = before.has_remotes or after.has_remotes
	local need_markers, need_kata = false, false
	for _, reg in { before, after } do
		for marker in reg.markers do
			if string.sub(marker, 1, 5) == "kata:" then need_kata = true else need_markers = true end
		end
	end
	for i, p in st.snap.projects do
		local rec = sample.records[p.path]
		if not rec or sample.timed_out then out[i] = unknown_project(p); continue end
		local identity_unknown = rec.path_unknown
		for path, value in rec.paths do
			if resolve(path) ~= value then identity_unknown = true; break end
		end
		local markers_unknown = identity_unknown or rec.markers_pending
		if need_markers then
			for path, value in rec.marker_paths or {} do
				if cache_value(sample.markers, path, now) ~= value then markers_unknown = true; break end
			end
		end
		local sig = if not identity_unknown and sample.signals.complete(rec.root) then sample.signals.of(rec.root) else nil
		rec = table.clone(rec)
		rec.identity_incomplete = identity_unknown
		rec.incomplete = identity_unknown or (need_markers and markers_unknown) or ((need_remotes or need_kata) and not sig)
		rec.facts = table.clone(rec.facts)
		rec.facts.remotes = if sig then sig.remotes else nil
		rec.facts.kata_project = if sig then sig.kata else nil
		if markers_unknown then rec.facts.root_entries = nil end
		out[i] = rec
	end
	return out
end

local function same_access(a, b)
	if a.status ~= b.status or not equal_array(a.unknown, b.unknown, function(x, y)
		return x.root == y.root and equal_array(x.lists, y.lists, function(m, n)
			return m.list == n.list and equal_array(m.patterns, n.patterns)
		end)
	end) then return false end
	return equal_array(a.lists, b.lists, function(x, y)
		return x.list == y.list and equal_array(x.items, y.items, function(m, n)
			return m.text == n.text and m.uncertain == n.uncertain and equal_array(m.keys, n.keys)
		end)
	end)
end

-- Runs the commits that leaves queued while a write ran (set below).
local flush_leaves
local find_logos

local function draft(st, d)
	clear(st)
	if d.add.kind == "folder" and not d.remove and not d.origin then d.folder = d.add.value end
	st.draft = d
end

-- What a close wrote leaves the fields of a sheet that stays for text typed
-- while the write ran.
local function settle(st, sheet, op)
	for _, step in if op.kind == "batch" then op.ops else { op } do
		local buf = if step.kind == "list_item" then sheet.items[step.list] else nil
		if buf and trim(buf.text) == step.item then Text.set(buf, "") end
	end
	local add = Mode.typed_add(sheet.auto.text, st.home)
	if add and st.draft and same(st.draft.add, add) then Text.set(sheet.auto, "") end
end

-- A write starts. A queued one keeps the error that another field still has.
local function start(st, control)
	st.busy = control
	if st.error and st.error.control == control then st.error = nil end
end

-- Recompute access for every CAS attempt, including after an approval.
local function apply(st, job, confirmed)
	if st.reason then err(st, job.control, st.reason); return end
	local guard = st.source.write_guard
	local held = guard and guard()
	if held then err(st, job.control, held); return end
	start(st, job.control)
	local prepared, inverse, ask, request
	local link_input, link_result, edited, diverted
	local deadline = st.io.now() + PREFLIGHT_MS
	local attempt
	local function change(tree)
		inverse, ask, request, link_input, edited, diverted = nil, nil, nil, nil, nil, nil
		local held_now = guard and guard()
		if held_now then return held_now end
		if st.current then Mode.sync(st, st.current()) end
		if job.step then
			-- A folder move can end this step during approval or a retry.
			-- A newer step above it does not prevent this Undo.
			update_undo(nil)
			if Undo.pending then return "Cannot read the Undo steps." end
			local live = false
			for _, step in st.undo do
				if step.id == job.step then live = true; break end
			end
			if not live then return "This edit is no longer in the Undo list." end
		end
		local bytes = J.encode(tree)
		local before = Spheres.read(bytes, st.home)
		local invalid = before.problems[1]
		if invalid then return "The spheres file has an invalid value at " .. invalid.at end
		local sample = if prepared and prepared.bytes == bytes and prepared.known == st.roots then prepared else nil
		prepared = nil -- A CAS retry needs a new sample, even with the same file text.
		local now, extra = st.io.now(), {}
		-- The answer for a path: false when it leads nowhere, nil when none is in.
		local function answer(path)
			extra[path] = true
			if sample then return if sample.timed_out then nil else cache_value(sample.real, path, now) end
			return cache_value(st.real, path, now)
		end
		local function resolve(path) return answer(path) or nil end
		local why
		inverse, why = Edits.apply(tree, job.op, st.home, answer, st.source.standalone)
		local after = if inverse then parse(tree, st.home) else before
		if inverse and (Spheres.has_link_graph(before.tree) or Spheres.has_link_graph(tree)) then
			local next_bytes = J.encode(tree)
			if not link_result or link_result.before_bytes ~= bytes or link_result.after_bytes ~= next_bytes then
				link_input = { before_bytes = bytes, after_bytes = next_bytes }
				return "Resolve the linked spheres first"
			end
			if link_result.error then return link_result.error end
			before, after = Spheres.read(link_result.result.before, st.home), Spheres.read(link_result.result.after, st.home)
			inverse = Edits.published_undo(J.decode(next_bytes), after.tree, inverse, link_result.result.linked)
		end
		if inverse and sample and job.create_path then
			local exists = cache_value(sample.markers, job.create_path, now)
			local directory = cache_value(sample.markers, job.create_path .. "/.", now)
			if exists == nil or directory == nil then return "The folder check did not finish. Try again." end
			if exists and not directory then return "That is a file, not a folder." end
		end
		if inverse then edited = { before.tree, after.tree } end
		-- An auto-add that applies without its draft rechecks, on every
		-- attempt, that the file it changes moves only what was named.
		if inverse and job.named then
			-- A folder typed on the sheet need not occur anywhere on the
			-- board. Include it in the same fresh check as a projects folder.
			local folder = job.folder
			local real = folder and answer(folder)
			if folder and sample and not real then
				return if real == false then "Cannot follow the links of this folder." else "The folder check did not finish. Try again."
			end
			if (not folder or sample) and ((folder and not Mode.folder_board_known(st, now, folder))
				or moves_unnamed(st, before, after, job.named, folder, real)) then
				-- Let the draft use the fresh answer unless another check has started.
				if folder and not st.real.pending[folder] and (st.real.until_at[folder] or 0) <= sample.real.until_at[folder] then
					st.real.values[folder], st.real.until_at[folder] = real, sample.real.until_at[folder]
					if st.snap.paths[folder] ~= nil or st.roots[folder] then st.next_probe = 0 end
				end
				diverted = true
				return "This auto-add moves other projects"
			end
		end
		local risky = inverse ~= nil and can_lift(st, before, after)
		if (not sample and (risky or next(extra) ~= nil))
			or (risky and sample and not sample.timed_out and sample.after_bytes ~= J.encode(after.tree)) then
			-- With no result yet, only the edit's own paths: a risky result asks again for the access facts.
			request = { bytes = bytes, known = st.roots, before = before, after = after, extra = extra, checkouts = risky,
				placements = checks_placements(job.op), create_path = job.create_path }
			return "This change needs fresh project facts"
		end
		if not inverse then return why end
		if not risky then return nil end
		local canonical_before, before_unknown = policy_registry(before, resolve)
		local canonical_after, after_unknown = policy_registry(after, resolve)
		local projects = access_projects(st, canonical_before, canonical_after, sample, now, resolve)
		local incomplete = st.inventory and #st.inventory.gaps > 0
		if incomplete then
			table.insert(projects, unknown_project({ id = "inventory", root = "Other projects on this host", key = "inventory" }))
		end
		local result = Access.opened(canonical_before, canonical_after, projects, st.home, before_unknown or after_unknown)
		if result.status ~= "safe" and not (confirmed and same_access(confirmed.result, result)) then
			ask = { result = result, job = job, kind = "confirm" }
			return "This change needs approval"
		end
		return nil
	end
	local function complete(ok, why)
		if link_input then
			local input = link_input
			Store.preview_links(st.io, input.before_bytes, input.after_bytes, function(result, failure)
				input.result, input.error = result, failure
				link_result = input
				tern.timer(0, attempt)
			end, job.rename)
			return
		end
		if request then
			prepare(st, request, deadline, function(sample)
				prepared = sample
				tern.timer(0, attempt)
			end)
			return
		end
		st.busy = nil
		if job.closing then job.back.left = nil end
		if diverted then
			job.divert()
		elseif ask then
			st.sheet = ask
			if job.back then job.back.focus = nil end
		elseif not ok then
			st.sheet = job.back
			-- A second close with the same text drops what this write refused.
			if job.refuse then job.back.refused = job.refuse end
			err(st, job.control, why or "Cannot write the spheres file")
		else
			if job.control == "undo" then
				pop(job.step)
			elseif inverse then
				push({ op = inverse, label = job.label, rename = if job.rename then { job.rename[2], job.rename[1] } else nil,
					changes = if edited then Edits.diff(edited[1], edited[2]) else nil })
			end
			-- A control of the sphere's sheet keeps the sheet open: it shows
			-- the file, and Undo sits in its foot.
			local typed_since = job.closing and job.back.typed
			st.sheet = if job.keep or typed_since then job.back else nil
			-- Only now: a refused write or a closed question leaves no draft behind the sheet.
			if job.draft then draft(st, job.draft) end
			if typed_since then settle(st, job.back, job.op) end
			-- Compare queued leaves with the value just written. The old
			-- folder or logo typed again during the write is a new edit.
			if edited and st.sheet and st.sheet.kind == "edit" then
				local base
				for _, step in if job.op.kind == "batch" then job.op.ops else { job.op } do
					if step.kind == "folder" or step.kind == "logo" then
						base = base or table.clone(st.sheet.base)
						base[if step.kind == "folder" then "projects_folder" else "logo"] = step.path
					end
				end
				if base then st.sheet.base = base end
			end
			-- The field takes text while the write runs: only what was sent goes.
			if job.typed and job.typed.text == job.sent then Text.set(job.typed, "") end
			if job.back and job.back.field and not st.sheet then st.focus("main.app") end
			if job.clear then clear(st) end
			if job.rename then
				local from, to = job.rename[1], job.rename[2]
				if st.renamed then st.renamed(from, to) end
				st.folds[to], st.folds[from] = st.folds[from], nil
				st.more[to], st.more[from] = st.more[from], nil
				local d = st.draft
				if d then
					if d.target == from then d.target = to end
					if d.remove == from then d.remove = to end
				end
				local sheet = job.back
				if sheet and sheet.kind == "edit" and sheet.name == from then
					sheet.name = to
					-- The old name typed again since the write began is a new draft.
					if sheet.field.text == from and (sheet.field.edits or 0) == job.name_edits then Text.set(sheet.field, to) end
				end
			end
		end
		if states[st.ui] == st then
			flush_leaves(st)
			st.render()
		end
	end
	function attempt()
		if states[st.ui] == st then Store.change(st.io, st.entries, st.home, change, complete, job.rename) end
	end
	attempt()
end

local function write(st, job, confirmed)
	if st.reason then err(st, job.control, st.reason); return end
	-- A job that comes back from its question keeps the count of its first start.
	if job.rename and job.back and job.name_edits == nil then job.name_edits = job.back.field.edits or 0 end
	if not st.authorize then apply(st, job, confirmed); return end
	start(st, job.control)
	st.authorize(function(status)
		if states[st.ui] ~= st then return end
		st.busy = nil
		if status == "ready" and not st.reason then
			apply(st, job, confirmed)
		else
			err(st, job.control, if status == "ready" then st.reason else status)
			flush_leaves(st)
			st.render()
		end
	end)
end

local function form(st, sheet, field)
	st.sheet = sheet
	if field then st.focus(FIELD .. field) end
end

-- The sheet of a new sphere: its name, and the folder its projects are in. The
-- folder starts as the projects folder this Simul knows (the setting, else
-- SIMUL_ROOTS), else, for the first sphere, as the one that holds the most of
-- the projects. Never the home folder: it would hold every project.
local function new_sheet(st)
	local tree, folder = st.snap.reg.tree or Spheres.fresh(), nil
	for _, seed in st.entries or {} do
		local path = Spheres.norm(J.get(seed, "projects_folder"), st.home)
		if path and Spheres.find_projects_folder(tree, path, st.home) == nil then folder = path; break end
	end
	if folder == nil and #st.snap.reg.spheres == 0 then
		local held, most = {}, 1
		for _, card in st.snap.cards do
			local path = Spheres.norm(card.root, st.home)
			local parent = path and string.match(path, "^(.+)/[^/]+$")
			if parent == nil or parent == st.home then continue end
			held[parent] = (held[parent] or 0) + 1
			if held[parent] > most then folder, most = parent, held[parent] end
		end
	end
	return { kind = "new", field = buffer(), folder = buffer(folder and Spheres.short(folder, st.home)) }
end

-- A reason of Store.valid_folder as a sentence.
local function sentence(why)
	return string.upper(string.sub(why, 1, 1)) .. string.sub(why, 2) .. "."
end

-- The edits that make the sphere of that sheet; nil, and why, for a folder
-- that no sphere can have.
local function new_ops(st, sheet, name)
	local ops = { { kind = "create", name = name } }
	local folder = trim(sheet.folder.text)
	if folder ~= "" then
		local path, why = Store.valid_folder(folder, st.home)
		if path == nil then return nil, sentence(why) end
		table.insert(ops, { kind = "folder", sphere = name, path = path })
	end
	return ops
end

-- The edits that move the picks.
local function place_picks(st, to, ops)
	local seen = {}
	for _, id in st.picks do
		local card = st.snap.by_id[id]
		if card == nil then continue end
		local pair = card.root .. "\0" .. (card.primary or "")
		if seen[pair] then continue end
		if to == Mode.AUTO then
			if card.pin ~= nil then table.insert(ops, { kind = "auto", root = card.root, primary = card.primary }) end
		else
			table.insert(ops, { kind = "place", root = card.root, primary = card.primary, to = if to == Mode.OTHER then nil else to })
		end
		seen[pair] = true
	end
	return ops
end

-- The typed folder of a New sphere sheet as a normal path; nil for none or
-- one that is not valid.
function Mode.new_folder(st, sheet)
	local folder = Store.valid_folder(sheet.folder.text, st.home)
	return if folder then Spheres.norm(folder, st.home) else nil
end

-- Create checks the home folder and other projects folders. A placement
-- or a more specific folder auto-add can also keep a card out of the count.
local function compared_folders(st, path)
	local paths = {}
	if path then
		table.insert(paths, path)
		table.insert(paths, st.home)
		for _, sphere in st.snap.reg.spheres do
			local folder = Spheres.projects_folder(sphere, st.home)
			if folder then table.insert(paths, folder) end
			for _, add in sphere.auto_adds do
				if add.kind == "folder" then table.insert(paths, add.value) end
			end
		end
	end
	for key in st.snap.reg.placements do table.insert(paths, key) end
	return paths
end

-- A preview can resolve its own folder before the board follows a
-- checkout link, or while the board still shows the previous target.
function Mode.folder_board_known(st, now, draft)
	if st.inventory and st.inventory.unread then return false end
	if draft then
		-- An auto-add counts changes from the groups on the board, so
		-- even a fresh target needs the board to have caught up with it.
		for _, path in compared_folders(st, draft) do
			local target = st.snap.paths[path]
			if target ~= nil and cache_value(st.real, path, now) ~= target then return false end
		end
	end
	for _, card in st.snap.cards do
		if card.path_unknown then return false end
		for raw, target in card.paths do
			if cache_value(st.real, raw, now) ~= target then return false end
		end
	end
	return true
end

function Mode.draft_folder(st, folder)
	local now = st.io.now()
	local real = cache_value(st.real, folder, now)
	if real and not Mode.folder_board_known(st, now, folder) then return nil end
	return real
end

-- Follows the links of those folders in the background, for the count. One
-- check runs at a time: the draw after its reply asks for newer text. The
-- answers are kept by path, so a late one never counts for another folder.
function Mode.check_folder(st, sheet)
	if st.folder_check or sheet and not sheet.folder then return end
	local path = if sheet then Mode.new_folder(st, sheet) else st.draft.folder
	if not path and (#st.picks == 0 or trim(sheet.folder.text) ~= "") then return end
	local now, batch, retry = st.io.now(), {}, st.folder_retry
	if retry and retry.path == path and now < retry.at then return end
	for _, at in compared_folders(st, path) do Store.lookup_path(st.real, at, now, batch) end
	if #batch == 0 then return end
	st.folder_check = true
	tern.timer(0, function()
		if states[st.ui] ~= st then return end
		Store.refresh_paths(st.io, st.real, batch, false, nil, nil, function()
			st.folder_check, st.folder_retry = nil, nil
			if states[st.ui] ~= st then return end
			local at = st.io.now()
			for _, asked in batch do
				local value = cache_value(st.real, asked, at)
				if value ~= nil and (st.snap.paths[asked] ~= nil or st.roots[asked]) then
					-- This check can finish before the board asks for the same path.
					st.next_probe = 0
				end
				if value == nil then
					-- No answer: wait, or each draw would start the check again.
					-- An answer that expired meanwhile is not in the batch: the
					-- next draw asks for it at once.
					st.folder_retry = { path = path, at = at + Store.RETRY_MS }
				end
			end
			if st.sheet and st.sheet.kind == "new" or st.draft and st.draft.folder or st.next_probe == 0 then st.render() end
		end)
	end)
end

-- A person changed the text of a field.
function Mode.text_changed(st, buf)
	local sheet = st.sheet
	if not sheet then return end
	sheet.typed = true
	buf.edits = (buf.edits or 0) + 1
	if sheet.kind == "new" and buf == sheet.folder then Mode.check_folder(st, sheet) end
end

-- How many projects of the board the open New sphere sheet brings into the
-- sphere, by its folder and as picks, and why the folder cannot be used. One
-- that another sphere takes stays there. No count while the links of a
-- compared folder are not followed yet, or their answers have expired.
function Mode.joins(st, sheet)
	local text, last = trim(sheet.folder.text) .. "\0" .. table.concat(st.picks, "\0"), sheet.joined
	local path, real = Mode.new_folder(st, sheet), {}
	if path or #st.picks > 0 and trim(sheet.folder.text) == "" then
		local now = st.io.now()
		if not Mode.folder_board_known(st, now) then return nil, nil end
		for _, at in compared_folders(st, path) do
			local value = cache_value(st.real, at, now)
			if value == nil then return nil, nil end
			real[at] = value
		end
	end
	if last and last.text == text and last.snap == st.snap and equal_values(last.real, real) then return last.count, last.why end
	local out = { text = text, snap = st.snap, real = real, count = 0 }
	sheet.joined = out
	if text == "\0" then return 0, nil end
	local tree = J.copy(st.snap.reg.tree) or Spheres.fresh()
	-- A name no sphere has: the typed one can be half written.
	local name = Spheres.free_name("new", st.snap.names)
	local ops, why = new_ops(st, sheet, name)
	local inverse
	-- Picks can add placements while the batch runs. Their new keys
	-- already use the path on disk; the file's keys have answers above.
	local function resolve(at)
		return if real[at] == nil then at else real[at]
	end
	-- As the write does: a placement can name a project through a link.
	if ops then
		inverse, why = Edits.apply(tree, { kind = "batch", ops = place_picks(st, name, ops) }, st.home, resolve)
	end
	if not inverse then
		out.why = why
		return 0, why
	end
	local after = Spheres.canonical(parse(tree, st.home), resolve)
	for _, card in st.snap.cards do
		if group_for(card.facts, after, st.home) == name then out.count += 1 end
	end
	return out.count, nil
end

-- `with`: the edits that make a new sphere, before the picks move to it.
local function move(st, to, create, with, create_path)
	local ops = with or {}
	if create and not with then table.insert(ops, { kind = "create", name = create }) end
	place_picks(st, to, ops)
	if #ops == 0 then return end
	local verb = if create then "Create" elseif to == Mode.AUTO then "Auto" else "Move"
	write(st, {
		op = { kind = "batch", ops = ops }, verb = verb, label = if to == Mode.AUTO then "Auto" else "Move to " .. Mode.label(to),
		control = if create then "create" else "to:" .. to, back = st.sheet, clear = true, create_path = create_path,
	})
end

local function set_suggestion(st, sug)
	draft(st, { add = sug.add, suggestion = sug.id, target = sug.sphere or sug.name, new = sug.sphere == nil and sug.name ~= nil })
end

-- `named`: with no draft shown, the cards the auto-add may move; a write
-- that would move another keeps the draft for its count instead.
local function apply_draft(st, control, named)
	local op = draft_op(st.draft)
	if not op then return end
	if st.draft.folder and not Mode.draft_folder(st, st.draft.folder) then return end
	local verb = if st.draft.remove then "Remove" else "Auto-add"
	-- A diverted write leaves the draft on the board, with its count.
	write(st, { op = op, verb = verb, label = verb .. " " .. Mode.signal_text(st.draft.add, st.home), control = control, clear = true,
		named = named, divert = function() end })
end

-- The cards a gesture names: the picks, and the card a signal came from.
local function named_cards(st, origin)
	local named = table.clone(st.picked)
	if origin then named[origin] = true end
	return named
end

-- A sphere chosen for a card's signal names the whole change when the
-- auto-add moves no project but that card: it applies at once, with Undo.
local function apply_named(st, control)
	local d = st.draft
	if d and d.origin and d.target and not d.remove and only_named(st, Mode.preview(st), d.origin) then
		apply_draft(st, control, named_cards(st, d.origin))
	end
end

local function select_target(st, value)
	if value == Mode.TARGETS then
		form(st, { kind = "targets", field = buffer() }, "field")
		return
	end
	local d = st.draft
	if d and d.remove then return end
	if value == Mode.NEW then
		local card = st.snap.by_id[st.picks[1]]
		local proposal
		if d then
			local add = d.add
			proposal = if add.kind == "remote" then string.match(add.value, "/([^/]+)/%*$")
				elseif add.kind == "marker" then string.match(add.value, "^kata:(.+)$") or string.gsub(add.value, "^%.", "")
				else string.match(add.value, "([^/]+)$")
		elseif card then proposal = card.project.name end
		form(st, { kind = "new", field = buffer(if proposal then Edits.proposal(proposal, st.snap.reg) else nil), aim = d ~= nil }, "field")
	elseif st.snap.names[value] ~= nil or (not d and (value == Mode.OTHER or value == Mode.AUTO)) then
		if d then
			if st.sheet and st.sheet.kind == "targets" then st.sheet = nil; st.focus("main.app") end
			local next_draft = table.clone(d)
			next_draft.target, next_draft.new = value, nil
			st.draft = next_draft
			apply_named(st, "to:" .. value)
		else move(st, value) end
	end
end


-- What a person typed for an auto-add: a folder (~/… or /…), a Git remote
-- (host/owner/*; host/owner gets its /*) or a marker (.obsidian, kata:NAME).
function Mode.typed_add(text, home)
	local typed = trim(text)
	if typed == "" then return nil, nil end
	local first = string.sub(typed, 1, 1)
	if first == "/" or first == "~" then
		local path, why = Store.valid_folder(typed, home)
		if why then return nil, sentence(why) end
		return { kind = "folder", value = Spheres.norm(path, home) }, nil
	end
	if string.find(typed, "/", 1, true) and string.sub(typed, 1, 5) ~= "kata:" then
		if string.match(typed, "^[^/]+/[^/]+$") then typed ..= "/*" end
		if not Edits.valid_remote_pattern(typed) then return nil, "A Git remote is host/owner/*, such as github.com/acme/*." end
		return { kind = "remote", value = typed }, nil
	end
	if Spheres.auto_add_value("marker", typed, home) == nil then
		return nil, "A marker is a file or folder in the project, such as .obsidian, or kata:NAME."
	end
	return { kind = "marker", value = typed }, nil
end

local function list_modes(sphere)
	local modes = {}
	for _, list in sphere.allow do modes[list] = "allow" end
	for _, list in sphere.deny do modes[list] = "deny" end
	return modes
end

local function edit_sheet(base)
	return { kind = "edit", name = base.name, base = base, field = buffer(base.name), folder = buffer(base.projects_folder),
		logo = buffer(base.logo), auto = buffer(), items = {}, also = table.clone(base.also_use), bundles = table.clone(base.bundles),
		modes = list_modes(base), discover = base.discover or "default" }
end

local function link_sheet(st, sheet)
	local link = J.get(Spheres.based_on(st.snap.reg.tree), sheet.name)
	sheet.link = if J.get(link, "detached") ~= true and type(J.get(link, "child_id")) == "string" then J.copy(link) else nil
	sheet.template = if J.get(link, "detached") ~= true then J.get(link, "sphere") else nil
end

-- The open sheet shows the file: each control writes on its own gesture,
-- and the next read of the file gives the sheet its values.
function Mode.rebase(st, sheet)
	if st.save_draft then return end
	local fresh = st.snap.names[sheet.name]
	if fresh == nil or fresh == sheet.base then return end
	local old = sheet.base
	sheet.base = fresh
	if sheet.folder.text == (old.projects_folder or "") then Text.set(sheet.folder, fresh.projects_folder or "") end
	if sheet.logo.text == (old.logo or "") then Text.set(sheet.logo, fresh.logo or "") end
	sheet.also, sheet.bundles = table.clone(fresh.also_use), table.clone(fresh.bundles)
	sheet.modes, sheet.discover = list_modes(fresh), fresh.discover or "default"
	link_sheet(st, sheet)
	if not st.reason and (sheet.search == nil or fresh.projects_folder ~= sheet.searched) then find_logos(st, sheet) end
end

-- The typing buffer of a sheet field: `field`, `logo`, `folder`, `auto` or `item:LIST`.
local function sheet_buf(sheet, focus)
	local list = string.match(focus, "^item:(.+)$")
	if list == nil then return sheet[focus] end
	local buf = sheet.items[list]
	if buf == nil then
		buf = buffer()
		sheet.items[list] = buf
	end
	return buf
end

local function field_path(focus)
	local list = string.match(focus, "^item:(.+)$")
	return FIELD .. (if list then "list-" .. Mode.segment(list) .. ".add" else focus)
end

-- The new-project step uses this same sheet, but Save returns an in-memory sphere.
function Mode.adjust(options, reg, name, save_draft, cancel)
	local names = {}
	for _, sphere in reg.spheres do names[sphere.name] = sphere end
	local sheet = edit_sheet(names[name])
	sheet.template = options.template
	if sheet.base.projects_folder then sheet.folder = buffer(Spheres.short(sheet.base.projects_folder, options.home)) end
	return { sheet = sheet, snap = { reg = reg, names = names }, source = { standalone = options.standalone },
		ui = options.ui, home = options.home, focus = options.focus, render = options.render, discovery = options.discovery,
		save_draft = save_draft, cancel_draft = cancel }
end

function Mode.dependants(st, name)
	local links = Spheres.based_on(st.snap.reg.tree)
	if not J.is_obj(links) then return {} end
	local children = {}
	for _, child in links.keys do
		local row = J.get(links, child)
		local parent = J.get(row, "sphere")
		if type(parent) == "string" and J.get(row, "detached") ~= true and st.snap.names[child] then
			children[parent] = children[parent] or {}
			table.insert(children[parent], child)
		end
	end
	local seen, found = { [name] = true }, {}
	local function visit(parent)
		for _, child in children[parent] or {} do
			if not seen[child] then
				seen[child] = true
				table.insert(found, child)
				visit(child)
			end
		end
	end
	visit(name)
	table.sort(found)
	return found
end

function Mode.kit_link(st)
	local sheet = st.sheet
	if st.save_draft then return nil end
	if not sheet or sheet.kind ~= "edit" or st.busy or st.draft or #st.picks > 0 then return nil end
	-- A typed name, logo or folder that has not applied yet keeps the sheet.
	if sheet.field.text ~= sheet.name or sheet.folder.text ~= (sheet.base.projects_folder or "")
		or sheet.logo.text ~= (sheet.base.logo or "") then return nil end
	-- So do a typed auto-add and typed list items: Kit would lose them.
	if string.find(sheet.auto.text, "%S") then return nil end
	for _, buf in sheet.items do
		if string.find(buf.text, "%S") then return nil end
	end
	return sheet.name
end

local function link_ids(sheet)
	return sheet.link and { child = J.get(sheet.link, "child_id"), parent = J.get(sheet.link, "template_id") }
end

local function list_op(sheet, sphere, list, mode)
	local ids, base = link_ids(sheet), sheet.base
	return { kind = "list", sphere = sphere, list = list, mode = mode,
		reviewed = if ids then { child = ids.child, parent = ids.parent, allow = table.find(base.allow, list) ~= nil,
			deny = table.find(base.deny, list) ~= nil } else nil }
end

local function bundle_op(sheet, sphere, bundle)
	local ids = link_ids(sheet)
	return { kind = "drop_bundle", sphere = sphere, path = bundle,
		reviewed = if ids then { child = ids.child, parent = ids.parent, bundles = sheet.base.bundles } else nil }
end

local function also_op(sheet, sphere, other, on)
	return { kind = "also_use", sphere = sphere, other = other, on = on, reviewed = link_ids(sheet) }
end

local function discover_op(sheet, sphere, value)
	return { kind = "discover", sphere = sphere, value = if value == "default" then nil else value, reviewed = link_ids(sheet) }
end

-- The logo field's path as the file spells it: nil for none, or nil and why
-- the image cannot show. `before` needs no new check: a saved file that has
-- gone since must not keep the sheet open.
local function typed_logo(st, sheet, before)
	local typed = trim(sheet.logo.text)
	if typed == "" then return nil, nil end
	local normal = Spheres.norm(typed, st.home)
	if normal == nil then return nil, "Use a path that starts with / or ~/." end
	local path = Spheres.short(normal, st.home)
	if path ~= before and LogoImage.read(st.io.fs, normal) == nil then return nil, "Cannot load this file. Use " .. LogoImage.FORMATS .. "." end
	return path, nil
end

-- Looks for images the logo could be in the sphere's projects
-- (`sheet.search`, lib/logo_files.luau).
function find_logos(st, sheet)
	local own = Spheres.projects_folder(sheet.base, st.home)
	local roots, others = {}, {}
	if own then table.insert(roots, own) end
	for _, other in st.snap.reg.spheres do
		local folder = if other.name ~= sheet.name then Spheres.projects_folder(other, st.home) else nil
		if folder then table.insert(others, folder) end
	end
	local function within(path, folder) return path == folder or string.sub(path, 1, #folder + 1) == folder .. "/" end
	for _, card in st.snap.cards do
		if card.group ~= sheet.name or not card.path or table.find(roots, card.path) then continue end
		-- The projects folder covers its own projects, but not one placed
		-- here by hand from another sphere's folder inside it.
		local covered = own ~= nil and within(card.path, own)
		for _, folder in if covered then others else {} do
			if #folder > #own and within(card.path, folder) then covered = false end
		end
		if not covered then table.insert(roots, card.path) end
	end
	sheet.searched = sheet.base.projects_folder
	sheet.search = LogoFiles.search(tern, roots, own, others, 3, function()
		if states[st.ui] == st and st.sheet == sheet then st.render() end
	end)
end

-- Images to pick as the logo (LogoFiles.choices): what projects and other
-- spheres use, what the search found, and the sphere's own.
function Mode.logo_choices(st, ctx, sheet)
	local used = {}
	for _, logo in if st.source.logos then st.source.logos(ctx) else {} do
		table.insert(used, { path = logo.path, blob = logo.blob, label = "Logo of " .. logo.label })
	end
	for _, other in st.snap.reg.spheres do
		if other.name ~= sheet.name and other.logo then
			table.insert(used, { path = other.logo, blob = ctx.sphere_logos and ctx.sphere_logos[other.name], label = "Logo of " .. other.name })
		end
	end
	local own = if sheet.base.logo then { path = sheet.base.logo, blob = ctx.sphere_logos and ctx.sphere_logos[sheet.name],
		label = "Logo of " .. sheet.name } else nil
	return LogoFiles.choices(sheet.search, used, own, st.home, ctx.logo_image)
end

-- The sheet's fields that apply when you leave them.
local TYPED = { field = true, logo = true, folder = true }
local CONTROL = { rename = "name", logo = "logo", folder = "folder" }

-- The typed name, logo and projects folder that differ from the file, as
-- ops; `only` (a TYPED field) limits them to one field. A value that is not
-- valid gives nil, its control and why.
local function typed_ops(st, sheet, only)
	local ops, old, name = {}, sheet.name, sheet.field.text
	if (only == nil or only == "field") and name ~= old then
		local why = Edits.name_error(name, st.snap.reg)
		if why then return nil, "name", why end
		table.insert(ops, { kind = "rename", from = old, to = name })
	else
		name = old
	end
	local logo = nil
	if only == nil or only == "logo" then
		local why
		local before = if sheet.base.logo then Spheres.short(Spheres.norm(sheet.base.logo, st.home), st.home) else nil
		logo, why = typed_logo(st, sheet, before)
		if why then return nil, "logo", why end
		if logo ~= before then table.insert(ops, { kind = "logo", sphere = name, path = logo }) end
	end
	local path = nil
	if only == nil or only == "folder" then
		local why
		if string.find(sheet.folder.text, "%S") then path, why = Store.valid_folder(sheet.folder.text, st.home) end
		if why then return nil, "folder", why end
		local base = sheet.base
		local before = if base.projects_folder then Spheres.short(Spheres.projects_folder(base, st.home), st.home) else nil
		if path ~= before then table.insert(ops, { kind = "folder", sphere = name, path = path }) end
	end
	return { ops = ops, name = name, path = path, logo = logo }
end

-- One control of the sheet writes; the sheet stays, and Undo reverses it.
local function edit_write(st, sheet, op, control, label, extra)
	local job = { op = op, verb = "Allow again", label = label, control = control, back = sheet, keep = true }
	for key, value in extra or {} do job[key] = value end
	if job.typed then job.sent = job.typed.text end
	write(st, job)
end

local function typed_job(sheet, typed)
	local ops, rename = typed.ops, if typed.name ~= sheet.name then { sheet.name, typed.name } else nil
	local label = if #ops > 1 then "Edit " .. sheet.name
		elseif rename then "Rename " .. sheet.name .. " to " .. typed.name
		else (if ops[1].kind == "logo" then "Logo of " else "Projects folder of ") .. typed.name
	return if #ops == 1 then ops[1] else { kind = "batch", ops = ops }, label, rename, CONTROL[ops[1].kind]
end

-- ⏎ in the name, logo or folder field, or a move out of it: the typed value
-- applies. Returns the number of changes, or nil when one is not valid.
local function commit_typed(st, sheet, only)
	local typed, control, why = typed_ops(st, sheet, only)
	if not typed then err(st, control, why); return nil end
	if #typed.ops == 0 then return 0 end
	if typed.path then Text.set(sheet.folder, typed.path) end
	if typed.logo then Text.set(sheet.logo, typed.logo) end
	local op, label, rename, at = typed_job(sheet, typed)
	edit_write(st, sheet, op, at, label, { rename = rename })
	return #typed.ops
end

-- After the person closes the question of `op`, the fields whose values could
-- lift the deny keep their text. The next close of the sheet drops those,
-- unless typed over, and does not ask about them again. The other values of a
-- batch are not what the person refused: they still apply.
local function decline(st, sheet, op)
	local steps = if op.kind == "batch" then op.ops else { op }
	local tree = J.copy(st.snap.reg.tree)
	for _, step in steps do
		if #steps > 1 then
			local before = parse(tree, st.home)
			if not Edits.apply(tree, step, st.home) or not can_lift(st, before, parse(tree, st.home)) then continue end
		end
		local key = if step.kind == "rename" then "field"
			elseif step.kind == "folder" or step.kind == "logo" then step.kind
			elseif step.kind == "auto_add" then "auto"
			elseif step.kind == "list_item" and step.on then "item:" .. step.list
			else nil
		if key == nil then continue end
		sheet.declined = sheet.declined or {}
		sheet.declined[key] = sheet_buf(sheet, key).text
	end
end

local function drop_declined(sheet)
	for key, text in sheet.declined or {} do
		local buf = sheet_buf(sheet, key)
		if buf.text ~= text then continue end
		Text.set(buf, if key == "field" then sheet.name elseif key == "folder" then sheet.base.projects_folder or ""
			elseif key == "logo" then sheet.base.logo or "" else "")
	end
	sheet.declined = nil
end

-- Leaving the sheet applies what its fields hold; nothing waits for a Save.
-- A value that is not valid keeps the sheet and says why at its field; a
-- second close with the same text drops it. A typed auto-add goes to the
-- board's draft, with its count. `moving` is an auto-add (or its removal) that
-- moves cards: it is that draft, once the other fields pass and are written.
local function close_edit(st, sheet, moving)
	drop_declined(sheet)
	local typed, control, why = typed_ops(st, sheet, nil)
	local add, add_why = Mode.typed_add(sheet.auto.text, st.home)
	local refused = if typed then nil else { control, why }
	if not refused and add_why then refused = { "auto", add_why } end
	local ops, texts = {}, { sheet.field.text, sheet.logo.text, sheet.folder.text, sheet.auto.text }
	for _, op in (if typed then typed.ops else {}) do table.insert(ops, op) end
	for list, buf in sheet.items do
		local item = trim(buf.text)
		if item == "" then continue end
		table.insert(texts, item)
		local item_why = Edits.item_error(item)
		if item_why and not refused then refused = { "item:" .. list, item_why } end
		table.insert(ops, { kind = "list_item", list = list, item = item, on = true })
	end
	-- The same text again after its error, from this check or from the
	-- write: the close drops it.
	local text = table.concat(texts, "\0")
	if sheet.refused == text then
		st.sheet = nil
		st.focus("main.app")
		return
	end
	if refused then
		sheet.refused = text
		err(st, refused[1], refused[2])
		return
	end
	st.focus("main.app")
	-- The keys left the sheet with the close, though sheet.focus still names a field.
	sheet.typed, sheet.left = false, true
	if not moving and add then moving = { add = add, target = sheet.name } end
	if #ops == 0 then
		if moving then draft(st, moving) end
		st.sheet = nil
		return
	end
	local first = ops[1]
	local label = if #ops == #typed.ops then select(2, typed_job(sheet, typed)) else "Edit " .. sheet.name
	write(st, { op = if #ops == 1 then first else { kind = "batch", ops = ops }, verb = "Allow again", label = label,
		control = CONTROL[first.kind] or "item:" .. first.list,
		back = sheet, closing = true, draft = moving, refuse = text, rename = if typed.name ~= sheet.name then { sheet.name, typed.name } else nil })
end

-- An auto-add of the sheet that moves projects: the board's draft shows
-- them with the count, and the other fields apply as a close applies them.
-- The draft holds one auto-add, so another one typed here keeps the sheet.
local function sheet_draft(st, sheet, d)
	-- A diverted write can arrive on its question, which would hide an error.
	st.sheet = sheet
	-- This is not a second close: what a write refused stays typed.
	sheet.refused = nil
	local typed = trim(sheet.auto.text)
	if typed ~= "" and not same(Mode.typed_add(typed, st.home), d.add) then
		err(st, "auto", "Add or clear " .. typed .. " first.")
		return
	end
	close_edit(st, sheet, d)
end

-- An auto-add (or its removal) of the sheet that moves no project applies
-- at once. The write checks that again against the file it changes, and
-- goes to the draft when that file moves a project.
local function sheet_auto(st, sheet, d, label, extra)
	if d.add.kind == "folder" and not d.remove then
		-- The write checks the typed folder before deciding whether to
		-- apply or show a draft. Its spelling alone cannot decide that.
		extra.folder = d.add.value
	else
		local preview = preview_of(st, d)
		if preview.error then err(st, "auto", preview.error); return end
		if not only_named(st, preview, nil) then sheet_draft(st, sheet, d); return end
	end
	extra.named, extra.divert = named_cards(st, nil), function() sheet_draft(st, sheet, d) end
	edit_write(st, sheet, draft_op(d), "auto", label, extra)
end

-- ⏎ in the auto-add field.
local function auto_add(st, sheet)
	local add, why = Mode.typed_add(sheet.auto.text, st.home)
	if why then err(st, "auto", why); return end
	if not add then return end
	sheet_auto(st, sheet, { add = add, target = sheet.name }, "Auto-add " .. Mode.signal_text(add, st.home), { typed = sheet.auto })
end

-- Moving out of the name, logo or folder field applies what it holds. During a
-- write the commit queues on the sheet and runs once the write ends, so
-- the typing goes on and no text is skipped. A field the user returns to
-- leaves the queue: its next leave commits it.
local function leave(st, sheet, to)
	local from = sheet.focus or "field"
	sheet.focus = to
	local queued = sheet.leaves and table.find(sheet.leaves, to)
	if queued then table.remove(sheet.leaves, queued) end
	if from ~= to and TYPED[from] and not st.save_draft and not st.reason then
		if not st.busy then commit_typed(st, sheet, from); return end
		sheet.leaves = sheet.leaves or {}
		if not table.find(sheet.leaves, from) then table.insert(sheet.leaves, from) end
	end
end

function flush_leaves(st)
	local sheet = st.sheet
	if not sheet or sheet.kind ~= "edit" or not sheet.leaves then return end
	while not st.busy and sheet.leaves[1] do
		local from = table.remove(sheet.leaves, 1)
		if not st.save_draft and not st.reason then commit_typed(st, sheet, from) end
	end
	if not sheet.leaves[1] then sheet.leaves = nil end
end

-- The new-project step's sheet: the sphere is not in the file yet, so its
-- Save returns the edited sphere.
local function save(st, sheet)
	if st.snap.names[sheet.name] == nil then err(st, "save", "This sphere no longer exists"); return end
	local typed, control, why = typed_ops(st, sheet, nil)
	if not typed then err(st, control, why); return end
	local ops, name, base = typed.ops, typed.name, sheet.base
	for _, other in base.also_use do
		if not table.find(sheet.also, other) then table.insert(ops, also_op(sheet, name, other, false)) end
	end
	for _, other in sheet.also do
		if not table.find(base.also_use, other) then table.insert(ops, also_op(sheet, name, other, true)) end
	end
	for _, bundle in base.bundles do
		if not table.find(sheet.bundles, bundle) then table.insert(ops, bundle_op(sheet, name, bundle)) end
	end
	local modes = list_modes(base)
	for list, mode in sheet.modes do
		if (modes[list] or "off") ~= mode then table.insert(ops, list_op(sheet, name, list, mode)) end
	end
	if sheet.discover ~= (base.discover or "default") then table.insert(ops, discover_op(sheet, name, sheet.discover)) end
	local tree = J.copy(st.snap.reg.tree)
	local _, err_text = Edits.apply(tree, { kind = "batch", ops = ops }, st.home)
	if not err_text then err_text = st.save_draft(Spheres.find(tree, name), name, typed.path) end
	if err_text then err(st, "save", err_text) end
end

-- The `repo-out:` folders by the group they would show in (a sphere's name
-- or Mode.OTHER), sorted: the board's "N hidden" fold. Kept per file read.
function Mode.hidden(st)
	local reg = st.snap.reg
	if st.hidden_reg == reg then return st.hidden_by end
	local by = {}
	for path in Choices.read(reg.tree, st.home).out do
		local sphere = Choices.sphere_of(reg, path, st.home)
		local group = if sphere then sphere.name else Mode.OTHER
		by[group] = by[group] or {}
		table.insert(by[group], path)
	end
	for _, paths in by do table.sort(paths) end
	st.hidden_reg, st.hidden_by = reg, by
	return by
end

local function other_repo(card)
	return card.group == Mode.OTHER and card.project.repo
end

local function repos_forced(st)
	if st.find then return true end
	if not st.draft then return false end
	for id, dest in Mode.preview(st).moves do
		local card = st.snap.by_id[id]
		if card.project.repo and (other_repo(card) or dest == Mode.OTHER) then return true end
	end
	return false
end

function Mode.repos_visible(st)
	if repos_forced(st) then return true, true end
	if st.repos_open then return true end
	for _, id in st.picks do if other_repo(st.snap.by_id[id]) then return true end end
	return false
end

-- Whether a sphere without cards is empty, not just waiting for the project
-- scan or for the Git remotes and markers its auto-adds match.
function Mode.empty_known(st, sphere)
	if st.inventory and st.inventory.unread then return false end
	local signals, markers = false, false
	local folder = sphere and Spheres.projects_folder(sphere, st.home)
	local paths = folder ~= nil
	if folder and not st.snap.paths[folder] then return false end
	for _, add in if sphere then sphere.auto_adds else {} do
		if add.kind == "remote" or add.kind == "marker" then signals = true end
		if add.kind == "marker" then markers = true end
		if add.kind == "folder" then
			if not st.snap.paths[add.value] then return false end
			paths = true
		end
	end
	if not signals and not paths then return true end
	for _, p in st.snap.cards do
		if paths and p.path_unknown or signals and p.signals_unknown or markers and p.markers_pending then return false end
	end
	return true
end

function Mode.folded(st, group)
	return st.folds[group] == true and not Mode.preview(st).groups[group]
end

function Mode.shown(st, card, label)
	if st.picked[card.id] or st.draft and st.draft.origin == card.id then return true end
	local q = string.lower(st.query.text)
	return q == "" or string.find(string.lower(label), q, 1, true) ~= nil or string.find(string.lower(card.path), q, 1, true) ~= nil
end

function Mode.choose_checkout(st, value)
	local id, index = string.match(value, "^(.*)|(%d+)$")
	local card = id and st.snap.by_id[id]
	local chosen = card and card.inventory.folders[tonumber(index)]
	if not chosen or st.busy or st.sheet then return end
	st.checkouts[id], st.entry_changed = chosen, true
	st.draft, st.target_cache, st.preview = nil, nil, nil
end

function Mode.rendered(st, draw)
	st.draw = draw
end

local function drop(st, ev)
	if not st.draw or not ev then return end
	local from = st.draw.cards[ev.item]
	local target = st.draw.groups[ev.id]
	if target == nil and not st.draft then target = st.draw.targets[ev.id] end
	if from == nil or target == nil then return end
	local picks = if st.picked[from] then st.picks else { from }
	local moves = target == Mode.TARGETS or target == Mode.NEW
	for _, id in picks do
		local c = st.snap.by_id[id]
		if c and ((target == Mode.AUTO and c.pin ~= nil) or (target ~= Mode.AUTO and c.group ~= target)) then moves = true end
	end
	if not moves then return end
	st.draft = nil
	if not st.picked[from] then clear(st); pick(st, from, true) end
	select_target(st, target)
end

local function order(st, ev)
	if not st.draw or not ev or ev.id ~= st.draw.order_id then return end
	local from, at = st.draw.heads[ev.item], tonumber(ev.value)
	local seen = st.draw.order
	if from == nil or at == nil or at % 1 ~= 0 then return end
	local target = seen[at + 1]
	if target == nil or target == from then return end
	write(st, { op = { kind = "order", name = from, target = target, seen = seen },
		verb = "Move", control = "head:" .. from, label = "Order " .. from })
end

local function close_find(st)
	st.find = nil
	Text.set(st.query, "")
	st.focus("main.app")
end

-- The tour shows how to move projects between spheres: it waits for the first
-- one, and stays off while the file is read only.
function Mode.can_tour(st)
	return st.reason == nil and #st.snap.reg.spheres > 0
end

local function tour_end(st)
	st.tour = nil
	Kv.shared(tern, TOUR_SEEN, 1)
end

local SHEET_ACTS = {
	edit = { ["sph:save"] = true, ["sph:delete"] = true, ["sph:also-add"] = true, ["sph:also"] = true, ["sph:bundle"] = true,
		["sph:list"] = true, ["sph:discover"] = true, ["sph:commit"] = true, ["sph:undo"] = true, ["sph:item"] = true,
		["sph:auto-remove"] = true, ["sph:logo"] = true },
	targets = { ["sph:to"] = true },
	new = { ["sph:create"] = true },
	confirm = { ["sph:confirm"] = true },
}

-- What was typed in the sheet and is not in the file, field by field. A read-only
-- sheet shows the file in place of its fields.
local function unsaved(sheet)
	local out, lists = {}, {}
	local function typed(label, buf, was)
		local text = trim(buf.text)
		if text ~= "" and text ~= was then table.insert(out, label .. " \"" .. text .. "\"") end
	end
	typed("name", sheet.field, sheet.name)
	typed("projects folder", sheet.folder, sheet.base.projects_folder or "")
	typed("logo", sheet.logo, sheet.base.logo or "")
	typed("auto-add", sheet.auto, "")
	for list in sheet.items do table.insert(lists, list) end
	table.sort(lists)
	for _, list in lists do typed("item for " .. list, sheet.items[list], "") end
	return table.concat(out, ", ")
end

function Mode.act(st, act, value, ev)
	local sheet, v = st.sheet, value or ""
	if st.busy then return end
	if st.tour_drawn and act ~= "sph:tour-end" and act ~= "sph:tour-back" and act ~= "sph:tour-next" then return end
	if sheet and act ~= "sph:cancel" and not SHEET_ACTS[sheet.kind][act] then return end
	st.error = nil
	if act == "sph:done" and not st.source.standalone then
		states[st.ui] = nil
		st.focus("main.app")
	elseif act == "sph:tour-end" then tour_end(st)
	elseif act == "sph:tour-show" then
		if Mode.can_tour(st) then st.tour = 1 end
	elseif act == "sph:clear" then
		if st.draft then st.draft = nil else clear(st) end
	elseif act == "sph:tour-back" then st.tour = st.tour_prev
	elseif act == "sph:tour-next" then
		if st.tour_next then st.tour = st.tour_next else tour_end(st) end
	elseif act == "sph:cancel" then
		if st.cancel_draft then st.cancel_draft() end
		if sheet and sheet.kind == "edit" and not st.save_draft and not st.reason then
			close_edit(st, sheet)
			return
		end
		-- A file that turned read only since a field was typed cannot take it: the
		-- first close says so, and the same text closes the second time.
		if sheet and sheet.kind == "edit" and not st.save_draft then
			drop_declined(sheet)
			local text = unsaved(sheet)
			if text ~= "" and sheet.unsaved ~= text then
				sheet.unsaved, sheet.focus = text, nil
				st.focus("main.app")
				err(st, "name", "Not saved: " .. text .. ". " .. string.gsub(st.reason, "%.$", "") .. ". Close again to drop it.")
				return
			end
		end
		if sheet and sheet.kind == "confirm" and sheet.job.back and sheet.job.control ~= "undo" then
			decline(st, sheet.job.back, sheet.job.op)
		end
		st.sheet = if sheet and sheet.kind == "confirm" then sheet.job.back else nil
		if st.sheet then st.sheet.focus = nil end
		st.focus("main.app")
	elseif act == "sph:find" then
		st.find = true
		st.focus(Mode.FIND_PATH)
	elseif act == "sph:find-close" then close_find(st)
	elseif act == "sph:fold" then
		st.folds[v] = not st.folds[v] or nil
		if st.folds[v] and Mode.folded(st, v) then
			for i = #st.picks, 1, -1 do
				local id = st.picks[i]
				if st.snap.by_id[id].group == v then pick(st, id, false) end
			end
		end
	elseif act == "sph:repos" then
		local open, forced = Mode.repos_visible(st)
		if forced then return end
		if open then
			st.repos_open = nil
			for i = #st.picks, 1, -1 do
				local id = st.picks[i]
				if other_repo(st.snap.by_id[id]) then pick(st, id, false) end
			end
		else st.repos_open = true end
	elseif act == "sph:more" then st.more[v] = not st.more[v] or nil
	elseif act == "sph:hidden" then st.hidden_open[v] = not st.hidden_open[v] or nil
	elseif act == "sph:pick" and st.snap.by_id[v] then
		local on = not st.picked[v]
		if st.draft then clear(st) end
		pick(st, v, on)
	elseif act == "sph:checkout" then Mode.choose_checkout(st, v)
	elseif act == "sph:rescan" and st.source.rescan then st.source.rescan(st.ui)
	elseif act == "sph:edit" and st.snap.names[v] then
		local edited = edit_sheet(st.snap.names[v])
		link_sheet(st, edited)
		form(st, edited, nil)
		if not st.reason then find_logos(st, edited) end
	elseif st.reason then return
	elseif (act == "sph:hide" or act == "sph:show") and v ~= "" then
		local name = string.match(v, "([^/]+)$") or v
		write(st, { op = { kind = "hide", path = v, on = act == "sph:hide" }, verb = if act == "sph:hide" then "Hide" else "Show",
			label = (if act == "sph:hide" then "Hide " else "Show ") .. name, control = "hide" })
	elseif act == "sph:new" and not sheet then
		form(st, new_sheet(st), "field")
		Mode.check_folder(st, st.sheet)
	elseif act == "sph:discover" and sheet and sheet.kind == "edit" then
		if not (v == "default" or v == "none" or v == "git" or v == "folders") or v == sheet.discover then return end
		if st.save_draft then sheet.discover = v
		else edit_write(st, sheet, discover_op(sheet, sheet.name, v), "discover", "Discovery of " .. sheet.name) end
	elseif act == "sph:logo" and sheet and sheet.kind == "edit" and not st.save_draft then
		-- A picked image, or none: it applies as the typed path does. One that
		-- has gone since leaves the typed path alone.
		local path = Spheres.norm(v, st.home)
		if v ~= "" and (path == nil or LogoImage.read(st.io.fs, path) == nil) then
			if path and sheet.search then sheet.search.blobs[path] = false end
			err(st, "logo", "Cannot load " .. v .. ".")
			return
		end
		Text.set(sheet.logo, v)
		commit_typed(st, sheet, "logo")
	elseif act == "sph:confirm" and sheet and sheet.kind == "confirm" then write(st, sheet.job, sheet)
	elseif act == "sph:save" and sheet and sheet.kind == "edit" and st.save_draft then save(st, sheet)
	elseif act == "sph:commit" and sheet and sheet.kind == "edit" and not st.save_draft then
		local focus = sheet.focus or "field"
		local list = string.match(focus, "^item:(.+)$")
		if focus == "auto" then auto_add(st, sheet)
		elseif list then
			local item = trim(sheet_buf(sheet, focus).text)
			if item ~= "" then
				edit_write(st, sheet, { kind = "list_item", list = list, item = item, on = true }, focus, "Add " .. item .. " to " .. list,
					{ typed = sheet_buf(sheet, focus) })
			end
		elseif commit_typed(st, sheet, focus) == 0 then
			-- ⏎ in a field that holds the file's value closes the sheet as a
			-- tap outside does: what the other fields hold applies.
			close_edit(st, sheet)
		end
	elseif act == "sph:item" and sheet and sheet.kind == "edit" and not st.save_draft then
		-- The × names its entry: another writer may have moved it since it was drawn.
		local seg, item = string.match(v, "^([^|]+)|(.+)$")
		for list, def in st.snap.reg.lists do
			if Mode.segment(list) ~= seg then continue end
			if not table.find(def.items, item) then err(st, "item:" .. list, item .. " is no longer in " .. list .. "."); return end
			edit_write(st, sheet, { kind = "list_item", list = list, item = item, on = false }, "item:" .. list, "Remove " .. item .. " from " .. list)
			return
		end
	elseif act == "sph:auto-remove" and sheet and sheet.kind == "edit" and not st.save_draft then
		local kind, value2 = string.match(v, "^(%a+)|(.+)$")
		if not kind then return end
		local add = { kind = kind, value = value2 }
		local found = false
		for _, held in sheet.base.auto_adds do
			if same(held, add) then add, found = held, true; break end
		end
		if not found then err(st, "auto", "The auto-add " .. Mode.signal_text(add, st.home) .. " is gone."); return end
		sheet_auto(st, sheet, { add = add, remove = sheet.name }, "Remove " .. Mode.signal_text(add, st.home), {})
	elseif act == "sph:delete" and sheet and sheet.kind == "edit" then
		if st.save_draft then return end
		write(st, { op = { kind = "delete", name = sheet.name }, verb = "Delete", label = "Delete " .. sheet.name, control = "delete", back = sheet, clear = true })
	elseif act == "sph:also-add" and sheet and sheet.kind == "edit" then sheet.adding = not sheet.adding
	elseif act == "sph:also" and sheet and sheet.kind == "edit" then
		local at = table.find(sheet.also, v)
		sheet.adding = false
		if not at and not (st.snap.names[v] and v ~= sheet.name) then return end
		if not st.save_draft then
			edit_write(st, sheet, also_op(sheet, sheet.name, v, at == nil), "also",
				(if at then "Stop using the bundle of " else "Use the bundle of ") .. v .. " in " .. sheet.name)
		elseif at then table.remove(sheet.also, at) else table.insert(sheet.also, v) end
	elseif act == "sph:bundle" and sheet and sheet.kind == "edit" then
		local i = table.find(sheet.bundles, v)
		if not i then err(st, "bundle", Spheres.short(v, st.home) .. " is not a bundle of " .. sheet.name .. "."); return end
		if st.save_draft then table.remove(sheet.bundles, i)
		else edit_write(st, sheet, bundle_op(sheet, sheet.name, v), "bundle", "Bundle of " .. sheet.name) end
	elseif act == "sph:list" and sheet and sheet.kind == "edit" then
		local mode, list = string.match(v, "^(%a+)|(.+)$")
		local def = if list then st.snap.reg.lists[list] else nil
		if not (def and (mode == "off" or mode == "deny" or (mode == "allow" and def.restricted))) then return end
		if st.save_draft then sheet.modes[list] = mode
		elseif (sheet.modes[list] or "off") ~= mode then
			local verb = if mode == "off" then "Turn off " elseif mode == "deny" then "Deny " else "Allow "
			edit_write(st, sheet, list_op(sheet, sheet.name, list, mode), "list:" .. list, verb .. list .. " in " .. sheet.name)
		end
	elseif act == "sph:create" and sheet and sheet.kind == "new" then
		local name = sheet.field.text
		local why = Edits.name_error(name, st.snap.reg)
		if why then err(st, "create", why); return end
		if sheet.aim and st.draft then
			local next_draft = table.clone(st.draft)
			next_draft.target, next_draft.new = name, true
			st.draft, st.sheet = next_draft, nil
			st.focus("main.app")
			apply_named(st, "apply")
		elseif sheet.folder then
			local ops, refused = new_ops(st, sheet, name)
			if not ops then err(st, "create", refused); return end
			local path = if ops[2] then Spheres.norm(ops[2].path, st.home) else nil
			move(st, name, name, ops, path)
		else move(st, name, name) end
	elseif act == "sph:to" then select_target(st, v)
	elseif act == "sph:apply" then apply_draft(st, "apply")
	elseif act == "sph:rule" then
		local sphere, kind, value2 = string.match(v, "^([^|]+)|([^|]+)|(.+)$")
		local s = st.snap.names[sphere]
		if not s then return end
		for _, add in s.auto_adds do
			if add.kind == kind and add.value == value2 then
				if st.draft and st.draft.remove == sphere and same(st.draft.add, add) then clear(st)
				else draft(st, { add = add, remove = sphere }) end
				break
			end
		end
	elseif act == "sph:signal" then
		local id, signal = string.match(v, "^([^|]+)|(.+)$")
		local card = st.snap.by_id[id]
		if not card or not (st.picked[id] or st.draft and st.draft.origin == id) then return end
		for _, hit in Mode.card_signals(st, card) do
			if hit.id == signal and hit.add.value and hit.add.kind ~= "projects_folder" then
				if st.draft and st.draft.origin == id and same(st.draft.add, hit.add) and st.draft.remove == hit.sphere then
					clear(st); pick(st, id, true)
				else draft(st, { add = hit.add, remove = hit.sphere, origin = id }) end
				break
			end
		end
	elseif act == "sph:suggest" then
		local d, sug = st.draft, st.snap.suggestions
		if v == "" then
			local at = 0
			for i, item in sug do if d and d.suggestion == item.id then at = i; break end end
			if sug[at + 1] then set_suggestion(st, sug[at + 1]) else clear(st) end
		elseif d and d.suggestion == v then clear(st)
		else
			for _, item in sug do if item.id == v then set_suggestion(st, item); break end end
		end
	elseif act == "sph:dismiss" and st.draft and st.draft.suggestion then
		local id = st.draft.suggestion
		local prior, why = Suggest.dismiss(id, true)
		if why then err(st, "dismiss", why); return end
		st.dismissed = Suggest.dismissed()
		suggestions(st)
		if prior ~= true then push({ dismiss = id, previous = prior == true, label = "Dismiss suggestion" }) end
		clear(st)
	elseif act == "sph:undo" then
		-- First end the steps that a move no pane has reported made stale.
		update_undo(nil)
		if Undo.pending then err(st, "undo", "Cannot read the Undo steps."); return end
		local latest = st.undo[#st.undo]
		if latest == nil then return end
		if latest.dismiss then
			local _, why = Suggest.dismiss(latest.dismiss, latest.previous, true)
			if why then err(st, "undo", why); return end
			st.dismissed = Suggest.dismissed()
			suggestions(st)
			pop(latest.id)
			clear(st)
		else
			-- From the sphere's sheet, Undo keeps the sheet open. Success
			-- removes this step, whatever other panes added meanwhile.
			local back = if sheet and sheet.kind == "edit" then sheet else nil
			write(st, { op = latest.op, verb = "Undo", label = latest.label, control = "undo", clear = true, rename = latest.rename,
				back = back, keep = back ~= nil, step = latest.id })
		end
	elseif act == "sph:drop" then drop(st, ev)
	elseif act == "sph:order" then order(st, ev)
	end
end

local function field(st, id)
	local sheet = st.sheet
	if sheet then
		local key = string.match(id, "^layer%.scrim%.sheet%.body%.inner%.(.+)$")
		if key == "field" or key == "folder" or ((key == "auto" or key == "logo") and sheet[key]) then return sheet[key], key end
		local seg = key and sheet.items and string.match(key, "^list%-(.+)%.add$")
		if seg then
			for list in st.snap.reg.lists do
				if Mode.segment(list) == seg then return sheet_buf(sheet, "item:" .. list), "item:" .. list end
			end
		end
		return nil
	end
	if id == Mode.FIND_PATH then return st.query, "find" end
	return nil
end

function Mode.event(st, ev)
	if ev.ev ~= "focus" and ev.ev ~= "edit" then return false end
	local id = ev.id or ""
	if st.sheet and string.match(id, "^layer%.scrim%.sheet%.body%.inner%..+%.editor$") then
		if ev.ev == "focus" and st.sheet.focus and not st.reason then st.focus(field_path(st.sheet.focus)) end
		return true
	end
	local target = st.draw and st.draw.typing and st.draw.typing[id]
	if target then
		if ev.ev == "focus" and st.find and not st.sheet then st.focus(Mode.FIND_PATH) end
		return true
	end
	if st.find and not st.sheet and (string.match(id, "%.preserve%.editor$") or string.match(id, "%.keep%-stay%.editor$")) then
		if ev.ev == "focus" then st.focus(Mode.FIND_PATH) end
		return true
	end
	local buf, name = field(st, id)
	if buf == nil then return false end
	-- A native event can still arrive for a field the read-only sheet hid.
	if st.reason and st.sheet and st.sheet.kind == "edit" and not st.save_draft then return true end
	-- The sheet's fields keep taking text and focus while a write runs;
	-- only their commits wait for it. A sphere being deleted takes no text.
	if st.busy and (st.busy == "delete" or not (st.sheet and st.sheet.kind == "edit")) then return true end
	if st.sheet then st.sheet.left = nil end
	if ev.ev == "focus" then
		if name == "find" then st.find = true
		elseif st.sheet and st.sheet.kind == "edit" then leave(st, st.sheet, name)
		elseif st.sheet then st.sheet.focus = name end
	else
		local was = buf.text
		if Text.native(buf, ev, true) then st.error = nil end
		if buf.text ~= was then Mode.text_changed(st, buf) end
	end
	return true
end

local KEY_ACTS = {
	escape = "sph:escape", esc = "sph:escape", enter = "sph:enter", u = "sph:undo",
	["/"] = "sph:find", ["?"] = "sph:keys",
}
function Mode.key_act(key)
	if type(key) ~= "table" or key.ctrl or key.alt or key.meta then return nil end
	local k = if type(key.text) == "string" and key.text ~= "" then key.text else key.name
	if type(k) ~= "string" then return nil end
	return KEY_ACTS[if key.shift and #k == 1 then string.upper(k) else k]
end

function Mode.key(st, key)
	if type(key) ~= "table" then return false end
	local name, plain = key.name, not key.meta and not key.ctrl and not key.alt
	local act = Mode.key_act(key)
	local sheet = st.sheet
	if st.tour and st.tour_drawn and plain then
		if name == "right" or name == "enter" then Mode.act(st, "sph:tour-next")
		elseif name == "left" and st.tour_prev then Mode.act(st, "sph:tour-back")
		elseif act == "sph:escape" then Mode.act(st, "sph:tour-end") end
		return true
	end
	if act == "sph:escape" then
		if st.busy then return true end
		if sheet then Mode.act(st, "sph:cancel")
		elseif st.find then close_find(st)
		elseif st.draft then st.draft = nil
		elseif #st.picks > 0 then clear(st)
		else Mode.act(st, "sph:done") end
		return true
	end
	if act == "sph:enter" then
		if sheet then
			if sheet.kind == "targets" then
				local first = Mode.choices(st)[1]
				if first and not first.current then Mode.act(st, "sph:to", first.key) end
			elseif sheet.kind == "new" then Mode.act(st, "sph:create")
			elseif sheet.kind == "edit" then Mode.act(st, if st.save_draft then "sph:save" else "sph:commit") end
		elseif st.draft then Mode.act(st, "sph:apply") end
		return true
	end
	if plain and name == "tab" and sheet and sheet.kind == "new" and sheet.folder then
		sheet.focus = if sheet.focus == "folder" then "field" else "folder"
		st.focus(field_path(sheet.focus))
		return true
	end
	if plain and name == "tab" and sheet and sheet.kind == "edit" then
		local order = if st.save_draft or st.reason then { "field", "folder" } else { "field", "folder", "logo", "auto" }
		local to = order[(table.find(order, sheet.focus or "field") or 0) % #order + 1]
		st.error, sheet.left = nil, nil
		leave(st, sheet, to)
		st.focus(field_path(to))
		return true
	end
	local buf = if sheet and sheet.kind == "edit" then sheet_buf(sheet, sheet.focus or "field")
		elseif sheet then sheet[sheet.focus or "field"] elseif st.find then st.query else nil
	if buf then
		-- A read-only sheet draws no fields: a key must not change one unseen.
		if st.reason and sheet and sheet.kind == "edit" and not st.save_draft then return true end
		-- While the close writes, a key is not text of the field it left.
		if st.busy and sheet and sheet.left then return true end
		local was = buf.text
		if (not st.busy or st.busy ~= "delete" and sheet and sheet.kind == "edit") and Text.key(buf, key, false) then st.error = nil end
		if buf.text ~= was then Mode.text_changed(st, buf) end
		return true
	end
	if not sheet and (act == "sph:undo" or act == "sph:find") then Mode.act(st, act) end
	return plain
end

return Mode
