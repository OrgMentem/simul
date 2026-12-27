--!strict
-- Spheres file reads, membership and editor changes. Writers keep the raw tree.

local J = require("./ojson")
local trim = require("./trim")

local Spheres = {}

Spheres.VERSION = 2
Spheres.EDITOR = "simul"

export type AutoAdd = { kind: string, value: string }
export type Sphere = {
	name: string,
	projects_folder: string?,
	auto_adds: { AutoAdd },
	modes: { string },
	also_use: { string },
	bundles: { string },
	allow: { string },
	deny: { string },
	settings: any,
	from: string?,
	-- Cards without an agent (`discover`): "none", "git" or "folders"; nil
	-- follows Settings › Discovery.
	discover: string?,
	-- The sphere's logo, as the file spells it. Its projects without a mark of
	-- their own show it too (Simul's lib/sphere_logos.luau).
	logo: string?,
}
export type Problem = { code: string, at: string }
export type List = { restricted: boolean, items: { string } }
export type SpheresFile = {
	present: boolean,
	state: string,
	why: string?,
	owner: string,
	spheres: { Sphere },
	placements: { [string]: any },
	-- Project policies in file order. Bundle paths use the same form as a sphere's.
	projects: { { folder: string, deny: { string }, bundles: { string }? } },
	lists: { [string]: List },
	problems: { Problem },
	tree: any,
	home: string,
	has_remotes: boolean,
	markers: { [string]: boolean },
}

-- Paths (§3) -----------------------------------------------------------------------------

-- The normal form: `~` and a leading `~/` become `home`; repeated `/`, `.`
-- segments and a trailing `/` go; `..` removes the segment before it. Nil for
-- a path that is not absolute after this.
function Spheres.norm(path: any, home: string): string?
	if type(path) ~= "string" or path == "" or string.find(path, "%z") then
		return nil
	end
	local p = path
	if p == "~" then
		p = home
	elseif string.sub(p, 1, 2) == "~/" then
		p = home .. string.sub(p, 2)
	end
	if string.sub(p, 1, 1) ~= "/" then
		return nil
	end
	local out: { string } = {}
	for seg in string.gmatch(p, "[^/]+") do
		if seg == ".." then
			table.remove(out)
		elseif seg ~= "." then
			table.insert(out, seg)
		end
	end
	return "/" .. table.concat(out, "/")
end

local function folder_path(value: any, home: string): string?
	return if value == "~" then nil else Spheres.norm(value, home)
end

-- A normal path is under a normal folder when it is equal to it or continues
-- it after a `/`.
function Spheres.under(path: string, folder: string): boolean
	if folder == "/" then
		return true
	end
	return path == folder or string.sub(path, 1, #folder + 1) == folder .. "/"
end

-- One spelling for macOS's aliased system folders: /private/tmp and /tmp
-- (also var and etc) are the same place. Compare paths by this key.
function Spheres.place_key(path: string): string
	local rest = string.match(path, "^/private(/.+)$")
	if rest ~= nil then
		local top = string.match(rest, "^/([^/]+)")
		if top == "tmp" or top == "var" or top == "etc" then return rest end
	end
	return path
end

function Spheres.depth(path: string): number
	if path == "/" then
		return 0
	end
	local _, n = string.gsub(path, "/", "")
	return n
end

-- `path` as `~/…` when it is under `home`.
function Spheres.short(path: string, home: string): string
	if path == home then
		return "~"
	elseif home ~= "" and string.sub(path, 1, #home + 1) == home .. "/" then
		return "~" .. string.sub(path, #home + 1)
	end
	return path
end

-- Names (§2): 1 to 32 of a-z 0-9 - _, starting with a letter or a digit.
function Spheres.valid_name(name: any): boolean
	return type(name) == "string" and #name >= 1 and #name <= 32 and string.match(name, "^[a-z0-9][a-z0-9_%-]*$") ~= nil
end

-- A sphere name made from a folder's last name: `~/@dev` is `dev`,
-- `~/@pim/Notes.vault` is `notes-vault`; "home" for the home folder itself.
function Spheres.name_for(path: string, home: string?): string
	local p = Spheres.norm(path, home or "") or path
	if home ~= nil and p == home then
		return "home"
	end
	local last = string.match(p, "([^/]+)$") or ""
	local name = string.gsub(string.lower(last), "[^a-z0-9_%-]+", "-")
	name = string.gsub(name, "^[%-_]+", "")
	name = string.sub(name, 1, 32)
	name = string.gsub(name, "[%-_]+$", "")
	return if name == "" then "sphere" else name
end

-- `name`, else `name-2`, `name-3`, … the first that `taken` lacks (§6).
function Spheres.free_name(name: string, taken: { [string]: boolean }): string
	if not taken[name] then
		return name
	end
	local n = 2
	while true do
		local suffix = "-" .. n
		local candidate = string.sub(name, 1, 32 - #suffix) .. suffix
		if not taken[candidate] then
			return candidate
		end
		n += 1
	end
end

local function items(v: any): { any }
	return if J.is_arr(v) then v.items else {}
end

local function keys(v: any): { string }
	return if J.is_obj(v) then v.keys else {}
end

local function strings(v: any): { string }
	local out: { string } = {}
	for _, item in items(v) do
		if type(item) == "string" and item ~= "" and table.find(out, item) == nil then
			table.insert(out, item)
		end
	end
	return out
end

local function marker_path(value: string): string?
	if string.sub(value, 1, 1) == "/" or string.sub(value, 1, 2) == "~/" or string.find(value, "%z") then return nil end
	local parts: { string } = {}
	for part in string.gmatch(value, "[^/]+") do
		if part == ".." then
			if #parts == 0 then return nil end
			table.remove(parts)
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	return if #parts > 0 then table.concat(parts, "/") else nil
end

local function remote_pattern(value: string): string?
	if string.find(value, "//", 1, true) or string.find(value, "%z") then return nil end
	local host, path = string.match(value, "^([^/@:%s\\]+)/(.+)$")
	return if host and path then string.lower(host) .. "/" .. path else nil
end

-- Match an auto-add by the same value that the spheres file reader uses.
function Spheres.auto_add_value(kind: string, value: any, home: string): string?
	if type(value) ~= "string" then return nil end
	if kind == "folder" then return folder_path(value, home) end
	if kind == "remote" then return remote_pattern(value) end
	if kind == "marker" then
		if string.sub(value, 1, 5) == "kata:" then
			return if #value > 5 and not string.find(value, "%z") then value else nil
		end
		return marker_path(value)
	end
	return nil
end

local item_kinds = { model = true, provider = true, tool = true, mcp = true, skill = true, rule = true, agent = true, extension = true }
local exact_kinds = { mcp = true, rule = true, agent = true, extension = true }

-- Why a list item would not read back, in words; nil when it is valid.
function Spheres.list_item_error(item: string): string?
	local kind, pattern = string.match(item, "^([^:]+):(.+)$")
	if kind == nil or not item_kinds[kind] or string.find(item, "%c") then
		return "Write kind:pattern, such as skill:publish-* or mcp:notion."
	end
	if exact_kinds[kind] and string.find(pattern :: string, "*", 1, true) then
		return kind .. ": names one item; it takes no *."
	end
	return nil
end

local list_keys = {
	{ "auto_adds", "invalid_auto_add" }, { "bundles", "invalid_bundle" },
	{ "also_use", "unknown_sphere" }, { "allow", "unknown_list" }, { "deny", "unknown_list" },
}

local function absent(home: string, why: string?, code: string?, at: string?): SpheresFile
	return {
		present = false, state = if why then "unavailable" else "missing", why = why,
		owner = "hand", spheres = {}, placements = {}, projects = {}, lists = {}, tree = nil, home = home,
		problems = if code then { { code = code, at = at or "" } } else {},
		has_remotes = false, markers = {},
	}
end

function Spheres.read(text: string?, home: string?, unreadable: string?): SpheresFile
	local base = home or ""
	if unreadable then return absent(base, unreadable, "unreadable") end
	if text == nil then return absent(base) end
	local tree, err = J.decode(text)
	if tree == nil then return absent(base, "not JSON (" .. tostring(err) .. ")", "invalid_file") end
	if not J.is_obj(tree) then return absent(base, "not a JSON object", "invalid_file") end
	local version = J.get(tree, "version")
	if J.number(version) ~= Spheres.VERSION then
		return absent(base, "version " .. (if J.is_num(version) then version.raw else "missing") .. ", not 2", "wrong_version", "/version")
	end
	local list = J.get(tree, "spheres")
	if not J.is_arr(list) then return absent(base, "its spheres is not a list", "invalid_file", "/spheres") end
	local reg = absent(base)
	reg.present, reg.state, reg.tree = true, "read", tree
	reg.owner = if J.get(tree, "owner") == "tools" then "tools" else "hand"
	local function problem(code: string, at: string)
		table.insert(reg.problems, { code = code, at = at })
	end
	local lists = J.get(tree, "lists")
	for _, name in keys(lists) do
		local at, node = J.pointer("/lists", name), J.get(lists, name)
		if name == "" or (utf8.len(name) or #name) > 64 then
			problem("invalid_list_name", at)
		elseif not J.is_obj(node) then
			problem("invalid_list", at)
		else
			local parsed: List = { restricted = J.get(node, "restricted") == true, items = {} }
			reg.lists[name] = parsed
			local restricted = J.get(node, "restricted")
			if restricted ~= nil and restricted ~= J.null and type(restricted) ~= "boolean" then
				problem("invalid_list", at .. "/restricted")
			end
			local raw_items = J.get(node, "items")
			if raw_items ~= nil and not J.is_arr(raw_items) then problem("invalid_list_item", at .. "/items") end
			for index, item in items(raw_items) do
				local kind, pattern
				if type(item) == "string" then kind, pattern = string.match(item, "^([^:]+):(.+)$") end
				local item_at = at .. "/items/" .. (index - 1)
				if kind == nil or not item_kinds[kind] then
					problem("invalid_list_item", item_at)
				elseif exact_kinds[kind] and string.find(pattern :: string, "*", 1, true) then
					problem("exact_item_wildcard", item_at)
				else
					table.insert(parsed.items, item)
				end
			end
		end
	end
	local seen: { [string]: boolean } = {}
	local indices: { number } = {}
	for index, node in list.items do
		local at = "/spheres/" .. (index - 1)
		local name = J.get(node, "name")
		if not Spheres.valid_name(name) then
			problem("invalid_sphere_name", at .. "/name")
		elseif seen[name] then
			problem("duplicate_sphere_name", at .. "/name")
		else
			seen[name] = true
			table.insert(indices, index)
			-- A writer replaces a list it cannot read: report it, so that
			-- editors make no change.
			for _, key in list_keys do
				local value = J.get(node, key[1])
				-- Null holds nothing to lose. allow and deny report it because the
				-- TypeScript reader does.
				if value ~= nil and not J.is_arr(value) and (value ~= J.null or key[2] == "unknown_list") then
					problem(key[2], at .. "/" .. key[1])
				end
			end
			local folder, from, settings = J.get(node, "projects_folder"), J.get(node, "from"), J.get(node, "settings")
			if folder == J.null then folder = nil end
			if folder ~= nil and not folder_path(folder, base) then
				problem("invalid_projects_folder", at .. "/projects_folder")
				folder = nil
			end
			-- Simul's own key: other readers ignore it, so an unknown value
			-- reads as absent (the default) instead of a problem.
			local discover = J.get(node, "discover")
			if discover ~= "none" and discover ~= "git" and discover ~= "folders" then discover = nil end
			-- So is `logo`: a path that is not absolute or `~/…` reads as none.
			local logo = J.get(node, "logo")
			if folder_path(logo, base) == nil or string.find(logo, "%c") then logo = nil end
			local sphere: Sphere = {
				name = name, projects_folder = folder, auto_adds = {}, modes = strings(J.get(node, "modes")),
				also_use = {}, bundles = {}, allow = {}, deny = {},
				settings = if J.is_obj(settings) then settings else J.obj(),
				from = if from == "seed" or from == "pattern" then from else nil,
				discover = discover, logo = logo,
			}
			for k, add in items(J.get(node, "auto_adds")) do
				local kind = J.get(add, "kind")
				local value = Spheres.auto_add_value(kind, J.get(add, "value"), base)
				if value == nil then
					problem("invalid_auto_add", at .. "/auto_adds/" .. (k - 1))
				else
					table.insert(sphere.auto_adds, { kind = kind, value = value })
					if kind == "remote" then reg.has_remotes = true end
					if kind == "marker" then reg.markers[value] = true end
				end
			end
			for k, path in items(J.get(node, "bundles")) do
				local valid = folder_path(path, base)
				if valid then table.insert(sphere.bundles, valid)
				else problem("invalid_bundle", at .. "/bundles/" .. (k - 1)) end
			end
			table.insert(reg.spheres, sphere)
		end
	end
	for index, sphere in reg.spheres do
		local n = indices[index]
		local node, at = list.items[n], "/spheres/" .. (n - 1)
		for _, field in { "also_use", "allow", "deny" } do
			local target = if field == "also_use" then sphere.also_use elseif field == "allow" then sphere.allow else sphere.deny
			for k, name in items(J.get(node, field)) do
				local known = reg.lists[name]
				local ref = at .. "/" .. field .. "/" .. (k - 1)
				if field == "also_use" then
					if not seen[name] then problem("unknown_sphere", ref)
					elseif name ~= sphere.name and table.find(target, name) == nil then table.insert(target, name) end
				elseif known == nil then
					problem("unknown_list", ref)
				elseif field == "allow" and not known.restricted then
					problem("allow_open_list", ref)
				elseif table.find(target, name) == nil then
					table.insert(target, name)
				end
			end
		end
	end
	local placements = J.get(tree, "placements")
	if placements ~= nil and placements ~= J.null and not J.is_obj(placements) then problem("invalid_placement_path", "/placements") end
	for _, path in keys(placements) do
		local normal, name = folder_path(path, base), J.get(placements, path)
		local at = J.pointer("/placements", path)
		if not normal then problem("invalid_placement_path", at)
		elseif name == J.null or seen[name] then
			if reg.placements[normal] == nil then reg.placements[normal] = name end
		else problem("unknown_sphere", at) end
	end
	-- Kit edits the raw entries. Keep the parts that the project page and access check can read.
	-- Null is a problem here, as in the TypeScript reader.
	local projects = J.get(tree, "projects")
	if projects ~= nil and not J.is_obj(projects) then problem("invalid_projects", "/projects") end
	for _, path in keys(projects) do
		local folder, at = folder_path(path, base), J.pointer("/projects", path)
		if not folder then
			problem("invalid_project_path", at)
			continue
		end
		local entry, deny = J.get(projects, path), {}
		if not J.is_obj(entry) then
			problem("invalid_project", at)
			continue
		end
		local raw_deny, raw_bundles = J.get(entry, "deny"), J.get(entry, "bundles")
		if raw_deny ~= nil and not J.is_arr(raw_deny) then problem("unknown_list", at .. "/deny") end
		for k, name in items(raw_deny) do
			if reg.lists[name] then table.insert(deny, name)
			else problem("unknown_list", at .. "/deny/" .. (k - 1)) end
		end
		local bundles: { string }? = nil
		if raw_bundles ~= nil and not J.is_arr(raw_bundles) then problem("invalid_bundle", at .. "/bundles") end
		for k, value in items(raw_bundles) do
			local bundle = folder_path(value, base)
			if bundle then
				bundles = bundles or {}
				if not table.find(bundles, bundle) then table.insert(bundles, bundle) end
			else
				problem("invalid_bundle", at .. "/bundles/" .. (k - 1))
			end
		end
		if #deny > 0 or bundles then table.insert(reg.projects, { folder = folder, deny = deny, bundles = bundles }) end
	end
	return reg
end

-- Use the same path form on both sides of a membership comparison.
function Spheres.canonical(reg: SpheresFile, resolve: (string) -> string?, for_access: boolean?): SpheresFile
	if not reg.present then return reg end
	local out = table.clone(reg)
	out.spheres = table.clone(reg.spheres)
	for i, sphere in reg.spheres do
		local folder = Spheres.projects_folder(sphere, reg.home)
		local real = if folder then resolve(folder) or folder else nil
		local entry = sphere
		if real ~= folder then
			entry = table.clone(sphere)
			entry.projects_folder = real
		end
		for j, add in sphere.auto_adds do
			if add.kind == "folder" then
				local path = resolve(add.value)
				if path and path ~= add.value then
					if entry == sphere then entry = table.clone(sphere) end
					if entry.auto_adds == sphere.auto_adds then entry.auto_adds = table.clone(sphere.auto_adds) end
					entry.auto_adds[j] = { kind = "folder", value = path }
				end
			end
		end
		out.spheres[i] = entry
	end
	out.projects = {}
	for _, entry in reg.projects do
		-- An unavailable folder with bundles alone cannot make a deny uncertain.
		if for_access and #entry.deny == 0 then continue end
		local folder = resolve(entry.folder) or entry.folder
		table.insert(out.projects, { folder = folder, deny = entry.deny, bundles = entry.bundles })
	end
	out.placements = {}
	for _, key in keys(J.get(reg.tree, "placements")) do
		local normal = folder_path(key, reg.home)
		if normal then
			local placement = J.get(J.get(reg.tree, "placements"), key)
			local real = resolve(normal) or normal
			if placement == reg.placements[normal] and out.placements[real] == nil then out.placements[real] = placement end
		end
	end
	return out
end

function Spheres.projects_folder(d: Sphere, home: string): string?
	return folder_path(d.projects_folder, home)
end

export type Focus = { view: { string }?, how: string, mode: string? }
export type Look = { symbol: string?, tint: string? }

function Spheres.focus_file(text: string?): any
	local raw = if text ~= nil then J.decode(text) else nil
	local version = J.number(J.get(raw, "version"))
	return if version == 1 or version == 2 then raw else nil
end

function Spheres.focus_direct(raw: any): any
	return if J.number(J.get(raw, "version")) == 2 then J.get(raw, "spheres") else nil
end

-- §4: a direct list decides alone, else the exact mode; no match means all.
function Spheres.focus(text: string?, reg: SpheresFile): Focus
	local raw = Spheres.focus_file(text)
	local mode = J.get(raw, "mode")
	mode = if type(mode) == "string" and mode ~= "" then mode else nil
	local direct = Spheres.focus_direct(raw)
	local out: { string } = {}
	if J.is_arr(direct) then
		local want: { [string]: boolean } = {}
		for _, name in direct.items do
			if type(name) == "string" then want[name] = true end
		end
		for _, d in reg.spheres do
			if want[d.name] then table.insert(out, d.name) end
		end
		return { view = if #out > 0 then out else nil, how = "spheres", mode = mode }
	end
	if mode == nil then return { how = "none" } end
	for _, d in reg.spheres do
		if table.find(d.modes, mode) ~= nil then table.insert(out, d.name) end
	end
	return { view = if #out > 0 then out else nil, how = if #out > 0 then "mode" else "unmapped", mode = mode }
end

function Spheres.known(text: string?): { string }
	local out: { string } = {}
	for _, mode in strings(J.get(Spheres.focus_file(text), "modes")) do
		if mode ~= "" and table.find(out, mode) == nil then table.insert(out, mode) end
	end
	return out
end

function Spheres.looks(text: string?): { [string]: Look }
	local out: { [string]: Look } = {}
	local looks = J.get(Spheres.focus_file(text), "looks")
	if not J.is_obj(looks) then return out end
	for _, name in looks.keys do
		local look = looks.map[name]
		if name ~= "" and J.is_obj(look) then
			local symbol, tint = J.get(look, "symbol"), J.get(look, "tint")
			symbol = if type(symbol) == "string" and symbol ~= "" then symbol else nil
			tint = if type(tint) == "string" and tint ~= "" then tint else nil
			if symbol ~= nil or tint ~= nil then out[name] = { symbol = symbol, tint = tint } end
		end
	end
	return out
end

-- Every mode some sphere lists, in the order they first appear.
function Spheres.modes(reg: SpheresFile): { string }
	local out: { string } = {}
	for _, d in reg.spheres do
		for _, mode in d.modes do
			if table.find(out, mode) == nil then
				table.insert(out, mode)
			end
		end
	end
	return out
end

-- Every editor may change `modes` (§2). Keep the ordered tree and every
-- other key intact; removing the last mode removes the optional key.
function Spheres.toggle_mode(tree: any, name: string, mode: string): string?
	local node = Spheres.find(tree, name)
	if node == nil then
		return "no sphere " .. name
	end
	if mode == "" then
		return "a Focus has a name"
	end
	local cur = J.get(node, "modes")
	if cur ~= nil and cur ~= J.null and not J.is_arr(cur) then
		return "the modes of " .. name .. " are not a list"
	end
	local items: { any } = if J.is_arr(cur) then cur.items else {}
	local kept: { any } = {}
	local found = false
	for _, item in items do
		if item == mode then
			found = true
		else
			table.insert(kept, item)
		end
	end
	if not found then
		table.insert(kept, mode)
	end
	if #kept == 0 then
		J.del(node, "modes")
	else
		J.set(node, "modes", J.arr(kept))
	end
	return nil
end

export type ProjectFacts = {
	anchors: { string },
	project_keys: { string },
	remotes: { string }?,
	root_entries: { string }?,
	kata_project: string?,
}
export type MatchSource = { kind: "placement" } | { kind: "projects_folder" | "folder" | "remote" | "marker", value: string }
export type Holding = { sphere: string, rank: number, depth: number, at: number, by: MatchSource }
export type Which = { spheres: { string }, holding: { Holding }, display: string?, other_by_hand: boolean }
export type Explanation = { sphere: string?, kind: string, value: string?, winning: boolean }

function Spheres.normal_remote(url: string): string?
	local body = string.match(url, "^%s*(.-)%s*$") :: string
	if string.match(body, "^[/%.]") or string.match(body, "^%a:") or string.find(body, "%z") then return nil end
	local scheme_body = string.match(body, "^[%a][%w+%.%-]*://(.+)$")
	local host, path
	if scheme_body then
		host, path = string.match(scheme_body, "^([^/]+)/(.+)$")
		if host then host = string.gsub(string.gsub(host, "^.*@", ""), ":%d+$", "") end
	else
		body = string.gsub(body, "^[^/@:]+@", "")
		host, path = string.match(body, "^(%[[^%]]+%]):/?(.+)$")
		if not host then host, path = string.match(body, "^([^/:%s]+):/?(.+)$") end
	end
	if not host or host == "" then return nil end
	if path == nil then return nil end
	local trimmed = string.gsub(string.gsub(path, "/+$", ""), "%.git$", "")
	return if trimmed ~= "" then string.lower(host) .. "/" .. trimmed else nil
end

local function match_project(facts: ProjectFacts, reg: SpheresFile, home: string, explain: { Explanation }?): Which
	local anchors: { string } = {}
	for _, anchor in facts.anchors do
		local normal = Spheres.norm(anchor, home)
		if normal then table.insert(anchors, normal) end
	end
	local placement
	for _, key in facts.project_keys do
		local normal = Spheres.norm(key, home)
		if normal then placement = reg.placements[normal] end
		if placement ~= nil then break end
	end
	if explain and placement ~= nil then
		table.insert(explain, { sphere = if placement == J.null then nil else placement, kind = "placement", winning = placement == J.null })
	end
	local remotes: { string } = {}
	if reg.has_remotes then
		for _, url in facts.remotes or {} do
			local normal = Spheres.normal_remote(url)
			if normal then table.insert(remotes, normal) end
		end
	end
	local entries: { [string]: boolean } = {}
	for _, path in facts.root_entries or {} do entries[path] = true end
	local function folder_depth(path: string): number
		for _, anchor in anchors do
			if Spheres.under(anchor, path) then return Spheres.depth(path) end
		end
		return -1
	end
	local hits: { Holding } = {}
	for at, sphere in reg.spheres do
		local placed = placement == sphere.name
		if placed then
			local by: MatchSource = { kind = "placement" }
			table.insert(hits, { sphere = sphere.name, rank = 4, depth = 0, at = at, by = by })
			if not explain then continue end
		end
		local folder = Spheres.projects_folder(sphere, home)
		local best = if folder then folder_depth(folder) else -1
		local rank = 0
		local kind: "projects_folder" | "folder" | "remote" | "marker" = "projects_folder"
		local value = folder
		if explain and best >= 0 then
			table.insert(explain, { sphere = sphere.name, kind = "projects_folder", value = folder, winning = false })
		end
		for _, add in sphere.auto_adds do
			if add.kind == "folder" then
				local depth = folder_depth(add.value)
				if explain and depth >= 0 then
					table.insert(explain, { sphere = sphere.name, kind = "folder", value = add.value, winning = false })
				end
				if depth > best then
					best, kind, value = depth, "folder", add.value
				end
			elseif (explain or (best < 0 and rank < 2)) and #remotes > 0 and add.kind == "remote" then
				local pattern = "^" .. string.gsub(add.value, "[^%w_/]", function(c)
					return if c == "*" then ".*" else "%" .. c
				end) .. "$"
				for _, remote in remotes do
					if string.match(remote, pattern) then
						if explain then
							table.insert(explain, { sphere = sphere.name, kind = "remote", value = add.value, winning = false })
						end
						if best < 0 and rank < 2 then rank, kind, value = 2, "remote", add.value end
						break
					end
				end
			elseif (explain or (best < 0 and rank == 0)) and add.kind == "marker" then
				local found = if string.sub(add.value, 1, 5) == "kata:"
					then string.sub(add.value, 6) == facts.kata_project
					else entries[add.value]
				if found then
					if explain then
						table.insert(explain, { sphere = sphere.name, kind = "marker", value = add.value, winning = false })
					end
					if best < 0 and rank == 0 then rank, kind, value = 1, "marker", add.value end
				end
			end
		end
		if best >= 0 then rank = 3 end
		if not placed and rank > 0 and value then
			table.insert(hits, { sphere = sphere.name, rank = rank, depth = best, at = at, by = { kind = kind, value = value } })
		end
	end
	table.sort(hits, function(a: Holding, b: Holding): boolean
		if a.rank ~= b.rank then return a.rank > b.rank end
		if a.depth ~= b.depth then return a.depth > b.depth end
		return a.at < b.at
	end)
	local out: Which = { spheres = {}, holding = hits, other_by_hand = placement == J.null }
	for _, hit in hits do
		table.insert(out.spheres, hit.sphere)
	end
	if not out.other_by_hand then out.display = out.spheres[1] end
	if explain and out.display then
		local by = hits[1].by
		local value = if by.kind == "placement" then nil else by.value
		for _, rule in explain do
			if rule.sphere == out.display and rule.kind == by.kind and rule.value == value then
				rule.winning = true
				break
			end
		end
	end
	return out
end

function Spheres.which(facts: ProjectFacts, reg: SpheresFile, home: string): Which
	return match_project(facts, reg, home)
end

function Spheres.explain(facts: ProjectFacts, reg: SpheresFile, home: string): { Explanation }
	local rules: { Explanation } = {}
	match_project(facts, reg, home, rules)
	return rules
end

-- The tree ------------------------------------------------------------------------------

-- A new spheres file: `"owner": "tools"`, no spheres (§5).
function Spheres.fresh(): any
	local tree = J.obj()
	J.set(tree, "version", J.num(Spheres.VERSION))
	J.set(tree, "owner", "tools")
	J.set(tree, "spheres", J.arr())
	return tree
end

-- Whether a program may write the file whose text is `text` (nil: no file,
-- which a program may create): only a version 2 spheres file with
-- `"owner": "tools"`. Else false and why, for the person.
function Spheres.writable(text: string?, parsed: SpheresFile?): (boolean, string?)
	if text == nil then
		return true, nil
	end
	local reg = parsed or Spheres.read(text)
	if not reg.present then
		return false, "the file is " .. (reg.why or "not a spheres file") .. ": Simul cannot use it and does not write it"
	end
	if reg.owner ~= "tools" then
		return false, 'its owner is "' .. tostring(J.get(reg.tree, "owner") or "hand") .. '": a person edits it by hand, so Simul only reads it'
	end
	return true, nil
end

local function sphere_nodes(tree: any): { any }
	local list = J.get(tree, "spheres")
	return if J.is_arr(list) then list.items else {}
end

local function first_path(node: any, home: string): string?
	return folder_path(J.get(node, "projects_folder"), home)
end

local function taken_names(tree: any, except: any?): { [string]: boolean }
	local taken: { [string]: boolean } = {}
	for _, node in sphere_nodes(tree) do
		local name = J.get(node, "name")
		if type(name) == "string" and node ~= except then
			taken[name] = true
		end
	end
	return taken
end

-- The sphere node named `name` and its index, or nil.
function Spheres.find(tree: any, name: string): (any, number?)
	for i, node in sphere_nodes(tree) do
		if J.get(node, "name") == name then
			return node, i
		end
	end
	return nil, nil
end

-- The sphere node whose projects folder is `path` (normal form compared), or nil.
function Spheres.find_projects_folder(tree: any, path: string, home: string): any
	local want = Spheres.norm(path, home)
	if want == nil then
		return nil
	end
	for _, node in sphere_nodes(tree) do
		if first_path(node, home) == want then
			return node
		end
	end
	return nil
end

-- Seeding (§6) -----------------------------------------------------------------------------

-- Merges `entries` (sphere objects) into `tree` (nil: no spheres file) by first
-- path: an entry whose first path no sphere has is added (its name made free
-- with -2, -3, …; a `seed` marks it `"from": "seed"`); a sphere that has it
-- gets the entry's paths and keys it lacks. An `import` gives a sphere
-- marked `seed` the imported name when no other sphere has it, and removes
-- the mark. Returns the tree, or nil and why when the owner is not tools.
function Spheres.merge(tree: any, entries: { any }, source: string, home: string): (any, string?)
	local out = if tree ~= nil then J.copy(tree) else Spheres.fresh()
	if J.get(out, "owner") ~= "tools" then
		return nil, "owner is not tools"
	end
	if not J.is_arr(J.get(out, "spheres")) then
		J.set(out, "spheres", J.arr())
	end
	local list = J.get(out, "spheres")
	for _, entry in entries do
		local projects_folder = first_path(entry, home)
		local found = if projects_folder ~= nil then Spheres.find_projects_folder(out, projects_folder, home) else nil
		if found == nil then
			local node = J.copy(entry)
			local name = J.get(node, "name")
			J.set(node, "name", Spheres.free_name(if type(name) == "string" then name else "sphere", taken_names(out)))
			if source == "seed" then
				J.set(node, "from", "seed")
			end
			table.insert(list.items, node)
		else
			local have = J.get(found, "auto_adds")
			local seen: { [string]: boolean } = { [projects_folder :: string] = true }
			for _, add in items(have) do
				local n = if J.get(add, "kind") == "folder" then folder_path(J.get(add, "value"), home) else nil
				if n ~= nil then seen[n] = true end
			end
			-- A value here that is not a list stays as written.
			for _, add in (if have == nil or have == J.null or J.is_arr(have) then items(J.get(entry, "auto_adds")) else {}) do
				local n = if J.get(add, "kind") == "folder" then folder_path(J.get(add, "value"), home) else nil
				if n ~= nil and not seen[n] then
					if not J.is_arr(have) then
						have = J.arr()
						J.set(found, "auto_adds", have)
					end
					seen[n] = true
					table.insert(have.items, J.copy(add))
				end
			end
			for _, key in entry.keys do
				if key ~= "name" and key ~= "projects_folder" and key ~= "auto_adds" and key ~= "from" and J.get(found, key) == nil then
					J.set(found, key, J.copy(entry.map[key]))
				end
			end
			if source == "import" and J.get(found, "from") == "seed" then
				local name = J.get(entry, "name")
				if Spheres.valid_name(name) and not taken_names(out, found)[name] then
					local old = J.get(found, "name")
					-- As the editor's rename and seed.ts: the sphere last shown keeps being it.
					if Spheres.rename(out, old, name) == nil and Spheres.editor_value(out, "last") == old then
						Spheres.set_editor(out, "last", name)
					end
				end
				J.del(found, "from")
			end
		end
	end
	return out, nil
end

-- The editor's changes -------------------------------------------------------------------

-- `editors.simul`, made when absent.
function Spheres.editor(tree: any): any
	local editors = J.get(tree, "editors")
	if not J.is_obj(editors) then
		editors = J.obj()
		J.set(tree, "editors", editors)
	end
	local mine = J.get(editors, Spheres.EDITOR)
	if not J.is_obj(mine) then
		mine = J.obj()
		J.set(editors, Spheres.EDITOR, mine)
	end
	return mine
end

-- A value of `editors.simul` as Lua (a string, a number or a boolean), or nil.
function Spheres.editor_value(tree: any, key: string): any
	local mine = J.get(J.get(tree, "editors"), Spheres.EDITOR)
	local v = J.get(mine, key)
	if J.is_num(v) then
		return tonumber(v.raw)
	elseif type(v) == "string" or type(v) == "boolean" then
		return v
	end
	return nil
end

function Spheres.based_on(tree: any): any
	local links = J.get(J.get(J.get(tree, "editors"), Spheres.EDITOR), "based_on")
	return if J.is_obj(links) and #links.keys > 0 then links else nil
end

function Spheres.bundle_sources(tree: any): any
	return J.get(J.get(J.get(tree, "editors"), Spheres.EDITOR), "bundle_sources")
end

function Spheres.has_link_graph(tree: any): boolean
	local sources = Spheres.bundle_sources(tree)
	return Spheres.based_on(tree) ~= nil or (J.is_obj(sources) and #sources.keys > 0)
end

-- Sets a key of `editors.simul` (nil removes it).
function Spheres.set_editor(tree: any, key: string, value: any)
	local mine = Spheres.editor(tree)
	if value == nil then
		J.del(mine, key)
	else
		J.set(mine, key, if type(value) == "number" then J.num(value) else value)
	end
end

-- A new sphere at the end: `{ "name", "paths": [path] }` (plus `from`). Its
-- name is `name` or the folder's, made free. Returns the name, or nil and why.
function Spheres.add(tree: any, path: string, home: string, name: string?, from: string?): (string?, string?)
	if Spheres.find_projects_folder(tree, path, home) ~= nil then
		return nil, "a sphere has this projects folder already"
	end
	local node = J.obj()
	local wanted = name or Spheres.name_for(path, home)
	if name ~= nil and not Spheres.valid_name(name) then
		return nil, "a name is 1 to 32 of a-z 0-9 - _, from a letter or a digit"
	end
	local free = Spheres.free_name(wanted, taken_names(tree))
	J.set(node, "name", free)
	J.set(node, "projects_folder", if path == "~" then "~/" else path)
	if from ~= nil then
		J.set(node, "from", from)
	end
	table.insert(sphere_nodes(tree), node)
	return free, nil
end

-- J.set, at a place the key had.
local function set_at(obj: any, key: string, value: any, at: number)
	table.insert(obj.keys, math.min(at, #obj.keys + 1), key)
	obj.map[key] = value
end

-- A skill that Kit keeps off for one source in one sphere (source_skill_denies.<id>.<sphere>).
export type DenyRow = { id: string, at: number, value: any }

function Spheres.denies(tree: any, name: string): { DenyRow }
	local all = J.get(J.get(J.get(tree, "editors"), Spheres.EDITOR), "source_skill_denies")
	local out: { DenyRow } = {}
	for _, id in keys(all) do
		local rows = J.get(all, id)
		local at = table.find(keys(rows), name)
		if at then table.insert(out, { id = id, at = at, value = J.get(rows, name) }) end
	end
	return out
end

-- Puts them back under `name`, each at its old place; a row that is there now stays.
function Spheres.put_denies(tree: any, name: string, denies: { DenyRow })
	if #denies == 0 then return end
	local mine = Spheres.editor(tree)
	local all = J.get(mine, "source_skill_denies")
	if not J.is_obj(all) then
		all = J.obj()
		J.set(mine, "source_skill_denies", all)
	end
	for _, row in denies do
		local rows = J.get(all, row.id)
		if not J.is_obj(rows) then
			rows = J.obj()
			J.set(all, row.id, rows)
		end
		if J.get(rows, name) == nil then
			set_at(rows, name, J.copy(row.value), row.at)
		end
	end
end

local function rename_editor_references(tree: any, old: string, new: string?)
	local editor = J.get(J.get(tree, "editors"), Spheres.EDITOR)
	local key = "pattern-kept:" .. old
	local value = J.get(editor, key)
	if value ~= nil then
		J.del(editor, key)
		if new then J.set(editor, "pattern-kept:" .. new, value) end
	end
	-- A skill refused in the sphere stays refused under its new name, and goes with a removed sphere: a later one of
	-- that name starts without it. A row that the new name had belongs to no sphere.
	local denies = J.get(editor, "source_skill_denies")
	for _, id in keys(denies) do
		local rows = J.get(denies, id)
		if not J.is_obj(rows) then continue end
		if new then
			J.del(rows, new)
			local at = table.find(rows.keys, old)
			if at then
				rows.keys[at], rows.map[new], rows.map[old] = new, rows.map[old], nil
			end
		else
			J.del(rows, old)
		end
	end
	-- Keep the adopted bundle's sphere through a rename or its inverse.
	local adopted = J.get(editor, "adopted_bundles")
	for _, name in keys(adopted) do
		local record = J.get(adopted, name)
		if J.is_obj(record) and J.get(record, "sphere") == old then
			if new then J.set(record, "sphere", new) else J.del(record, "sphere") end
		end
	end
	if new == nil then return end
	local links = J.get(editor, "based_on")
	if not J.is_obj(links) then return end
	local link = J.get(links, old)
	if link then J.del(links, old); J.set(links, new, link) end
	local template_id = J.get(Spheres.find(tree, old), "template_id")
	for _, name in links.keys do
		local child = J.get(links, name)
		if type(template_id) == "string" and J.get(child, "sphere") == old and J.get(child, "template_id") == template_id
			and J.get(child, "detached") ~= true then J.set(child, "sphere", new) end
		local also = J.get(J.get(child, "overrides"), "also_use")
		for _, verb in { "add", "remove", "order" } do
			local refs = items(J.get(also, verb))
			for i, ref in refs do if ref == old then refs[i] = new end end
		end
	end
end

local function rename_references(tree: any, old: string, new: string?)
	local placements = J.get(tree, "placements")
	for k = #keys(placements), 1, -1 do
		local key = placements.keys[k]
		if J.get(placements, key) == old then
			if new then J.set(placements, key, new) else J.del(placements, key) end
		end
	end
	for _, node in sphere_nodes(tree) do
		local uses = items(J.get(node, "also_use"))
		for k = #uses, 1, -1 do
			if uses[k] == old then
				if new then uses[k] = new else table.remove(uses, k) end
			end
		end
	end
	rename_editor_references(tree, old, new)
end

type InboundUse = { source: any, indices: { number }, remaining: any, duplicate: boolean, ambiguous: boolean, named: number }
export type RemovedReferences = { placements: { string }, uses: { InboundUse }, denies: { DenyRow }?,
	-- The adopted bundles that named it, each with the place of its `sphere` key.
	adopted: { { bundle: string, at: number } }? }

local function same_source(node: any, source: any): boolean
	if not J.is_arr(J.get(node, "also_use")) or #node.keys ~= #source.keys + 1 then return false end
	for _, key in source.keys do
		if not J.equal(J.get(node, key), J.get(source, key)) then return false end
	end
	return true
end

local function same_remaining(uses: any, remaining: any, removed: string): boolean
	local kept = 0
	for _, target in uses.items do
		if target ~= removed then
			kept += 1
			if not J.equal(target, remaining.items[kept]) then return false end
		end
	end
	return kept == #remaining.items
end

local function references(tree: any, name: string, removed_at: number): RemovedReferences
	local refs: RemovedReferences = { placements = {}, uses = {}, denies = Spheres.denies(tree, name) }
	local placements = J.get(tree, "placements")
	for _, path in keys(placements) do
		if J.get(placements, path) == name then table.insert(refs.placements, path) end
	end
	local adopted = J.get(J.get(J.get(tree, "editors"), Spheres.EDITOR), "adopted_bundles")
	local held: { { bundle: string, at: number } } = {}
	for _, bundle in keys(adopted) do
		local record = J.get(adopted, bundle)
		if J.is_obj(record) and J.get(record, "sphere") == name then
			table.insert(held, { bundle = bundle, at = table.find(record.keys, "sphere") :: number })
		end
	end
	refs.adopted = held
	local nodes = sphere_nodes(tree)
	for at, node in nodes do
		if at ~= removed_at then
			local indices: { number }? = nil
			for i, target in items(J.get(node, "also_use")) do
				if target == name then
					if indices == nil then indices = {} end
					table.insert(indices :: { number }, i)
				end
			end
			if indices then
				local source = J.copy(node)
				local remaining = J.get(source, "also_use")
				for i = #indices, 1, -1 do table.remove(remaining.items, indices[i]) end
				J.del(source, "also_use")
				local source_name = J.get(source, "name")
				local named = 1
				local duplicate, ambiguous = false, false
				for j, other in nodes do
					if j == at or j == removed_at or J.get(other, "name") ~= source_name then continue end
					named += 1
					if not same_source(other, source) then continue end
					duplicate = true
					if same_remaining(J.get(other, "also_use"), remaining, name) then
						ambiguous = true
						break
					end
				end
				table.insert(refs.uses, { source = source, indices = indices, remaining = remaining,
					duplicate = duplicate, ambiguous = ambiguous, named = named })
			end
		end
	end
	return refs
end

local function find_use(nodes: { any }, ref: InboundUse): any
	if ref.ambiguous then return nil end
	local exact, candidate, many = nil, nil, false
	local source_name, named = J.get(ref.source, "name"), 0
	for _, node in nodes do
		if J.get(node, "name") ~= source_name then continue end
		named += 1
		-- A new row can match the snapshot of an original row that changed.
		if named > ref.named then return nil end
		if not same_source(node, ref.source) then continue end
		local uses = J.get(node, "also_use")
		if J.equal(uses, ref.remaining) then
			if exact ~= nil then return nil end
			exact = uses
		end
		if candidate ~= nil then many = true end
		candidate = uses
	end
	-- A unique source may have edits to other references. When there was a
	-- duplicate, the recorded post-delete list identifies the exact entry.
	return exact or (if not many and not ref.duplicate then candidate else nil)
end

-- Removes the sphere `name`: its node and where it was, for an undo.
function Spheres.remove(tree: any, name: string): (any, number?, RemovedReferences?)
	local node, i = Spheres.find(tree, name)
	if node == nil or i == nil then
		return nil, nil
	end
	local refs = references(tree, name, i)
	rename_references(tree, name, nil)
	table.remove(sphere_nodes(tree), i)
	return node, i, refs
end

-- Puts a removed sphere back at `at` (or the end). Returns a refusal, if any,
-- and the number of inbound references it could not restore.
function Spheres.insert(tree: any, node: any, at: number?, refs: RemovedReferences?): (string?, number)
	if Spheres.find(tree, J.get(node, "name")) ~= nil then
		return "another sphere has its name now", 0
	end
	local items = sphere_nodes(tree)
	local insert_at = math.clamp(at or (#items + 1), 1, #items + 1)
	local skipped = 0
	if refs then
		local name = J.get(node, "name")
		if #refs.placements > 0 then
			local placements = J.get(tree, "placements")
			if J.is_obj(placements) then
				for _, path in refs.placements do
					if J.get(placements, path) == nil then J.set(placements, path, name) end
				end
			end
		end
		for _, ref in refs.uses do
			local uses = find_use(items, ref)
			if uses == nil then
				skipped += 1
			elseif not table.find(uses.items, name) then
				for _, i in ref.indices do table.insert(uses.items, math.min(i, #uses.items + 1), name) end
			end
		end
		if refs.denies then Spheres.put_denies(tree, name, refs.denies) end
		local adopted = J.get(J.get(J.get(tree, "editors"), Spheres.EDITOR), "adopted_bundles")
		for _, held in refs.adopted or {} do
			local record = J.get(adopted, held.bundle)
			if J.is_obj(record) and J.get(record, "sphere") == nil then set_at(record, "sphere", name, held.at) end
		end
	end
	table.insert(items, insert_at, node)
	return nil, skipped
end

-- A person renames a sphere: the `from` mark goes (§6). Nil, or why not.
function Spheres.rename(tree: any, old: string, new: string): string?
	local node = Spheres.find(tree, old)
	if node == nil then
		return "no sphere " .. old
	end
	if old == new then
		return nil
	end
	if not Spheres.valid_name(new) then
		return "a name is 1 to 32 of a-z 0-9 - _, from a letter or a digit"
	end
	if Spheres.find(tree, new) ~= nil then
		return "another sphere is called " .. new
	end
	rename_references(tree, old, new)
	J.set(node, "name", new)
	J.del(node, "from")
	return nil
end

-- The projects folder of `name` becomes `path`; its other paths stay.
function Spheres.set_projects_folder(tree: any, name: string, path: string, home: string): string?
	local node = Spheres.find(tree, name)
	if node == nil then
		return "no sphere " .. name
	end
	local other = Spheres.find_projects_folder(tree, path, home)
	if other ~= nil and other ~= node then
		return "sphere " .. tostring(J.get(other, "name")) .. " has this projects folder"
	end
	J.set(node, "projects_folder", if path == "~" then "~/" else path)
	if Spheres.editor_value(tree, "pattern-kept:" .. name) ~= nil then
		Spheres.set_editor(tree, "pattern-kept:" .. name, nil)
	end
	return nil
end

-- Moves the sphere `name` to the place of the sphere `at` (a drag): before it
-- when it moves up, after it when it moves down; the others keep their order.
-- `seen` is the list's order the drag was made on: the spheres Spheres.read
-- shows (an object with a valid name, the first of each name). False when
-- the file no longer shows that order (a change saved meanwhile, from this
-- window or another), or when the move would carry the shown sphere past a
-- hidden one of its name, which would then be the one shown.
function Spheres.place(tree: any, name: string, at: string, seen: { string }): boolean
	local items = sphere_nodes(tree)
	local first: { [string]: number } = {}
	local order: { string } = {}
	for k, node in items do
		local n = J.get(node, "name")
		if J.is_obj(node) and Spheres.valid_name(n) and first[n] == nil then
			first[n] = k
			table.insert(order, n)
		end
	end
	local i, j = first[name], first[at]
	if table.concat(order, "\n") ~= table.concat(seen, "\n") or i == nil or j == nil or i == j then
		return false
	end
	for k = i + 1, j - 1 do
		if J.get(items[k], "name") == name then
			return false
		end
	end
	table.insert(items, j, table.remove(items, i))
	return true
end

-- A pattern's folders into the spheres file: each folder that is no sphere's
-- projects folder becomes a sphere marked `"from": "pattern"`; a sphere the pattern
-- made earlier whose folder it no longer matches goes, unless it holds other
-- keys or folders (then only its mark goes, and it stays). Record that reason
-- in editors.simul, not in the sphere. Returns added, removed and kept.
function Spheres.sync_pattern(tree: any, folders: { string }, home: string): ({ string }, { string }, { string })
	local want: { [string]: boolean } = {}
	for _, f in folders do
		local n = Spheres.norm(f, home)
		if n ~= nil then
			want[n] = true
		end
	end
	local added, removed, kept = {}, {}, {}
	local nodes = sphere_nodes(tree)
	local i = 1
	local protected: { [string]: boolean }? = nil
	while i <= #nodes do
		local node = nodes[i]
		local projects_folder = first_path(node, home)
		local name = J.get(node, "name")
		local note = if Spheres.valid_name(name) then "pattern-kept:" .. name else nil
		if note ~= nil and projects_folder ~= nil and want[projects_folder] and Spheres.editor_value(tree, note) ~= nil then
			Spheres.set_editor(tree, note, nil)
		end
		if J.get(node, "from") == "pattern" and (projects_folder == nil or not want[projects_folder]) then
			local own = true
			for _, key in node.keys do
				if key ~= "name" and key ~= "projects_folder" and key ~= "from" then
					own = false
				end
			end
			if own and type(name) == "string" then
				if protected == nil then
					local inbound: { [string]: boolean } = {}
					local placements = J.get(tree, "placements")
					for _, key in keys(placements) do
						local target = J.get(placements, key)
						if type(target) == "string" then inbound[target] = true end
					end
					for _, sphere in nodes do
						for _, target in items(J.get(sphere, "also_use")) do
							if type(target) == "string" then inbound[target] = true end
						end
					end
					protected = inbound
				end
				own = not (protected :: { [string]: boolean })[name]
			end
			if own then
				if type(name) == "string" then rename_editor_references(tree, name, nil) end
				table.remove(nodes, i)
				table.insert(removed, J.get(node, "name"))
				continue
			end
			J.del(node, "from")
			if note ~= nil then
				Spheres.set_editor(tree, note, true)
			end
			table.insert(kept, J.get(node, "name"))
		end
		i += 1
	end
	for _, f in folders do
		if Spheres.find_projects_folder(tree, f, home) == nil then
			local name = Spheres.add(tree, f, home, nil, "pattern")
			if name ~= nil then
				table.insert(added, name)
			end
		end
	end
	return added, removed, kept
end

local function read_text(fs: any, path: string, limit: number): string?
	local ok, value = pcall(fs.read, path, limit)
	return if ok and type(value) == "string" then value else nil
end

local function exists(fs: any, path: string): boolean
	local ok, yes = pcall(fs.exists, path)
	return ok and yes == true
end

local function relative_to(dir: string, path: string): string?
	return Spheres.norm(if string.sub(path, 1, 1) == "/" then path else dir .. "/" .. path, "")
end

local function parent(path: string): string?
	return if path == "/" then nil else (string.match(path, "^(.+)/[^/]+$") or "/")
end

local git_escapes: { [string]: string } = { n = "\n", t = "\t", b = "\b" }

local function unquote_git(raw: string): string
	local value: { string } = {}
	local quoted, escaped = false, false
	for i = 1, #raw do
		local c = string.sub(raw, i, i)
		if escaped then
			table.insert(value, git_escapes[c] or c)
			escaped = false
		elseif c == "\\" then
			escaped = true
		elseif c == '"' then
			quoted = not quoted
		elseif not quoted and (c == ";" or c == "#") then
			break
		else
			table.insert(value, c)
		end
	end
	return trim(table.concat(value))
end

-- Both scanners read a few layouts of a file that the TypeScript reader parses
-- in full (Bun.TOML, git config); tests/fixtures/spheres/scanners.json holds
-- both. For a kata layout they do not read, they give no name, not a wrong one.
local function without_bom(text: string): string
	return (string.gsub(text, "^\239\187\191", ""))
end

-- Whether the section header at `from` names a remote, and where the line goes
-- on; nil when no header is there. A quoted name can hold `]`.
local function git_header(line: string, from: number): (boolean?, number)
	local plain, after = string.match(line, '^%s*%[([^%]"]+)%]()', from)
	if plain then return string.match(string.lower(plain), "^remote%.") ~= nil, after :: any end
	local section, at = string.match(line, '^%s*%[([%w%.%-]+)%s+"()', from)
	if not section then return nil, from end
	local i = at :: any
	while i <= #line do
		local c = string.sub(line, i, i)
		if c == "\\" then
			i += 2
		elseif c == '"' then
			if string.sub(line, i + 1, i + 1) ~= "]" then break end
			return string.lower(section) == "remote", i + 2
		else
			i += 1
		end
	end
	return false, #line + 1
end

-- Whether a line that ends in `\` goes on, and the quote state after it: a
-- backslash in a comment joins nothing.
local function git_goes_on(line: string, quoted: boolean): (boolean, boolean)
	local i = 1
	while i <= #line do
		local c = string.sub(line, i, i)
		if c == "\\" then
			if i == #line then return true, quoted end
			i += 1
		elseif c == '"' then
			quoted = not quoted
		elseif not quoted and (c == "#" or c == ";") then
			return false, false
		end
		i += 1
	end
	return false, false
end

function Spheres.git_remotes(text: string): { string }
	local remotes: { string } = {}
	local remote, quoted = false, false
	local parts: { string } = {}
	local lines = string.split(without_bom(text), "\n")
	for n, raw in lines do
		local line = if string.sub(raw, -1) == "\r" then string.sub(raw, 1, -2) else raw
		if n < #lines and string.sub(line, -1) == "\\" then
			local goes_on
			goes_on, quoted = git_goes_on(line, quoted)
			if goes_on then
				table.insert(parts, string.sub(line, 1, -2))
				continue
			end
		end
		if #parts > 0 then
			table.insert(parts, line)
			line, parts = table.concat(parts), {}
		end
		quoted = false
		local from = 1
		while true do
			local named, after = git_header(line, from)
			if named == nil then break end
			remote, from = named, after
		end
		if remote then
			-- unquote_git trims: a lazy pattern here is quadratic on a long run of spaces.
			local key, at = string.match(line, "^%s*([%w%-]+)%s*=()", from)
			if key and string.lower(key) == "url" then table.insert(remotes, unquote_git(trim(string.sub(line, at :: any)))) end
		end
	end
	return remotes
end

-- A TOML string value and nothing after it but a comment; nil for any other.
local function toml_string(rhs: string): string?
	for _, quote in { '"""', "'''" } do
		if string.sub(rhs, 1, 3) == quote then
			local body = "^" .. quote .. (if quote == '"""' then '([^"\\]*)' else "([^']*)") .. quote
			return string.match(rhs, body .. "%s*$") or string.match(rhs, body .. "%s*#")
		end
	end
	local literal = string.match(rhs, "^'([^']*)'%s*$") or string.match(rhs, "^'([^']*)'%s*#")
	if literal then return literal end
	-- The string ends at its first bare quote: a comment can hold more.
	local i = if string.sub(rhs, 1, 1) == '"' then 2 else #rhs + 1
	while i <= #rhs and string.sub(rhs, i, i) ~= '"' do
		i += if string.sub(rhs, i, i) == "\\" then 2 else 1
	end
	if i > #rhs or not (string.match(rhs, "^%s*$", i + 1) or string.match(rhs, "^%s*#", i + 1)) then return nil end
	local decoded = J.decode(string.sub(rhs, 1, i))
	return if type(decoded) == "string" then decoded else nil
end

-- A `.kata.toml` comes from the repository and is read in the window's poll, so
-- each pattern stays linear: `(.*)$`, never a lazy match before `%s*$`.
local function kata_value(line: string, project: boolean, top: boolean): string?
	if project then
		local rhs = string.match(line, "^%s*name%s*=%s*(.*)$") or string.match(line, "^%s*'name'%s*=%s*(.*)$")
		if rhs then return rhs end
		local key, value = string.match(line, '^%s*(".-")%s*=%s*(.*)$')
		if key and J.decode((string.gsub(key, "\\U0000(%x%x%x%x)", "\\u%1"))) == "name" then return value end
		return nil
	end
	return if top then string.match(line, "^%s*project%s*%.%s*name%s*=%s*(.*)$") else nil
end

-- How many `[` and `{` the line leaves open, less those it closes.
local function nesting(line: string): (number, number)
	local square, curly, i = 0, 0, 1
	while true do
		local at = string.find(line, "[\"'#%[%]{}]", i)
		if not at then break end
		local c = string.sub(line, at, at)
		if c == "#" then break end
		i = at + 1
		if c == "[" then
			square += 1
		elseif c == "]" then
			square -= 1
		elseif c == "{" then
			curly += 1
		elseif c == "}" then
			curly -= 1
		else
			while i <= #line and string.sub(line, i, i) ~= c do
				i += if c == '"' and string.sub(line, i, i) == "\\" then 2 else 1
			end
			i += 1
		end
	end
	return square, curly
end

function Spheres.kata_project(text: string): string?
	local lines = string.split(without_bom(text), "\n")
	local project, top, array = false, true, 0
	for _, line in lines do
		-- A multi-line string can hold what reads as a header or a name, so a
		-- name after one is unsure. A complete `name` value is no such string.
		if string.find(line, '"""', 1, true) or string.find(line, "'''", 1, true) then
			local rhs = string.match(line, "^%s*name%s*=%s*(.*)$") or string.match(line, "^%s*project%s*%.%s*name%s*=%s*(.*)$")
			if not rhs or toml_string(rhs) == nil then
				-- A name on this line, before a comment with quotes, is still certain.
				local value = if rhs then nil else kata_value(line, project, top)
				return if value then toml_string(value) else nil
			end
		end
		local square, curly = nesting(line)
		-- An inline table over several lines holds names of its own: give up.
		if curly > 0 then return nil end
		-- A line of an open array is a value: `["project"]` there is no header.
		if array > 0 then
			array += square
			continue
		end
		array = math.max(square, 0)
		if string.match(line, "^%s*%[") then
			-- Only a comment may follow a header. Any other line that starts
			-- with `[` leaves the table unknown.
			local section = string.match(line, "^%s*%[([^%[%]]+)%]%s*$") or string.match(line, "^%s*%[([^%[%]]+)%]%s*#")
			section = if section then trim(section) else nil
			project, top = section == "project" or section == '"project"' or section == "'project'", false
			continue
		end
		if top then
			local inline = string.match(line, '^%s*project%s*=%s*{%s*name%s*=%s*"([^"\\]*)"%s*}%s*$')
				or string.match(line, "^%s*project%s*=%s*{%s*name%s*=%s*'([^']*)'%s*}%s*$")
			if inline then return inline end
		end
		local rhs = kata_value(line, project, top)
		if rhs then return toml_string(rhs) end
	end
	return nil
end

type MarkerPaths = { [string]: string | false }
export type RootFacts = { remotes: { string }, root_entries: { string }, kata_project: string?, primary: string?, marker_paths: MarkerPaths? }

-- The place of `path` in the folder that its ovnfs checkout was opened on, nil
-- for any other path. ovnfs's state is the only evidence: a name or a file in
-- the checkout could claim another folder.
function Spheres.ovnfs_source(path: string, mount: string, sources: { [string]: string }): string?
	if path == mount or not Spheres.under(path, mount) then return nil end
	local name, rest = string.match(string.sub(path, if mount == "/" then 2 else #mount + 2), "^([^/]+)(.*)$")
	local source = if name then sources[name] else nil
	if source == nil or Spheres.under(source, mount) then return nil end
	return if source == "/" and rest ~= "" then rest else source .. rest
end

-- The source folder of each checkout in an ovnfs state file, by checkout name.
-- `decode`: Tern's own JSON decoder, much faster than ojson; both forms work.
function Spheres.ovnfs_sources(text: string, decode: ((string) -> any)?): { [string]: string }
	local ok, state = pcall(decode or J.decode, text)
	local function get(from: any, key: string): any
		if type(from) ~= "table" then return nil end
		return if J.is_obj(from) then J.get(from, key) else from[key]
	end
	local function list(key: string): { any }
		local value = if ok then get(state, key) else nil
		if J.is_arr(value) then return value.items end
		return if type(value) == "table" and value[1] ~= nil then value else {}
	end
	local dirs: { [string]: string } = {}
	for _, base in list("bases") do
		local id, dir = get(base, "id"), get(base, "dir")
		if type(id) == "string" and type(dir) == "string" and string.sub(dir, 1, 1) == "/" then dirs[id] = Spheres.norm(dir, "") :: string end
	end
	local out: { [string]: string } = {}
	for _, checkout in list("checkouts") do
		local name, base = get(checkout, "name"), get(checkout, "base")
		if type(name) == "string" and type(base) == "string" and dirs[base] then out[name] = dirs[base] end
	end
	return out
end

type Ovnfs = { mount: string, file: string, sources: { [string]: string }? }
-- One read of the state for each root cache, so for each poll.
local ovnfs_of: { [any]: Ovnfs } = setmetatable({}, { __mode = "k" }) :: any
local ovnfs_text: string?, ovnfs_last: { [string]: string } = nil, {}
-- The mount's folder behind links, resolved once: ovnfs serves it over NFS, and a call into it can wait for minutes.
local real_mounts: { [string]: string } = {}
local mount_asked: { [string]: number } = {}
local mounts: { [string]: true } = {}
local MOUNT_ASK_S, MOUNT_PAUSE_S = 20, 300

local function real_mount(mount: string, real_folder: ((string) -> string?)?): string
	if real_mounts[mount] == nil and real_folder then
		-- The resolver answers later, from a child process. Without an answer, ask again after a pause.
		local now = os.time()
		if now - (mount_asked[mount] or 0) >= MOUNT_PAUSE_S then mount_asked[mount] = now end
		if now - mount_asked[mount] < MOUNT_ASK_S then real_mounts[mount] = real_folder(mount) :: string end
	end
	return real_mounts[mount] or mount
end

-- The folder that holds the ovnfs checkouts, as configured; nil without a home.
function Spheres.mount_dir(home: string, getenv: ((string) -> string?)?): string?
	local set = if getenv then getenv("OVNFS_MOUNT") else nil
	if home == "" then return nil end
	return Spheres.norm(if set and set ~= "" then set else "~/checkouts", home)
end

-- The same folder behind links, as far as `real_mount` knows it.
function Spheres.known_mount(mount: string): string
	return real_mounts[mount] or mount
end

-- Whether a path is in an ovnfs mount that `checkout_source` knows, as spelled or behind links.
function Spheres.in_mount(path: string): boolean
	for mount in mounts do
		local real = real_mounts[mount]
		if Spheres.under(path, mount) or real and Spheres.under(path, real) then return true end
	end
	return false
end

-- This machine's ovnfs folders; one table for each root cache.
local function ovnfs_here(home: string, by_root: any?): Ovnfs
	local known: Ovnfs? = if by_root then ovnfs_of[by_root] else nil
	if known then return known end
	local host: any = tern
	local function env(key: string): string?
		local value = if host and host.getenv then host.getenv(key) else nil
		return if value ~= "" then value else nil
	end
	local made: Ovnfs = {
		mount = Spheres.mount_dir(home, env) or "",
		file = (env("OVNFS_STATE") or (env("XDG_STATE_HOME") or home .. "/.local/state") .. "/ovnfs") .. "/state.json",
	}
	if by_root then ovnfs_of[by_root] = made end
	return made
end

local function sources_of(ovnfs: Ovnfs, fs: any): { [string]: string }
	if ovnfs.sources == nil then
		local host: any = tern
		local text = read_text(fs, ovnfs.file, 4 * 1024 * 1024)
		if text == nil and exists(fs, ovnfs.file) then
			-- The state is there and cannot be read now: the last list stands in,
			-- and nobody may keep what they derive (lib/mount_fs.luau `misses`).
			if fs.misses then fs.misses += 1 end
			return ovnfs_last
		end
		if text ~= ovnfs_text then
			local first, old = ovnfs_text == nil, ovnfs_last
			ovnfs_last = if text then Spheres.ovnfs_sources(text, if host and host.json then host.json.decode else nil) else {}
			-- What lib/mount_fs.luau knows of a checkout does not hold for another one with its name.
			if fs.forget and not first then
				local function forget(name: string)
					fs.forget(ovnfs.mount .. "/" .. name)
					fs.forget(Spheres.known_mount(ovnfs.mount) .. "/" .. name)
				end
				for name, dir in old do if ovnfs_last[name] ~= dir then forget(name) end end
				for name in ovnfs_last do if old[name] == nil then forget(name) end end
			end
			ovnfs_text = text
		end
		ovnfs.sources = ovnfs_last
	end
	return ovnfs.sources :: { [string]: string }
end

-- The mount of this machine's ovnfs checkouts ("" without a home) and each checkout's source folder, by name.
function Spheres.checkouts(fs: any, home: string): (string, { [string]: string })
	local ovnfs = ovnfs_here(home)
	return ovnfs.mount, if ovnfs.mount == "" then {} else sources_of(ovnfs, fs)
end

-- ovnfs_source with this machine's ovnfs folders; nil also when the source
-- folder is gone. A caller that keeps an answer for `path` must keep this too:
-- a checkout's name can come back with another source. `real_folder` follows
-- links in the mount and in the source.
function Spheres.checkout_source(path: string, fs: any, home: string, by_root: { [string]: RootFacts }?, real_folder: ((string) -> string?)?): string?
	if fs == nil or home == "" then return nil end
	local ovnfs = ovnfs_here(home, by_root)
	local mount = ovnfs.mount
	if mount == "" then return nil end
	mounts[mount] = true
	if not Spheres.under(path, mount) then
		mount = real_mount(mount, real_folder)
	end
	if path == mount or not Spheres.under(path, mount) then return nil end
	local name = string.match(string.sub(path, #mount + 2), "^[^/]+")
	local source = if name then sources_of(ovnfs, fs)[name] else nil
	-- A source in the mount names no folder, so do not look for it there.
	if name == nil or source == nil or Spheres.under(source, ovnfs.mount) or not exists(fs, source) then return nil end
	return Spheres.ovnfs_source(path, mount, { [name] = real_folder and real_folder(source) or source })
end

-- Use the window's known primary anchor when it has one. A linked checkout
-- supplies its own root entries, and shares the common repository config.
function Spheres.project_facts(cwd: string, counterpart: string?, fs: any, reg: SpheresFile, by_root: { [string]: RootFacts }?,
	resolve: ((string) -> string?)?, track_markers: boolean?, real_folder: ((string) -> string?)?): (ProjectFacts, MarkerPaths?)
	local path = Spheres.norm(cwd, reg.home)
	if path == nil then return { anchors = {}, project_keys = {} }, nil end
	counterpart = Spheres.norm(counterpart, reg.home)
	if fs == nil then
		local anchors = { path }
		if counterpart and counterpart ~= path then table.insert(anchors, counterpart) end
		return { anchors = anchors, project_keys = { path } }, nil
	end
	local root, dot_git = path, nil
	local misses = fs.misses
	local dir: string? = path
	while dir do
		local candidate = (if dir == "/" then "" else dir) .. "/.git"
		if exists(fs, candidate) then root, dot_git = dir, candidate; break end
		dir = parent(dir)
	end
	local known = if by_root then by_root[root] else nil
	if known == nil then
		local primary, config_dir = nil, dot_git
		if dot_git then
			local clue = read_text(fs, dot_git, 4096)
			local gitdir = if clue then string.match(clue, "^gitdir:%s*([^\r\n]-)%s*$") else nil
			if gitdir then
				config_dir = relative_to(root, gitdir)
				if config_dir then
					local common = read_text(fs, config_dir .. "/commondir", 4096)
					if common then
						local common_dir = string.match(common, "^%s*(.-)%s*$") :: string
						config_dir = relative_to(config_dir, common_dir)
					else
						config_dir = string.match(config_dir, "^(.-)/worktrees/[^/]+$") or config_dir
					end
					if config_dir then
						primary = string.match(config_dir, "^(.*)/%.git$")
						if primary == "" then primary = "/" end
					end
				end
			end
		end
		known = { remotes = {}, root_entries = {}, primary = primary }
		if reg.has_remotes and config_dir then
			local config = read_text(fs, config_dir .. "/config", 1024 * 1024)
			if config then known.remotes = Spheres.git_remotes(config) end
		end
		local need_kata = false
		local marker_paths: MarkerPaths? = if track_markers then {} else nil
		known.marker_paths = marker_paths
		for marker in reg.markers do
			if string.sub(marker, 1, 5) == "kata:" then
				need_kata = true
			else
				local candidate = (if root == "/" then "" else root) .. "/" .. marker
				if exists(fs, candidate) then
					local real = if resolve then resolve(candidate) else candidate
					if marker_paths then marker_paths[candidate] = real or false end
					if real and Spheres.under(real, root) then table.insert(known.root_entries, marker) end
				end
			end
		end
		if need_kata then
			local config = read_text(fs, root .. "/.kata.toml", 64 * 1024)
			if config then known.kata_project = Spheres.kata_project(config) end
		end
		-- Not from a checkout whose files are not read yet (lib/mount_fs.luau).
		if by_root and fs.misses == misses then by_root[root] = known end
	end
	local root_facts = known :: RootFacts
	local primary = root_facts.primary
	-- A .git file keeps the letter case or link it was written with; the
	-- sphere folders it must match are resolved.
	if primary ~= nil and real_folder then primary = real_folder(primary) or primary end
	local current_suffix = if root == "/" and root ~= path then path else string.sub(path, #root + 1)
	if primary == nil and counterpart ~= nil and dot_git ~= nil then
		if current_suffix == "" then
			primary = counterpart
		elseif string.sub(counterpart, -#current_suffix) == current_suffix then
			primary = string.sub(counterpart, 1, -#current_suffix - 1)
		end
	end
	local facts: ProjectFacts = {
		anchors = { path }, project_keys = { root },
		remotes = root_facts.remotes, root_entries = root_facts.root_entries, kata_project = root_facts.kata_project,
	}
	local anchor = counterpart or (if primary then primary .. current_suffix else nil)
	if anchor and anchor ~= path then table.insert(facts.anchors, anchor) end
	-- An ovnfs checkout is also in the spheres of its source folder, with the
	-- source's own primary checkout when that is a linked one. The source comes
	-- before a primary checkout: a worktree copied inside the checkout still
	-- names the source's primary checkout.
	local source = Spheres.checkout_source(path, fs, reg.home, by_root, real_folder)
	local source_root = if source then Spheres.checkout_source(root, fs, reg.home, by_root, real_folder) else nil
	if source then
		local bare: any = { home = reg.home, markers = {}, has_remotes = false }
		local from = Spheres.project_facts(source, nil, fs, bare, nil, nil, nil, real_folder)
		-- No source root: the checkout has no Git and lies in a repository around the
		-- mount. The source is then its own project.
		local keys = if source_root and source_root ~= source then Spheres.project_facts(source_root, nil, fs, bare, nil, nil, nil, real_folder).project_keys else from.project_keys
		for _, anchor_path in from.anchors do
			if not table.find(facts.anchors, anchor_path) then table.insert(facts.anchors, anchor_path) end
		end
		for _, key in keys do
			if not table.find(facts.project_keys, key) then table.insert(facts.project_keys, key) end
		end
	end
	if primary and not table.find(facts.project_keys, primary) then table.insert(facts.project_keys, primary) end
	return facts, root_facts.marker_paths
end

-- Only the display sphere controls the card's view; Other keeps its old rule.
function Spheres.display_names(facts: ProjectFacts, reg: SpheresFile, home: string): { string }
	local name = Spheres.which(facts, reg, home).display
	return if name then { name } else {}
end

return Spheres
