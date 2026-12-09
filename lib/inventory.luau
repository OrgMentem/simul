--!nonstrict
-- One project identity per host and Git common directory (or real path).
-- Keep the complete evidence map separate from the cards Discovery shows.
local Choices = require("./sphere_choices")
local Spheres = require("./spheres")
local Inventory = { VERSION = 1, DEFAULT = "30" }

-- Gaps the next pass closes by itself: it starts from this pass's header and
-- Git caches (tools/project-inventory.ts) and goes further.
local PASSING = { ["Scan time limit"] = true, ["omp history scan limit"] = true, ["Project inventory has not finished"] = true }

-- The gaps a person should see: those no later pass closes by itself.
function Inventory.lasting(gaps)
	local out = {}
	for _, gap in gaps do if not PASSING[gap] then table.insert(out, gap) end end
	return out
end

local function first(t)
	return string.match(t, "([^/]+)$") or t
end

local function order(a, b)
	return a.path < b.path
end

function Inventory.request(reg, home)
	local fixed, paths, roots = {}, {}, {}
	local choices = Choices.read(reg.tree, home)
	local function add(path, strong)
		local p = Spheres.norm(path, home)
		if not p or p == home or p == "/" then return end
		paths[p] = strong or paths[p] or false
	end
	for path in reg.placements do add(path, true) end
	for path in choices.inc do add(path, false) end
	for _, sphere in reg.spheres do
		local path = Spheres.projects_folder(sphere, home)
		if path and path ~= home and path ~= "/" then
			table.insert(roots, { path = path, folders = sphere.discover == "folders" })
		end
		for _, a in sphere.auto_adds do
			if a.kind == "folder" then
				add(a.value, true)
				if a.value ~= home and a.value ~= "/" then table.insert(roots, { path = a.value, folders = false }) end
			end
		end
	end
	for path, explicit in paths do table.insert(fixed, { path = path, explicit = explicit }) end
	table.sort(fixed, order)
	table.sort(roots, order)
	return fixed, roots
end

function Inventory.panes(api)
	local rows = {}
	local ok, listed = pcall(function() return api.pane.list() end)
	if not ok then return rows, { "Tern panes" } end
	for _, p in listed do
		if type(p.pane) ~= "number" then continue end
		table.insert(rows, { pane = p.pane, cwd = p.cwd, program = p.program, kind = p.kind,
			parked = p.parked, state = if p.exited then "exited" elseif p.busy then "working" else nil })
	end
	return rows, {}
end

function Inventory.checkout(card, choice, home)
	if choice then
		local selected = Spheres.norm(choice, home)
		if selected then
			for _, dir in card.folders do
				if Spheres.place_key(dir) == Spheres.place_key(selected) then return dir, "Selected checkout" end
			end
			local alias = card.aliases and card.aliases[Spheres.place_key(selected)]
			if alias then return alias, "Selected checkout" end
		end
	end
	if card.live then return card.live, "Live checkout" end
	if card.primary then return card.primary, "Primary checkout" end
	return card.folders[1], "Known folder"
end

function Inventory.project(snapshot, reg, home, period, now)
	local choices = Choices.read(reg.tree, home)
	local span = (tonumber(period) or 0) * 86400
	local groups, by_repo, paths, history, cards, names = {}, {}, {}, {}, {}, {}
	local next_expiry
	for _, repo in snapshot.repos do by_repo[repo.key] = repo end
	local function evidence(spelling, primary, checkout)
		local key = Spheres.place_key(spelling)
		paths[key] = paths[key] or { primary = if primary and primary ~= key then primary else nil, checkout = checkout }
	end
	for _, row in snapshot.rows do
		local spelling, real = Spheres.place_key(row.path), row.real and Spheres.place_key(row.real)
		local repo = row.repo and by_repo[row.repo]
		local checkout = Spheres.place_key(row.checkout or real or spelling)
		local primary = repo and repo.primary and Spheres.place_key(repo.primary) or nil
		local counterpart = if primary and Spheres.under(real or spelling, checkout) then primary .. string.sub(real or spelling, #checkout + 1) else nil
		evidence(spelling, counterpart, checkout)
		if real and real ~= spelling then evidence(real, counterpart, checkout) end
		if row.at then history[spelling] = { path = spelling, at = row.at, missing = not real } end
		local id = snapshot.host .. "\0" .. (row.repo or checkout)
		local g = groups[id]
		if not g then
			g = { id = id, primary = primary or (if not repo and real then checkout else nil), checkout = checkout,
				folders = {}, branches = {}, aliases = {}, panes = {}, seen = {}, at = 0 }
			groups[id] = g
			for _, tree in if repo then repo.trees else {} do
				local path = Spheres.place_key(tree.path)
				evidence(path, primary, path)
				if tree.exists and not g.seen[path] then
					g.seen[path] = true
					table.insert(g.folders, path)
					g.branches[path] = tree.branch
				end
			end
		end
		if not g.seen[checkout] then g.seen[checkout] = true; table.insert(g.folders, checkout) end
		g.aliases[spelling] = checkout
		if real then g.aliases[real] = checkout end
		g.at = math.max(g.at, row.at or 0, repo and repo.at or 0)
		for _, pane in row.panes or {} do
			local p = table.clone(pane)
			p.checkout = checkout
			table.insert(g.panes, p)
			if p.state ~= "exited" then
				if not g.live or checkout < g.live then g.live = checkout end
				g.source = if g.source == "Pane" or not p.session then "Pane" else "Named session"
			end
		end
		if row.fixed then g.fixed = true end
		local sphere = Choices.sphere_of(reg, spelling, home) or Choices.sphere_of(reg, checkout, home)
			or (if primary then Choices.sphere_of(reg, primary, home) else nil)
		local hidden = choices.out[spelling] or choices.out[checkout] or choices.out[primary or checkout]
		g.hidden = g.hidden or hidden
		if span > 0 and real and (not sphere or sphere.discover ~= "none") then
			local include = choices.inc[spelling] or choices.inc[checkout] or choices.inc[primary or checkout]
			local expiry = math.max(row.at or 0, repo and repo.at or 0) + span + 1
			local automatic = if row.folder then "Projects folder"
				elseif include and repo then "Included in Discovery"
				elseif repo and (row.scan or row.at) and expiry > now then
					(if row.at and row.at + span >= now then "Recent omp history" else "Recent Git activity") else nil
			if automatic then
				g.discovered = true
				g.discovery_source = g.discovery_source or automatic
				if not (row.folder or include) and (not next_expiry or expiry < next_expiry) then next_expiry = expiry end
			end
		end
	end
	for _, g in groups do
		local automatic = not g.live and not g.fixed
		if automatic and (not g.discovered or g.hidden) then continue end
		table.sort(g.folders)
		table.sort(g.panes, function(a, b) return a.pane < b.pane end)
		local dir = g.primary or g.live or g.folders[1]
		local name = first(dir)
		g.project = { cwd = dir, name = name, repo = automatic or nil }
		g.source = g.source or (if g.fixed then "Spheres file" else g.discovery_source)
		g.seen, g.discovery_source = nil, nil
		names[name] = (names[name] or 0) + 1
		table.insert(cards, g)
	end
	for _, g in cards do
		local name = g.project.name
		if names[name] > 1 then g.disambiguate = Spheres.short(g.project.cwd, home) end
	end
	table.sort(cards, function(a, b)
		if a.project.name ~= b.project.name then return a.project.name < b.project.name end
		return a.project.cwd < b.project.cwd
	end)
	return cards, paths, history, next_expiry
end

return Inventory
