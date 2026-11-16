--!nonstrict
-- Run with: luau tests/cold_catalog.test.luau
local Catalog = require("../lib/cold_catalog")
local Kv = require("../lib/kv")
local Primary = require("../lib/primary")
local checks = 0
local function check(name: string, ok: boolean)
	assert(ok, name)
	checks += 1
	print("ok   " .. name)
end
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
local alias_parsed = assert(Catalog.parse({ models = { alias } }))
check("feed provider/id resolves to the canonical selector", Catalog.keys(alias_parsed, { feed("actual-id") }, {})[1] == "p/catalog-name")
check("current model wins over the last request", table.concat(Catalog.keys(parsed, { { model = "p/default", usage = { provider = "p", model = "slow" } } }, ROLES), ",") == "p/default,p/smol")

check("slow adds default, not the entire role chain", table.concat(Catalog.keys(parsed, { feed("slow") }, ROLES), ",") == "p/slow,p/default")
check("default adds smol", table.concat(Catalog.keys(parsed, { feed("default") }, ROLES), ",") == "p/default,p/smol")
check("smol adds no role", table.concat(Catalog.keys(parsed, { feed("smol") }, ROLES), ",") == "p/smol")
check("unmatched used models add no role", table.concat(Catalog.keys(parsed, { feed("other") }, ROLES), ",") == "p/other")
check("used models precede role additions and duplicates disappear", table.concat(Catalog.keys(parsed, { feed("slow"), feed("default"), feed("slow") }, ROLES), ",") == "p/default,p/slow,p/smol")
check("cache supplies a model when usage lacks a pair", Catalog.keys(parsed, { { usage = { total = 10 }, cache = { provider = "p", model = "slow" } } }, {})[1] == "p/slow")
check("usage wins over an older cache model", table.concat(Catalog.keys(parsed, { { usage = { provider = "p", model = "smol" }, cache = { provider = "p", model = "slow" } } }, {}), ",") == "p/smol")
check("an unknown current model does not revive an older cache model", #Catalog.keys(parsed, { { usage = { provider = "p", model = "missing" }, cache = { provider = "p", model = "slow" } } }, {}) == 0)
check("missing roles add no model", #Catalog.keys(parsed, { feed("slow") }, nil) == 1)
check("equal slow and default roles still reach smol", table.concat(Catalog.keys(parsed, { feed("slow") }, { slow = "p/slow", default = "p/slow", smol = "p/smol" }), ",") == "p/slow,p/smol")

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
check("selection keeps only used models and one cheaper role", count(assert(Catalog.select(parsed, Catalog.keys(parsed, { feed("slow") }, ROLES), NOW, encode)).models) == 2)
for _, model in many.models do model.name = string.rep("\1", 256) end
local large_parsed = assert(Catalog.parse(many))
local bounded = assert(Catalog.select(large_parsed, many_keys, NOW, encode))
check("the byte cap includes JSON escaping", #encode(bounded) <= Catalog.MAX_BYTES and count(bounded.models) > 0 and count(bounded.models) < Catalog.MAX_MODELS)
check("encoding failures produce no publication", Catalog.select(parsed, { "p/slow" }, NOW, function() error("encode failed") end) == nil)
check("even an oversized empty object fails closed", Catalog.select(parsed, {}, NOW, function() return string.rep("x", Catalog.MAX_BYTES + 1) end) == nil)

local function harness(store: any?): any
	local h: any = { store = store or {}, calls = {}, pending = {}, writes = {}, owner = true, bin = "/test/omp", raw = raw(), owns_calls = 0 }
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
		json = {
			encode = encode,
			decode = function(text) if text == "bad" then error("bad JSON") end; return h.raw end,
		},
		process = { run = function(argv, opts, cb)
			table.insert(h.calls, { argv = argv, opts = opts })
			if h.spawn_error then error("cannot start") end
			table.insert(h.pending, cb)
		end },
	}
	h.primary = { owns = function()
		h.owns_calls += 1
		return if h.on_owns ~= nil then h.on_owns(h.owns_calls) else h.owner
	end }
	function h.tick(at, feeds, fixture) Catalog.tick(h.api, h.host, h.primary, h.bin, at, feeds or { feed("slow") }, fixture) end
	function h.finish(result)
		local cb = table.remove(h.pending, 1)
		assert(cb ~= nil, "no pending command")
		cb(result or { status = 0, stdout = "ok", stderr = "", timed_out = false })
	end
	function h.value() return h.store[Catalog.KEY] end
	return h
end

do
	local h = harness({ model_roles = ROLES })
	h.tick(NOW)
	check("startup launches omp models with a 15-second timeout", #h.calls == 1
		and table.concat(h.calls[1].argv, " ") == "/test/omp models --json" and h.calls[1].opts.timeout_ms == 15000)
	h.tick(NOW + 1, { feed("default") })
	check("one command stays in flight", #h.calls == 1)
	h.finish()
	check("the callback publishes the latest feed set through host_api", h.value().models["p/default"] ~= nil
		and h.value().models["p/smol"] ~= nil and h.value().models["p/slow"] == nil
		and h.store[Kv.stamp_key(Catalog.KEY)] ~= nil)
	local writes = #h.writes
	h.tick(NOW + 2, { feed("default") })
	check("unchanged feeds do not rewrite kv", #h.writes == writes)
	h.tick(NOW + 3, { feed("other") })
	check("new used models publish from memory before six hours", #h.calls == 1 and count(h.value().models) == 1 and h.value().models["p/other"] ~= nil)
	h.tick(NOW + Catalog.REFRESH_S - 1, { feed("other") })
	check("refresh waits six hours", #h.calls == 1)
	h.tick(NOW + Catalog.REFRESH_S, { feed("other") })
	check("refresh launches at six hours", #h.calls == 2)
	h.finish({ status = -1, stdout = "", timed_out = true })
	h.tick(NOW + Catalog.REFRESH_S + 2, { feed("other") })
	check("a timeout keeps prices and does not retry on the next beat", #h.calls == 2 and h.value().models["p/other"].cost.input == 0)
end

for _, failure in { "status", "json", "empty", "spawn" } do
	local good = { at = NOW - 100, models = { ["p/slow"] = parsed.models["p/slow"] } }
	local h = harness({ [Catalog.KEY] = good, model_roles = ROLES })
	h.spawn_error = failure == "spawn"
	h.tick(NOW)
	check("a reload keeps last-good prices while refresh starts: " .. failure, Kv.equal(h.value(), good))
	if failure == "empty" then h.raw = { models = {} } end
	if failure ~= "spawn" then
		h.finish({ status = if failure == "status" then 1 else 0, stdout = if failure == "json" then "bad" else "ok", timed_out = false })
	end
	h.tick(NOW + 2)
	check("failed refresh preserves last good without rapid retries: " .. failure, Kv.equal(h.value(), good) and #h.calls == 1)
	h.spawn_error = false
	h.raw = raw()
	h.tick(NOW + Catalog.REFRESH_S)
	h.finish()
	check("the next six-hour refresh replaces a carried value: " .. failure, h.value().at == NOW + Catalog.REFRESH_S and count(h.value().models) == 2)
end

do
	local h = harness({ model_roles = ROLES })
	h.bin = nil
	h.tick(NOW)
	check("binary discovery does not start a command without a binary", #h.calls == 0)
	h.bin = "/test/discovered-omp"
	h.tick(NOW + 2)
	check("a newly discovered binary gets the startup refresh", #h.calls == 1 and h.calls[1].argv[1] == h.bin)
	h.finish()
end

do
	local h = harness({ model_roles = ROLES })
	h.owner = false
	h.tick(NOW)
	check("a secondary neither launches nor publishes", #h.calls == 0 and #h.writes == 0)
	h.owner = true
	h.tick(NOW + 1)
	h.owner = false
	h.finish()
	check("a callback rechecks ownership before publishing", h.value() == nil and #h.writes == 0)
end

do
	local h = harness({ model_roles = ROLES })
	h.on_owns = function(n) return n == 1 end
	h.tick(NOW)
	check("the launch rechecks ownership after startup reads", #h.calls == 0 and #h.writes == 0)
end

do
	local h = harness({ model_roles = ROLES })
	h.tick(NOW)
	h.owns_calls = 0
	h.on_owns = function(n) return n == 1 end
	h.finish()
	check("publication rechecks ownership after parsing", h.value() == nil and #h.writes == 0)
end

do
	local h = harness({ model_roles = ROLES })
	local fixture = raw()
	h.tick(NOW, nil, fixture)
	check("a fixture uses the same parser without a subprocess", #h.calls == 0 and count(h.value().models) == 2)
	local writes = #h.writes
	h.tick(NOW + 2, nil, fixture)
	check("an unchanged fixture does not republish each beat", #h.writes == writes)
	h.store.model_roles = { slow = "p/slow", default = "p/other", smol = "p/smol" }
	h.tick(NOW + 4, nil, fixture)
	check("role changes select a fresh cheaper model from memory", count(h.value().models) == 2 and h.value().models["p/other"] ~= nil and h.value().models["p/default"] == nil)
	h.tick(NOW + 6, {}, fixture)
	check("removing all feeds removes unused catalogue records", count(h.value().models) == 0 and #h.calls == 0)
	h.tick(NOW + 8, { feed("slow") }, false)
	check("missing fixture data never starts a real process", #h.calls == 0 and h.value().models["p/slow"] ~= nil)
end

do
	local h = harness({ model_roles = ROLES })
	local lease = Primary.new(h.host, "catalog-test")
	lease.tick(NOW - Primary.SETTLE_S)
	assert(lease.tick(NOW))
	lease.protect({ Catalog.KEY })
	h.primary = lease
	h.tick(NOW)
	h.finish()
	check("the lease owner publishes a shared catalogue", h.value() ~= nil and h.store[Kv.stamp_key(Catalog.KEY)] ~= nil)
	h.store[Primary.KEY] = { w = "new-owner", at = NOW, since = NOW - 10 }
	h.store[Catalog.KEY], h.store[Kv.stamp_key(Catalog.KEY)] = nil, nil
	local writes = #h.writes
	Kv.check(h.host, NOW + 1)
	check("primary protection fences catalogue repairs after demotion", #h.writes == writes and h.value() == nil)
end

print(checks .. " checks passed")
