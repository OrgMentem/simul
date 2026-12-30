--!nonstrict
-- Run with: luau tests/quota.test.luau
-- The quota rings (lib/quota.luau): the quota file, omp's usage reports, which
-- source wins, and the row that a tap on the context line opens.
local Quota = require("../lib/quota")
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local T = require("./helpers/check")
local check = T.check

local NOW = os.time()
local function near(a: number?, b: number): boolean return a ~= nil and math.abs(a - b) < 0.01 end
local function by(rings: { any }?, id: string): any
	for _, r in rings or {} do if r.id == id then return r end end
	return nil
end

local function file(extra: any?, row: any?): any
	local entry: any = { id = "claude", name = "Claude", provider = "anthropic", left = 28, time_left = 22, window = "Weekly", resets_at = NOW + 133200 }
	for k, v in row or {} do entry[k] = v end
	local doc: any = { simul_quota = 1, at = NOW, providers = { entry } }
	for k, v in extra or {} do doc[k] = v end
	return doc
end

do
	local claude = by(Quota.from_file(file(), NOW), "claude")
	check("file: a ring with its colour from what is left", claude ~= nil and claude.left == 28 and claude.time_left == 22 and claude.tone == "warning")
	check("file: green from 40, amber from 15", by(Quota.from_file(file(nil, { left = 40 }), NOW), "claude").tone == "success"
		and by(Quota.from_file(file(nil, { left = 15 }), NOW), "claude").tone == "warning" and by(Quota.from_file(file(nil, { left = 14.9 }), NOW), "claude").tone == "error")
	check("file: its own tone wins", by(Quota.from_file(file(nil, { tone = "bad" }), NOW), "claude").tone == "error")
	check("file: 15 minutes old still counts, older does not", Quota.from_file(file({ at = NOW - 900 }), NOW) ~= nil and Quota.from_file(file({ at = NOW - 901 }), NOW) == nil)
	check("file: refuses a time in the future, another version, no time and no provider", Quota.from_file(file({ at = NOW + 120 }), NOW) == nil
		and Quota.from_file(file({ simul_quota = 2 }), NOW) == nil and Quota.from_file({ simul_quota = 1, providers = {} }, NOW) == nil
		and Quota.from_file(file({ providers = {} }), NOW) == nil and Quota.from_file(nil, NOW) == nil)
	local mixed = Quota.from_file(file({ providers = { { id = "a" }, 7, { id = "b", name = "B", left = 140 }, { id = "b", name = "Again", left = 1 }, { id = "c", name = "C", left = 0 / 0 } } }), NOW)
	check("file: drops bad and repeated rows and keeps left within 0 and 100", mixed ~= nil and #mixed == 1 and mixed[1].name == "B" and mixed[1].left == 100)
end

local HOUR = 3600
local function limit(id: string, used: any, hours: number?, resets: number?, scope: any?): any
	return { id = id, amount = if type(used) == "table" then used else { usedFraction = used, unit = "percent" }, scope = scope,
		window = if hours ~= nil then { label = "7 Day", durationMs = hours * HOUR * 1000, resetsAt = if resets ~= nil then (NOW + resets * HOUR) * 1000 else nil } else nil }
end
local function omp(reports: { any }): any
	for _, r in reports do r.fetchedAt = r.fetchedAt or NOW * 1000 end
	return Quota.from_omp({ reports = reports }, NOW)
end

do
	local claude = omp({ { provider = "anthropic", limits = { limit("7d", 0.72, 168, 37), limit("7d:fable", 1, 168, 37, { tier = "fable" }) } } })[1]
	check("omp: one model's limit does not stand for the provider", near(claude.left, 28) and claude.name == "Claude" and claude.window == "Weekly" and claude.tone == "warning")
	check("omp: the time left comes from the reset and the window's length", near(claude.time_left, 37 / 168 * 100))
	local short = omp({ { provider = "commandcode", limits = { limit("5h", 1, 5, 2), limit("7d", 0.03, 168, 100), limit("bal", 0) } } })[1]
	check("omp: an empty 5-hour limit is not hidden by a healthy week", short.left == 0 and short.window == "5-hour" and short.tone == "error")
	local two = omp({ { provider = "anthropic", limits = { limit("7d", 1, 168, 84) } }, { provider = "anthropic", limits = { limit("7d", 0.2, 168, 168) } } })
	check("omp: two accounts share one ring, with the first reset", #two == 1 and near(two[1].left, 40) and near(two[1].time_left, 75) and two[1].resets_at == NOW + 84 * HOUR)
	local uneven = omp({ { provider = "x", limits = { limit("5h", 1, 5, 2), limit("7d", 0.1, 168, 9) } }, { provider = "x", limits = { limit("7d", 0.2, 168, 90) } } })[1]
	check("omp: every account counts, whichever window limits it", near(uneven.left, 40) and uneven.window == "5-hour" and uneven.time_left == nil)
	local function mean(a: number, b: number): any
		return omp({ { provider = "x", limits = { limit("7d", a, 168, 9) } }, { provider = "x", limits = { limit("7d", b, 168, 9) } } })[1]
	end
	check("omp: a mean of exactly 15 is amber and of exactly 40 green", mean(0.93, 0.77).tone == "warning" and mean(0.86, 0.34).tone == "success")
	check("omp: a general balance goes before a limit of one model", near(omp({ { provider = "x", limits = { limit("bal", 0.2), limit("m", 1, 5, 2, { modelId = "m" }) } } })[1].left, 80))
	local bare = omp({ { provider = "neural-watt", limits = { limit("bal", { used = 3, limit = 4, unit = "usd" }) } } })[1]
	check("omp: a balance alone still shows, with no mark", near(bare.left, 25) and bare.time_left == nil and bare.name == "Neural Watt")
	check("omp: no reset time gives no mark", omp({ { provider = "x", limits = { limit("7d", 0.5, 168) } } })[1].time_left == nil)
	check("omp: more than the limit used is 0 left", omp({ { provider = "x", limits = { limit("7d", 1.4, 168, 1) } } })[1].left == 0)
	check("omp: percent and remaining amounts", near(omp({ { provider = "x", limits = { limit("a", { used = 62, unit = "percent" }, 168, 1) } } })[1].left, 38)
		and near(omp({ { provider = "x", limits = { limit("a", { remainingFraction = 0.3, unit = "unknown" }, 168, 1) } } })[1].left, 30))
	check("omp: a limit with no share gives no ring", #omp({ { provider = "x", limits = { limit("a", { used = 5, unit = "requests" }, 168, 1) } } }) == 0)
	check("omp: no reports is no answer", Quota.from_omp(nil, NOW) == nil and Quota.from_omp({}, NOW) == nil)
	local old = omp({ { provider = "x", fetchedAt = (NOW - 7200) * 1000, limits = { limit("7d", 0.5, 168, 25) } } })[1]
	check("an old reading says its age", Quota.said(old, NOW) == "X · Weekly · resets in 1d 1h · read 2h 0m ago")
	check("a reset that has passed is due", string.find(Quota.said(old, NOW + 30 * HOUR), "reset is due", 1, true) ~= nil)
end

-- The row. `api` answers the file with `text` (nil: no file) and omp with `usage`.
local function fake(text: any?, bin: string?, usage: any?): (any, { string }, { () -> () })
	local ran: { string }, queue: { () -> () } = {}, {}
	local api: any = {
		runtime = { os = "macos" }, log = { warn = function() end }, json = { decode = function(v: any) return if type(v) == "table" then v[1] else error("bad") end },
		getenv = function(name: string) return if name == "HOME" then "/h" else nil end,
		fs = { exists = function() return text ~= nil end },
		process = { run = function(argv: { string }, _: any, cb: any)
			table.insert(ran, table.concat(argv, " "))
			local value = if argv[1] == bin then usage else text
			table.insert(queue, function()
				cb({ status = if value ~= nil then 0 else 1, timed_out = false, stderr = "", stdout = setmetatable({ value }, { __len = function() return 10 end }) })
			end)
		end },
	}
	require("../lib/model_pick").omp_bin = function() return bin end
	Quota.use(api)
	return api, ran, queue
end
local function drain(queue: { () -> () })
	while #queue > 0 do (table.remove(queue, 1) :: any)() end
end
local AGENT = { pane = 4, model_key = "anthropic/claude-opus-5-5", program = "omp" }
local function tap(agent: any): any?
	local out: { any } = { Fake.ui.node("meter", { key = "ctx" }) }
	Quota.decorate(agent, out)
	return out[2]
end
local function classes(root: any): string
	local out = {}
	Fake.walk(root, function(node) if node.p.class ~= nil then table.insert(out, node.p.key .. ":" .. node.p.class) end end)
	return table.concat(out, " ")
end
local function has(root: any, text: string): boolean
	local found = false
	Fake.walk(root, function(node) for _, v in node.p do if type(v) == "string" and string.find(v, text, 1, true) then found = true end end end)
	return found
end
local USAGE = { reports = { { provider = "openai-codex", fetchedAt = NOW * 1000, limits = { limit("7d", 0.62, 168, 153) } } } }

do
	fake(nil, nil)
	check("no source: the context line has no tap", tap(AGENT) == nil)
	fake(nil, "/omp", USAGE)
	check("omp installed: the left end opens the row", (tap(AGENT) :: any).c[1].p.actions.click == "quota-open=4")
	do
		-- The history moves one anchor, "cold", under its pill: a second one would take the pill's taps.
		local parts: { any } = { Fake.ui.node("meter", { key = "ctx" }), Fake.ui.el("div", { key = "cold" }, { Fake.ui.el("button", { key = "hit" }) }) }
		Quota.decorate(AGENT, parts)
		check("the tap area shares the compaction's anchor", #parts == 2 and #parts[2].c == 2 and parts[2].c[2].p.actions.click == "quota-open=4" and (tap(AGENT) :: any).p.key == "cold")
	end

	local ui, draws = {}, 0
	local function act(name: string, value: string?) return Quota.act(ui, name, value, function() draws += 1 end) end
	local _, ran, queue = fake(file(), "/omp", USAGE)
	check("nothing runs before the tap", #ran == 0)
	act("quota-open", "4")
	check("the first tap shows a wait", string.find(classes(Quota.layer(ui, AGENT, "card")), "wait:qr-said", 1, true) ~= nil)
	act("quota-open", "4")
	drain(queue)
	check("a fresh file: omp does not run, and a second tap starts no second read", #ran == 1 and string.find(ran[1], "/h/.local/state/simul/quota.json", 1, true) ~= nil and draws == 1)
	local layer: any = Quota.layer(ui, AGENT, "card")
	check("the row sits above the context line with the agent's provider marked", layer.c[1].p.anchor.node == "card.ctx" and string.find(classes(layer), "claude:qr-ring is-warning is-mine", 1, true) ~= nil)
	Fake.walk(layer, function(node) if node.k == "meter" then check("the mark is the time left", #node.p.marks == 1) end end)
	act("quota-pick", "claude")
	check("a tap on a ring names its reset", string.find(classes(Quota.layer(ui, AGENT, "card")), "is-pick", 1, true) ~= nil and string.find(classes(Quota.layer(ui, AGENT, "card")), "said:qr-said", 1, true) ~= nil)
	act("quota-pick", "claude")
	check("a second tap puts it away", string.find(classes(Quota.layer(ui, AGENT, "card")), "said:qr-said", 1, true) == nil)
	check("Esc closes it, once", Quota.key(ui, { name = "escape" }) and not Quota.key(ui, { name = "escape" }) and Quota.layer(ui, AGENT, "card") == nil)

	act("quota-open", "4")
	check("the last rings show while a new read runs", string.find(classes(Quota.layer(ui, AGENT, "card")), "claude:qr-ring", 1, true) ~= nil)
	drain(queue)
	check("another card closes the row", Quota.layer(ui, { pane = 5 }, "other") == nil and Quota.layer(ui, AGENT, "card") == nil)
	check("other acts are not the row's", not act("compact-open", "4"))

	_, _, queue = fake(file(nil, { resets_at = NOW - 5 }), "/omp", USAGE)
	act("quota-open", "4")
	drain(queue)
	Fake.walk(Quota.layer(ui, AGENT, "card"), function(node) if node.k == "meter" then check("after its reset a ring has no mark", node.p.marks == nil) end end)

	_, ran, queue = fake(file({ at = NOW - 3600 }), "/omp", USAGE)
	act("quota-open", "4")
	drain(queue)
	local shown = classes(Quota.layer(ui, AGENT, "card"))
	check("an old file: omp's rings alone", ran[2] == "/omp usage --json --redact --no-extensions" and string.find(shown, "openai-codex:qr-ring", 1, true) ~= nil and string.find(shown, "claude:", 1, true) == nil)

	do
		local function first(model: string): string return (Quota.layer(ui, { pane = 4, current_model = model }, "card") :: any).c[1].c[1].c[1].p.key end
		local two = { { provider = "anthropic", fetchedAt = NOW * 1000, limits = { limit("7d", 0.5, 168, 153) } }, USAGE.reports[1] }
		_, _, queue = fake(nil, "/omp", { reports = two })
		act("quota-open", "4")
		drain(queue)
		check("omp's rings start with the agent's provider", first("openai-codex/x") == "openai-codex" and first("anthropic/x") == "anthropic" and first("zai/x") == "anthropic")
		local row = (file() :: any).providers[1]
		_, _, queue = fake(file({ providers = { row, { id = "codex", name = "Codex", provider = "openai-codex", left = 5 } } }), "/omp", USAGE)
		act("quota-open", "4")
		drain(queue)
		check("a quota file keeps its order", first("openai-codex/x") == row.id)
	end

	-- The file is fresh at first, then too old, and omp fails.
	local clock, real = os.time(), os.time
	local aging = file()
	getfenv(Quota.use).os = setmetatable({ time = function() return clock end }, { __index = os })
	_, _, queue = fake(aging, "/omp", nil)
	act("quota-open", "4")
	drain(queue)
	clock += 600
	aging.simul_quota = 0
	act("quota-open", "4")
	drain(queue)
	shown = classes(Quota.layer(ui, AGENT, "card"))
	check("a broken file and no omp: the last rings stay while they are fresh", string.find(shown, "claude:qr-ring", 1, true) ~= nil and has(Quota.layer(ui, AGENT, "card"), "omp gave no quota"))
	clock += 600
	act("quota-open", "4")
	drain(queue)
	shown = classes(Quota.layer(ui, AGENT, "card"))
	check("an expired file and no omp: its rings go", string.find(shown, "claude:qr-ring", 1, true) == nil and has(Quota.layer(ui, AGENT, "card"), "omp gave no quota"))
	getfenv(Quota.use).os = nil
	check("the clock is real again", math.abs(os.time() - real()) < 2)

	_, ran, queue = fake(nil, "/omp", nil)
	act("quota-open", "4")
	drain(queue)
	check("a failed read says so", has(Quota.layer(ui, AGENT, "card"), "omp gave no quota"))
	_, _, queue = fake(nil, "/omp", { reports = {} })
	act("quota-open", "4")
	drain(queue)
	check("no quota at all says so", has(Quota.layer(ui, AGENT, "card"), "No provider reports a quota"))

	fake(nil, nil)
	Quota.use(fake(nil, nil), function() return USAGE end)
	act("quota-open", "4")
	check("a fixture answers at once and never reads the user's file", string.find(classes(Quota.layer(ui, AGENT, "card")), "openai-codex:qr-ring", 1, true) ~= nil)
	check("other agents: the provider of their program", Quota.provider({ program = "claude" }) == "anthropic" and Quota.provider({ program = "codex" }) == "openai-codex" and Quota.provider({}) == nil)
end

T.done()
