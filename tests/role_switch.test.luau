-- Run with: luau tests/role_switch.test.luau
local RoleSwitch = require("../lib/role_switch")
local ModelRole = require("../lib/model_role")
local OmpKeys = require("../lib/omp_keys")
local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then print("ok   " .. name) else failures += 1; print("FAIL " .. name .. (if detail ~= nil then " (" .. detail .. ")" else "")) end
end

check("a terminal types ctrl+letter as its control byte, alt as ESC first",
	OmpKeys.bytes("ctrl+p") == "\16" and OmpKeys.bytes("alt+p") == "\27p" and OmpKeys.bytes("alt+ctrl+p") == "\27\16")
check("a chord a terminal cannot type has no bytes",
	OmpKeys.bytes("shift+ctrl+p") == nil and OmpKeys.bytes("cmd+p") == nil and OmpKeys.bytes("p") == nil and OmpKeys.bytes("ctrl+tab") == nil)

-- The user's roles and keys; omp's cycle: smol, default, slow.
local user = { default = "anthropic/claude-opus-5-5", smol = "mistral/zai-glm-5-3:auto", slow = "anthropic/claude-opus-5-5:max" }
local keys = { model_next = { "ctrl+p" }, model_prev = { "alt+p" }, thinking = { "shift+tab" } }
local OPUS, GLM = "anthropic/claude-opus-5-5", "mistral/zai-glm-5-3"
local function plan(model: string?, role: string?, target: string, k: any?): RoleSwitch.Plan
	return RoleSwitch.plan(user, k or keys, model, role, target)
end
check("default to slow: one Ctrl+P", plan(OPUS, "default", "slow").chord == "ctrl+p" and plan(OPUS, "default", "slow").presses == 1)
check("default to smol: one press back is shorter", plan(OPUS, "default", "smol").chord == "alt+p" and plan(OPUS, "default", "smol").presses == 1)
check("on the role already: nothing to press", plan(OPUS, "slow", "slow").presses == 0 and plan(OPUS, "slow", "slow").why == nil)
check("omp's default backward chord cannot be typed: forward the long way",
	plan(OPUS, "default", "smol", OmpKeys.DEFAULTS).chord == "ctrl+p" and plan(OPUS, "default", "smol", OmpKeys.DEFAULTS).presses == 2)
check("a role outside omp's cycle is refused with a reason", plan(OPUS, "default", "plan").presses == 0 and plan(OPUS, "default", "plan").why ~= nil)
check("after a /switch to a model no role names, omp counts from smol", plan("openai/gpt-x", "temporary", "default").presses == 1)
for _, marker in { "temporary", "fallback", "prewalk" } do
	check(marker .. " pick on default's model: show the model name", ModelRole.label(user, OPUS, marker) == "claude-opus-5-5")
end
check("an assigned role on the same model keeps its name", ModelRole.label(user, OPUS, "slow") == "slow")
check("a temporary pick on default's model cycles forward to slow", plan(OPUS, "temporary", "slow").chord == "ctrl+p" and plan(OPUS, "temporary", "slow").presses == 1)
check("assigning default from that pick takes a full cycle", plan(OPUS, "temporary", "default").presses == 3)
local restored = RoleSwitch.plan(user, keys, OPUS, "slow", "smol", nil, "fallback")
check("restored slow on default's model cycles back to smol", restored.chord == "alt+p" and restored.presses == 1)
local one = RoleSwitch.plan({ default = OPUS }, keys, OPUS, "temporary", "default")
check("a one-role cycle cannot assign default from a temporary pick", one.presses == 0 and one.why ~= nil)

-- The steps: one press, then wait for the feed to show the change.
do
	local agent = { current_model = OPUS, model_role = "slow", cycle_role = "fallback" :: string? }
	local sent, notes, queue, clock = {}, {}, {}, 0
	local function deps(): RoleSwitch.Deps
		return {
			roles = user, keys = OmpKeys.DEFAULTS,
			agent = function() return agent end,
			press = function(chord: string) table.insert(sent, chord); return true end,
			notice = function(text: string) table.insert(notes, text) end,
			now = function() return clock end,
			after = function(_ms: number, fn: () -> ()) table.insert(queue, fn) end,
		}
	end
	local function tick()
		clock += 0.3
		local fn = table.remove(queue, 1)
		if fn ~= nil then fn() end
	end
	-- The restored primary shows slow, but omp cycles from default. The first
	-- press selects slow explicitly: only the raw cycle marker changes.
	RoleSwitch.start(7, "smol", deps())
	check("the first press goes at once", #sent == 1)
	tick(); tick()
	check("no second press before the feed changes", #sent == 1)
	agent = { current_model = OPUS, model_role = "slow" }
	tick()
	check("the next press goes once the feed shows the step", #sent == 2)
	agent = { current_model = GLM, model_role = "smol" }
	tick()
	check("on the role: the switch ends quietly", #queue == 0 and #notes == 0 and #sent == 2, table.concat(notes, "; "))
	-- A press omp never shows times out with a notice and no more presses.
	agent = { current_model = GLM, model_role = "smol" }
	RoleSwitch.start(8, "slow", deps())
	local before = #sent
	while #queue > 0 do tick() end
	check("an unconfirmed press stops with a notice", #sent == before and #notes == 1 and string.find(notes[1], "not confirmed", 1, true) ~= nil, table.concat(notes, "; "))
end

if failures > 0 then error(failures .. " role switch check(s) failed") end
print("all checks passed")
