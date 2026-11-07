--!strict
-- One agent's card (wave 2, Agents view slice; CSS in cards.css). The lanes
-- draw it, and the projects view draws the open one in place of an agent's line.
--
-- The card's key is `a<pane>` and Contracts.path_card finds it. Its children
-- are keyed `cache` (a needs-you card's cache line, its top edge), `main` (the
-- header), `ask` (a dialog's rows and buttons), `body` (the open card's text,
-- its height clamped in CSS so it scrolls on its own), `ctx` (the open card's
-- context line), `quick` and `reply` > `editor`. `main` and `body` are the
-- card's tap area: a tap on an inactive card opens it; on the open card a tap
-- on its header (`main`, act `head=<pane>`) closes it, and a tap on its text
-- (`body`, act `card=<pane>`) jumps to the agent, as does a double tap on any
-- card (Route.tap). A parked or exited agent's row has no open form: its
-- `main` acts `card=<pane>`, so a tap on the open one jumps. The buttons inside
-- keep their own acts. The title is the omp session title as omp names it.
-- Only the open card shows the context line, between its content and its
-- answer area (user, 2026-11-01). The form follows `agent.lane`:
--   needs   the cache line as the top edge while the cache is warm, the title
--           and the dismiss icon (top right), the reason (U.reason, the
--           warning glyph), the project, the age, the need sentence or the
--           last message (with neither, the current to-do). A dialog read
--           from the agent's pane shows its question and answers it from the
--           card (see "The dialog" below); one known only from the
--           transcript shows its question and options as text and `answer in
--           its pane`. Open (full form,
--           `ctx.ui.open == agent.pane`; the projects view draws it in place
--           of the agent's line): the whole message as Markdown from
--           `ctx.detail`, the context line, then the quick replies and the
--           reply editor when Model.can_send (a dialog's field for an answer
--           of your own when Model.answer_field).
--   working the spinner, the title, close (top right), project, the
--           time, the current step, the meter with `phase i of n ·
--           done/total`. A loop holder names its partner and the handoffs;
--           the waiter names the partner it waits on. Open: the whole to-do
--           list and the last tool calls, the context line, then the reply
--           editor with stop in its send slot while it is empty; its send
--           asks how omp takes the text (C.Mode). Open in
--           a lane with nothing of its own under the header (a loop pair's
--           tail, a working-lane card that is not working), the carousel's
--           room shows what its holder is on and its last message (fill_box).
--   idle    one line: the project dot, the title, the age. Open: close, where
--           it runs, its last message, the context line, the reply area.
--   fleet   parked (the bring back icon) and exited (close).
-- A card whose agent runs an older omp shows that version as a pill after its
-- title; a tap on the pill opens the restart review for that agent.
-- Untrusted agent text: never a link that runs anything (base.css hides Run).

local C = require("./contracts")
local Carousel = require("./carousel")
local Keys = require("./keys")
local Images = require("./images")
local Menus = require("./menus")
local Model = require("./model")
local Reply = require("./reply")
local Route = require("./route")
local ReturnKey = require("./return_key")
local U = require("./ui")
local Stream = require("./v_stream")
local Prompt = require("./v_prompt")

local Card = {}

-- The KEYS row for an act (the first one, or the first of `scope`); nil when
-- the table has none. Views use it to draw the caps of a button.
function Card.key(act: string, scope: string?, ctx: C.ViewCtx?): Keys.Key?
	for _, row in Keys do
		if row.act == act and (scope == nil or row.scope == scope) then
			return if ctx ~= nil then Route.binding(row, ReturnKey.sends(ctx.settings.return_key, ctx.ui.return_touch)) else row
		end
	end
	return nil
end

local STATE_WORD: { [string]: string } = {
	working = "working",
	waiting_input = "waiting",
	idle = "idle",
	parked = "parked",
	exited = "exited",
}

-- "waiting 3m", "working 12m": the time in the state. A needs-you card shows
-- the age alone: its reason label already names the state.
local function in_state(ctx: C.ViewCtx, agent: C.Agent): string
	local word = STATE_WORD[agent.state] or agent.state
	return word .. " " .. Model.age(math.max(0, ctx.now - agent.since))
end

local function has_text(text: string): boolean
	return string.find(text, "%S") ~= nil
end

-- The text typed into the agent's draft; a prediction the field holds unedited
-- is not a draft (no ✎ mark).
local function draft_text(ctx: C.ViewCtx, pane: number): string
	local draft = ctx.ui.drafts[tostring(pane)]
	return if draft ~= nil then Reply.typed(draft) else ""
end

-- Nodes with a muted dot between them; nil entries are skipped.
local function joined(class: string, key: string, ...: any?): any
	local items = table.pack(...)
	local kids: { any } = {}
	for i = 1, items.n do
		local item = items[i]
		if item ~= nil then
			if #kids > 0 then
				table.insert(kids, U.text("ar-sep", "·"))
			end
			table.insert(kids, item)
		end
	end
	return U.div(class, kids, key)
end

local function is_dialog(agent: C.Agent): boolean
	return agent.dialog ~= nil or (agent.reason ~= nil and agent.reason.kind == "dialog")
end

-- The reason chip. A loop's ⇄ is not in the warning colour (that is for needs-you reasons):
-- the loop kinds get their own chip, which CSS draws muted.
local function reason_node(agent: C.Agent): any?
	local waiting = agent.lane == "working" and agent.loop ~= nil and not agent.loop.holds
	local kind = if waiting then "loop" elseif agent.reason ~= nil then agent.reason.kind else "loop"
	if kind ~= "loop" and kind ~= "loop_stopped" then
		return U.reason(agent)
	end
	local label = Model.reason_label(agent)
	if label == nil then
		return nil
	end
	return U.el("span", { class = "ar-reason is-loop" }, {
		U.text("ar-reason-i", U.GLYPH[kind] or "⇄"),
		U.text("ar-reason-l", label),
	})
end

-- The ✎ mark of a draft that holds text.
local function draft_mark(ctx: C.ViewCtx, agent: C.Agent): any?
	if not has_text(draft_text(ctx, agent.pane)) then
		return nil
	end
	return U.el("span", { class = "ar-draft", key = "draft", text = "✎", title = "draft" })
end

local function title_node(agent: C.Agent): any
	return U.text("ar-card-title", agent.title, "title")
end

-- The older omp pill (user, 2026-10-31: no restart button on the card, a pill
-- in its header that shows the version it runs). A tap on it opens the restart
-- review for this agent alone (`sheet-restart=<pane>`); hover names the newest
-- too. The fleet lane's older omp card and `r` review every idle one. It shows
-- only while the agent's prompt cache is cold (user, 2026-11-01: "I only want
-- version pills on cold cache agents, else no pill"): then a restart loses no
-- warm cache. A warm, expiring or unknown cache gives no pill.
local function omp_pill(agent: C.Agent, now: number): any?
	local omp = agent.omp
	if omp == nil or not omp.outdated then
		return nil
	end
	local _, tone = Model.clock(agent.cache, now)
	if tone ~= "cold" then
		return nil
	end
	local title = if omp.version ~= nil and omp.latest ~= nil
		then string.format("omp %s, the newest is %s: restart it", omp.version, omp.latest)
		else "an older omp: restart it"
	return U.el("button", {
		class = "ar-chip ar-card-omp",
		key = "omp",
		text = omp.version or "older omp",
		title = title,
		actions = { click = "sheet-restart=" .. agent.pane },
	})
end

-- The header row: an optional lead (lamp or spinner), the agents view's lead
-- parts (the project's mark), the title, the window tag of another window's
-- agent, the older omp pill (by the cache at `now`), the draft mark, the
-- agents view's trail parts (reason pill, age) and the icons of its top right
-- corner. With parts the row is `ar-hd`: the title takes at most two lines.
local function head_row(now: number, lead: any?, agent: C.Agent, mark: any?, corner: { any }?, parts: HeadParts?): any
	local kids: { any } = {}
	if lead ~= nil then
		table.insert(kids, lead)
	end
	for _, node in if parts ~= nil then parts.lead else {} do
		table.insert(kids, node)
	end
	table.insert(kids, title_node(agent))
	local window = U.window_tag(agent.window)
	if window ~= nil then
		table.insert(kids, window)
	end
	local pill = omp_pill(agent, now)
	if pill ~= nil then
		table.insert(kids, pill)
	end
	if mark ~= nil then
		table.insert(kids, mark)
	end
	for _, node in if parts ~= nil then parts.trail else {} do
		table.insert(kids, node)
	end
	for _, icon in corner or {} do
		table.insert(kids, icon)
	end
	return U.div(if parts ~= nil then "ar-card-head ar-hd" else "ar-card-head", kids, "head")
end

-- The corner icons (user, 2026-10-31). A needs-you card's check dismisses it
-- (as `x` does): it leaves the queue until its state changes, and its pane
-- stays open. The × closes the agent (as `X` does), on every working card, an
-- open idle card and an exited agent's row; the close sheet asks first. A
-- parked agent's row ends with bring back (as `b` does): an arrow into a tab,
-- Tern's `log-in` icon.
-- A working agent's stop opens the interrupt sheet (as `i` does): Ctrl-C ends
-- the turn and the pane stays. It sits in the empty reply field's send slot,
-- as a chat composer's stop does (user, 2026-11-07: "chat ui typically puts
-- the stop button in the composer"), so the header keeps only the ×. An open
-- working card with no reply field keeps it at the top right; a folded card
-- has none (open it, or `i`).
local function stop_icon(agent: C.Agent, class: string): any
	return U.ibutton("interrupt", "stop", "stop (ends the turn, the pane stays)", "sheet-interrupt=" .. agent.pane, class)
end

local function close_icon(agent: C.Agent): any
	return U.ibutton("close", "x", "close (ends its program)", "sheet-close=" .. agent.pane, "ar-card-x is-close")
end

local function unpark_icon(agent: C.Agent): any
	return U.ibutton("unpark", "log-in", "bring back (a new tab in this session)", "unpark=" .. agent.pane, "ar-card-x")
end

-- An open card's branch icon (as `g` does): the agent's folder in Tern's git
-- block, beside its pane, to review what it changed.
local function git_icon(agent: C.Agent): any?
	if string.sub(agent.cwd, 1, 1) ~= "/" then
		return nil
	end
	return U.ibutton("git", "branch", "its folder in the git block (g)", "git-agent=" .. agent.pane, "ar-card-x is-git")
end

-- The corner of an open card starts with its branch icon.
local function with_git(corner: { any }, agent: C.Agent, open: boolean): { any }
	local icon = if open then git_icon(agent) else nil
	if icon ~= nil then
		table.insert(corner, 1, icon)
	end
	return corner
end

-- The muted check at the end of a dismissed agent's idle row, before its age:
-- the agent the check took out of the queue, until its state changes.
local function dismissed_mark(agent: C.Agent): any?
	if not agent.dismissed then
		return nil
	end
	local label = "dismissed: back in the queue when it changes"
	return U.el("span", { class = "ar-card-dismissed", key = "dismissed", title = label, attrs = { ["aria-label"] = label } }, { U.icon("check") })
end

local function project_node(agent: C.Agent): any?
	if agent.project == "" then
		return nil
	end
	return U.text("ar-card-project", agent.project, "project")
end

-- The header parts (0.53.0; user, 2026-11-05, after the radar-trio
-- prototype: "A - mark. but no "working" pill - that's already expressed by
-- the column"). In the agents view a needs-you or working card has no meta
-- line under its title: its facts move into the header row.
--   lead   the project's mark (U.tile, in the project's colour as on the
--          projects view), after a working card's lamp; the project's name in
--          its tooltip. The unknown project has none.
--   trail  a needs-you card's reason pill: its glyph and label in the
--          reason's tone (warning; error for failed; muted for unsure,
--          finished and the loop kinds), open to-dos as `4/6`, and in its
--          tooltip the whole label, the age and `by rules` when the rules
--          gave the reason. A working card has none, its lane says working.
--          Then the age as small text (a working-lane card that is not
--          working says its state: `idle 2m`), its state and age in its
--          tooltip.
--   below  a loop waiter's muted `⇄ waiting on <holder>`, which its lane
--          does not say, on its own line under the header row (0.65.3).
-- nil in the projects view: its card keeps the meta line (the project card
-- around it already names the project).
export type HeadParts = { lead: { any }, trail: { any }, below: any? }

local function reason_tone(kind: string): string
	if kind == "failed" then
		return "is-bad"
	elseif kind == "unsure" or kind == "finished" or kind == "loop" or kind == "loop_stopped" then
		return "is-mute"
	end
	return "is-warn"
end

-- The open to-dos, short: `4/6` against the to-do list, else `2 open`.
local function todos_short(agent: C.Agent): string?
	local reason = agent.reason
	local open = if reason ~= nil and reason.open_todos ~= nil then math.floor(reason.open_todos) else 0
	if open <= 0 then
		return nil
	end
	local progress = agent.progress
	if progress ~= nil and progress.total >= open then
		return string.format("%d/%d", open, math.floor(progress.total))
	end
	return string.format("%d open", open)
end

local function reason_pill(agent: C.Agent, age: string): any?
	local label = Model.reason_label(agent)
	if label == nil then
		return nil
	end
	local waiting = agent.lane == "working" and agent.loop ~= nil and not agent.loop.holds
	local reason = agent.reason
	local kind = if waiting then "loop" elseif reason ~= nil then reason.kind else "loop"
	local tip = label .. " · " .. age
	if not waiting and reason ~= nil and reason.source == "rules" then
		tip ..= " · by rules"
	end
	local kids: { any } = {
		U.text("ar-hd-ri", U.GLYPH[kind] or "•", "i"),
		U.text("ar-hd-rl", if waiting then label else (string.match(label, "^(.-) · ") or label), "l"),
	}
	local todo = if waiting then nil else todos_short(agent)
	if todo ~= nil then
		table.insert(kids, U.text("ar-hd-rx", "· " .. todo, "x"))
	end
	return U.el("span", { class = "ar-hd-reason " .. reason_tone(kind), key = "reason", title = tip }, kids)
end

function Card.head_parts(ctx: C.ViewCtx, agent: C.Agent): HeadParts?
	if ctx.ui.view == "projects" then
		return nil
	end
	local lead: { any } = {}
	local trail: { any } = {}
	local tile = U.tile(agent.project, ctx.logos)
	if tile ~= nil then
		table.insert(lead, U.el("span", {
			class = "ar-hd-tile is-c" .. tostring(Model.color(agent.project)),
			key = "mark",
			title = "project: " .. agent.project,
		}, { tile }))
	end
	local age = Model.age(math.max(0, ctx.now - agent.since))
	local said = if agent.lane == "needs" then age else in_state(ctx, agent)
	local waiter = agent.lane ~= "needs" and agent.loop ~= nil and not agent.loop.holds
	local pill = if agent.lane == "needs" or waiter then reason_pill(agent, said) else nil
	-- A loop waiter's `⇄ waiting on <holder>` takes its own line under the
	-- header (user, 2026-11-07: "the pill cramps the header title and needs
	-- to be moved below it"); a needs-you card's pill stays in the row.
	local below = if waiter then pill else nil
	if pill ~= nil and not waiter then
		table.insert(trail, pill)
	end
	-- A needs-you card's header has no wait time: its cache bar says how long
	-- (user, 2026-11-06: "remove the wait time from the header").
	if agent.lane == "needs" then
		return { lead = lead, trail = trail }
	end
	-- A working card in its first minute has no age: "now" only repeats that it
	-- works (user, 2026-11-07: "the working card shows "now" in the header -
	-- seems redundant").
	if agent.state == "working" and age == "now" then
		return { lead = lead, trail = trail }
	end
	table.insert(trail, U.el("span", {
		class = "ar-hd-age",
		key = "age",
		text = if agent.lane == "needs" or agent.state == "working" then age else said,
		title = said,
	}))
	return { lead = lead, trail = trail, below = below }
end

-- The card's tap area (Route.tap): the header (`main`) of a card with an open
-- form acts `head=<pane>`, so a tap on the open card's header closes it; the
-- open card's text (`body`) and a parked or exited agent's row act
-- `card=<pane>`, so a tap on the open card there jumps. The buttons, links and
-- fields inside keep their own acts: Tern gives a click to the innermost
-- element with an act.
local function tap_area(tag: string, act: string, agent: C.Agent, key: string, class: string, kids: { any }): any
	return U.el(tag, {
		key = key,
		class = class,
		actions = { click = act .. "=" .. agent.pane },
	}, kids)
end

-- The header is a button: Tern sends both clicks of a mouse double click on
-- a button, which a double tap needs (Route.second_tap).
local function main_area(agent: C.Agent, class: string, kids: { any }): any
	return tap_area("button", "head", agent, "main", "ar-card-main " .. class, kids)
end

-- A parked or exited agent's row: nothing to close, so a tap on the open one
-- jumps.
local function row_area(agent: C.Agent, kids: { any }): any
	return tap_area("button", "card", agent, "main", "ar-card-main is-row", kids)
end

-- The open card's text, its height clamped (cards.css) so it scrolls on its
-- own. A div, so a drag selects its text and a touch drag scrolls it; a mouse
-- double click there selects a word and sends one click (a touch double tap
-- sends two).
local function body_area(agent: C.Agent, kids: { any }): any
	return tap_area("div", "card", agent, "body", "ar-card-body", kids)
end

-- The dialog -------------------------------------------------------------------
--
-- A needs-you card of an agent that waits on a dialog. A dialog read from its
-- pane (`dialog.live`, lib/ask.luau) shows what its step needs, and the card
-- answers it: the question, then
--   question  the options as buttons (cards.css): a tap answers a
--             single-select question at once, as omp's own dialog does
--             (`answer=<pane>:<n>`); on a multi-select one it checks the
--             option (`answer-check`) and the button under them sends the
--             checks (`answer-go`). Each option's note field opens omp's
--             field for that note; its editor keeps the same key while the
--             step changes. The own-answer field does the same for Other
--             (`answer-other`). With several questions the question's place and
--             name come first; options the list left out are counted.
--   custom    omp's own field is open: the open card's field sends your
--   note      answer, or the note on the option it names (a closed card
--             offers the field), and back returns to the options
--             (`answer-back`).
--   review    the answers and Submit (`answer-go`).
--   hidden    the question, `hidden in its pane`, and Show (`answer-go`).
-- An answer on its way (Model.answering) marks the option or button it chose
-- and leaves the others inert until the list shows the next question or step.
-- The options sit under the header, out of the card's tap area. A dialog known
-- only from the transcript stays text: the question, its options and `answer in
-- its pane` (not for an agent Tern no longer draws: its pane looks blank, and
-- its card offers the restart instead).

local function dialog_nodes(agent: C.Agent): { any }
	local out: { any } = {}
	local dialog = agent.dialog
	local question = if dialog ~= nil then dialog.question else agent.text
	if question ~= nil and question ~= "" then
		table.insert(out, U.text("ar-card-text", question, "question"))
	end
	if dialog ~= nil and #dialog.options > 0 then
		table.insert(out, U.text("ar-card-opts", "options: " .. table.concat(dialog.options, " · "), "options"))
	end
	if agent.undrawn ~= true then
		table.insert(out, U.text("ar-card-note", "answer in its pane", "answer"))
	end
	return out
end

-- The mark before a row: a ring for one answer, a box for checks (CSS draws
-- both), filled when picked; Tern's spinner while the answer that chose the
-- row is on its way, a check once it went.
local function mark(picked: boolean, answer: C.Answering?, chosen: boolean): any
	if chosen and answer ~= nil then
		if answer.done then
			return U.el("span", { class = "ar-ask-mark is-done" }, { U.icon("check") })
		end
		return U.node("spinner", { style = "braille", tone = "accent" })
	end
	return U.el("span", { class = if picked then "ar-ask-mark is-on" else "ar-ask-mark" })
end


local function option_row(agent: C.Agent, n: number, label: string, live: C.Live, picked: boolean, answer: C.Answering?): any
	local chosen = answer ~= nil and answer.pick == n
	local class = "ar-ask-opt"
	if picked then
		class ..= " is-picked"
	end
	if answer ~= nil and not chosen then
		class ..= " is-off"
	end
	local act: string? = nil
	if answer == nil then
		act = string.format(if live.multi then "answer-check=%d:%d" else "answer=%d:%d", agent.pane, n)
	end
	local note = if live.note ~= nil and live.note.n == n then live.note.text else nil
	local text: { any } = { U.text("ar-ask-label", label, "label") }
	if note ~= nil then
		table.insert(text, U.text("ar-ask-noted", "✎ " .. note, "note"))
	end
	local kids: { any } = { mark(picked, answer, chosen), U.el("span", { key = "txt", class = "ar-ask-txt" }, text) }
	if live.recommended == n then
		table.insert(kids, U.text("ar-ask-rec", "recommended", "rec"))
	end
	table.insert(kids, U.keycap({ scope = "cards", keys = { "⌃", tostring(n) }, label = "option " .. n }))
	return U.el("button", {
		key = "o" .. n,
		class = class,
		title = if live.multi then "check: " .. label else "answer: " .. label,
		actions = if act ~= nil then { click = act } else nil,
	}, kids)
end

-- Own answers stay visible. A note editor covers its pencil while closed;
-- ask.<key>.target.editor keeps the tap focus while omp changes its step.
local function dialog_field(ctx: C.ViewCtx, agent: C.Agent, key: string, placeholder: string, active: boolean, preview: string?, option: any?): any
	local draft = Reply.draft(ctx.ui, agent, ctx.now)
	local editing = active and ctx.ui.editing == agent.pane
	local note = string.match(key, "^note%d+$") ~= nil
	local text = if active then Reply.text(draft) else preview or ""
	local kids: { any } = {
		U.node("editor", {
			key = "editor",
			class = if editing then "ar-editor is-active" else "ar-editor",
			text = text,
			cursor = if active then draft.buf.cursor else 0,
			anchor = if active then draft.buf.anchor else nil,
			placeholder = if note and not active then "" else placeholder,
			maxLines = 4,
		}),
	}
	if active and has_text(text) then
		local busy = draft.state == "sending" or draft.state == "queued" or draft.state == "confirming"
		table.insert(kids, U.button("send", if Model.note_for(ctx.ui, agent) ~= nil then "add note" else "answer", if busy then nil else "send=" .. agent.pane, {
			class = if busy then "is-primary is-off" else "is-primary",
			caps = Card.key("send", "editor", ctx),
		}))
	end
	if active then table.insert(kids, U.text("ar-return-hint", Route.editor_hint(ctx), "return-hint")) end
	if active and draft.detail ~= nil then
		table.insert(kids, U.text("ar-draft-state", draft.detail, "state"))
	end
	if note then
		local outer: { any } = {}
		if option ~= nil then
			table.insert(outer, option)
		end
		if not active then
			table.insert(kids, 1, U.el("span", { key = "pen", class = "ar-ask-pen" .. (if preview ~= nil then " is-noted" else ""), title = placeholder }, { U.icon("pencil") }))
		end
		table.insert(outer, U.div("ar-note-target", kids, "target"))
		return U.div("ar-ask-field ar-reply is-note is-" .. key .. (if active then " is-open" else " is-closed") .. (if editing then " is-active" else ""), outer, key)
	end
	return U.div("ar-ask-field ar-reply is-" .. key .. (if active then " is-open" else " is-closed") .. (if editing then " is-active" else ""), kids, key)
end

-- The dialog's button (Next, Submit, Show): it sends the checks, the review,
-- or shows a hidden question. While its own answer is on its way it says so.
local function go_button(agent: C.Agent, label: string, answer: C.Answering?): any
	local mine = answer ~= nil and answer.pick == nil and not answer.done
	return U.button("go", if mine then "sending…" else string.lower(label), if answer ~= nil then nil else "answer-go=" .. agent.pane, {
		class = if answer ~= nil then "is-primary ar-ask-go is-off" else "is-primary ar-ask-go",
		caps = Card.key("answer-go", "cards"),
	})
end

-- The checks of a multi-select question as the card shows them: the ones being
-- made (`ui.checks`, kept for this question) or the dialog's own.
local function checks_of(ctx: C.ViewCtx, agent: C.Agent, dialog: C.Dialog, live: C.Live): { boolean }
	local checks = ctx.ui.checks
	local held = if checks ~= nil then checks[tostring(agent.pane)] else nil
	if held ~= nil and held.question == dialog.question then
		return held.picked
	end
	return live.picked
end

-- Dialog fields keep their keys through the asynchronous switch to omp's
-- custom-answer or note step. Other fields disappear, not the tapped editor.
local function live_nodes(ctx: C.ViewCtx, agent: C.Agent, dialog: C.Dialog, live: C.Live): ({ any }, any)
	local answer = Model.answering(ctx.ui, agent)
	local head: { any } = {}
	local rows: { any } = {}
	local step = live.step
	if step == "question" and answer ~= nil and (answer.pick == "other" or answer.pick == "note") then
		step = if answer.pick == "note" then "note" else "custom"
	end
	if step == "review" then
		table.insert(head, U.text("ar-card-text", live.notice or "the answers", "question"))
		for i, row in live.answers or {} do
			table.insert(rows, U.div("ar-ask-ans", { U.text("ar-ask-k", row.k, "k"), U.text("ar-ask-v", row.v, "v") }, "r" .. i))
		end
		table.insert(rows, go_button(agent, live.submit or "submit", answer))
	elseif step == "hidden" then
		table.insert(head, U.text("ar-card-text", dialog.question, "question"))
		table.insert(head, U.text("ar-card-note", "hidden in its pane", "hidden"))
		table.insert(rows, go_button(agent, "show", answer))
	else
		-- omp's field shows no place line, so the card's field step shows none.
		local field_step = step == "custom" or step == "note"
		if not field_step and live.at ~= nil and live.of ~= nil and live.of > 1 then
			local place = string.format("question %d of %d", live.at, live.of)
			if live.tab ~= nil and live.tab ~= "" then
				place ..= " · " .. live.tab
			end
			table.insert(head, U.text("ar-ask-of", place, "of"))
		end
		table.insert(head, U.text("ar-card-text", dialog.question, "question"))
		if field_step then
			local note = step == "note"
			local option = Model.note_for(ctx.ui, agent)
			local what = if note then "a note on " .. (if option ~= nil and option ~= "" then option else "the answer") else "your own answer"
			table.insert(head, U.text("ar-card-note", what, "custom"))
			local field_key = Model.answer_input_key(ctx.ui, agent)
			table.insert(rows, dialog_field(ctx, agent, field_key, if note then "your note on " .. (option or "the answer") .. "…" else "your answer…", true))
			table.insert(rows, U.button("back", "back to the options", if answer == nil then "answer-back=" .. agent.pane else nil, {
				class = if answer ~= nil then "is-off" else nil,
			}))
		else
			local picked = if live.multi then checks_of(ctx, agent, dialog, live) else live.picked
			for n, label in dialog.options do
				local note = if live.note ~= nil and live.note.n == n then live.note.text else nil
				table.insert(rows, dialog_field(ctx, agent, "note" .. n, "add a note on " .. label .. "…", false, note, option_row(agent, n, label, live, picked[n] == true, answer)))
			end
			if live.more ~= nil and live.more > 0 then
				table.insert(rows, U.text("ar-card-note", string.format("%d more option%s in its pane", live.more, if live.more == 1 then "" else "s"), "more"))
			end
			if live.other then
				table.insert(rows, dialog_field(ctx, agent, "other", "your own answer…", false, live.own))
			end
			if live.multi then
				table.insert(rows, go_button(agent, live.submit or "next", answer))
			end
		end
	end
	return head, U.div(if live.multi and step == "question" then "ar-ask is-multi" else "ar-ask", rows, "ask")
end

-- The whole message of the open card, from the detail the block read for it.
-- With no detail yet the list's own text (at most LIMIT.text) stands in. An
-- agent Tern no longer draws has a blank pane: the notes never send you there.
local function open_text(ctx: C.ViewCtx, agent: C.Agent): { any }
	local detail = ctx.detail
	local blank = agent.undrawn == true
	if detail == nil or detail.pane ~= agent.pane then
		if agent.text ~= nil and agent.text ~= "" then
			return { U.text("ar-card-text", agent.text, "text") }
		end
		return {}
	end
	if detail.text ~= nil then
		local out: { any } = { U.md(detail.text, "text") }
		if detail.cut then
			table.insert(out, U.text("ar-card-note", if blank then "the rest shows in its pane after a restart" else "the rest is in the pane", "cut"))
		end
		return out
	elseif detail.unavailable then
		return if blank then {} else { U.text("ar-card-note", "question unavailable · open the pane", "text") }
	elseif detail.pending then
		return { U.text("ar-card-note", "loading the question…", "text") }
	end
	return {}
end

-- The message an agent that waits on a dialog wrote with its question (the
-- text before its ask call), from the detail the block read for the open
-- card. Nothing until it is read: the list's text is Tern's last message,
-- which can be an older turn's.
local function said_text(ctx: C.ViewCtx, agent: C.Agent): { any }
	local detail = ctx.detail
	if detail == nil or detail.pane ~= agent.pane or detail.text == nil or detail.text == "" then
		return {}
	end
	return open_text(ctx, agent)
end

-- The to-do marks of the open working card.
local MARK: { [string]: string } = {
	completed = "✓",
	in_progress = "▸",
	blocked = "◷",
	abandoned = "–",
	pending = "○",
}

-- The to-do list by phase (user, 2026-11-05, working cards "more useful"):
-- a phase whose to-dos are all closed, or that has not begun, is one line
-- with its count; the phase at work lists its to-dos.
local CLOSED: { [string]: boolean } = { completed = true, abandoned = true }

local function todo_nodes(tasks: { C.Task }): any
	local phases: { { name: string, tasks: { C.Task } } } = {}
	for _, task in tasks do
		local name = task.phase or ""
		local last = phases[#phases]
		if last == nil or last.name ~= name then
			last = { name = name, tasks = {} }
			table.insert(phases, last)
		end
		table.insert(last.tasks, task)
	end
	-- The phase at work: the one with the in-progress to-do, else the first
	-- with an open one.
	local work: number? = nil
	for i, phase in phases do
		for _, task in phase.tasks do
			if task.status == "in_progress" then
				work = work or i
			end
		end
	end
	if work == nil then
		for i, phase in phases do
			for _, task in phase.tasks do
				if not CLOSED[task.status] then
					work = work or i
				end
			end
		end
	end
	local rows: { any } = {}
	local n = 0
	for i, phase in phases do
		local closed = 0
		for _, task in phase.tasks do
			if CLOSED[task.status] then
				closed += 1
			end
		end
		local count = string.format("%d/%d", closed, #phase.tasks)
		if i == work or #phases == 1 then
			if phase.name ~= "" and #phases > 1 then
				table.insert(rows, U.div("ar-phase is-work", {
					U.text("ar-todo-m", "▾", "m"),
					U.text("ar-phase-t", phase.name, "t"),
					U.text("ar-phase-n", count, "n"),
				}, "p" .. i))
			end
			for _, task in phase.tasks do
				n += 1
				local status = if MARK[task.status] ~= nil then task.status else "pending"
				table.insert(rows, U.div("ar-todo is-" .. status .. (if phase.name ~= "" and #phases > 1 then " is-phased" else ""), {
					U.text("ar-todo-m", MARK[status], "m"),
					U.text("ar-todo-t", task.text, "t"),
				}, "t" .. n))
			end
		else
			n += #phase.tasks
			local done = closed == #phase.tasks
			table.insert(rows, U.div("ar-phase" .. (if done then " is-done" else " is-later"), {
				U.text("ar-todo-m", if done then "✓" else "○", "m"),
				U.text("ar-phase-t", if phase.name ~= "" then phase.name else "to-dos", "t"),
				U.text("ar-phase-n", count, "n"),
			}, "p" .. i))
		end
	end
	return U.div("ar-todos", { U.div("ar-todo-list", rows, "list") }, "todos")
end

-- The last part of a path (a read's line range stays); a URL keeps its host.
local function short_path(target: string): string
	local host = string.match(target, "^%a+://([^/]+)")
	if host ~= nil then
		return host
	end
	return string.match(target, "([^/]+)/*$") or target
end

-- A command without its leading `cd <dir> &&` (or `;`) steps.
local function bare_command(command: string): string
	local out = command
	while true do
		local rest = string.match(out, "^%s*cd%s+[^;&|]-%s*&&%s*(.*)$") or string.match(out, "^%s*cd%s+[^;&|]-%s*;%s*(.*)$")
		if rest == nil or rest == "" then
			return out
		end
		out = rest
	end
end

local TOOL_ICON: { [string]: string } = {
	bash = "terminal", eval = "terminal", read = "file", edit = "brush-pen", write = "brush-pen", ast_edit = "brush-pen",
	grep = "search", find = "search", glob = "search", search = "search", ast_grep = "search",
	web_search = "globe", fetch = "globe", browser = "globe", task = "users", todo = "list-checks",
}

-- A tool call as a short line (user, 2026-11-05: readable tool lines): its
-- kind's icon and a summary, a command without its `cd`, a path as its last
-- part. Exported for the card's main area.
function Card.tool_summary(tool: C.Tool): (string, string)
	local name = string.lower(tool.name)
	local icon = TOOL_ICON[name] or (if string.find(name, "^browse") then "globe" else "wrench")
	local target = tool.target
	if target == nil or target == "" then
		return icon, tool.name
	end
	if icon == "terminal" then
		return icon, bare_command(target)
	elseif icon == "file" or icon == "brush-pen" then
		return icon, name .. " " .. short_path(target)
	elseif icon == "globe" and string.match(target, "^%a+://") then
		return icon, name .. " " .. short_path(target)
	end
	return icon, name .. " " .. target
end

-- The agents it started (lib/subagents.luau): name, what it was asked, and
-- while one runs its last tool call; a done one is dimmed with a check, a
-- `/tan` agent says `background`.
local KIND_TAG: { [string]: string } = { tan = "background" }
local function sub_nodes(subs: { C.Subagent }): any
	local rows: { any } = {}
	for i, sub in subs do
		local running = sub.state == "running"
		local kids: { any } = {
			U.text("ar-todo-m", if running then "▸" else "✓", "m"),
			U.text("ar-sub-n", sub.name, "n"),
		}
		local tag = if sub.kind ~= nil then KIND_TAG[sub.kind] else nil
		if tag ~= nil then
			table.insert(kids, U.text("ar-sub-k", tag, "k"))
		end
		local line: string? = sub.task
		if running and sub.tool ~= nil then
			local _, summary = Card.tool_summary(sub.tool)
			line = summary
		end
		if line ~= nil then
			table.insert(kids, U.text("ar-sub-t", line, "t"))
		end
		table.insert(rows, U.div("ar-sub is-" .. (if running then "running" else "done"), kids, "s" .. i))
	end
	return U.div("ar-subs", { U.div("ar-sub-list", rows, "list") }, "subs")
end

-- Builders shared with the working card's stream and plan hovercard.
local KIT: Stream.Kit = { todo_nodes = todo_nodes, tool_summary = Card.tool_summary }

-- An idle or needs-you card keeps its message and subagents above it.
local function with_subs(ctx: C.ViewCtx, agent: C.Agent, body: { any }): { any }
	local detail = ctx.detail
	if detail == nil or detail.pane ~= agent.pane or detail.subagents == nil or #detail.subagents == 0 then
		return body
	end
	table.insert(body, 1, U.div("ar-subs-sec", {
		U.text("ar-card-sec", "subagents", "label"),
		sub_nodes(detail.subagents),
	}, "subsec"))
	return body
end

-- Reply: quick replies, the editor, the draft state --------------------------------

local IN_FLIGHT: { [string]: boolean } = { sending = true, queued = true, confirming = true }
local STATE_LABEL: { [string]: string } = {
	sending = "sending…",
	queued = "queued",
	confirming = "confirming…",
	sent = "sent",
	unconfirmed = "delivery not confirmed",
}
-- A send to a working agent says where omp holds it until it shows up.
local MODE_WAIT: { [string]: string } = {
	steer = "queued for its next step",
	follow_up = "queued for the end of its turn",
}

-- A send the field's arrow shows by itself (user, 2026-11-04: "I'd rather see
-- a quick sending animation or something other than 'sent' text"): it pulses
-- while the send is on its way and flies off once the agent has it (cards.css
-- `is-flying`, `is-sent`). A send that says more (omp holds it for a mode, a
-- slash command's detail) keeps its line.
local function quiet_send(draft: C.Draft): boolean
	if draft.stopping or draft.detail ~= nil then
		return false
	end
	local state = draft.state
	return state == "sent" or ((state == "sending" or state == "confirming") and draft.mode == nil)
end

-- One line for a draft that is not a plain draft: green for a sent detail,
-- muted while the send is in flight (or waits for the turn it stopped), red
-- when it did not go through. `shown`: what carries a plain send is on screen
-- (the field's arrow for typed text, the tapped chip for a quick reply), so
-- it shows there; a plain `sent` never has a line.
local function state_node(draft: C.Draft, shown: boolean): any?
	local state = draft.state
	if draft.stopping then
		return U.text("ar-draft-state is-pending", "stopping its turn, then sending…", "state")
	end
	if state == "draft" or (quiet_send(draft) and (shown or state == "sent")) then
		return nil
	end
	local tone = if state == "sent" then "is-ok" elseif IN_FLIGHT[state] then "is-pending" else "is-bad"
	local label = STATE_LABEL[state]
	local mode = draft.mode
	if mode ~= nil and state ~= "sending" and IN_FLIGHT[state] then
		label = MODE_WAIT[mode]
	end
	if draft.detail ~= nil and (tone == "is-bad" or state == "sent") then
		label = draft.detail
	end
	return U.text("ar-draft-state " .. tone, label or "not sent", "state")
end

-- The quick reply buttons: one per used slot, its label shown, its prompt
-- sent at once (act `quick=<pane>:<slot>`); ⌃<slot> sends it from the keys.
-- A quick reply on its way pulses its chip, and the chip flashes once when the
-- agent has it, as the arrow does for typed text (quiet_send).
-- The quick replies of a finished turn, or with `steers` a working card's
-- steer chips (user, 2026-11-05): the slots after the quick replies
-- (C.chip_of), sent as a steer, with no key cap.
local function quick_row(agent: C.Agent, quick: { C.Quick }, draft: C.Draft?, steers: boolean?): any?
	local sending = if draft ~= nil and draft.quick ~= nil and quiet_send(draft) then draft.quick else nil
	local chips: { any } = {}
	local limit = if steers then C.LIMIT.steer else C.LIMIT.quick
	for k, slot in quick do
		if k > limit then
			break
		end
		local n = if steers then C.LIMIT.quick + k else k
		if C.quick_used(slot) then
			local kids: { any } = {}
			if not steers then
				local row: Keys.Key = { scope = "agents", keys = { "⌃", tostring(n) }, label = "quick reply " .. n }
				table.insert(kids, U.keycap(row))
			end
			table.insert(kids, U.text("ar-quick-l", slot.label))
			table.insert(chips, U.el("button", {
				key = "q" .. n,
				class = "ar-quick" .. (if steers then " is-steer" else "") .. (if sending ~= n then "" elseif (draft :: C.Draft).state == "sent" then " is-sent" else " is-flying"),
				title = (if steers then "steers: " else "sends: ") .. slot.prompt,
				actions = { click = string.format("quick=%d:%d", agent.pane, n) },
			}, kids))
		end
	end
	if #chips == 0 then
		return nil
	end
	return U.div("ar-quicks" .. (if steers then " is-steers" else ""), chips, "quick")
end

-- How a working agent takes the text (C.Mode), after its send (user,
-- 2026-11-04: "after send present an option with omp's different injection
-- methods"): steer is omp's ⏎ while it works, after the turn its ⌃Q
-- follow-up, and interrupt stops the turn first. ⌘⏎ again steers; esc goes
-- back to the text.
local MODES: { { mode: C.Mode, label: string, title: string, n: number } } = {
	{ mode = "steer", label = "steer", title = "omp takes it at its next step, after the running tool (⏎ in omp)", n = 1 },
	{ mode = "follow_up", label = "after the turn", title = "omp takes it when this turn ends (⌃Q in omp)", n = 2 },
	{ mode = "interrupt", label = "interrupt and send", title = "stops the turn now (Ctrl-C), then sends it", n = 3 },
}

local function mode_row(agent: C.Agent): any
	local kids: { any } = { U.text("ar-modes-l", "how should omp take it?", "label") }
	for _, choice in MODES do
		local row: Keys.Key = { scope = "editor", keys = { "⌃", tostring(choice.n) }, label = choice.label }
		table.insert(kids, U.button(choice.mode, choice.label, string.format("send=%d:%s", agent.pane, choice.mode), {
			class = if choice.mode == "steer" then "is-primary" elseif choice.mode == "interrupt" then "is-danger" else nil,
			caps = row,
			title = choice.title,
		}))
	end
	table.insert(kids, U.keep_tap(U.button("back", "back", nil, { caps = Card.key("unchoose", "editor") }), "unchoose=" .. agent.pane))
	return U.div("ar-modes", kids, "modes")
end

-- The sends omp holds in its queue, pinned over the field, oldest first,
-- each with how the agent takes it (user, 2026-11-04: "queued messages should
-- be pinned at the top of the composer, but leave the composer empty so the
-- user can add new items to the queue, or edit/recall older ones"). The newest
-- in omp's order (its steers, then the follow-ups) has the pencil on the one
-- omp's Edit gives back (its last steer, else its last follow-up); the
-- others come back in turn. One that did not go through says why, with
-- its pencil (the text back in the field) and a × that drops it.
local QUEUE_WAIT: { [string]: string } = { steer = "next step", follow_up = "end of turn" }

local function queue_rows(agent: C.Agent, draft: C.Draft, now: number): any?
	local flights = draft.flights
	if flights == nil or #flights == 0 then
		return nil
	end
	local newest = Reply.newest_held(draft)
	local rows: { any } = {}
	for i, flight in Reply.queue_order(draft) do
		local held = Reply.held(flight)
		local line = string.gsub(flight.text, "%s*\n%s*", " ↵ ")
		local kids: { any } = {
			U.icon("corner-down-right"),
			U.text("ar-qtext", line, "text"),
		}
		local value = tostring(agent.pane) .. ":" .. flight.id
		if held then
			local wait = if flight.mode ~= nil then QUEUE_WAIT[flight.mode] else nil
			table.insert(kids, U.text("ar-qwait", if draft.recalling == flight.id then "taking back…" else wait or "queued", "wait"))
			if newest ~= nil and newest.id == flight.id then
				table.insert(kids, U.ibutton("edit", "pencil", "take it back to edit", "recall=" .. value, "ar-qbtn"))
			end
		else
			table.insert(kids, U.text("ar-qwait is-bad", flight.detail or "not sent", "wait"))
			table.insert(kids, U.ibutton("edit", "pencil", "back to the field", "recall=" .. value, "ar-qbtn"))
			table.insert(kids, U.ibutton("drop", "x", "drop it", "unqueue=" .. value, "ar-qbtn"))
		end
		-- Keyed by its send, so a row omp just took is the node that drops in,
		-- whatever its place in omp's order.
		local fresh = flight.pinned ~= nil and now - flight.pinned <= 3
		local key = "q" .. string.gsub(flight.id, "%.", "-")
		table.insert(rows, U.div("ar-qitem" .. (if held then "" else " is-bad") .. (if fresh then " is-new" else ""), kids, key))
	end
	return U.div("ar-queue", rows, "queue")
end

-- The reply area: the editor, the state, the duplicate warning and the send
-- button. The phone shows the editor too: a tap on it opens the keyboard.
-- omp's prediction fills the empty field (Reply.sync), in its own style
-- (`is-predicted`) until you edit it; the × over the field's end empties it.
-- A working agent's send shows the modes in place of the send button, and
-- its empty field holds stop in the send's slot (stop_icon).
local function reply_area(ctx: C.ViewCtx, agent: C.Agent, chips: boolean): any
	local draft = Reply.draft(ctx.ui, agent, ctx.now)
	local text = Reply.text(draft)
	local filled = has_text(text)
	local flying = IN_FLIGHT[draft.state] == true
	-- Text held for "interrupt and send" waits for the turn to stop.
	local busy = flying or draft.stopping == true
	local editing = ctx.ui.editing == agent.pane
	local predicted = draft.predicted ~= nil
	local choosing = filled and not busy and ctx.ui.choosing == agent.pane and Model.steers(agent)
	local send_act = if busy then nil else "send=" .. agent.pane
	local send_class = if busy then "is-off" else "is-on"
	local kids: { any } = {}
	local queue = queue_rows(agent, draft, ctx.now)
	if queue ~= nil then
		table.insert(kids, queue)
	end
	table.insert(kids,
		-- One line when empty; it grows a line at a time with the text up to
		-- four lines, then scrolls inside itself with the caret in view, so it
		-- never grows over the card's text or quick replies (user, 2026-11-07).
		U.node("editor", {
			key = "editor",
			class = if editing then "ar-editor is-active" else "ar-editor",
			text = text,
			cursor = draft.buf.cursor,
			anchor = draft.buf.anchor,
			decor = Images.decor(text),
			placeholder = if Model.steers(agent) then "message it while it works…" else "reply to this agent…",
			maxLines = 4,
		})
	)
	local images = Images.strip(ctx, draft.buf, "r" .. agent.pane)
	if images ~= nil then
		table.insert(kids, images)
	end
	if filled and not flying then
		local label = if draft.stopping then "do not send it" elseif predicted then "clear omp's guess" else "clear the field"
		-- A transparent field over the × owns the tap (roster.luau `on_focus`
		-- clears and gives the focus back to the reply): a tap on a plain
		-- button drops the phone's keyboard mid-edit. No click act, or the
		-- clear would run twice.
		table.insert(kids, U.el("button", {
			key = "clear",
			class = "ar-ibtn ar-reply-clear",
			title = label,
			attrs = { ["aria-label"] = label },
		}, {
			U.icon("x"),
			U.div("ar-tap", { U.node("editor", { key = "editor", text = "", placeholder = "" }) }, "tap"),
		}))
	end
	local typed_send = draft.quick == nil
	local state = state_node(draft, if typed_send then true else chips)
	if state ~= nil then
		table.insert(kids, state)
	end
	if filled and Reply.duplicate(draft) then
		table.insert(kids, U.text("ar-draft-state is-bad", "you sent this text before", "dup"))
	end
	if choosing then
		table.insert(kids, mode_row(agent))
	elseif filled then
		-- Inside the field at its bottom right, an icon as in Tern's composer
		-- (user, 2026-11-04: "the send button under the input wastes vertical
		-- space"); its key stays `send`, so the reveal still lands on it.
		if flying and typed_send and quiet_send(draft) then
			send_class ..= " is-flying"
		end
		table.insert(kids, U.ibutton("send", "arrow-up", Route.editor_hint(ctx), send_act, "ar-reply-send " .. send_class))
	else
		-- The empty field's slot holds stop while the agent works. It comes
		-- before a sent arrow, so the arrow flies off over it.
		if Model.steers(agent) then
			table.insert(kids, stop_icon(agent, "ar-reply-stop"))
		end
		if draft.state == "sent" and typed_send and quiet_send(draft) then
			-- The emptied field's arrow flies off once (same key, so the node
			-- that pulsed is the one that leaves) and stays gone until you type.
			table.insert(kids, U.ibutton("send", "arrow-up", "sent", nil, "ar-reply-send is-sent"))
		end
	end
	if editing then table.insert(kids, U.text("ar-return-hint", Route.editor_hint(ctx), "return-hint")) end
	local class = "ar-reply"
	if editing then
		class ..= " is-active"
	end
	if predicted then
		class ..= " is-predicted"
	end
	if filled and not choosing then
		class ..= " has-send"
	elseif not filled and Model.steers(agent) then
		class ..= " has-stop"
	end
	if filled and not flying then
		class ..= " has-clear"
	end
	return U.div(class, kids, "reply")
end

-- Actions --------------------------------------------------------------------------

-- The open card of an agent Tern no longer draws (user, 2026-11-04: "can you
-- differentiate between agents that stopped drawing … from user closed
-- sessions?"): why its pane looks blank, and the restart that draws it again.
-- The restart sheet says what stops with it.
local function undrawn_area(agent: C.Agent): any
	return U.div("ar-undrawn", {
		U.text("ar-card-note", "Tern stopped drawing this agent, so its pane looks blank. A restart resumes its session in its pane.", "why"),
		U.button("restart", "restart", "sheet-restart=" .. agent.pane, { class = "is-primary", caps = Card.key("sheet-restart", "cards") }),
	}, "undrawn")
end

-- The agent's side question (`/btw`, lib/btw.luau) over its reply area: the
-- question, omp's answer as Markdown (it grows while omp writes it), and a ×
-- that closes it for good (user, 2026-11-04: "I'd like to show the btw
-- answer on the card (dismissible)").
local BTW_STATE: { [string]: string } = {
	running = "answering…",
	cancelled = "cancelled",
	error = "failed",
	interrupted = "stopped",
}

local function btw_box(ctx: C.ViewCtx, agent: C.Agent): any?
	local shown = ctx.btw
	if shown == nil or shown.pane ~= agent.pane then
		return nil
	end
	local record = shown.record
	local head: { any } = {
		U.text("ar-btw-tag", "btw", "tag"),
		U.text("ar-btw-q", record.question, "q"),
	}
	local state = BTW_STATE[record.status]
	if state ~= nil then
		table.insert(head, U.text("ar-btw-state" .. (if record.status == "running" then " is-running" else " is-bad"), state, "state"))
	end
	table.insert(head, U.ibutton("close", "x", "close this answer", "btw-dismiss=" .. record.id, "ar-btw-x"))
	local kids: { any } = { U.div("ar-btw-head", head, "head") }
	local answer = record.answer
	if record.error ~= nil and answer == "" then
		answer = record.error
	end
	if answer ~= "" then
		table.insert(kids, U.div("ar-btw-body", { U.md(answer, "md") }, "body"))
	end
	-- A question asked a moment ago grows in; one read later (a reload, a card
	-- opened again) is just there.
	return U.div("ar-btw" .. (if ctx.now - record.created <= 6 then " is-new" else ""), kids, "btw")
end

-- The quick replies and editor of an open card that takes a normal reply; the
-- restart of one that Tern no longer draws.
local function answer_area(ctx: C.ViewCtx, agent: C.Agent, out: { any })
	local btw = btw_box(ctx, agent)
	if btw ~= nil then
		table.insert(out, btw)
	end
	if agent.undrawn == true then
		table.insert(out, undrawn_area(agent))
		return
	end
	if Model.answer_field(ctx.ui, agent) then
		-- live_nodes owns the persistent editor for the dialog's tapped field.
		return
	end
	if not Model.can_send(agent) then
		return
	end
	-- The quick replies go while the field has the keys (user, 2026-11-04:
	-- "when the input field is active, hide the quick response buttons");
	-- ⌃1–⌃4 still send them.
	local chips = false
	if ctx.ui.editing ~= agent.pane then
		local steers = Model.steers(agent)
		local quick = quick_row(agent, if steers then ctx.settings.steers or {} else ctx.settings.quick, ctx.ui.drafts[tostring(agent.pane)], steers)
		if quick ~= nil then
			table.insert(out, quick)
			chips = true
		end
	end
	table.insert(out, reply_area(ctx, agent, chips))
end

-- The forms ------------------------------------------------------------------------

-- Returns the card's children and whether the first is the cache line (the
-- card then drops its own top border for it, `has-cache`).
local function needs_card(ctx: C.ViewCtx, agent: C.Agent, open: boolean): ({ any }, boolean)
	local reason = agent.reason
	local dialog = is_dialog(agent)
	-- In the agents view the header row says what the meta line said (Card.head_parts).
	local parts = Card.head_parts(ctx, agent)
	local main_kids: { any } = {
		head_row(ctx.now, nil, agent, draft_mark(ctx, agent), with_git({ close_icon(agent) }, agent, open), parts),
	}
	if parts == nil then
		table.insert(main_kids, joined(
			"ar-card-meta",
			"meta",
			reason_node(agent),
			project_node(agent),
			U.text("ar-card-time", Model.age(math.max(0, ctx.now - agent.since)), "time"),
			if reason ~= nil and reason.source == "rules" then U.chip("by rules", nil, "rules") else nil
		))
	end
	local body: { any } = {}
	-- The rows and buttons of a dialog read from the pane, under the header.
	-- The open card shows the message the agent wrote with the question (its
	-- text before the ask call), then the question and its rows (user,
	-- 2026-11-03: "the card should also show the pre-question response"), all
	-- in one scroller (`scroll`, the user the same day: "can this be a single
	-- section/scroller"), so a long message never squeezes the options into a
	-- box of their own. A closed card keeps the question under its header.
	local ask: any? = nil
	local ask_head: { any }? = nil
	local now_dialog, live = Model.live(agent)
	if now_dialog ~= nil or dialog then
		local head: { any }
		if now_dialog ~= nil and live ~= nil then
			head, ask = live_nodes(ctx, agent, now_dialog, live)
		else
			head = dialog_nodes(agent)
		end
		if open then
			body = said_text(ctx, agent)
			ask_head = head
		else
			for _, node in head do
				table.insert(main_kids, node)
			end
		end
	else
		-- An empty string counts as none, so the checks below narrow the types.
		local need = if reason ~= nil and reason.need ~= "" then reason.need else nil
		local said = if agent.text ~= "" then agent.text else nil
		if need ~= nil then
			table.insert(main_kids, U.text("ar-card-need", need, "need"))
		end
		-- A turn that ended with no text (one you stopped) still says where the
		-- agent was: its current to-do.
		local current = if agent.progress ~= nil then agent.progress.current else nil
		if need == nil and said == nil and current ~= nil and current ~= "" then
			table.insert(main_kids, U.text("ar-card-todo", "to-do: " .. current, "todo"))
		end
		if open then
			body = with_subs(ctx, agent, open_text(ctx, agent))
			-- An agent Tern no longer draws may be mid-turn, with no final
			-- message to read: Tern's last message stands in, so its open card
			-- is not blank (its current to-do is in the header already).
			if #body == 0 and agent.undrawn == true and said ~= nil then
				table.insert(body, U.text("ar-card-text", said, "text"))
			end
			if agent.state == "waiting_input" and agent.undrawn ~= true then
				table.insert(body, U.text("ar-card-note", "answer in its pane", "answer"))
			end
		elseif need == nil and said ~= nil then
			table.insert(main_kids, U.text("ar-card-text", said, "text"))
		end
	end
	-- Top to bottom: the cache line (its top edge; an unknown or cold cache
	-- has none), the header and need sentence, the whole message (a dialog's
	-- in the scroller with its question and rows), the context line, then the
	-- quick replies and the reply field. Only the child order matters to the
	-- paths: every node keeps its key. A dialog card always draws its rows in
	-- `scroll`, open or closed, so a field's path (Model.editor_suffix) stays
	-- the same when a tap on it opens the card. The cache line acts as the
	-- header does: in the carousel it is the top of the header that shows
	-- above or below the open card (carousel.css).
	local out: { any } = {}
	-- The cache line sits directly under the title row, above the need line
	-- (user, 2026-11-06: "move it directly under the title row, above the
	-- need line").
	local cache = U.cache_line(agent.cache, ctx.now, "head=" .. agent.pane)
	if cache ~= nil then
		table.insert(main_kids, 2, cache)
	end
	table.insert(out, main_area(agent, "is-needs", main_kids))
	if now_dialog ~= nil or dialog then
		local scroll: { any } = {}
		if #body > 0 then
			table.insert(scroll, body_area(agent, body))
		end
		if ask_head ~= nil and #ask_head > 0 then
			table.insert(scroll, U.div("ar-ask-head", ask_head, "askhead"))
		end
		if ask ~= nil then
			table.insert(scroll, ask)
		end
		if #scroll > 0 then
			table.insert(out, U.div("ar-card-scroll", scroll, "scroll"))
		end
	elseif #body > 0 then
		table.insert(out, body_area(agent, body))
	end
	if open then
		table.insert(out, U.context_line(agent.context, agent.context_total))
		answer_area(ctx, agent, out)
	end
	return out, cache ~= nil
end

local function step_of(agent: C.Agent): string?
	local progress = agent.progress
	if progress ~= nil and progress.current ~= nil and progress.current ~= "" then
		return progress.current
	end
	if agent.tool ~= nil then
		local _, line = Card.tool_summary(agent.tool)
		return line
	end
	return nil
end

local function progress_line(progress: C.Progress): string
	if progress.unavailable then
		return "progress unavailable"
	end
	local counts = string.format("%d/%d", progress.done, progress.total)
	if progress.phase_i ~= nil and progress.phase_n ~= nil then
		return string.format("phase %d of %d · %s", progress.phase_i, progress.phase_n, counts)
	end
	return counts
end

-- The first word of a title in capitals (`PILOT` of `PILOT: Rotate the
-- signing keys`, after an icon omp may put first), or the title itself.
local function short_title(title: string): string
	return string.match(title, "(%u[%u%d_%-]+):") or title
end

-- The last `n` lines of a text that hold more than spaces, joined.
local function last_lines(text: string, n: number): string
	local lines: { string } = {}
	for line in string.gmatch(text, "[^\n]+") do
		if string.find(line, "%S") then
			table.insert(lines, line)
		end
	end
	return table.concat(lines, "\n", math.max(1, #lines - n + 1))
end

-- The carousel gives an open card its lane's room (carousel.css); a
-- working-lane card with nothing of its own under its header fills it,
-- muted and labelled (user, 2026-11-05: "F as default", the rich carousel),
-- or nil when it has nothing to show:
--   the tail of a loop pair  what its holder is on (step, progress bar and
--                            line, handoffs), then the end of its last message
--   a card not working       the end of its last message
local function fill_box(ctx: C.ViewCtx, agent: C.Agent, role: string?): any?
	local kids: { any } = {}
	local loop = agent.loop
	if role == "tail" and loop ~= nil then
		local holder: C.Agent? = nil
		for _, other in (ctx.visible or ctx.list or { agents = {} } :: any).agents do
			if other.pane == loop.partner then
				holder = other
			end
		end
		local name = short_title(loop.partner_title)
		if holder ~= nil then
			table.insert(kids, U.text("ar-fill-label", name .. " is on", "hl"))
			table.insert(kids, U.text("ar-card-step", step_of(holder) or STATE_WORD[holder.state] or holder.state, "hstep"))
			local progress = holder.progress
			if progress ~= nil and progress.total > 0 and not progress.unavailable then
				table.insert(kids, U.meter(progress.done, progress.total))
				table.insert(kids, U.text("ar-card-progress", progress_line(progress), "hprog"))
			end
			local held = holder.loop
			if held ~= nil then
				table.insert(kids, U.text("ar-card-loop", string.format("%s ⇄ %s · %d handoffs/h", name, short_title(agent.title), math.floor(held.handoffs_hour)), "hloop"))
			end
		end
	elseif agent.state == "working" then
		return nil
	end
	local detail = ctx.detail
	local text = if detail ~= nil and detail.pane == agent.pane and detail.text ~= nil then detail.text else agent.text
	if text ~= nil and string.find(text, "%S") then
		table.insert(kids, U.text("ar-fill-label" .. (if #kids > 0 then " is-after" else ""), "its last message", "ml"))
		table.insert(kids, U.text("ar-card-text", last_lines(text, 3), "said"))
	end
	if #kids == 0 then
		return nil
	end
	return tap_area("div", "card", agent, "body", "ar-card-body ar-fill", kids)
end

-- `fill`: the card is open in a lane, where the carousel gives it the lane's
-- room (fill_box).
local function working_card(ctx: C.ViewCtx, agent: C.Agent, open: boolean, role: string?, fill: boolean): { any }
	local lamp = U.lamp(if agent.state == "working" then "working" else "idle")
	-- The tail of a loop pair: its state and that it waits on the holder above.
	local tail = role == "tail"
	-- Close at the top right of every working card, in place of a row of
	-- buttons along the bottom (user, 2026-10-31). Stop lives in the reply
	-- field (reply_area); an open working card that draws no field (a loop
	-- pair's tail, one Tern no longer draws) keeps it here (answer_area's
	-- conditions).
	local corner: { any } = {}
	if open and agent.state == "working" and (tail or not Model.can_send(agent) or Model.answer_field(ctx.ui, agent)) then
		table.insert(corner, stop_icon(agent, "ar-card-x is-stop"))
	end
	table.insert(corner, close_icon(agent))
	-- In the agents view the header row says what the meta line said
	-- (Card.head_parts); a loop pair's tail keeps its line (its state and
	-- `waits on it`) under a header with its mark alone.
	local parts = Card.head_parts(ctx, agent)
	if parts ~= nil and tail then
		parts.trail = {}
	end
	local main_kids: { any } = {
		head_row(ctx.now, lamp, agent, draft_mark(ctx, agent), with_git(corner, agent, open), parts),
	}
	if tail then
		table.insert(main_kids, joined("ar-card-meta", "meta", U.text("ar-card-time", in_state(ctx, agent), "time"), U.text("ar-card-wait", "waits on it", "waits")))
	elseif parts == nil then
		table.insert(main_kids, joined("ar-card-meta", "meta", reason_node(agent), project_node(agent), U.text("ar-card-time", in_state(ctx, agent), "time")))
	elseif parts.below ~= nil then
		table.insert(main_kids, U.div("ar-hd-below", { parts.below }, "below"))
	end
	if tail then
		local out: { any } = { main_area(agent, "is-working", main_kids) }
		if open then
			local box = if fill then fill_box(ctx, agent, role) else nil
			if box ~= nil then
				table.insert(out, box)
			end
			table.insert(out, U.context_line(agent.context, agent.context_total))
		end
		return out
	end
	-- The open card's stream ends with the call it runs now, so the header
	-- keeps no step line above it (user, 2026-11-07: "the current command
	-- shows immediately after the header, which breaks the oldest > newest
	-- sequencing").
	local streamed = open and ctx.detail ~= nil and ctx.detail.pane == agent.pane and ctx.detail.stream ~= nil
	local step = if streamed then nil else step_of(agent)
	if step ~= nil then
		table.insert(main_kids, U.text("ar-card-step", step, "step"))
	end
	-- The open card's body holds the loop line and, once its to-do list is
	-- read, the plan (lib/v_stream.luau); the header keeps the step.
	local detail = if open and ctx.detail ~= nil and ctx.detail.pane == agent.pane then ctx.detail else nil
	local planned = detail ~= nil and detail.tasks ~= nil and #detail.tasks > 0
	local loop = agent.loop
	if loop ~= nil and loop.holds and not open then
		table.insert(main_kids, U.text("ar-card-loop", string.format("%s ⇄ %s · %d handoffs/h", agent.title, loop.partner_title, math.floor(loop.handoffs_hour)), "loop"))
	end
	local progress = agent.progress
	if progress ~= nil and not planned and (progress.total > 0 or progress.unavailable == true) then
		-- Every to-do closed while the turn goes on: it is wrapping up, and a full
		-- bar would say it is done (user, 2026-11-05: "a truthful progress line").
		local wrapping = progress.total > 0 and not progress.unavailable and progress.done >= progress.total
		if progress.total > 0 and not progress.unavailable and not wrapping then
			table.insert(main_kids, U.meter(progress.done, progress.total))
		end
		local line = if wrapping
			then string.format("all %d to-dos done · wrapping up", progress.total)
			else progress_line(progress)
		table.insert(main_kids, U.text("ar-card-progress" .. (if wrapping then " is-wrapping" else ""), line, "progress"))
	end
	local out: { any } = { main_area(agent, "is-working", main_kids) }
	if open then
		local shown = Stream.render(ctx, agent, KIT, out)
		if not shown then
			local box = if fill then fill_box(ctx, agent, role) else nil
			if box ~= nil then
				table.insert(out, box)
			end
		end
		table.insert(out, U.context_line(agent.context, agent.context_total))
		answer_area(ctx, agent, out)
	end
	return out
end

local function idle_card(ctx: C.ViewCtx, agent: C.Agent, open: boolean): { any }
	-- In the agents view the project's mark leads the header, as on the other
	-- lanes' cards, and the open card has no project and folder line under it
	-- (user, 2026-11-07: "idle cards use a dir line under the header, but they
	-- shouldve like the other lanes: project logo in header only"). The
	-- projects view keeps the line. The lane already says idle, so the agents
	-- view draws no lamp either (user, 2026-11-07: "is a lamp valuable here?
	-- its inferred by the lane?"); the projects view, which mixes states, keeps
	-- it.
	local parts = Card.head_parts(ctx, agent)
	local row: { any } = {}
	if parts == nil then
		table.insert(row, U.lamp("idle"))
	end
	if parts ~= nil then
		for _, node in parts.lead do
			table.insert(row, node)
		end
	end
	table.insert(row, title_node(agent))
	local window = U.window_tag(agent.window)
	if window ~= nil then
		table.insert(row, window)
	end
	local pill = omp_pill(agent, ctx.now)
	if pill ~= nil then
		table.insert(row, pill)
	end
	local mark = draft_mark(ctx, agent)
	if mark ~= nil then
		table.insert(row, mark)
	end
	local dismissed = dismissed_mark(agent)
	if dismissed ~= nil then
		table.insert(row, dismissed)
	end
	table.insert(row, U.text("ar-card-age", Model.age(math.max(0, ctx.now - agent.since)), "age"))
	if open then
		local icon = git_icon(agent)
		if icon ~= nil then
			table.insert(row, icon)
		end
		table.insert(row, close_icon(agent))
	end
	local out: { any } = { main_area(agent, "is-row", row) }
	if open then
		local body: { any } = {}
		if parts == nil then
			table.insert(body, joined("ar-card-meta", "where", project_node(agent), if agent.cwd ~= "" then U.text("ar-card-cwd", agent.cwd, "cwd") else nil))
		end
		for _, node in with_subs(ctx, agent, open_text(ctx, agent)) do
			table.insert(body, node)
		end
		if #body > 0 then
			table.insert(out, body_area(agent, body))
		end
		table.insert(out, U.context_line(agent.context, agent.context_total))
		answer_area(ctx, agent, out)
	end
	return out
end

local function fleet_card(agent: C.Agent, now: number): { any }
	local row: { any } = { U.lamp(agent.state), title_node(agent) }
	local window = U.window_tag(agent.window)
	if window ~= nil then
		table.insert(row, window)
	end
	local pill = omp_pill(agent, now)
	if pill ~= nil then
		table.insert(row, pill)
	end
	if agent.state == "parked" then
		local project = project_node(agent)
		if project ~= nil then
			table.insert(row, project)
		end
		table.insert(row, unpark_icon(agent))
		return { row_area(agent, row) }
	end
	table.insert(row, U.text("ar-card-time", "exited", "time"))
	table.insert(row, close_icon(agent))
	return { row_area(agent, row) }
end

-- Stream folds and its segment picker refine the text beside a reply.
-- Their tap fields also let a drag start on a tool row without blurring it.
local function keep_stream(node: any)
	for _, child in node.c or {} do keep_stream(child) end
	local actions = if node.p ~= nil then node.p.actions else nil
	local act = if actions ~= nil then actions.click else nil
	if type(act) == "string" and string.match(act, "^stream%-") ~= nil then
		U.keep_tap(node, act)
	elseif type(act) == "string" and string.match(act, "^card=") ~= nil then
		-- A nested stream control must not also activate its enclosing card.
		node.p.actions.click = nil
	end
end

-- One card. Each lane remembers its own cursor card
-- (`ui.cursor[lane]`), but only the active lane (`ui.lane`) shows the outline
-- (`is-cursor`); another lane's card is only `is-remembered`. In the projects
-- view the card opened in place takes its cursor from `ui.cursor.projects`.
-- `role` is "head" or "tail" for the two cards of a loop pair (v_lanes.luau puts
-- them side by side and CSS joins them): the tail shows only its title, its
-- state and `waits on it`. Both keep their own `a<pane>` key.
-- `first` and `last` say the card is its lane's first or last; the open one
-- carries them (`is-first`, `is-last`), so it keeps the room of the header it
-- has no neighbour for empty and stays in the middle (carousel.css). `d` is
-- its signed distance from the open card of its lane, or of its project card
-- in the projects view (nil: none there), and `quiet` marks a card of a lane
-- without the open card under the `quiet` setting: the carousel's classes
-- (lib/carousel.luau).
function Card.member(ctx: C.ViewCtx, agent: C.Agent, role: string?, first: boolean?, last: boolean?, d: number?, quiet: boolean?): any
	local open = ctx.ui.open == agent.pane and ctx.glide_hold ~= agent.pane
	local remembered: boolean, cursor: boolean
	if ctx.ui.view == "projects" then
		remembered, cursor = false, ctx.ui.cursor.projects == agent.pane
	else
		remembered = ctx.ui.cursor[agent.lane] == agent.pane
		cursor = remembered and ctx.ui.lane == agent.lane
	end
	local kids: { any }
	local cached = false
	if agent.lane == "needs" then
		kids, cached = needs_card(ctx, agent, open)
	elseif agent.lane == "working" then
		kids = working_card(ctx, agent, open, role, d == 0 and ctx.ui.view ~= "projects")
	elseif agent.lane == "idle" then
		kids = idle_card(ctx, agent, open)
	else
		kids = fleet_card(agent, ctx.now)
	end
	-- Keep scroll drags on a field while a reply or search owns the keyboard.
	-- The wrappers are permanent, so editor paths do not change on focus.
	local typing = ctx.ui.search_open == true or ctx.ui.editing ~= nil
	for i, child in kids do
		if typing then keep_stream(child) end
		if child.p ~= nil and (child.p.key == "body" or child.p.key == "scroll") then
			-- The turn's prompt first, one scroll up (lib/v_prompt.luau).
			if open then Prompt.decorate(ctx, agent, child) end
			local wrapped = U.keep_scroll(child.p.class, child.c or {}, child.p.key, typing)
			wrapped.p.actions = child.p.actions
			kids[i] = wrapped
		elseif typing and child.p ~= nil and child.p.key == "main" then
			kids[i] = U.keep_tap(child, "head=" .. agent.pane)
		end
	end
	-- The last state of a send stays on its card after the agent moved lanes and
	-- the card has no reply area to show it; it goes right under the header. A
	-- card that shows a dialog's rows leaves it out: it was for an earlier turn.
	local replying = open and Model.takes_text(ctx.ui, agent) and agent.lane ~= "fleet"
	local draft = ctx.ui.drafts[tostring(agent.pane)]
	if not replying and draft ~= nil and Model.live(agent) == nil then
		local state = state_node(draft, false)
		if state ~= nil then
			table.insert(kids, if cached then 3 else 2, U.div("ar-card-state", { state }, "drafted"))
		end
	end
	local class = "ar-card is-" .. agent.lane
	if agent.lane == "fleet" then
		class ..= " is-" .. agent.state
	end
	if cursor then
		class ..= " is-cursor"
	elseif remembered then
		class ..= " is-remembered"
	end
	if open then
		class ..= " is-open"
		if first then
			class ..= " is-first"
		end
		if last then
			class ..= " is-last"
		end
	end
	if cached then
		class ..= " has-cache"
	end
	if ctx.arrived ~= nil and ctx.arrived[agent.pane] then
		class ..= " is-arrived"
	end
	if ctx.leaving ~= nil and ctx.leaving[agent.pane] then
		class ..= " is-leaving"
	end
	if ctx.glide_came ~= nil and ctx.glide_came.pane == agent.pane then
		class ..= " is-glide-came " .. ctx.glide_came.class
	end
	if open and ctx.glide_handed ~= nil and ctx.glide_handed.pane == agent.pane then
		class ..= " is-glide-handed " .. ctx.glide_handed.class
	end
	-- Its side question's answer shows (btw_box): on the phone the answer
	-- takes the card's height before the message does (cards.css).
	if open and ctx.btw ~= nil and ctx.btw.pane == agent.pane then
		class ..= " has-btw"
	end
	if is_dialog(agent) then
		class ..= " is-dialog"
	end
	if role ~= nil then
		class ..= " is-pair-" .. role
	end
	class ..= Carousel.classes(ctx.carousel, "a" .. agent.pane, d, quiet)
	if agent.lane == "idle" and (agent.dismissed or agent.seen) then
		class ..= " is-faded"
	end
	-- A right-click (or a touch and hold) on the card (menus.luau) opens its
	-- menu, except over its text fields, which keep their own (Paste).
	local node = U.el("div", {
		class = class,
		key = "a" .. agent.pane,
	}, U.menu_around_fields(kids, Menus.agent(agent, ctx.ui.view, ctx.now)))
	if open and ctx.glide_capture ~= nil then
		ctx.glide_capture.pane, ctx.glide_capture.node = agent.pane, node
	end
	return node
end

-- A card outside a lane: the projects view's open card, `d` 0 when the
-- carousel's project card holds it (its roll, lib/carousel.luau).
function Card.render(ctx: C.ViewCtx, agent: C.Agent, d: number?): any
	return Card.member(ctx, agent, nil, nil, nil, d)
end

-- One agent in a session of a closed window (the fleet lane's background
-- part): a row as a parked agent's is, with its lamp (working or idle), title
-- and, when idle, how long it has been quiet. Its project is left to its
-- sheets: in a 243px lane it left the title and itself a few letters each (a
-- sandbox, 2026-11-04). Its icons bring it here (Tern's `log-in` arrow, as
-- bring back is) and close it; a tap on the row asks to bring it here too. No
-- window call reaches it, so it has no open card, cursor or keys (README
-- *Agents in the background*).
function Card.background(ctx: C.ViewCtx, row: C.Background): any
	local pane = tostring(row.pane)
	local kids: { any } = {
		U.lamp(if row.working then "working" else "idle"),
		U.text("ar-card-title", row.title, "title"),
	}
	if not row.working then
		table.insert(kids, U.text("ar-card-time", Model.age(math.max(0, ctx.now - row.since)), "time"))
	end
	table.insert(kids, U.ibutton("bring", "log-in", "bring here (closes it there, resumes it in a new tab here)", "bg-here=" .. pane, "ar-card-x"))
	table.insert(kids, U.ibutton("close", "x", "close (ends its program)", "bg-close=" .. pane, "ar-card-x is-close"))
	return U.el("div", {
		class = "ar-card is-fleet is-background",
		key = "g" .. pane,
		actions = { menu = Menus.background(row) },
	}, {
		U.el("button", { key = "main", class = "ar-card-main is-row", actions = { click = "bg-here=" .. pane } }, kids),
	})
end

return Card
