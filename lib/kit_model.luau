--!nonstrict
local Model = {}
Model.KINDS = { skill = "Skills", rule = "Rules", mcp = "MCP servers", agent = "Subagents", command = "Commands", extension = "Extensions" }
local ORDER = { "skill", "rule", "mcp", "agent", "command", "extension" }
local OUTSIDE = "Project and package sources"
local CLOSED = { label = "Not attached", reason = "omp did not load this item for the sphere's projects folder", tone = "absent" }
local SHELF = { label = "On the Shelf", reason = "omp does not load items from the Shelf", tone = "off" }
-- spheres/src/kit/discover.ts: omp checked the folder and loaded no item of that name. The view names the folder.
local NOT_LOADED = "omp does not load it"
local ROW_NOTICES = { ["broken-skill"] = "skill", ["rule-secret"] = "rule", ["mcp-start-failure"] = "mcp",
	["learned-skill"] = "skill", ["unused-skill"] = "skill" }

-- A token count in its short form: ≈630, ≈3.4k.
function Model.tokens(total)
	return if total >= 1000 then "≈" .. (string.format("%.1f", total / 1000):gsub("%.0$", "")) .. "k" else "≈" .. tostring(total)
end

function Model.short(path, home)
	local path_key = path:gsub("^/private/tmp/", "/tmp/")
	local home_key = home and home:gsub("^/private/tmp/", "/tmp/")
	if home_key and path_key:sub(1, #home_key + 1) == home_key .. "/" then return "~" .. path_key:sub(#home_key + 1) end
	return path
end

-- Free text that names a path below home (an omp or CLI reason) says it as ~/…
function Model.tilde(text, home)
	if type(text) ~= "string" or not home then return text end
	local key = home:gsub("^/private/tmp/", "/tmp/")
	local roots = if key:sub(1, 5) == "/tmp/" then { "/private" .. key, key } else { key }
	for _, root in roots do
		text = text:gsub((root:gsub("%p", "%%%0")) .. "/", "~/")
	end
	return text
end

-- A path as a heading or a notice may show it: below home as ~/…, else none
-- (the bundle's name stands for it; the details and the tip keep it whole).
function Model.home_path(path, home)
	local short = Model.short(path, home)
	return if short:sub(1, 1) == "~" then short else nil
end

function Model.pattern_change(change)
	return (if change.added then "Add " else "Remove ") .. change.mode .. " pattern " .. change.member .. " · " .. change.list .. " · Not checked"
end

local function source_kind(setting)
	return if setting == "skills.customDirectories" then "skill" elseif setting == "extensions" then "extension" else "bundle"
end

local function source_scope(change, show_unchecked)
	local when = if change.forecast then "" elseif change.git == "with" then " · With Git" elseif change.git == "without" then " · Without Git" else ""
	return when .. (if show_unchecked and change.unchecked then " · Not checked" else "")
end

function Model.source_change(change, home, show_unchecked)
	return (if change.added then "New " else "Remove ") .. source_kind(change.setting) .. " source: "
		.. Model.short(change.path, home) .. source_scope(change, show_unchecked)
end

function Model.source_order(order, home, show_unchecked)
	local function paths(files)
		local short = {}
		for i, file in files do short[i] = Model.short(file, home) end
		return table.concat(short, " → ")
	end
	local kind = source_kind(order.setting)
	return kind:sub(1, 1):upper() .. kind:sub(2) .. " source order" .. source_scope(order, show_unchecked),
		(if order.forecast then "Without Git: " else "Before: ") .. paths(order.before),
		(if order.forecast then "With Git: " else "After: ") .. paths(order.after)
end

function Model.owner(owner)
	if not owner or owner.kind == "kit" or owner.kind == "consented" then return nil end
	-- A plain folder with no other owner: the first change asks (decision 20.2).
	if owner.kind == "unmanaged" and (owner.reason == nil or owner.reason == "No consent on this host") then
		return "Kit asks before its first change here"
	end
	return owner.reason or ({ chezmoi = "chezmoi source", stow = "Stow package", git = "Another Git repository",
		package = "Installed by omp", ["skills-cli"] = "Installed by npx skills" })[owner.kind]
		or "Kit cannot verify the owner"
end

function Model.cell(item, column)
	if item.group.kind == "shelf" then return SHELF end
	if not column then return { label = "Unknown", reason = "No sphere selected", tone = "unknown" } end
	if not column.checked then
		return { label = if column.reason and column.reason:find("Varies by project", 1, true) then "Varies by project" else "Unknown",
			reason = column.reason, tone = "unknown" }
	end
	local at = tostring(item.index)
	local cell = column.cells[at]
	-- A light scan's column (kit_state `merge_scan`): only an item that changed since the check reads Unknown.
	if column.stale and not cell and not (column.known and column.known[at]) then
		return { label = "Unknown", reason = "The source changed since the last check", tone = "unknown" }
	end
	return cell or CLOSED
end

local function display(item, raw)
	local reason = raw.reason
	if raw.state == "unknown" then return { label = "Unknown", reason = reason, tone = "unknown", received = true } end
	if raw.state == "open" then
		local namespaced = raw.loadedAs and raw.loadedAs ~= item.name
		return { label = if namespaced then "Namespace" else "Available", reason = if namespaced then "omp loads this item as " .. raw.loadedAs else "omp loads this item",
			tone = if namespaced then "namespace" else "open", tokens = raw.tokens, received = true,
			loaded_as = if namespaced then raw.loadedAs else nil }
	end
	if raw.list then
		local close = raw.policyClose
		local member = close and close.member
		local pattern = member and member ~= item.kind .. ":" .. item.name
		if close and close.reason == "restricted" then
			local scope = if pattern then " Only an allow of the same pattern opens it." else " The sphere needs an allow."
			return { label = "Not allowed", reason = "Restricted list " .. raw.list .. " closes " .. member .. "." .. scope, tone = "restricted", list = raw.list, manual = true }
		end
		local detail = if pattern then "List " .. raw.list .. " denies every skill that matches " .. member .. "."
			else "List " .. raw.list .. " denies every attached item of this kind with the name " .. item.name .. "."
		return { label = "Denied", reason = detail, tone = "deny", list = raw.list, manual = pattern,
			pattern = if pattern then member:match("^[^:]+:(.+)$") or member else nil }
	end
	if item.disabled or reason == "Off in its source file" then
		return { label = "Off in file", reason = "The source file turns this item off", tone = "off", fault = true, file = true }
	end
	-- omp skipped the file for a cause that the file or its folder sets: a fault to fix there.
	if raw.cause then return { label = "Not loaded", reason = reason, tone = "off", fault = true } end
	if reason and reason:sub(1, 12) == "Shadowed by " then
		return { label = "Lost", reason = reason, tone = "lost", fault = true }
	end
	return { label = "Not loaded", reason = reason, tone = "off", plain = reason == NOT_LOADED }
end

local function name(bundle, home)
	if bundle.kind == "global" then return "Global" end
	if bundle.kind == "learned" then return "Learned" end
	if bundle.kind == "spheres" then return "Spheres" end
	if bundle.kind == "shelf" then return if bundle.localShelf then "Local Shelf" else "Shelf" end
	if bundle.kind == "external" then return Model.home_path(bundle.path, home) or bundle.path:match("([^/]+)/*$") or bundle.path end
	return bundle.path:match("/([^/]+)/%.agents$") or bundle.path:match("/([^/]+)$") or bundle.path
end

function Model.key(item)
	return item.kind .. "\0" .. item.path .. "\0" .. item.name
end

-- The start context: its budget, each sphere's start cost and its warning. A probe changes it alone. A
-- warning's `heavy` names the heaviest items that put the sphere over its budget (by kind, path and name).
function Model.set_context(model, raw)
	model.start_budget, model.cost_by_sphere, model.cost_warnings = raw.startBudget, {}, {}
	for _, cost in raw.contextCosts or {} do
		model.cost_by_sphere[cost.sphere] = cost
	end
	for _, notice in raw.notices or {} do
		if notice.kind == "high-context-cost" and type(notice.startTokens) == "number" and type(notice.startBudget) == "number" then
			model.cost_warnings[notice.sphere] = notice
		end
	end
end

-- A rename is on disk: its row takes the new name and path at once, not only with the scan after the write.
function Model.rename(model, from, path, name)
	local index = model.by_key[from]
	local item = index and model.items[index]
	local to = item and Model.key({ kind = item.kind, path = path, name = name })
	if not to or model.by_key[to] then return end
	local same = item.same_name
	table.remove(same, table.find(same, item))
	item.name, item.path, item.key, item.rewritten = name, path, to, true
	model.by_key[from], model.by_key[to] = nil, index
	local k = item.kind .. "\0" .. name
	item.same_name = model.by_name[k] or {}
	model.by_name[k] = item.same_name
	table.insert(item.same_name, item)
	item.find = string.lower(name .. " " .. (item.description or "") .. " " .. item.group.label)
end

function Model.load(raw)
	local model = { home = raw.home, omp = raw.omp, columns = raw.columns, notices = {}, items = raw.items,
		bundles = {}, kinds = {}, by_key = {}, by_name = {}, notices_by_path = {},
		row_notices = {}, stack_by_bundle = {}, stack_scopes = {}, cost_by_sphere = {}, cost_warnings = {}, start_budget = raw.startBudget }
	model.policy_path = raw.policyFile
	model.kit_folder, model.default_kit_folder = raw.kitFolder, raw.defaultKitFolder
	-- Another host owns this Kit: the page shows it and changes nothing.
	model.managed_on = raw.managedOn
	-- omp-devbox-sync delivers this copy: the next push replaces it, so this host cannot take it over.
	model.delivered = raw.deliveredCopy == true
	local by_path, proactive_by_path, stack_spheres = {}, {}, {}
	Model.set_context(model, raw)
	for i, notice in raw.notices do
		if notice.kind == "high-context-cost" then
			continue
		elseif notice.kind == "stack-skills" then
			local request = notice.action.request
			local input = not (notice.existingBundle or notice.existingSource) and request and request.input or nil
			local hint = request and request.sourceHint
			local stack_key = if input and hint then input .. "\0" .. hint.tag .. "\0" .. hint.prefix else input
			local stack = if notice.dependency == "next" then "Next.js" elseif notice.dependency:sub(1, 10) == "@tanstack/" then "TanStack Intent" else notice.dependency
			local entry = { kind = notice.kind, sphere = notice.sphere, stack = stack, project = notice.project,
				input = input, source_hint = hint, stack_key = stack_key, existing_source = notice.existingSource,
				skills = notice.skills, message = notice.message, action = { label = notice.action.label }, index = i,
				-- Not now sets this suggestion aside in its sphere until the package's version changes.
				left_key = "stack\t" .. notice.sphere .. "\t" .. notice.dependency .. "@" .. tostring(notice.packageVersion) }
			model.row_notices[i] = entry
			local bundle = model.stack_by_bundle[notice.bundle]
			if not bundle then bundle = {}; model.stack_by_bundle[notice.bundle] = bundle end
			table.insert(bundle, i)
			if stack_key then
				local scope = stack_spheres[stack_key]
				if not scope then scope = {}; stack_spheres[stack_key] = scope end
				if not scope[notice.sphere] then
					scope[notice.sphere] = true
					model.stack_scopes[stack_key] = (model.stack_scopes[stack_key] or 0) + 1
				end
			end
		elseif ROW_NOTICES[notice.kind] then
			if notice.path then
				local matches = proactive_by_path[notice.path]
				if not matches then matches = {}; proactive_by_path[notice.path] = matches end
				table.insert(matches, i)
				model.row_notices[i] = {
					kind = notice.kind, path = notice.path, category = notice.category, line = notice.line,
					skill = notice.skill, sphere = notice.sphere, name = notice.name,
					message = if notice.kind == "learned-skill" or notice.kind == "unused-skill" then notice.message else nil,
					action = { label = notice.action.label },
				}
			end
		else
			table.insert(model.notices, notice)
			if notice.path then model.notices_by_path[notice.path] = notice.message end
		end
	end
	for _, bundle in raw.bundles do
		bundle.label, bundle.rows = name(bundle, raw.home), {}
		by_path[bundle.path] = bundle
		bundle.order = #model.bundles + 1
		table.insert(model.bundles, bundle)
	end
	local outside = { path = OUTSIDE, label = OUTSIDE, kind = "outside", rows = {}, owner = { reason = "omp finds these sources for a project" } }
	for _, kind in ORDER do model.kinds[kind] = { path = kind, label = Model.KINDS[kind], rows = {} } end
	for i, item in model.items do
		item.index, item.key = i, Model.key(item)
		-- A light refresh carries discovered rows forward from the last model; drop what that load derived.
		item.proactive, item.proactive_fault, item.fault, item.fault_label = nil, nil, nil, nil
		item.group = by_path[item.bundle] or outside
		-- A server only in the devbox record is not in any file Kit could change.
		item.read_only = if model.managed_on or item.unavailable then true else nil
		-- The project entries that deny the item (`projectDeny`, indexes into `projectEntries`), as rows.
		item.project_denies = nil
		if raw.projectEntries and item.projectDeny then
			local lift = {}
			for _, k in item.projectLift or {} do lift[k] = true end
			item.project_denies = {}
			for _, k in item.projectDeny do
				local entry = raw.projectEntries[k]
				if entry then table.insert(item.project_denies, { project = entry.project, list = entry.list, lift = lift[k] }) end
			end
		end
		item.find = string.lower(item.name .. " " .. (item.description or "") .. " " .. item.group.label)
		for _, index in proactive_by_path[item.path] or {} do
			local notice = model.row_notices[index]
			if ROW_NOTICES[notice.kind] ~= item.kind or (notice.name and notice.name ~= item.name)
				or (notice.skill and notice.skill ~= item.name) then continue end
			item.proactive = item.proactive or {}
			table.insert(item.proactive, index)
			if notice.kind == "unused-skill" then notice.item = i
			elseif notice.kind == "learned-skill" then item.find ..= " " .. string.lower(notice.message)
			else item.proactive_fault = true end
		end
		model.by_key[item.key] = i
		local k = item.kind .. "\0" .. item.name
		local same = model.by_name[k]
		if not same then same = {}; model.by_name[k] = same end
		table.insert(same, item)
		item.same_name = same
		table.insert(item.group.rows, item)
		if model.kinds[item.kind] then table.insert(model.kinds[item.kind].rows, item) end
	end
	if #outside.rows > 0 then table.insert(model.bundles, outside) end
	for _, kind in ORDER do
		table.sort(model.kinds[kind].rows, function(a, b)
			if a.name ~= b.name then return a.name < b.name end
			return a.path < b.path
		end)
	end
	local rank = { sphere = 1, external = 2, package = 3, outside = 3, global = 4, learned = 5, spheres = 6, shelf = 7 }
	table.sort(model.bundles, function(a, b)
		if rank[a.kind] ~= rank[b.kind] then return rank[a.kind] < rank[b.kind] end
		return (a.order or math.huge) < (b.order or math.huge)
	end)
	for i, col in model.columns do
		col.index, col.count, col.tokens, col.mcp = i, 0, 0, 0
		col.checked = col.checked or col.estimated
		col.bundles_by_path, col.summary, col.deny_lists = {}, {}, {}
		for _, path in col.bundles or {} do col.bundles_by_path[Model.short(path, raw.home)] = true end
		local own = col.project and (col.project:gsub("/+$", "") .. "/.agents")
		col.own = own and by_path[own]
		if not col.own then
			for _, bundle in model.bundles do if bundle.ownSphere == col.name then col.own = bundle; break end end
		end
		-- Where Give moves an item: the sphere's own bundle, which a first move makes when it does not exist yet.
		col.home = if col.own and not col.own.managedSource then col.own else nil
		if col.own and col.own.exists == false then col.own = nil end
		col.raw_cells, col.cells = col.cells, {}
		for index, raw_cell in col.raw_cells do
			local item = model.items[tonumber(index)]
			local cell = display(item, raw_cell)
			col.cells[index] = cell
			-- The item's fault keeps the full reason; the cell says it in short.
			if cell.fault and not item.fault then item.fault, item.fault_label = cell.reason, cell.label end
			Model.say(model, item, cell)
			if cell.tone == "deny" then col.deny_lists[cell.list] = true end
			if cell.received and cell.tone ~= "unknown" and not raw_cell.alias then
				col.count += 1
				col.tokens += cell.tokens or 0
				if item.kind == "mcp" and not cell.tokens then col.mcp += 1 end
				local summary = col.summary[item.group]
				if not summary then summary = { count = 0, tokens = 0 }; col.summary[item.group] = summary end
				summary.count += 1
				summary.tokens += cell.tokens or 0
			end
		end
	end
	for _, item in model.items do item.notice = model.notices_by_path[item.path] end
	return model
end

-- A Lost cell's reason names the file whose item took the name ("Shadowed by /…/review/agents/test-runner.md").
-- Said as that item's bundle, since both have one name: "Name taken by review"; a file Kit does not list keeps its short path.
function Model.lost_to(model, item, reason)
	local path = type(reason) == "string" and reason:match("^Shadowed by (.+)$")
	if not path then return reason end
	for _, other in model.by_name[item.kind .. "\0" .. item.name] or {} do
		if other ~= item and other.path == path then return "Name taken by " .. other.group.label end
	end
	return "Name taken by " .. Model.short(path, model.home)
end

-- A cell's reason as the page says it: no absolute path. A Lost cell keeps the
-- file that took the name in `full`, for the tip.
function Model.say(model, item, cell)
	if cell.tone == "lost" then
		cell.full = cell.reason
		cell.reason = Model.lost_to(model, item, cell.reason)
	elseif cell.reason then cell.reason = Model.tilde(cell.reason, model.home) end
end

-- The spheres that get the item and have a projects folder, the one in view
-- first: where a project can turn it off.
function Model.project_spheres(model, item, current)
	local out = {}
	for _, col in model.columns do
		local tone = Model.cell(item, col).tone
		if (tone == "open" or tone == "namespace") and col.project then
			table.insert(out, if col.index == current then 1 else #out + 1, col)
		end
	end
	return out
end

-- An absolute path without `.`, `..` or repeated slashes, so two spellings of a folder match.
function Model.normal(path)
	local parts = {}
	for part in path:gmatch("[^/]+") do
		if part == ".." then table.remove(parts) elseif part ~= "." then table.insert(parts, part) end
	end
	return "/" .. table.concat(parts, "/")
end

-- The sphere whose projects folder holds `path`: the longest one.
function Model.folder_sphere(model, path)
	local key, found, length = Model.short(path, model.home), nil, 0
	for _, col in model.columns do
		if not col.project then continue end
		local root = Model.short(col.project, model.home):gsub("/+$", "")
		if (key == root or key:sub(1, #root + 1) == root .. "/") and #root > length then found, length = col, #root end
	end
	return found
end

-- A possible secret that the reader called not a secret: the record names the rule's file and line and
-- holds the file's mtime, so the notice comes back once the file changes.
function Model.notice_key(notice)
	return "secret\t" .. notice.path .. "\t" .. tostring(notice.line)
end

-- An item's notices that are faults, without the ones the reader set aside (`left`).
function Model.apply_left(model, left)
	for _, item in model.items do
		if item.proactive then
			local fault = nil
			for _, index in item.proactive do
				local n = model.row_notices[index]
				if n.kind == "rule-secret" then
					n.left = (item.mtime ~= nil and left ~= nil and left[Model.notice_key(n)] == item.mtime) or nil
				end
				if n.kind ~= "unused-skill" and n.kind ~= "learned-skill" and not n.left then fault = true end
			end
			item.proactive_fault = fault
		end
	end
end

function Model.reach(item, column)
	local cell = Model.cell(item, column)
	if not cell.list then return cell.reason end
	local others = {}
	for _, twin in item.same_name do
		if twin ~= item and Model.cell(twin, column).list == cell.list then
			table.insert(others, Model.short(twin.path))
		end
	end
	return cell.reason .. (if #others > 0 then " It also closes: " .. table.concat(others, ", ") .. "." else "")
end

function Model.project_cell(model, item, result)
	for _, raw in result.cells do
		if Model.key(raw) == item.key then
			local cell = display(item, raw)
			Model.say(model, item, cell)
			return cell
		end
	end
	if result.status == "checked" then return CLOSED end
	local notice = result.notices[#result.notices]
	return { label = "Unknown", reason = notice and Model.tilde(notice.message, model.home), tone = "unknown" }
end

-- Keep a dismissal for each server, since one MCP file can hold several.
-- New learned skills keep a separate record by path in `st.seen`.
function Model.seen_key(item)
	return item.kind .. "\t" .. item.name .. "\t" .. item.path
end

function Model.is_new(st, item)
	return item.group.kind == "learned" and item.mtime ~= nil and st.seen[item.path] ~= item.mtime
end

-- An item with a mark: a fault, a new learned skill, or a state that closes
-- it in the sphere in view (a list, a file, a loss). A long bundle's fold
-- never hides one. Not checked and not attached are plain.
function Model.marked(st, item, col)
	if item.notice or item.proactive_fault or Model.is_new(st, item) then return true end
	-- Every Shelf item is off in every sphere: that is no mark of its own.
	if not col or item.group.kind == "shelf" then return false end
	local cell = Model.cell(item, col)
	return cell.fault == true or (cell.tone ~= "open" and cell.tone ~= "namespace" and cell.tone ~= "absent" and cell.tone ~= "unknown")
end

-- A file that Kit cannot read stays a fault until it is fixed. A state that
-- a file sets on purpose (off in file, a namespace, a loss) can be left as it
-- is, and returns when the file changes.
function Model.is_fault(st, item)
	-- Left out on purpose by the devbox copy: the detail says why; it is not a fault here.
	if item.unavailable then return false end
	if item.notice or item.proactive_fault then return true end
	if not (item.fault or item.disabled) then return false end
	return not (item.mtime ~= nil and st.left ~= nil and st.left[Model.seen_key(item)] == item.mtime)
end

-- What the open review can set aside: a new skill (Keep), or a fault that is a state its file sets on purpose,
-- not a notice (Dismiss). The record holds the file's mtime, so an item that a rename just wrote waits for the
-- scan that reads its new one (`rewritten`): a record of the old one would bring it back.
function Model.can_leave(st, item)
	if item.mtime == nil or item.rewritten then return false end
	if st.review == "new" then return Model.is_new(st, item) end
	return st.review == "fault" and not item.notice and not item.proactive_fault and Model.is_fault(st, item)
end

-- Each fault has one row: an item or a scan notice with no item.
function Model.review(model, seen, left)
	local st = { seen = seen, left = left }
	Model.apply_left(model, left)
	local new, faults, paths = 0, 0, {}
	for _, item in model.items do
		paths[item.path] = true
		if Model.is_new(st, item) then new += 1 end
		if Model.is_fault(st, item) then faults += 1 end
	end
	model.orphans = {}
	for _, notice in model.notices do
		if not (notice.path and paths[notice.path]) then table.insert(model.orphans, notice) end
	end
	return new, faults + #model.orphans
end

-- A fault can prevent omp from loading an item in a bundle that the sphere
-- gets: such an item stays in the sphere's list, not under "does not get".
function Model.attached_fault(model, item, col)
	return item.proactive_fault == true and Model.attached(model, item, col)
end

-- The sphere uses the item's bundle: its own, an "Also use", Global or Learned.
function Model.attached(model, item, col)
	local bundle = item.group
	return bundle == col.own or bundle.kind == "global"
		or bundle.kind == "learned" or col.bundles_by_path[Model.short(bundle.path, model.home)] == true
end

-- The sphere in view does not get the item, and no fault of its own keeps it
-- in the sphere's list: the phone puts it under "Not loaded".
function Model.out(model, item, col)
	return col ~= nil and Model.cell(item, col).tone == "absent" and not Model.attached_fault(model, item, col)
end

-- A scan notice that names no item has no row: the faults review lists each one that Find matches, by its words
-- and its path, as it reads an item's.
function Model.orphans_matching(st)
	local out = {}
	local query = string.lower(st.query.text)
	for i, notice in (st.review == "fault" and st.model.orphans) or {} do
		if query == "" or string.find(string.lower(notice.message .. " " .. (notice.path or "")), query, 1, true) then
			table.insert(out, { index = i, notice = notice })
		end
	end
	return out
end

function Model.groups(st)
	local model = st.model
	local sources = model.bundles
	if st.review then
		sources = { { path = "@review", kind = "review", rows = model.items,
			label = if st.review == "fault" then "Faults" else "New learned skills" } }
	elseif st.by_kind then
		sources = {}
		for _, kind in ORDER do table.insert(sources, model.kinds[kind]) end
	end
	local groups, rest = {}, {}
	-- The review count covers the whole kit. A chosen sphere only changes the cells.
	local col = not st.review and st.only and model.columns[st.column]
	local selected_sphere = col and col.name
	local query = string.lower(st.query.text)
	-- A review lists all that its count holds, also while the Shelf is hidden.
	local hide_shelf = st.hide_shelf and not st.review
	for _, source in sources do
		if hide_shelf and source.kind == "shelf" then continue end
		local rows = {}
		for _, item in source.rows do
			if hide_shelf and item.group.kind == "shelf" then continue end
			if query ~= "" and not item.find:find(query, 1, true) then continue end
			if st.review == "fault" and not Model.is_fault(st, item) then continue end
			if st.review and st.review ~= "fault" and not Model.is_new(st, item) then continue end
			if col and col.checked and Model.cell(item, col) == CLOSED then
				table.insert(if Model.attached_fault(model, item, col) then rows else rest, item)
			else table.insert(rows, item) end
		end
		-- Keep a missing bundle with a project assignment so it can still be detached.
		-- Otherwise an empty bundle shows only when its folder exists, or it is the Shelf.
		local stack_notice = false
		if not st.by_kind and not st.review and query == "" then
			for _, index in model.stack_by_bundle[source.path] or {} do
				local notice = model.row_notices[index]
				if (not selected_sphere or notice.sphere == selected_sphere) and not (st.left and st.left[notice.left_key]) then stack_notice = true; break end
			end
		end
		if #rows > 0 or stack_notice or (not st.by_kind and not st.review and query == "" and (source.kind == "shelf"
			or (#source.rows == 0 and (source.other or (source.kind == "sphere" and (source.exists or source.plainDirectory or source.projects)))))) then
			table.insert(groups, { source = source, rows = rows })
		end
	end
	if #rest > 0 then table.insert(groups, { source = { path = "@rest", label = col.name .. " does not get", kind = "rest" }, rows = rest }) end
	return groups
end

return Model
