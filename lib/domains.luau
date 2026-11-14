--!strict
-- The agent-domains registry (`~/@dev/agent-domains/CONTRACT.md`, version 1,
-- amendments 1–5): reading it, `which` for a path, the seed merge, and the
-- changes Agent Radar's editor makes. Pure: the file and the lock are
-- lib/domains_file.luau's; the tests run every case of the contract's
-- fixtures (tests/fixtures/agent-domains/) under the plain `luau` CLI.
--
-- A domain is a name and its folders; the first folder is its base, where
-- Radar puts a new project of that domain (Radar's "base" is a domain). The
-- registry is a file Radar, the omp side and a user's scripts share, so a
-- change keeps every key Radar does not own as it found it: Radar changes
-- only domain names, `paths`, `from`, `modes` and `editors.agent-radar` (§5).

local J = require("./ojson")

local D = {}

D.VERSION = 1
D.EDITOR = "agent-radar"

export type Domain = {
	name: string,
	paths: { string }, -- the valid ones, as written (`~/…` or `/…`)
	grants: { string },
	limits: { string },
	from: string?,
	modes: { string },
	nobase: boolean,
}

export type Reg = {
	present: boolean, -- false: read as absent (`why` says why when a file was there)
	why: string?,
	owner: string, -- "tools" | "hand"
	domains: { Domain },
	neutral: { string },
	tree: any, -- the whole file (lib/ojson.luau), nil when absent
}

-- Paths (§3) -----------------------------------------------------------------------------

-- The normal form: `~` and a leading `~/` become `home`; repeated `/`, `.`
-- segments and a trailing `/` go; `..` removes the segment before it. Nil for
-- a path that is not absolute after this.
function D.norm(path: any, home: string): string?
	if type(path) ~= "string" or path == "" then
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

-- A normal path is under a normal folder when it is equal to it or continues
-- it after a `/`.
function D.under(path: string, folder: string): boolean
	if folder == "/" then
		return true
	end
	return path == folder or string.sub(path, 1, #folder + 1) == folder .. "/"
end

function D.depth(path: string): number
	if path == "/" then
		return 0
	end
	local _, n = string.gsub(path, "/", "")
	return n
end

-- `path` as `~/…` when it is under `home`.
function D.short(path: string, home: string): string
	if path == home then
		return "~"
	elseif home ~= "" and string.sub(path, 1, #home + 1) == home .. "/" then
		return "~" .. string.sub(path, #home + 1)
	end
	return path
end

-- Names (§2): 1 to 32 of a-z 0-9 - _, starting with a letter or a digit.
function D.valid_name(name: any): boolean
	return type(name) == "string" and #name >= 1 and #name <= 32 and string.match(name, "^[a-z0-9][a-z0-9_%-]*$") ~= nil
end

-- A domain name made from a folder's last name: `~/@dev` is `dev`,
-- `~/@pim/Notes.vault` is `notes-vault`; "home" for the home folder itself.
function D.name_for(path: string, home: string?): string
	local p = D.norm(path, home or "") or path
	if home ~= nil and p == home then
		return "home"
	end
	local last = string.match(p, "([^/]+)$") or ""
	local name = string.gsub(string.lower(last), "[^a-z0-9_%-]+", "-")
	name = string.gsub(name, "^[%-_]+", "")
	name = string.sub(name, 1, 32)
	name = string.gsub(name, "[%-_]+$", "")
	return if name == "" then "domain" else name
end

-- `name`, else `name-2`, `name-3`, … the first that `taken` lacks (§6).
function D.free_name(name: string, taken: { [string]: boolean }): string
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

-- Reading (§2) ---------------------------------------------------------------------------

local function strings(v: any): { string }
	local out: { string } = {}
	if J.is_arr(v) then
		for _, item in v.items do
			if type(item) == "string" then
				table.insert(out, item)
			end
		end
	end
	return out
end

local function absent(why: string?): Reg
	return { present = false, why = why, owner = "hand", domains = {}, neutral = {}, tree = nil }
end

-- A registry from the file's text (nil: no file). A file that is not JSON,
-- whose `version` is not 1, or whose `domains` is not an array reads as
-- absent, with why. A domain whose name is not valid, or repeats an earlier
-- one, is skipped; a path that is not valid is left out.
function D.read(text: string?): Reg
	if text == nil then
		return absent(nil)
	end
	local tree, err = J.decode(text)
	if tree == nil then
		return absent("not JSON (" .. tostring(err) .. ")")
	end
	if not J.is_obj(tree) then
		return absent("not a JSON object")
	end
	local version = J.number(J.get(tree, "version"))
	if version ~= D.VERSION then
		return absent("version " .. (if J.is_num(J.get(tree, "version")) then J.get(tree, "version").raw else "missing") .. ", not 1")
	end
	local list = J.get(tree, "domains")
	if not J.is_arr(list) then
		return absent("its domains is not a list")
	end
	local owner = if J.get(tree, "owner") == "tools" then "tools" else "hand"
	local seen: { [string]: boolean } = {}
	local domains: { Domain } = {}
	for _, node in list.items do
		local name = J.get(node, "name")
		if J.is_obj(node) and D.valid_name(name) and not seen[name] then
			seen[name] = true
			local paths: { string } = {}
			for _, p in strings(J.get(node, "paths")) do
				if D.norm(p, "/h") ~= nil then
					table.insert(paths, p)
				end
			end
			local from = J.get(node, "from")
			local modes: { string } = {}
			for _, mode in strings(J.get(node, "modes")) do
				if mode ~= "" and table.find(modes, mode) == nil then
					table.insert(modes, mode)
				end
			end
			table.insert(domains, {
				name = name,
				paths = paths,
				modes = modes,
				nobase = J.get(node, "base") == false,
				grants = strings(J.get(node, "grants")),
				limits = strings(J.get(node, "limits")),
				from = if from == "seed" or from == "pattern" then from else nil,
			})
		end
	end
	return { present = true, why = nil, owner = owner, domains = domains, neutral = strings(J.get(tree, "neutral")), tree = tree }
end

-- The base (§2 amendment 2), or none for a set of folders.
function D.base(d: Domain, home: string): string?
	return if d.nobase then nil else D.norm(d.paths[1], home)
end

export type Focus = { view: { string }?, how: string, mode: string? }
export type Look = { symbol: string?, tint: string? }

local function focus_file(text: string?): any
	local raw = if text ~= nil then J.decode(text) else nil
	return if J.is_obj(raw) and J.number(J.get(raw, "version")) == 1 then raw else nil
end

-- §4: a direct list decides alone, else the exact mode; no match means all.
function D.focus(text: string?, reg: Reg): Focus
	local raw = focus_file(text)
	local mode = J.get(raw, "mode")
	mode = if type(mode) == "string" and mode ~= "" then mode else nil
	local direct = J.get(raw, "domains")
	local out: { string } = {}
	if J.is_arr(direct) then
		local want: { [string]: boolean } = {}
		for _, name in direct.items do
			if type(name) == "string" then want[name] = true end
		end
		for _, d in reg.domains do
			if want[d.name] then table.insert(out, d.name) end
		end
		return { view = if #out > 0 then out else nil, how = "domains", mode = mode }
	end
	if mode == nil then return { how = "none" } end
	for _, d in reg.domains do
		if table.find(d.modes, mode) ~= nil then table.insert(out, d.name) end
	end
	return { view = if #out > 0 then out else nil, how = if #out > 0 then "mode" else "unmapped", mode = mode }
end

function D.known(text: string?): { string }
	local out: { string } = {}
	for _, mode in strings(J.get(focus_file(text), "modes")) do
		if mode ~= "" and table.find(out, mode) == nil then table.insert(out, mode) end
	end
	return out
end

function D.looks(text: string?): { [string]: Look }
	local out: { [string]: Look } = {}
	local looks = J.get(focus_file(text), "looks")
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

-- Every mode some domain lists, in the order they first appear.
function D.modes(reg: Reg): { string }
	local out: { string } = {}
	for _, d in reg.domains do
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
function D.toggle_mode(tree: any, name: string, mode: string): string?
	local node = D.find(tree, name)
	if node == nil then
		return "no domain " .. name
	end
	if mode == "" then
		return "a mode has a name"
	end
	local cur = J.get(node, "modes")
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

-- `which` (§3) -----------------------------------------------------------------------------

export type Which = { domains: { string }, grants: { string }, limits: { string }, listed: boolean, neutral: boolean }

local function add_once(list: { string }, seen: { [string]: boolean }, items: { string })
	for _, item in items do
		if not seen[item] then
			seen[item] = true
			table.insert(list, item)
		end
	end
end

-- What a place on disk is. `anchors`: the path, then (for a path inside a
-- linked git worktree) the same place in the primary checkout.
function D.which(anchors: { string }, reg: Reg, home: string): Which
	local norm: { string } = {}
	for _, a in anchors do
		local n = D.norm(a, home)
		if n ~= nil then
			table.insert(norm, n)
		end
	end
	local hits: { { d: Domain, depth: number, at: number } } = {}
	for at, d in reg.domains do
		local best = -1
		for _, p in d.paths do
			local folder = D.norm(p, home)
			if folder ~= nil then
				for _, a in norm do
					if D.under(a, folder) then
						best = math.max(best, D.depth(folder))
					end
				end
			end
		end
		if best >= 0 then
			table.insert(hits, { d = d, depth = best, at = at })
		end
	end
	type Hit = { d: Domain, depth: number, at: number }
	table.sort(hits, function(a: Hit, b: Hit): boolean
		if a.depth ~= b.depth then
			return a.depth > b.depth
		end
		return a.at < b.at
	end)
	local out: Which = { domains = {}, grants = {}, limits = {}, listed = #hits > 0, neutral = false }
	local granted: { [string]: boolean } = {}
	local limited: { [string]: boolean } = {}
	for _, h in hits do
		table.insert(out.domains, h.d.name)
		if h.depth == hits[1].depth then
			add_once(out.grants, granted, h.d.grants)
		end
		add_once(out.limits, limited, h.d.limits)
	end
	if #hits == 0 then
		local first = D.norm(anchors[1], home)
		if first ~= nil then
			for _, p in reg.neutral do
				local folder = D.norm(p, home)
				if folder ~= nil and D.under(first, folder) then
					out.neutral = true
				end
			end
		end
	end
	return out
end

-- The tree ------------------------------------------------------------------------------

-- A new registry: `"owner": "tools"`, no domains (§5).
function D.fresh(): any
	local tree = J.obj()
	J.set(tree, "version", J.num(1))
	J.set(tree, "owner", "tools")
	J.set(tree, "domains", J.arr())
	return tree
end

-- Whether a program may write the file whose text is `text` (nil: no file,
-- which a program may create): only a version 1 registry with
-- `"owner": "tools"`. Else false and why, for the person.
function D.writable(text: string?): (boolean, string?)
	if text == nil then
		return true, nil
	end
	local reg = D.read(text)
	if not reg.present then
		return false, "the file is " .. (reg.why or "not a registry") .. ": Radar reads it as no registry and does not write it"
	end
	if reg.owner ~= "tools" then
		return false, 'its owner is "' .. tostring(J.get(reg.tree, "owner") or "hand") .. '": a person edits it by hand, so Radar only reads it'
	end
	return true, nil
end

local function domain_nodes(tree: any): { any }
	local list = J.get(tree, "domains")
	return if J.is_arr(list) then list.items else {}
end

local function first_path(node: any, home: string): string?
	local paths = J.get(node, "paths")
	if not J.is_arr(paths) then
		return nil
	end
	return D.norm(paths.items[1], home)
end

local function taken_names(tree: any, except: any?): { [string]: boolean }
	local taken: { [string]: boolean } = {}
	for _, node in domain_nodes(tree) do
		local name = J.get(node, "name")
		if type(name) == "string" and node ~= except then
			taken[name] = true
		end
	end
	return taken
end

-- The domain node named `name` and its index, or nil.
function D.find(tree: any, name: string): (any, number?)
	for i, node in domain_nodes(tree) do
		if J.get(node, "name") == name then
			return node, i
		end
	end
	return nil, nil
end

-- The domain node whose first path is `path` (normal form compared), or nil.
function D.find_base(tree: any, path: string, home: string): any
	local want = D.norm(path, home)
	if want == nil then
		return nil
	end
	for _, node in domain_nodes(tree) do
		if first_path(node, home) == want then
			return node
		end
	end
	return nil
end

-- Seeding (§6) -----------------------------------------------------------------------------

-- Merges `entries` (domain objects) into `tree` (nil: no registry) by first
-- path: an entry whose first path no domain has is added (its name made free
-- with -2, -3, …; a `seed` marks it `"from": "seed"`); a domain that has it
-- gets the entry's paths and keys it lacks. An `import` gives a domain
-- marked `seed` the imported name when no other domain has it, and removes
-- the mark. Returns the tree, or nil and why when the owner is not tools.
function D.merge(tree: any, entries: { any }, source: string, home: string): (any, string?)
	local out = if tree ~= nil then J.copy(tree) else D.fresh()
	if J.get(out, "owner") ~= "tools" then
		return nil, "owner is not tools"
	end
	if not J.is_arr(J.get(out, "domains")) then
		J.set(out, "domains", J.arr())
	end
	local list = J.get(out, "domains")
	for _, entry in entries do
		local base = first_path(entry, home)
		local found = if base ~= nil then D.find_base(out, base, home) else nil
		if found == nil then
			local node = J.copy(entry)
			local name = J.get(node, "name")
			J.set(node, "name", D.free_name(if type(name) == "string" then name else "domain", taken_names(out)))
			if source == "seed" then
				J.set(node, "from", "seed")
			end
			table.insert(list.items, node)
		else
			local have = J.get(found, "paths")
			if not J.is_arr(have) then
				have = J.arr()
				J.set(found, "paths", have)
			end
			local seen: { [string]: boolean } = {}
			for _, p in have.items do
				local n = D.norm(p, home)
				if n ~= nil then
					seen[n] = true
				end
			end
			for _, p in strings(J.get(entry, "paths")) do
				local n = D.norm(p, home)
				if n ~= nil and not seen[n] then
					seen[n] = true
					table.insert(have.items, p)
				end
			end
			for _, key in entry.keys do
				if key ~= "name" and key ~= "paths" and key ~= "from" and J.get(found, key) == nil then
					J.set(found, key, J.copy(entry.map[key]))
				end
			end
			if source == "import" and J.get(found, "from") == "seed" then
				local name = J.get(entry, "name")
				if D.valid_name(name) and not taken_names(out, found)[name] then
					J.set(found, "name", name)
				end
				J.del(found, "from")
			end
		end
	end
	return out, nil
end

-- The editor's changes -------------------------------------------------------------------

-- `editors.agent-radar`, made when absent.
function D.editor(tree: any): any
	local editors = J.get(tree, "editors")
	if not J.is_obj(editors) then
		editors = J.obj()
		J.set(tree, "editors", editors)
	end
	local mine = J.get(editors, D.EDITOR)
	if not J.is_obj(mine) then
		mine = J.obj()
		J.set(editors, D.EDITOR, mine)
	end
	return mine
end

-- A value of `editors.agent-radar` as Lua (a string, a number or a boolean), or nil.
function D.editor_value(tree: any, key: string): any
	local mine = J.get(J.get(tree, "editors"), D.EDITOR)
	local v = J.get(mine, key)
	if J.is_num(v) then
		return tonumber(v.raw)
	elseif type(v) == "string" or type(v) == "boolean" then
		return v
	end
	return nil
end

-- Sets a key of `editors.agent-radar` (nil removes it).
function D.set_editor(tree: any, key: string, value: any)
	local mine = D.editor(tree)
	if value == nil then
		J.del(mine, key)
	else
		J.set(mine, key, if type(value) == "number" then J.num(value) else value)
	end
end

-- A new domain at the end: `{ "name", "paths": [path] }` (plus `from`). Its
-- name is `name` or the folder's, made free. Returns the name, or nil and why.
function D.add(tree: any, path: string, home: string, name: string?, from: string?): (string?, string?)
	if D.find_base(tree, path, home) ~= nil then
		return nil, "a domain has this folder as its base already"
	end
	local node = J.obj()
	local wanted = name or D.name_for(path, home)
	if name ~= nil and not D.valid_name(name) then
		return nil, "a name is 1 to 32 of a-z 0-9 - _, from a letter or a digit"
	end
	local free = D.free_name(wanted, taken_names(tree))
	J.set(node, "name", free)
	J.set(node, "paths", J.arr({ path }))
	if from ~= nil then
		J.set(node, "from", from)
	end
	table.insert(domain_nodes(tree), node)
	return free, nil
end

-- Removes the domain `name`: its node and where it was, for an undo.
function D.remove(tree: any, name: string): (any, number?)
	local node, i = D.find(tree, name)
	if node == nil or i == nil then
		return nil, nil
	end
	table.remove(domain_nodes(tree), i)
	if D.editor_value(tree, "pattern-kept:" .. name) ~= nil then
		D.set_editor(tree, "pattern-kept:" .. name, nil)
	end
	return node, i
end

-- Puts a removed domain back at `at` (or the end). Nil, or why not: its name
-- or its base is another domain's now.
function D.insert(tree: any, node: any, at: number?): string?
	if D.find(tree, J.get(node, "name")) ~= nil then
		return "another domain has its name now"
	end
	local items = domain_nodes(tree)
	table.insert(items, math.clamp(at or (#items + 1), 1, #items + 1), node)
	return nil
end

-- A person renames a domain: the `from` mark goes (§6). Nil, or why not.
function D.rename(tree: any, old: string, new: string): string?
	local node = D.find(tree, old)
	if node == nil then
		return "no domain " .. old
	end
	if old == new then
		return nil
	end
	if not D.valid_name(new) then
		return "a name is 1 to 32 of a-z 0-9 - _, from a letter or a digit"
	end
	if D.find(tree, new) ~= nil then
		return "another domain is called " .. new
	end
	J.set(node, "name", new)
	J.del(node, "from")
	local retained = D.editor_value(tree, "pattern-kept:" .. old)
	if retained ~= nil then
		D.set_editor(tree, "pattern-kept:" .. old, nil)
		D.set_editor(tree, "pattern-kept:" .. new, retained)
	end
	return nil
end

-- The base (first path) of `name` becomes `path`; its other paths stay.
function D.set_base(tree: any, name: string, path: string, home: string): string?
	local node = D.find(tree, name)
	if node == nil then
		return "no domain " .. name
	end
	local other = D.find_base(tree, path, home)
	if other ~= nil and other ~= node then
		return "domain " .. tostring(J.get(other, "name")) .. " has this folder as its base"
	end
	local paths = J.get(node, "paths")
	if not J.is_arr(paths) then
		J.set(node, "paths", J.arr({ path }))
	elseif #paths.items == 0 then
		table.insert(paths.items, path)
	else
		paths.items[1] = path
	end
	if D.editor_value(tree, "pattern-kept:" .. name) ~= nil then
		D.set_editor(tree, "pattern-kept:" .. name, nil)
	end
	return nil
end

-- Moves the domain `name` by `delta` places in the list.
function D.move(tree: any, name: string, delta: number): boolean
	local _, i = D.find(tree, name)
	local items = domain_nodes(tree)
	if i == nil then
		return false
	end
	local to = i + delta
	if to < 1 or to > #items then
		return false
	end
	items[i], items[to] = items[to], items[i]
	return true
end

-- A pattern's folders into the registry: each folder that is no domain's
-- base becomes a domain marked `"from": "pattern"`; a domain the pattern
-- made earlier whose folder it no longer matches goes, unless it holds other
-- keys or folders (then only its mark goes, and it stays). Record that reason
-- in editors.agent-radar, not in the domain. Returns added, removed and kept.
function D.sync_pattern(tree: any, folders: { string }, home: string): ({ string }, { string }, { string })
	local want: { [string]: boolean } = {}
	for _, f in folders do
		local n = D.norm(f, home)
		if n ~= nil then
			want[n] = true
		end
	end
	local added, removed, kept = {}, {}, {}
	local items = domain_nodes(tree)
	local i = 1
	while i <= #items do
		local node = items[i]
		local base = first_path(node, home)
		local name = J.get(node, "name")
		local note = if D.valid_name(name) then "pattern-kept:" .. name else nil
		if note ~= nil and base ~= nil and want[base] and D.editor_value(tree, note) ~= nil then
			D.set_editor(tree, note, nil)
		end
		if J.get(node, "from") == "pattern" and (base == nil or not want[base]) then
			local own = true
			for _, key in node.keys do
				if key ~= "name" and key ~= "paths" and key ~= "from" then
					own = false
				end
			end
			if own and #strings(J.get(node, "paths")) <= 1 then
				table.remove(items, i)
				table.insert(removed, J.get(node, "name"))
				continue
			end
			J.del(node, "from")
			if note ~= nil then
				D.set_editor(tree, note, true)
			end
			table.insert(kept, J.get(node, "name"))
		end
		i += 1
	end
	for _, f in folders do
		if D.find_base(tree, f, home) == nil then
			local name = D.add(tree, f, home, nil, "pattern")
			if name ~= nil then
				table.insert(added, name)
			end
		end
	end
	return added, removed, kept
end

return D
