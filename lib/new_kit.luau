--!nonstrict
-- The Kit of a new project (the New agent form's message step; lib/v_new_kit.luau draws it): what
-- its agents get, the bundles you can add, and what the start changes in the folder's own entry in the
-- spheres file (lib/actions.luau `use_bundles`). The spheres file says which bundles the project gets,
-- and the last Kit inventory (lib/kit_state.luau `snapshot`) what is in them: the form starts no scan.
--
-- Two guesses, each with its reason. Strong: the last project of this folder used the bundle (`guess`), or
-- most projects in the same folder do (`habit`), so it starts on. Weak (`suggest`): the name or the message
-- holds a topic word of a bundle that no sphere owns, so the line offers it, and only a tap adds it.
-- Your own choice wins over both.
--
-- On the sheet: `bundles` ([path] = on), your choices, and `kit_list` ({ cursor }), the open list.
local U = require("./ui")
local C = require("./contracts")
local J = require("./ojson")
local Spheres = require("./spheres")
local require = require("./once")(function(path) return (require(path)) end)

local NewKit = {}
-- Tern, or the tests' own.
NewKit.api = nil

-- Topic words --------------------------------------------------------------------

-- A word without its ending, so that "clips" finds "clip" and "trimmed" finds "trimming".
local function stem(word)
	for _, ending in { "ings", "ing", "ers", "ies", "es", "ed", "s" } do
		if #word - #ending >= 4 and string.sub(word, -#ending) == ending then
			word = string.sub(word, 1, -#ending - 1)
			if ending ~= "s" and #word > 4 and string.byte(word, -1) == string.byte(word, -2) then word = string.sub(word, 1, -2) end
			break
		end
	end
	return if #word > 4 and string.sub(word, -1) == "e" then string.sub(word, 1, -2) else word
end

-- `known` keeps the stem of each word, for a text that says the same words again and again.
local function each_word(text, visit, known)
	for word in string.gmatch(text, "[%w\128-\255]+") do
		local key = known and known[word]
		if key == nil then
			key = (utf8.len(word) or #word) >= 4 and stem(string.lower(word))
			if known then known[word] = key end
		end
		if key then visit(key, word) end
	end
end

-- Words that skills of every kind describe themselves with: no topic by themselves.
local PLAIN = {}
each_word([[action active advanced agent analyze another apply around asked asking auto available based before behind
	best block both branch build building bundle call case change check clean code command commit complete configure
	content context control convert copy cover craft create creating current custom data debug default design detail
	different directory discuss document domain edit error event every example existing explore extract feature file find
	first folder format full generate generating guidance guide handle help improve index input inspect install instead
	interface issue item keep know level list live load local long make manage merge message mode model modify name
	native need note offline open option order organize other output page parse path phase plan prepare primary process
	production project prompt provide pull push question quick read release remove repo report request require resolve
	result review route rule running save script search section select self send sent server service session setup share
	ship short show simple single skill skip source space specific start state step store stress style such support
	system table target task template test text their this through time title token tool topic total track tree type
	update using validate value verify version view watch when which while with word work workflow workspace write
	your]], function(key) PLAIN[key] = true end)

-- The topic words of the offered bundles that no sphere owns, each with its offer: in the bundle's item
-- names, or in two descriptions of its items, and in no other item. A bundle with a long list has plain
-- words left in it, so it needs two hits.
local BROAD = 20
local function topics(model, offered)
	local words, need, elsewhere, own = {}, {}, {}, {}
	for b, offer in offered do
		if not offer.from then own[b] = {} end
	end
	if next(own) == nil then return words, need end
	local known = {}
	for _, item in model.items do
		local seen = {}
		each_word(item.name, function(key) seen[key] = 2 end, known)
		each_word(string.sub(item.description or "", 1, 600), function(key) seen[key] = seen[key] or 1 end, known)
		local count = own[item.group]
		for key, weight in seen do
			if count then count[key] = (count[key] or 0) + weight end
			local at = elsewhere[key]
			elsewhere[key] = if at == nil then item.group elseif at == item.group then at else false
		end
	end
	for b, count in own do
		local n = 0
		for key, weight in count do
			if weight >= 2 and elsewhere[key] == b and not PLAIN[key] then
				words[key] = offered[b]
				n += 1
			end
		end
		need[offered[b]] = if n > BROAD then 2 else 1
	end
	return words, need
end

-- The bundle that `text` names most topic words of, and the first of them as you wrote it.
local function named(text, place)
	local hits, seen = {}, {}
	each_word(text, function(key, word)
		local offer = place.words[key]
		if not offer or seen[key] then return end
		seen[key] = true
		local hit = hits[offer]
		if hit then hit.n += 1 else hits[offer] = { n = 1, word = word } end
	end)
	local best, most = nil, 0
	for offer, hit in hits do
		if hit.n >= place.need[offer] and (hit.n > most or (hit.n == most and offer.at < best.at)) then best, most = offer, hit.n end
	end
	return best, best and hits[best].word
end

-- What the project gets ------------------------------------------------------------

local GROUPS = { { "skill", "skill", "skills" }, { "rule", "rule", "rules" }, { "agent", "subagent", "subagents" },
	{ "command", "command", "commands" }, { "extension", "extension", "extensions" } }

local function servers_text(names)
	if #names <= 2 then return table.concat(names, " · ") end
	return names[1] .. " · " .. names[2] .. " · +" .. (#names - 2)
end

local function cost(tokens, plus)
	return if tokens > 0 then require("./kit_model").tokens(tokens) .. (if plus then "+" else "") else nil
end

-- What an item adds to the start: a skill that hides from the model adds nothing. `tokens`: what Kit's
-- check of a sphere says of it.
local function weight(item, tokens)
	return if item.hidden then 0 else tokens or item.tokens or 0
end

-- omp loads one item of a name, and each file of rules.
local function id_of(item) return item.kind .. "\0" .. (if item.kind == "rule" then item.resolvedPath or item.path else item.name) end

-- Whether omp could load the item, whatever the policy says.
local function usable(item) return not (item.disabled or item.unavailable or item.skip or item.switchedOff) end

-- Adds an item to what a start loads: `skills`, the names of `servers`, `tokens`, and `plus` when the
-- tokens say too little. `known`: the tokens have it already.
local function count(start, item, tokens, known)
	if item.kind == "skill" then start.skills += 1
	elseif item.kind == "mcp" then table.insert(start.servers, item.name) end
	if known then return end
	start.tokens += weight(item, tokens)
	start.plus = start.plus or item.kind == "mcp" and not (tokens or item.tokens)
end

-- `unsure`: a deny with a pattern that only omp can match may take some of them.
local function skills_text(n, unsure)
	return (if unsure then "up to " else "") .. U.plural(n, "skill", "skills")
end

-- A bundle as the list shows it: its items that the policy leaves to this project.
local function describe(b, closes, loaded)
	local offer = { name = b.ownSphere or b.label, from = b.ownSphere, adds = {}, denied = {}, unsure = false }
	local counts, rows, all = {}, 0, { skills = 0, servers = {}, tokens = 0, plus = false }
	for _, item in b.rows do
		if not usable(item) then continue end
		local by, unsure = closes(item.kind .. ":" .. item.name)
		if by then
			by = string.match(by, "^[^:]+:(.+)$") or by
			if not table.find(offer.denied, by) then table.insert(offer.denied, by) end
			continue
		end
		rows += 1
		offer.unsure = offer.unsure or unsure
		counts[item.kind] = (counts[item.kind] or 0) + 1
		count(all, item)
		if not loaded[id_of(item)] then table.insert(offer.adds, item) end
	end
	if rows == 0 then return nil end
	local parts = {}
	for _, group in GROUPS do
		local n = counts[group[1]]
		if n then table.insert(parts, if group[1] == "skill" then skills_text(n, offer.unsure) else U.plural(n, group[2], group[3])) end
	end
	if #all.servers > 0 then table.insert(parts, servers_text(all.servers)) end
	offer.counts, offer.cost = table.concat(parts, " · "), cost(all.tokens, all.plus)
	return offer
end

-- Whether an entry for `folder` can hold bundles: not home, a sphere's folder or a folder above one
-- (spheres/src/spheres-file.ts `projectBundleScope`).
local function takes_bundles(reg, folder, home)
	if Spheres.under(home, folder) then return false end
	for _, sphere in reg.spheres do
		local root = Spheres.projects_folder(sphere, home)
		if root and Spheres.under(root, folder) then return false end
		for _, add in sphere.auto_adds do
			if add.kind == "folder" and Spheres.under(add.value, folder) then return false end
		end
	end
	return true
end

-- The name of a bundle's path, and the inventory's bundle with that name. The spheres file can reach a bundle
-- through a link (`names`), and it keeps the old path of a bundle that moved to the Kit folder. That old path
-- is the bundle's name here, so your choice stays with it when it moves there, and when Undo takes it back.
-- Then whether the bundle's folder is there, which the inventory can be too old to know.
local function bundles_by_name(model, reg, key_of)
	local names, kept, out = {}, {}, {}
	local editor = J.get(J.get(reg.tree, "editors"), "simul")
	local folder, moved = J.get(editor, "kit_folder"), J.get(editor, "adopted_bundles")
	for _, name in if type(folder) == "string" and J.is_obj(moved) then moved.keys else {} do
		local source = J.get(J.get(moved, name), "source")
		if type(source) ~= "string" then continue end
		local place, before = key_of(folder .. "/bundles/" .. name), key_of(source)
		names[place], kept[before] = before, place
	end
	for _, b in model.bundles do
		local path = key_of(b.path)
		local name = names[path] or key_of(b.movedFrom or b.path)
		names[path], out[name] = name, b
		for _, other in b.names or {} do names[key_of(other)] = name end
	end
	local function name_of(path)
		local key = key_of(path)
		return names[key] or key
	end
	local function there(path)
		local name = name_of(path)
		return require("./spheres_editor").exists(kept[name] or name)
	end
	return name_of, function(path) return out[name_of(path)] end, there
end

-- The bundles that most of the projects beside `folder` have in entries of their own. Each folder in the
-- same parent is one project, if Simul knows an agent or a session in it or the spheres file names it.
local function habits(ctx, reg, folder, offered, bundle_at, key_of)
	for _, offer in offered do offer.habit = nil end
	local parent = string.match(folder, "^(.*)/[^/]+$")
	if parent == nil or parent == "" then return end
	local beside, total = {}, 0
	local function project(cwd)
		local name = if Spheres.under(cwd, parent) then string.match(string.sub(cwd, #parent + 1), "^/([^/]+)") else nil
		if name == nil or parent .. "/" .. name == folder then return nil end
		if not beside[name] then beside[name] = {}; total += 1 end
		return if cwd == parent .. "/" .. name then beside[name] else nil
	end
	-- A Focus hides projects, and they count here.
	local all = table.clone(ctx)
	all.repo_projects = ctx.raw_repo_projects or ctx.repo_projects
	for _, known in require("./spheres_editor").projects(all) do project(key_of(known.cwd)) end
	-- `reg.projects` leaves out an entry with no bundle and no deny.
	local entries = J.get(reg.tree, "projects")
	for _, path in if J.is_obj(entries) then entries.keys else {} do project(key_of(path)) end
	for _, entry in reg.projects do
		local uses = project(entry.folder)
		for _, path in if uses then entry.bundles or {} else {} do
			local b = bundle_at(path)
			if b then uses[b] = true end
		end
	end
	local place = string.match(parent, "([^/]+)$")
	for b, offer in offered do
		local n = 0
		for _, uses in beside do
			if uses[b] then n += 1 end
		end
		if n < 2 or n * 2 <= total then continue end
		offer.habit = (if n < total then n .. " of " .. total elseif total == 2 then "Both" else "All " .. total) .. " projects in " .. place .. " use "
	end
end

local cache = setmetatable({}, { __mode = "k" })
-- What the line showed last as on, by sheet.
local shown = setmetatable({}, { __mode = "k" })

-- The kinds of bundle that every project gets.
local COMMON = { global = true, learned = true, external = true, spheres = true, package = true, outside = true }

-- What `git init` makes, in any case (spheres/src/anchors.ts `initMarkers`).
local INIT = { ".git", ".git/HEAD", ".git/config", ".git/objects", ".git/refs" }

-- A copy of the policy with the rules in its lists that Kit denies: the file keeps them apart from the other
-- items. A list with anything else there counts for none of them (spheres/src/kit/deny-policy.ts
-- `selectRulePolicy`).
local function with_rules(reg)
	local out, rules = table.clone(reg), J.get(J.get(J.get(reg.tree, "editors"), "simul"), "rule_items")
	out.lists, out.projects, out.spheres = table.clone(reg.lists), table.clone(reg.projects), table.clone(reg.spheres)
	for _, name in if J.is_obj(rules) then rules.keys else {} do
		local list, added = out.lists[name], J.get(rules, name)
		if not list or not J.is_arr(added) then continue end
		local items = table.clone(list.items)
		for _, rule in added.items do
			if type(rule) ~= "string" or not string.match(rule, "^rule:[^*]+$") then items = list.items; break end
			table.insert(items, rule)
		end
		out.lists[name] = table.clone(list)
		out.lists[name].items = items
	end
	return out
end

-- All that the choices and the message do not change: once for the form's folder, its Git choice, the
-- policy's text and the inventory.
local function place_of(sheet, view, model)
	local home = view.reg.home
	local function key_of(path) return Spheres.place_key(Spheres.norm(path, home) or path) end
	local folder, top = key_of(sheet.form.cwd), key_of(home)
	local reg = Spheres.canonical(view.reg, Spheres.place_key)
	local name_of, bundle_at, there = bundles_by_name(model, reg, key_of)
	-- The bundles in the folder's own entries.
	local function entered_in(file)
		local out = {}
		for _, entry in file.projects do
			for _, path in if key_of(entry.folder) == folder then entry.bundles or {} else {} do out[name_of(path)] = true end
		end
		return out
	end
	local entered = entered_in(reg)
	-- `has`: the names of the bundles that the project gets or can add.
	local place = { offers = {}, has = {}, words = {}, need = {}, skills = 0, servers = {}, tokens = 0, plus = false, unsure = false,
		habits = nil }
	-- The same in the file as it is now: no link of a linked spheres file changes these.
	function place.entered(text) return entered_in(Spheres.read(text, home)) end
	if not takes_bundles(reg, folder, top) then return place end

	-- The spheres that the project is in once it is made: `git init` gives it a root of its own.
	local facts = if sheet.form.fresh.git == true then { anchors = { folder }, project_keys = { folder }, root_entries = INIT }
		else require("./spheres_editor").facts(folder, reg)
	local which = Spheres.which(facts, reg, home)
	-- A project in two spheres gets the bundles of both; the first names its kit.
	local sphere, spheres = which.display, if which.other_by_hand then {} else which.spheres
	place.denier = if #spheres == 1 then sphere else nil

	-- The bundles that the spheres file gives it now. Its own old entry is yours to change here.
	local by_name, gives = {}, {}
	for _, s in reg.spheres do by_name[s.name] = s end
	local function give(path)
		if not there(path) then return end
		local b = bundle_at(path)
		place.has[name_of(path)] = true
		if b then gives[b] = true end
	end
	local function give_sphere(s)
		local root = Spheres.projects_folder(s, home)
		if root then give(root .. "/.agents") end
		for _, path in s.bundles do give(path) end
	end
	for _, name in spheres do
		give_sphere(by_name[name])
		for _, also in by_name[name].also_use do give_sphere(by_name[also]) end
	end
	for _, entry in reg.projects do
		if not Spheres.under(folder, entry.folder) then continue end
		if #entry.deny > 0 then place.denier = nil end
		if not takes_bundles(reg, entry.folder, top) then continue end
		for _, path in entry.bundles or {} do
			local b = bundle_at(path)
			-- omp takes only plain bundles here. Yours to change is what Kit can attach, so not a link.
			if b and (b.kind ~= "sphere" or b.managedSource or entry.folder == folder and require("./kit_write").can_attach(b)) then continue end
			if takes_bundles(reg, key_of(path), top) then give(path) end
		end
	end

	-- What loads now, by name: what Kit's last check of the sphere found, as the policy has it now, and the
	-- bundles that the check did not have. Without a check by omp, or after a change since (`stale`), those are
	-- all, the common ones too.
	local policy = with_rules(reg)
	local closes = require("./sphere_access").closes(policy, facts, home)
	local loaded, checked, column = {}, {}, nil
	for _, col in model.columns do
		if col.name == sphere and col.checked and not (col.estimated or col.stale) then column = col; break end
	end
	-- omp finds some items in no bundle. The ones in the folder of a project that Kit checked are that project's.
	local function foreign(item)
		for _, col in if item.group.kind == "outside" then model.columns else {} do
			if col.project and Spheres.under(key_of(item.path), key_of(col.project)) then return true end
		end
		return false
	end
	-- The tokens start from Kit's cost of a start in this sphere alone: the skills and rules of the common items and
	-- the sphere's own bundles, or all that loaded if Kit measured it. The cost is for the sphere's projects folder,
	-- or the home folder: without what is denied there, except by a Git remote, and with what this sphere allows.
	local cost, costed, counted, opened, denied = if sphere then model.cost_by_sphere[sphere] else nil, {}, {}, {}, closes
	if cost then
		local at = key_of(Spheres.projects_folder(by_name[sphere], home) or home)
		local base = require("./spheres_editor").facts(at, policy)
		base.remotes = {}
		for i, s in reg.spheres do
			if s.name == sphere then continue end
			policy.spheres[i] = table.clone(s)
			policy.spheres[i].allow = {}
		end
		table.insert(policy.projects, { folder = at, deny = by_name[sphere].deny })
		denied = require("./sphere_access").closes(policy, base, home)
		place.tokens = cost.startTokens or cost.descriptionTokens or 0
		local own = { [sphere] = true }
		for _, also in by_name[sphere].also_use do own[also] = true end
		for _, b in model.bundles do
			costed[b] = b.kind ~= "sphere"
			for _, name in b.spheres or {} do costed[b] = costed[b] or own[name] == true end
		end
	end
	local measured = cost ~= nil and cost.estimateOnly == false
	-- `was`: the item loads in that start. Two bundles can hold one name, of which omp loads one.
	local function take(item, tokens, loads, unsure, was)
		local id = id_of(item)
		if costed[item.group] and (was or usable(item)) and (measured or item.kind ~= "mcp") then counted[id] = true end
		if was then opened[id] = opened[id] or (if measured or item.kind == "skill" or item.kind == "rule" then weight(item, tokens) else 0) end
		if not loads then return end
		loaded[id] = loaded[id] or { item = item, tokens = tokens }
		place.unsure = place.unsure or unsure
		if item.group.kind == "sphere" then place.kit = sphere end
	end
	for at, cell in if column then column.raw_cells else {} do
		local item = model.items[tonumber(at)]
		if not item or foreign(item) then continue end
		local by, unsure = closes(item.kind .. ":" .. item.name)
		-- What the check found, or only a list kept from it.
		local could = cell.state == "open" or cell.list ~= nil and usable(item)
		local now = by == nil and could and (item.group.kind ~= "sphere" or gives[item.group] == true)
		take(item, cell.tokens, now, unsure, could and denied(item.kind .. ":" .. item.name) == nil)
	end
	for _, path in if column then column.bundles or {} else {} do
		local b = bundle_at(path)
		if b then checked[b] = true end
	end
	for _, b in model.bundles do
		local new = if column == nil and COMMON[b.kind] then true else gives[b] and not checked[b]
		for _, item in if new then b.rows else {} do
			if not usable(item) or foreign(item) then continue end
			local by, unsure = closes(item.kind .. ":" .. item.name)
			take(item, nil, by == nil, unsure, denied(item.kind .. ":" .. item.name) == nil)
		end
	end
	for id, row in loaded do count(place, row.item, row.tokens, counted[id] and opened[id] ~= nil) end
	for id, tokens in opened do
		if counted[id] and not loaded[id] then place.tokens = math.max(place.tokens - tokens, 0) end
	end
	table.sort(place.servers)

	local offered, others = {}, {}
	for _, b in model.bundles do
		if gives[b] or not require("./kit_write").can_attach(b) or not takes_bundles(reg, key_of(b.path), top) or not there(b.path) then continue end
		local offer = describe(b, closes, loaded)
		if offer == nil then continue end
		offered[b], offer.path = offer, name_of(b.path)
		place.has[offer.path] = true
		if entered[offer.path] then offer.guess = "The last project here used " end
		table.insert(if offer.from then others else place.offers, offer)
	end
	for _, offer in others do table.insert(place.offers, offer) end
	for at, offer in place.offers do offer.at = at end
	place.habits = function(ctx) habits(ctx, reg, folder, offered, bundle_at, key_of) end
	place.words, place.need = topics(model, offered)
	return place
end

-- The new project's sheet at its message, or nil.
local function project_sheet(sheet)
	if sheet == nil or sheet.kind ~= "new" or sheet.step ~= 2 or sheet.form == nil then return nil end
	local fresh = sheet.form.fresh
	return if fresh ~= nil and fresh.kind == "project" then sheet else nil
end

local function placed(ctx, sheet)
	local view, held, git = require("./spheres_editor").view(ctx), cache[sheet], sheet.form.fresh.git == true
	-- Simul follows the links of a linked spheres file again now and then: the line stays until it has.
	if (view.link_pending or view.link_retryable) and held and held.place and held.cwd == sheet.form.cwd and held.git == git then
		return held.place, held
	end
	if not (view.reg.present or view.writable) or require("./spheres_mode").reason(view) ~= nil then return nil end
	-- The page's own model, which a scan replaces, or the last scan's reply from the disk.
	local State, root = require("./kit_state"), ctx.ui_root or ctx.ui
	local data = State.snapshot(root)
	if held == nil or (data and data.by_key and data ~= held.model) then
		data = data or State.snapshot(root, NewKit.api or tern)
		held = { model = if data and not data.by_key then require("./kit_model").load(data) else data or false }
		cache[sheet] = held
	end
	if not held.model or held.model.managed_on then return nil end
	local text = view.effective_text or view.text or ""
	if held.cwd ~= sheet.form.cwd or held.text ~= text or held.git ~= git then
		held.cwd, held.text, held.git = sheet.form.cwd, text, git
		held.place = place_of(sheet, view, held.model)
		held.list, held.name, held.prompt = nil, nil, nil
	end
	-- The projects beside this one: after a reload Simul learns them one source at a time.
	local list, repos = ctx.raw_list or ctx.list, ctx.raw_repo_projects or ctx.repo_projects
	if list and held.place.habits and (held.list ~= list or held.repos ~= repos) then
		held.list, held.repos = list, repos
		held.place.habits(ctx)
	end
	return held.place, held
end

-- The line shows these facts now, or none.
function NewKit.drawn(sheet, facts)
	shown[sheet] = if facts then facts.on else {}
end

-- The line's facts, or nil when the form shows none: no Kit inventory, no bundle to add, a spheres
-- file that Simul cannot write.
function NewKit.facts(ctx, sheet)
	if not project_sheet(sheet) then return nil end
	local at, held = placed(ctx, sheet)
	-- A bundle that the project gets or can add again is no loss any more.
	for path in if at and sheet.kit_lost then at.has else {} do sheet.kit_lost[sheet.form.cwd .. "\n" .. path] = nil end
	if not at or #at.offers == 0 then
		-- A line that went takes its open list with it.
		if cache[sheet] then cache[sheet].facts = nil end
		sheet.kit_list = nil
		return nil
	end
	local mine = sheet.bundles or {}
	local out = { kit = at.kit, offers = at.offers, on = {}, picks = {}, shown = {}, why = {} }
	for _, offer in at.offers do
		local on, guess = mine[offer.path], offer.guess or offer.habit
		if on == nil then on = guess ~= nil end
		out.on[offer.path] = on
		if on then table.insert(out.picks, offer) end
		if guess then out.why[offer.path] = guess .. "it" end
	end
	-- The words offer one bundle at a time, and none that you took off. A name can be a whole path.
	local name, prompt = string.match(sheet.form.fresh.name, "([^/]+)/*$") or "", string.sub(sheet.form.prompt.text, 1, 4000)
	if held.name ~= name then
		held.name, held.in_name, held.name_word = name, named(name, at)
	end
	if held.prompt ~= prompt then
		held.prompt, held.in_text, held.text_word = prompt, named(prompt, at)
	end
	for _, guess in { { held.in_text, held.text_word, "message" }, { held.in_name, held.name_word, "name" } } do
		local offer = guess[1]
		if offer and not out.suggest and not out.on[offer.path] and mine[offer.path] == nil then
			out.suggest = offer
			out.why[offer.path] = "“" .. guess[2] .. "” is in the " .. guess[3]
		end
	end
	local start = { skills = at.skills, servers = table.clone(at.servers), tokens = at.tokens, plus = at.plus }
	local seen, unsure = {}, at.unsure
	for _, offer in out.picks do
		unsure = unsure or offer.unsure
		for _, item in offer.adds do
			if seen[id_of(item)] then continue end
			seen[id_of(item)] = true
			count(start, item)
		end
	end
	local budget = C.budget(ctx.settings)
	out.over = budget ~= nil and start.tokens > budget
	local parts = if start.skills > 0 then { skills_text(start.skills, unsure) } else {}
	if #start.servers > 0 then table.insert(parts, servers_text(start.servers)) end
	local total = cost(start.tokens, start.plus)
	if total then table.insert(parts, total .. (if out.over then " of " .. string.gsub(cost(budget), "^≈", "") else "")) end
	if #parts > 0 then out.detail = table.concat(parts, " · ") end
	-- One reason: what the policy keeps from a bundle, then the offer, then the guess.
	for _, offer in out.picks do
		if #offer.denied > 0 then
			out.why[offer.path] = (at.denier or "The policy") .. " denies " .. table.concat(offer.denied, ", ")
			out.reason = out.reason or out.why[offer.path]
		end
	end
	if out.suggest then out.reason = out.reason or out.suggest.name .. ": " .. out.why[out.suggest.path] end
	for _, offer in at.offers do
		local guess = offer.guess or offer.habit
		if out.on[offer.path] and guess then out.reason = out.reason or guess .. offer.name end
		if out.on[offer.path] or guess or offer == out.suggest or mine[offer.path] == false then table.insert(out.shown, offer) end
	end
	held.facts = out
	return out
end

-- What the start tells Kit to add (`use`) and to take off the folder's old entry (`stop`), or nil when
-- there is nothing to change. Or nil and the reason, when Kit cannot do what the line showed any more:
-- told once for each bundle, and the next send goes without them.
function NewKit.chosen(ctx, sheet)
	if not project_sheet(sheet) then return nil end
	-- The file and the folders as they are now: Kit can have written for a start that failed a moment ago.
	require("./spheres_file").forget_text()
	if cache[sheet] then cache[sheet].text = nil end
	local facts, at = NewKit.facts(ctx, sheet), placed(ctx, sheet)
	local entered = if at then at.entered(require("./spheres_editor").view(ctx).text) else {}
	-- What you saw, and your choices since.
	local wanted, mine = table.clone(shown[sheet] or (if facts then facts.on else {})), sheet.bundles or {}
	for path, on in mine do wanted[path] = on end
	local use, stop, lost = {}, {}, {}
	for _, offer in if facts then facts.offers else {} do
		if wanted[offer.path] and not entered[offer.path] then table.insert(use, offer.path) end
	end
	for path, on in wanted do
		if on then
			if not (at and at.has[path]) then table.insert(lost, path) end
		elseif mine[path] == false then
			if not at then table.insert(lost, path) elseif entered[path] then table.insert(stop, path) end
		end
	end
	table.sort(stop)
	table.sort(lost)
	local told, again = sheet.kit_lost or {}, true
	for _, path in lost do
		local id = sheet.form.cwd .. "\n" .. path
		again, told[id], sheet.kit_lost = again and told[id] == true, true, told
	end
	if not again then
		if not at then return nil, "Kit cannot change bundles now. Send again to start without your choice." end
		local names = {}
		for _, path in lost do table.insert(names, string.match(path, "([^/]+)/%.agents$") or string.match(path, "([^/]+)/*$") or path) end
		return nil, "Kit cannot add " .. table.concat(names, ", ") .. " here now. Send again to start without " .. (if #lost == 1 then "it." else "them.")
	end
	return if #use + #stop > 0 then { use = use, stop = stop } else nil
end

-- The choices ----------------------------------------------------------------------

local LIST = "main.app.new.body.kit.anchor.pop"
local FIELD = "main.app.new.body.prompt.editor"

local function open_sheet(ui)
	local sheet = project_sheet(ui.sheet)
	return if sheet and sheet.pending == nil and cache[sheet] and cache[sheet].facts then sheet else nil
end

local function toggle(sheet, path)
	local on = cache[sheet].facts.on[path]
	if on == nil then return end
	sheet.bundles = sheet.bundles or {}
	-- Two taps can come before the next frame.
	if sheet.bundles[path] ~= nil then on = sheet.bundles[path] end
	sheet.bundles[path] = not on
end

-- The open list takes the caret from the message, or Tern shows the space that chooses a row in the
-- field too. On a phone the field keeps it, and with it the keyboard.
local function hand_over(roster, sheet, focus)
	local list = sheet.kit_list
	if list then list.quiet = if roster.ui.return_touch == true then nil else true end
	focus(roster, nil, if list and list.quiet then "main.app" else FIELD)
end

-- A tap on a chip or a row (`new-bundle=<path>`), and Use bundle… (`new-bundles`; ⌃⌥k puts the
-- cursor on the first row).
function NewKit.act(roster, act, value, key, focus)
	if act ~= "new-bundle" and act ~= "new-bundles" then return false end
	local sheet = open_sheet(roster.ui)
	if not sheet then return true end
	if act == "new-bundle" then toggle(sheet, value)
	else sheet.kit_list = if sheet.kit_list then nil else { cursor = if key then 1 else nil } end
	hand_over(roster, sheet, focus)
	return true
end

-- The open list: ↑ ↓ choose, space and ⏎ take, esc closes. Any other key closes it and goes on.
function NewKit.key(roster, key, focus)
	local sheet = open_sheet(roster.ui)
	if not sheet or not sheet.kit_list or type(key) ~= "table" then return false end
	local list, offers = sheet.kit_list, cache[sheet].facts.offers
	local name = key.name
	if not (key.ctrl or key.alt or key.meta or key.shift) then
		if name == "up" or name == "down" then
			local step = if name == "up" then -1 else 1
			list.cursor = math.clamp((list.cursor or (if step > 0 then 0 else #offers + 1)) + step, 1, #offers)
			focus(roster, { LIST .. ".list.inner.b" .. list.cursor }, nil, "nearest")
			return true
		elseif name == "space" or key.text == " " or name == "enter" then
			list.cursor = math.clamp(list.cursor or 1, 1, #offers)
			toggle(sheet, offers[list.cursor].path)
			return true
		end
	end
	-- ⌃⌥k is the list's own chord (lib/route.luau): it closes the list there.
	if name == "k" and key.ctrl and key.alt then return false end
	sheet.kit_list = nil
	hand_over(roster, sheet, focus)
	return name == "escape" or name == "esc"
end

-- A tap past the open list only closes it. The phone's typing closes it and goes on.
function NewKit.event(roster, ev, focus)
	local sheet = open_sheet(roster.ui)
	if not sheet or not sheet.kit_list then return false end
	if ev.ev == "edit" then
		sheet.kit_list = nil
		return false
	end
	if ev.ev ~= "action" and ev.ev ~= "focus" and ev.ev ~= "select" and ev.ev ~= "change" and ev.ev ~= "activate" then return false end
	local id = ev.id or ""
	-- A focus that the form sets itself is no tap.
	if id == "main.app" or string.sub(id, 1, #LIST + 1) == LIST .. "." then return false end
	if string.match(id, "%.keep%-new%-bundles%.") then return false end
	sheet.kit_list = nil
	hand_over(roster, sheet, focus)
	return true
end

return NewKit
