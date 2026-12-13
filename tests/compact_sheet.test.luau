--!strict
-- Run with: luau tests/compact_sheet.test.luau
-- The compaction sheet (lib/compact_sheet.luau), Compact context: which
-- command its one Summary row runs, the reply field's text as its focus,
-- the rows a model offers, its place, and how it closes.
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

do
	-- Before your message on a cold card: omp's own plan for this agent marks the default.
	local a = agent({ cache = { tone = "cold", ttl = 3600, deadline = NOW - 60 }, context_tokens = 410000, cold_plan = { "shake" } })
	local ui: any = { drafts = {}, settings_cols = 120, settings_rows = 40 }
	local roster = { ui = ui, list = { agents = { a } } }
	Sheet.act(roster, "compact-open", "4:send", function() end)
	local layer = Sheet.layer({ ui = ui, list = roster.list, now = NOW }, a, "main.a4")
	local shake = if layer ~= nil then Fake.by_key(layer, "r-shake") else nil
	check("the agent's own cold step is omp's default, picked, and a tap on it clears a pick", shake ~= nil
		and string.find(Fake.text(shake), "omp default", 1, true) ~= nil and Fake.has_class(shake, "is-on") and Fake.act(shake) == "compact-pick=4:default"
		and Fake.act(Fake.by_key(layer, "r-none")) == "compact-pick=4:none")
	local line = Sheet.line({ ui = ui, list = roster.list, now = NOW }, a, { p = { role = "ar.context", title = "Cold · next send 410K tokens" } })
	check("the context line names it", line.p.total == "before send: shake" and line.p.actions.click == "compact-open=4:auto")
	local none = agent({ cache = { tone = "cold", ttl = 3600, deadline = NOW - 60 }, context_tokens = 410000, cold_plan = {} })
	local plain = Sheet.line({ ui = ui, list = { agents = { none } }, now = NOW }, none, { p = { role = "ar.context", total = "cold 410K" } })
	check("an agent omp does not compact keeps its note", plain.p.total == "cold 410K")
	local unsized = agent()
	unsized.context, unsized.context_tokens = nil, nil
	Sheet.act({ ui = ui, list = { agents = { unsized } } }, "compact-open", "4:now", function() end)
	local blank = Sheet.layer({ ui = ui, list = { agents = { unsized } }, now = NOW }, unsized, "main.a4")
	check("with no size from the feed the sheet still offers its rows, with no size", blank ~= nil and Fake.by_key(blank, "r-summary") ~= nil
		and string.find(Fake.text(blank), "Context size unknown", 1, true) ~= nil)
end

do
	-- The sheet: the groups, the rows the model can run, the act of each row.
	local a = agent({ cache = { tone = "cold", ttl = 3600, deadline = NOW - 60 } })
	local ui: any = { drafts = {}, settings_cols = 120, settings_rows = 40 }
	local roster = { ui = ui, list = { agents = { a } } }
	Sheet.act(roster, "compact-open", "4:now", function() end)
	local layer = Sheet.layer({ ui = ui, list = roster.list, now = NOW }, a, "main.a4")
	local rows = if layer ~= nil then Fake.by_class(layer, "cpx-row") else {}
	local acts: { string } = {}
	for _, r in rows do table.insert(acts, Fake.act(r) or "") end
	local snap = if layer ~= nil then Fake.by_key(layer, "r-snapcompact") else nil
	check("Compact context: the summary, then the two with no model call", table.concat(acts, " ") == "compact-go=4:summary compact-go=4:snapcompact compact-go=4:shake", table.concat(acts, " "))
	check("a cold cache recommends the one with no model call", snap ~= nil and string.find(Fake.text(snap), "Recommended", 1, true) ~= nil)
	local overlay = if layer ~= nil then Fake.find(layer, function(n) return n.k == "overlay" end) else nil
	check("above the open card's context line, closed by a tap outside", overlay ~= nil and type(overlay.p.anchor) == "table" and overlay.p.modal == true
		and overlay.p.actions.outside == "compact-close=4")
	ui.settings_cols = 40
	local phone = Sheet.layer({ ui = ui, list = roster.list, now = NOW }, a, "main.a4")
	local drawer = if phone ~= nil then Fake.find(phone, function(n) return n.k == "overlay" end) else nil
	check("a bottom drawer on a phone", drawer ~= nil and drawer.p.side == "bottom")
	local text_only = agent({ model_images = false })
	Sheet.act({ ui = ui, list = { agents = { text_only } } }, "compact-open", "4:now", function() end)
	local plain = Sheet.layer({ ui = ui, list = { agents = { text_only } }, now = NOW }, text_only, "main.a4")
	check("a model that takes no images gets no snapcompact row; on a warm cache the summary is recommended",
		plain ~= nil and Fake.by_key(plain, "r-snapcompact") == nil and Fake.by_key(plain, "r-shake") ~= nil
			and string.find(Fake.text(Fake.by_key(plain, "r-summary")), "Recommended", 1, true) ~= nil)
	check("Esc closes it", Sheet.key({ ui = ui, list = { agents = { text_only } } }, { name = "escape" }, function() end)
		and Sheet.layer({ ui = ui, list = { agents = { text_only } }, now = NOW }, text_only, "main.a4") == nil)
	Sheet.act(roster, "compact-open", "4:now", function() end)
	check("a sheet whose agent has gone closes", Sheet.layer({ ui = ui, list = { agents = {} }, now = NOW }, nil, nil) == nil
		and Sheet.layer({ ui = ui, list = roster.list, now = NOW }, a, "main.a4") == nil)
	local ran: { string } = {}
	Sheet.act(roster, "compact-open", "4:now", function() end)
	Sheet.act(roster, "compact-go", "4:shake", function(act: string, value: string?) table.insert(ran, act .. "=" .. (value or "")) end)
	check("a row runs its command and closes the sheet", table.concat(ran, " ") == "cmd=4:compact shake"
		and Sheet.layer({ ui = ui, list = roster.list, now = NOW }, a, "main.a4") == nil)
end

do
	-- A 51K context on a cold cache after omp's remote summary of 349K (user,
	-- 2026-12-13): under omp's 64K target nothing gains much, and snapcompact
	-- on a summary never grows the context (dev/research/compaction-model).
	local cold = { tone = "cold", ttl = 3600, deadline = NOW - 60 }
	local summarised = { id = "c1", method = "remote", reason = "idle", at = NOW - 3600, before = 348948, after = 49953, goals = {}, user_since = 1, undo = "none" }
	local a = agent({ cache = cold, context = 0.051, context_tokens = 51000, compaction = summarised })
	local ui: any = { drafts = {}, settings_cols = 120, settings_rows = 40 }
	local roster = { ui = ui, list = { agents = { a } } }
	Sheet.act(roster, "compact-open", "4:now", function() end)
	local layer = Sheet.layer({ ui = ui, list = roster.list, now = NOW }, a, "main.a4")
	local text = if layer ~= nil then Fake.text(layer) else ""
	local snap = if layer ~= nil then Fake.by_key(layer, "r-snapcompact") else nil
	local shake = if layer ~= nil then Fake.by_key(layer, "r-shake") else nil
	check("under omp's target after a summary: no recommendation, and the sheet says why", layer ~= nil
		and string.find(text, "Recommended", 1, true) == nil and string.find(text, "omp summarised it: 349K → 50K", 1, true) ~= nil
		and string.find(text, "Already under omp's 64K target", 1, true) ~= nil, text)
	check("under the target snapcompact shows no size, never growth, and says omp refuses a saving of nothing", snap ~= nil
		and string.find(Fake.text(snap), "omp refuses if that saves nothing", 1, true) ~= nil and string.find(Fake.text(snap), "after", 1, true) == nil
		and string.find(text, "More detail", 1, true) == nil and string.find(text, "Brings back", 1, true) == nil
		and Fake.act(snap) == "compact-go=4:snapcompact", if snap ~= nil then Fake.text(snap) else "")
	check("shake under the target drops only unused output", shake ~= nil and string.find(Fake.text(shake), "≈51K after", 1, true) ~= nil
		and string.find(Fake.text(shake), "drops only unused output", 1, true) ~= nil)
	local big = agent({ cache = cold, context = 0.5, context_tokens = 500000, compaction = summarised })
	Sheet.act({ ui = ui, list = { agents = { big } } }, "compact-open", "4:now", function() end)
	local over = Sheet.layer({ ui = ui, list = { agents = { big } }, now = NOW }, big, "main.a4")
	local big_snap = if over ~= nil then Fake.by_key(over, "r-snapcompact") else nil
	check("over the target after a summary: snapcompact shrinks the live context and is recommended", big_snap ~= nil
		and string.find(Fake.text(big_snap), "Recommended", 1, true) ~= nil and string.find(Fake.text(big_snap), "≈160K after", 1, true) ~= nil
		and string.find(Fake.text(over), "More detail", 1, true) == nil, if big_snap ~= nil then Fake.text(big_snap) else "")
	local small_summary = if layer ~= nil then Fake.by_key(layer, "r-summary") else nil
	check("a summary of a small context leaves about what is there, not a share of it", small_summary ~= nil
		and string.find(Fake.text(small_summary), "≈50K after", 1, true) ~= nil, if small_summary ~= nil then Fake.text(small_summary) else "")
	-- Before your message on the same small card: Spotlight and Smolscan have nothing to do.
	local send = agent({ cache = cold, context = 0.051, context_tokens = 51000, compaction = summarised, cold_plan = {} })
	Sheet.act({ ui = ui, list = { agents = { send } } }, "compact-open", "4:send", function() end)
	local before = Sheet.layer({ ui = ui, list = { agents = { send } }, now = NOW }, send, "main.a4")
	local smol = if before ~= nil then Fake.by_key(before, "r-smolscan") else nil
	check("before a send under the target, Smolscan and Spotlight are off", smol ~= nil and smol.p.disabled == true
		and string.find(Fake.text(smol), "Already under its 64K target", 1, true) ~= nil and Fake.by_key(before, "r-spotlight").p.disabled == true
		and Fake.by_key(before, "r-none") ~= nil and Fake.by_key(before, "r-none").p.disabled ~= true)
end

do
	-- The numbers (lib/compact_estimate.luau) on the catalogue's rates.
	local opus = { name = "Opus", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } }
	local small = { name = "Small", window = 200000, cost = { input = 1, output = 5, cacheRead = 0.1, cacheWrite = 1.25 } }
	local compact = { settings = require("../lib/cold").settings(nil), catalog = { models = { ["anthropic/claude-opus-5-5"] = opus, ["anthropic/small"] = small } },
		roles = { default = "anthropic/claude-opus-5-5", smol = "anthropic/small:auto" } }
	local ui: any = { drafts = {}, settings_cols = 120, settings_rows = 40 }
	local function rows(a: any, mode: string): { [string]: string }
		Sheet.act({ ui = ui, list = { agents = { a } } }, "compact-open", "4:" .. mode, function() end)
		local layer = Sheet.layer({ ui = ui, list = { agents = { a } }, now = NOW, compact = compact }, a, "main.a4")
		local out: { [string]: string } = { all = if layer ~= nil then Fake.text(layer) else "" }
		for _, r in if layer ~= nil then Fake.by_class(layer, "cpx-row") else {} do out[r.p.key] = Fake.text(r) end
		return out
	end
	local warm = rows(agent({ context = 0.369, context_tokens = 369000 }), "now")
	check("a warm summary's price is a range: its read of the cache can miss", string.find(warm["r-summary"] or "", "≈$0.17–$1.95", 1, true) ~= nil
		and string.find(warm["r-summary"] or "", "≈50K after", 1, true) ~= nil and string.find(warm.all, "a miss costs more", 1, true) ~= nil, warm["r-summary"])
	check("Compact context: the two with no model call cost nothing themselves, at their measured shares",
		string.find(warm["r-snapcompact"] or "", "$0", 1, true) ~= nil and string.find(warm["r-snapcompact"] or "", "≈181K after", 1, true) ~= nil
			and string.find(warm["r-shake"] or "", "≈155K after", 1, true) ~= nil, (warm["r-snapcompact"] or "") .. " | " .. (warm["r-shake"] or ""))
	local cold = { tone = "cold", ttl = 3600, deadline = NOW - 60 }
	local send = rows(agent({ cache = cold, context = 0.369, context_tokens = 369000, cold_plan = { "smolscan", "snapcompact", "shake" } }), "send")
	check("before your message every price runs through the next send", string.find(send.all, "as is ≈$2.95", 1, true) ~= nil
		and string.find(send["r-snapcompact"] or "", "≈$1.45", 1, true) ~= nil and string.find(send["r-shake"] or "", "≈$1.24", 1, true) ~= nil
		and string.find(send["r-spotlight"] or "", "≈$0.51", 1, true) ~= nil and string.find(send["r-spotlight"] or "", "≈64K after", 1, true) ~= nil
		and string.find(send["r-smolscan"] or "", "≈$0.58", 1, true) ~= nil, send.all)
	check("a summary on a cold cache: its call, then the send of what it leaves", string.find(send["r-summary"] or "", "≈$2.35", 1, true) ~= nil
		and string.find(send["r-summary"] or "", "≈50K after", 1, true) ~= nil and string.find(send["r-summary"] or "", "–", 1, true) == nil, send["r-summary"])
	local local_only = rows(agent({ cache = cold, context = 0.369, context_tokens = 369000, cold_plan = {}, compact_server = false }), "send")
	check("with no server compaction the summary is omp's local one: the transcript as new text, 61K after",
		string.find(local_only["r-summary"] or "", "≈$2.06", 1, true) ~= nil and string.find(local_only["r-summary"] or "", "≈61K after", 1, true) ~= nil, local_only["r-summary"])
end

T.done()
