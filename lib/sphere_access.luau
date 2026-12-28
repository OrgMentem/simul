--!strict
-- Named items which a change would open. No inventory or disk reads.
local J = require("./ojson")
local Spheres = require("./spheres")

local Access = {}
export type Project = {
	id: string, root: string, primary: string?, key: string, facts: Spheres.ProjectFacts, incomplete: boolean?,
	identity_incomplete: boolean?,
}
export type ItemResult = { text: string, uncertain: boolean, keys: { string } }
export type ListResult = { list: string, items: { ItemResult } }
export type UnknownList = { list: string, patterns: { string } }
export type UnknownCheckout = { root: string, lists: { UnknownList } }
export type Result = { status: "safe" | "opened" | "uncertain", lists: { ListResult }, unknown: { UnknownCheckout } }

type Item = {
	text: string, kind: string, id: string, wildcard: boolean, pattern: string?,
	prefix: string, suffix: string, simple: boolean?, across: boolean?, slashless: boolean?, opaque: boolean?,
	provider: string?, plain: string?, skill_glob: boolean?,
}
type Names = { [string]: boolean }
type Rule = { list: string, item: Item }
type Policy = { reg: Spheres.SpheresFile, lists: { [string]: { Rule } }, restricted: { Rule } }
type Group = { opened: { [string]: Names }, uncertain: { [string]: Names } }
type RulesBySignal = { [string]: { Rule } }
type PatternsByList = { [string]: Names }

local thinking = { off = true, minimal = true, low = true, medium = true, high = true,
	xhigh = true, max = true, auto = true }

local function literal(text: string): string
	return (string.gsub(text, "[^%w]", "%%%0"))
end

local function model_id(id: string): string
	local lower = string.lower(id)
	local stem, suffix = string.match(lower, "^(.*):([a-z]+)$")
	return if suffix and thinking[suffix] then stem :: string else lower
end

local function unrouted(id: string): string?
	return string.match(id, "^([^/]+/[^@]+)@.+$")
end

local function compile(text: string): Item
	local sep = string.find(text, ":", 1, true) :: number
	local kind, raw = string.sub(text, 1, sep - 1), string.sub(text, sep + 1)
	local id, provider = raw, nil
	if kind == "model" then
		id = model_id(raw)
		provider = string.match(raw, "^[^/]+")
	elseif kind ~= "provider" and kind ~= "tool" and kind ~= "skill" then
		return { text = text, kind = kind, id = id, wildcard = false, prefix = id, suffix = id }
	end
	local skill = kind == "skill"
	local skill_glob = skill and string.find(raw, "[*?%[]") ~= nil
	-- Bun.Glob has operators and escapes that Lua patterns cannot express.
	-- Startup also writes some of these as literal disabledExtensions names.
	if skill and string.find(raw, "[?%[%]{}!\\]") then
		return { text = text, kind = kind, id = id, wildcard = true, prefix = "", suffix = "",
			opaque = true, skill_glob = skill_glob }
	end
	local function unescape(s: string): string
		return if kind == "provider" or kind == "tool" then (string.gsub(s, "\\([*\\])", "%1")) else s
	end
	local parts = {}
	local from, at, count = 1, 1, 0
	local first, last
	-- The model matcher also folds some non-ASCII letters. Lua does not.
	local simple, slashless = true, skill and not string.find(id, "/", 1, true)
	local opaque = kind == "model" and string.find(id, "[\128-\255]") ~= nil
	local across = not skill
	while at <= #id do
		local char = string.sub(id, at, at)
		local part, stop
		if char == "\\" and (kind == "provider" or kind == "tool") then
			local next_char = string.sub(id, at + 1, at + 1)
			if next_char == "*" or next_char == "\\" then
				at += 2
				continue
			end
		elseif char == "*" then
			stop = at
			while string.sub(id, stop + 1, stop + 1) == "*" do stop += 1 end
			local following = string.sub(id, stop + 1, stop + 1)
			local globstar = stop == at + 1 and (at == 1 or string.sub(id, at - 1, at - 1) == "/")
				and (following == "" or following == "/")
			if not skill or globstar then
				part = ".*"
				slashless = false
				across = true
				if skill and following == "/" then opaque = true end
			else
				part = "[^/]*"
			end
		end
		if part then
			first = first or at
			last = stop
			count += 1
			if from < at then table.insert(parts, literal(unescape(string.sub(id, from, at - 1)))) end
			table.insert(parts, part)
			at = (stop :: number) + 1
			from = at
		else
			at += 1
		end
	end
	if first and last then
		local suffix = unescape(string.sub(id, last + 1))
		if suffix ~= "" then table.insert(parts, literal(suffix)) end
		return {
			text = text, kind = kind, id = id, wildcard = true, pattern = "^" .. table.concat(parts) .. "$",
			prefix = unescape(string.sub(id, 1, first - 1)), suffix = suffix,
			simple = simple and count == 1, across = across, slashless = slashless, opaque = opaque, skill_glob = skill_glob,
		}
	end
	id = unescape(id)
	return {
		text = text, kind = kind, id = id, wildcard = opaque, prefix = id, suffix = id,
		provider = provider, plain = if kind == "model" then unrouted(id) else nil, opaque = opaque, skill_glob = skill_glob,
	}
end

local function matches(rule: Item, id: string): boolean
	return if rule.pattern then string.find(id, rule.pattern) ~= nil else rule.id == id
end

local function takes(rule: Item, item: Item): boolean
	if rule.kind == "provider" and item.kind == "model" and item.provider then
		return matches(rule, item.provider)
	end
	return rule.kind == item.kind and (matches(rule, item.id) or (item.plain ~= nil and matches(rule, item.plain)))
end

local function starts(text: string, prefix: string): boolean
	return string.sub(text, 1, #prefix) == prefix
end

local function ends(text: string, suffix: string): boolean
	return suffix == "" or string.sub(text, -#suffix) == suffix
end

-- Proof of containment, not a test against the pattern's spelling. A single
-- star between fixed ends can cover any narrower sequence with those ends.
local function covers(wide: Item, narrow: Item): boolean
	if wide.opaque or narrow.opaque then return false end
	if wide.text == narrow.text then return true end
	if wide.kind ~= narrow.kind then
		return wide.kind == "provider" and narrow.kind == "model"
			and wide.simple == true and wide.prefix == "" and wide.suffix == ""
	end
	if not narrow.wildcard then return matches(wide, narrow.id) end
	if not wide.wildcard then return false end
	if wide.kind ~= "skill" and wide.pattern == narrow.pattern then return true end
	return wide.simple == true and (wide.across == true or narrow.slashless == true)
		and starts(narrow.prefix, wide.prefix) and ends(narrow.suffix, wide.suffix)
end

-- Refuse to prove disjointness unless the fixed text conflicts. For models,
-- the plain name and the routed name can satisfy different patterns.
local function overlap(a: Item, b: Item): boolean
	if a.kind ~= b.kind then
		if a.kind == "model" then a, b = b, a end
		if a.kind ~= "provider" or b.kind ~= "model" then return false end
		if a.opaque or b.opaque then return true end
		local provider = string.match(b.prefix, "^([^/]+)/")
		if not provider then return true end
		local prefix, suffix = string.lower(a.prefix), string.lower(a.suffix)
		return starts(provider, prefix) and ends(provider, suffix)
	end
	if a.opaque or b.opaque then return true end
	if a.kind == "model" then
		local ap = string.match(a.prefix, "^[^/]+/[^@]*") or a.prefix
		local bp = string.match(b.prefix, "^[^/]+/[^@]*") or b.prefix
		return starts(ap, bp) or starts(bp, ap)
	end
	if not a.wildcard then return matches(b, a.id) end
	if not b.wildcard then return matches(a, b.id) end
	return (starts(a.prefix, b.prefix) or starts(b.prefix, a.prefix))
		and (ends(a.suffix, b.suffix) or ends(b.suffix, a.suffix))
end

local function policy(reg: Spheres.SpheresFile, items: { [string]: Item }): Policy
	local out: Policy = { reg = reg, lists = {}, restricted = {} }
	for name, list in reg.lists do
		local rules: { Rule } = {}
		out.lists[name] = rules
		for _, text in list.items do
			local rule = { list = name, item = items[text] }
			table.insert(rules, rule)
			if list.restricted then table.insert(out.restricted, rule) end
		end
	end
	return out
end

local function in_force(p: Policy, facts: Spheres.ProjectFacts, home: string): ({ Rule }, { Rule })
	local which = Spheres.which(facts, p.reg, home)
	local deny, allow = {}, {}
	local denied, allowed: Names = {}, {}
	local top = which.holding[1]
	local function close(names: { string })
		for _, name in names do
			if not denied[name] then
				for _, rule in p.lists[name] do table.insert(deny, rule) end
				denied[name] = true
			end
		end
	end
	for _, hit in which.holding do
		local sphere = p.reg.spheres[hit.at]
		close(sphere.deny)
		if not which.other_by_hand and hit.rank == top.rank and hit.depth == top.depth then
			for _, name in sphere.allow do
				if not allowed[name] then
					for _, rule in p.lists[name] do table.insert(allow, rule) end
					allowed[name] = true
				end
			end
		end
	end
	-- A project entry denies in its whole folder, in any sphere and in none.
	for _, entry in p.reg.projects do
		if #entry.deny == 0 then continue end
		for _, anchor in facts.anchors do
			local normal = Spheres.norm(anchor, home)
			if normal and Spheres.under(normal, entry.folder) then
				close(entry.deny)
				break
			end
		end
	end
	return deny, allow
end

local function index_denies(out: RulesBySignal, p: Policy, signal: string, names: { string })
	local rules = out[signal]
	for _, name in names do
		for _, rule in p.lists[name] do
			if not rules then rules = {}; out[signal] = rules end
			table.insert(rules, rule)
		end
	end
end

-- Index conditions that can stay true on the same completion of the facts.
local function denies_by_signal(p: Policy, paths: boolean, placements: boolean, home: string): RulesBySignal
	local out: RulesBySignal = {}
	local by_name: { [string]: { string } } = {}
	for _, sphere in p.reg.spheres do
		if #sphere.deny == 0 then continue end
		if placements then by_name[sphere.name] = sphere.deny end
		for _, add in sphere.auto_adds do
			if add.kind ~= "folder" then
				index_denies(out, p, add.kind .. "\0" .. add.value, sphere.deny)
			elseif paths then
				index_denies(out, p, "folder\0" .. add.value, sphere.deny)
			end
		end
		if paths then
			local folder = Spheres.projects_folder(sphere, home)
			if folder then index_denies(out, p, "folder\0" .. folder, sphere.deny) end
		end
	end
	if paths then
		for _, entry in p.reg.projects do index_denies(out, p, "folder\0" .. entry.folder, entry.deny) end
	end
	if placements then
		for path, sphere in p.reg.placements do
			local deny = by_name[sphere]
			if deny then index_denies(out, p, "placement\0" .. path, deny) end
		end
	end
	return out
end

local function placements_can_shadow(before: Spheres.SpheresFile, after: Spheres.SpheresFile, policy_paths_unknown: boolean?): boolean
	for path in after.placements do
		if before.placements[path] == nil then return true end
	end
	if not policy_paths_unknown then return false end
	-- When paths can alias, removing or reordering a raw key can change
	-- which placement wins, even if another spelling stays in both maps.
	local a, b = J.get(before.tree, "placements"), J.get(after.tree, "placements")
	local ak, bk = if J.is_obj(a) then a.keys else {}, if J.is_obj(b) then b.keys else {}
	if #ak ~= #bk then return true end
	for i, key in ak do
		if key ~= bk[i] then return true end
	end
	return false
end

local function possible_allows(p: Policy): { Rule }
	local out: { Rule } = {}
	local seen: Names = {}
	for _, sphere in p.reg.spheres do
		for _, name in sphere.allow do
			if seen[name] then continue end
			seen[name] = true
			for _, rule in p.lists[name] do table.insert(out, rule) end
		end
	end
	return out
end

local function close_skill_globs(deny: { Rule }, restricted: { Rule }, allow: { Rule })
	local allowed: Names = {}
	for _, rule in allow do
		if rule.item.skill_glob then allowed[rule.item.text] = true end
	end
	-- The startup plan puts a restricted skill glob in ignoredSkills unless
	-- an allowed list names that exact glob. A different glob cannot lift it.
	for _, rule in restricted do
		if rule.item.skill_glob and not allowed[rule.item.text] then table.insert(deny, rule) end
	end
end

local function first_taking(rules: { Rule }, item: Item): Rule?
	for _, rule in rules do
		if not rule.item.opaque and takes(rule.item, item) then return rule end
	end
	return nil
end

local function may_take(rules: { Rule }, item: Item): boolean
	for _, rule in rules do
		if (rule.item.opaque and rule.item.kind == item.kind) or takes(rule.item, item) then return true end
	end
	return false
end

-- The same entry from the same list can still be in force. This checks
-- policy provenance, not whether two patterns have the same effect.
local function retains(kept: Rule, rule: Rule): boolean
	return (kept.list == rule.list and kept.item == rule.item) or covers(kept.item, rule.item)
end

local function closed_by_policy(rule: Rule, deny: { Rule }, restrict: { Rule }, allow: { Rule }): boolean
	local item = rule.item
	for _, source in deny do
		if retains(source, rule) then return true end
	end
	for _, rule in restrict do
		if covers(rule.item, item) then
			for _, permit in allow do
				if overlap(permit.item, item) then return false end
			end
			return true
		end
	end
	return false
end

local function possible_lifts(by_list: PatternsByList, known_before: { Rule }, known_after: { Rule },
	earlier: RulesBySignal, later: RulesBySignal, restrict: { Rule }, allow: { Rule }, facts: Spheres.ProjectFacts)
	local function include(rule: Rule, conditional: { Rule }?)
		if conditional then
			for _, kept in conditional do
				if retains(kept, rule) then return end
			end
		end
		if closed_by_policy(rule, known_after, restrict, allow) then return end
		local patterns = by_list[rule.list]
		if not patterns then patterns = {}; by_list[rule.list] = patterns end
		patterns[rule.item.text] = true
	end

	for _, rule in known_before do include(rule, nil) end
	for signal, rules in earlier do
		if facts.remotes ~= nil and starts(signal, "remote\0") then continue end
		if facts.root_entries ~= nil and starts(signal, "marker\0") and not starts(signal, "marker\0kata:") then continue end
		local conditional = later[signal]
		for _, rule in rules do include(rule, conditional) end
	end
end

local function add(groups: { [string]: Group }, rule: Rule, text: string, key: string, uncertain: boolean)
	local group = groups[rule.list]
	if not group then
		group = { opened = {}, uncertain = {} }
		groups[rule.list] = group
	end
	local items = if uncertain then group.uncertain else group.opened
	local keys = items[text]
	if not keys then
		keys = {}
		items[text] = keys
	end
	keys[key] = true
end

local function sorted(names: Names): { string }
	local out = {}
	for name in names do table.insert(out, name) end
	table.sort(out)
	return out
end

-- What the policy closes for a project with these facts, by an item's name in a list
-- (`skill:journal-daily`): the entry that closes it, or nil when the project can load it. True after nil:
-- a glob that Lua cannot match (`opaque`) may close it.
function Access.closes(reg: Spheres.SpheresFile, facts: Spheres.ProjectFacts, home: string): (string) -> (string?, boolean)
	local items: { [string]: Item } = {}
	for _, list in reg.lists do
		for _, text in list.items do
			if items[text] == nil then items[text] = compile(text) end
		end
	end
	local p = policy(reg, items)
	local deny, allow = in_force(p, facts, home)
	close_skill_globs(deny, p.restricted, allow)
	return function(text: string): (string?, boolean)
		local item = compile(text)
		local rule = first_taking(deny, item)
		if rule == nil and first_taking(allow, item) == nil then rule = first_taking(p.restricted, item) end
		if rule then return rule.item.text, false end
		return nil, may_take(deny, item)
	end
end

function Access.opened(before: Spheres.SpheresFile, after: Spheres.SpheresFile,
	projects: { Project }, home: string, policy_paths_unknown: boolean?): Result
	local result: Result = { status = "safe", lists = {}, unknown = {} }
	-- A project deny can name a folder below a known project, or in none.
	local known = projects
	for _, entry in before.projects do
		if #entry.deny == 0 then continue end
		if projects == known then projects = table.clone(known) end
		local anchors = { entry.folder }
		table.insert(projects, { id = entry.folder, root = entry.folder, key = entry.folder,
			facts = { anchors = anchors, project_keys = anchors } })
	end
	if #projects == 0 then return result end
	local has_deny = false
	local function holds(names: { string })
		for _, name in names do
			if #before.lists[name].items > 0 then has_deny = true end
		end
	end
	for _, sphere in before.spheres do holds(sphere.deny) end
	for _, entry in before.projects do holds(entry.deny) end
	if not has_deny then return result end

	local items: { [string]: Item } = {}
	for _, reg in { before, after } do
		for _, list in reg.lists do
			for _, text in list.items do
				if items[text] == nil then items[text] = compile(text) end
			end
		end
	end
	local prior, later = policy(before, items), policy(after, items)
	local groups: { [string]: Group } = {}
	local unknown: { [string]: PatternsByList } = {}
	local earlier: RulesBySignal?
	local later_signals: RulesBySignal?
	local earlier_paths: RulesBySignal?
	local later_paths: RulesBySignal?
	local all_allows: { Rule }?
	for _, project in projects do
		local root = Spheres.short(project.root, home)
		local paths_unknown = policy_paths_unknown or project.identity_incomplete
		local facts = project.facts
		if paths_unknown then
			-- Only remote and marker matches survive every possible path resolution.
			facts = { anchors = {}, project_keys = {}, remotes = facts.remotes,
				root_entries = facts.root_entries, kata_project = facts.kata_project }
		end
		local was = in_force(prior, facts, home)
		if paths_unknown or project.incomplete then
			local signals_before, signals_after
			if paths_unknown then
				earlier_paths = earlier_paths or denies_by_signal(prior, true, true, home)
				later_paths = later_paths or denies_by_signal(later, true, not placements_can_shadow(before, after, policy_paths_unknown), home)
				signals_before, signals_after = earlier_paths, later_paths
			else
				earlier = earlier or denies_by_signal(prior, false, false, home)
				later_signals = later_signals or denies_by_signal(later, false, false, home)
				signals_before, signals_after = earlier, later_signals
			end
			all_allows = all_allows or possible_allows(later)
			local deny = in_force(later, facts, home)
			close_skill_globs(deny, later.restricted, all_allows)
			local by_list = unknown[root] or {}
			possible_lifts(by_list, was, deny, signals_before, signals_after, later.restricted, all_allows, facts)
			if next(by_list) ~= nil then
				unknown[root] = by_list
				result.status = "uncertain"
			end
			continue
		end
		if #was == 0 then continue end
		local deny, allow = in_force(later, project.facts, home)
		close_skill_globs(deny, later.restricted, allow)
		local opened: Names = {}
		for text, item in items do
			if item.wildcard then continue end
			local source = first_taking(was, item)
			if not source or may_take(deny, item) then continue end
			if not first_taking(allow, item) and may_take(later.restricted, item) then continue end
			add(groups, source, text, root, false)
			opened[text] = true
			if result.status == "safe" then result.status = "opened" end
		end
		for _, rule in was do
			local item = rule.item
			if not opened[item.text] and not closed_by_policy(rule, deny, later.restricted, allow) then
				add(groups, rule, item.text, root, true)
				result.status = "uncertain"
			end
		end
	end
	for name, group in groups do
		local entry: ListResult = { list = name, items = {} }
		for _, uncertain in { false, true } do
			for text, keys in (if uncertain then group.uncertain else group.opened) do
				table.insert(entry.items, { text = text, uncertain = uncertain, keys = sorted(keys) })
			end
		end
		table.sort(entry.items, function(a: ItemResult, b: ItemResult): boolean
			if a.text ~= b.text then return a.text < b.text end
			return not a.uncertain and b.uncertain
		end)
		table.insert(result.lists, entry)
	end
	table.sort(result.lists, function(a: ListResult, b: ListResult) return a.list < b.list end)
	for root, by_list in unknown do
		local entry: UnknownCheckout = { root = root, lists = {} }
		for list, patterns in by_list do
			table.insert(entry.lists, { list = list, patterns = sorted(patterns) })
		end
		table.sort(entry.lists, function(a: UnknownList, b: UnknownList) return a.list < b.list end)
		table.insert(result.unknown, entry)
	end
	table.sort(result.unknown, function(a: UnknownCheckout, b: UnknownCheckout) return a.root < b.root end)
	return result
end

return Access
