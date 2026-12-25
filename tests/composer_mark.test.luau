-- Run with: luau tests/composer_mark.test.luau
-- The reply field's mark (lib/composer_mark.luau): which state it shows, in
-- what tone and words, what a tap does, and when its note is open. Where it
-- sits on a card is view_agents.test.luau; a held cold send is
-- cold_controller.test.luau.
local Mark = require("../lib/composer_mark")
local Reply = require("../lib/reply")
local RoleSwitch = require("../lib/role_switch")
local TextEdit = require("../lib/textedit")
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local T = require("./helpers/check")
local check = T.check

local NOW = 1000
local NOW_MS = NOW * 1000
local PANE = 7
local RUNS = "Runs code: send again to run it"
local ROLE = "Role not switched: omp did not take the model-cycle key"
local PROGRESS = "Compacting context in the background…"
local STEP = { glyph = "shrink", label = "Snapcompact, then your message", id = "held-1" }

-- An idle agent with a plain, empty draft.
local function make(): (any, any, any)
	local agent: any = { pane = PANE, state = "idle", since = 1, cwd = "/fixture", session = 1, omp_session = "session" }
	local ctx: any = { ui = { drafts = {}, gen = "fixture", counter = 0 }, now = NOW, list = { agents = { agent } } }
	return ctx, agent, Reply.draft(ctx.ui, agent, NOW)
end

local function of(ctx: any, agent: any, draft: any, field: any?): any
	local o = field or {}
	return Mark.of(ctx, agent, draft, { filled = o.filled == true, chips = o.chips == true, step = o.step, rewind = o.rewind })
end

local function failed(draft: any, at: number)
	draft.state, draft.detail, draft.failed_at = "not_sent", "not sent: the agent changed", at
end

local function command(draft: any)
	draft.state, draft.sent_text, draft.detail = "confirming", "/handoff", PROGRESS
end

local function waits(ctx: any)
	ctx.ui.after_dialog = { [tostring(PANE)] = { act = "cmd", value = PANE .. ":compact", label = "Compact context", at = NOW } }
end

local function face_has(mark: any, pred: (any) -> boolean): boolean
	return Fake.find(mark.face, pred) ~= nil
end

local function icon(name: string): (any) -> boolean
	return function(mark)
		return face_has(mark, function(n) return n.k == "icon" and n.p.name == name end)
	end
end

local function spinner(mark: any): boolean
	return face_has(mark, function(n) return n.k == "spinner" end)
end

-- `act`: the mark's own, unless its kind has another.
local function shows(name: string, mark: any, tone: string, words: string, face: (any) -> boolean, act: string?)
	local ok = mark ~= nil and mark.tone == tone and mark.words == words and face(mark)
		and mark.act == (act or "mark=" .. PANE .. ":" .. mark.id) and string.match(mark.id, "^[%w%.%-:_]+$") ~= nil
	check(name, ok, mark and string.format("%s %s %q %s", mark.kind, mark.tone, mark.words, mark.act))
end

-- Each kind -------------------------------------------------------------------------

do
	local ctx, agent, draft = make()
	check("a plain draft has no mark", of(ctx, agent, draft) == nil)
	TextEdit.set(draft.buf, "run it")
	Reply.arm(draft, "run it", RUNS)
	shows("an armed gate is a warning with what the next send does", of(ctx, agent, draft, { filled = true }), "warn", RUNS, icon("warn"))
end

do
	local ctx, agent, draft = make()
	for _, state in { "not_sent", "not_delivered", "refused", "failed" } do
		failed(draft, NOW)
		draft.state = state
		shows("a send in state " .. state .. " is a failure with its cause", of(ctx, agent, draft), "bad", "Not sent: the agent changed", icon("x-circle"))
	end
	draft.detail = nil
	shows("a failure with no cause says the send did not go", of(ctx, agent, draft), "bad", "Not sent", icon("x-circle"))
end

do
	local ctx, agent, draft = make()
	draft.state = "unconfirmed"
	shows("an unconfirmed delivery is a warning, not a failure", of(ctx, agent, draft), "warn", "Delivery not confirmed", icon("warn"))
end

do
	local ctx, agent, draft = make()
	shows("a failed Undo of a rewind says why, and its tap keeps the rewind",
		of(ctx, agent, draft, { rewind = { words = "Not undone: the branch moved", bad = true, at = NOW } }),
		"bad", "Not undone: the branch moved", icon("x-circle"), "rwp-undo-drop=" .. PANE)
end

do
	local ctx, agent, draft = make()
	ctx.ui.role_refused = { pane = PANE, text = ROLE, at = NOW, seen = "" }
	shows("a refused role switch is a failure with why", of(ctx, agent, draft), "bad", ROLE, icon("x-circle"))
	ctx.ui.role_refused.pane = PANE + 1
	check("another pane's refused role is not shown", of(ctx, agent, draft) == nil)
end

do
	local ctx, agent, draft = make()
	agent.sleep = "asleep"
	check("a sleeping agent with nothing to send has no mark", of(ctx, agent, draft) == nil)
	draft.state, draft.sent_text = "sending", "go on"
	shows("a send to a sleeping agent says that the agent wakes", of(ctx, agent, draft), "wait", "Waking the agent", spinner)
end

do
	local ctx, agent, draft = make()
	agent.sleep = "asleep"
	local deps: any = {
		roles = {}, keys = {}, agent = function() return agent end, press = function() return true end,
		wake = function() return "wake-1" end, refuse = function() end, now = function() return NOW end, after = function() end,
	}
	RoleSwitch.start(PANE, "slow", deps)
	shows("a role switch that wakes its agent says so", of(ctx, agent, draft), "wait", "Waking the agent", spinner)
	RoleSwitch.answer("wake-1", "the agent did not wake")
	check("and stops once the wake ends", of(ctx, agent, draft) == nil)
end

do
	local ctx, agent, draft = make()
	shows("a held cold send on an empty field shows its step", of(ctx, agent, draft, { step = STEP }), "wait", STEP.label, icon("shrink"))
end

do
	local ctx, agent, draft = make()
	command(draft)
	shows("a command omp works on shows omp's progress", of(ctx, agent, draft), "wait", PROGRESS, spinner)
end

do
	local ctx, agent, draft = make()
	draft.state, draft.quick = "sending", 2
	shows("a quick reply with no chip on screen shows its send", of(ctx, agent, draft), "wait", "Sending", icon("send"))
	check("a quick reply whose chip is on screen needs no mark", of(ctx, agent, draft, { chips = true }) == nil)
end

do
	local ctx, agent, draft = make()
	draft.stopping = true
	shows("a stop with no text in the field shows on the mark", of(ctx, agent, draft), "wait", "Stopping its turn, then sending", icon("stop"))
end

do
	local ctx, agent, draft = make()
	for _, words in { "Rewinding", "Undoing the rewind" } do
		shows("a card rewind under way says `" .. words .. "`", of(ctx, agent, draft, { rewind = { words = words, bad = false } }), "wait", words, spinner)
	end
end

do
	local ctx, agent, draft = make()
	waits(ctx)
	local mark = of(ctx, agent, draft)
	shows("a command picked during a dialog says when it can send", mark, "wait", "Compact context when it can send", icon("clock"))
	check("and offers to drop it", mark.drop ~= nil and mark.drop.label == "Do not run it" and mark.drop.act == "after-dialog-drop=" .. PANE)
	agent.state = "working"
	shows("while the agent works it says after the turn", of(ctx, agent, draft), "wait", "Compact context after the turn", icon("clock"))
end

do
	local ctx, agent, draft = make()
	draft.state, draft.detail = "sent", "omp opened Models in its pane"
	shows("a sent command's words are information", of(ctx, agent, draft), "info", "omp opened Models in its pane", icon("info"))
	draft.detail = nil
	check("a plain sent leaves no mark", of(ctx, agent, draft) == nil)
end

-- Priority --------------------------------------------------------------------------

do
	local ctx, agent, draft = make()
	TextEdit.set(draft.buf, "run it")
	failed(draft, NOW - 60)
	Reply.arm(draft, "run it", RUNS)
	local mark = of(ctx, agent, draft, { filled = true })
	check("a gate your last press armed shows before an older failure", mark ~= nil and mark.words == RUNS, mark and mark.words)
end

do
	local ctx, agent, draft = make()
	failed(draft, NOW)
	local mark = of(ctx, agent, draft, { step = STEP })
	check("a failure shows before a step that runs", mark ~= nil and mark.tone == "bad", mark and mark.words)
	command(draft)
	ctx.ui.role_refused = { pane = PANE, text = ROLE, at = NOW, seen = "" }
	mark = of(ctx, agent, draft)
	check("a failure shows before a command that runs", mark ~= nil and mark.words == ROLE, mark and mark.words)
end

do
	local ctx, agent, draft = make()
	agent.sleep = "asleep"
	draft.state, draft.sent_text = "sending", "go on"
	local mark = of(ctx, agent, draft, { step = STEP })
	check("waking the agent shows before the step it waits to run", mark ~= nil and mark.words == "Waking the agent", mark and mark.words)
end

do
	local ctx, agent, draft = make()
	draft.state, draft.detail = "sent", "omp opened Models in its pane"
	waits(ctx)
	local mark = of(ctx, agent, draft)
	check("a command still to run shows before a sent command's words", mark ~= nil and mark.drop ~= nil, mark and mark.words)
end

-- A tap on a warning or a failure ends it ---------------------------------------------

do
	local ctx, agent, draft = make()
	TextEdit.set(draft.buf, "continue")
	failed(draft, NOW)
	Mark.tap(ctx.ui, PANE, of(ctx, agent, draft).id, NOW_MS)
	check("a tap on a failure leaves a plain draft with the text kept", draft.state == "draft" and draft.detail == nil
		and draft.buf.text == "continue" and of(ctx, agent, draft, { filled = true }) == nil)
end

do
	local ctx, agent, draft = make()
	TextEdit.set(draft.buf, "continue")
	draft.state = "unconfirmed"
	Mark.tap(ctx.ui, PANE, of(ctx, agent, draft).id, NOW_MS)
	check("a tap on an unconfirmed delivery hides it and keeps it unconfirmed, so the next send still asks",
		draft.state == "unconfirmed" and of(ctx, agent, draft, { filled = true }) == nil)
	Reply.action(ctx.ui, draft, 101, NOW)
	draft.state = "unconfirmed"
	check("a new send that is not confirmed shows its own warning", of(ctx, agent, draft) ~= nil)
end

do
	local ctx, agent, draft = make()
	TextEdit.set(draft.buf, "run it")
	Reply.arm(draft, "run it", RUNS)
	Mark.tap(ctx.ui, PANE, of(ctx, agent, draft, { filled = true }).id, NOW_MS)
	check("a tap on an armed gate takes the warning back", draft.armed == nil and draft.buf.text == "run it"
		and of(ctx, agent, draft, { filled = true }) == nil)
end

do
	local ctx, agent, draft = make()
	failed(draft, NOW - 10)
	local old = of(ctx, agent, draft).id
	failed(draft, NOW)
	Mark.tap(ctx.ui, PANE, old, NOW_MS)
	check("a tap on a button drawn for an earlier failure does nothing", of(ctx, agent, draft).id ~= old and draft.state == "not_sent")
end

do
	local ctx, agent, draft = make()
	ctx.ui.role_refused = { pane = PANE, text = ROLE, at = NOW, seen = "" }
	local id = of(ctx, agent, draft).id
	ctx.ui.role_refused.pane = PANE + 1
	Mark.tap(ctx.ui, PANE, id, NOW_MS)
	check("a tap clears no other pane's refused role", ctx.ui.role_refused ~= nil)
	ctx.ui.role_refused.pane = PANE
	Mark.tap(ctx.ui, PANE, id, NOW_MS)
	check("a tap clears its own pane's refused role", ctx.ui.role_refused == nil)
end

-- The note --------------------------------------------------------------------------

local function button_of(note: any): any
	return Fake.by_key(note, "b")
end

do
	local ctx, agent, draft = make()
	for _, case in {
		{ "bad", function() failed(draft, NOW) end },
		{ "warn", function() draft.state, draft.detail = "unconfirmed", nil end },
	} do
		case[2]()
		local mark = of(ctx, agent, draft)
		local note = Mark.note(mark, false)
		local body = note and button_of(note)
		check("the note of a " .. case[1] .. " mark is open, and a tap on it does what the mark does", mark.open and note ~= nil
			and Fake.has_class(note, "ar-reply-note") and body ~= nil and body.p.tag == "button" and Fake.has_class(body, "is-" .. case[1])
			and Fake.act(body) == mark.act and Fake.text(body) == mark.words)
	end
end

do
	local ctx, agent, draft = make()
	draft.state, draft.detail = "sent", "omp opened Models in its pane"
	local mark = of(ctx, agent, draft)
	check("the note of a waiting or information mark starts closed", not mark.open and Mark.note(mark, false) == nil)
	Mark.tap(ctx.ui, PANE, mark.id, NOW_MS)
	mark = of(ctx, agent, draft)
	check("a tap on the mark opens its note", mark.open and Fake.text(Mark.note(mark, false)) == "omp opened Models in its pane")
	Mark.tap(ctx.ui, PANE, mark.id, NOW_MS)
	mark = of(ctx, agent, draft)
	check("a second tap closes it", not mark.open and draft.state == "sent")
end

do
	local ctx, agent, draft = make()
	agent.sleep = "asleep"
	TextEdit.set(draft.buf, "go on")
	draft.state, draft.sent_text = "sending", "go on"
	local mark = of(ctx, agent, draft, { filled = true })
	check("a wake with text in the field opens its note at once", mark ~= nil and mark.open)
	Mark.tap(ctx.ui, PANE, mark.id, NOW_MS)
	check("and a tap closes it", not of(ctx, agent, draft, { filled = true }).open)
end

do
	local ctx, agent, draft = make()
	waits(ctx)
	Mark.tap(ctx.ui, PANE, of(ctx, agent, draft).id, NOW_MS)
	local note = Mark.note(of(ctx, agent, draft), false)
	local body = note and button_of(note)
	local drop = body and Fake.by_key(body, "drop")
	check("the note of a command still to run holds Do not run it", body ~= nil and body.p.tag == "div"
		and drop ~= nil and Fake.text(drop) == "Do not run it" and Fake.act(drop) == "after-dialog-drop=" .. PANE)

	local function overlays(typing: boolean): number
		return #Fake.all(Mark.note(of(ctx, agent, draft), typing), function(n) return n.k == "editor" end)
	end
	check("the note takes the keyboard's overlay only in a field in use", overlays(false) == 0 and overlays(true) > 0)
end

-- The arrow -------------------------------------------------------------------------

do
	local bad = {}
	for _, case in {
		{ "a send", "sending", nil, "send" },
		{ "a send omp holds", "queued", nil, "clock" },
		{ "a held steer", "confirming", "steer", "clock" },
		{ "a stop first", "draft", nil, "stop" },
	} do
		local ctx, agent, draft = make()
		TextEdit.set(draft.buf, "continue")
		draft.state, draft.mode = case[2], case[3]
		draft.stopping = if case[4] == "stop" then true else nil
		if not Mark.arrow(draft, true) or Mark.glyph(draft) ~= case[4] or of(ctx, agent, draft, { filled = true }) ~= nil then
			table.insert(bad, case[1])
		end
	end
	check("the arrow carries a send, a held one and a stop first, with no mark", #bad == 0, table.concat(bad, ", "))
end

do
	local ctx, agent, draft = make()
	TextEdit.set(draft.buf, "continue")
	check("the arrow carries a cold step, with no mark", of(ctx, agent, draft, { filled = true, step = STEP }) == nil)
	draft.state = "sending"
	check("the arrow carries nothing from an empty field", not Mark.arrow(draft, false))
	draft.quick = 2
	check("the arrow does not carry a quick reply", not Mark.arrow(draft, true))
end

do
	local ctx, agent, draft = make()
	command(draft)
	TextEdit.set(draft.buf, "next")
	local mark = of(ctx, agent, draft, { filled = true })
	check("a command omp works on keeps its mark, not the arrow, when you type", not Mark.arrow(draft, true)
		and mark ~= nil and mark.words == PROGRESS)
end

-- What a review of the marks found.
do
	local ctx, agent, draft = make()
	command(draft)
	waits(ctx)
	local mark = of(ctx, agent, draft)
	check("a command that waits keeps its way out while another command runs", mark ~= nil and mark.drop ~= nil, mark and mark.words)
end

do
	local ctx, agent, draft = make()
	failed(draft, NOW - 60)
	agent.sleep = "asleep"
	draft.resend = { going = "r1", record = "r1" }
	local mark = of(ctx, agent, draft, { filled = true })
	check("a wake shows over an older failure", mark ~= nil and mark.words == "Waking the agent", mark and mark.words)
end

do
	local ctx, agent, draft = make()
	TextEdit.set(draft.buf, "continue")
	failed(draft, NOW)
	check("nothing settles before a tap", not Mark.settling(draft, NOW_MS) and not Mark.settling(nil, NOW_MS))
	Mark.tap(ctx.ui, PANE, of(ctx, agent, draft, { filled = true }).id, NOW_MS)
	check("a tap that ends a mark holds the button that takes its place for a moment",
		Mark.settling(draft, NOW_MS + 100) and not Mark.settling(draft, NOW_MS + Reply.GUESS_TAP_MS))
end

do
	local bad = {}
	for _, hold in { "stopping", "after_turn" } do
		for _, old in { "not_sent", "failed", "unconfirmed" } do
			local ctx, agent, draft = make()
			TextEdit.set(draft.buf, "continue")
			failed(draft, NOW)
			draft.state, draft[hold] = old, true
			if of(ctx, agent, draft, { filled = true }) ~= nil or not Mark.arrow(draft, true) then table.insert(bad, hold .. " " .. old) end
		end
	end
	check("a text held to go again shows on the arrow, not its older failure", #bad == 0, table.concat(bad, ", "))
end

do
	local ctx, agent, draft = make()
	TextEdit.set(draft.buf, "continue")
	failed(draft, NOW)
	ctx.ui.role_refused = { pane = PANE, text = ROLE, at = NOW, seen = "" }
	Mark.tap(ctx.ui, PANE, of(ctx, agent, draft, { filled = true }).id, NOW_MS)
	local role = of(ctx, agent, draft, { filled = true })
	Mark.tap(ctx.ui, PANE, role.id, NOW_MS + 150)
	check("the second tap of a double tap does not end the next mark", role.words == ROLE and ctx.ui.role_refused ~= nil)
	Mark.tap(ctx.ui, PANE, role.id, NOW_MS + Reply.GUESS_TAP_MS)
	check("a later tap ends it", ctx.ui.role_refused == nil)
end

do
	local ctx, agent, draft = make()
	draft.dropped, draft.guesses = "Yes, go on", { "Yes, go on" }
	agent.sleep, draft.resend = "asleep", { going = "r1", record = "r1" }
	local mark = of(ctx, agent, draft)
	check("a wake says its words over an offered guess too", mark ~= nil and mark.words == "Waking the agent" and mark.open)
end

do
	local ctx, agent, draft = make()
	Mark.tap(ctx.ui, PANE, of(ctx, agent, draft, { step = STEP }).id, NOW_MS)
	check("a note you opened does not open for the next held send", of(ctx, agent, draft, { step = STEP }).open
		and not of(ctx, agent, draft, { step = { glyph = STEP.glyph, label = STEP.label, id = "held-2" } }).open)
end

do
	local ctx, agent, draft = make()
	agent.state = "working"
	draft.after_turn = true
	TextEdit.set(draft.buf, "/compact")
	check("a command held for the turn's end says omp refuses it", Mark.label(draft) == "omp refuses this while it works: it goes when this turn ends", Mark.label(draft))
	TextEdit.set(draft.buf, "please do not compact")
	check("edited to a message it says only when it goes", Mark.label(draft) == "It goes when this turn ends", Mark.label(draft))
end

T.done()
