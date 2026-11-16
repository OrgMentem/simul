--!strict
-- The host keeps omp's full price catalogue in memory. Only models used by
-- fresh feeds and their next cheaper role cross kv; a failed refresh preserves
-- the last good publication, including through a host reload.
local C = require("./contracts")
local Kv = require("./kv")
local Catalog = { KEY = "cold_catalog_v1", REFRESH_S = 6 * 3600, TIMEOUT_MS = 15000, MAX_MODELS = 32, MAX_BYTES = 12 * 1024 }

export type Cost = { input: number, output: number, cacheRead: number, cacheWrite: number }
export type Model = { name: string, window: number, cost: Cost, long: any? }
export type Parsed = { models: { [string]: Model }, aliases: { [string]: string } }
type State = {
	catalog: Parsed?, at: number?, next_at: number?, busy: boolean,
	feeds: { any }, fixture: any?, selection: string?, good: any?,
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
	return { name = name, window = window, cost = prices, long = tier }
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

-- Used models take priority over the role additions when either cap fills.
-- A role addition does not recursively add another cheaper role.
function Catalog.keys(parsed: Parsed, feeds: { any }, roles: any): { string }
	local used: { [string]: boolean } = {}
	for _, feed in feeds do
		if type(feed) ~= "table" then continue end
		local key = feed_model(parsed, feed)
		if key ~= nil then used[key] = true end
	end
	local slow = if type(roles) == "table" then resolve(parsed, roles.slow) else nil
	local default = if type(roles) == "table" then resolve(parsed, roles.default) else nil
	local smol = if type(roles) == "table" then resolve(parsed, roles.smol) else nil
	local out: { string } = {}
	local cheaper: { string } = {}
	local added: { [string]: boolean } = {}
	for key in used do
		table.insert(out, key)
		local target = if key == slow and default ~= key then default elseif key == default and smol ~= key then smol else nil
		if target ~= nil and not used[target] and not added[target] then
			added[target] = true
			table.insert(cheaper, target)
		end
	end
	table.sort(out)
	table.sort(cheaper)
	for _, key in cheaper do table.insert(out, key) end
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
		if not selector(key) or type(row) ~= "table" then return nil end
		local value = model(row, row.window, row.long, key)
		if value == nil then return nil end
		models[key] = value
		count += 1
		if count > Catalog.MAX_MODELS then return nil end
	end
	local value = { at = raw.at, models = models }
	local encoded, text = pcall(api.json.encode, value)
	return if encoded and type(text) == "string" and #text <= Catalog.MAX_BYTES then value else nil
end
local function publish(api: any, host_api: any, primary: any, state: State)
	local parsed, at = state.catalog, state.at
	if parsed == nil or at == nil then return end
	local ok, roles = pcall(host_api.kv.get, "model_roles")
	if not ok then return end
	local keys = Catalog.keys(parsed, state.feeds, roles)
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

-- The refresh slot advances before a launch, not after success. A failed or
-- timed-out command therefore never retries on every two-second host beat.
-- Any non-nil fixture value selects fixture mode, even a missing-data sentinel.
function Catalog.tick(api: any, host_api: any, primary: any, bin: string?, now: number, feeds: { any }, fixture_catalog: any?)
	if not primary.owns() then return end
	local state = states[host_api]
	if state == nil then
		state = { busy = false, feeds = feeds, good = seed(host_api) }
		states[host_api] = state
	end
	state.feeds = feeds
	local fixture_changed = fixture_catalog ~= nil and state.fixture ~= fixture_catalog
	if not state.busy and (fixture_catalog ~= nil or (type(bin) == "string" and bin ~= ""))
		and (state.next_at == nil or now >= state.next_at or fixture_changed) then
		if not primary.owns() then return end
		state.next_at = now + Catalog.REFRESH_S
		if fixture_catalog ~= nil then
			state.fixture = fixture_catalog
			local parsed = Catalog.parse(fixture_catalog)
			if parsed ~= nil then state.catalog, state.at, state.selection = parsed, now, nil end
		elseif type(bin) == "string" and bin ~= "" then
			state.busy = true
			local started = pcall(api.process.run, { bin, "models", "--json" }, { timeout_ms = Catalog.TIMEOUT_MS }, function(result: any)
				state.busy = false
				if not primary.owns() or type(result) ~= "table" or result.status ~= 0 or result.timed_out then return end
				local decoded, raw = pcall(api.json.decode, result.stdout)
				local parsed = if decoded then Catalog.parse(raw) else nil
				if parsed == nil then return end
				state.catalog, state.at, state.selection = parsed, now, nil
				publish(api, host_api, primary, state)
			end)
			if not started then state.busy = false end
		end
	end
	publish(api, host_api, primary, state)
end

return Catalog
