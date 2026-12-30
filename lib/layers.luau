--!strict
-- In Projects, Git adds the branch, changed paths, commits to push and
-- the last commit. Forge adds open pull requests and issues. Each layer
-- provider adds a chip and supplies facts for the card folders
-- (docs/reference/layer-providers.md). Providers let integrations run
-- outside Simul itself.
-- The host fills the store from tools/layers.sh and the providers. The
-- fixture supplies sample facts instead. Each roster says which chips are
-- on and which folders its cards show. The roster runs in the host process,
-- so both share this module's instance, as they do with lib/past.luau.

local C = require("./contracts")
local Limits = require("./layer_limits")
local Sources = require("./layer_sources")
local Checks = require("./checks")
local trim = require("./trim")
local Probe = require("./probe")

local Layers = {}

-- The built-in layers (lib/layer_sources.luau); no provider may take their
-- names, nor `history` (a built-in until 0.221.0, which saved views may
-- still name). `OWN`: the ones drawn from Simul's own state (the agents by
-- lane and the past sessions), on until their chip turns them off
-- (`ui.layers_off`); the others are chips a roster turns on (`ui.layers`).
local BUILTIN_SET: { [string]: boolean } = {}
local RETIRED: { [string]: boolean } = { history = true }
Layers.OWN = {} :: { [string]: boolean }
for _, src in Sources.BUILTIN do
	if src.default_on then Layers.OWN[src.id] = true else BUILTIN_SET[src.id] = true end
end
-- A past session within this many seconds keeps the Agents layer loud.
Layers.RECENT_S = 30 * 86400
-- Provider request safety and the built-in readers' per-run budgets.
Layers.MAX_DIRS = 1000
Layers.GIT_BUDGET = 64
Layers.FORGE_BUDGET = 64
-- Safety bounds on each provider's facts and display text.
Layers.MAX_BITS = Limits.COUNT
Layers.MAX_BIT = Limits.TEXT
Layers.MAX_LABEL = Limits.TEXT
Layers.MAX_TITLE = Limits.TEXT
-- A provider's `every`: seconds between its runs while its chip is on.
Layers.EVERY_DEFAULT = 180
Layers.EVERY_MIN = 30
Layers.EVERY_MAX = 3600
-- The contract versions a provider may answer. Version 2 adds items,
-- actions, a col's `stack` and `view.mark`; version 3 adds per-col lines.
-- The request's shape did not change, so it still names 1 (`REQUEST`):
-- a provider that refuses another request version keeps working.
Layers.API = 3
Layers.REQUEST = 1
local VERSIONS: { [number]: boolean } = { [1] = true, [2] = true, [3] = true }
local TONES: { [string]: boolean } = { bad = true, warn = true, accent = true, strong = true }
local BIT_LOOKS = { branch = true, dirty = true, push = true, pr = true, issue = true, age = true } :: { [string]: boolean }
-- The context a provider may ask for in its describe answer (`wants`), and
-- that Simul then adds to its request for its folders.
Layers.CONTEXT = { lanes = true, git = true, past = true, checks = true, spheres = true, carded = true } :: { [string]: boolean }
-- A past session's title in the context is cut to this many characters.
Layers.MAX_PAST_TITLE = 120

local function empty(): C.Layers
	return { git = {}, forge = {}, repos = {}, providers = {}, have = { forge = false } }
end

local store: C.Layers = empty()
local revision = 0
-- What each roster shows: its chips, its cards' folders, the agents in
-- each folder by lane, and the options it chose by layer id.
type Want = { on: C.LayersOn, dirs: { string }, repo_dirs: { [string]: boolean }?, spheres: { [string]: string }?, carded: { [string]: boolean }, shown_dirs: { [string]: boolean }?, lanes: { [string]: C.LayerLanes }, opts: { [string]: { [string]: string } } }
local wants: { [number]: Want } = {}
type Query = { on: C.LayersOn, dirs: { string }, provider_dirs: { string }, shown: number, all_dirs: { string }, rank: { [string]: number } }
local query: Query? = nil
local forge_cursor = { shown = 0, hidden = 0 }
-- The forge facts and source that Simul reads itself (tools/layers.sh). The
-- store's `forge` and `have.forge` add what the providers fill
-- (`rebuild_forge`): Simul's own count wins for a folder.
local own_forge: { [string]: C.LayerForge } = {}
local own_have_forge = false
-- Folders the built-in read covered, or cannot read with its delimited input.
local own_forge_dirs: { [string]: boolean } = {}
-- Each provider's forge counts, by provider id, then folder.
local provider_forge: { [string]: { [string]: C.LayerForge } } = {}
-- The git facts of the providers' own git read (the host's context_git,
-- while the git chip is off); never the git chip's facts, so neither read
-- overwrites the other.
local context_git: { [string]: C.LayerGit } = {}
local last_options: { [string]: { [string]: string } } = {}

-- Provider ids cannot take a built-in name or the host's `repos` poll flag.
function Layers.valid_id(name: any): boolean
	return type(name) == "string" and name ~= "repos" and #name <= 32 and string.match(name, "^[a-z0-9][a-z0-9_-]*$") ~= nil and not BUILTIN_SET[name] and not Layers.OWN[name] and not RETIRED[name]
end

-- Whether a roster may save or toggle chip `name`: a built-in, or a provider
-- id (the provider may not have answered yet; its chip stays on).
function Layers.is_name(name: any): boolean
	return type(name) == "string" and (BUILTIN_SET[name] == true or Layers.valid_id(name))
end

function Layers.view(): C.Layers
	return store
end

-- Changes each time the store does, so a roster knows to render again.
function Layers.rev(): number
	return revision
end

local function count(v: any): number?
	if type(v) == "number" and v == v and v >= 0 and v < 1e9 then
		return math.floor(v)
	end
	return nil
end

local function epoch(v: any): number?
	if type(v) == "number" and v == v and v >= 0 and v < 1e11 then
		return math.floor(v)
	end
	return nil
end

local function repo_of(raw: any): C.LayerRepo?
	if type(raw) ~= "table" or type(raw.n) ~= "string" or raw.n == "" or type(raw.c) ~= "string" or string.sub(raw.c, 1, 1) ~= "/" then
		return nil
	end
	local t = epoch(raw.t)
	if t == nil then
		return nil
	end
	local s = raw.s
	local l = raw.l
	return {
		n = raw.n, c = raw.c, t = t,
		session_at = epoch(raw.session_at),
		included_by = if type(raw.included_by) == "string" then raw.included_by else nil,
		f = if raw.f == true then true else nil,
		s = if type(s) == "number" and s >= 0 and s % 1 == 0 then s else nil,
		l = if type(l) == "string" and string.match(l, "^%d%d%d%d%-%d%d%-%d%d$") then l else nil,
	}
end

-- Whether two values hold the same data, nested tables included.
local function same(a: any, b: any): boolean
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for k, x in a do
		if not same(x, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- A provider's text: control characters become spaces, the ends are
-- trimmed, and text past `max` characters is cut with an ellipsis. Nil for
-- a non-string, empty text or bytes that are not UTF-8.
local function text_of(v: any, max: number): string?
	if type(v) ~= "string" then
		return nil
	end
	local s = trim((string.gsub(v, "%c", " ")))
	local n = utf8.len(s)
	if s == "" or n == nil then
		return nil
	end
	if n > max then
		s = string.sub(s, 1, (utf8.offset(s, max) :: number) - 1) .. "…"
	end
	return s
end

-- Bound each collection independently. A trend keeps the newest input
-- window and summarizes it for drawing.
Layers.MAX_COLS = Limits.COUNT
Layers.MAX_TOTALS = Limits.COUNT
Layers.MAX_TREND = 500
local DRAW_TREND = 30
Layers.MAX_OPTIONS = Limits.COUNT
Layers.MAX_OPTION_VALUES = Limits.COUNT
Layers.MAX_OPTION_VALUE = Limits.TEXT
-- Version 2: at most MAX_ITEMS items per folder of at most MAX_ITEM
-- characters (text and second line), MAX_ACTIONS actions at each level, a
-- key of at most MAX_KEY characters, a prompt of at most MAX_PROMPT and a
-- path of at most MAX_PATH; a stack of 2 to MAX_STACK parts.
Layers.MAX_ITEMS = Limits.COUNT
Layers.MAX_ITEM = Limits.TEXT
Layers.MAX_ACTIONS = Limits.COUNT
Layers.MAX_KEY = Limits.TEXT
Layers.MAX_PROMPT = 8000
Layers.MAX_PATH = 1024
Layers.MAX_STACK = 8
local KINDS: { [string]: boolean } = { num = true, money = true, meter = true, trend = true, percent = true, delta = true, tokens = true, age = true }
local SHAPES: { [string]: boolean } = { list = true, table = true, bars = true }
local PLACES: { [string]: boolean } = { line = true, row = true, off = true }
-- The kinds a stacked bar and its parts may have: amounts that add up.
local SUMS: { [string]: boolean } = { num = true, money = true, tokens = true }
-- An action's kinds (lib/layer_act.luau), each with its icon and tooltip
-- when the answer gives none. Tern names: `external-link` is not one, and
-- an unknown name draws an empty button (0.310.2).
local ACTION_ICONS: { [string]: string } = { draft = "sparkle", open = "file", refresh = "refresh", link = "open" }
local ACTION_TITLES: { [string]: string } = { draft = "New agent with this prompt", open = "Open the file", refresh = "Ask the layer again", link = "Open the link" }

-- A link Simul opens through Tern's link route (`cx:open`): a web address
-- with a host, or a custom scheme a Tern plugin claims (`project-tracker:`),
-- at most MAX_PATH characters and without spaces or
-- control characters. Never a file, script or data URL.
local NO_SCHEME: { [string]: boolean } = { file = true, javascript = true, data = true, vbscript = true, blob = true, about = true }
function Layers.link_url(v: any): string?
	if type(v) ~= "string" or #v > Layers.MAX_PATH or string.find(v, "[%c%s]") or utf8.len(v) == nil then
		return nil
	end
	local scheme = string.match(v, "^([%a][%w+.%-]*):")
	if scheme == nil then return nil end
	scheme = string.lower(scheme)
	if scheme == "http" or scheme == "https" then
		-- A plain host, with an optional port: no user part.
		local host = string.match(v, "^[%a]+://([^/?#]+)")
		host = if host ~= nil then (string.gsub(host, ":%d+$", "")) else nil
		return if host ~= nil and string.match(host, "^[%w][%w%.%-]*$") ~= nil then v else nil
	end
	return if NO_SCHEME[scheme] then nil else v
end

local READ_LIST_MAX = 8

local function git_paths_of(raw: any): { { x: string, p: string, cut: boolean? } }?
	if type(raw) ~= "table" then return nil end
	local out: { { x: string, p: string, cut: boolean? } } = {}
	for _, row in ipairs(raw :: { any }) do
		if type(row) ~= "table" then continue end
		local x = row.x
		if type(x) ~= "string" or (x ~= "??" and not string.match(x, "^[.MTADRCU][.MTADRCU]$")) then continue end
		local p = text_of(row.p, Limits.TEXT)
		if p == nil then continue end
		-- `cut`: `p` is for drawing only, not the file's name (kept on a re-read).
		table.insert(out, { x = x, p = p, cut = if p ~= row.p or row.cut == true then true else nil })
		if #out == READ_LIST_MAX then break end
	end
	return if #out > 0 then out else nil
end

local function git_commits_of(raw: any): { { h: string, s: string } }?
	if type(raw) ~= "table" then return nil end
	local out: { { h: string, s: string } } = {}
	for _, row in ipairs(raw :: { any }) do
		if type(row) ~= "table" then continue end
		local h = row.h
		if type(h) ~= "string" or #h > 64 or not string.match(h, "^%x+$") then continue end
		local s = text_of(row.s, Limits.TEXT)
		if s == nil then continue end
		table.insert(out, { h = h, s = s })
		if #out == READ_LIST_MAX then break end
	end
	return if #out > 0 then out else nil
end

local function git_of(raw: any): C.LayerGit?
	if type(raw) ~= "table" or type(raw.b) ~= "string" or raw.b == "" then
		return nil
	end
	local d, a, t = count(raw.d), count(raw.a), epoch(raw.t)
	if d == nil or a == nil or t == nil then
		return nil
	end
	return { b = raw.b, def = raw.def == true, d = d, a = a, t = t,
		s = text_of(raw.s, Limits.TEXT), f = git_paths_of(raw.f), c = git_commits_of(raw.c) }
end

local function forge_list_of(raw: any): { { n: number, t: string, u: string } }?
	if type(raw) ~= "table" then return nil end
	local out: { { n: number, t: string, u: string } } = {}
	for _, row in ipairs(raw :: { any }) do
		if type(row) ~= "table" then continue end
		local n = count(row.n)
		if n == nil or n == 0 or n ~= row.n then continue end
		local u = Layers.link_url(row.u)
		if u == nil or not string.match(u, "^[Hh][Tt][Tt][Pp][Ss]://") then continue end
		local t = text_of(row.t, Limits.TEXT)
		if t == nil then continue end
		table.insert(out, { n = n, t = t, u = u })
		if #out == READ_LIST_MAX then break end
	end
	return if #out > 0 then out else nil
end

-- Only Simul's own read can set the repository and link to its PRs or issues.
local function forge_of(raw: any, own: boolean): C.LayerForge?
	if type(raw) ~= "table" then return nil end
	local pr, is = count(raw.pr), count(raw.is)
	if pr == nil or is == nil then return nil end
	local forge: C.LayerForge = { pr = pr, is = is }
	if own then
		-- host[:port]/owner/repo, three plain parts.
		local port = if type(raw.u) == "string" then string.match(raw.u, "^[%w%._%-]+(:?%d*)/[%w%._%-]+/[%w%._%-]+$") else nil
		if port ~= nil and port ~= ":" then forge.u = raw.u end
		forge.prs = forge_list_of(raw.prs)
		forge.iss = forge_list_of(raw.iss)
	end
	return forge
end

local function icon_of(v: any): string?
	return if type(v) == "string" and #v <= 40 and string.match(v, "^[a-z0-9][a-z0-9:-]*$") then v else nil
end

local function finite(v: any): number?
	return if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then v else nil
end

-- A provider's `cols`: an id (a-z, 0-9, _; Simul's own slot entries start
-- with `-`, lib/layer_views.luau), a label, a kind and a unit each. Since
-- v2, a col may be a `stack` of 2 to MAX_STACK others: amounts (SUMS),
-- each once, none a stack itself. Since v3, its row form can be lines.
local function cols_of(raw: any, version: number): { C.LayerCol }?
	if type(raw) ~= "table" then return nil end
	local out: { C.LayerCol } = {}
	local by: { [string]: C.LayerCol } = {}
	local stacks: { [C.LayerCol]: any } = {}
	for _, c in raw do
		if #out >= Layers.MAX_COLS then break end
		if type(c) ~= "table" or type(c.id) ~= "string" or not string.match(c.id, "^[a-z0-9_]+$") or #c.id > 16 or by[c.id] ~= nil then continue end
		local label = text_of(c.label, Layers.MAX_LABEL)
		if label == nil then continue end
		local kind = if KINDS[c.kind] and c.kind ~= "num" then c.kind else nil
		local has_unit = kind == nil or kind == "tokens"
		local col: C.LayerCol = {
			id = c.id,
			label = label,
			kind = kind,
			unit = if has_unit then text_of(c.unit, Layers.MAX_LABEL) else nil,
			unit_one = if has_unit then text_of(c.unit_one, Layers.MAX_LABEL) else nil,
			lines = if version >= 3 and c.lines == true then true else nil,
			solo = if version >= 2 and c.solo == true then true else nil,
		}
		by[c.id] = col
		table.insert(out, col)
		if version >= 2 and type(c.stack) == "table" and SUMS[kind or "num"] then stacks[col] = c.stack end
	end
	for col, ids in stacks do
		local parts: { string } = {}
		local ok = true
		for _, id in ids do
			local part = if type(id) == "string" then by[id] else nil
			if part == nil or part == col or stacks[part] ~= nil or not SUMS[part.kind or "num"] or table.find(parts, id) or #parts >= Layers.MAX_STACK then
				ok = false
				break
			end
			table.insert(parts, id)
		end
		if ok and #parts >= 2 then col.stack = parts end
	end
	return if #out > 0 then out else nil
end

-- An absolute path: no control characters, UTF-8, at most MAX_PATH bytes.
local function path_of(v: any): string?
	if type(v) ~= "string" or string.sub(v, 1, 1) ~= "/" or #v > Layers.MAX_PATH or string.find(v, "%c") or utf8.len(v) == nil then
		return nil
	end
	return v
end

-- A draft's prompt: tabs and line breaks stay, other control characters
-- become spaces, the ends are trimmed, and past MAX_PROMPT characters it is
-- cut with an ellipsis. Linear: the cut comes first, and the trim scans
-- from each end once (a `^%s*(.-)%s*$` match is quadratic in a long run of
-- spaces).
local function prompt_of(v: any): string?
	local n = if type(v) == "string" then utf8.len(v) else nil
	if n == nil then
		return nil
	end
	local cut = n > Layers.MAX_PROMPT
	local s = if cut then string.sub(v, 1, (utf8.offset(v, Layers.MAX_PROMPT) :: number) - 1) else v
	s = string.gsub(s, "\r\n", "\n")
	s = string.gsub(s, "[\0-\8\11-\31\127]", " ")
	local first = string.find(s, "%S")
	if first == nil then
		return nil
	end
	local last = #s
	while string.find(string.sub(s, last, last), "^%s$") do
		last -= 1
	end
	return string.sub(s, first, last) .. (if cut then "…" else "")
end

-- An action's or an item's key, as it came: a string of 1 to MAX_KEY
-- characters with no control characters (no trim, so two keys that differ
-- only in spaces stay two keys).
local function key_of(v: any): string?
	local n = if type(v) == "string" and not string.find(v, "%c") then utf8.len(v) else nil
	return if n ~= nil and n >= 1 and n <= Layers.MAX_KEY then v else nil
end

-- One action (version 2) of a header (`header`: a draft needs its own
-- `cwd`), a folder's line or an item. Nil when it is out of shape: an
-- unknown kind, an open with no absolute `path`, a link with no usable `url`
-- (Layers.link_url), a `cwd` that is not absolute. A refresh runs the
-- provider for all its folders, so it takes no `cwd`.
local function action_of(raw: any, header: boolean, runnable: boolean, tap: boolean?): C.LayerAction?
	if type(raw) ~= "table" or type(raw.kind) ~= "string" or ACTION_ICONS[raw.kind] == nil then
		return nil
	end
	local kind = raw.kind :: string
	if kind == "refresh" and not runnable then return nil end
	local a: C.LayerAction = {
		kind = kind,
		label = text_of(raw.label, Layers.MAX_LABEL) or "",
		icon = icon_of(raw.icon) or ACTION_ICONS[kind],
		title = if tap then nil else text_of(raw.title, Layers.MAX_TITLE),
		key = key_of(raw.key),
	}
	if kind == "draft" then
		a.cwd = path_of(raw.cwd)
		local deferred = raw.prompt_from ~= nil
		if deferred and (raw.prompt_from ~= "run" or not runnable or a.key == nil) then return nil end
		if (raw.cwd ~= nil and a.cwd == nil) or (header and not deferred and a.cwd == nil) then
			return nil
		end
		if deferred then a.prompt_from = "run" else a.prompt = prompt_of(raw.prompt) end
	elseif kind == "open" then
		a.path = path_of(raw.path)
		if a.path == nil then
			return nil
		end
	elseif kind == "link" then
		a.url = Layers.link_url(raw.url)
		if a.url == nil then
			return nil
		end
	end
	if a.title == nil then
		a.title = if a.label ~= "" then a.label elseif kind == "open" then "Open " .. (a.path :: string) else ACTION_TITLES[kind]
	end
	return a
end

-- At most MAX_ACTIONS actions, in order; one with a key another already
-- has is dropped (a key finds one action).
local function actions_of(raw: any, header: boolean, runnable: boolean): { C.LayerAction }?
	if type(raw) ~= "table" then return nil end
	local out: { C.LayerAction } = {}
	local keys: { [string]: boolean } = {}
	for _, entry in raw do
		if #out >= Layers.MAX_ACTIONS then break end
		local a = action_of(entry, header, runnable)
		if a == nil or (a.key ~= nil and keys[a.key]) then continue end
		if a.key ~= nil then keys[a.key] = true end
		table.insert(out, a)
	end
	return if #out > 0 then out else nil
end

-- A folder's items (version 2): at most MAX_ITEMS, each with its text;
-- `key` defaults to the text, and an item whose key another already has is
-- dropped.
local function items_of(raw: any, runnable: boolean): { C.LayerItem }?
	if type(raw) ~= "table" then return nil end
	local out: { C.LayerItem } = {}
	local keys: { [string]: boolean } = {}
	for _, entry in raw do
		if #out >= Layers.MAX_ITEMS then break end
		local text = if type(entry) == "table" then text_of(entry.text, Layers.MAX_ITEM) else nil
		if text == nil then continue end
		local key = key_of(entry.key) or text
		if keys[key] then continue end
		keys[key] = true
		table.insert(out, {
			key = key,
			text = text,
			sub = text_of(entry.sub, Layers.MAX_ITEM),
			tone = if TONES[entry.tone] then entry.tone else nil,
			tap = action_of(entry.tap, false, runnable, true),
			actions = actions_of(entry.actions, false, runnable),
		})
	end
	return if #out > 0 then out else nil
end

-- A provider's `options` (describe answer): by id (a-z, 0-9, _), each a
-- label (default: the id), its values and a default among them; in id order.
local function options_of(raw: any): { C.LayerOption }?
	if type(raw) ~= "table" then return nil end
	local ids: { string } = {}
	for id, o in raw do
		if type(id) == "string" and #id <= 16 and string.match(id, "^[a-z0-9_]+$") and type(o) == "table" and type(o.values) == "table" then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	local out: { C.LayerOption } = {}
	for _, id in ids do
		if #out == Layers.MAX_OPTIONS then break end
		local o = raw[id]
		local values: { string } = {}
		for _, v in o.values do
			if #values == Layers.MAX_OPTION_VALUES then break end
			local text = text_of(v, Layers.MAX_OPTION_VALUE)
			if text ~= nil and text == v and not table.find(values, text) then table.insert(values, text) end
		end
		if #values < 2 then continue end
		local default = if type(o.default) == "string" and table.find(values, o.default) then o.default else values[1]
		table.insert(out, { id = id, label = text_of(o.label, Layers.MAX_LABEL) or id, values = values, default = default })
	end
	return if #out > 0 then out else nil
end

-- A provider's `view.facts`: its cols that make its facts, each once, at
-- most MAX_BITS; a trend is a chart, never a fact.
local function facts_pick_of(raw: any, cols: { C.LayerCol }?): { string }?
	if type(raw) ~= "table" or cols == nil then return nil end
	local available: { [string]: boolean } = {}
	for _, c in cols do available[c.id] = c.kind ~= "trend" end
	local out: { string } = {}
	for _, id in raw do
		if available[id] then
			table.insert(out, id)
			available[id] = nil
			if #out == Layers.MAX_BITS then break end
		end
	end
	return if #out > 0 then out else nil
end

-- A provider's `totals`: figures over all its folders, above a table or bars.
local function totals_of(raw: any): { C.LayerTotal }?
	if type(raw) ~= "table" then return nil end
	local out: { C.LayerTotal } = {}
	for _, t in raw do
		if #out >= Layers.MAX_TOTALS then break end
		local label = if type(t) == "table" then text_of(t.label, Layers.MAX_LABEL) else nil
		local value = if type(t) == "table" then text_of(t.value, Layers.MAX_LABEL) else nil
		if label == nil or value == nil then continue end
		table.insert(out, { label = label, value = value, sub = text_of(t.sub, Layers.MAX_BIT), tone = if TONES[t.tone] then t.tone else nil })
	end
	return if #out > 0 then out else nil
end

-- A view's `mark` (version 2): a value and its label, a line across each
-- stacked bar, so only an answer with a stacked col keeps it.
local function mark_of(raw: any, cols: { C.LayerCol }?): { value: number, label: string }?
	local stacked = false
	for _, c in cols or {} do
		stacked = stacked or c.stack ~= nil
	end
	local value = if stacked and type(raw) == "table" then finite(raw.value) else nil
	-- Bounded, so the bars' scale (1.04 times the mark) stays finite.
	local label = if value ~= nil and value >= 0 and value < 1e15 then text_of(raw.label, Layers.MAX_BIT) else nil
	return if label ~= nil then { value = value :: number, label = label } else nil
end

-- A provider's `view`: the card and place it suggests; `bar` names one of
-- its cols.
local function view_of(raw: any, cols: { C.LayerCol }?, v2: boolean): C.LayerView?
	if type(raw) ~= "table" then return nil end
	local bar: string? = nil
	for _, c in cols or {} do
		if c.id == raw.bar then bar = c.id end
	end
	local out: C.LayerView = {
		shape = if SHAPES[raw.shape] then raw.shape else nil,
		bar = bar,
		place = if PLACES[raw.place] then raw.place else nil,
		facts = facts_pick_of(raw.facts, cols),
		head = facts_pick_of(raw.head, cols),
		start = facts_pick_of(raw.start, cols),
		mark = if v2 then mark_of(raw.mark, cols) else nil,
	}
	return if next(out :: any) ~= nil then out else nil
end

-- A provider's `wants`: the known context kinds (Layers.CONTEXT), each
-- once, sorted; nil for none. Unknown kinds are dropped, not refused.
local function wants_of(raw: any): { string }?
	if type(raw) ~= "table" then return nil end
	local out: { string } = {}
	for _, kind in raw do
		if type(kind) == "string" and Layers.CONTEXT[kind] and not table.find(out, kind) then
			table.insert(out, kind)
		end
	end
	table.sort(out)
	return if #out > 0 then out else nil
end

-- Average contiguous buckets of the history. Reserve the last point for
-- the latest reading, which is never part of an average.
local function trend_of(raw: any): { number }?
	if type(raw) ~= "table" then return nil end
	local last = #raw
	local first = math.max(1, last - Layers.MAX_TREND + 1)
	for i = first, last do
		if finite(raw[i]) == nil then
			last = i - 1
			break
		end
	end
	local n = last - first + 1
	if n == 0 then return nil end
	local points: { number } = table.create(math.min(n, DRAW_TREND))
	if n <= DRAW_TREND then
		return table.move(raw, first, last, 1, points)
	end
	local start = first
	for i = 1, DRAW_TREND - 1 do
		local stop = first + (i * (n - 1)) // (DRAW_TREND - 1)
		local mean = raw[start]
		for j = start + 1, stop - 1 do
			local k = j - start + 1
			local x = raw[j]
			local delta = x - mean
			-- Opposite finite extremes can have an infinite difference.
			mean = if math.abs(delta) == math.huge then mean * ((k - 1) / k) + x / k else mean + delta / k
		end
		points[i] = mean
		start = stop
	end
	points[DRAW_TREND] = raw[last]
	return points
end

-- A folder's `vals` for the provider's cols: numbers (a meter clamped to
-- 0-1), a trend a list of numbers, oldest first. A stacked col and its
-- parts drop a value below 0 (a bar in parts cannot draw one).
local function vals_of(raw: any, cols: { C.LayerCol }?): { [string]: any }?
	if type(raw) ~= "table" or cols == nil then return nil end
	local stacked: { [string]: boolean } = {}
	for _, c in cols do
		for _, id in c.stack or {} do stacked[id] = true end
		if c.stack ~= nil then stacked[c.id] = true end
	end
	local out: { [string]: any } = {}
	for _, c in cols do
		local v = raw[c.id]
		if c.kind == "trend" then
			out[c.id] = trend_of(v)
		else
			local x = finite(v)
			if x ~= nil and stacked[c.id] and x < 0 then x = nil end
			if x ~= nil then out[c.id] = if c.kind == "meter" then math.clamp(x, 0, 1) else x end
		end
	end
	-- A stacked col's value draws only when its parts can show it: every
	-- part there and the parts adding up to it (within 1%). Else the
	-- folder's value goes. Keep parts until every stack has had a chance
	-- to use them: two totals can share a column.
	local invalid = false
	for _, c in cols do
		if c.stack == nil then continue end
		local total = out[c.id]
		local sum = 0
		for _, id in c.stack do
			sum += out[id] or math.huge
		end
		if total == nil or math.abs(sum - total) > math.max(total * 0.01, 1e-9) then
			out[c.id] = nil
			invalid = true
		else
			for _, id in c.stack do stacked[id] = nil end
		end
	end
	if invalid then
		for _, c in cols do
			if c.stack ~= nil and out[c.id] == nil then
				for _, id in c.stack do
					if stacked[id] then out[id] = nil end
				end
			end
		end
	end
	return if next(out) ~= nil then out else nil
end

local function facts_of(raw: any, cols: { C.LayerCol }?, v2: boolean, runnable: boolean): C.LayerFacts?
	if type(raw) ~= "table" then
		return nil
	end
	local bits: { C.LayerBit } = {}
	for _, bit in if type(raw.bits) == "table" then raw.bits else {} do
		if #bits >= Layers.MAX_BITS then
			break
		end
		local text = if type(bit) == "table" then text_of(bit.text, Layers.MAX_BIT) else nil
		if text ~= nil then
			table.insert(bits, { text = text, tone = if TONES[bit.tone] then bit.tone else nil, kind = if v2 and BIT_LOOKS[bit.kind] then bit.kind else nil, solo = if v2 and bit.solo == true then true else nil })
		end
	end
	local vals = vals_of(raw.vals, cols)
	-- A folder needs facts or values to show.
	if #bits == 0 and vals == nil then
		return nil
	end
	local tones: { [string]: string } = {}
	local lines: { [string]: { C.LayerItem } }? = nil
	local raw_lines = if type(raw.lines) == "table" then raw.lines else nil
	for _, c in cols or {} do
		local t = if type(raw.tones) == "table" then raw.tones[c.id] else nil
		if TONES[t] then tones[c.id] = t end
		if c.lines and raw_lines ~= nil then
			local items = items_of(raw_lines[c.id], runnable)
			if items ~= nil then
				-- An act names the list its line was drawn from.
				for _, item in items do item.list = c.id end
				lines = lines or {}
				lines[c.id] = items
			end
		end
	end
	-- `quiet`: the provider says these facts need no look now (cards by
	-- layer fold them into one line).
	return {
		bits = bits,
		title = text_of(raw.title, Layers.MAX_TITLE),
		quiet = if raw.quiet == true then true else nil,
		weight = if v2 and type(raw.weight) == "number" and raw.weight >= 0 and raw.weight <= 3 and raw.weight % 1 == 0 then raw.weight else nil,
		vals = vals,
		tones = if next(tones) ~= nil then tones else nil,
		items = if v2 then items_of(raw.items, runnable) else nil,
		lines = lines,
		tap = if v2 then action_of(raw.tap, false, runnable, true) else nil,
		actions = if v2 then actions_of(raw.actions, false, runnable) else nil,
	}
end

-- Rebuilds the store's forge facts and source from Simul's own and the
-- providers'; true when either changed.
local function rebuild_forge(): boolean
	local merged: { [string]: C.LayerForge } = table.clone(own_forge)
	local have = own_have_forge
	for _, p in store.providers do
		have = have or p.forge
		for dir, f in provider_forge[p.id] or {} do
			if merged[dir] == nil then
				merged[dir] = f
			end
		end
	end
	local changed = false
	if not same(merged, store.forge) then
		store.forge = merged
		changed = true
	end
	if have ~= store.have.forge then
		store.have = { forge = have }
		changed = true
	end
	return changed
end

-- A batch only replaces its own rows. Ignore late answers for folders no
-- roster holds anymore. A full snapshot has no folder list (fixtures).
local function merge_git(git: { [string]: C.LayerGit }, rows: any, dirs: { string }?): ({ [string]: C.LayerGit }, boolean)
	if dirs == nil then
		local snapshot: { [string]: C.LayerGit } = {}
		for dir, entry in rows do
			if type(dir) == "string" then snapshot[dir] = git_of(entry) end
		end
		if same(git, snapshot) then return git, false end
		return snapshot, true
	end
	Layers.wanted()
	local rank = (query :: Query).rank
	local changed = false
	for _, dir in dirs do
		if rank[dir] ~= nil then
			local g = git_of(rows[dir])
			-- An absent row retires the old facts. A malformed one cannot.
			if rows[dir] ~= nil and g == nil then continue end
			if not same(git[dir], g) then
				git[dir] = g
				changed = true
			end
		end
	end
	return git, changed
end

-- Repos return a snapshot. Git and forge can return a batch (asked.dirs).
-- A malformed part keeps its old facts. A folder that `forge_failed` names
-- (its forge read failed, tools/layers.sh) keeps its old counts and its old
-- standing with the providers' fallback; the other folders of the batch take
-- the new answer. Only a visible change moves the revision, so an unchanged
-- poll renders no roster.
function Layers.merge(raw: any, asked: C.LayersAsk)
	if type(raw) ~= "table" then
		return
	end
	local changed = false
	if asked.git and type(raw.git) == "table" then
		store.git, changed = merge_git(store.git, raw.git, asked.dirs)
	end
	if asked.forge and type(raw.forge) == "table" then
		if asked.dirs ~= nil then
			local failed: { [string]: boolean } = {}
			if type(raw.forge_failed) == "table" then
				for _, dir in raw.forge_failed do
					if type(dir) == "string" then failed[dir] = true end
				end
			end
			-- A roster may have closed or changed while the process ran.
			Layers.wanted()
			local rank = (query :: Query).rank
			for _, dir in asked.dirs do
				if rank[dir] ~= nil then
					local f = forge_of(raw.forge[dir], true)
					if f == nil and (failed[dir] or raw.forge[dir] ~= nil) then continue end
					own_forge_dirs[dir] = true
					own_forge[dir] = f
					if f ~= nil then
						for _, counts in provider_forge do counts[dir] = nil end
					end
				end
			end
		else
			-- A complete snapshot (without a batch) replaces every row.
			own_forge, own_forge_dirs = {}, {}
			provider_forge = {}
			for dir, entry in raw.forge do
				if type(dir) == "string" then own_forge[dir] = forge_of(entry, true) end
			end
		end
		changed = rebuild_forge() or changed
	end
	if asked.repos and type(raw.repos) == "table" then
		local repos: { C.LayerRepo } = {}
		for _, entry in raw.repos do
			local repo = repo_of(entry)
			if repo ~= nil then
				table.insert(repos, repo)
			end
		end
		table.sort(repos, function(a: C.LayerRepo, b: C.LayerRepo): boolean
			if a.t ~= b.t then
				return a.t > b.t
			end
			return a.c < b.c
		end)
		if not same(repos, store.repos) then
			store.repos = repos
			changed = true
		end
		local partial = if raw.repos_partial == true then true else nil
		if store.repos_partial ~= partial then
			store.repos_partial = partial
			changed = true
		end
	end
	if changed then
		revision += 1
	end
end

-- Only ask a fallback about folders the built-in read cannot answer.
-- A new folder waits for its first batch unless its path cannot travel
-- through the built-in reader. The request limit applies to misses only.
function Layers.forge_missing(dirs: { string }): { string }
	local out: { string } = {}
	for _, dir in dirs do
		if own_forge_dirs[dir] and own_forge[dir] == nil then
			table.insert(out, dir)
			if #out == Layers.MAX_DIRS then break end
		end
	end
	return out
end

local function provider_index(id: string): number?
	for i, p in store.providers do
		if p.id == id then
			return i
		end
	end
	return nil
end

-- Whether a `refresh` action asked provider `id` to run now (its source's
-- refresh, lib/layer_sources.luau); asking clears it.
function Layers.kicked(id: string): boolean
	return Sources.kicked(id)
end

function Layers.provider(id: string): C.LayerProvider?
	local i = provider_index(id)
	return if i ~= nil then store.providers[i] else nil
end

-- Host and rosters share this module. Keep the callback of the roster
-- that tapped, never its event context. Ignore repeat taps until the
-- first call finishes. Dropping the program also drops its pending draft.
export type PromptRun = {
	act: { key: string, dir: string, item: string },
	cwd: string?,
	current: () -> boolean,
	deliver: (string, string) -> (),
	failed: (() -> ())?, -- the program gave no message: the tap says so
}
local prompts: { [string]: PromptRun } = {}

function Layers.ask_prompt(id: string, run: PromptRun)
	local p = Layers.provider(id)
	if p ~= nil and not p.pushed and prompts[id] == nil then prompts[id] = run end
end

function Layers.pending_prompt(id: string, enabled: boolean): PromptRun?
	local run = prompts[id]
	if run ~= nil and (not enabled or not run.current()) then
		prompts[id] = nil
		return nil
	end
	return run
end

-- Only the matching call can finish a request. A removed program's late
-- answer must never reach the roster, even if its id has been reused.
function Layers.finish_prompt(id: string, run: PromptRun, raw: any): string?
	if prompts[id] ~= run then return nil end
	prompts[id] = nil
	local why = Layers.deliver_prompt(run, raw)
	if why ~= nil and run.failed ~= nil and run.current() then run.failed() end
	return why
end

function Layers.deliver_prompt(run: PromptRun, raw: any): string?
	if type(raw) ~= "table" or not VERSIONS[raw.simul_layer] or raw.simul_layer < 2 then
		return "expected a version 2 or 3 prompt answer"
	end
	local prompt = prompt_of(raw.prompt)
	if prompt == nil then return "no prompt" end
	local cwd = if raw.cwd ~= nil then path_of(raw.cwd) else run.cwd
	if cwd == nil then return "no absolute draft folder" end
	-- The tap's action, its chip and its card may have gone during the run.
	if not run.current() then return nil end
	run.deliver(cwd, prompt)
	return nil
end

-- Takes provider `id`'s answer (decoded JSON). Its label, icon, title,
-- `every` and whether it fills forge always replace the old ones. With
-- `full` (a run for folders, not the describe call) its `dirs` facts replace
-- the old ones, and, when `forge_dirs` was asked, its forge counts for those
-- folders. `facts`: the run asked for project facts (folders in `dirs`);
-- then an answer without `dirs` leaves none, so no stale action stays
-- callable. A forge-only run without `dirs` keeps them. `pushed`: the
-- answer came from a file in the pushed layers folder, not from a run
-- (Simul runs nothing for it): it takes no context, options or forge, and
-- its source cannot refresh. Returns nil, or why the answer was refused
-- (the old facts stay).
function Layers.provider_take(id: string, raw: any, full: boolean, forge_dirs: { string }?, facts: boolean?, pushed: boolean?): string?
	if not Layers.valid_id(id) then
		return "not a provider id"
	end
	if type(raw) ~= "table" or not VERSIONS[raw.simul_layer] then
		return "expected simul_layer = 1, 2 or 3"
	end
	if full and raw.dirs ~= nil and type(raw.dirs) ~= "table" then
		return "expected a folder map in dirs"
	end
	local version = raw.simul_layer :: number
	local v2 = version >= 2
	local label = text_of(raw.label, Layers.MAX_LABEL)
	if label == nil then
		return "no label"
	end
	local icon = icon_of(raw.icon) or "plug"
	local every = count(raw.every) or Layers.EVERY_DEFAULT
	local i = provider_index(id)
	local old = if i ~= nil then store.providers[i] else nil
	-- A program and a pushed file with one id are two layers: one never
	-- inherits the other's facts, values or actions (its place stays).
	if old ~= nil and (old.pushed == true) ~= (pushed == true) then
		prompts[id], last_options[id] = nil, nil
		Sources.kicked(id)
		old = nil
	end
	-- Keep values (cols, totals, view) and header actions with the folder
	-- facts. A describe call or a forge-only run can leave these facts intact.
	local replace_dirs = full and (type(raw.dirs) == "table" or facts == true)
	local keep = not replace_dirs and old ~= nil
	local cols = if keep then (old :: C.LayerProvider).cols else cols_of(raw.cols, version)
	local p: C.LayerProvider = {
		id = id,
		label = label,
		icon = icon,
		title = text_of(raw.title, Layers.MAX_TITLE) or label,
		every = math.clamp(every, Layers.EVERY_MIN, Layers.EVERY_MAX),
		forge = not pushed and type(raw.forge) == "table",
		dirs = if old ~= nil then old.dirs else {},
		cols = cols,
		totals = if keep then (old :: C.LayerProvider).totals else totals_of(raw.totals),
		view = if keep then (old :: C.LayerProvider).view else view_of(raw.view, cols, v2),
		-- The context is the describe answer's to set; a run keeps it.
		wants = if pushed then nil elseif full and old ~= nil then old.wants else wants_of(raw.wants),
		-- The options too.
		options = if pushed then nil elseif full and old ~= nil then old.options else options_of(raw.options),
		actions = if keep then (old :: C.LayerProvider).actions elseif v2 then actions_of(raw.actions, true, not pushed) else nil,
		pushed = if pushed then true else nil,
	}
	if replace_dirs then
		local dirs: { [string]: C.LayerFacts } = {}
		for dir, entry in if type(raw.dirs) == "table" then raw.dirs else {} do
			local facts = if type(dir) == "string" and string.sub(dir, 1, 1) == "/" then facts_of(entry, cols, v2, not pushed) else nil
			if facts ~= nil then
				dirs[dir] = facts
			end
		end
		p.dirs = dirs
	end
	local forge_changed = false
	if not p.forge then
		-- A provider that stops answering `forge` takes its counts with it.
		forge_changed = provider_forge[id] ~= nil and next(provider_forge[id]) ~= nil
		provider_forge[id] = nil
	elseif full and forge_dirs ~= nil and type(raw.forge) == "table" then
		Layers.wanted()
		local counts: { [string]: C.LayerForge } = {}
		for _, dir in forge_dirs do
			local f = if own_forge_dirs[dir] and not own_forge[dir] then forge_of(raw.forge[dir], false) else nil
			if f ~= nil then
				counts[dir] = f
			end
		end
		forge_changed = not same(counts, provider_forge[id] or {})
		provider_forge[id] = counts
	end
	local changed = not same(p, old)
	if i ~= nil then
		store.providers[i] = p
	else
		table.insert(store.providers, p)
		table.sort(store.providers, function(a: C.LayerProvider, b: C.LayerProvider): boolean
			return a.id < b.id
		end)
	end
	-- The revision moves when the provider's chip or facts changed, or when
	-- the merged forge counts did (a count Simul's own read shadows does not).
	local merged_changed = (changed or forge_changed) and rebuild_forge()
	if changed or merged_changed then
		revision += 1
	end
	return nil
end

-- Forgets provider `id` (its file went, or it stopped answering).
function Layers.provider_drop(id: string)
	prompts[id] = nil
	Sources.kicked(id) -- A pending refresh belongs to the old program.
	local i = provider_index(id)
	if i == nil then
		return
	end
	table.remove(store.providers, i)
	provider_forge[id] = nil
	last_options[id] = nil
	rebuild_forge()
	revision += 1
end

-- Replaces the whole store (the fixture's canned facts, tests).
function Layers.set(data: C.Layers)
	store = data
	own_forge, own_have_forge, own_forge_dirs = table.clone(data.forge), data.have.forge, {}
	provider_forge = {}
	table.clear(last_options)
	revision += 1
end

-- Takes `layers.sh have`'s answer: whether this machine can read a forge.
function Layers.set_have(raw: any)
	if type(raw) ~= "table" or type(raw.forge) ~= "boolean" then
		return
	end
	own_have_forge = raw.forge
	if rebuild_forge() then
		revision += 1
	end
end

-- What roster `owner` shows: its chips, its cards' folders, the agents in
-- each folder by lane and the options it chose by layer id; nil forgets it.
-- `repo_dirs` marks folders present only because a sphere selected a repository.
-- `shown_dirs` marks every card in the sphere focus (nil means all folders).
-- `carded` is the provider flag, which excludes repo-only cards.
function Layers.want(owner: number, on: C.LayersOn?, dirs: { string }?, lanes: { [string]: C.LayerLanes }?, opts: { [string]: { [string]: string } }?, repo_dirs: { [string]: boolean }?, spheres: { [string]: string }?, carded: { [string]: boolean }?, shown_dirs: { [string]: boolean }?)
	query = nil
	if on == nil then
		wants[owner] = nil
		return
	end
	local folders = dirs or {}
	local cards = carded or {}
	if carded == nil then
		for _, dir in folders do
			if (shown_dirs == nil or shown_dirs[dir]) and (repo_dirs == nil or not repo_dirs[dir]) then cards[dir] = true end
		end
	end
	wants[owner] = { on = on, dirs = folders, lanes = lanes or {}, opts = opts or {}, repo_dirs = repo_dirs, spheres = spheres, carded = cards, shown_dirs = shown_dirs }
end

-- The options provider `id`'s next run carries: for each option it offers,
-- the value a roster chose (the lowest roster pane first, as one run serves
-- every roster), else its default; nil when it offers none. The key changes
-- when they do.
function Layers.options(id: string): ({ [string]: string }?, string)
	local p = Layers.provider(id)
	if p == nil or p.options == nil then
		return nil, ""
	end
	local owners: { number } = {}
	for owner in wants do table.insert(owners, owner) end
	table.sort(owners)
	local out: { [string]: string } = {}
	local key: { string } = {}
	for _, o in p.options do
		local value = o.default
		for _, owner in owners do
			local chosen = wants[owner].opts[id]
			local v = if chosen ~= nil then chosen[o.id] else nil
			if v ~= nil and table.find(o.values, v) then
				value = v
				break
			end
		end
		out[o.id] = value
		-- Each value's length first, so no two sets of values share a key.
		table.insert(key, o.id .. "=" .. tostring(#value) .. ":" .. value)
	end
	return out, table.concat(key, "&")
end

-- What every sheet highlights: options sent in a full run, never a
-- pending choice that another click can supersede before dispatch.
function Layers.run_started(id: string, options: { [string]: string }?)
	if same(options, last_options[id]) then return end
	last_options[id] = options
	revision += 1
end

function Layers.last_options(id: string): { [string]: string }?
	return last_options[id]
end

-- Whether a provider whose chip is on asks for the git state: the host then
-- reads git as when the git chip is on.
function Layers.wants_git(on: C.LayersOn): boolean
	for _, p in store.providers do
		if on[p.id] and p.wants ~= nil and table.find(p.wants, "git") ~= nil then
			return true
		end
	end
	return false
end

-- The context provider `id` asked for, for `dirs`, and a key that changes
-- when it does; nil and "" when it asked for none. `past(now)`: the past
-- sessions by folder (Past.view), read only when asked. Lanes take the most
-- any roster counts (two rosters can show the same agents); git and past
-- list only the folders that have some.
function Layers.context(id: string, dirs: { string }, past: (now: number) -> { [string]: { C.PastSession } }, probes: { [string]: any }?, budget: number?): ({ [string]: any }?, string)
	local p = Layers.provider(id)
	if p == nil or p.wants == nil or #dirs == 0 then
		return nil, ""
	end
	local out: { [string]: any } = {}
	local key: { string } = {}
	for _, dir in dirs do table.insert(key, tostring(#dir) .. ":" .. dir) end
	local past_now: { [string]: { C.PastSession } } = if table.find(p.wants, "past") ~= nil then past(os.time()) else {}
	-- The git chip's facts while it is on, else the providers' own read.
	local git_facts = context_git
	for _, want in wants do
		if want.on.git then git_facts = store.git; break end
	end
	for _, kind in p.wants do
		table.insert(key, kind)
		local part: { [string]: any } = {}
		for _, dir in dirs do
			if kind == "lanes" then
				local n = { needs = 0, working = 0, idle = 0 }
				for _, want in wants do
					local l = want.lanes[dir]
					if l ~= nil then
						n.needs, n.working, n.idle = math.max(n.needs, l.needs), math.max(n.working, l.working), math.max(n.idle, l.idle)
					end
				end
				part[dir] = n
				table.insert(key, string.format("l%s|%d|%d|%d", dir, n.needs, n.working, n.idle))
			elseif kind == "git" then
				local g = git_facts[dir]
				if g ~= nil then
					part[dir] = { branch = g.b, default = g.def, changed = g.d, ahead = g.a, last_commit = g.t }
					table.insert(key, string.format("g%s|%s|%s|%d|%d|%d", dir, g.b, tostring(g.def), g.d, g.a, g.t))
				end
			elseif kind == "past" then
				local sessions = past_now[dir]
				local last = if sessions ~= nil then sessions[1] else nil
				if last ~= nil then
					part[dir] = { sessions = #sessions, last_at = last.at, last_title = text_of(last.title, Layers.MAX_PAST_TITLE) }
					table.insert(key, string.format("p%s|%d|%d|%s", dir, #(sessions :: any), last.at, last.title))
				end
			elseif kind == "carded" then
				part[dir] = false
				for _, want in wants do
					if want.carded[dir] then part[dir] = true; break end
				end
				table.insert(key, if part[dir] then "1" else "0")
			elseif kind == "spheres" then
				local first = math.huge
				for owner, want in wants do
					local name = if want.spheres ~= nil then want.spheres[dir] else nil
					if name ~= nil and owner < first then first, part[dir] = owner, name end
				end
				local name = part[dir] or ""
				table.insert(key, tostring(#name) .. ":" .. name)
			elseif kind == "checks" then
				local probe = if probes ~= nil then probes[Probe.canon(dir)] else nil
				if type(probe) == "table" and probe.ok == true and not probe.busy and type(probe.at) == "number" and type(probe.total) == "number" then
					local at, total = probe.at, probe.total
					local split = Probe.split(probe, dir) :: Probe.Split
					local failing = 0
					for _, check in Checks.of(probe, dir, budget) do
						if not check.ok then failing += 1 end
					end
					part[dir] = { at = at, total = total, shared = split.shared, above = split.above, own = split.own, failing = failing }
					table.insert(key, table.concat({ at, total, split.shared, split.above, split.own, failing }, ":"))
				else
					table.insert(key, "-")
				end
			end
		end
		out[kind] = part
	end
	return out, table.concat(key, "\n")
end

-- Order the union once per change of wants. Both priorities combine across
-- rosters independently: a displayed repo can also be an existing project.
-- Built-in folders and their shown prefix exclude delimited paths. Provider
-- facts have a request limit; Forge must find misses before applying it.
function Layers.wanted(): (C.LayersOn, { string }, { string }, number, { string })
	if query ~= nil then return query.on, query.dirs, query.provider_dirs, query.shown, query.all_dirs end
	local on: C.LayersOn = {}
	local by_folder = false
	for _, want in wants do
		for name, enabled in want.on do
			if enabled then
				on[name] = true
				by_folder = by_folder or name ~= "repos"
			end
		end
	end
	-- Membership outlives a poll. Turning off a chip must not clear counts
	-- from folders that an open roster still holds.
	local all: { string } = {}
	local rank: { [string]: number } = {}
	for _, want in wants do
		for _, dir in want.dirs do
			local before = rank[dir]
			if before == nil then
				-- JSON can carry tabs and line breaks; no path can contain NUL.
				if string.sub(dir, 1, 1) ~= "/" or string.find(dir, "\0", 1, true) or utf8.len(dir) == nil then continue end
				if by_folder then table.insert(all, dir) end
			end
			local visible = want.shown_dirs == nil or want.shown_dirs[dir]
			local existing = want.repo_dirs == nil or not want.repo_dirs[dir]
			rank[dir] = bit32.bor(before or 0, if visible then 2 else 0, if existing then 1 else 0)
		end
	end
	table.sort(all, function(a: string, b: string): boolean
		if rank[a] ~= rank[b] then return rank[a] > rank[b] end
		return a < b
	end)
	local dirs, shown = all, 0
	for i, dir in all do
		if string.find(dir, "[\t\n]") then
			-- The built-in reads line/tab records. A provider can answer instead.
			own_forge_dirs[dir] = true
			if dirs == all then dirs = table.move(all, 1, i - 1, 1, {}) end
		else
			if dirs ~= all then table.insert(dirs, dir) end
			if rank[dir] >= 2 then shown += 1 end
		end
	end
	local provider_dirs = if #all <= Layers.MAX_DIRS then all else table.move(all, 1, Layers.MAX_DIRS, 1, {})
	query = { on = on, dirs = dirs, provider_dirs = provider_dirs, shown = shown, all_dirs = all, rank = rank }
	-- Drop departed folders from both sources. A returning folder must
	-- get a fresh built-in read before it becomes eligible for fallback.
	local removed = false
	for dir in own_forge_dirs do
		if rank[dir] == nil then
			own_forge_dirs[dir], own_forge[dir] = nil, nil
			for _, counts in provider_forge do counts[dir] = nil end
			removed = true
		end
	end
	local changed = removed and rebuild_forge()
	for dir in store.git do
		if rank[dir] == nil then
			store.git[dir] = nil
			changed = true
		end
	end
	for dir in context_git do
		if rank[dir] == nil then context_git[dir] = nil end
	end
	if changed then revision += 1 end
	return on, dirs, provider_dirs, shown, all
end

-- Rotate independently through the shown and other folders. Read all shown
-- folders if they fit. If they fill the budget, give hidden folders a
-- quarter of later batches so neither group can starve.
local function folder_batch(dirs: { string }, shown: number, budget: number, cursor: { shown: number, hidden: number }): { string }
	if #dirs <= budget then
		cursor.shown, cursor.hidden = 0, 0
		return dirs
	end
	local hidden = #dirs - shown
	local n = math.min(shown, budget)
	if shown >= budget and cursor.shown > 0 then n -= math.min(hidden, budget // 4) end
	local batch: { string } = table.create(budget)
	for i = 0, n - 1 do table.insert(batch, dirs[1 + (cursor.shown + i) % shown]) end
	for i = 0, budget - n - 1 do table.insert(batch, dirs[shown + 1 + (cursor.hidden + i) % hidden]) end
	cursor.shown += n
	cursor.hidden += budget - n
	return batch
end

function Layers.forge_batch(dirs: { string }, shown: number): { string }
	return folder_batch(dirs, shown, Layers.FORGE_BUDGET, forge_cursor)
end

-- Each Git reader owns its cursor and its timeout recovery. At most one
-- normal batch is being split; its halves never start parallel children.
local GIT_RETRY_S = 300
type GitReader = {
	shown: number, hidden: number,
	halves: { { string } }, retry_at: { [string]: number }, last_was_retry: boolean,
}

function Layers.git_reader(): GitReader
	return { shown = 0, hidden = 0, halves = {}, retry_at = {}, last_was_retry = false }
end

function Layers.git_timeout(reader: GitReader, batch: { string }, now: number)
	if #batch == 1 then
		reader.retry_at[batch[1]] = now + GIT_RETRY_S
	else
		local mid = #batch // 2
		table.insert(reader.halves, table.move(batch, mid + 1, #batch, 1, {}))
		table.insert(reader.halves, table.move(batch, 1, mid, 1, {}))
	end
end

function Layers.git_batch(reader: GitReader, dirs: { string }, shown: number, now: number): { string }
	if #reader.halves == 0 and next(reader.retry_at) == nil then
		reader.last_was_retry = false
		return folder_batch(dirs, shown, Layers.GIT_BUDGET, reader)
	end
	local rank = (query :: Query).rank -- dirs and shown come from wanted()
	while #reader.halves > 0 do
		local half = table.remove(reader.halves) :: { string }
		local kept = 0
		for _, dir in half do
			if rank[dir] ~= nil then kept += 1; half[kept] = dir end
		end
		for i = kept + 1, #half do half[i] = nil end
		if kept > 0 then return half end
	end
	if next(reader.retry_at) == nil then return folder_batch(dirs, shown, Layers.GIT_BUDGET, reader) end
	for dir in reader.retry_at do
		if rank[dir] == nil then reader.retry_at[dir] = nil end
	end
	-- Never put a known slow folder back into a normal batch until it
	-- answers on its own. Alternate overdue retries with normal batches.
	local fast, visible = {}, 0
	local retry, oldest = nil :: string?, math.huge
	for i, dir in dirs do
		local at = reader.retry_at[dir]
		if at == nil then
			table.insert(fast, dir)
			if i <= shown then visible += 1 end
		elseif at <= now and at < oldest then
			retry, oldest = dir, at
		end
	end
	if retry ~= nil and (not reader.last_was_retry or #fast == 0) then
		reader.last_was_retry = true
		reader.retry_at[retry] = now + GIT_RETRY_S -- even a failed spawn must wait
		return { retry }
	end
	reader.last_was_retry = false
	return folder_batch(fast, visible, Layers.GIT_BUDGET, reader)
end

-- Forgets the store, the revision and the wants (tests).
function Layers.reset()
	store = empty()
	revision = 0
	wants = {}
	query = nil
	forge_cursor.shown, forge_cursor.hidden = 0, 0
	table.clear(prompts)
	own_forge, own_have_forge, own_forge_dirs = {}, false, {}
	provider_forge = {}
	context_git = {}
	table.clear(last_options)
end

-- A provider's git read updates its own context, never the chip's store.
function Layers.set_context_git(raw: any, dirs: { string }?)
	if type(raw) ~= "table" or type(raw.git) ~= "table" then
		return
	end
	context_git = merge_git(context_git, raw.git, dirs)
end

return Layers
