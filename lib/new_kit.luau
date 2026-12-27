--!nonstrict
-- The Kit of a new project (the New agent form's message step; lib/v_new_kit.luau draws it): what
-- its agents get, the bundles you can add, and the ones the start writes into the folder's own entry
-- in the spheres file (lib/actions.luau `use_bundles`). The facts are the last Kit inventory's
-- (lib/kit_state.luau `snapshot`) and the spheres file's: the form starts no scan.
--
-- Two guesses, each with its reason. Strong (`guess`): most projects in the same folder use the bundle,
-- or the last project of this folder did, so it starts on. Weak (`suggest`): the name or the message
-- holds a topic word of a bundle that no sphere owns, so the line offers it, and only a tap adds it.
-- Your own choice wins over both.
--
-- On the sheet: `bundles` ([path] = on), your choices, and `kit_list` ({ cursor }), the open list.
local U = require("./ui")
local C = require("./contracts")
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

-- The topic words of each bundle that no sphere owns: in its items' names, or in two descriptions of
-- its items, and in no other item. A long list has plain words left in it, so it takes two hits.
local BROAD = 20
local function topics(model)
	local found, elsewhere = {}, {}
	local own = {}
	for _, b in model.bundles do
		if b.kind == "sphere" and not b.ownSphere then own[b] = {} end
	end
	if next(own) == nil then return found end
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
		local words, n = {}, 0
		for key, weight in count do
			if weight >= 2 and elsewhere[key] == b and not PLAIN[key] then
				words[key] = true
				n += 1
			end
		end
		if n > 0 then found[b.path] = { words = words, need = if n > BROAD then 2 else 1 } end
	end
	return found
end

-- The bundle that `text` names most topic words of, and the first of them as you wrote it.
local function named(text, offers, by_path)
	local hits = {}
	each_word(string.sub(text, 1, 4000), function(key, word)
		for _, offer in offers do
			local topic = by_path[offer.path]
			if not topic or not topic.words[key] then continue end
			local hit = hits[offer]
			if not hit then hit = { n = 0, word = word, seen = {} }; hits[offer] = hit end
			if not hit.seen[key] then hit.seen[key] = true; hit.n += 1 end
		end
	end)
	local best, most = nil, 0
	for _, offer in offers do
		local hit = hits[offer]
		if hit and hit.n >= by_path[offer.path].need and hit.n > most then best, most = offer, hit.n end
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

-- What an item adds to the start: a skill that hides from the model adds nothing.
local function weight(item)
	return if item.hidden then 0 else item.tokens or 0
end

-- A bundle as the list shows it: its items that the policy leaves to this project.
local function describe(b, closes, loaded)
	local offer = { path = b.path, name = b.ownSphere or b.label, from = b.ownSphere, adds = {}, denied = {} }
	local counts, servers, tokens, plus, rows = {}, {}, 0, false, 0
	for _, item in b.rows do
		if item.disabled or item.unavailable or item.skip then continue end
		local by = closes(item.kind .. ":" .. item.name)
		if by then
			by = string.match(by, "^[^:]+:(.+)$") or by
			if not table.find(offer.denied, by) then table.insert(offer.denied, by) end
			continue
		end
		rows += 1
		counts[item.kind] = (counts[item.kind] or 0) + 1
		tokens += weight(item)
		if item.kind == "mcp" then
			table.insert(servers, item.name)
			plus = plus or not item.tokens
		end
		if not loaded[item.kind .. "\0" .. item.name] then table.insert(offer.adds, item) end
	end
	if rows == 0 then return nil end
	local parts = {}
	for _, group in GROUPS do
		if counts[group[1]] then table.insert(parts, U.plural(counts[group[1]], group[2], group[3])) end
	end
	if #servers > 0 then table.insert(parts, servers_text(servers)) end
	offer.counts, offer.cost = table.concat(parts, " · "), cost(tokens, plus)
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

-- The bundles that most of the projects beside `folder` have in entries of their own.
local function habits(ctx, reg, folder, offers, key_of)
	local parent = string.match(folder, "^(.*)/[^/]+$")
	if parent == nil or parent == "" then return end
	-- Two spellings of a folder can have an entry each.
	local beside, projects = {}, 0
	for _, entry in reg.projects do
		if entry.folder == folder or string.match(entry.folder, "^(.*)/[^/]+$") ~= parent then continue end
		if not beside[entry.folder] then beside[entry.folder] = {}; projects += 1 end
		for _, path in entry.bundles or {} do beside[entry.folder][key_of(path)] = true end
	end
	if projects < 2 then return end
	local total = math.max(projects, #require("./spheres_editor").held(ctx, parent))
	local place = string.match(parent, "([^/]+)$")
	for _, offer in offers do
		local n, key = 0, key_of(offer.path)
		for _, bundles in beside do
			if bundles[key] then n += 1 end
		end
		if offer.guess or n < 2 or n * 2 <= total then continue end
		offer.guess = (if n < total then n .. " of " .. total elseif total == 2 then "Both" else "All " .. total) .. " projects in " .. place .. " use "
	end
end

local cache = setmetatable({}, { __mode = "k" })

-- All that the choices and the message do not change: once for the form's folder and the policy's text.
local function place_of(ctx, sheet, view, model)
	local home = view.reg.home
	local function key_of(path) return Spheres.place_key(Spheres.norm(path, home) or path) end
	local folder = key_of(sheet.form.cwd)
	local reg = Spheres.canonical(view.reg, Spheres.place_key)
	local place = { offers = {}, skills = 0, servers = {}, tokens = 0, plus = false }
	if not takes_bundles(reg, folder, key_of(home)) then return place end
	local facts = { anchors = { folder }, project_keys = { folder } }
	local which = Spheres.which(facts, reg, home)
	-- A project in two spheres gets the bundles of both; the first names its kit.
	local sphere, spheres = which.display, if which.other_by_hand then {} else which.spheres
	place.denier = if #spheres == 1 then sphere else nil
	local given, loaded, entered = {}, {}, {}
	for i, name in spheres do
		local column
		for _, col in model.columns do
			if col.name == name then column = col; break end
		end
		if not column then
			-- A sphere that is newer than the last scan.
			for _, s in reg.spheres do
				if s.name ~= name then continue end
				for _, path in s.bundles do
					given[key_of(path)] = true
					place.kit = sphere
				end
			end
			continue
		end
		local start = model.cost_by_sphere[name]
		if i == 1 and start then
			place.known, place.skills, place.tokens = true, start.skills, start.startTokens or start.descriptionTokens or 0
		end
		-- A start that Kit measured holds the servers' tools already.
		local measured = i == 1 and start and start.estimateOnly == false
		for _, path in column.bundles or {} do given[key_of(path)] = true end
		for at, cell in column.raw_cells do
			local item = model.items[tonumber(at)]
			local key = item and item.kind .. "\0" .. item.name
			if not item or cell.state ~= "open" or loaded[key] then continue end
			loaded[key] = true
			if item.group.kind == "sphere" then
				place.kit = sphere
				if item.kind == "mcp" then table.insert(place.servers, item.name) end
			end
			if item.kind == "mcp" then
				if not measured then
					place.tokens += cell.tokens or 0
					place.plus = place.plus or not cell.tokens
				end
			elseif i > 1 then
				place.tokens += weight(item)
				if item.kind == "skill" then place.skills += 1 end
			end
		end
	end
	table.sort(place.servers)
	for _, entry in reg.projects do
		if not Spheres.under(folder, entry.folder) then continue end
		if #entry.deny > 0 then place.denier = nil end
		if not entry.bundles or not takes_bundles(reg, entry.folder, key_of(home)) then continue end
		for _, path in entry.bundles do (if entry.folder == folder then entered else given)[key_of(path)] = true end
	end
	local closes = require("./sphere_access").closes(reg, facts, home)
	local others = {}
	for _, b in model.bundles do
		if not require("./kit_write").can_attach(b) or b.exists == false or given[key_of(b.path)] then continue end
		local offer = describe(b, closes, loaded)
		if offer == nil then continue end
		if entered[key_of(b.path)] then offer.entered, offer.guess = true, "The last project here used " end
		table.insert(if offer.from then others else place.offers, offer)
	end
	for _, offer in others do table.insert(place.offers, offer) end
	for at, offer in place.offers do offer.at = at end
	habits(ctx, reg, folder, place.offers, key_of)
	place.topics = topics(model)
	return place
end

-- The new project's sheet at its message, or nil.
local function project_sheet(sheet)
	if sheet == nil or sheet.kind ~= "new" or sheet.step ~= 2 or sheet.form == nil then return nil end
	local fresh = sheet.form.fresh
	return if fresh ~= nil and fresh.kind == "project" then sheet else nil
end

local function placed(ctx, sheet)
	local view = require("./spheres_editor").view(ctx)
	if not (view.reg.present or view.writable) or require("./spheres_mode").reason(view) ~= nil then return nil end
	local held = cache[sheet]
	if held == nil then
		local Model = require("./kit_model")
		local data = require("./kit_state").snapshot(ctx.ui_root or ctx.ui, NewKit.api or tern)
		-- The page's own model, or the last scan's reply.
		local model = if data and not data.by_key then Model.load(data) else data
		held = { model = model or false }
		cache[sheet] = held
	end
	if not held.model or held.model.managed_on then return nil end
	local text = view.effective_text or view.text or ""
	if held.cwd ~= sheet.form.cwd or held.text ~= text then
		held.cwd, held.text, held.place = sheet.form.cwd, text, place_of(ctx, sheet, view, held.model)
		held.name, held.prompt = nil, nil
	end
	return held.place, held
end

-- The line's facts, or nil when the form shows none: no Kit inventory, no bundle to add, a spheres
-- file that Simul cannot write.
function NewKit.facts(ctx, sheet)
	if not project_sheet(sheet) then return nil end
	local at, held = placed(ctx, sheet)
	if not at or #at.offers == 0 then
		-- A line that went takes its open list with it.
		if cache[sheet] then cache[sheet].facts = nil end
		sheet.kit_list = nil
		return nil
	end
	local mine = sheet.bundles or {}
	local out = { kit = at.kit, offers = at.offers, on = {}, picks = {}, shown = {}, why = {} }
	for _, offer in at.offers do
		local on = mine[offer.path]
		if on == nil then on = offer.guess ~= nil end
		out.on[offer.path] = on
		if on then table.insert(out.picks, offer) end
		if offer.guess then out.why[offer.path] = offer.guess .. "it" end
	end
	-- The words offer one bundle at a time, and none that you took off.
	local name, prompt = sheet.form.fresh.name, sheet.form.prompt.text
	if held.name ~= name or held.prompt ~= prompt then
		held.name, held.prompt = name, prompt
		held.in_name, held.name_word = named(name, at.offers, at.topics)
		held.in_text, held.text_word = named(prompt, at.offers, at.topics)
	end
	for _, guess in { { held.in_text, held.text_word, "message" }, { held.in_name, held.name_word, "name" } } do
		local offer = guess[1]
		if offer and not out.suggest and not out.on[offer.path] and mine[offer.path] == nil then
			out.suggest = offer
			out.why[offer.path] = "“" .. guess[2] .. "” is in the " .. guess[3]
		end
	end
	local skills, tokens, plus, servers = at.skills, at.tokens, at.plus, table.clone(at.servers)
	local seen = {}
	for _, offer in out.picks do
		for _, item in offer.adds do
			local key = item.kind .. "\0" .. item.name
			if seen[key] then continue end
			seen[key] = true
			tokens += weight(item)
			if item.kind == "skill" then skills += 1
			elseif item.kind == "mcp" then
				table.insert(servers, item.name)
				plus = plus or not item.tokens
			end
		end
	end
	local budget = C.budget(ctx.settings)
	out.over = budget ~= nil and tokens > budget
	if at.known or #out.picks > 0 then
		local parts = if skills > 0 then { U.plural(skills, "skill", "skills") } else {}
		if #servers > 0 then table.insert(parts, servers_text(servers)) end
		local total = cost(tokens, plus)
		if total then table.insert(parts, total .. (if out.over then " of " .. string.gsub(cost(budget), "^≈", "") else "")) end
		if #parts > 0 then out.detail = table.concat(parts, " · ") end
	end
	-- One reason: what the policy keeps from a bundle, then the offer, then the guess.
	for _, offer in out.picks do
		if #offer.denied > 0 then
			out.why[offer.path] = (at.denier or "The policy") .. " denies " .. table.concat(offer.denied, ", ")
			out.reason = out.reason or out.why[offer.path]
		end
	end
	if out.suggest then out.reason = out.reason or out.suggest.name .. ": " .. out.why[out.suggest.path] end
	for _, offer in at.offers do
		if out.on[offer.path] and offer.guess then out.reason = out.reason or offer.guess .. offer.name end
		if out.on[offer.path] or offer.guess or offer == out.suggest or mine[offer.path] == false then table.insert(out.shown, offer) end
	end
	held.facts = out
	return out
end

-- The bundles for the start to write, or nil when the folder's entry already says the same.
function NewKit.chosen(ctx, sheet)
	local facts = NewKit.facts(ctx, sheet)
	if not facts then return nil end
	local paths, same = {}, true
	for _, offer in facts.offers do
		local on = facts.on[offer.path]
		if on then table.insert(paths, offer.path) end
		same = same and on == (offer.entered == true)
	end
	return if same then nil else paths
end

-- The choices ----------------------------------------------------------------------

local LIST = "main.app.new.body.kit.anchor.pop"
local FIELD = "main.app.new.body.prompt.editor"

local function open_sheet(ui)
	local sheet = project_sheet(ui.sheet)
	return if sheet and sheet.pending == nil and cache[sheet] and cache[sheet].facts then sheet else nil
end

local function toggle(sheet, path)
	local facts = cache[sheet].facts
	if facts.on[path] == nil then return end
	sheet.bundles = sheet.bundles or {}
	sheet.bundles[path] = not facts.on[path]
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
