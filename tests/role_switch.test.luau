-- Run with: luau tests/role_switch.test.luau
local RoleSwitch = require("../lib/role_switch")
local ModelRole = require("../lib/model_role")
local OmpKeys = require("../lib/omp_keys")
local T = require("./helpers/check")
local check = T.check

check("a terminal types ctrl+letter as its control byte, alt as ESC first",
	OmpKeys.bytes("ctrl+p") == "\16" and OmpKeys.bytes("alt+p") == "\27p" and OmpKeys.bytes("alt+ctrl+p") == "\27\16")
check("a chord a terminal cannot type has no bytes",
	OmpKeys.bytes("shift+ctrl+p") == nil and OmpKeys.bytes("cmd+p") == nil and OmpKeys.bytes("p") == nil and OmpKeys.bytes("ctrl+tab") == nil)
check("omp's thinking chord is the back-tab sequence", OmpKeys.bytes("shift+tab") == "\27[Z")

-- Sample roles and keys; omp's cycle: smol, default, slow.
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
	check(marker .. " pick on default's model: omp's word, not the role", ModelRole.word(user, OPUS, marker) == marker)
end
check("an assigned role on the same model keeps its name", ModelRole.word(user, OPUS, "slow") == "slow")
check("a temporary pick on default's model cycles forward to slow", plan(OPUS, "temporary", "slow").chord == "ctrl+p" and plan(OPUS, "temporary", "slow").presses == 1)
check("assigning default from that pick takes a full cycle", plan(OPUS, "temporary", "default").presses == 3)
local restored = RoleSwitch.plan(user, keys, OPUS, "slow", "smol", nil, "fallback")
check("restored slow on default's model cycles back to smol", restored.chord == "alt+p" and restored.presses == 1)
local one = RoleSwitch.plan({ default = OPUS }, keys, OPUS, "temporary", "default")
check("a one-role cycle cannot assign default from a temporary pick", one.presses == 0 and one.why ~= nil)
do
	-- Each press sets the level of a role with one (omp 19.2.1): the menu
	-- names the level the way leaves when the target has none.
	local roles = { smol = "a/s:auto", default = "a/d", slow = "a/o:max", plan = "a/p:high" }
	local order = { "smol", "default", "slow", "plan" }
	local through = RoleSwitch.passed(roles, keys, "a/p", "plan", "default", order)
	check("from plan to default forward through smol: the session ends on auto",
		through == "auto" and ModelRole.target(roles, "default", "high", "high", through) == "default · d:auto", tostring(through))
	check("one press passes no role: the session keeps its level", RoleSwitch.passed(roles, keys, "a/o", "slow", "default", order) == nil
		and ModelRole.target(roles, "default", "max", "max", nil) == "default · d:max")
end

local busy = RoleSwitch.busy

-- The card shows a pick at once, the last of several picks wins, and a switch
-- that fails takes it back.
do
	local listed: any, omp: any, sent, notes, ended, queue, clock = nil, nil, {}, {}, {}, {}, 0
	local function begin(pane: number)
		listed = { current_model = OPUS, model_role = "slow", effort = "max", effort_configured = "max", omp_session = "s" }
		omp, sent, notes, ended, queue, clock = table.clone(listed), {}, {}, {}, {}, 0
		return function(target: string, effort: string?)
			RoleSwitch.start(pane, target, {
				roles = user, keys = keys, effort = effort, agent = function() return omp end,
				press = function(chord: string) table.insert(sent, chord); return true end,
				refuse = function(text: string) table.insert(notes, text) end,
				ended = function(why: string?) table.insert(ended, why or "done") end,
				now = function() return clock end, after = function(_, fn: () -> ()) table.insert(queue, fn) end,
			})
		end
	end
	local function tick(s: number?)
		clock += s or 0.3
		local fn = table.remove(queue, 1)
		if fn ~= nil then fn() end
	end
	local function shows(pane: number): string
		local a = RoleSwitch.shown(listed, pane)
		return a.model_role .. " " .. ModelRole.name(a.current_model) .. ":" .. tostring(a.effort_configured)
	end
	local pick = begin(29)
	check("no switch: the agent itself, not a copy", RoleSwitch.shown(listed, 29) == listed and RoleSwitch.pending(listed, 29) == nil)
	pick("smol")
	check("a pick shows before omp has it", shows(29) == "smol zai-glm-5-3:auto" and listed.model_role == "slow", shows(29))
	pick("default")
	check("a second pick shows at once and presses nothing yet", shows(29) == "default claude-opus-5-5:auto" and #sent == 1, shows(29))
	pick("slow")
	omp = { current_model = GLM, model_role = "smol", effort_configured = "auto", omp_session = "s" }
	tick()
	check("the last pick goes next, from where the first one ended", table.concat(sent, " ") == "ctrl+p alt+p" and #ended == 0 and busy(29), table.concat(sent, " "))
	omp = { current_model = OPUS, model_role = "slow", effort_configured = "max", omp_session = "s" }
	tick()
	check("it ends once, with nothing to say", table.concat(ended, " ") == "done" and #notes == 0 and not busy(29))
	check("a list that shows the pick ends the wait", RoleSwitch.pending(listed, 29) == nil)

	pick = begin(28)
	pick("smol")
	omp = { current_model = GLM, model_role = "smol", effort_configured = "auto", omp_session = "s" }
	tick()
	check("a list behind omp still shows the pick", not busy(28) and RoleSwitch.pending(listed, 28) ~= nil and shows(28) == "smol zai-glm-5-3:auto", shows(28))
	listed = omp
	check("until it has it", RoleSwitch.pending(listed, 28) == nil and RoleSwitch.shown(listed, 28) == listed)

	pick = begin(26)
	pick("smol")
	listed.omp_session = "t"
	check("another session in the pane shows no pick of the last one", RoleSwitch.shown(listed, 26) == listed)

	pick = begin(27)
	pick("low", "low")
	check("a level shows at once too, on the same model", shows(27) == "slow claude-opus-5-5:low", shows(27))
	pick("smol")
	tick(RoleSwitch.STEP_S + 1)
	check("a switch that fails takes the pick back, with the one after it", shows(27) == "slow claude-opus-5-5:max" and #notes == 1 and not busy(27) and #sent == 1
		and ended[1] == notes[1], shows(27))
end

-- An omp whose extension takes picks gets the role or the effort in one step,
-- and no key.
do
	local omp: any, listed: any, asked, sent, notes, ended, queue, clock, answer = nil, nil, {}, {}, {}, {}, {}, 0, nil :: any
	local last: any = nil
	local roles = { smol = GLM .. ":auto", default = OPUS, slow = OPUS .. ":max", plan = "x/first,x/second" }
	local function begin(extra: { [string]: any }?)
		omp = { current_model = OPUS, model_role = "slow", effort_configured = "max", omp_session = "s", picks = true }
		for k, v in extra or {} do omp[k] = v end
		listed = table.clone(omp)
		asked, sent, notes, ended, queue, clock, answer = {}, {}, {}, {}, {}, 0, nil
	end
	local function pick(pane: number, target: string, extra: { [string]: any }?)
		local deps: any = {
			roles = roles, keys = keys, order = { "smol", "default", "slow" }, agent = function() return omp end,
			pick = function(want: any) last = want; table.insert(asked, (want.role or "-") .. "/" .. (want.effort or "-")); return "p" .. #asked end,
			picked = function(id: string) return if answer ~= nil and id == "p" .. #asked then { error = answer.why, model = omp.current_model, role = omp.model_role, effort = omp.effort_configured } else nil end,
			press = function(chord: string) table.insert(sent, chord); return true end,
			refuse = function(text: string) table.insert(notes, text) end,
			ended = function(why: string?) table.insert(ended, why or "done") end,
			now = function() return clock end, after = function(_, fn: () -> ()) table.insert(queue, fn) end,
		}
		for k, v in extra or {} do deps[k] = v end
		RoleSwitch.start(pane, target, deps)
	end
	local function tick(s: number?)
		clock += s or 0.1
		local fn = table.remove(queue, 1)
		if fn ~= nil then fn() end
	end

	begin({ model_role = "smol", current_model = GLM, effort_configured = "low" })
	pick(40, "default")
	check("a role goes as one pick", table.concat(asked, " ") == "default/-" and #sent == 0 and busy(40))
	check("the card shows it with the session's own effort: it passes no role", RoleSwitch.shown(listed, 40).effort_configured == "low" and RoleSwitch.shown(listed, 40).model_role == "default")
	tick()
	check("it waits for omp's word", busy(40) and #ended == 0)
	omp = { current_model = OPUS, model_role = "default", effort_configured = "low", omp_session = "s", picks = true }
	answer = {}
	tick()
	check("and ends with it", not busy(40) and ended[1] == "done" and #notes == 0 and RoleSwitch.pending(listed, 40) ~= nil and RoleSwitch.pending(omp, 40) == nil)

	begin()
	pick(41, "plan")
	omp = { current_model = "x/second", model_role = "plan", effort_configured = "max", omp_session = "s", picks = true }
	answer = {}
	tick()
	check("a role outside the cycle goes too, and its second model counts as the pick", ended[1] == "done" and RoleSwitch.pending(listed, 41).model == "x/second")

	begin()
	pick(50, "smol", { picked = function() return { model = GLM, role = "smol", effort = "auto" } end })
	omp = { current_model = "x/mine", model_role = "temporary", effort_configured = "high", omp_session = "s", picks = true }
	tick()
	local held = RoleSwitch.pending(listed, 50)
	check("a model that you take in the pane right after is not the pick: a message that waits for the pick does not go to it", not busy(50) and held.model == GLM and not RoleSwitch.on(omp, held))
	check("and the card shows that model, also when you go back to the first one", RoleSwitch.shown(listed, 50).current_model == GLM and RoleSwitch.shown(omp, 50) == omp
		and RoleSwitch.shown(listed, 50) == listed and RoleSwitch.pending(omp, 50) == held)

	begin()
	pick(42, "smol")
	answer = { why = "omp can run no model of smol" }
	tick()
	check("omp's reason goes to the card, and the pick comes back", notes[1] == "Role not switched: omp can run no model of smol" and ended[1] == notes[1]
		and RoleSwitch.shown(listed, 42) == listed and #sent == 0, notes[1])

	begin()
	pick(43, "xhigh", { effort = "xhigh" })
	check("an effort goes as one pick, for the model that the card shows", asked[1] == "-/xhigh" and last.from_model == OPUS and last.from_role == nil)
	tick(RoleSwitch.STEP_S + 1)
	check("no word from omp: it says so, and types nothing", notes[1] == "Could not confirm the thinking level" and #sent == 0 and not busy(43), notes[1])

	begin({ effort_configured = "off" })
	pick(44, "slow", { level = true })
	check("the role's own level back is an effort, for that role", asked[1] == "-/max" and last.from_model == OPUS and last.from_role == "slow")
	begin({ effort_configured = "off", model_role = "default" })
	pick(45, "slow", { level = true })
	check("not once the session left the role", #asked == 0 and notes[1] == "Level not set: the session is no longer on slow", notes[1])
	begin()
	pick(46, "slow")
	pick(46, "max", { effort = "max" })
	check("a pick of what the session has asks nothing", #asked == 0 and #sent == 0 and table.concat(ended, " ") == "done done")

	begin()
	pick(47, "smol")
	pick(47, "low", { effort = "low" })
	check("a second pick waits for the first", #asked == 1)
	omp = { current_model = GLM, model_role = "smol", effort_configured = "auto", omp_session = "s", picks = true }
	answer = {}
	tick()
	check("then goes", table.concat(asked, " ") == "smol/- -/low", table.concat(asked, " "))
	omp.omp_session, answer = "t", nil
	tick()
	check("another session in the pane ends the wait", notes[1] == "Level not set: its session changed" and not busy(47), notes[1])

	-- Two picks in a row: the list still shows what each of them left behind.
	begin()
	pick(52, "smol", { drawn = listed })
	pick(52, "low", { effort = "low", drawn = listed })
	omp = { current_model = GLM, model_role = "smol", effort_configured = "auto", omp_session = "s", picks = true }
	answer = {}
	tick()
	local first = omp
	omp = { current_model = GLM, model_role = "smol", effort_configured = "low", omp_session = "s", picks = true }
	tick()
	check("the card keeps both picks while the list is behind", ended[#ended] == "done" and RoleSwitch.shown(listed, 52).effort_configured == "low"
		and RoleSwitch.shown(first, 52).effort_configured == "low" and RoleSwitch.pending(omp, 52) == nil)

	-- An effort goes to no model that the card did not show.
	begin()
	omp = { current_model = "x/mine", model_role = "temporary", effort_configured = "high", omp_session = "s", picks = true }
	pick(53, "low", { effort = "low", drawn = listed })
	check("an effort does not go to a model that the card does not show", #asked == 0 and #sent == 0 and notes[1] == "Level not set: the model changed in its pane", notes[1])
	begin()
	omp = { current_model = "x/mine", model_role = "temporary", effort_configured = "high", omp_session = "s", picks = true }
	pick(60, "low", { effort = "low", drawn = omp, from = OPUS })
	check("nor when the list changed while its menu was open", #asked == 0 and notes[1] == "Level not set: the model changed in its pane", notes[1])
	begin({ picks = false })
	omp = { current_model = "x/mine", model_role = "temporary", effort_configured = "high", omp_session = "s" }
	pick(54, "low", { effort = "low", drawn = listed })
	check("nor does a key", #sent == 0 and #notes == 1)
	begin()
	pick(55, "plan", { drawn = listed, picked = function() return { model = "x/second", role = "plan", effort = "max" } end })
	pick(55, "low", { effort = "low", drawn = listed })
	omp = { current_model = "x/second", model_role = "plan", effort_configured = "max", omp_session = "s", picks = true }
	tick()
	check("one that waited goes to the model that the pick before it left", asked[2] == "-/low" and last.from_model == "x/second", asked[2])
	begin()
	pick(61, "smol", { drawn = listed, picked = function() return { model = GLM, role = "smol", effort = "auto" } end })
	pick(61, "low", { effort = "low", drawn = listed, from = GLM })
	omp = { current_model = GLM, model_role = "smol", effort_configured = "auto", omp_session = "s", picks = true }
	tick()
	check("also when its entry names the picked model", asked[2] == "-/low" and last.from_model == GLM, asked[2])
	begin()
	pick(62, "smol", { drawn = listed, picked = function() return { model = GLM, role = "smol", effort = "auto" } end })
	pick(62, "low", { effort = "low", drawn = listed, from = OPUS })
	omp = { current_model = GLM, model_role = "smol", effort_configured = "auto", omp_session = "s", picks = true }
	tick()
	check("but one whose entry was drawn before that pick does not", #asked == 1 and notes[1] == "Level not set: the model changed in its pane", notes[1])
	begin()
	pick(63, "smol", { drawn = listed, picked = function() return { model = GLM, role = "smol", effort = "auto" } end })
	pick(63, "default", { drawn = listed })
	pick(63, "low", { effort = "low", drawn = listed, from = OPUS })
	omp = { current_model = GLM, model_role = "smol", effort_configured = "auto", omp_session = "s", picks = true }
	tick()
	check("nor does one for a pick that waited and that it replaced", #asked == 1 and #notes == 1)
	begin()
	pick(56, "smol", { drawn = listed, picked = function() return { model = GLM, role = "smol", effort = "auto" } end })
	pick(56, "low", { effort = "low", drawn = listed })
	omp = { current_model = "x/mine", model_role = "temporary", effort_configured = "high", omp_session = "s", picks = true }
	tick()
	check("and not to one that you took meanwhile", #asked == 1 and #sent == 0 and notes[1] == "Level not set: the model changed in its pane", notes[1])

	begin()
	omp = { model_role = "slow", effort_configured = "max", omp_session = "s", picks = true }
	pick(57, "low", { effort = "low", drawn = listed })
	check("with no model known now, omp still checks the one that the card showed", asked[1] == "-/low" and last.from_model == OPUS)
	begin({ picks = false })
	omp = { model_role = "slow", effort_configured = "max", omp_session = "s" }
	pick(58, "low", { effort = "low", drawn = listed })
	check("and no key goes", #sent == 0 and notes[1] == "Level not set: Simul does not know its model now: try again", notes[1])

	begin({ picks = false })
	pick(48, "default")
	check("an older extension gets the keys", #asked == 0 and sent[1] == "alt+p")
	begin()
	pick(49, "default", { pick = function() return nil end })
	check("one that takes picks gets no key when the pick cannot go", #sent == 0 and not busy(49) and RoleSwitch.shown(listed, 49) == listed
		and notes[1] == "Role not switched: Simul could not reach its omp: try again", notes[1])
	pick(49, "default", { pick = function() return nil, "its folder is moving" end })
	check("and the card says why", notes[2] == "Role not switched: its folder is moving", notes[2])
end

-- One list without the pane does not end a change on its way; a pane that
-- stays away ends it with a word.
for _, back in { true, false } do
	local here: any = { current_model = OPUS, model_role = "default", effort_configured = "low", omp_session = "s" }
	local agent: any = here
	local sent, notes, queue, clock = {}, {}, {}, 0
	RoleSwitch.start(if back then 931 else 932, "high", {
		roles = user, keys = keys, effort = "high", agent = function() return agent end,
		press = function(chord: string) table.insert(sent, chord); return true end,
		refuse = function(text: string) table.insert(notes, text) end,
		now = function() return clock end, after = function(_, fn: () -> ()) table.insert(queue, fn) end,
	} :: any)
	local function tick() local fn = table.remove(queue, 1); if fn then fn() end end
	agent = nil
	tick()
	if back then
		agent = here
		here.effort_configured = "medium"
		tick()
		check("a list without the pane leaves the change going", #sent == 2 and #notes == 0, notes[1])
	else
		clock = RoleSwitch.STEP_S + 1
		tick()
		check("a pane that stays away ends it, said", #queue == 0 and notes[1] == "Level not set: the agent left the list", notes[1])
	end
end

-- A pane Tern hibernated wakes first, and no press goes by what the list
-- showed before its omp is back.
do
	local agent: any
	local sent, notes, queue, late, clock, asked = {}, {}, {}, {}, 0, 0
	local function done(why: string?) RoleSwitch.answer("w" .. asked, why) end
	local function start(pane: number, target: string, extra: { [string]: any }?)
		agent = { sleep = "asleep", current_model = OPUS, model_role = "default", effort_configured = "high", omp_session = "a" }
		sent, notes, queue, late, clock = {}, {}, {}, {}, 0
		local deps: any = {
			roles = user, keys = keys, agent = function() return agent end,
			press = function(chord: string) table.insert(sent, chord); return true end,
			wake = function() asked += 1; return "w" .. asked end,
			refuse = function(text: string) table.insert(notes, text) end,
			now = function() return clock end,
			after = function(ms: number, fn: () -> ()) table.insert(if ms > 1000 then late else queue, fn) end,
		}
		for k, v in extra or {} do deps[k] = v end
		RoleSwitch.start(pane, target, deps)
	end
	local function tick(s: number?)
		clock += s or 0.3
		local fn = table.remove(queue, 1)
		if fn ~= nil then fn() end
	end
	start(31, "slow")
	check("a switch on a hibernated agent wakes it and presses nothing", #sent == 0 and asked == 1 and RoleSwitch.waking(31) and busy(31))
	done(nil)
	tick()
	check("the list from before the wake moves nothing", #sent == 0 and RoleSwitch.waking(31))
	agent = {}
	tick()
	check("nor does an awake agent whose feed is not in yet", #sent == 0 and RoleSwitch.waking(31))
	agent = { current_model = GLM, model_role = "smol", omp_session = "a" }
	tick()
	check("the first press goes by the live feed", #sent == 1 and sent[1] == "alt+p" and not RoleSwitch.waking(31), table.concat(sent, " "))
	agent = { current_model = OPUS, model_role = "slow", omp_session = "a" }
	tick()
	check("the switch ends on the role", not busy(31) and #sent == 1 and #notes == 0)

	start(32, "low", { effort = "low" })
	done(nil)
	agent = { current_model = OPUS, model_role = "default", effort_configured = "low", omp_session = "a" }
	tick()
	check("an agent that wakes on the level needs no press", #sent == 0 and #notes == 0 and not busy(32))

	-- A hibernated session can have no role in the list.
	start(37, "low", { effort = "low" })
	agent.model_role = nil
	done(nil)
	agent = { current_model = GLM, model_role = "smol", effort_configured = "high", omp_session = "a" }
	tick()
	local to = RoleSwitch.pending(agent, 37) :: any
	check("the pick then stands on what the agent woke on", to.model == GLM and to.role == "smol" and to.configured == "low", tostring(to.role))

	start(33, "slow")
	done("the agent did not wake: Session file was moved or deleted")
	check("a wake that fails ends the switch, with why", notes[1] == "Role not switched: the agent did not wake: Session file was moved or deleted" and #sent == 0
		and not busy(33) and not RoleSwitch.waking(33), notes[1])
	start(33, "low", { effort = "low" })
	done(nil)
	agent = {}
	tick()
	tick(RoleSwitch.STEP_S + 1)
	check("an omp that never reports ends it too", string.find(notes[1] or "", "^Level not set: ") ~= nil and #sent == 0 and not busy(33), notes[1])
	start(33, "slow", { wake = function() return nil end })
	check("a wake that cannot go leaves no switch behind", not busy(33) and not RoleSwitch.waking(33))

	-- The roster that asked can go before it reads the answer.
	start(33, "slow")
	late[1]()
	check("a wake with no answer ends the switch in time", notes[1] == "Role not switched: the agent did not wake in time" and not busy(33) and not RoleSwitch.waking(33), notes[1])
	done(nil)
	check("and its late answer starts nothing", #queue == 0 and #sent == 0 and not busy(33))
	start(33, "slow")
	done(nil)
	agent = { current_model = OPUS, model_role = "default", omp_session = "b" }
	tick()
	late[1]()
	check("another session opened in the pane meanwhile gets no press", #sent == 0 and #notes == 1 and notes[1] == "Role not switched: its session changed" and not busy(33), notes[1])
	-- Between two presses too: the first moved the role, then a /resume.
	start(34, "slow")
	done(nil)
	agent = { current_model = GLM, model_role = "default", omp_session = "a" }
	tick()
	local first = #sent
	agent = { current_model = GLM, model_role = "smol", omp_session = "b" }
	tick()
	check("a session opened between two presses gets no press", first == 1 and #sent == 1 and notes[1] == "Role not switched: its session changed" and not busy(34), first .. " " .. #sent .. " " .. tostring(notes[1]))
	-- The old feed goes before the pane's new session is known.
	start(36, "slow")
	done(nil)
	agent = { current_model = GLM, model_role = "default", omp_session = "a" }
	tick()
	agent = { omp_session = "a" }
	tick()
	check("a feed that ends between two presses gets no press", #sent == 1 and busy(36), tostring(#sent))
	tick(RoleSwitch.STEP_S + 1)
	check("and the switch ends in time", #sent == 1 and notes[1] == "Could not confirm the role switch" and not busy(36), notes[1])
	local before = asked
	start(35, "slow", { agent = function() return { sleep = "asleep", current_model = OPUS, model_role = "default" } end })
	check("an agent whose session is not known does not wake for a switch", asked == before and #sent == 0 and #notes == 1 and not busy(35) and not RoleSwitch.waking(35), notes[1])
end

-- The steps: one press, then wait for the feed to show the change.
do
	local agent = { current_model = OPUS, model_role = "slow", cycle_role = "fallback" :: string? }
	local sent, notes, queue, clock = {}, {}, {}, 0
	local function deps(): RoleSwitch.Deps
		return {
			roles = user, keys = OmpKeys.DEFAULTS,
			agent = function() return agent end,
			press = function(chord: string) table.insert(sent, chord); return true end,
			refuse = function(text: string) table.insert(notes, text) end,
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
	check("an unconfirmed press stops with a notice", #sent == before and #notes == 1, table.concat(notes, "; "))
end

-- An omp started with `--model <fable>`: omp's cycle is smol, default (fable),
-- slow (probed 2026-11-27, omp 19.2.1). A fake omp answers each press by that
-- cycle and shows it in the agent; `overrides` is what its feed says.
do
	local FABLE = "anthropic/claude-fable-5-2"
	local cycle = { { GLM, "smol" }, { FABLE, "default" }, { OPUS, "slow" } }
	local function run(target: string, overrides: { [string]: string }?): ({ string }, { string }, any)
		local at = 2
		local agent: any = { current_model = FABLE, model_role = "default", role_overrides = overrides }
		local sent, notes, queue = {}, {}, {}
		RoleSwitch.start(30, target, {
			roles = user, keys = keys,
			agent = function() return agent end,
			press = function(chord: string)
				table.insert(sent, chord)
				at = (at - 1 + (if chord == "ctrl+p" then 1 else -1)) % #cycle + 1
				agent = { current_model = cycle[at][1], model_role = cycle[at][2], role_overrides = overrides }
				return true
			end,
			refuse = function(text: string) table.insert(notes, text) end,
			now = function() return 0 end,
			after = function(_ms: number, fn: () -> ()) table.insert(queue, fn) end,
		})
		while #queue > 0 do (table.remove(queue, 1) :: () -> ())() end
		return sent, notes, agent
	end
	local sent, notes, agent = run("slow", { default = FABLE })
	check("with the feed's overrides, slow is one Ctrl+P", table.concat(sent, " ") == "ctrl+p" and #notes == 0 and agent.model_role == "slow", table.concat(sent, " "))
	sent, notes = run("default", { default = FABLE })
	check("with the feed's overrides, fable is already default: nothing to press", #sent == 0 and #notes == 0)
	-- An older feed writer: Simul plans with default = opus. The second press
	-- brings the session back where it began, and the switch stops there.
	sent, notes, agent = run("default", nil)
	check("a cycle Simul does not know stops when a state comes back",
		table.concat(sent, " ") == "ctrl+p alt+p" and #notes == 1 and agent.current_model == FABLE, table.concat(sent, " ") .. " | " .. table.concat(notes, "; "))
	check("the context line names the session's own default model", ModelRole.identity(user, { default = FABLE }, FABLE, "default", "high", "auto") == "claude-fable-5-2:high(auto)"
		and ModelRole.identity(user, nil, FABLE, "default", "high", nil) == "claude-fable-5-2:high")
	check("no overrides keep the global table itself", ModelRole.session_roles(user, {}) == user and ModelRole.session_roles(user, nil) == user)
	check("a selector list runs its first model", (ModelRole.session_roles(user, { slow = "a/b:max,c/d" }) :: any).slow == "a/b:max")
end

-- A switch to the role the session is on puts its own level back with omp's
-- thinking chord (user, 2026-11-28). A fake omp cycles off, auto, then the
-- model's levels from the level the session is set to (omp 19.2.1
-- `cycleThinkingLevel`), and its feed shows the step.
do
	-- `opts.level`: the menu's entry (deps.level); `opts.keys`: the agent's
	-- own chords in its feed; `opts.user`: what you do after the press with
	-- that number (a Ctrl+P, a /resume).
	local function run(levels: { string }, from: string, target: string, configured: string?, opts: { level: boolean?, effort: string?, keys: any?, user: { [number]: any }? }?): ({ string }, { string }, any)
		local o = opts or { level = true }
		local agent: any = { current_model = OPUS, model_role = "slow", effort = from, effort_configured = configured, omp_keys = o.keys, session_file = "/s.jsonl" }
		local sent, notes, queue = {}, {}, {}
		RoleSwitch.start(40, target, {
			roles = user, keys = keys, level = o.level, effort = o.effort,
			agent = function() return agent end,
			press = function(chord: string)
				table.insert(sent, chord)
				if chord == (if o.keys ~= nil then o.keys.thinking[1] else "shift+tab") then
					local at = table.find(levels, agent.effort_configured) or 0
					local nxt = levels[at % #levels + 1]
					agent = { current_model = OPUS, model_role = "slow", effort = nxt, effort_configured = nxt, omp_keys = o.keys, session_file = "/s.jsonl" }
				end
				local user = if o.user ~= nil then o.user[#sent] else nil
				if user ~= nil then agent = user end
				return true
			end,
			refuse = function(text: string) table.insert(notes, text) end,
			now = function() return 0 end,
			after = function(_ms: number, fn: () -> ()) table.insert(queue, fn) end,
		})
		while #queue > 0 do (table.remove(queue, 1) :: () -> ())() end
		return sent, notes, agent
	end
	local opus = { "off", "auto", "low", "medium", "high", "xhigh", "max" }
	local sent, notes, agent = run(opus, "off", "slow", "off")
	check("slow at off: Shift+Tab until max, no model-cycle press", #sent == 6 and sent[1] == "shift+tab" and #notes == 0 and agent.effort_configured == "max",
		table.concat(sent, " ") .. " | " .. table.concat(notes, "; "))
	sent, notes = run(opus, "max", "slow", "max")
	check("on the role at its level: nothing to press", #sent == 0 and #notes == 0)
	sent, notes = run({ "off", "auto", "low", "high" }, "low", "slow", "low")
	check("a model whose cycle lacks the level stops when a level comes back", #sent == 4 and #notes == 1 and string.find(notes[1], "did not reach max", 1, true) ~= nil,
		table.concat(sent, " ") .. " | " .. table.concat(notes, "; "))
	sent, notes = run(opus, "high", "slow", nil)
	check("a feed that does not say what the session is set to: nothing to press", #sent == 0 and #notes == 0)
	sent, notes = run(opus, "off", "slow", "off", {})
	check("a switch that only needs the role (a cold choice's) leaves the level alone", #sent == 0 and #notes == 0)
	sent, notes = run(opus, "off", "slow", "off", { level = true, user = { [2] = { current_model = GLM, model_role = "smol", effort = "high", effort_configured = "auto", session_file = "/s.jsonl" } } })
	check("a Ctrl+P of yours during the thinking presses stops the switch, with no model-cycle press", table.concat(sent, " ") == "shift+tab shift+tab" and #notes == 0,
		table.concat(sent, " ") .. " | " .. table.concat(notes, "; "))
	sent, notes = run(opus, "off", "slow", "off", { level = true, user = { [1] = { current_model = OPUS, model_role = "slow", effort = "high", effort_configured = "auto", session_file = "/other.jsonl" } } })
	check("a /resume during the thinking presses stops the switch, also at the level the press left", #sent == 1 and #notes == 0, table.concat(sent, " "))
	sent, notes = run(opus, "off", "smol", "off", { level = true })
	check("the entry for a role the session left since the menu opened presses nothing and says why", #sent == 0 and #notes == 1
		and string.find(notes[1], "no longer on smol", 1, true) ~= nil, table.concat(notes, "; "))
	sent, notes = run(opus, "off", "slow", "off", { level = true, keys = { model_next = { "ctrl+p" }, model_prev = { "alt+p" }, thinking = { "ctrl+t" } } })
	check("the agent's own thinking chord from its feed", #sent == 6 and sent[1] == "ctrl+t", table.concat(sent, " "))
	-- The menu's Effort entries (`effort-set`): any level, whatever the role.
	sent, notes, agent = run(opus, "off", "low", "off", { effort = "low" })
	check("an Effort entry presses Shift+Tab until the level, no model-cycle press", table.concat(sent, " ") == "shift+tab shift+tab" and #notes == 0 and agent.effort_configured == "low",
		table.concat(sent, " ") .. " | " .. table.concat(notes, "; "))
	sent, notes = run(opus, "high", "high", "high", { effort = "high" })
	check("an Effort entry for the level the session is set to presses nothing", #sent == 0 and #notes == 0)
	sent, notes = run({ "off", "auto", "low", "high" }, "low", "xhigh", "low", { effort = "xhigh" })
	check("a level the model lacks: the presses stop with a reason", #sent == 4 and #notes == 1 and string.find(notes[1], "did not reach xhigh", 1, true) ~= nil,
		table.concat(sent, " ") .. " | " .. table.concat(notes, "; "))
	check("the gap is the role's own level, only when the session runs another",
		RoleSwitch.level_gap(user, "slow", "off") == "max" and RoleSwitch.level_gap(user, "slow", "max") == nil
			and RoleSwitch.level_gap(user, "default", "high") == nil and RoleSwitch.level_gap(user, "smol", "high") == "auto")
end

do
	local here: any = { sleep = "asleep", current_model = OPUS, model_role = "default", effort_configured = "low", omp_session = "s" }
	local agent: any = here
	local sent, queue = {}, {}
	RoleSwitch.start(933, "high", {
		roles = user, keys = keys, effort = "high", agent = function() return agent end,
		press = function(chord: string) table.insert(sent, chord); return true end,
		wake = function() return "w933" end, refuse = function() end,
		now = function() return 0 end, after = function(ms: number, fn: () -> ()) if ms <= 1000 then table.insert(queue, fn) end end,
	} :: any)
	agent = nil
	RoleSwitch.answer("w933", nil)
	agent, here.sleep = here, nil
	for _, fn in table.clone(queue) do fn() end
	check("a list without the pane while it wakes leaves the change going", #sent == 1, tostring(#sent))
end

-- omp's own feed shows the wake before the window's answer and the list do.
do
	local agent: any
	local sent, notes, wants, queue, result, clock = {}, {}, {}, {}, nil :: any, 0
	local function start(pane: number, row: any?)
		agent = row or { pane = pane, sleep = "asleep", current_model = OPUS, model_role = "default", effort_configured = "high", omp_session = "s", picks = true, role_overrides = { slow = GLM } }
		sent, notes, wants, queue, result, clock = {}, {}, {}, {}, nil, 0
		RoleSwitch.start(pane, "low", {
			roles = user, keys = keys, effort = "low", agent = function() return agent end,
			press = function(chord: string) table.insert(sent, chord); return true end,
			pick = function(want: any) table.insert(wants, want); return "p" end, picked = function() return result end,
			wake = function() return "e" .. pane end, refuse = function(text: string) table.insert(notes, text) end,
			now = function() return clock end, after = function(ms: number, fn: () -> ()) if ms <= 1000 then table.insert(queue, fn) end end,
		} :: any)
	end
	local function tick()
		local due = queue
		queue = {}
		for _, fn in due do fn() end
	end
	check("no wake is asked for at first", RoleSwitch.woken(940) == nil)
	start(940)
	tick()
	check("a pick waits while the agent sleeps", #wants == 0 and RoleSwitch.waking(940) and RoleSwitch.woken(940) ~= nil)
	local asleep = agent
	agent = { pane = 940, current_model = OPUS, model_role = "default", effort_configured = "high", omp_session = "s", picks = true, role_overrides = { slow = GLM } }
	tick()
	check("and goes as soon as omp is back, before the window's answer", #wants == 1 and not RoleSwitch.waking(940))
	RoleSwitch.answer("e940", "the agent did not wake")
	check("that answer then changes nothing", #wants == 1 and #notes == 0 and RoleSwitch.busy(940))
	result = { model = OPUS, role = "default", effort = "low" }
	tick()
	check("it ends on omp's word", not RoleSwitch.busy(940) and #notes == 0 and #sent == 0)
	check("a list that still shows the sleep keeps the pick", RoleSwitch.shown(asleep, 940).effort_configured == "low")
	;(RoleSwitch.pending(asleep, 940) :: any).till = os.time() - 1
	check("also when it takes longer than a list of an awake agent", RoleSwitch.pending(asleep, 940) ~= nil)
	local partial = { pane = 940, omp_session = "s" }
	local drawn = RoleSwitch.shown(partial, 940)
	check("the first list after it lacks the model, the role and the session's own roles", drawn.current_model == OPUS and drawn.model_role == "default" and drawn.role_overrides.slow == GLM)
	asleep.role_overrides = { slow = OPUS }
	check("the card takes the roles that omp woke with", RoleSwitch.shown(asleep, 940).role_overrides.slow == GLM)
	RoleSwitch.listed({ asleep, partial })
	check("neither list ends the wake", RoleSwitch.woken(940) ~= nil)
	RoleSwitch.listed({ agent })
	check("one with a model does: a later sleep is another one", RoleSwitch.woken(940) == nil and RoleSwitch.pending(asleep, 940) == nil)

	start(941)
	agent = { pane = 941, current_model = OPUS, model_role = "default", effort_configured = "high", omp_session = "s" }
	tick()
	check("an omp that takes no picks waits for the window's answer", #wants == 0 and #sent == 0 and RoleSwitch.waking(941))
	RoleSwitch.answer("e941", nil)
	tick()
	check("and then gets the keys", #sent == 1 and #wants == 0)

	start(942)
	RoleSwitch.answer("e942", "Session file was moved")
	agent = { pane = 942, current_model = OPUS, model_role = "default", effort_configured = "high", omp_session = "s", picks = true }
	tick()
	check("a wake that failed sends no pick later", #wants == 0 and #notes == 1 and not RoleSwitch.busy(942))
	start(944, { pane = 944, state = "idle", omp_session = "s" })
	check("an agent that sleeps before the list shows it wakes first, with no key", RoleSwitch.waking(944) and #sent == 0)
	agent = { pane = 944, current_model = OPUS, model_role = "default", effort_configured = "high", omp_session = "s", picks = true }
	tick()
	check("and then gets the pick", #wants == 1 and #sent == 0)
	start(945, { pane = 945, state = "idle", omp_session = "s", omp = { bare = true } })
	check("an omp without Simul's extension gets the key at once", #sent == 1 and not RoleSwitch.waking(945))
	start(947, { pane = 947, state = "working", omp_session = "s" })
	check("a working agent does not sleep: the key goes at once", #sent == 1 and not RoleSwitch.waking(947))
	start(946, { pane = 946, state = "idle", omp_session = "s" })
	RoleSwitch.answer("e946", nil)
	clock = RoleSwitch.STEP_S + 1
	tick()
	check("one that was awake, with no feed, gets it after the wait", #sent == 1 and #notes == 0 and not RoleSwitch.waking(946), notes[1])
	start(943)
	agent = { pane = 943, current_model = OPUS, model_role = "default", effort_configured = "high", omp_session = "other", picks = true }
	tick()
	check("nor does another session in the pane get it", #wants == 0)
	RoleSwitch.answer("e943", "closed")
end

T.done()
