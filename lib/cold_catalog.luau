--!strict
-- The host keeps the prices that omp's feeds carry (FEED.md `models`: each
-- omp's own model and every role's, from omp's catalog) in memory. Only
-- models used by fresh feeds and those of omp's Ctrl+P cycle roles cross
-- kv; a feed set without prices (no omp runs, older writers) preserves the
-- last good publication, including through a host reload.
local C = require("./contracts")
local Kv = require("./kv")
local ModelRole = require("./model_role")
local Catalog = { KEY = "cold_catalog_v1", MAX_MODELS = 32, MAX_BYTES = 12 * 1024 }

export type Cost = { input: number, output: number, cacheRead: number, cacheWrite: number }
-- `native`: whether its API can read an OpenAI summary of its own provider
-- (FEED.md `models`); nil when no feed says.
export type Model = { name: string, window: number, cost: Cost, long: any?, native: boolean? }
export type Parsed = { models: { [string]: Model }, aliases: { [string]: string } }
type State = {
	catalog: Parsed?, at: number?,
	feeds: { any }, asleep: { any }?, fixture: any?, selection: string?, good: any?,
}
local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any
local LEVELS = { auto = true, off = true, low = true, medium = true, high = true, xhigh = true, max = true }
local COST_KEYS = { "input", "output", "cacheRead", "cacheWrite" }

local function number(value: any): boolean
	return type(value) == "number" and value == value and value >= 0 and value < math.huge
end
local function selector(value: any): boolean
	return C.model_selector(value) and string.find(value, "/", 1, true) ~= nil
end
local function cost(raw: any, base: Cost?): Cost?
	if type(raw) ~= "table" then return nil end
	local out: any = {}
	for _, key in COST_KEYS do
		local value = raw[key]
		if value == nil and base ~= nil then value = (base :: any)[key] end
		if not number(value) then return nil end
		out[key] = value
	end
	return out
end
local function model(raw: any, window: any, long: any, key: string): Model?
	if not number(window) or window <= 0 or window % 1 ~= 0 then return nil end
	local prices = cost(raw.cost, nil)
	if prices == nil then return nil end
	local tier: any = nil
	if long ~= nil then
		if type(long) ~= "table" or not number(long.inputThreshold) or long.inputThreshold <= 0 then return nil end
		tier = cost(long, prices)
		if tier == nil then return nil end
		tier.inputThreshold = long.inputThreshold
	end
	local name = if type(raw.name) == "string" and #raw.name > 0 and #raw.name <= 256 then raw.name else key
	return { name = name, window = window, cost = prices, long = tier, native = if type(raw.native) == "boolean" then raw.native else nil }
end

-- Parse the command's decoded object. Retain no credentials, descriptions or
-- context text. The provider/id index handles selectors that differ from ids.
function Catalog.parse(raw: any): Parsed?
	if type(raw) ~= "table" or type(raw.models) ~= "table" then return nil end
	local out: Parsed = { models = {}, aliases = {} }
	for _, row in raw.models do
		if type(row) ~= "table" or not selector(row.selector) or (row.kind ~= nil and row.kind ~= "chat") then continue end
		local value = model(row, row.contextWindow, if type(row.cost) == "table" then row.cost.longContext else nil, row.selector)
		if value == nil or out.models[row.selector] ~= nil then continue end
		out.models[row.selector] = value
		if type(row.provider) == "string" and type(row.id) == "string" then
			local key = row.provider .. "/" .. row.id
			if selector(key) and out.aliases[key] == nil then out.aliases[key] = row.selector end
		end
	end
	return if next(out.models) ~= nil then out else nil
end

local function resolve(parsed: Parsed, value: any): string?
	if not selector(value) then return nil end
	if parsed.models[value] ~= nil then return value end
	if parsed.aliases[value] ~= nil then return parsed.aliases[value] end
	local base, level = string.match(value, "^(.+):([^:]+)$")
	if base ~= nil and LEVELS[level] then
		return if parsed.models[base] ~= nil then base else parsed.aliases[base]
	end
	return nil
end
local function feed_model(parsed: Parsed, feed: any): string?
	local current = resolve(parsed, feed.model)
	if current ~= nil then return current end
	for _, key in { "usage", "cache" } do
		local usage = feed[key]
		if type(usage) == "table" and type(usage.provider) == "string" and type(usage.model) == "string" then
			return resolve(parsed, usage.provider .. "/" .. usage.model)
		end
	end
	return nil
end

-- Used models take priority over the role models when either cap fills.
-- The role models are those of omp's Ctrl+P cycle (`order`, the user's
-- `cycleOrder`, ModelRole.cycle), which hold the smol role that Smolscan
-- calls (lib/compact_sheet.luau); none while no feed names a model. A feed whose omp
-- runs roles on its own selectors (ModelRole.session_roles: `--model` moves
-- its `default`) adds its own roles' models too.
-- `asleep`: what the sessions of ended feeds last ran on (C.LastRun): the card
-- of a hibernated agent shows its prices too. They come last.
function Catalog.keys(parsed: Parsed, feeds: { any }, roles: any, order: { string }?, asleep: { any }?): { string }
	local global = if type(roles) == "table" then roles else nil
	local used: { [string]: boolean } = {}
	local targets: { string } = {}
	local function cycle(own: { [string]: string }?)
		if own == nil then return end
		for _, role in (ModelRole.cycle(own, nil, nil, order)) do
			local key = resolve(parsed, own[role])
			if key ~= nil then table.insert(targets, key) end
		end
	end
	for _, feed in feeds do
		if type(feed) ~= "table" then continue end
		local key = feed_model(parsed, feed)
		if key == nil then continue end
		used[key] = true
		if type(feed.role_overrides) == "table" and next(feed.role_overrides) ~= nil then
			cycle(ModelRole.session_roles(global, feed.role_overrides))
		end
	end
	if next(used) ~= nil then cycle(global) end
	local out: { string } = {}
	for key in used do table.insert(out, key) end
	table.sort(out)
	local extra: { string } = {}
	local added: { [string]: boolean } = {}
	for _, target in targets do
		if not used[target] and not added[target] then
			added[target] = true
			table.insert(extra, target)
		end
	end
	table.sort(extra)
	for _, key in extra do table.insert(out, key) end
	local rest: { string } = {}
	for _, last in asleep or {} do
		local key = resolve(parsed, last.model)
		if key ~= nil and not used[key] and not added[key] then
			added[key] = true
			table.insert(rest, key)
		end
	end
	table.sort(rest)
	table.move(rest, 1, #rest, #out + 1, out)
	return out
end

-- Encode the actual publication to enforce the byte limit, including escaped
-- names and keys. Dropping from the end preserves used-model priority.
function Catalog.select(parsed: Parsed, keys: { string }, at: number, encode: (any) -> string): any?
	local value: any = { at = at, models = {} }
	local count = math.min(#keys, Catalog.MAX_MODELS)
	for index = 1, count do value.models[keys[index]] = parsed.models[keys[index]] end
	while true do
		local ok, text = pcall(encode, value)
		if not ok or type(text) ~= "string" then return nil end
		if #text <= Catalog.MAX_BYTES then return value end
		if count == 0 then return nil end
		value.models[keys[count]] = nil
		count -= 1
	end
end

local function seed(api: any): any?
	local ok, raw = pcall(api.kv.get, Catalog.KEY)
	if not ok or type(raw) ~= "table" or not number(raw.at) or type(raw.models) ~= "table" then return nil end
	local models: { [string]: Model } = {}
	local count = 0
	for key, row in raw.models do
		count += 1
		if count > Catalog.MAX_MODELS then return nil end
		if not selector(key) or type(row) ~= "table" then continue end
		local value = model(row, row.window, row.long, key)
		if value == nil then continue end
		models[key] = value
	end
	local value = { at = raw.at, models = models }
	local encoded, text = pcall(api.json.encode, value)
	return if encoded and type(text) == "string" and #text <= Catalog.MAX_BYTES then value else nil
end
local function publish(api: any, host_api: any, primary: any, state: State)
	local parsed, at = state.catalog, state.at
	if parsed == nil or at == nil then return end
	local ok, roles = pcall(host_api.kv.get, "model_roles")
	local ok_cycle, cycle = pcall(host_api.kv.get, "model_cycle")
	if not ok then return end
	local keys = Catalog.keys(parsed, state.feeds, roles, ModelRole.order(if ok_cycle then cycle else nil), state.asleep)
	local signature = table.concat(keys, "\0")
	if signature == state.selection then return end
	local value = Catalog.select(parsed, keys, at, api.json.encode)
	if value == nil or not primary.owns() then return end
	if not Kv.equal(state.good, value) then
		if not pcall(Kv.shared, host_api, Catalog.KEY, value) then return end
		state.good = value
	end
	state.selection = signature
end

-- The rows of the feeds' `models` (selector -> { name, window, cost }) as
-- one catalogue, through the same parser `omp models --json` output took.
-- The first row of a model counts, with `native` from any row that has it (an
-- omp with an older writer leaves it out), and none where rows disagree: two
-- omp profiles can put one id on different APIs.
function Catalog.from_feeds(feeds: { any }): Parsed?
	local rows: { any } = {}
	local native: { [string]: boolean | "both" } = {}
	for _, feed in feeds do
		if type(feed) == "table" and type(feed.models) == "table" then
			for key, row in feed.models do
				if type(key) == "string" and type(row) == "table" then
					local provider, id = string.match(key, "^([^/]+)/(.+)$")
					if type(row.native) == "boolean" then native[key] = if native[key] == nil or native[key] == row.native then row.native else "both" end
					table.insert(rows, { selector = key, provider = provider, id = id, name = row.name, contextWindow = row.window, cost = row.cost })
				end
			end
		end
	end
	for _, row in rows do row.native = native[row.selector] end
	return Catalog.parse({ models = rows })
end

-- The catalogue the host knows: the last parsed one, else the last good
-- publication (a host reload), as a base the feeds' prices update.
local function known(state: State): Parsed
	if state.catalog ~= nil then return state.catalog end
	local out: Parsed = { models = {}, aliases = {} }
	local good = state.good
	if type(good) == "table" and type(good.models) == "table" then
		for key, model in good.models do out.models[key] = model end
	end
	return out
end

-- Each host beat: the fresh feeds' prices over what the host already knew, so
-- the model of an omp with an older writer (no `models`) keeps the price it
-- had; published when the used models or their prices change. Any non-nil
-- fixture value selects fixture mode, even a missing-data sentinel.
function Catalog.tick(api: any, host_api: any, primary: any, now: number, feeds: { any }, fixture_catalog: any?, asleep: { any }?)
	if not primary.owns() then return end
	local state = states[host_api]
	if state == nil then
		state = { feeds = feeds, good = seed(host_api) }
		states[host_api] = state
	end
	state.feeds, state.asleep = feeds, asleep
	local parsed: Parsed? = nil
	if fixture_catalog ~= nil then
		if state.fixture ~= fixture_catalog then
			state.fixture = fixture_catalog
			parsed = Catalog.parse(fixture_catalog)
		end
	else
		local fresh = Catalog.from_feeds(feeds)
		if fresh ~= nil then
			local base = known(state)
			local merged: Parsed = { models = table.clone(base.models), aliases = table.clone(base.aliases) }
			for key, model in fresh.models do merged.models[key] = model end
			for key, selector in fresh.aliases do merged.aliases[key] = selector end
			parsed = merged
		end
	end
	if parsed ~= nil and (state.catalog == nil or not Kv.equal(parsed, state.catalog)) then
		state.catalog, state.at, state.selection = parsed, now, nil
	end
	publish(api, host_api, primary, state)
end

return Catalog
