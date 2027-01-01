--!nonstrict
-- Run with: luau tests/cold_catalog.test.luau
local Catalog = require("../lib/cold_catalog")
local Kv = require("../lib/kv")
local Primary = require("../lib/primary")
local T = require("./helpers/check")
local check = T.check
local NOW = os.time()

-- A deterministic JSON encoder for the publication's object-only shape.
local function quote(text: string): string
	return '"' .. string.gsub(text, '[%c\\"]', function(ch)
		if ch == '"' or ch == "\\" then return "\\" .. ch end
		return string.format("\\u%04x", string.byte(ch))
	end) .. '"'
end
local function encode(value: any): string
	if type(value) == "string" then return quote(value) end
	if type(value) == "number" or type(value) == "boolean" then return tostring(value) end
	assert(type(value) == "table", "unsupported JSON value")
	local keys = {}
	for key in value do table.insert(keys, key) end
	table.sort(keys)
	local parts = {}
	for _, key in keys do table.insert(parts, quote(key) .. ":" .. encode(value[key])) end
	return "{" .. table.concat(parts, ",") .. "}"
end
local function count(value: any): number
	local n = 0
	for _ in value do n += 1 end
	return n
end
local function row(id: string, input: number?): any
	return {
		selector = "p/" .. id, provider = "p", id = id, name = "Model " .. id,
		contextWindow = 1000000,
		cost = { input = input or 4, output = 20, cacheRead = 0.2, cacheWrite = 5 },
		credentials = "must not cross kv", description = "must not cross kv",
	}
end
local function raw(): any
	return { models = { row("slow"), row("default", 2), row("smol", 1), row("other", 0) } }
end
local ROLES = { slow = "p/slow:max", default = "p/default:high", smol = "p/smol:auto" }
local function feed(id: string): any return { usage = { provider = "p", model = id } } end
local parsed = assert(Catalog.parse(raw()))

check("parse retains the full catalogue locally", count(parsed.models) == 4)
check("parse copies only name, window and prices", count(parsed.models["p/slow"]) == 3
	and parsed.models["p/slow"].name == "Model slow" and parsed.models["p/slow"].window == 1000000
	and count(parsed.models["p/slow"].cost) == 4)
check("known zero prices remain zero", parsed.models["p/other"].cost.input == 0)
for _, invalid in { false, {}, { models = {} }, { models = { {} } }, { other = 1 } } do
	check("malformed or empty output is not a replacement", Catalog.parse(invalid) == nil)
end
for _, invalid in { -1, math.huge, 0 / 0, "4" } do
	local bad = row("invalid")
	bad.cost.input = invalid
	check("invalid prices never become zero", Catalog.parse({ models = { bad } }) == nil)
end
local invalid_window = row("invalid")
invalid_window.contextWindow = 0
local invalid_selector = row("bad model")
local image = row("image")
image.kind = "image"
local mixed = assert(Catalog.parse({ models = { row("good"), invalid_window, invalid_selector, image } }))
check("bad entries do not discard usable chat models", count(mixed.models) == 1 and mixed.models["p/good"] ~= nil)
local long = row("long")
long.cost.longContext = { inputThreshold = 200000, input = 8, output = 30, private = "drop" }
local long_parsed = assert(Catalog.parse({ models = { long } }))
check("long-context prices inherit omitted base rates", long_parsed.models["p/long"].long.input == 8
	and long_parsed.models["p/long"].long.cacheRead == 0.2 and long_parsed.models["p/long"].long.cacheWrite == 5
	and long_parsed.models["p/long"].long.inputThreshold == 200000 and count(long_parsed.models["p/long"].long) == 5)
long.cost.longContext.inputThreshold = -1
check("invalid long-context prices reject the entry", Catalog.parse({ models = { long } }) == nil)
local alias = row("actual-id")
alias.selector = "p/catalog-name"
do
	local prices = { input = 1, output = 5, cacheRead = 0.05, cacheWrite = 0 }
	local fed = assert(Catalog.from_feeds({ { models = { ["openai/chat"] = { name = "Chat", window = 500000, cost = prices, native = false },
		["openai/gpt"] = { name = "GPT", window = 500000, cost = prices, native = true }, ["openai/old"] = { name = "Old", window = 500000, cost = prices } } } }))
	local shown = assert(Catalog.select(fed, { "openai/chat", "openai/gpt", "openai/old" }, 1, function() return "{}" end)).models
	local older = { models = { ["openai/chat"] = { name = "Chat", window = 500000, cost = prices } } }
	local newer = { models = { ["openai/chat"] = { name = "Chat", window = 500000, cost = prices, native = false } } }
	check("an older writer's row does not hide it, in either order", (Catalog.from_feeds({ older, newer }) :: any).models["openai/chat"].native == false
		and (Catalog.from_feeds({ newer, older }) :: any).models["openai/chat"].native == false)
	local other = { models = { ["openai/chat"] = { name = "Chat", window = 500000, cost = prices, native = true } } }
	check("rows that disagree give no answer", (Catalog.from_feeds({ newer, other, newer }) :: any).models["openai/chat"].native == nil
		and (Catalog.from_feeds({ other, newer, older }) :: any).models["openai/chat"].native == nil)
	check("a feed's model keeps whether its API reads an OpenAI summary", shown["openai/chat"].native == false and shown["openai/gpt"].native == true and shown["openai/old"].native == nil)
end
local alias_parsed = assert(Catalog.parse({ models = { alias } }))
check("feed provider/id resolves to the canonical selector", Catalog.keys(alias_parsed, { feed("actual-id") }, {})[1] == "p/catalog-name")
check("current model wins over the last request", Catalog.keys(parsed, { { model = "p/default", usage = { provider = "p", model = "slow" } } }, ROLES)[1] == "p/default")

check("a used model adds every cycle role's model, used ones first", table.concat(Catalog.keys(parsed, { feed("slow") }, ROLES), ",") == "p/slow,p/default,p/smol")
check("the user's own cycle order adds only its roles", table.concat(Catalog.keys(parsed, { feed("slow") }, ROLES, { "slow", "default" }), ",") == "p/slow,p/default")
check("a model no role names adds the cycle's models too", table.concat(Catalog.keys(parsed, { feed("other") }, ROLES), ",") == "p/other,p/default,p/slow,p/smol")
check("used models precede role models and duplicates disappear", table.concat(Catalog.keys(parsed, { feed("slow"), feed("default"), feed("slow") }, ROLES), ",") == "p/default,p/slow,p/smol")
check("no used model adds no role model", #Catalog.keys(parsed, {}, ROLES) == 0)
check("a hibernated agent's model comes last, and alone when no omp runs", table.concat(Catalog.keys(parsed, { feed("slow") }, {}, nil, { { model = "p/other" }, { model = "p/slow" } }), ",") == "p/slow,p/other"
	and table.concat(Catalog.keys(parsed, {}, ROLES, nil, { { model = "p/other" } }), ",") == "p/other")
check("cache supplies a model when usage lacks a pair", Catalog.keys(parsed, { { usage = { total = 10 }, cache = { provider = "p", model = "slow" } } }, {})[1] == "p/slow")
check("usage wins over an older cache model", table.concat(Catalog.keys(parsed, { { usage = { provider = "p", model = "smol" }, cache = { provider = "p", model = "slow" } } }, {}), ",") == "p/smol")
check("an unknown current model does not revive an older cache model", #Catalog.keys(parsed, { { usage = { provider = "p", model = "missing" }, cache = { provider = "p", model = "slow" } } }, {}) == 0)
check("missing roles add no model", #Catalog.keys(parsed, { feed("slow") }, nil) == 1)
check("roles on one model add it once", table.concat(Catalog.keys(parsed, { feed("slow") }, { slow = "p/slow", default = "p/slow", smol = "p/smol" }), ",") == "p/slow,p/smol")
do
	-- `--slow p/other`, then /switch to the global slow's model: the feed's
	-- own slow runs other, so other's price comes too, beside the global
	-- roles'.
	local switched = feed("slow")
	switched.role_overrides = { slow = "p/other" }
	check("a feed's own role selector adds its model", table.concat(Catalog.keys(parsed, { switched }, ROLES), ",") == "p/slow,p/default,p/other,p/smol")
end

local many, many_feeds = { models = {} }, {}
for n = 1, 45 do
	local id = string.format("m%02d", n)
	table.insert(many.models, row(id))
	table.insert(many_feeds, feed(id))
end
local many_parsed = assert(Catalog.parse(many))
local many_keys = Catalog.keys(many_parsed, many_feeds, {})
local selected = assert(Catalog.select(many_parsed, many_keys, NOW, encode))
check("the publication caps at 32 models", count(selected.models) == Catalog.MAX_MODELS and count(many_parsed.models) == 45)
check("selection keeps the used models and the cycle's role models", count(assert(Catalog.select(parsed, Catalog.keys(parsed, { feed("slow") }, ROLES), NOW, encode)).models) == 3)
for _, model in many.models do model.name = string.rep("\1", 256) end
local large_parsed = assert(Catalog.parse(many))
local bounded = assert(Catalog.select(large_parsed, many_keys, NOW, encode))
check("the byte cap includes JSON escaping", #encode(bounded) <= Catalog.MAX_BYTES and count(bounded.models) > 0 and count(bounded.models) < Catalog.MAX_MODELS)
check("encoding failures produce no publication", Catalog.select(parsed, { "p/slow" }, NOW, function() error("encode failed") end) == nil)
check("even an oversized empty object fails closed", Catalog.select(parsed, {}, NOW, function() return string.rep("x", Catalog.MAX_BYTES + 1) end) == nil)

-- A feed whose omp carries the prices of its model and of every role's
-- (FEED.md `models`), as rows of `raw()`.
local function priced(id: string, changes: any?): any
	local f = feed(id)
	f.models = {}
	for _, r in raw().models do f.models[r.selector] = { name = r.name, window = r.contextWindow, cost = r.cost } end
	for key, cost in changes or {} do f.models[key].cost = cost end
	return f
end

local function harness(store: any?): any
	local h: any = { store = store or {}, writes = {}, owner = true, owns_calls = 0 }
	h.host = {
		kv = {
			get = function(key) if h.read_error then error("kv unavailable") end; return h.store[key] end,
			set = function(key, value)
				if h.write_error then error("kv unavailable") end
				h.store[key] = value
				table.insert(h.writes, key)
			end,
		},
		json = { encode = encode },
	}
	h.api = {
		kv = { set = function() error("must write through host_api") end },
		json = { encode = encode },
		process = { run = function() error("the catalogue runs no process") end },
	}
	h.primary = { owns = function()
		h.owns_calls += 1
		return if h.on_owns ~= nil then h.on_owns(h.owns_calls) else h.owner
	end }
	function h.tick(at, feeds, fixture) Catalog.tick(h.api, h.host, h.primary, at, feeds or { priced("slow") }, fixture) end
	function h.value() return h.store[Catalog.KEY] end
	return h
end

do
	local h = harness({ model_roles = ROLES })
	h.tick(NOW, { priced("default") })
	check("the feeds' prices publish the used model and the cycle's role models through host_api", h.value().models["p/default"] ~= nil
		and h.value().models["p/smol"] ~= nil and h.value().models["p/slow"] ~= nil and h.value().models["p/other"] == nil
		and h.store[Kv.stamp_key(Catalog.KEY)] ~= nil)
	local writes = #h.writes
	h.tick(NOW + 2, { priced("default") })
	check("unchanged feeds do not rewrite kv", #h.writes == writes)
	h.tick(NOW + 3, { priced("other") })
	check("a new used model publishes at once", count(h.value().models) == 4 and h.value().models["p/other"] ~= nil)
	h.tick(NOW + 4, { priced("other", { ["p/other"] = { input = 3, output = 9, cacheRead = 0.3, cacheWrite = 4 } }) })
	check("a changed price republishes", h.value().models["p/other"].cost.input == 3 and h.value().at == NOW + 4)
	h.tick(NOW + 5, { feed("other") })
	check("feeds without prices keep the last good prices", h.value().models["p/other"].cost.input == 3)
end

do
	local good = { at = NOW - 100, models = { ["p/slow"] = parsed.models["p/slow"] } }
	local h = harness({ [Catalog.KEY] = good, model_roles = ROLES })
	h.tick(NOW, { feed("slow") })
	check("a reload keeps last-good prices until a feed brings prices", Kv.equal(h.value(), good))
	h.tick(NOW + 2)
	check("a feed with prices replaces a carried value", h.value().at == NOW + 2 and count(h.value().models) == 3)
end

do
	-- An omp with an older writer (no `models`) stays on p/carried; a newer omp
	-- brings the prices of p/slow and its roles.
	local carried = row("carried", 7)
	local good = { at = NOW - 100, models = { ["p/carried"] = assert(Catalog.parse({ models = { carried } })).models["p/carried"] } }
	local h = harness({ [Catalog.KEY] = good, model_roles = ROLES })
	h.tick(NOW, { feed("carried"), priced("slow") })
	check("an older writer's model keeps its price beside a newer feed's", h.value().models["p/carried"] ~= nil
		and h.value().models["p/carried"].cost.input == 7 and h.value().models["p/slow"] ~= nil)
end

do
	local good = { at = NOW - 100, models = {
		["p/default"] = parsed.models["p/default"],
		["p/bad-row"] = "bad",
		["p/bad-price"] = { window = 1000, cost = { input = -1 } },
		["bad selector"] = parsed.models["p/smol"],
	} }
	local h = harness({ [Catalog.KEY] = good })
	local fresh = priced("slow")
	fresh.models["p/default"] = nil
	h.tick(NOW, { feed("default"), fresh })
	local models = h.value().models
	check("a corrupt stored row does not lose an older writer's prices on reload (simul-9b891df3c7d34265)",
		count(models) == 2 and models["p/default"] ~= nil and models["p/default"].cost.input == 2
		and models["p/slow"] ~= nil and models["p/slow"].cost.input == 4)
end

do
	local inspected = 0
	local invalid = setmetatable({}, { __index = function(_, key)
		if key == "window" then inspected += 1 end
		return nil
	end })
	local models = { ["p/default"] = parsed.models["p/default"] }
	for n = 1, 100 do models["p/bad-" .. n] = invalid end
	local h = harness({ [Catalog.KEY] = { at = NOW - 100, models = models } })
	local fresh = priced("slow")
	fresh.models["p/default"] = nil
	h.tick(NOW, { feed("default"), fresh })
	check("invalid stored rows count toward the seed scan limit",
		inspected <= Catalog.MAX_MODELS and h.value().models["p/default"] == nil, tostring(inspected))
end

do
	local h = harness({ model_roles = ROLES })
	local mixed_feed = priced("slow")
	mixed_feed.models["p/bad"] = { name = "Bad", window = 0, cost = { input = 1, output = 1, cacheRead = 1, cacheWrite = 1 } }
	mixed_feed.models["not a selector"] = { name = "Bad", window = 1, cost = {} }
	h.tick(NOW, { mixed_feed })
	check("a feed's bad rows do not discard its good ones", h.value().models["p/slow"] ~= nil and h.value().models["p/default"] ~= nil)
end

do
	local h = harness({ model_roles = ROLES })
	h.owner = false
	h.tick(NOW)
	check("a secondary does not publish", #h.writes == 0)
end

do
	local h = harness({ model_roles = ROLES })
	h.on_owns = function(n) return n == 1 end
	h.tick(NOW)
	check("publication rechecks ownership", h.value() == nil and #h.writes == 0)
end

do
	local h = harness({ model_roles = ROLES })
	local fixture = raw()
	h.tick(NOW, { feed("slow") }, fixture)
	check("a fixture uses the same parser", count(h.value().models) == 3)
	local writes = #h.writes
	h.tick(NOW + 2, { feed("slow") }, fixture)
	check("an unchanged fixture does not republish each beat", #h.writes == writes)
	h.store.model_roles = { slow = "p/slow", default = "p/other", smol = "p/smol" }
	h.tick(NOW + 4, { feed("slow") }, fixture)
	check("role changes select fresh role models from memory", count(h.value().models) == 3 and h.value().models["p/other"] ~= nil and h.value().models["p/default"] == nil)
	h.store.model_cycle = { "slow", "default" }
	h.tick(NOW + 5, { feed("slow") }, fixture)
	check("the cycle order in kv narrows the role models", count(h.value().models) == 2 and h.value().models["p/smol"] == nil)
	h.tick(NOW + 6, {}, fixture)
	check("removing all feeds removes unused catalogue records", count(h.value().models) == 0)
end

do
	local h = harness({ model_roles = ROLES })
	local lease = Primary.new(h.host, "catalog-test")
	lease.tick(NOW - Primary.SETTLE_S)
	assert(lease.tick(NOW))
	lease.protect({ Catalog.KEY })
	h.primary = lease
	h.tick(NOW)
	check("the lease owner publishes a shared catalogue", h.value() ~= nil and h.store[Kv.stamp_key(Catalog.KEY)] ~= nil)
	h.store[Primary.KEY] = { w = "new-owner", at = NOW, since = NOW - 10 }
	h.store[Catalog.KEY], h.store[Kv.stamp_key(Catalog.KEY)] = nil, nil
	local writes = #h.writes
	Kv.check(h.host, NOW + 1)
	check("primary protection fences catalogue repairs after demotion", #h.writes == writes and h.value() == nil)
end

T.done()
