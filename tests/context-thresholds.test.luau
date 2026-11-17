--!nonstrict
-- Resolved omp shares at the list and renderer boundaries; no runtime IO.
local Model = require("../lib/model")
local Focus = require("../lib/focus_view")
local Marks = require("../lib/v_marks")
local VCold = require("../lib/v_cold")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
U.use(Fake.ui)

local function check(name, ok)
	assert(ok, name)
	print("ok   " .. name)
end
local function clone(raw)
	if type(raw) ~= "table" then return raw end
	local out = {}
	for key, value in raw do out[key] = clone(value) end
	return out
end
local function render(raw)
	return U.context_line(0.97, "1M", "slow", raw).p
end
local custom = { warn = 0.23, bad = 0.61 }
local props = render(custom)
check("renderer keeps omp shares without a window rule", props.thresholds.warn == 0.23 and props.thresholds.bad == 0.61)
check("renderer preserves percent, window and model placement role", props.value == 0.97 and props.label == "97%"
	and props.total == "slow · 1M" and props.role == "ar.context.model")
local no_window = U.context_line(0.42, nil, nil, custom).p
check("resolved shares do not require a window label", no_window.thresholds.warn == 0.23 and no_window.thresholds.bad == 0.61
	and no_window.total == nil and no_window.label == "42%")
local unknown = U.context_line(nil, "1M", "slow", custom).p
check("unknown usage stays a plain rule", unknown.value == nil and unknown.label == nil and unknown.total == "slow · 1M")
for _, steps in { { warn = 0, bad = 1 }, { warn = 0.4, bad = 0.4 }, { warn = 1, bad = 1 } } do
	local p = render(steps)
	check("renderer accepts normalized boundary shares " .. tostring(steps.warn), p.thresholds.warn == steps.warn and p.thresholds.bad == steps.bad)
end
for _, value in { 0.2, 0.46 } do
	local p = U.context_line(value, "1M", "slow", { warn = 0.1, bad = 0.45 }).p
	check("omp resolver proof reaches renderer at " .. tostring(value), p.thresholds.warn == 0.1 and p.thresholds.bad == 0.45
		and p.value == value and p.role == "ar.context.model")
end
local full = U.context_line(1, "1M", "slow", nil).p
check("missing steps stay neutral at 100% with model placement", full.role == "ar.context.model.neutral"
	and full.value == 1 and full.label == "100%" and full.total == "slow · 1M")
local plain_full = U.context_line(1, "1M", nil, nil).p
check("missing steps stay neutral at 100% without a model", plain_full.role == "ar.context.neutral" and plain_full.label == "100%")

local invalid = {
	{ name = "missing" },
	{ name = "null", raw = newproxy(false) },
	{ name = "boolean", raw = true },
	{ name = "empty", raw = {} },
	{ name = "missing bad", raw = { warn = 0.2 } },
	{ name = "text", raw = { warn = "0.2", bad = 0.8 } },
	{ name = "negative", raw = { warn = -0.1, bad = 0.8 } },
	{ name = "above one", raw = { warn = 0.2, bad = 1.01 } },
	{ name = "reversed", raw = { warn = 0.8, bad = 0.2 } },
	{ name = "nan", raw = { warn = 0 / 0, bad = 0.8 } },
	{ name = "infinite", raw = { warn = 0.2, bad = math.huge } },
}
for _, case in invalid do
	local p = render(case.raw)
	check("renderer explicitly neutral for " .. case.name, p.thresholds.warn == 1 and p.thresholds.bad == 1
		and p.value == 0.97 and p.label == "97%" and p.total == "slow · 1M" and p.role == "ar.context.model.neutral")
	local raw = clone(sample.list)
	raw.agents[1].context_thresholds = case.raw
	local list = Model.read(raw)
	check("list drops " .. case.name .. " steps without losing its agent", list ~= nil and list.agents[1].context_thresholds == nil)
end

local raw = clone(sample.list)
raw.agents[1].context, raw.agents[1].context_thresholds = 0.42, custom
raw.agents[2].context, raw.agents[2].context_thresholds = 0.72, custom
raw.agents[3].context, raw.agents[3].context_thresholds = 1, nil
for i, agent in raw.agents do agent.areas = if i <= 3 then { "dev" } else { "other" } end
local list = Model.read(raw)
check("list keeps resolved shares", list.agents[1].context_thresholds.warn == 0.23 and list.agents[2].context_thresholds.bad == 0.61)
local visible = Focus.list(list, { "dev" }, { drafts = {}, cursor = {}, folded = {}, view = "agents" })
check("focused counts use each omp and ignore legacy usage", visible.facts.context_warm == 1 and visible.facts.context_hot == 1)
check("closed mark follows this omp's error step", Marks.context(list.agents[1]) == nil and Marks.context(list.agents[2]) ~= nil)
check("closed legacy card keeps no invented warning", Marks.context(list.agents[3]) == nil)
local cold_ctx = { now = sample.now, cold = { settings = {}, catalog = {}, roles = {}, order = {} } }
local cold_line = VCold.line(cold_ctx, list.agents[1]).p
check("cold-return line receives the resolved shares", cold_line.thresholds.warn == 0.23 and cold_line.thresholds.bad == 0.61)
local legacy_line = VCold.line(cold_ctx, list.agents[3]).p
check("cold-return legacy line stays neutral at 100%", legacy_line.thresholds.warn == 1 and legacy_line.thresholds.bad == 1
	and legacy_line.value == 1 and legacy_line.label == "100%" and string.sub(legacy_line.role, -8) == ".neutral")
