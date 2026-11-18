--!nonstrict
-- Run with: luau tests/focus_setting.test.luau
local simul = require("../simul")
local C = require("../lib/contracts")
local Route = require("../lib/route")
local Sheets = require("../lib/v_sheets")
local Keys = require("../lib/keys")
local Focus = require("../lib/focus")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local Json = require("./helpers/json")
local sample = require("./samples/model")
U.use(Fake.ui)

local index
for i, field in Sheets.SETTINGS do
	if field.name == "domain_focus" then
		assert(index == nil, "one experimental focus row")
		assert(field.label == "Show areas (experimental)" and field.default == false)
		index = i
	end
end
assert(index ~= nil, "General offers experimental focus even when off")
print("ok   experimental focus row exists once and defaults off")

local function context(settings)
	settings.actions = C.default_actions()
	return {
		list = sample.list, raw_list = sample.list, now = sample.now, stale = false,
		settings = settings,
		ui = { view = "agents", lane = "needs", cursor = {}, drafts = {}, sheet = Route.sheet("settings"), gen = "focus-setting", counter = 1 },
	}
end

local settings = simul.settings(nil)
for _, on in { false, true, false } do
	if settings.domain_focus ~= on then settings = simul.toggle(settings, "domain_focus") end
	-- Boolean JSON is the value stored in the shared settings object. Read it
	-- back through the production settings validator, including explicit false.
	local wire = '{"domain_focus":' .. tostring(settings.domain_focus) .. '}'
	local decoded = Json.decode(wire)
	assert(type(decoded.domain_focus) == "boolean" and decoded.domain_focus == on)
	settings = simul.settings(decoded)
	assert(settings.domain_focus == on, "both boolean values survive serialization and reload")
	local ctx = context(settings)
	assert(Sheets.page(ctx.ui.sheet) == 1, "the row belongs to General")
	local tree = Sheets.render(ctx)
	local row = assert(Fake.by_key(tree, "row-" .. index))
	assert(Fake.act(row) == "set=domain_focus", "uses the existing setting action")
	assert(string.find(Fake.text(row), "Show areas (experimental)", 1, true))
	local switch = assert(Fake.by_key(row, "sw"))
	assert(switch.k == "switch" and switch.p.on == on and switch.p.aria == "Show areas (experimental)")
	assert(Fake.by_key(row, "reset") == nil, "a toggle row offers no Reset button")
	assert((string.find(Fake.text(row), "(default)", 1, true) ~= nil) == (on == false), "(default) sits under the switch only at the default")
	local event_id
	Fake.walk(tree, function(node, parents)
		if node == switch then
			local path = { "layer" }
			for _, parent in parents do
				if parent.p.key ~= nil then table.insert(path, parent.p.key) end
			end
			table.insert(path, node.p.key)
			event_id = table.concat(path, ".")
		end
	end)
	local event = { ev = "change", id = event_id, value = on }
	assert(event.id == "layer.scrim.sheet.content.body.inner.row-" .. index .. ".r.sw")
	assert(Sheets.parse_switch(event.id) == index, "native switch change resolves through existing parser")
	assert(Sheets.SETTINGS[Sheets.parse_switch(event.id)].name == "domain_focus")
	assert(#Sheets.pages(ctx) == (if on then 4 else 3))
	ctx.ui.sheet = Route.sheet("keys")
	local keys_tree = Sheets.render(ctx)
	local focus_rows = 0
	for i, key in Keys do
		local focus = key.scope == "focus" or key.when == "sheet:settings-focus"
			or key.when == "focus-ready" or key.when == "focus-search" or key.when == "focus-panel"
		if focus then
			focus_rows += 1
			assert((Fake.by_key(keys_tree, "k-" .. i) ~= nil) == on, "focus help follows the setting")
		else
			assert(Fake.by_key(keys_tree, "k-" .. i) ~= nil, "ordinary key help remains")
		end
	end
	assert(focus_rows > 1, "covers focus controls as well as the mapping tab")
	print("ok   focus setting " .. tostring(on) .. ": serialization, native switch, event path, default marker and help")
end

local function forbidden()
	error("disabled focus must perform no IO")
end
Focus.poll(settings.domain_focus, {}, {
	getenv = forbidden, now = forbidden,
	fs = { exists = forbidden, read = forbidden },
}, {})
assert(Focus.current == nil, "reloaded false leaves no focus snapshot")
assert(Sheets.parse_switch("layer.scrim.sheet.content.body.inner.row-" .. index .. ".r.other") == nil)
print("ok   persisted off performs no focus IO; unrelated change ids do not name the switch")
