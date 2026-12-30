--!strict
-- Ordered-tree changes and their Undo steps. Undo acts on the latest tree.
local J = require("./ojson")
local Spheres = require("./spheres")

local Edits = {}

type ListMode = "off" | "deny" | "allow"
type Membership = { at: number?, key_at: number?, empty: boolean }
type ListEntry = { [string]: Membership }
type LinkIds = { child: string, parent: string }
type ReviewedList = LinkIds & { allow: boolean, deny: boolean }
export type Op =
	{ kind: "place", root: string, primary: string?, to: string? }
	| { kind: "auto", root: string, primary: string? }
	| { kind: "auto_add", sphere: string, add: Spheres.AutoAdd }
	| { kind: "auto_remove", sphere: string, add: Spheres.AutoAdd }
	| { kind: "create", name: string, at: number? }
	| { kind: "delete", name: string }
	| { kind: "rename", from: string, to: string }
	| { kind: "folder", sphere: string, path: string? }
	| { kind: "also_use", sphere: string, other: string, on: boolean, reviewed: LinkIds? }
	| { kind: "drop_bundle", sphere: string, path: string, reviewed: (LinkIds & { bundles: { string } })? }
	| { kind: "list", sphere: string, list: string, mode: ListMode, reviewed: ReviewedList? }
	| { kind: "list_restore", sphere: string, list: string, expected: ListEntry, wanted: ListEntry }
	| { kind: "list_item", list: string, item: string, on: boolean }
	| { kind: "order", name: string, target: string, seen: { string } }
	| { kind: "discover", sphere: string, value: string?, reviewed: LinkIds? }
	| { kind: "logo", sphere: string, path: string? }
	| { kind: "hide", path: string, on: boolean }
	| Restore
	| Batch
type Batch = { kind: "batch", ops: { Op } }
-- The path on disk: nil while no answer is in, false when it leads nowhere.
type RealPath = string | false | nil
type ResolvePath = (string) -> RealPath
type Restore = { kind: "restore", run: (tree: any, home: string, resolve: ResolvePath?) -> (Op?, string?), sphere: string?, key: string? }

local function restore(run: (any, string, ResolvePath?) -> (Op?, string?)): Restore
	return { kind = "restore", run = run }
end

local changed = "The spheres file changed. Open Edit spheres again."
local function missing(name: string): string
	return "No sphere is called " .. name .. "."
end

local function check_name(name: string): string?
	if string.lower(name) == "other" then return "Other is not a sphere name." end
	if not Spheres.valid_name(name) then
		return "Use 1 to 32 lowercase letters, numbers, hyphens or underscores. Start with a letter or number."
	end
	return nil
end

local function taken(name: string): string
	return "A sphere has the name " .. name .. "."
end

function Edits.name_error(name: string, reg: Spheres.SpheresFile): string?
	local err = check_name(name)
	if err then return err end
	for _, sphere in reg.spheres do
		if sphere.name == name then return taken(name) end
	end
	return nil
end

function Edits.proposal(text: string, reg: Spheres.SpheresFile): string?
	if not string.find(text, "[a-zA-Z0-9]") then return nil end
	local name = Spheres.name_for(text)
	return if Edits.name_error(name, reg) == nil then name else nil
end

local function short_path(path: string, home: string): string
	local short = Spheres.short(path, home)
	return if short == "~" then "~/" else short
end

function Edits.key(root: string, primary: string?, home: string): string
	local path = primary or root
	return short_path(Spheres.norm(path, home) or path, home)
end

-- The key's old index distinguishes an absent field from an explicit null
-- and restores the order of fields which an edit removes.
type Slot = { key: string, value: any, at: number? }
local function slot(obj: any, key: string): Slot
	local value = J.get(obj, key)
	return { key = key, value = value, at = if value ~= nil then table.find(obj.keys, key) else nil }
end

local function put(obj: any, entry: Slot)
	if entry.value == nil then
		J.del(obj, entry.key)
		return
	end
	J.set(obj, entry.key, entry.value)
	if entry.at then
		local keys = obj.keys
		local at = table.find(keys, entry.key) :: number
		local to = math.min(entry.at, #keys)
		if at ~= to then table.insert(keys, to, table.remove(keys, at)) end
	end
end

local function put_all(obj: any, entries: { Slot }, copy: boolean?)
	-- Delete first. Then the old indices can place the surviving keys.
	for _, entry in entries do
		if entry.value == nil or entry.at ~= nil then put(obj, { key = entry.key, value = nil }) end
	end
	for _, entry in entries do
		if entry.value ~= nil then
			put(obj, if copy then { key = entry.key, value = J.copy(entry.value), at = entry.at } else entry)
		end
	end
end

local function sort_slots(entries: { Slot }): { Slot }
	table.sort(entries, function(a: Slot, b: Slot) return (a.at or 0) < (b.at or 0) end)
	return entries
end

local function editor(tree: any): any
	return J.get(J.get(tree, "editors"), Spheres.EDITOR)
end

local function same(a: any, b: any): boolean
	if a == b then return true end
	if type(a) ~= "table" or type(b) ~= "table" or a.t ~= b.t then return false end
	if J.is_obj(a) then
		if #a.keys ~= #b.keys then return false end
		for i, key in a.keys do
			if key ~= b.keys[i] or not same(J.get(a, key), J.get(b, key)) then return false end
		end
		return true
	elseif J.is_arr(a) then
		if #a.items ~= #b.items then return false end
		for i, item in a.items do
			if not same(item, b.items[i]) then return false end
		end
		return true
	end
	return J.is_num(a) and a.raw == b.raw
end

-- A field change is local to a sphere or editor. Refuse to overwrite a
-- newer value in that field, but keep other fields from the latest file.
type Locate = (tree: any) -> any
type Check = (tree: any, obj: any, slots: { Slot }, resolve: ResolvePath?) -> boolean
type Fields = { locate: Locate, before: { Slot }, after: { Slot }, check: Check?, sphere: string? }
local function field_undo(groups: { Fields }): Op
	local op = restore(function(tree, _, resolve)
		local objects = {}
		for i, group in groups do
			local obj = group.locate(tree)
			if not J.is_obj(obj) or (group.check and not group.check(tree, obj, group.before, resolve)) then return nil, changed end
			for _, entry in group.after do
				if not same(J.get(obj, entry.key), entry.value) then return nil, changed end
			end
			objects[i] = obj
		end
		local inverse: { Fields } = {}
		for i, group in groups do
			local obj = objects[i]
			local before, after = {}, {}
			for j, entry in group.before do before[j] = slot(obj, entry.key) end
			put_all(obj, group.before, true)
			for j, entry in group.before do
				after[j] = slot(obj, entry.key)
				after[j].value = J.copy(after[j].value)
			end
			inverse[i] = { locate = group.locate, before = sort_slots(before), after = after, check = group.check, sphere = group.sphere }
		end
		return field_undo(inverse), nil
	end)
	if #groups == 1 and #groups[1].before == 1 then
		op.sphere, op.key = groups[1].sphere, groups[1].before[1].key
	end
	return op
end

local list_sides = { "allow", "deny" }
local function list_conflict(sphere: string, list: string): string
	return "List " .. list .. " changed in " .. sphere .. ". Open Edit spheres again."
end

-- Four membership bits identify a child's exception for one list, without
-- confusing changes inherited from its parent with edits to the exception.
local function list_exception(link: any, list: string): number
	local overrides = J.get(link, "overrides")
	local state, bit = 0, 1
	for _, key in list_sides do
		local side = J.get(overrides, key)
		for _, field in { "add", "remove" } do
			local arr = J.get(side, field)
			if J.is_arr(arr) and table.find(arr.items, list) then state += bit end
			bit *= 2
		end
	end
	return state
end

-- Undo one published override against the latest link. Concurrent edits to
-- other keys and to other members of an add/remove list are independent.
local function undo_delta(live: any, wanted: any, written: any, depth: number, members_only: boolean): (any, boolean)
	if same(wanted, written) then return live, true end
	if same(live, written) then return J.copy(wanted), true end
	if (wanted == nil or J.is_obj(wanted)) and (written == nil or J.is_obj(written)) and (live == nil or J.is_obj(live)) then
		local out, seen = if live == nil then J.obj() else J.copy(live), {}
		for _, obj in { written or J.obj(), wanted or J.obj() } do
			for _, k in obj.keys do
				if seen[k] then continue end
				seen[k] = true
				local value, ok = undo_delta(J.get(live, k), J.get(wanted, k), J.get(written, k), depth + 1,
					depth == 1 and (k == "add" or k == "remove"))
				if not ok then return nil, false end
				if value == nil then J.del(out, k) else J.set(out, k, value) end
			end
		end
		return if #out.keys > 0 or wanted ~= nil then out else nil, true
	end
	if members_only and (live == nil or J.is_arr(live)) and (wanted == nil or J.is_arr(wanted)) and (written == nil or J.is_arr(written)) then
		local out = if live == nil then {} else table.clone(live.items)
		local before, after = if wanted then wanted.items else {}, if written then written.items else {}
		for _, name in after do
			if table.find(before, name) then continue end
			local i = table.find(out, name)
			if not i then return nil, false end
			table.remove(out, i)
		end
		for i, name in before do
			if table.find(after, name) then continue end
			if table.find(out, name) then return nil, false end
			table.insert(out, math.min(i, #out + 1), name)
		end
		return if #out > 0 or wanted ~= nil then J.arr(out) else nil, true
	end
	return nil, false
end

-- The resolver writes these on a sphere with a live link; the link holds the
-- sphere's own choices. An Undo that puts an older value back there would make
-- the writer keep it as a permanent exception.
local inherited = { "also_use", "bundles", "allow", "deny", "modes", "settings", "discover" }

-- The resolver publishes inherited fields again. For a linked edit, the
-- exception is the inverse, not the old value of the effective child field.
local function undo_links(old: any, new: any, ordinary: Op, published: any?): Op
	type Keys = { [string]: boolean }
	local changes: { [string]: { before: any, after: any, override: boolean, lists: Keys, frozen: any?, frozen_source: any? } } = {}
	local frozen_fields = { "template_id", table.unpack(inherited) }
	local covered: { [string]: Keys } = {}
	for _, obj in { old or J.obj(), new or J.obj() } do
		for _, name in obj.keys do
			if changes[name] then continue end
			local a, b = J.get(old, name), J.get(new, name)
			if same(a, b) then continue end
			local override = J.is_obj(a) and J.is_obj(b) and J.get(a, "sphere") == J.get(b, "sphere")
				and J.get(a, "template_id") == J.get(b, "template_id") and J.get(a, "child_id") == J.get(b, "child_id")
				and J.get(a, "detached") == J.get(b, "detached")
			changes[name] = { before = J.copy(a), after = J.copy(b), override = override, lists = {} }
			if published and J.get(a, "detached") ~= true and J.get(b, "detached") == true then
				local node, frozen = Spheres.find(published, name), J.obj()
				for _, key in frozen_fields do
					local value = J.get(node, key)
					if value ~= nil then J.set(frozen, key, J.copy(value)) end
				end
				changes[name].frozen = frozen
				local id = J.get(frozen, "template_id")
				if type(id) == "string" then changes[name].frozen_source = J.copy(J.get(Spheres.bundle_sources(published), id)) end
			end
			if override then
				local av, bv = J.get(a, "overrides"), J.get(b, "overrides")
				local keys: Keys = {}
				for _, fields in { av or J.obj(), bv or J.obj() } do
					for _, field in fields.keys do keys[field] = not same(J.get(av, field), J.get(bv, field)) end
				end
				covered[name] = keys
			end
		end
	end
	if not next(changes) then return ordinary end
	local function undo(redo: boolean): Op
		return restore(function(tree)
			local links = J.get(J.get(J.get(tree, "editors"), Spheres.EDITOR), "based_on")
			if links == nil then
				links = J.obj()
				Spheres.set_editor(tree, "based_on", links)
			elseif not J.is_obj(links) then return nil, changed end
			for name, pair in changes do
				local wanted, expected = pair.before, pair.after
				if redo then wanted, expected = expected, wanted end
				local current = J.get(links, name)
				if pair.override then
					local parent_id, child_id = J.get(expected, "template_id"), J.get(expected, "child_id")
					if not J.is_obj(current) or J.get(current, "template_id") ~= parent_id or J.get(current, "child_id") ~= child_id
						or J.get(current, "detached") ~= J.get(expected, "detached") then return nil, changed end
					if type(parent_id) == "string" and type(child_id) == "string" and J.get(current, "detached") ~= true then
						local parent, child = false, false
						for _, row in J.get(tree, "spheres").items do
							local id, owner = J.get(row, "template_id"), J.get(row, "name")
							if id == parent_id then
								if parent or owner ~= J.get(current, "sphere") then return nil, changed end
								parent = true
							elseif id == child_id then
								if child or owner ~= name then return nil, changed end
								child = true
							end
						end
						if not parent or not child then return nil, changed end
					elseif J.get(current, "sphere") ~= J.get(expected, "sphere") then return nil, changed end
					for list in pair.lists do
						if list_exception(current, list) ~= list_exception(expected, list) then return nil, list_conflict(name, list) end
					end
					local v, ok = undo_delta(J.get(current, "overrides"), J.get(wanted, "overrides"), J.get(expected, "overrides"), 0, false)
					if not ok then return nil, changed end
					if v == nil then J.del(current, "overrides") else J.set(current, "overrides", v) end
				else
					if not same(current, expected) then return nil, changed end
					if J.get(wanted, "detached") ~= true and J.get(expected, "detached") == true then
						local frozen = pair.frozen
						local live = Spheres.find(tree, name)
						for _, key in frozen_fields do
							if not same(J.get(live, key), J.get(frozen, key)) then
								return nil, "The " .. key .. " value changed in " .. name .. ". Open Edit spheres again."
							end
						end
						local id = J.get(frozen, "template_id")
						if type(id) == "string" and not same(J.get(Spheres.bundle_sources(tree), id), pair.frozen_source) then return nil, changed end
					end
					if wanted == nil then J.del(links, name) else J.set(links, name, J.copy(wanted)) end
				end
			end
			return undo(not redo), nil
		end)
	end
	local ops: { Op } = { undo(false) }
	local function keep(op: Op)
		if op.kind == "batch" then
			for _, step in op.ops do keep(step) end
		elseif op.kind == "list_restore" and changes[op.sphere] and changes[op.sphere].override
			and list_exception(changes[op.sphere].before, op.list) ~= list_exception(changes[op.sphere].after, op.list) then
			changes[op.sphere].lists[op.list] = true
		elseif not (op.kind == "restore" and op.sphere and op.key
			and covered[op.sphere] and covered[op.sphere][op.key]) then
			table.insert(ops, op)
		end
	end
	keep(ordinary)
	return { kind = "batch", ops = ops }
end
type SourceEdit = { before: any, after: any }
local function undo_sources(edits: { [string]: SourceEdit }, redo: boolean): Op
	return restore(function(tree)
		local entries = Spheres.bundle_sources(tree) or J.obj()
		if not J.is_obj(entries) then return nil, changed end
		for id, edit in edits do
			local expected = if redo then edit.before else edit.after
			if not same(J.get(entries, id), expected) then return nil, changed end
		end
		for id, edit in edits do
			local wanted = if redo then edit.after else edit.before
			if wanted == nil then J.del(entries, id) else J.set(entries, id, J.copy(wanted)) end
		end
		Spheres.set_editor(tree, "bundle_sources", entries)
		return undo_sources(edits, not redo), nil
	end)
end

function Edits.published_undo(draft: any, published: any, ordinary: Op, linked: { string }?): Op
	local inverse = undo_links(Spheres.based_on(draft), Spheres.based_on(published), ordinary, published)
	local old, new = Spheres.bundle_sources(draft), Spheres.bundle_sources(published)
	if not J.is_obj(old) and not J.is_obj(new) then return inverse end
	local derived, edits = {}, {}
	for _, name in linked or {} do
		local id = J.get(Spheres.find(published, name), "template_id")
		if type(id) == "string" then derived[id] = true end
	end
	for _, entries in { old or J.obj(), new or J.obj() } do
		if not J.is_obj(entries) then continue end
		for _, id in entries.keys do
			if derived[id] or edits[id] then continue end
			local a, b = J.get(old, id), J.get(new, id)
			if not same(a, b) then edits[id] = { before = J.copy(a), after = J.copy(b) } end
		end
	end
	return if next(edits) then { kind = "batch", ops = { inverse, undo_sources(edits, false) } } else inverse
end

-- A saved choice belongs to the child even when the template has just made
-- the same change. Keep the latest spelling of an existing path.
local function pin_member(link: any, side: string, item: string, on: boolean, path_key: ((string) -> string)?)
	local overrides = J.get(link, "overrides") or J.obj()
	local delta = J.get(overrides, side) or J.obj()
	for _, key in { "add", "remove" } do
		local arr = J.get(delta, key)
		local items = if J.is_arr(arr) then table.clone(arr.items) else {}
		local found, wanted = false, if path_key then path_key(item) else item
		for i = #items, 1, -1 do
			if (if path_key then path_key(items[i]) else items[i]) ~= wanted then continue end
			found = true
			if (key == "add") ~= on then table.remove(items, i) end
		end
		if (key == "add") == on and not found then table.insert(items, item) end
		if #items == 0 then J.del(delta, key) else J.set(delta, key, J.arr(items)) end
	end
	J.set(overrides, side, delta)
	J.set(link, "overrides", overrides)
end

local function sphere_at(name: string): Locate
	return function(tree) return (Spheres.find(tree, name)) end
end

local function fields(node: any, locate: Locate, entries: { Slot }, check: Check?): Fields
	local before, after = {}, {}
	for i, entry in entries do before[i] = slot(node, entry.key) end
	put_all(node, entries)
	for i, entry in entries do
		after[i] = slot(node, entry.key)
		after[i].value = J.copy(after[i].value)
	end
	return { locate = locate, before = sort_slots(before), after = after, check = check, sphere = J.get(node, "name") }
end

local function members(node: any, field: string): { any }
	local arr = J.get(node, field)
	return if J.is_arr(arr) then arr.items else {}
end

local function list_entry(node: any, list: string): ListEntry
	local entry: ListEntry = {}
	for _, key in list_sides do
		local values = members(node, key)
		entry[key] = { at = table.find(values, list), key_at = table.find(node.keys, key), empty = #values == 0 }
	end
	return entry
end

local function placement_path(key: string, home: string, resolve: ResolvePath?): string?
	local normal = Spheres.norm(key, home)
	return if normal and resolve then resolve(normal) or nil else normal
end

local checking_path = "A placement path is still unresolved. Try again after the path check."

local function placement_slots(placements: any, active: string, primary: string?, home: string, resolve: ResolvePath?): ({ Slot }, boolean)
	local out: { Slot } = {}
	local unknown = false
	if J.is_obj(placements) then
		for at, key in placements.keys do
			local path = placement_path(key, home, resolve)
			if path and (path == active or path == primary) then
				table.insert(out, { key = key, value = J.get(placements, key), at = at })
			elseif path == nil and resolve then unknown = true end
		end
	end
	return out, unknown
end

local function placements_edit(tree: any, active: string, primary: string?, home: string, before: { Slot }, to: { Slot }, clear: Slot?): Op
	local obj = J.get(tree, "placements")
	local parent = if not J.is_obj(obj) then slot(tree, "placements") else nil
	local target = before[1] and before[1].value
	local had_target = type(target) == "string" and Spheres.find(tree, target) ~= nil
	if not J.is_obj(obj) then
		obj = J.obj()
		J.set(tree, "placements", obj)
	end
	for _, entry in before do
		local keep = false
		for _, next_entry in to do
			if next_entry.key == entry.key then keep = true; break end
		end
		if not keep then J.del(obj, entry.key) end
	end
	put_all(obj, to)
	if clear and #obj.keys == 0 then put(tree, clear) end
	local has_parent = J.is_obj(J.get(tree, "placements"))
	local expected_parent = if not has_parent then J.copy(J.get(tree, "placements")) else nil
	return restore(function(latest, latest_home, resolve)
		local live = J.get(latest, "placements")
		if (has_parent and not J.is_obj(live)) or (not has_parent and not same(live, expected_parent)) then return nil, changed end
		local current, unknown = placement_slots(live, active, primary, latest_home, resolve)
		for _, entry in before do
			local path = placement_path(entry.key, latest_home, resolve)
			if path == nil then unknown = true
			elseif path ~= active and path ~= primary then return nil, changed end
		end
		if unknown then return nil, checking_path end
		if #current ~= #to then return nil, changed end
		for i, entry in current do
			if entry.key ~= to[i].key or not same(entry.value, to[i].value) then return nil, changed end
		end
		if had_target and Spheres.find(latest, target) == nil then return nil, missing(target) end
		return placements_edit(latest, active, primary, latest_home, current, before, parent), nil
	end)
end


local function add_node(kind: string, value: string): any
	local node = J.obj()
	J.set(node, "kind", kind)
	J.set(node, "value", value)
	return node
end

local function array_value(values: { any }): any
	return if #values > 0 then J.arr(values) else nil
end

local function array_edit(node: any, key: string, name: string, on: boolean): Slot?
	local values = members(node, key)
	local at = table.find(values, name)
	if on == (at ~= nil) then return nil end
	local out = {}
	for _, value in values do
		if value ~= name then table.insert(out, value) end
	end
	if on then table.insert(out, name) end
	return { key = key, value = array_value(out) }
end

local function clone_obj(obj: any): any
	return { t = "o", keys = table.clone(obj.keys), map = table.clone(obj.map) }
end

local function editor_slots(tree: any, name: string, maintain_last: boolean): { Slot }
	local obj = editor(tree)
	local out = { slot(obj, "pattern-kept:" .. name) }
	if maintain_last and J.get(obj, "last") == name then table.insert(out, slot(obj, "last")) end
	return sort_slots(out)
end

-- Guard all inbound references. Undo must not remove a new reference.
type References = { placements: { [string]: string }, uses: { [string]: any } }
local function references(tree: any, from: string, to: string?): References?
	local out: References = { placements = {}, uses = {} }
	local placements = J.get(tree, "placements")
	if J.is_obj(placements) then
		for _, key in placements.keys do
			local value = J.get(placements, key)
			if value == from or (to ~= nil and value == to) then out.placements[key] = value end
		end
	end
	for _, node in members(tree, "spheres") do
		local uses = members(node, "also_use")
		if table.find(uses, from) or (to ~= nil and table.find(uses, to)) then
			local name = J.get(node, "name")
			if type(name) ~= "string" or Spheres.find(tree, name) ~= node or out.uses[name] ~= nil then return nil end
			out.uses[name] = J.copy(J.get(node, "also_use"))
		end
	end
	return out
end

local function same_refs(a: References?, b: References): boolean
	if a == nil then return false end
	for key, value in a.placements do if b.placements[key] ~= value then return false end end
	for key, value in b.placements do if a.placements[key] ~= value then return false end end
	for key, value in a.uses do if not same(b.uses[key], value) then return false end end
	for key, value in b.uses do if not same(a.uses[key], value) then return false end end
	return true
end

local function has_twin(tree: any, name: string): boolean
	local _, at = Spheres.find(tree, name)
	local nodes = members(tree, "spheres")
	for i = (at or #nodes) + 1, #nodes do
		if J.get(nodes[i], "name") == name then return true end
	end
	return false
end

local function rename(tree: any, from: string, to: string, maintain_last: boolean, repair_from: Slot?, repair_keys: { Slot }?, repair_refs: References?,
	repair_denies: { Spheres.DenyRow }?): (Op?, string?)
	local node = Spheres.find(tree, from)
	if node == nil then return nil, missing(from) end
	if from == to then return nil, nil end
	if has_twin(tree, from) then return nil, changed end
	local refs = references(tree, from, to)
	if refs == nil then return nil, changed end
	local was_from = slot(node, "from")
	local keys = editor_slots(tree, from, maintain_last)
	local mine = editor(tree)
	for _, entry in editor_slots(tree, to, false) do
		table.insert(keys, entry)
	end
	if repair_keys then
		for _, entry in repair_keys do
			if entry.key == "last" and J.get(mine, "last") ~= from then table.insert(keys, slot(mine, "last")) end
		end
	end
	-- Rows that the new name had go with the rename; Undo puts them back.
	local stale = Spheres.denies(tree, to)
	local err = Spheres.rename(tree, from, to)
	if err then return nil, err end
	if repair_denies then Spheres.put_denies(tree, from, repair_denies) end
	if maintain_last and J.get(mine, "last") == from then J.set(mine, "last", to) end
	if repair_from then put(node, repair_from) end
	if repair_keys and J.is_obj(mine) then put_all(mine, repair_keys, true) end
	if repair_refs then
		local placements = J.get(tree, "placements")
		for key, value in repair_refs.placements do J.set(placements, key, value) end
		for name, uses in repair_refs.uses do J.set(Spheres.find(tree, name), "also_use", J.copy(uses)) end
	end
	local expected_from = J.copy(J.get(node, "from"))
	local expected_refs = assert(references(tree, from, to))
	local expected_keys = {}
	for i, entry in keys do
		local expected = slot(mine, entry.key)
		expected.value = J.copy(expected.value)
		expected_keys[i] = expected
	end
	return restore(function(latest)
		local current = Spheres.find(latest, to)
		if current == nil then return nil, missing(to) end
		if not same(J.get(current, "from"), expected_from) or not same_refs(references(latest, from, to), expected_refs) then
			return nil, changed
		end
		for _, entry in expected_keys do
			if not same(J.get(editor(latest), entry.key), entry.value) then return nil, changed end
		end
		return rename(latest, to, from, maintain_last, was_from, sort_slots(keys), refs, stale)
	end), nil
end

-- When restoring a folder, count new aliases as holders too. Ask about
-- every folder even if one answer is missing: the writer batches them.
local function folder_holders(tree: any, folder: string, home: string, resolve: ResolvePath?): ({ [string]: boolean }, boolean)
	local holders: { [string]: boolean } = {}
	local path = Spheres.norm(folder, home)
	if path == nil then return holders, false end
	local target = if resolve then resolve(path) else path
	local unknown = target == nil
	for _, node in members(tree, "spheres") do
		local name, raw = J.get(node, "name"), J.get(node, "projects_folder")
		local other = if raw ~= "~" then Spheres.norm(raw, home) else nil
		if not other or not Spheres.valid_name(name) then continue end
		local real = if resolve then resolve(other) else other
		if real == nil then unknown = true end
		if other == path or (target and real == target) then holders[name] = true end
	end
	return holders, unknown
end

-- Why an item cannot join a list here. Kit keeps rule items apart
-- (editors.simul.rule_items), so a root list takes none.
function Edits.item_error(item: string): string?
	if string.sub(item, 1, 5) == "rule:" then return "Add rule items in Kit." end
	return Spheres.list_item_error(item)
end

function Edits.valid_remote_pattern(pattern: string): boolean
	return string.match(pattern, "^[^/@:%s%z\\*]+/[^/%s%z\\*]+/%*$") ~= nil
end

local function delete(tree: any, name: string, home: string, resolve: ResolvePath?, maintain_last: boolean): (Op?, string?)
	-- Spheres.remove records the inbound references, but not the order of
	-- their object keys or the editor's private keys.
	if has_twin(tree, name) then return nil, changed end
	local before = references(tree, name)
	if before == nil then return nil, changed end
	for source in before.uses do
		if has_twin(tree, source) then return nil, changed end
	end
	local keys = editor_slots(tree, name, maintain_last)
	local placements = J.get(tree, "placements")
	local positions: { Slot } = {}
	local paths: { [string]: boolean } = {}
	local targets: { [string]: string } = {}
	if J.is_obj(placements) then
		for at, key in placements.keys do
			if J.get(placements, key) == name then
				table.insert(positions, { key = key, value = name, at = at })
				local path = placement_path(key, home, resolve)
				if path then paths[path], targets[key] = true, path
				elseif resolve then return nil, checking_path end
			end
		end
	end
	-- Another spelling of a removed key can take its place while it is absent.
	local function aliases(obj: any, base: string, map: ResolvePath?): { Slot }?
		local out = {}
		if not J.is_obj(obj) then return out end
		for _, key in obj.keys do
			local value = J.get(obj, key)
			local path = placement_path(key, base, map)
			if path == nil and map then return nil end
			if value ~= name and path and paths[path] then
				table.insert(out, { key = key, value = value })
			end
		end
		return out
	end
	local expected_aliases = if next(paths) ~= nil then aliases(placements, home, resolve) else {}
	if not expected_aliases then return nil, checking_path end
	for _, entry in expected_aliases do entry.value = J.copy(entry.value) end
	local function aliases_match(obj: any, base: string, current_resolve: ResolvePath?): boolean
		if next(paths) == nil then return true end
		local match = true
		for key, expected in targets do
			if placement_path(key, base, current_resolve) ~= expected then match = false end
		end
		local live = aliases(obj, base, current_resolve)
		if not match or not live or #live ~= #expected_aliases then return false end
		for i, entry in live do
			if entry.key ~= expected_aliases[i].key or not same(entry.value, expected_aliases[i].value) then return false end
		end
		return true
	end
	local dependencies = {}
	for _, target in members(Spheres.find(tree, name), "also_use") do
		if type(target) == "string" and target ~= name and Spheres.find(tree, target) ~= nil then
			table.insert(dependencies, target)
		end
	end
	local self_use = before.uses[name]
	local node, at, refs = Spheres.remove(tree, name)
	if node == nil or refs == nil then return nil, missing(name) end
	if self_use then J.set(node, "also_use", J.copy(self_use)) end
	if maintain_last and J.get(editor(tree), "last") == name then J.del(editor(tree), "last") end
	local folder = J.get(node, "projects_folder")
	local expected_holders = if type(folder) == "string" then folder_holders(tree, folder, home) else nil
	return restore(function(latest, latest_home, current_resolve)
		local post = references(latest, name)
		if post == nil or next(post.placements) ~= nil or next(post.uses) ~= nil then return nil, changed end
		-- The writer gathers paths on the first pass and retries once.
		-- Neither the deleted pins nor the folder is in the file to probe.
		local current = J.get(latest, "placements")
		local pins_match = aliases_match(current, latest_home, current_resolve)
		if expected_holders and type(folder) == "string" then
			local holders, unknown = folder_holders(latest, folder, latest_home, current_resolve)
			if unknown then return nil, changed end
			for holder in holders do
				if not expected_holders[holder] then return nil, changed end
			end
			for holder in expected_holders do
				if not holders[holder] then return nil, changed end
			end
		end
		local mine = editor(latest)
		for _, entry in keys do
			if J.get(mine, entry.key) ~= nil or (entry.value ~= nil and not J.is_obj(mine)) then return nil, changed end
		end
		if not pins_match then return nil, changed end
		for _, target in dependencies do
			if Spheres.find(latest, target) == nil then return nil, missing(target) end
		end
		if #positions > 0 then
			if not J.is_obj(current) then return nil, changed end
			for _, entry in positions do
				if J.get(current, entry.key) ~= nil then return nil, changed end
			end
		end
		local uses = {}
		for i, ref in refs.uses do
			local source_name = J.get(ref.source, "name")
			local original = Spheres.find(latest, source_name)
			if original == nil or has_twin(latest, source_name) or not same(J.get(original, "also_use"), ref.remaining) then
				return nil, changed
			end
			-- Check the exact bundle list, but keep unrelated changes to this row.
			local source = clone_obj(original)
			J.del(source, "also_use")
			local adjusted = table.clone(ref)
			adjusted.source = source
			uses[i] = adjusted
		end
		local err, skipped = Spheres.insert(latest, J.copy(node), at, { placements = refs.placements, uses = uses, denies = refs.denies, adopted = refs.adopted })
		if err then return nil, err end
		-- Each source is unique and holds the exact expected list.
		assert(skipped == 0)
		if #positions > 0 then put_all(current, positions) end
		if J.is_obj(mine) then put_all(mine, keys, true) end
		local expected = node
		return restore(function(again, again_home, again_resolve)
			if not same(Spheres.find(again, name), expected) or not same_refs(references(again, name), before)
				or not aliases_match(J.get(again, "placements"), again_home, again_resolve) then
				return nil, changed
			end
			for _, entry in keys do
				if not same(J.get(editor(again), entry.key), entry.value) then return nil, changed end
			end
			return delete(again, name, again_home, again_resolve, maintain_last)
		end), nil
	end), nil
end

local function sphere_order(tree: any): { string }
	local names, seen = {}, {}
	for _, node in members(tree, "spheres") do
		local name = J.get(node, "name")
		if Spheres.valid_name(name) and not seen[name] then
			seen[name] = true
			table.insert(names, name)
		end
	end
	return names
end

local function order_undo(name: string, from: number, to: number, seen: { string }): Op
	return restore(function(tree)
		local order = sphere_order(tree)
		local node, at = Spheres.find(tree, name)
		local nodes = J.get(tree, "spheres").items
		if #order ~= #seen or table.concat(order, "\n") ~= table.concat(seen, "\n") or at ~= from or to > #nodes then
			return nil, changed
		end
		for i = from + 1, to do
			if J.get(nodes[i], "name") == name then return nil, changed end
		end
		table.remove(nodes, from)
		table.insert(nodes, to, node)
		return order_undo(name, to, from, sphere_order(tree)), nil
	end)
end

-- Why `folder` cannot be the projects folder of `node` once links are followed.
-- Ask for every path before the first answer counts: the caller collects them.
local function folder_refusal(tree: any, node: any, folder: string, home: string, resolve: ResolvePath): string?
	local target, real_home = resolve(folder), resolve(home)
	local unknown, holder: any = target == nil or real_home == nil, nil
	for _, other in members(tree, "spheres") do
		local value = J.get(other, "projects_folder")
		local path = if other ~= node and value ~= "~" then Spheres.norm(value, home) else nil
		if path == nil then continue end
		local real = resolve(path)
		if real == nil then unknown = true end
		-- A folder in the file that leads nowhere does not block this one.
		if target and real == target then holder = holder or other end
	end
	if target == false then return "Cannot follow the links of this folder." end
	if target == "/" then return "This folder leads to the top folder /." end
	if target and target == (real_home or home) then
		return "This folder leads to your home folder: every folder in it would join this sphere."
	end
	if holder then return "sphere " .. tostring(J.get(holder, "name")) .. " has this projects folder" end
	return if unknown then "The folder check did not finish. Try again." else nil
end

local function apply(tree: any, op: Op, home: string, resolve: ResolvePath?, maintain_last: boolean): (Op?, string?)
	if op.kind == "restore" then return op.run(tree, home, resolve) end
	if op.kind == "batch" then
		local inverses: { Op } = {}
		for _, step in op.ops do
			local inverse, err = apply(tree, step, home, resolve, maintain_last)
			if err then return nil, err end
			if inverse then table.insert(inverses, inverse) end
		end
		if #inverses == 0 then return nil, nil end
		for i = 1, math.floor(#inverses / 2) do
			local j = #inverses - i + 1
			inverses[i], inverses[j] = inverses[j], inverses[i]
		end
		local batch: Op = { kind = "batch", ops = inverses }
		return batch, nil
	end
	if op.kind == "place" or op.kind == "auto" then
		local active = Spheres.norm(op.root, home)
		local primary = if op.primary then Spheres.norm(op.primary, home) else nil
		if active == nil or (op.primary ~= nil and primary == nil) then
			return nil, "Use an absolute or ~/ project path."
		end
		local existing, unknown = placement_slots(J.get(tree, "placements"), active, primary, home, resolve)
		if unknown then return nil, checking_path end
		for i = 2, #existing do
			if not same(existing[1].value, existing[i].value) then
				return nil, "The checkout and its primary have conflicting placements."
			end
		end
		local to: { Slot } = {}
		if op.kind == "place" then
			if op.to and Spheres.find(tree, op.to) == nil then return nil, missing(op.to) end
			local value = op.to or J.null
			if #existing == 0 then
				to[1] = { key = Edits.key(active, primary, home), value = value }
			else
				local bare_home, home_index = false, nil
				for _, entry in existing do
					if entry.key == "~" then
						bare_home, home_index = true, entry.at
					else
						table.insert(to, { key = entry.key, value = value })
					end
				end
				if #to == 0 then to[1] = { key = "~/", value = value, at = home_index } end
				if not bare_home and same(existing[1].value, value) then return nil, nil end
			end
		elseif #existing == 0 then
			return nil, nil
		end
		return placements_edit(tree, active, primary, home, existing, to), nil
	end
	if op.kind == "create" then
		local err = check_name(op.name)
		if err then return nil, err end
		if Spheres.find(tree, op.name) ~= nil then return nil, taken(op.name) end
		local entry = J.obj()
		local name = op.name
		local refs = references(tree, name)
		if refs == nil then return nil, changed end
		J.set(entry, "name", op.name)
		err = Spheres.insert(tree, entry, op.at)
		if err then return nil, err end
		local expected = J.copy(entry)
		return restore(function(latest)
			local current, at = Spheres.find(latest, name)
			if at == nil or has_twin(latest, name) or not same(current, expected) or not same_refs(references(latest, name), refs) then
				return nil, changed
			end
			table.remove(J.get(latest, "spheres").items, at)
			local redo: Op = { kind = "create", name = name, at = at }
			return redo, nil
		end), nil
	end
	if op.kind == "delete" then return delete(tree, op.name, home, resolve, maintain_last) end
	if op.kind == "rename" then
		local err = check_name(op.to)
		if err then return nil, err end
		return rename(tree, op.from, op.to, maintain_last)
	end
	if op.kind == "order" then
		local name, target = op.name, op.target
		local _, from = Spheres.find(tree, name)
		if from == nil then return nil, missing(name) end
		local _, to = Spheres.find(tree, target)
		if to == nil then return nil, missing(target) end
		if name == target then
			return nil, if table.concat(sphere_order(tree), "\n") == table.concat(op.seen, "\n") then nil else changed
		end
		if not Spheres.place(tree, name, target, op.seen) then return nil, changed end
		return order_undo(name, to, from, sphere_order(tree)), nil
	end
	if op.kind == "hide" then
		-- `repo-out:PATH` in editors.simul (lib/repo_projects.luau). A key may
		-- spell the folder with ~, in full or under /private: Show removes
		-- every spelling, and Undo puts each one back.
		local normal = Spheres.norm(op.path, home)
		if normal == nil then return nil, "Use an absolute or ~/ project path." end
		local mine = Spheres.editor(tree)
		local place = Spheres.place_key(normal)
		local held: { Slot } = {}
		for _, key in mine.keys do
			local other = if string.sub(key, 1, 9) == "repo-out:" and J.get(mine, key) == true then Spheres.norm(string.sub(key, 10), home) else nil
			if other ~= nil and Spheres.place_key(other) == place then
				table.insert(held, { key = key, value = nil })
			end
		end
		if (#held > 0) == op.on then return nil, nil end
		local entries = if op.on then { { key = "repo-out:" .. short_path(normal, home), value = true } } else held
		return field_undo({ fields(mine, editor, entries) }), nil
	end

	if op.kind == "list_item" then
		-- A list's items belong to the list: every sphere that names it sees
		-- the change. Kit keeps rule items apart (editors.simul.rule_items).
		local list_name = op.list
		local node = J.get(J.get(tree, "lists"), list_name)
		if not J.is_obj(node) then return nil, "No list is called " .. list_name .. "." end
		if op.on then
			local why = Edits.item_error(op.item)
			if why then return nil, why end
		end
		local entry = array_edit(node, "items", op.item, op.on)
		if not entry then return nil, nil end
		local locate = function(latest: any): any return J.get(J.get(latest, "lists"), list_name) end
		return field_undo({ fields(node, locate, { entry }) }), nil
	end

	if op.kind == "list_restore" then
		local node = Spheres.find(tree, op.sphere)
		if node == nil then return nil, missing(op.sphere) end
		local live = list_entry(node, op.list)
		local list = J.get(J.get(tree, "lists"), op.list)
		if not J.is_obj(list) or (op.wanted.allow.at and J.get(list, "restricted") ~= true) then
			return nil, list_conflict(op.sphere, op.list)
		end
		local edits: { Slot } = {}
		for _, key in list_sides do
			local now, expected, wanted = live[key], op.expected[key], op.wanted[key]
			if (now.at ~= nil) ~= (expected.at ~= nil) then return nil, list_conflict(op.sphere, op.list) end
			if (now.at ~= nil) == (wanted.at ~= nil) then continue end
			local values = table.clone(members(node, key))
			if now.at then table.remove(values, now.at)
			else table.insert(values, math.min(wanted.at :: number, #values + 1), op.list) end
			local keep = #values > 0 or (wanted.empty and wanted.key_at ~= nil)
			table.insert(edits, { key = key, value = if keep then J.arr(values) else nil, at = now.key_at or wanted.key_at })
		end
		put_all(node, sort_slots(edits))
		return { kind = "list_restore", sphere = op.sphere, list = op.list, expected = op.wanted, wanted = live }, nil
	end

	local name = op.sphere
	local node = Spheres.find(tree, name)
	if node == nil then return nil, missing(name) end
	local locate = sphere_at(name)
	if (op.kind == "list" or op.kind == "also_use" or op.kind == "drop_bundle" or op.kind == "discover") and op.reviewed then
		local reviewed = op.reviewed
		local link = J.get(Spheres.based_on(tree), name)
		if J.get(link, "child_id") ~= reviewed.child or J.get(node, "template_id") ~= reviewed.child
			or J.get(link, "template_id") ~= reviewed.parent or J.get(link, "detached") == true then return nil, changed end
		local function path_key(text: string): string
			local path = Spheres.norm(text, home)
			return (path and resolve and resolve(path)) or path or text
		end
		if op.kind == "drop_bundle" then
			local current, shown = {}, {}
			for _, path in members(node, "bundles") do current[path_key(path)] = true end
			if not current[path_key(op.path)] then
				for _, path in op.reviewed.bundles do shown[path_key(path)] = true end
				for path in current do if not shown[path] then return nil, "The bundle paths changed. Open Edit spheres again." end end
			end
		end
		local row_op = table.clone(op)
		row_op.reviewed = nil
		local inverse, why = apply(tree, row_op, home, resolve, maintain_last)
		if why then return nil, why end
		local old, new = J.obj(), J.obj()
		J.set(old, name, J.copy(link))
		if op.kind == "list" then
			for _, side in list_sides do
				local on = op.mode == side
				if on ~= (if side == "allow" then op.reviewed.allow else op.reviewed.deny) then pin_member(link, side, op.list, on, nil) end
			end
		elseif op.kind == "drop_bundle" then
			pin_member(link, "bundles", op.path, false, path_key)
		elseif op.kind == "also_use" then pin_member(link, "also_use", op.other, op.on, nil)
		else
			local overrides = J.get(link, "overrides") or J.obj()
			J.set(overrides, "discover", op.value or J.null)
			J.set(link, "overrides", overrides)
		end
		J.set(new, name, link)
		if same(old, new) then return inverse, nil end
		return undo_links(old, new, inverse or { kind = "batch", ops = {} }, nil), nil
	end
	if op.kind == "discover" then
		local value = op.value
		if value ~= nil and value ~= "none" and value ~= "git" and value ~= "folders" then return nil, "Choose None, Git or Folders." end
		if J.get(node, "discover") == value then return nil, nil end
		return field_undo({ fields(node, locate, { { key = "discover", value = value } }) }), nil
	end
	if op.kind == "logo" then
		-- As the name, a logo is the sphere's own: a template does not give it.
		local value = nil
		if op.path ~= nil then
			local normal = Spheres.norm(op.path, home)
			if normal == nil then return nil, "Use an absolute or ~/ path to an image file." end
			value = short_path(normal, home)
		end
		if J.get(node, "logo") == value then return nil, nil end
		return field_undo({ fields(node, locate, { { key = "logo", value = value } }) }), nil
	end
	if op.kind == "folder" then
		local before = slot(node, "projects_folder")
		local mine = editor(tree)
		local kept = slot(mine, "pattern-kept:" .. name)
		if op.path ~= nil then
			local normal = Spheres.norm(op.path, home)
			if normal == nil then return nil, "Use an absolute or ~/ projects folder." end
			if before.value ~= "~" and normal == Spheres.norm(before.value, home) then return nil, nil end
			local holder = Spheres.find_projects_folder(tree, op.path, home)
			if resolve and (holder == nil or holder == node) then
				local why = folder_refusal(tree, node, normal, home, resolve)
				if why then return nil, why end
			end
			local err = Spheres.set_projects_folder(tree, name, op.path, home)
			if err then return nil, err end
		else
			if before.value == nil or before.value == J.null then return nil, nil end
			J.del(node, "projects_folder")
			if kept.value ~= nil then J.del(mine, kept.key) end
		end
		local groups: { Fields } = { {
			locate = locate, before = { before }, after = { slot(node, before.key) },
			check = function(latest, current, previous, resolve_now)
				local path = previous[1].value
				if type(path) ~= "string" then return true end
				local holders, unknown = folder_holders(latest, path, home, resolve_now)
				for holder in holders do
					if holder ~= J.get(current, "name") then return false end
				end
				return not unknown
			end,
		} }
		if kept.value ~= J.get(mine, kept.key) then
			table.insert(groups, { locate = editor, before = { kept }, after = { slot(mine, kept.key) } })
		end
		return field_undo(groups), nil
	end
	if op.kind == "auto_add" or op.kind == "auto_remove" then
		local add = op.add
		local input = add.value
		if op.kind == "auto_add" then
			if add.kind == "remote" and not Edits.valid_remote_pattern(input) then
				return nil, "Invalid auto-add: " .. add.value
			end
			if add.kind == "folder" and input == "~" then input = "~/" end
		end
		local value = Spheres.auto_add_value(add.kind, input, home)
		if not value then return nil, "Invalid auto-add: " .. add.value end
		local values, found = {}, false
		for _, entry in members(node, "auto_adds") do
			if J.get(entry, "kind") == add.kind and Spheres.auto_add_value(add.kind, J.get(entry, "value"), home) == value then
				found = true
			else
				table.insert(values, entry)
			end
		end
		if op.kind == "auto_add" then
			if found then return nil, nil end
			table.insert(values, add_node(add.kind, if add.kind == "folder" then short_path(value, home) else value))
		elseif not found then
			return nil, nil
		end
		return field_undo({ fields(node, locate, { { key = "auto_adds", value = array_value(values) } }) }), nil
	end
	if op.kind == "also_use" then
		if Spheres.find(tree, op.other) == nil then return nil, missing(op.other) end
		if name == op.other then return nil, "Choose another sphere." end
		local entry = array_edit(node, "also_use", op.other, op.on)
		if not entry then return nil, nil end
		return field_undo({ fields(node, locate, { entry }, function(latest, _, previous)
			local uses = previous[1].value
			return not J.is_arr(uses) or table.find(uses.items, op.other) == nil or Spheres.find(latest, op.other) ~= nil
		end) }), nil
	end
	if op.kind == "drop_bundle" then
		local before = members(node, "bundles")
		local values = {}
		for _, path in before do
			if Spheres.norm(path, home) ~= op.path then table.insert(values, path) end
		end
		if #values == #before then return nil, nil end
		return field_undo({ fields(node, locate, { { key = "bundles", value = array_value(values) } }) }), nil
	end
	local list = J.get(J.get(tree, "lists"), op.list)
	if not J.is_obj(list) then return nil, "No list is called " .. op.list .. "." end
	if op.mode == "allow" and J.get(list, "restricted") ~= true then return nil, "Allow needs a restricted list." end
	local deny = array_edit(node, "deny", op.list, op.mode == "deny")
	local allow = array_edit(node, "allow", op.list, op.mode == "allow")
	if not deny and not allow then return nil, nil end
	local wanted = list_entry(node, op.list)
	if allow then put(node, allow) end
	if deny then put(node, deny) end
	return { kind = "list_restore", sphere = name, list = op.list, expected = list_entry(node, op.list), wanted = wanted }, nil
end

-- Undo as data, for a reload: the JSON paths an edit changed, each with
-- its value before and after (nil: absent) and its key's place in both
-- objects. Undo checks every `after` against the latest file, as the field
-- checks above do, and puts back every `before`. A path key is an object
-- key, an array index, or `{ name = N }`: the one sphere called N, which a
-- later reorder of the file does not change. An `order` change holds only the
-- names of the spheres, before and after a move. The first change also holds
-- `live`: the IDs of the spheres that had a live link before and after the
-- edit. A step that an older version saved has none.
export type Change = { path: { any }, before: any, after: any, at_before: number?, at_after: number?, order: boolean?, live: { string }? }

local function names_of(arr: any): any
	local out = {}
	for i, item in arr.items do out[i] = J.get(item, "name") end
	return J.arr(out)
end

local function reorder(arr: any, names: any)
	local by = {}
	for _, item in arr.items do by[J.get(item, "name")] = item end
	for i, name in names.items do arr.items[i] = by[name] end
end

-- Whether `b` lists the names of `a` in another order.
local function moved(a: any, b: any): boolean
	if same(a, b) then return false end
	local x, y = table.clone(a.items), table.clone(b.items)
	table.sort(x)
	table.sort(y)
	return table.concat(x, "\n") == table.concat(y, "\n")
end

local function common_order(a: any, b: any): boolean
	local left, right = {}, {}
	for _, key in a.keys do if J.get(b, key) ~= nil then table.insert(left, key) end end
	for _, key in b.keys do if J.get(a, key) ~= nil then table.insert(right, key) end end
	return table.concat(left, "\0") == table.concat(right, "\0")
end

local function diff(a: any, b: any, path: { any }, out: { Change }, at_before: number?, at_after: number?)
	if same(a, b) then return end
	local n = #out
	local function child(key: any): { any }
		local next_path = table.clone(path)
		table.insert(next_path, key)
		return next_path
	end
	if J.is_obj(a) and J.is_obj(b) and common_order(a, b) then
		for i, key in a.keys do diff(J.get(a, key), J.get(b, key), child(key), out, i, table.find(b.keys, key)) end
		for i, key in b.keys do
			if J.get(a, key) == nil then diff(nil, J.get(b, key), child(key), out, nil, i) end
		end
	elseif J.is_arr(a) and J.is_arr(b) and #a.items == #b.items then
		-- A sphere with one name on both sides goes by that name. Where the
		-- names differ, the index stays, and the name's own change pins it.
		local spheres = #path == 1 and path[1] == "spheres"
		if spheres then
			-- A move is the names alone: what another writer adds to a sphere
			-- before Undo then stays with that sphere.
			local before, after = names_of(a), names_of(b)
			if moved(before, after) then
				table.insert(out, { path = path, before = before, after = after, order = true })
				a = J.copy(a)
				reorder(a, after)
			end
		end
		for i, item in a.items do
			local name = if spheres then J.get(item, "name") else nil
			local key = if type(name) == "string" and J.get(b.items[i], "name") == name then { name = name } else i
			diff(item, b.items[i], child(key), out, nil, nil)
		end
	end
	if #out == n then
		table.insert(out, { path = path, before = a, after = b, at_before = at_before, at_after = at_after })
	end
end


-- The index an array key names: an index that exists, or the place of the
-- one item called `key.name` (nil when none or several have that name).
local function index_of(arr: any, key: any): number?
	if not J.is_arr(arr) then return nil end
	if type(key) == "number" then return if arr.items[key] ~= nil then key else nil end
	local found = nil
	for i, item in arr.items do
		if J.get(item, "name") == key.name then
			if found then return nil end
			found = i
		end
	end
	return found
end

local function child_of(parent: any, key: any): any
	if type(key) == "string" then return J.get(parent, key) end
	local at = index_of(parent, key)
	return if at then parent.items[at] else nil
end

local function parent_of(tree: any, path: { any }): any
	local node = tree
	for i = 1, #path - 1 do
		node = child_of(node, path[i])
		if node == nil then return nil end
	end
	return node
end

local function problems(tree: any, home: string): number
	return #Spheres.read(J.encode(tree), home).problems
end

-- The live links of `tree`, by the ID of the sphere that each one fills.
local function live_links(tree: any): { [string]: any }
	local out, links = {}, Spheres.based_on(tree)
	if J.is_obj(links) then
		for _, name in links.keys do
			local link = J.get(links, name)
			local id = J.get(link, "child_id")
			if type(id) == "string" and J.get(link, "detached") ~= true then out[id] = link end
		end
	end
	return out
end

function Edits.diff(before: any, after: any): { Change }
	local out: { Change } = {}
	diff(before, after, {}, out, nil, nil)
	if out[1] then
		local was, live = live_links(before), {}
		for id in live_links(after) do
			if was[id] then table.insert(live, id) end
		end
		table.sort(live)
		out[1].live = live
	end
	return out
end

-- `value` without what the resolver writes on the `live` spheres.
local function authored(value: any, live: { [string]: any }): any
	if J.is_arr(value) then
		local out = {}
		for i, item in value.items do out[i] = authored(item, live) end
		return J.arr(out)
	end
	if not J.is_obj(value) then return value end
	local out, id = J.obj(), J.get(value, "template_id")
	local row = type(id) == "string" and live[id] ~= nil
	for _, key in value.keys do
		if row and table.find(inherited, key) then continue end
		local child = J.get(value, key)
		if key == "bundle_sources" and J.is_obj(child) then
			local kept = J.obj()
			for _, source in child.keys do
				if not live[source] then J.set(kept, source, J.get(child, source)) end
			end
			if #kept.keys == 0 then continue end
			child = kept
		end
		J.set(out, key, authored(child, live))
	end
	return out
end

-- Whether a change at `path` is one of the values the resolver writes.
local function resolved_value(tree: any, path: { any }, live: { [string]: any }): boolean
	if path[1] == "spheres" and table.find(inherited, path[3]) then
		local arr = J.get(tree, "spheres")
		local at = index_of(arr, path[2])
		local id = if at then J.get(arr.items[at], "template_id") else nil
		return type(id) == "string" and live[id] ~= nil
	end
	return path[3] == "bundle_sources" and live[path[4]] ~= nil
end

local function put_back(work: any, c: Change)
	local key = c.path[#c.path]
	if c.order then
		reorder(J.get(work, "spheres"), c.before)
	elseif key == nil then
		local copy = J.copy(c.before)
		work.keys, work.map = copy.keys, copy.map
	elseif type(key) == "string" then
		put(parent_of(work, c.path), { key = key, value = J.copy(c.before), at = c.at_before })
	else
		local parent = parent_of(work, c.path)
		parent.items[index_of(parent, key) :: number] = J.copy(c.before)
	end
end

-- The `also_use` that a link names: `current` while it holds those spheres,
-- else the link's order first, as the resolver writes it.
local function uses(link: any, current: any): any
	local delta = J.get(J.get(link, "overrides"), "also_use")
	local add, order = J.get(delta, "add"), J.get(delta, "order")
	local named = if J.is_arr(add) then add.items else {}
	local held = if J.is_arr(current) then current.items else {}
	local same_members = #held == #named
	for _, name in named do same_members = same_members and table.find(held, name) ~= nil end
	if same_members then return current end
	local out = {}
	for _, list in { if J.is_arr(order) then order.items else {}, named } do
		for _, name in list do
			if table.find(named, name) and not table.find(out, name) then table.insert(out, name) end
		end
	end
	return if #out > 0 then J.arr(out) else nil
end

function Edits.revert(changes: { Change }): Op
	return restore(function(tree, home, resolve)
		-- Removals first; then the old indices place the keys that return.
		local order = table.clone(changes)
		table.sort(order, function(x: Change, y: Change)
			if (x.before == nil) ~= (y.before == nil) then return x.before == nil end
			return (x.at_before or 0) < (y.at_before or 0)
		end)
		-- A link that is live now and after this Undo derives its sphere's
		-- values. Saved steps hold them too: neither check nor put them back.
		-- A sphere that had no live link at the edit owned what the step holds.
		local live = live_links(tree)
		local saved = changes[1] and changes[1].live
		if saved then
			for id in live do
				if not table.find(saved, id) then live[id] = nil end
			end
		end
		if next(live) ~= nil then
			local linked = J.copy(tree)
			local applied = pcall(function()
				for _, c in order do
					if c.path[1] ~= "spheres" then put_back(linked, c) end
				end
			end)
			if applied then
				local after = live_links(linked)
				for id in live do live[id] = after[id] end
			end
		end
		local function unchanged(now: any, expected: any): boolean
			return same(now, expected) or (next(live) ~= nil and same(authored(now, live), authored(expected, live)))
		end
		for _, c in changes do
			local key = c.path[#c.path]
			if c.order then
				local arr = J.get(tree, "spheres")
				if not J.is_arr(arr) or not same(names_of(arr), c.after) then return nil, changed end
				continue
			end
			if key == nil then
				if not unchanged(tree, c.after) then return nil, changed end
				continue
			end
			if resolved_value(tree, c.path, live) then continue end
			local parent = parent_of(tree, c.path)
			if parent == nil or (if type(key) == "string" then not J.is_obj(parent) else not J.is_arr(parent))
				or not unchanged(child_of(parent, key), c.after) then return nil, changed end
		end
		-- The spheres whose projects folder the revert may set, by index,
		-- with the folder they hold now.
		local spheres, folders = J.get(tree, "spheres"), {}
		for _, c in changes do
			if c.path[1] == "spheres" and c.path[2] ~= nil and (c.path[3] == nil or c.path[3] == "projects_folder") then
				local at = index_of(spheres, c.path[2]) :: number
				folders[at] = J.get(spheres.items[at], "projects_folder") or false
			end
		end
		-- A refusal leaves the file as it was: work on a copy.
		local work = J.copy(tree)
		for _, c in order do
			if not resolved_value(tree, c.path, live) then put_back(work, c) end
		end
		-- A whole row that came back keeps the values its live link derives
		-- now. `also_use` is not inherited: the link alone names it.
		if next(live) ~= nil then
			local now = {}
			for _, node in J.get(tree, "spheres").items do
				local id = J.get(node, "template_id")
				if type(id) == "string" then now[id] = node end
			end
			for _, node in J.get(work, "spheres").items do
				local id = J.get(node, "template_id")
				local link = if type(id) == "string" then live[id] else nil
				if not link then continue end
				for _, field in inherited do
					local value = if field == "also_use" then uses(link, J.get(now[id], field)) else J.get(now[id], field)
					if value == nil then J.del(node, field) else J.set(node, field, J.copy(value)) end
				end
			end
		end
		-- As the folder edit's own Undo: a folder that comes back must not
		-- belong to another sphere now.
		for at, was in folders do
			local node = J.get(work, "spheres").items[at]
			local folder = J.get(node, "projects_folder")
			if type(folder) == "string" and not same(folder, was or nil) then
				local holders, unknown = folder_holders(work, folder, home, resolve)
				if unknown then return nil, changed end
				for holder in holders do
					if holder ~= J.get(node, "name") then return nil, changed end
				end
			end
		end
		-- Nor may it leave a reference to a sphere it renames or removes, or
		-- any other value the file did not have wrong already.
		if problems(work, home) > problems(tree, home) then return nil, changed end
		-- Without the saved IDs a link made since the edit can hide all of it:
		-- never report an Undo that changes nothing.
		if not saved and same(work, tree) then return nil, changed end
		tree.keys, tree.map = work.keys, work.map
		local back: { Change } = {}
		for i, c in changes do
			back[i] = { path = c.path, before = c.after, after = c.before, at_before = c.at_after, at_after = c.at_before, order = c.order, live = c.live }
		end
		return Edits.revert(back), nil
	end)
end

function Edits.encode_changes(changes: { Change }): any
	local rows = J.arr()
	for _, c in changes do
		local row, path = J.obj(), J.arr()
		for _, key in c.path do
			local value = key
			if type(key) == "number" then value = J.num(key)
			elseif type(key) == "table" then
				value = J.obj()
				J.set(value, "name", key.name)
			end
			table.insert(path.items, value)
		end
		J.set(row, "path", path)
		if c.before ~= nil then J.set(row, "before", c.before) end
		if c.after ~= nil then J.set(row, "after", c.after) end
		if c.at_before then J.set(row, "ab", J.num(c.at_before)) end
		if c.at_after then J.set(row, "aa", J.num(c.at_after)) end
		if c.order then J.set(row, "order", true) end
		-- An older Edit spheres ignores this key.
		if c.live then J.set(row, "live", J.arr(c.live)) end
		table.insert(rows.items, row)
	end
	return rows
end

function Edits.decode_changes(rows: any): { Change }?
	if not J.is_arr(rows) or #rows.items == 0 then return nil end
	local out: { Change } = {}
	for _, row in rows.items do
		local path = J.get(row, "path")
		if not J.is_arr(path) then return nil end
		local keys = {}
		for _, key in path.items do
			local name = J.get(key, "name")
			local value = if J.is_num(key) then J.number(key) elseif type(key) == "string" then key
				elseif type(name) == "string" then { name = name } else nil
			if value == nil then return nil end
			table.insert(keys, value)
		end
		table.insert(out, { path = keys, before = J.get(row, "before"), after = J.get(row, "after"),
			at_before = J.number(J.get(row, "ab")), at_after = J.number(J.get(row, "aa")),
			order = J.get(row, "order") == true or nil,
			live = if J.is_arr(J.get(row, "live")) then J.get(row, "live").items else nil })
	end
	return out
end

-- Use a working tree for a batch. A late refusal cannot leave its earlier
-- steps applied. Single edits validate their own scope before writing.
-- A placement caller that supplies a resolver gives the active and primary
-- roots in resolved form. Resolve file keys to that same form before editing.
function Edits.apply(tree: any, op: Op, home: string, resolve: ResolvePath?, keep_last: boolean?): (Op?, string?)
	local maintain_last = keep_last ~= true
	if op.kind ~= "batch" then return apply(tree, op, home, resolve, maintain_last) end
	local pending = J.copy(tree)
	local inverse, err = apply(pending, op, home, resolve, maintain_last)
	if inverse and same(tree, pending) then return nil, nil end
	if inverse then tree.keys, tree.map = pending.keys, pending.map end
	return inverse, err
end

return Edits
