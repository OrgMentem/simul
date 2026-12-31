--!strict
-- Run with: luau tests/compact_sheet.test.luau
-- The compaction sheet (lib/compact_sheet.luau): which command its one
-- Summary choice runs and the reply field's text as its focus; the verdict
-- and its button in each moment; the choices a model offers, their numbers
-- and their acts; the ⓘ's panel; its place, and how it closes.
local Sheet = require("../lib/compact_sheet")
local Reply = require("../lib/reply")
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local T = require("./helpers/check")
local check = T.check

local NOW = os.time()

local function agent(extra: { [string]: any }?): any
	local a: any = { pane = 4, lane = "idle", state = "idle", since = NOW - 600, title = "agent", project = "p", cwd = "/work/p",
		omp = { version = "19.5.1" }, omp_session = "s4", model_key = "anthropic/claude-opus-5-5", context = 0.2, context_tokens = 200000,
		cache = { tone = "warm", deadline = NOW + 1200, ttl = 3600 } }
	for k, v in extra or {} do a[k] = v end
	return a
end

-- The roster's acts for one Summary tap on `a`, as `act=value`.
local function summary(a: any, typed: string?): ({ string }, any)
	local ui: any = { drafts = {} }
	if typed ~= nil then Reply.replace(Reply.draft(ui, a, NOW), typed) end
	local ran: { string } = {}
	Sheet.act({ ui = ui, list = { agents = { a } } }, "compact-go", "4:summary", function(act: string, value: string?) table.insert(ran, act .. "=" .. (value or "")) end)
	return ran, ui
end

do
	-- One Summary row; Simul picks omp's command from the facts.
	check("warm with server compaction: /compact remote", table.concat(summary(agent()), " ") == "cmd=4:compact remote")
	check("working: /handoff, beside the turn", table.concat(summary(agent({ state = "working" })), " ") == "cmd=4:handoff")
	check("warm with no server compaction: /handoff, on the cached context",
		table.concat(summary(agent({ model_key = "zai/glm-5" })), " ") == "cmd=4:handoff"
			and table.concat(summary(agent({ compact_server = false })), " ") == "cmd=4:handoff")
	local cold = { tone = "cold", ttl = 3600, deadline = NOW - 60 }
	check("cold with no server compaction: /compact remote, which omp turns into its local summary",
		table.concat(summary(agent({ model_key = "zai/glm-5", cache = cold })), " ") == "cmd=4:compact remote")
	check("omp's own answer beats the provider's: no server for an Anthropic model", table.concat(summary(agent({ compact_server = false, cache = cold })), " ") == "cmd=4:compact remote")
	local ran, ui = summary(agent(), "keep the parser notes")
	check("the reply field's text goes with it as the focus", table.concat(ran, " ") == "send=4" and ui.drafts["4"].buf.text == "/compact remote keep the parser notes")
	local asked, asked_ui = summary(agent({ state = "waiting_input" }), "Other: use the staging bucket")
	check("on a dialog the field answers it: the summary takes no focus and leaves the field", table.concat(asked, " ") == "cmd=4:compact remote"
		and asked_ui.drafts["4"].buf.text == "Other: use the staging bucket")
	local flying: any = { drafts = {} }
	local busy = agent()
	local draft = Reply.draft(flying, busy, NOW)
	Reply.replace(draft, "the parser notes")
	draft.state, draft.id = "sending", "900.b1.1"
	local sent: { string } = {}
	Sheet.act({ ui = flying, list = { agents = { busy } } }, "compact-go", "4:summary", function(act: string, value: string?) table.insert(sent, act .. "=" .. (value or "")) end)
	check("a send in flight keeps its text: the summary takes no focus", table.concat(sent, " ") == "cmd=4:compact remote" and draft.buf.text == "the parser notes")
end

-- The sheet for `a` in `mode`, drawn as a pane of 120 columns. `more`: with
-- its other choices open; `extra`: more of the draw's context.
local function drawn(a: any, mode: string, more: boolean?, extra: { [string]: any }?): (any, any)
	local ui: any = { drafts = {}, settings_cols = 120, settings_rows = 40 }
	local roster = { ui = ui, list = { agents = { a } } }
	Sheet.act(roster, "compact-open", "4:" .. mode, function() end)
	if more then Sheet.act(roster, "compact-more", "4", function() end) end
	local ctx: any = { ui = ui, list = roster.list, now = NOW }
	for k, v in extra or {} do ctx[k] = v end
	return Sheet.layer(ctx, a), roster
end

local function text(node: any): string
	return if node ~= nil then Fake.text(node) else ""
end

local COLD = { tone = "cold", ttl = 3600, deadline = NOW - 60 }

do
	-- Before your message on a cold card: omp's own plan for this agent marks the default.
	local a = agent({ cache = COLD, context_tokens = 410000, cold_plan = { "shake" } })
	local closed, roster = drawn(a, "send")
	check("the sheet opens with its verdict and no rows: omp's own step, against sending as is", closed ~= nil
		and string.find(text(closed), "omp runs Shake first: ≈172K, not 410K.", 1, true) ~= nil
		and string.find(text(closed), "Runs before your next message", 1, true) ~= nil
		and #Fake.by_class(closed, "cpx-row") == 0 and Fake.by_key(closed, "go") == nil, text(closed))
	check("Other choices opens the rows", Fake.act(Fake.by_key(closed, "more")) == "compact-more=4")
	Sheet.act(roster, "compact-more", "4", function() end)
	local layer = Sheet.layer({ ui = roster.ui, list = roster.list, now = NOW }, a)
	local shake = if layer ~= nil then Fake.by_key(layer, "r-shake") else nil
	check("the agent's own cold step is omp's default, picked, and a tap on it clears a pick", shake ~= nil
		and string.find(Fake.text(shake), "omp default", 1, true) ~= nil and Fake.has_class(shake, "is-on") and Fake.act(shake) == "compact-pick=4:default"
		and Fake.act(Fake.by_key(layer, "r-none")) == "compact-pick=4:none")
	Sheet.act(roster, "compact-more", "4", function() end)
	check("the same tap hides them again", #Fake.by_class(Sheet.layer({ ui = roster.ui, list = roster.list, now = NOW }, a), "cpx-row") == 0)
	Sheet.act(roster, "compact-more", "4", function() end)
	Sheet.act(roster, "compact-close", "4", function() end)
	Sheet.act(roster, "compact-open", "4:send", function() end)
	check("a sheet opened again starts closed", #Fake.by_class(Sheet.layer({ ui = roster.ui, list = roster.list, now = NOW }, a), "cpx-row") == 0)
	local ui: any = roster.ui
	local line = Sheet.line({ ui = ui, list = roster.list, now = NOW }, a, { p = { role = "ar.context", title = "Cold · next send 410K tokens" } })
	check("the line's tip keeps its price", line.p.title == "Cold · next send 410K tokens", line.p.title)
	local asking = table.clone(a)
	asking.state = "waiting_input"
	local plain = Sheet.line({ ui = ui, list = roster.list, now = NOW }, asking, { p = { role = "ar.context", title = "41%" } })
	check("an agent that waits for an answer promises nothing before a send", plain.p.total == nil and plain.p.title == "41%")
	check("the context line names it", line.p.total == "before send: shake")
	local none = agent({ cache = COLD, context_tokens = 410000, cold_plan = {} })
	local plain = Sheet.line({ ui = ui, list = { agents = { none } }, now = NOW }, none, { p = { role = "ar.context", total = "cold 410K" } })
	check("an agent omp does not compact keeps its note", plain.p.total == "cold 410K")
	local unsized = agent()
	unsized.context, unsized.context_tokens = nil, nil
	local blank = drawn(unsized, "now", true)
	check("with no size from the feed the sheet says so and still offers its rows, with no size", blank ~= nil and Fake.by_key(blank, "r-summary") ~= nil
		and string.find(text(blank), "The context's size is not known.", 1, true) ~= nil and string.match(text(blank), "%dK") == nil, text(blank))
	-- A saved pick that the card no longer offers still stands for the send
	-- (lib/v_cold.luau V.hold runs it): the sheet says so, never "as is".
	local picker = agent({ cache = COLD, context_tokens = 410000, cold_plan = { "shake" } })
	local pick_ui: any = { drafts = {}, settings_cols = 120, settings_rows = 40 }
	local pick_roster = { ui = pick_ui, list = { agents = { picker } } }
	require("../lib/v_cold").act(pick_roster, "cold-pick", "4:spotlight", function() end)
	picker.spotlight = false
	Sheet.act(pick_roster, "compact-open", "4:send", function() end)
	Sheet.act(pick_roster, "compact-more", "4", function() end)
	local stale = Sheet.layer({ ui = pick_ui, list = pick_roster.list, now = NOW }, picker)
	local kept = if stale ~= nil then Fake.by_key(stale, "r-spotlight") else nil
	check("a saved pick that is no longer offered is still the verdict and the lit choice", kept ~= nil and Fake.has_class(kept, "is-on")
		and string.find(text(stale), "Spotlight runs first.", 1, true) ~= nil and string.find(text(stale), "Runs before your next message", 1, true) ~= nil
		and string.find(text(stale), "This send goes as it is", 1, true) == nil and not Fake.has_class(Fake.by_key(stale, "r-shake"), "is-on"), text(stale))
	-- The same pick after omp's idle summary came: a send ignores it there
	-- (V.hold), so it is no choice of the summary's sheet.
	picker.spotlight = nil
	picker.context, picker.context_tokens = 0.037, 37000
	picker.compaction = { id = "c9", method = "remote", reason = "idle", at = NOW - 3600, before = 369000, after = 37000, goals = {}, user_since = 0, undo = "ok" }
	Sheet.act(pick_roster, "compact-open", "4:send", function() end)
	Sheet.act(pick_roster, "compact-more", "4", function() end)
	local after_summary = Sheet.layer({ ui = pick_ui, list = pick_roster.list, now = NOW }, picker)
	check("a cold card's pick is no plan after omp's idle summary", after_summary ~= nil and Fake.by_key(after_summary, "r-spotlight") == nil
		and #Fake.by_class(after_summary, "cpx-row") == 3 and string.find(text(after_summary), "Keep omp's summary (369K → 37K).", 1, true) ~= nil
		and Fake.act(Fake.by_key(after_summary, "go")) == "compact-pick=4:keep", text(after_summary))
	local soft = drawn(agent({ cache = COLD, context_tokens = 410000, cold_plan = { "soft", "shake" } }), "send", true)
	local own = if soft ~= nil then Fake.by_key(soft, "r-soft") else nil
	check("omp's own step that is none of the sheet's is still the verdict, and a choice", own ~= nil
		and string.find(text(soft), "omp runs Soft compaction first.", 1, true) ~= nil and string.find(Fake.text(own), "omp default", 1, true) ~= nil
		and Fake.has_class(own, "is-on") and Fake.act(own) == "compact-pick=4:default", text(soft))
end

do
	local lost = { id = "o1", method = "remote", reason = "threshold", at = NOW - 60, before = 232000, after = 46000, goals = {}, user_since = 0, undo = "ok", reader = "openai-codex", unread = true }
	for _, mode in { "now", "send" } do
		local shown = text(drawn(agent({ cache = { tone = "cold", ttl = 3600, deadline = NOW - 60 }, context_tokens = 623000, compaction = lost }), mode, true))
		check(mode .. ": a summary that the model cannot read explains the size, and gives none of its own",
			string.find(shown, "This model cannot read the last summary, so omp sends it the original turns", 1, true) ~= nil
				and string.find(shown, "omp summarised it", 1, true) == nil and string.find(shown, "623K", 1, true) ~= nil, shown)
	end
end

do
	-- Compact context: the verdict, its button, and the rows a model can run.
	local a = agent({ cache = COLD })
	local closed, roster = drawn(a, "now")
	local go = if closed ~= nil then Fake.by_key(closed, "go") else nil
	check("a cold cache: the verdict and its button are the one with no model call", go ~= nil
		and string.find(text(closed), "Snapcompact leaves ≈98K of 200K.", 1, true) ~= nil and Fake.text(go) == "Run Snapcompact"
		and Fake.act(go) == "compact-go=4:snapcompact" and Fake.has_class(go, "is-primary"), text(closed))
	local overlay = if closed ~= nil then Fake.find(closed, function(n) return n.k == "overlay" end) else nil
	check("in the middle of the pane, closed by a tap outside", overlay ~= nil and overlay.p.anchor == "center" and overlay.p.modal == true
		and overlay.p.actions.outside == "compact-close=4")
	Sheet.act(roster, "compact-more", "4", function() end)
	local layer = Sheet.layer({ ui = roster.ui, list = roster.list, now = NOW }, a)
	local acts: { string } = {}
	for _, r in if layer ~= nil then Fake.by_class(layer, "cpx-row") else {} do table.insert(acts, Fake.act(r) or "") end
	local snap = if layer ~= nil then Fake.by_key(layer, "r-snapcompact") else nil
	check("the choices: the summary, the two with no model call, and leaving it as it is",
		table.concat(acts, " ") == "compact-go=4:summary compact-go=4:snapcompact compact-go=4:shake compact-close=4", table.concat(acts, " "))
	check("the recommendation has its badge, and a row's words are its title", snap ~= nil and string.find(Fake.text(snap), "Recommended", 1, true) ~= nil
		and snap.p.title == "Keeps all old turns, as images" and string.find(Fake.text(snap), "images", 1, true) == nil)
	check("the choices name what each kind keeps", string.find(text(layer), "Keeps every turn", 1, true) ~= nil and string.find(text(layer), "A summary", 1, true) ~= nil
		and string.find(text(layer), "Uses your message", 1, true) == nil)
	roster.ui.settings_cols = 40
	local phone = Sheet.layer({ ui = roster.ui, list = roster.list, now = NOW }, a)
	local drawer = if phone ~= nil then Fake.find(phone, function(n) return n.k == "overlay" end) else nil
	check("a centred card at the phone's size too: a Mac shares the view, and Tern makes it the phone's sheet",
		drawer ~= nil and drawer.p.anchor == "center" and drawer.p.side == nil)
	roster.ui.settings_cols = 120
	local text_only = agent({ model_images = false })
	local plain, plain_roster = drawn(text_only, "now", true)
	check("a model that takes no images gets no snapcompact row; on a warm cache the summary is recommended",
		plain ~= nil and Fake.by_key(plain, "r-snapcompact") == nil and Fake.by_key(plain, "r-shake") ~= nil
			and string.find(Fake.text(Fake.by_key(plain, "r-summary")), "Recommended", 1, true) ~= nil and Fake.act(Fake.by_key(plain, "go")) == "compact-go=4:summary")
	local pane: any = plain_roster
	_, pane.compact_drawn = Sheet.layer({ ui = plain_roster.ui, list = plain_roster.list, now = NOW }, text_only)
	check("Esc closes it", Sheet.key(plain_roster, { name = "escape" }, function() end)
		and Sheet.layer({ ui = plain_roster.ui, list = plain_roster.list, now = NOW }, text_only) == nil)
	Sheet.act(roster, "compact-open", "4:now", function() end)
	check("a sheet whose agent has gone closes", Sheet.layer({ ui = roster.ui, list = { agents = {} }, now = NOW }, nil) == nil
		and Sheet.layer({ ui = roster.ui, list = roster.list, now = NOW }, a) == nil)
	local ran: { string } = {}
	Sheet.act(roster, "compact-open", "4:now", function() end)
	Sheet.act(roster, "compact-go", "4:shake", function(act: string, value: string?) table.insert(ran, act .. "=" .. (value or "")) end)
	check("a row runs its command and closes the sheet", table.concat(ran, " ") == "cmd=4:compact shake"
		and Sheet.layer({ ui = roster.ui, list = roster.list, now = NOW }, a) == nil)
	local working = drawn(agent({ state = "working" }), "now")
	check("a working agent: the summary runs beside the turn", working ~= nil and string.find(text(working), "Summary runs beside the turn.", 1, true) ~= nil
		and string.find(text(working), "It leaves ≈47K.", 1, true) ~= nil and Fake.act(Fake.by_key(working, "go")) == "compact-go=4:summary", text(working))
end

do
	-- A 51K context on a cold cache after omp's remote summary of 349K (user,
	-- 2026-12-13): under omp's 64K target nothing gains much, and snapcompact
	-- on a summary never grows the context (dev/research/compaction-model).
	local summarised = { id = "c1", method = "remote", reason = "idle", at = NOW - 3600, before = 348948, after = 49953, goals = {}, user_since = 1, undo = "none" }
	local a = agent({ cache = COLD, context = 0.051, context_tokens = 51000, compaction = summarised })
	local closed = drawn(a, "now")
	local go = if closed ~= nil then Fake.by_key(closed, "go") else nil
	check("under omp's target after a summary: the verdict says so, and its button leaves it as it is", go ~= nil
		and string.find(text(closed), "51K is already small. No method gains much.", 1, true) ~= nil
		and string.find(text(closed), "omp summarised it: 349K → 50K.", 1, true) ~= nil
		and Fake.text(go) == "Leave as is" and Fake.act(go) == "compact-close=4" and not Fake.has_class(go, "is-primary"), text(closed))
	local layer = drawn(a, "now", true)
	local snap = if layer ~= nil then Fake.by_key(layer, "r-snapcompact") else nil
	local shake = if layer ~= nil then Fake.by_key(layer, "r-shake") else nil
	check("nothing is recommended there", string.find(text(layer), "Recommended", 1, true) == nil)
	check("under the target snapcompact shows no size, never growth, and says omp refuses a saving of nothing", snap ~= nil
		and string.find(snap.p.title, "omp refuses if that saves nothing", 1, true) ~= nil and string.match(Fake.text(snap), "%dK") == nil
		and Fake.act(snap) == "compact-go=4:snapcompact", text(snap))
	check("shake under the target drops only unused output", shake ~= nil and string.find(Fake.text(shake), "≈51K", 1, true) ~= nil
		and string.find(shake.p.title, "drops only unused output", 1, true) ~= nil)
	local small_summary = if layer ~= nil then Fake.by_key(layer, "r-summary") else nil
	check("a summary of a small context leaves about what is there, not a share of it", small_summary ~= nil
		and string.find(Fake.text(small_summary), "≈50K", 1, true) ~= nil, text(small_summary))
	local big = agent({ cache = COLD, context = 0.5, context_tokens = 500000, compaction = summarised })
	local over = drawn(big, "now", true)
	local big_snap = if over ~= nil then Fake.by_key(over, "r-snapcompact") else nil
	check("over the target after a summary: snapcompact shrinks the live context and is recommended, and a note names the summary", big_snap ~= nil
		and string.find(Fake.text(big_snap), "Recommended", 1, true) ~= nil and string.find(Fake.text(big_snap), "≈160K", 1, true) ~= nil
		and string.find(text(over), "omp summarised it: 349K → 50K", 1, true) ~= nil, text(over))
	-- Before your message on the same small card: Spotlight and Smolscan have nothing to do.
	local send = agent({ cache = COLD, context = 0.051, context_tokens = 51000, compaction = summarised, cold_plan = {} })
	local before = drawn(send, "send", true)
	local smol = if before ~= nil then Fake.by_key(before, "r-smolscan") else nil
	check("before a send under the target, Smolscan and Spotlight are off", smol ~= nil and smol.p.disabled == true and Fake.act(smol) == nil
		and smol.p.title == "Already under its 64K target" and Fake.by_key(before, "r-spotlight").p.disabled == true
		and Fake.by_key(before, "r-none") ~= nil and Fake.by_key(before, "r-none").p.disabled ~= true)
	check("and the verdict is to send it as it is", string.find(text(before), "Under omp's 64K target no method gains much.", 1, true) ~= nil
		and string.find(text(before), "This send goes as it is", 1, true) ~= nil and Fake.by_key(before, "alt") == nil, text(before))
end

do
	-- The numbers (lib/compact_estimate.luau) on the catalogue's rates: each
	-- cost runs through the next send.
	local opus = { name = "Opus", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } }
	local small = { name = "Small", window = 200000, cost = { input = 1, output = 5, cacheRead = 0.1, cacheWrite = 1.25 } }
	local compact = { settings = require("../lib/cold").settings(nil), catalog = { models = { ["anthropic/claude-opus-5-5"] = opus, ["anthropic/small"] = small } },
		roles = { default = "anthropic/claude-opus-5-5", smol = "anthropic/small:auto" } }
	local function rows(a: any, mode: string, ui_extra: { [string]: any }?): ({ [string]: string }, any)
		local ui: any = { drafts = {}, settings_cols = 120, settings_rows = 40 }
		for k, v in ui_extra or {} do ui[k] = v end
		local roster = { ui = ui, list = { agents = { a } } }
		Sheet.act(roster, "compact-open", "4:" .. mode, function() end)
		Sheet.act(roster, "compact-more", "4", function() end)
		local layer = Sheet.layer({ ui = ui, list = roster.list, now = NOW, compact = compact }, a)
		local out: { [string]: string } = { all = text(layer) }
		for _, r in if layer ~= nil then Fake.by_class(layer, "cpx-row") else {} do out[r.p.key] = Fake.text(r) end
		for _, key in { "go", "alt", "verdict", "about" } do
			local node = if layer ~= nil then Fake.by_key(layer, key) else nil
			if node ~= nil then out[key] = Fake.text(node) end
		end
		return out, layer
	end
	local function has(s: string?, ...: string): boolean
		for _, part in { ... } do if string.find(s or "", part, 1, true) == nil then return false end end
		return true
	end
	local warm = rows(agent({ context = 0.4, context_tokens = 400000 }), "now")
	check("a warm cache: leaving it costs a cache read; the summary's cost is a range, since its read can miss, and it pays back in turns",
		has(warm.verdict, "As is, the next send costs $0.08.", "Summary costs ≈$0.58–2.50 and pays back after ≈8 turns. Compact for room, not for cost."), warm.verdict)
	check("its button runs the summary, and names no cost: the verdict has it", warm.go == "Run Summary", warm.go)
	check("Compact context: every choice costs the send after it, at its measured share",
		has(warm["r-summary"], "≈50K", "≈$0.58–2.50") and has(warm["r-snapcompact"], "≈196K", "≈$1.57") and has(warm["r-shake"], "≈168K", "≈$1.34")
			and has(warm["r-asis"], "Leave as is", "400K", "$0.08") and not has(warm["r-asis"], "≈"), warm.all)
	local near = rows(agent({ context = 0.8, context_tokens = 800000 }), "now")
	check("near the window the summary is for room", has(near.verdict, "Near the window: Summary frees ≈750K.", "through the next send."), near.verdict)
	local timed = rows(agent({ context = 0.4, context_tokens = 400000, cache = { tone = "warm", deadline = NOW + 1200, ttl = 3600, compacts_at = NOW + 480, compacts_with = "remote" } }), "now")
	check("a note says when omp compacts it by itself", has(timed.verdict, "omp runs Server compaction itself in 8m"), timed.verdict)
	local focused = agent({ context = 0.4, context_tokens = 400000 })
	local focus_ui: any = { drafts = {}, settings_cols = 120, settings_rows = 40 }
	Reply.replace(Reply.draft(focus_ui, focused, NOW), "keep the parser notes")
	Sheet.act({ ui = focus_ui, list = { agents = { focused } } }, "compact-open", "4:now", function() end)
	check("a note names the reply field's text a summary takes as its focus",
		has(text(Sheet.layer({ ui = focus_ui, list = { agents = { focused } }, now = NOW, compact = compact }, focused)), "Focus for a summary: “keep the parser notes”"))
	do
		local own: any = focus_ui.drafts[tostring(focused.pane)]
		own.private = true
		local drawn = text(Sheet.layer({ ui = focus_ui, list = { agents = { focused } }, now = NOW, compact = compact }, focused))
		own.private = nil
		check("words typed for a console are no focus", not has(drawn, "keep the parser notes"))
	end
	local plan = { "smolscan", "snapcompact", "shake" }
	local send, send_layer = rows(agent({ cache = COLD, context = 0.4, context_tokens = 400000, cold_plan = plan }), "send")
	check("before your message: omp's own step against sending as is; Smolscan names the smol model and says its results vary",
		has(send.verdict, "omp runs Smolscan first: ≤$0.58, not $3.20.", "Your smol model, small, picks the turns your message needs. Results vary by model."), send.verdict)
	check("omp's default already stands: a tick, no button", has(send.all, "Runs before your next message") and send.go == nil and send.alt == nil)
	check("every price runs through the next send; Smolscan's numbers are ceilings", has(send["r-smolscan"], "omp default", "≤64K", "≤$0.58")
		and has(send["r-spotlight"], "≈64K", "≈$0.51") and has(send["r-snapcompact"], "≈196K", "≈$1.57") and has(send["r-shake"], "≈168K", "≈$1.34")
		and has(send["r-summary"], "≈50K", "≈$2.50") and not has(send["r-summary"], "–") and has(send["r-none"], "400K", "$3.20"), send.all)
	check("Simul never recommends a choice there: omp's default is the user's own order", not has(send.all, "Recommended"))
	check("the choices name the three kinds", has(send.all, "Keeps every turn", "Uses your message", "A summary", "context after", "cost to next reply"))
	check("the ⓘ is closed until asked for", send.about == nil and Fake.act(Fake.by_key(send_layer, "info")) == "info=compact")
	local about, about_layer = rows(agent({ cache = COLD, context = 0.4, context_tokens = 400000, cold_plan = plan }), "send", { info = "compact" })
	local chart = if about_layer ~= nil then Fake.find(about_layer, function(n) return n.k == "chart" end) else nil
	check("the ⓘ's panel plots every priced choice, cost against the context after", chart ~= nil and chart.p.kind == "scatter" and #chart.p.points == 6
		and chart.p.points[1].group == "Keeps every turn" and chart.p.points[6].group == "A summary"
		and (function()
			for _, p in chart.p.points do
				if p.label == "Smolscan" then return p.tag == "omp default" and math.abs(p.x - 0.576) < 1e-9 and p.y == 64 end
			end
			return false
		end)())
	check("and says what each kind keeps, and that Smolscan depends on the smol model",
		has(about.about, "About these choices", "≤ is a ceiling.", "Snapcompact keeps every old turn, as images.", "No model call.",
			"Smolscan asks your smol model (small) which turns your message needs.", "depends on that model.", "Summary puts a text of about 50K"), about.about)
	local local_only = rows(agent({ cache = COLD, context = 0.4, context_tokens = 400000, cold_plan = {}, compact_server = false }), "send")
	check("a cold card omp does not compact: as is, and the cheaper way with no model call gets the button",
		has(local_only.verdict, "As is, this send costs $3.20.", "Snapcompact first would cost ≈$1.57.") and has(local_only.all, "This send goes as it is")
			and local_only.alt == "Use Snapcompact", local_only.verdict .. " | " .. tostring(local_only.alt))
	check("with no server compaction the summary is omp's local one: the transcript as new text, 61K after",
		has(local_only["r-summary"], "≈61K", "≈$2.19"), local_only["r-summary"])
	-- A context over a model's long threshold: the summary leaves the long
	-- tier, so each size reads the cache at its own rate.
	local tiered = table.clone(opus)
	tiered.long = { inputThreshold = 200000, input = 8, output = 40, cacheRead = 0.4, cacheWrite = 10 }
	compact.catalog.models["anthropic/claude-opus-5-5"] = tiered
	local long = rows(agent({ context = 0.41, context_tokens = 410000 }), "now")
	compact.catalog.models["anthropic/claude-opus-5-5"] = opus
	check("the payback counts each context at its own cache-read rate", has(long.verdict, "As is, the next send costs $0.16.", "pays back after ≈4 turns"), long.verdict)
	local unpriced = drawn(agent({ context = 0.4, context_tokens = 400000 }), "now", true)
	check("a model with no price: sizes only, and the verdict says so", has(text(unpriced), "Summary leaves ≈50K of 400K.", "This model has no price, so Simul shows sizes only.", "—")
		and not has(text(unpriced), "$"), text(unpriced))
end

T.done()
