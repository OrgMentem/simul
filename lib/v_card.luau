--!strict
-- One agent's card (wave 2, Agents view slice; CSS in cards.css). The lanes
-- draw it, and the projects view draws the open one in place of an agent's line.
--
-- The card's key is `a<pane>` and Contracts.path_card finds it. Its children
-- are keyed `cache` (its cache line, its top edge: Card.top_edge), `main` (the
-- header), `ask` (a dialog's rows and buttons), `body` (the open card's text,
-- its height clamped in CSS so it scrolls on its own), `ctx` (the open card's
-- context line), `quick` and `reply` > `editor`. `main` and `body` are the
-- card's tap area: a tap on an inactive card opens it; on the open card a tap
-- on its header (`main`, act `head=<pane>`) closes it, and a tap on its text
-- (`body`, act `card=<pane>`) leaves it open. The buttons inside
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
--           done/total`. Open: the whole to-do list and the last tool calls,
--           the context line, then the reply editor with stop in its send
--           slot while it is empty; its send asks how omp takes the text.
--   idle    one line: in the agents view the project's mark, the title, the
--           window tag and the draft and dismissed marks, with no lamp and no
--           age; the projects view adds the lamp and the age. Open: close, its
--           last message, the context line, the reply area (the projects
--           view adds where it runs).
--   parked  a parked agent (its pane in no tab), in the lane of its
--           activity: a row with the bring back icon; open: what it is,
--           where it runs, bring back and close (0.133.0: the fleet lane
--           went).
-- Untrusted agent text: never a link that runs anything (base.css hides Run).

local AskKeys = require("./ask_keys")
local Btw = require("./btw")
local C = require("./contracts")
local VCancelled = require("./v_cancelled")
local Carousel = require("./carousel")
local ComposerMark = require("./composer_mark")
local Arrival = require("./arrival")
local Keys = require("./keys")
local Images = require("./images")
local Menus = require("./menus")
local Model = require("./model")
local Palette = require("./palette")
local Reply = require("./reply")
local Route = require("./route")
local TextEdit = require("./textedit")
local ReturnKey = require("./return_key")
local U = require("./ui")
local VAsks = require("./v_asks")
local VQuick = require("./v_quick")
local Steps = require("./steps")
local Stream = require("./v_stream")
local Prompt = require("./v_prompt")
local ScrollMemory = require("./scroll_memory")
local VCold = require("./v_cold")
local CompactSheet = require("./compact_sheet")
local CtxBar = require("./ctx_bar")
local VDrawer = require("./v_drawer")
local Marks = require("./v_marks")
local Snooze = require("./snooze")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Card = {}

-- A card's cache edge and the class that replaces its own top border; the
-- moment omp compacts the agent while idle (Idle.moment) plays on it. A tap
-- on it is a tap on the header of card `pane` (a crew's, whose line is a
-- member's; Crew.card), else the agent's own.
function Card.cache_edge(agent: C.Agent, now: number, pane: number?): (any?, string)
	local line = U.cache_line(agent.cache, now, "head=" .. (pane or agent.pane), require("./idle").moment(agent.compaction, now))
	return line, if line ~= nil then " has-cache" else ""
end

-- The KEYS row for an act (the first one, or the first of `scope`); nil when
-- the table has none. Views use it to draw the caps of a button.
function Card.key(act: string, scope: string?, ctx: C.ViewCtx?): Keys.Key?
	for _, row in Keys do
		if row.act == act and (scope == nil or row.scope == scope) then
			return if ctx ~= nil then Route.binding(row, ReturnKey.sends(ctx.settings.return_key, ReturnKey.key_touch(ctx.ui))) else row
		end
	end
	return nil
end

local STATE_WORD: { [string]: string } = {
	working = "Working",
	waiting_input = "Waiting",
	idle = "Idle",
	parked = "Parked",
	exited = "Exited",
}

-- "waiting 3m", "working 12m": the time in the state. A needs-you card shows
-- the age alone: its reason label already names the state.
local function in_state(ctx: C.ViewCtx, agent: C.Agent): string
	-- A handoff's card says so, timed from the send (no turn runs).
	if agent.handing_off ~= nil then
		return "Handing off " .. Model.age(math.max(0, ctx.now - agent.handing_off))
	end
	-- A turn that only waits (its `wait` call), timed from the call.
	if agent.state == "working" and U.work(agent) == "waits" then
		local since = if agent.step ~= nil then agent.step.since else nil
		return "Waiting " .. Model.age(math.max(0, ctx.now - (since or agent.since)))
	end
	local word = STATE_WORD[agent.state] or agent.state
	return word .. " " .. Model.age(math.max(0, ctx.now - agent.since))
end

local function has_text(text: string): boolean
	return string.find(text, "%S") ~= nil
end

-- The text typed for the agent, a reply or an answer; a prediction the field holds unedited
-- is not a draft (no ✎ mark).
local function draft_text(ctx: C.ViewCtx, pane: number): string
	local draft = ctx.ui.drafts[tostring(pane)]
	local reply = if draft ~= nil then Reply.typed(draft) else ""
	return if has_text(reply) then reply else require("./field").typed(ctx.ui, pane)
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

local function reason_node(ctx: C.ViewCtx, agent: C.Agent): any?
	return U.reason(agent, ctx.settings.palette)
end

-- The pen mark of a draft that holds text.
local function draft_mark(ctx: C.ViewCtx, agent: C.Agent): any?
	if not has_text(draft_text(ctx, agent.pane)) then
		return nil
	end
	return U.el("span", { class = "ar-draft", key = "draft", title = "Draft", attrs = { ["aria-label"] = "Draft" } }, { U.icon("pen") })
end

local function title_node(agent: C.Agent): any
	return U.text("ar-card-title", agent.title, "title")
end

-- No older omp pill on a card (user, 2026-11-10: it took too much of the
-- header). `r` (the dock on a Mac), the view switch's hold (a phone) and the
-- card's menu manage restarts.

-- Every agent header uses this order: lead nodes, title, window tag, trail
-- nodes. Each caller owns its pills, marks, age and actions, and supplies the
-- original row props and tag so a compact row needs no extra wrapper.
function Card.head_row(props: { [string]: any }, title: any, window: string?, lead: { any }?, trail: { any }?, tag: string?): any
	local kids: { any } = {}
	if lead ~= nil then
		for _, node in lead do
			table.insert(kids, node)
		end
	end
	table.insert(kids, title)
	local window_tag = U.window_tag(window)
	if window_tag ~= nil then
		table.insert(kids, window_tag)
	end
	if trail ~= nil then
		for _, node in trail do
			table.insert(kids, node)
		end
	end
	return U.el(tag or "div", props, kids)
end

-- The corner icons (user, 2026-10-31). The × closes the agent (as `x`
-- does), on every card that has one: a working agent's close sheet asks
-- first; elsewhere the card leaves its lane and the close waits for the
-- undo time, its Undo in the one row (lib/close_undo.luau, 0.97.0). A
-- parked agent's row ends with bring back (as `b` does): an arrow into a tab,
-- Tern's `log-in` icon.
-- A working agent's stop interrupts at once (as `i` does, and as "interrupt
-- and send" always did): the turn ends, the agent keeps its partial
-- output and the pane stays. A stop right after a send from the same field
-- does nothing (Route.stop_ignored). While the stop is on its way the icon
-- breathes and takes no tap (`ctx.stopping`); the turn's end is the result.
-- It sits in the empty reply field's send slot, as a chat composer's stop
-- does (user, 2026-11-07: "chat ui typically puts the stop button in the
-- composer"), so the header keeps only the ×. An open working card with no
-- reply field keeps it at the top right; a folded card has none (open it,
-- or `i`).
local function stop_icon(ctx: C.ViewCtx, agent: C.Agent, class: string, field: boolean?): any
	local stopping = ctx.stopping ~= nil and ctx.stopping[agent.pane] == true
	local button = U.ibutton("interrupt", "stop", if stopping then "Stopping the turn" else "Stop (ends the turn, the pane stays)",
		if stopping then nil else "interrupt=" .. require("./shown").stop(agent, field == true), class .. (if stopping then " is-flying" else " ar-press"))
	if stopping then button.p.attrs["aria-disabled"] = "true" end
	return button
end

local function close_icon(agent: C.Agent): any
	return U.ibutton("close", "x", "Close (ends its program)", "sheet-close=" .. agent.pane, "ar-card-x is-close ar-press")
end

local function unpark_icon(agent: C.Agent): any
	return U.ibutton("unpark", "log-in", "Bring back (a new tab in this session)", "unpark=" .. agent.pane, "ar-card-x ar-press")
end

-- The muted check at the end of a dismissed agent's idle row, before its age:
-- the agent the check took out of the queue, until its state changes. An
-- automatic dismissal (the experimental `auto_dismiss` setting) reads `auto`
-- before the check, so a report that left the queue by itself is told apart.
local function dismissed_mark(agent: C.Agent): any?
	if not agent.dismissed then
		return nil
	end
	if agent.auto_dismissed then
		local label = "Dismissed by itself: the classifier found no request; back in the queue when it changes"
		return U.el("span", { class = "ar-card-dismissed is-auto", key = "dismissed", title = label, attrs = { ["aria-label"] = label } }, {
			U.text("ar-card-auto", "Auto", "auto"),
			U.icon("check"),
		})
	end
	local label = "Dismissed: back in the queue when it changes"
	return U.el("span", { class = "ar-card-dismissed", key = "dismissed", title = label, attrs = { ["aria-label"] = label } }, { U.icon("check") })
end

local function project_node(ctx: C.ViewCtx, agent: C.Agent): any?
	if agent.project == "" then
		return nil
	end
	return U.text("ar-card-project", C.project_label(ctx.settings, agent.project), "project")
end

-- The header parts (0.53.0; user, 2026-11-05, after the radar-trio
-- prototype: "A - mark. but no "working" pill - that's already expressed by
-- the column"). In the agents view a needs-you or working card has no meta
-- line under its title: its facts move into the header row.
--   lead   the project's mark (U.tile, in the project's colour as on the
--          projects view); the project's name in its tooltip. The unknown
--          project has none.
--   trail  the age as small text (a working-lane card that is not working
--          says its state: `idle 2m`), its state and age in its tooltip. A
--          needs-you card has no age (its cache bar says how long).
--   kind   a needs-you card's reason (0.159.0; user, 2026-11-18, prototype
--          kind-edge design F: the title gets the whole row). `badge` is its
--          glyph on the project tile's top right corner, in the reason's tone
--          (warning; error for failed; muted for unsure, finished and
--          awaits), in the row when the agent has no project; its tooltip
--          has the whole label, the age and `by rules` when the rules gave
--          the reason. `words` are the glyph and label with open to-dos as
--          `4/6`, which lead the card's need line (needs_card); a card with
--          no need line shows the badge alone.
--   spin   a working agent's spinner (0.189.0; user, 2026-11-20, prototype
--          work-badge design D: "what if they aren't within a pill - just the
--          spinner overlay?"). It sits bare on the tile's top right corner,
--          where a needs-you card has its badge, at 110 %, in Tern's colour
--          for running work; it leads the row when the agent has no project. A
--          working-lane card that is not working has none: its age says
--          `idle 2m`.
-- nil in the projects view: its card keeps the meta line (the project card
-- around it already names the project).
export type HeadParts = { lead: { any }, trail: { any }, words: any? }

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

-- The reason's badge and words (HeadParts); nil when the agent has none.
local function reason_marks(ctx: C.ViewCtx, agent: C.Agent, age: string): (any?, any?)
	local label = Model.reason_label(agent)
	if label == nil then
		return nil, nil
	end
	local reason = agent.reason
	local mark = Palette.mark(ctx.settings.palette, reason)
	local tip = label .. " · " .. age
	if reason ~= nil and reason.source == "rules" then
		tip ..= " · by rules"
	end
	local kids: { any } = {
		U.mark_icon(mark.icon, "ar-hd-ri", "i"),
		U.text("ar-hd-rl", string.match(label, "^(.-) · ") or label, "l"),
	}
	-- A classified turn that asks more than its main request: a quiet `+N`
	-- of the other asks (Model.more_requests; steps and waits never count).
	local more = Model.more_requests(agent)
	if more > 0 then
		table.insert(kids, U.text("ar-hd-rm", "+" .. more, "m"))
		tip ..= " · " .. more .. " more " .. (if more == 1 then "question" else "questions")
	end
	local todo = todos_short(agent)
	if todo ~= nil then
		table.insert(kids, U.text("ar-hd-rx", "· " .. todo, "x"))
	end
	local tone = " is-t-" .. mark.tone
	local badge = U.el("span", { class = "ar-hd-badge" .. tone, key = "reason", title = tip }, {
		U.mark_icon(mark.icon, "ar-hd-ri", "i"),
	})
	return badge, U.el("span", { class = "ar-hd-reason" .. tone, key = "kind", title = tip }, kids)
end

function Card.head_parts(ctx: C.ViewCtx, agent: C.Agent, star: { work: string?, title: string }?): HeadParts?
	if ctx.ui.view == "projects" then
		return nil
	end
	local lead: { any } = {}
	local trail: { any } = {}
	local label = C.project_label(ctx.settings, agent.project)
	local tile = U.tile(agent.project, ctx.logos, label, ctx.settings)
	local holder: any? = nil
	-- A folder that is gone names no project (the letter of its folder's name
	-- read as another project, user 2026-12-12).
	if agent.cwd_gone then
		holder = U.el("span", { class = "ar-hd-tile is-gone", key = "mark", title = "Its folder is gone: " .. agent.cwd },
			{ U.el("span", { class = "ar-ptile", key = "tile" }, { U.icon("folder-minus") }) })
		table.insert(lead, holder)
	elseif tile ~= nil then
		holder = U.el("span", {
			class = "ar-hd-tile is-c" .. tostring(U.tile_color(agent.project, ctx.settings)),
			key = "mark",
			title = "Project: " .. label,
		}, { tile })
		table.insert(lead, holder)
	end
	local age = Model.age(math.max(0, ctx.now - agent.since))
	-- A snoozed card keeps its needs-you header (0.79.0).
	local needs = agent.lane == "needs" or agent.snoozed == true
	local said = if needs then age else in_state(ctx, agent)
	local badge, words = nil, nil
	if needs then
		badge, words = reason_marks(ctx, agent, said)
	else
		local work = if star ~= nil then star.work else U.work(agent)
		if work ~= nil and holder ~= nil then
			holder.p.class ..= " has-badge"
			table.insert(holder.c, U.el("span", { class = "ar-hd-badge is-spin", key = "spin", title = if star ~= nil then star.title else said }, { U.star(work) }))
		elseif work ~= nil then
			table.insert(lead, 1, U.star(work))
		end
	end
	if badge ~= nil then
		if holder ~= nil then
			holder.p.class ..= " has-badge"
			table.insert(holder.c, badge)
		else
			badge.p.class ..= " is-free"
			table.insert(trail, badge)
		end
	end
	-- `new` at the row's end while the card is itself new (lib/arrival.luau):
	-- its header is the thing to tap.
	local new_chip = if needs then Arrival.head_chip(ctx, agent) else nil
	if new_chip ~= nil then
		table.insert(trail, 1, new_chip)
	end
	-- A needs-you card's header has no wait time: its cache bar says how long
	-- (user, 2026-11-06: "remove the wait time from the header").
	if needs then
		return { lead = lead, trail = trail, words = words }
	end
	-- Who started the turn is not in the header: the closed card's last body
	-- line names it (lib/v_marks.luau).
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
	return { lead = lead, trail = trail }
end

-- The card's tap area (Route.tap): the header (`main`) of a card with an open
-- form acts `head=<pane>`, so a tap on the open card's header closes it; the
-- open card's text (`body`) and a parked or exited agent's row act
-- `card=<pane>`, so a tap on the open card leaves it open. The buttons, links and
-- fields inside keep their own acts: Tern gives a click to the innermost
-- element with an act.
local function tap_area(tag: string, act: string, agent: C.Agent, key: string, class: string, kids: { any }): any
	return U.el(tag, {
		key = key,
		class = class,
		actions = { click = act .. "=" .. agent.pane },
	}, kids)
end

local function main_area(agent: C.Agent, class: string, kids: { any }): any
	return tap_area("button", "head", agent, "main", "ar-card-main " .. class, kids)
end

-- The open card's text, its height clamped (cards.css) so it scrolls on its
-- own. A div, so a drag selects its text and a touch drag scrolls it; a mouse
-- double click there selects a word and sends one click (a touch double tap
-- sends two).
-- `plain`: the reply has marks (lib/v_asks.luau), which take the taps.
local function body_area(agent: C.Agent, kids: { any }, plain: boolean?): any
	if plain then
		return U.el("div", { key = "body", class = "ar-card-body" }, kids)
	end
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
-- The options sit under the header, out of the card's tap area. Without a
-- live dialog the card shows the question and options as text only.

-- How long after an agent starts to wait the card takes a dialog it has not
-- read yet as loading: the window reads the pane's dialog within a look or
-- two (user, 2026-11-13: "answer in pane" showed as the ask loads).
local DIALOG_LOAD_S = 6

-- The line for a waiting agent whose dialog the card cannot show: loading
-- while the read may still come, else where to answer it.
local function pane_line(ctx: C.ViewCtx, agent: C.Agent): any
	local until_s = agent.since + DIALOG_LOAD_S
	local loading = ctx.now < until_s
	-- The list may not change by then: the roster's look draws the card again.
	if loading then ctx.ui.loading_until = math.min(ctx.ui.loading_until or until_s, until_s) end
	return if loading then U.div("ar-card-note", { U.wait_spinner("Loading the question") }, "answer")
		else U.button("answer", "Answer in its pane", "jump=" .. agent.pane, { class = "ar-press", title = "Go to the agent's pane" })
end

-- An HTML ask can reach the host before the window can read its controls.
-- Use only the form's prose and labels, never input values or saved answers.
local function form_prompt(pane: number, open: boolean): string?
	local form = require("./form_answers").source(pane)
	if form == nil then return nil end
	local first = form.fields[1]
	if not open and first ~= nil and has_text(first.question) then
		return U.clip(first.question, C.LIMIT.question)
	end
	local lines: { string } = {}
	for _, tab in form.tabs do
		if tab.fields[1] ~= nil and tab.fields[1] > C.LIMIT.fields then break end
		for _, text in tab.texts do
			table.insert(lines, text)
		end
		for _, index in tab.fields do
			if index > C.LIMIT.fields then break end
			local field = form.fields[index]
			if field.question ~= "" and field.question ~= lines[#lines] then
				table.insert(lines, field.question)
			end
			if #field.options > 0 then
				local labels: { string } = {}
				for i, option in field.options do
					if i > C.LIMIT.field_options then break end
					table.insert(labels, U.clip(option.label, C.LIMIT.option))
				end
				if #field.options > #labels then
					table.insert(labels, string.format("%d more in its pane", #field.options - #labels))
				end
				table.insert(lines, "Options: " .. table.concat(labels, " · "))
			end
		end
	end
	return if #lines > 0 then U.clip(table.concat(lines, "\n"), C.LIMIT.full_text) else nil
end

local function dialog_nodes(ctx: C.ViewCtx, agent: C.Agent, open: boolean): { any }
	local out: { any } = {}
	local dialog = agent.dialog
	local question = if dialog ~= nil then dialog.question else nil
	-- An omp agent's text can be its last reply, not what its dialog asks: the
	-- card keeps it, and says where the answer goes.
	local reply = false
	if question == nil or not has_text(question) then
		question = form_prompt(agent.pane, open)
		if question == nil then
			question, reply = agent.text, agent.program == nil or agent.program == "omp"
		end
	end
	local shown = question ~= nil and has_text(question)
	if shown then
		table.insert(out, U.text("ar-card-text", question, "question"))
	end
	if (reply or not shown) and agent.undrawn ~= true then
		table.insert(out, pane_line(ctx, agent))
	end
	if dialog ~= nil and #dialog.options > 0 then
		local left = if dialog.more ~= nil then string.format(" · %d more in its pane", dialog.more) else ""
		table.insert(out, U.text("ar-card-opts", "Options: " .. table.concat(dialog.options, " · ") .. left, "options"))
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
		return U.busy_spinner()
	end
	return U.el("span", { class = if picked then "ar-ask-mark is-on" else "ar-ask-mark" })
end


local function option_row(agent: C.Agent, n: number, label: string, live: C.Live, picked: boolean, answer: C.Answering?): any
	local chosen = answer ~= nil and answer.pick == n
	local class = "ar-ask-opt"
	if picked then
		class ..= " is-picked"
	end
	-- A back (omp's field closing) leaves the options as they were.
	if answer ~= nil and not chosen and answer.pick ~= "back" and answer.cancel ~= true then
		class ..= " is-off"
	end
	local act: string? = nil
	if answer == nil and not live.form then
		act = string.format(if live.multi then "answer-check=%d:%d" else "answer=%d:%d", agent.pane, n)
		-- The row names its question (an approval's: its call), so a tap never
		-- goes to the next one.
		act = act .. ":" .. AskKeys.id(Model.live(agent) :: C.Dialog, live)
	end
	local note = if live.note ~= nil and live.note.n == n then live.note.text else nil
	local text: { any } = { U.text("ar-ask-label", label, "label") }
	if note ~= nil then
		table.insert(text, U.div("ar-ask-noted", { U.icon("pen"), U.text("ar-ask-noted-t", note, "t") }, "note"))
	end
	local kids: { any } = { mark(picked, answer, chosen), U.el("span", { key = "txt", class = "ar-ask-txt" }, text) }
	if live.recommended == n then
		table.insert(kids, U.text("ar-ask-rec", "Recommended", "rec"))
	end
	-- ⌃n answers a dialog's options, not a form's.
	if not live.form then
		table.insert(kids, U.keycap({ scope = "cards", keys = { "⌃", tostring(n) }, label = "Option " .. n }))
	end
	local selectable = live.multi or live.form
	return U.el("button", {
		key = "o" .. n,
		class = class,
		title = if live.multi then "Check: " .. label else "Answer: " .. label,
		attrs = if selectable or answer ~= nil then {
			["aria-pressed"] = if selectable then tostring(picked) else nil,
			["aria-disabled"] = if answer ~= nil then "true" else nil,
		} else nil,
		actions = if act ~= nil then { click = act } else nil,
	}, kids)
end

-- Reply: quick replies, the editor, the draft state --------------------------------

local IN_FLIGHT: { [string]: boolean } = { sending = true, queued = true, confirming = true }
-- How omp holds a send to a working agent (C.Mode), as the short word beside
-- the clock: omp's own word for the way it goes, the word the choice after
-- the send shows (user, 2026-11-26: "should use consistent terms"). No
-- glyph pair tells them apart, so the two words stay.
local QUEUE_WAIT: { [string]: string } = { steer = "steer", follow_up = "after the turn" }

-- One line for a draft that is not a plain draft, over a dialog's own field
-- (`dialog_field`, which has no room inside for a mark) and on a card that
-- draws no reply field. In flight: the glyph that breathes (with how omp
-- holds a steer or follow-up). Failed: a red line with the cause, led by the
-- failed glyph that shakes once as the line appears (none for `delivery not
-- confirmed`, which is not a known failure). `shown`: the field carries a
-- plain send, so the line stays out. A `sent` line holds only a command's
-- consequence ("omp opened Models in its pane"), in the muted text colour: a
-- success shows as what it changed.
local function state_node(draft: C.Draft, shown: boolean, now: number): any?
	local state = draft.state
	local glyph = ComposerMark.glyph(draft)
	if glyph ~= nil then
		if shown and (draft.stopping or ComposerMark.quiet(draft)) then
			return nil
		end
		local kids: { any } = { U.wait_glyph(glyph, ComposerMark.label(draft), "g") }
		if draft.after_turn then
			table.insert(kids, U.text("ar-qwait", if draft.after_switch then "after the switch" else "after the turn", "mode"))
		elseif draft.mode ~= nil and QUEUE_WAIT[draft.mode] ~= nil and (state == "queued" or state == "confirming") and not ComposerMark.commanding(draft) then
			table.insert(kids, U.text("ar-qwait", QUEUE_WAIT[draft.mode], "mode"))
		end
		return U.el("div", { class = "ar-draft-state is-pending", key = "state" }, kids)
	end
	if state == "draft" or (state == "sent" and ComposerMark.quiet(draft)) then
		return nil
	end
	if state == "sent" then
		return U.text("ar-draft-state", draft.detail or "", "state")
	end
	if state == "unconfirmed" then
		return U.text("ar-draft-state is-bad", U.sentence(draft.detail or "Delivery not confirmed"), "state")
	end
	return U.el("div", { class = "ar-draft-state is-bad", key = "state" }, {
		U.fail_glyph(U.fresh(now, draft.failed_at), draft.failed_at),
		U.text("ar-draft-text", U.sentence(draft.detail or "Not sent"), "t"),
	})
end

-- The text field of the reply area and of a dialog's own answer or note: one
-- line when empty, growing a line at a time up to four, then scrolling inside
-- itself, so it never grows over the card's text or quick replies.
-- `live` says the draft's caret applies (a
-- closed dialog field shows a preview with the caret at its start); `decor`
-- marks pasted images in the reply field.
local function field_editor(ctx: C.ViewCtx, agent: C.Agent, draft: any, editing: boolean, text: string, placeholder: string, live: boolean, decor: any?): any
	local follow = false
	if editing and ctx.ui.sheet == nil then
		local path = if ctx.card_path then ctx.card_path(agent) else nil
		follow = require("./composer_scroll").follow(ctx, draft.buf, path)
	end
	return U.node("editor", {
		key = "editor",
		class = if editing then "ar-editor is-active" else "ar-editor",
		text = text,
		cursor = if live then TextEdit.cursor16(draft.buf) else 0,
		followCursor = follow,
		anchor = if live then TextEdit.anchor16(draft.buf) else nil,
		decor = decor,
		placeholder = placeholder,
		maxLines = 4,
	})
end

-- Own answers stay visible. A note editor covers its pencil while closed;
-- ask.<key>.target.editor keeps the tap focus while omp changes its step.
-- The open field's outcome sits above it.
-- `quiet`: a form's field, whose Next or Submit is the card's one primary
-- (kit C6), so its own send is a plain button.
local function dialog_field(ctx: C.ViewCtx, agent: C.Agent, key: string, placeholder: string, active: boolean, preview: string?, option: any?, quiet: boolean?): any
	local draft: any = if active then (require("./field").of(ctx.ui, agent, ctx.now)) else nil
	local editing = active and ctx.ui.editing == agent.pane
	local note = string.match(key, "^note%d+$") ~= nil
	local text = if active then Reply.text(draft) else preview or ""
	local kids: { any } = {}
	local state = if active then state_node(draft, true, ctx.now) else nil
	if state ~= nil then
		table.insert(kids, state)
	end
	table.insert(kids, field_editor(ctx, agent, draft, editing, text, if note and not active then "" else placeholder, active,
		if editing then Images.decor(text, draft.buf) else nil))
	if active and has_text(text) then
		local busy = draft.state == "sending" or draft.state == "queued" or draft.state == "confirming"
		local note_for = Model.note_for(ctx.ui, agent)
		local send = U.button("send", if note_for ~= nil then "Add note" else "Answer", if busy then nil else "send=" .. agent.pane, {
			class = (if quiet then "" else "is-primary") .. (if busy then " is-off" else " ar-press"),
			caps = Card.key("send", "editor", ctx),
		})
		if busy then
			send.p.attrs = { ["aria-disabled"] = "true", ["aria-label"] = if note_for ~= nil then "Sending your note" else "Sending your answer" }
		end
		table.insert(kids, send)
	end
	if note then
		local outer: { any } = {}
		if option ~= nil then
			table.insert(outer, option)
		end
		if not active then
			table.insert(kids, 1, U.el("span", { key = "pen", class = "ar-ask-pen" .. (if preview ~= nil then " is-noted" else ""), title = placeholder }, { U.icon("pen") }))
		end
		table.insert(outer, U.div(if not active and option ~= nil and option.p.actions ~= nil then "ar-note-target ar-press" else "ar-note-target", kids, "target"))
		return U.div("ar-ask-field ar-reply is-note is-" .. key .. (if active then " is-open" else " is-closed") .. (if editing then " is-active" else ""), outer, key)
	end
	return U.div("ar-ask-field ar-reply is-" .. key .. (if active then " is-open" else " is-closed") .. (if editing then " is-active" else ""), kids, key)
end

-- The dialog's button (Next, Submit, Show): it sends the checks, the review,
-- or shows a hidden question. While its own answer is on its way it keeps its
-- label and an arrow in it breathes (user, 2026-11-09, C11). Its caps show
-- ⌥⏎, or the Return key setting's send key while the dialog has the keys.
local function go_button(ctx: C.ViewCtx, agent: C.Agent, label: string, answer: C.Answering?, stamp: string?): any
	local mine = answer ~= nil and answer.pick == nil and not answer.done
	local dialog, live = Model.live(agent)
	local node = U.button("go", label, if answer ~= nil then nil
		else "answer-go=" .. agent.pane .. ":" .. AskKeys.button_id(agent, dialog :: C.Dialog, live :: C.Live, stamp), {
		class = if mine then "is-primary ar-ask-go is-waiting" elseif answer ~= nil and answer.pick ~= "back" then "is-primary ar-ask-go is-off" else "is-primary ar-ask-go" .. (if answer == nil then " ar-press" else ""),
		-- A field with the caret keeps ⏎ and drops ⌥⏎: no cap then.
		caps = if ctx.ui.editing == agent.pane then nil elseif AskKeys.active(ctx.ui, agent) then Card.key("dialog-send", "answer", ctx) else Card.key("answer-go", "cards"),
		title = if mine then "Sending your answer" else nil,
	})
	if answer ~= nil then
		node.p.attrs = { ["aria-disabled"] = "true", ["aria-label"] = if mine then "Sending your answer" else nil }
	end
	if mine then
		-- At the end, so the label and the key caps keep their places.
		table.insert(node.c, U.wait_glyph("send", "Sending your answer", "wait"))
	end
	return node
end

-- The dialog's back button (`answer-prev`): the previous question, or from the
-- Review the last one, as omp's ← and a form's ⇧⇥ (user, 2026-11-14: "it
-- needs a back button"). Its caps show `h` while the dialog has the keys.
-- `go` sits beside it; with no earlier question the go button alone.
local function nav_row(ctx: C.ViewCtx, agent: C.Agent, live: C.Live, answer: C.Answering?, go: any?): any?
	-- A swipe deck has no tabs and no Back (lib/ask.luau `read_deck`).
	local back = live.deck == nil and (live.step == "review" or (live.step == "question" and (live.at or 1) > 1 and (live.of or 0) > 1))
	if not back then
		return go
	end
	local prev = U.button("prev", "Back", if answer == nil then "answer-prev=" .. agent.pane else nil, {
		class = if answer ~= nil then "is-off" else "ar-press",
		caps = if AskKeys.active(ctx.ui, agent) then ({ keys = { "h" } } :: any) else nil,
		title = if live.step == "review" then "Back to the last question" else "Back to the previous question",
	})
	return U.div("ar-ask-nav", if go ~= nil then { prev, go } else { prev }, "nav")
end

-- The checks of a multi-select question as the card shows them: the ones being
-- made (`ui.checks`, kept for this question) or the dialog's own.
local function checks_of(ctx: C.ViewCtx, agent: C.Agent, dialog: C.Dialog, live: C.Live): { boolean }
	local checks = ctx.ui.checks
	local held = if checks ~= nil then checks[tostring(agent.pane)] else nil
	if held ~= nil and held.question == dialog.question and (held.ask == nil or held.ask == AskKeys.id(dialog, live)) then
		return held.picked
	end
	return live.picked
end

-- The row under the dialog keys' cursor (lib/ask_keys.luau).
local function cursor_on(node: any): any
	node.p.class ..= " is-keyed"
	return node
end

-- Whether the cursor's stop is `kind` (`n`, `fi` when they are given).
local function at_stop(stop: AskKeys.Stop?, kind: string, n: number?, fi: number?): boolean
	return stop ~= nil and stop.kind == kind and stop.n == n and stop.fi == fi
end

-- The dialog keys' stop on the dialog the card shows, or nil.
local function cursor_stop(ctx: C.ViewCtx, agent: C.Agent, dialog: C.Dialog, live: C.Live): AskKeys.Stop?
	local at = AskKeys.at(ctx.ui, agent, dialog, live)
	return if at ~= nil then AskKeys.stops(dialog, live)[at] else nil
end

-- A form's tab (live.fields): each field under its label; a choice's options
-- (a ring for one answer, a box for checks) and its own answer, a text
-- field's text. Taps change the card's own answers (lib/form_answers.luau);
-- Submit sends them.
local function form_nodes(ctx: C.ViewCtx, agent: C.Agent, dialog: C.Dialog, live: C.Live, answer: C.Answering?): { any }
	local rows: { any } = {}
	local stamp = AskKeys.field_id(agent, dialog, live)
	local fields = live.fields or {}
	local editing = ctx.ui.editing == agent.pane and Model.answer_field(ctx.ui, agent)
	local open_key = if editing then Model.answer_input_key(ctx.ui, agent) else nil
	local stop = cursor_stop(ctx, agent, dialog, live)
	for fi, field in fields do
		local group: { any } = {}
		if field.label ~= "" and (#fields > 1 or not string.find(dialog.question, field.label, 1, true)) then
			table.insert(group, U.text("ar-ask-of", field.label, "label"))
		end
		for i, label in field.options do
			-- A folded field's rows are its pills: each is its option's number.
			local n = if field.at ~= nil then field.at[i] else i
			-- The option's note shows under its label, as a plain ask's does.
			local note = if field.notes ~= nil then field.notes[tostring(n)] else nil
			local one = { form = true, multi = field.kind == "many", note = if note ~= nil then { n = n, text = note } else nil } :: any
			local chosen = answer ~= nil and answer.pick == "f" .. fi .. ":" .. n
			local row = option_row(agent, n, label, one, field.picked[i] == true, answer)
			row.p.actions = if answer == nil then { click = string.format("answer-field=%d:%d:%d", agent.pane, fi, n) .. stamp } else nil
			row.c[1] = mark(field.picked[i] == true, answer, chosen)
			if field.disabled ~= nil and field.disabled[n] then
				row.p.disabled, row.p.actions, row.p.title = true, nil, nil
				row.p.attrs["aria-disabled"] = "true"
				row.p.class ..= " is-off"
				table.insert(group, row)
				continue
			end
			if at_stop(stop, "option", n, fi) then
				cursor_on(row)
			end
			-- Each option's pencil opens its note, as a plain ask's row does
			-- (the phone has no `n`: user, 2026-11-13); the card keeps it.
			local noting = open_key == "note" .. n and Model.answer_input_group(ctx.ui, agent) == fi
			table.insert(group, dialog_field(ctx, agent, "note" .. n, "Add a note on " .. label .. "…", noting, note, row, true))
		end
		local left = require("./ask").more_line(field)
		if left ~= nil then
			table.insert(group, U.text("ar-card-note", left, "more"))
		end
		local key = "f" .. fi
		if field.kind == "text" then
			local node = dialog_field(ctx, agent, key, (if field.label ~= "" then field.label else "Your answer") .. "…", open_key == key, field.value, nil, true)
			table.insert(group, if at_stop(stop, "field", nil, fi) then cursor_on(node) else node)
		elseif field.other then
			local node = dialog_field(ctx, agent, key, "Your own answer…", open_key == key, field.own, nil, true)
			table.insert(group, if at_stop(stop, "field", nil, fi) then cursor_on(node) else node)
		end
		-- What omp found wrong with the field at Submit ("Enter a number"),
		-- small and in the error colour (the call stream's failure class:
		-- the styles are at Tern's size limit, tests/styles.test.sh).
		if field.error ~= nil then
			table.insert(group, U.text("ar-s-bad", field.error, "err"))
		end
		table.insert(rows, U.div(if field.kind == "many" then "ar-ask is-multi" else "ar-ask", group, "g" .. fi .. stamp))
	end
	if live.more ~= nil and live.more > 0 then
		table.insert(rows, U.text("ar-card-note", string.format("%d more field%s in its pane", live.more, if live.more == 1 then "" else "s"), "more"))
	end
	table.insert(rows, nav_row(ctx, agent, live, answer, go_button(ctx, agent, live.submit or "next", answer, stamp)))
	return rows
end

-- How many of a console's last rows a closed card shows.
local CONSOLE_CLOSED_ROWS = 2

-- omp's console (C.Live.screen): the command, then its last rows (the
-- prompt last; a closed card shows CONSOLE_CLOSED_ROWS), then a field whose
-- text goes to the program with Return when omp takes it for that console
-- (`live.input`; lib/ask.luau's header), and the way to the pane. A
-- minimized console (`live.job`) has no rows to show: Show opens it in the
-- pane, and the card then shows its rows.
local function console_nodes(ctx: C.ViewCtx, agent: C.Agent, dialog: C.Dialog, live: C.Live, open: boolean, head: { any }, rows: { any })
	table.insert(head, U.text("ar-card-text", dialog.question, "question"))
	local screen = live.screen
	if screen ~= nil and not open then
		local lines = string.split(screen, "\n")
		screen = table.concat(lines, "\n", math.max(1, #lines - CONSOLE_CLOSED_ROWS + 1))
	end
	if screen ~= nil and screen ~= "" then
		table.insert(head, U.text("ar-ask-screen", screen, "screen"))
	end
	local field = live.job == nil and live.input ~= nil
	local jump = U.button("pane", "Answer in its pane", "jump=" .. agent.pane, { class = if live.job == nil and not field then "is-primary ar-press" else "ar-press", title = "Go to the agent's pane: the program takes its answer there" })
	if field then
		table.insert(rows, dialog_field(ctx, agent, Model.answer_input_key(ctx.ui, agent), "Type to the program…", true))
		table.insert(rows, jump)
	elseif live.job ~= nil then
		table.insert(rows, U.text("ar-card-note", "Minimized in its pane", "minimized"))
		local show = U.button("show", "Show", "console-show=" .. agent.pane .. ":" .. live.job, { class = "is-primary ar-press", title = "Open the console in the pane again" })
		table.insert(rows, U.div("ar-ask-nav", { show, jump }, "nav"))
	else
		table.insert(rows, jump)
	end
end

-- Dialog fields keep their keys through the asynchronous switch to omp's
-- custom-answer or note step. Other fields disappear, not the tapped editor.
local function live_nodes(ctx: C.ViewCtx, agent: C.Agent, dialog: C.Dialog, live: C.Live, card_open: boolean): ({ any }, any)
	local answer = Model.answering(ctx.ui, agent)
	local head: { any } = {}
	local rows: { any } = {}
	local step = live.step
	if step == "question" and answer ~= nil and (answer.pick == "other" or answer.pick == "note") and answer.cancel ~= true then
		step = if answer.pick == "note" then "note" else "custom"
	end
	if step == "console" then
		console_nodes(ctx, agent, dialog, live, card_open, head, rows)
	elseif step == "review" then
		-- omp's notice: "All set · …", or "1 answer needs a fix · Submit opens
		-- the first" in the warning colour.
		local fix = live.notice ~= nil and string.find(live.notice, "a fix", 1, true) ~= nil
		table.insert(head, U.text(if fix then "ar-card-text ar-reason-i" else "ar-card-text", live.notice or "The answers", "question"))
		for i, row in live.answers or {} do
			table.insert(rows, U.div("ar-ask-row", { U.text("ar-ask-q", row.k, "k"), U.text("ar-ask-a", row.v, "v") }, "r" .. i))
		end
		local go = go_button(ctx, agent, live.submit or "Submit", answer)
		table.insert(rows, nav_row(ctx, agent, live, answer, if AskKeys.active(ctx.ui, agent) then cursor_on(go) else go))
	elseif step == "hidden" then
		table.insert(head, U.text("ar-card-text", dialog.question, "question"))
		table.insert(head, U.text("ar-card-note", "Hidden in its pane", "hidden"))
		local go = go_button(ctx, agent, "Show", answer)
		table.insert(rows, if AskKeys.active(ctx.ui, agent) then cursor_on(go) else go)
	else
		-- omp's field shows no place line, so the card's field step shows none.
		local field_step = step == "custom" or step == "note"
		if not field_step and live.at ~= nil and live.of ~= nil and live.of > 1 then
			local place = string.format("Question %d of %d", live.at, live.of)
			if live.tab ~= nil and live.tab ~= "" then
				place ..= " · " .. live.tab
			end
			table.insert(head, U.text("ar-ask-of", place, "of"))
		end
		table.insert(head, U.text("ar-card-text", dialog.question, "question"))
		-- omp's approval of a tool call: the call, as its pane shows it.
		local unread = Model.unread_call(ctx.ui, agent, live)
		if live.key ~= nil and live.screen ~= nil then
			local call = live.screen
			if unread then
				local lines = string.split(call, "\n")
				call = require("./progress").clip(table.concat(lines, "\n", 1, math.min(C.LIMIT.approval_closed, #lines)), C.LIMIT.question)
			end
			table.insert(head, U.text("ar-ask-screen", call, "screen"))
		end
		if unread then
			table.insert(rows, U.text("ar-card-note", "Open the card to read the whole call", "unread"))
		elseif live.form and step == "question" then
			for _, row in form_nodes(ctx, agent, dialog, live, answer) do
				table.insert(rows, row)
			end
		elseif field_step then
			local note = step == "note"
			local option = Model.note_for(ctx.ui, agent)
			local what = if note then "A note on " .. (if option ~= nil and option ~= "" then option else "The answer") else "Your own answer"
			table.insert(head, U.text("ar-card-note", what, "custom"))
			local field_key = Model.answer_input_key(ctx.ui, agent)
			local open = dialog_field(ctx, agent, field_key, if note then "Your note on " .. (option or "The answer") .. "…" else "Your answer…", true)
			-- A form option's note keeps its field's group around it, so the
			-- tapped editor keeps its path (and the phone its keyboard).
			local group = Model.answer_input_group(ctx.ui, agent)
			table.insert(rows, if group ~= nil then U.div("ar-ask", { open }, "g" .. group) else open)
			table.insert(rows, U.button("back", "Back to the options", if answer == nil then "answer-back=" .. agent.pane else nil, {
				class = if answer ~= nil then "is-off" else "ar-press",
			}))
		else
			local picked = if live.multi then checks_of(ctx, agent, dialog, live) else live.picked
			local stop = cursor_stop(ctx, agent, dialog, live)
			for n, label in dialog.options do
				local note = if live.note ~= nil and live.note.n == n then live.note.text else nil
				local row = option_row(agent, n, label, live, picked[n] == true, answer)
				-- A deck's card takes no note: its rows are its verdicts alone.
				-- Nor does omp's selector, whose rows the dialog keys still reach.
				if live.deck ~= nil then
					table.insert(rows, row)
				elseif live.bare then
					table.insert(rows, if at_stop(stop, "option", n) then cursor_on(row) else row)
				else
					table.insert(rows, dialog_field(ctx, agent, "note" .. n, "Add a note on " .. label .. "…", false, note, if at_stop(stop, "option", n) then cursor_on(row) else row))
				end
			end
			if live.more ~= nil and live.more > 0 then
				table.insert(rows, U.text("ar-card-note", string.format("%d more option%s in its pane", live.more, if live.more == 1 then "" else "s"), "more"))
			end
			if live.other then
				local other = dialog_field(ctx, agent, "other", "Your own answer…", false, live.own)
				table.insert(rows, if at_stop(stop, "other") then cursor_on(other) else other)
			end
			if live.key ~= nil and live.notice ~= nil then
				table.insert(rows, U.text("ar-card-note", live.notice, "notice"))
				table.insert(rows, U.button("pane", "Answer in its pane", "jump=" .. agent.pane, { class = "ar-press", title = "Go to the agent's pane" }))
			end
			local go = if live.multi then go_button(ctx, agent, live.submit or "next", answer) else nil
			local nav = nav_row(ctx, agent, live, answer, go)
			if nav ~= nil then
				table.insert(rows, nav)
			end
		end
	end
	return head, U.div(if live.multi and step == "question" then "ar-ask is-multi" else "ar-ask", rows, C.ask_key(agent))
end

-- What made omp write a later reply of the turn, as a line before it.
local function after_line(kinds: { string }, key: string): any
	return U.text("ar-card-after", "After " .. C.after_label(kinds), key)
end

-- An earlier reply of the turn longer than Prompt.CLAMP_LINES is cut to
-- those lines under a fade once a later reply follows it (user, 2026-11-16:
-- "the prior ones should probably auto-collapse when new ones land, so the
-- user can expand them … with a faded bottom edge like the user's prompt
-- bubble"). A tap opens it, another cuts it again (`stream-toggle`, as the
-- prompt bubble). Its fold id hashes the reply's length and head, so it
-- holds while the turn's list of replies drops its older entries.
local function reply_id(text: string): string
	local h = #text
	for i = 1, math.min(#text, 160) do
		h = (h * 33 + string.byte(text, i)) % 2147483647
	end
	return "r" .. tostring(h)
end

-- A reply the card holds only the end of (a feed cuts one past 6 000 code
-- points) starts at its first whole line, under a note that its start is in
-- the pane: an ellipsis before a half word read as a fault (user, 2026-11-19:
-- "why did this segment start with an elipsis?").
local function earlier_reply(ctx: C.ViewCtx, agent: C.Agent, reply: C.Reply, key: string): any
	local text = reply.text
	local kids: { any } = {}
	if reply.cut then
		local nl = string.find(text, "\n", 1, true)
		if nl ~= nil and nl < #text then
			text = string.sub(text, nl + 1)
		end
		table.insert(kids, U.text("ar-card-note", if agent.undrawn == true then "Its start shows in its pane after a restart" else "Its start is in the pane", "start"))
	end
	-- A reply that lost its start may also have lost a fence's opener.
	if Prompt.text_lines(text) <= Prompt.CLAMP_LINES then
		table.insert(kids, U.agent_md(agent, text, "md", reply.cut))
		return U.div("ar-earlier", kids, key)
	end
	local id = reply_id(reply.text)
	local opened = ctx.ui.folds ~= nil and ctx.ui.folds[tostring(agent.pane) .. ":" .. id] == true
	-- A chevron under the text says it opens (down) or cuts again (up), as
	-- the `asks` tray's fold does; on the cut reply it sits on the fade. The
	-- cut preview hides part of the code, so Run waits until it opens.
	table.insert(kids, U.agent_md(agent, text, "md", reply.cut or not opened))
	table.insert(kids, U.el("span", { class = "ar-earlier-chev", key = "chev" }, { U.icon(if opened then "chev-up" else "chev") }))
	local node = U.div("ar-earlier is-cuttable" .. (if opened then " is-open" else " is-cut"), kids, key)
	node.p.actions = { click = "stream-toggle=" .. tostring(agent.pane) .. ":" .. id }
	return node
end

-- The list's own text on an open card. It is drawn as the whole message is, so
-- the message that takes its place only adds to it.
local function list_text(agent: C.Agent): any
	return U.agent_md(agent, agent.markdown or agent.text or "", "text", true)
end

-- The whole message of the open card, from the detail the block read for it.
-- With no detail yet the list's own text (at most LIMIT.text) stands in, also
-- while the whole message loads or when it cannot be read (user, 2026-12-23:
-- "stuck with loading spinners and no content": each reload of the host half
-- reads the transcripts again, one at a time). An
-- agent Tern no longer draws has a blank pane: the notes never send you there.
-- A turn of several replies (a rule check or an advisor made omp go on) shows
-- them all in order, each later one led by what made omp write it; the
-- earlier ones are cut (earlier_reply). Replies omp wrote before your newest
-- answer in the turn carry `ar-pre-ans`: Prompt.decorate puts the answers
-- bubble after them, where you answered (user, 2026-12-09: "the initial
-- collapsed section here actually occurred prior to the response to the ask
-- shown in the bubble"). Each "After …" line stays with the reply it leads:
-- the card does not know whether its event came before your answer.
-- `held`: the earlier replies that the work over the text holds, by place.
local function open_text(ctx: C.ViewCtx, agent: C.Agent, held: { [number]: boolean }?): { any }
	local detail = ctx.detail
	local blank = agent.undrawn == true
	if detail == nil or detail.pane ~= agent.pane then
		if agent.text ~= nil and agent.text ~= "" then
			return { VAsks.reply(ctx, agent, "text") or list_text(agent) }
		end
		return {}
	end
	-- A turn you ended by cancelling its ask: what the agent said with it
	-- ("" for nothing), then the question (lib/v_cancelled.luau).
	local cancelled = if VCancelled.shows(detail) then detail.cancelled else nil
	if detail.text ~= nil or cancelled ~= nil then
		local out: { any } = {}
		local answered = if detail.stream ~= nil then detail.stream.answers_at else nil
		local pre = false
		for i, reply in detail.earlier or {} do
			if held ~= nil and held[i] then continue end
			if reply.after ~= nil then
				table.insert(out, after_line(reply.after, "after" .. i))
			end
			pre = answered ~= nil and reply.at ~= nil and reply.at < answered
			local node = earlier_reply(ctx, agent, reply, "reply" .. i)
			if pre then node.p.class ..= " ar-pre-ans" end
			table.insert(out, node)
		end
		if detail.after ~= nil then
			table.insert(out, after_line(detail.after, "after"))
		end
		-- A prompt, answer or rewind still needs the text box that
		-- Prompt.decorate fills, even when the turn has no final text.
		local stream = detail.stream
		local prompt = stream ~= nil and (stream.started ~= nil or stream.prompt ~= nil or (stream.answers ~= nil and #stream.answers > 0)
			or stream.answers_cancelled == true or agent.rewound ~= nil)
		if detail.text ~= nil and (detail.text ~= "" or (cancelled == nil and prompt)) then
			-- What it asks, marked where the agent wrote it (lib/v_asks.luau).
			table.insert(out, VAsks.reply(ctx, agent, "text") or U.agent_md(agent, detail.text, "text", detail.cut))
			if detail.cut then
				table.insert(out, U.text("ar-card-note", if blank then "The rest shows in its pane after a restart" else "The rest is in the pane", "cut"))
			end
		end
		local box = if cancelled ~= nil then VCancelled.block(ctx, agent, cancelled) else nil
		if box ~= nil then
			table.insert(out, box)
		end
		return out
	end
	local out: { any } = {}
	local short = agent.text ~= nil and agent.text ~= ""
	if short and (detail.pending or detail.unavailable) then
		table.insert(out, list_text(agent))
	end
	if detail.unavailable then
		if not blank then
			table.insert(out, U.text("ar-card-note", if short then "Whole message unavailable · open the pane" else "Message unavailable · open the pane", "note"))
		end
	elseif detail.pending then
		table.insert(out, U.div("ar-card-note", { U.wait_spinner("Loading the message") }, "note"))
	end
	return out
end

-- The message an agent that waits on a dialog wrote with its question (the
-- text before its ask call), from the detail the block read for the open
-- card. Nothing until it is read: the list's text is Tern's last message,
-- which can be an older turn's. Read from the transcript, it comes as its
-- posts, folded (lib/v_ask_posts.luau).
local function said_text(ctx: C.ViewCtx, agent: C.Agent): { any }
	local detail = ctx.detail
	if detail == nil or detail.pane ~= agent.pane or detail.text == nil or detail.text == "" then
		return {}
	end
	local asked = require("./v_ask_posts")
	return asked.nodes(ctx, agent, detail) or open_text(ctx, agent, asked.held(agent, detail))
end

-- The to-do marks of the open working card: Tern's icons, as the stream's
-- tool calls use; pending's "" is a ring (CSS, `ar-todo-m is-dot`).
local MARK: { [string]: string } = {
	completed = "check",
	in_progress = "chev-r",
	blocked = "slash-circle",
	abandoned = "minus",
	pending = "",
}

local function todo_mark(name: string): any
	return U.mark_icon(if name ~= "" then name else nil, "ar-todo-m", "m")
end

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
					U.el("span", { class = "ar-todo-m", key = "m" }, { U.icon("chev") }),
					U.text("ar-phase-t", phase.name, "t"),
					U.text("ar-phase-n", count, "n"),
				}, "p" .. i))
			end
			for _, task in phase.tasks do
				n += 1
				local status = if MARK[task.status] ~= nil then task.status else "pending"
				table.insert(rows, U.div("ar-todo is-" .. status .. (if phase.name ~= "" and #phases > 1 then " is-phased" else ""), {
					todo_mark(MARK[status]),
					U.text("ar-todo-t", task.text, "t"),
				}, "t" .. n))
			end
		else
			n += #phase.tasks
			local done = closed == #phase.tasks
			table.insert(rows, U.div("ar-phase" .. (if done then " is-done" else " is-later"), {
				todo_mark(if done then "check" else ""),
				U.text("ar-phase-t", if phase.name ~= "" then phase.name else "To-dos", "t"),
				U.text("ar-phase-n", count, "n"),
			}, "p" .. i))
		end
	end
	return U.div("ar-todos", { U.div("ar-todo-list", rows, "list") }, "todos")
end

local TOOL_ICON: { [string]: string } = {
	bash = "terminal", eval = "terminal", read = "file", edit = "brush-pen", write = "brush-pen", ast_edit = "brush-pen",
	grep = "search", find = "search", glob = "search", search = "search", ast_grep = "search",
	web_search = "globe", fetch = "globe", browser = "globe", task = "users", todo = "list-checks",
}

-- A tool call as a short line in plain words (0.87.0, lib/steps.luau:
-- "Searching the code", not `rg -n …`): its kind's icon and the words. A tap
-- on a stream line shows its input. An omp `agent://` call (a message to a
-- subagent, its result) takes the subagents' icon, not a file's.
-- Exported for the card's main area.
function Card.tool_summary(tool: C.Tool): (string, string)
	local name = string.lower(tool.name)
	local icon = if Steps.agent_call(tool) ~= nil then "users" else TOOL_ICON[name] or (if string.find(name, "^browse") then "globe" else "wrench")
	return icon, Steps.words(tool)
end

-- Builders shared with the working card's stream and plan hovercard.
local KIT: Stream.Kit = { todo_nodes = todo_nodes, tool_summary = Card.tool_summary, owed = function(ctx, panes) return Card.owed(ctx, panes) end }

-- How a working agent takes the text (C.Mode), after its send (user,
-- 2026-11-04: "after send present an option with omp's different injection
-- methods"): steer is omp's ⏎ while it works, after the turn its ⌃Q
-- follow-up, and interrupt stops the turn first. ⌘⏎ again steers.
-- omp's delivery modes keep omp's lowercase words (kit C9 exception).
-- Three equal cells in one row, the icon over the word (user, 2026-11-26,
-- of prototype/send-modes: the one row that does not break on the phone),
-- with no question line and no Back: an edit of the text or a tap in the
-- field closes the choice (roster.luau `edit_key`, `on_focus`; lib/native),
-- and so does esc. The dock names the keys; caps would add a line.
local MODES: { { mode: C.Mode, label: string, icon: string, title: string } } = {
	{ mode = "steer", label = "steer", icon = "send", title = "omp takes it at its next step, after the running tool (⏎ in omp)" },
	{ mode = "follow_up", label = "after the turn", icon = "clock", title = "omp takes it when this turn ends (⌃Q in omp)" },
	{ mode = "interrupt", label = "interrupt and send", icon = "stop", title = "Stops the turn now, then sends it" },
}

local function mode_row(agent: C.Agent, draft: C.Draft): any
	local kids: { any } = {}
	for _, choice in MODES do
		if choice.mode ~= "interrupt" and not Model.has_composer(agent) then continue end
		table.insert(kids, U.el("button", {
			key = choice.mode,
			class = "ar-btn ar-press" .. (if choice.mode == "steer" then " is-on" elseif choice.mode == "interrupt" then " is-danger" else ""),
			title = choice.title,
			actions = { click = "send=" .. require("./shown").send(agent.pane .. ":" .. choice.mode, draft) },
		}, { U.icon(choice.icon), U.text("ar-btn-l", choice.label, "l") }))
	end
	return U.div("ar-modes", kids, "modes")
end

-- The sends omp holds in its queue, pinned over the field, oldest first,
-- each with how the agent takes it (user, 2026-11-04: "queued messages should
-- be pinned at the top of the composer, but leave the composer empty so the
-- user can add new items to the queue, or edit/recall older ones"). The newest
-- in omp's order (its steers, then the follow-ups) has the pencil on the one
-- omp's Edit gives back (its last steer, else its last follow-up); the
-- others come back in turn. One that did not go through says why, with
-- its pencil (the text back in the field) and a × that drops it; one omp did
-- not give back says so in its row (`refusal`). The rows stay above the field
-- (`reply_area`): they hold your messages and their buttons. A card with no
-- field (`off`) shows those omp does not hold, each to copy or drop.
local function queue_rows(agent: C.Agent, draft: C.Draft, now: number, off: boolean?): { any }
	local rows: { any } = {}
	local flights = draft.flights
	if flights == nil or #flights == 0 then
		return rows
	end
	local newest = Reply.newest_held(draft)
	for i, flight in Reply.queue_order(draft) do
		-- An exited agent holds nothing, whatever the row's last receipt said.
		local held = Reply.held(flight) and not (off and agent.state == "exited")
		if off and held then continue end
		-- A console's text (a password, maybe) is not shown; Copy and Back have it.
		local line = if (flight :: any).console ~= nil then "Text typed for a console" else (string.gsub(flight.text, "%s*\n%s*", " ↵ "))
		local value = tostring(agent.pane) .. ":" .. flight.id
		-- A clock leads a held send and breathes while omp holds it (C11); a
		-- send that did not go through leads with the failed glyph, which
		-- shakes once as the row appears. `delivery not confirmed` is not a
		-- known failure, so it keeps the plain corner arrow.
		local lead: any
		if held then
			local title = if flight.mode ~= nil and ComposerMark.QUEUE_TITLE[flight.mode] ~= nil then ComposerMark.QUEUE_TITLE[flight.mode] else "Queued: omp holds it"
			lead = U.wait_glyph("clock", title, "g")
		elseif flight.state == "unconfirmed" then
			lead = U.icon("corner-down-right")
		else
			lead = U.fail_glyph(U.fresh(now, flight.failed_at), flight.failed_at)
		end
		local kids: { any } = { lead, U.text("ar-qtext", line, "text") }
		if held then
			if flight.refusal ~= nil then
				table.insert(kids, U.text("ar-qwait is-bad", U.sentence(flight.refusal), "wait"))
			elseif flight.mode ~= nil and QUEUE_WAIT[flight.mode] ~= nil then
				table.insert(kids, U.text("ar-qwait", QUEUE_WAIT[flight.mode], "wait"))
			end
		else
			table.insert(kids, U.text("ar-qwait is-bad", U.sentence(flight.detail or (if Reply.held(flight) then "Delivery not confirmed" else "Not sent")), "wait"))
		end
		if off then
			table.insert(kids, U.ibutton("copy", "copy", "Copy the message", "copy-row=" .. value, "ar-qbtn"))
		elseif not held or (newest ~= nil and newest.id == flight.id) then
			local taking = draft.recalling == flight.id
			local title = if taking then "Taking it back" elseif held then "Take it back to edit" else "Back to the field"
			local pencil = U.ibutton("edit", "pen", title, if taking then nil else "recall=" .. value, if taking then "ar-qbtn is-flying" else "ar-qbtn")
			if taking then pencil.p.attrs["aria-disabled"] = "true" end
			table.insert(kids, pencil)
		end
		if not held then
			table.insert(kids, U.ibutton("drop", "x", "Drop it", "unqueue=" .. value, "ar-qbtn"))
		end
		-- Keyed by its send, so a row omp just took is the node that drops in,
		-- whatever its place in omp's order.
		local fresh = flight.pinned ~= nil and now - flight.pinned <= 3
		local key = "q" .. string.gsub(flight.id, "%.", "-")
		table.insert(rows, U.div("ar-qitem" .. (if held then "" else " is-bad") .. (if fresh then " is-new" else ""), kids, key))
	end
	return rows
end

-- The reply area: the held sends, the editor, and the buttons inside it;
-- under the field only the modes while you pick one. What a send does or did
-- shows in the field itself (lib/composer_mark.luau), so nothing comes or
-- goes between the quick row and the field. The phone shows the editor too:
-- a tap on it opens the keyboard. omp's prediction fills the empty field
-- (Reply.sync), in its own style (`is-predicted`) until you edit it; the ×
-- over the field's end empties it. A working agent's send shows the modes in
-- place of the send button, and its empty field holds stop in the send's
-- slot (stop_icon).
local function reply_area(ctx: C.ViewCtx, agent: C.Agent, draft: C.Draft, chips: boolean): (any, any?)
	local text = Reply.text(draft)
	local filled = has_text(text)
	local flying = IN_FLIGHT[draft.state] == true
	-- Text held for "interrupt and send" waits for the turn to stop, and a
	-- command omp refuses while it works for the turn to end.
	local busy = flying or draft.stopping == true or draft.after_turn == true
	local editing = ctx.ui.editing == agent.pane
	local predicted = draft.predicted ~= nil
	-- A resend (lib/resend.luau) uses the field's own buttons: × cancels the
	-- edit, the arrow rewinds and sends; it has no send modes.
	local resend = draft.resend
	local choosing = filled and not busy and resend == nil and ctx.ui.choosing == agent.pane and Model.steers(agent)
	local send_act = if busy then nil else "send=" .. require("./shown").send(tostring(agent.pane), draft)
	local send_class = if busy then "is-off" else "is-on"
	local kids: { any } = {}
	local typed_send = draft.quick == nil
	local stack = queue_rows(agent, draft, ctx.now)
	if #stack > 0 then
		table.insert(kids, U.div("ar-queue", stack, "queue"))
	end
	-- A held cold send's step, by the roster's own state: a crew member's view
	-- draws with a copy of it.
	local ui = ctx.ui_root or ctx.ui
	local step, waiting = VCold.step(ui, agent.pane), VCold.waiting(ui, agent.pane)
	-- The arrow shows it only when it holds the field's own message.
	local mine = VCold.own(ui, agent.pane)
	local another = not mine and (step ~= nil or waiting)
	if another and step == nil then
		step = { glyph = "clock", label = "Another message waits to go", id = "waiting" }
	end
	local RewindCard = require("./rewind_card")
	local mark = ComposerMark.of(ctx, agent, draft, { filled = filled, chips = chips, step = step, beside_step = another, rewind = RewindCard.mark(ctx, agent) })
	local clear_act, clear_label = nil, nil
	if resend ~= nil then
		if resend.going == nil then
			clear_act, clear_label = "resend-cancel=" .. agent.pane, "Cancel the edit"
		end
	elseif filled and not flying and (Reply.has_words(draft) or draft.stopping or draft.after_turn) then
		clear_act = "clear=" .. agent.pane
		clear_label = if draft.stopping or draft.after_turn then "Do not send it" elseif predicted then "Clear omp's guess" else "Clear the field"
	end
	-- The empty field that offers omp's guess (Reply.ghost) takes it with the
	-- button where the × was, and shows the next of several where the send
	-- arrow was: quiet, as it sends nothing (user, 2026-12-14: "a tab button
	-- where the x was to take it, and a right chevron where the send button
	-- is to see the next hint").
	local ghost = Reply.ghost(draft)
	local offers = not filled and resend == nil and ghost ~= nil
	local count = if offers then Reply.guess_count(draft) else 0
	-- The mark takes the lead slot, where × and ⇥ sit: a failure or a warning
	-- takes their place (a tap ends it and they are back), but never the
	-- resend's way out; the rest sit beside them, in the second slot.
	local own = clear_act ~= nil or offers
	local quiet = mark ~= nil and (mark.tone == "wait" or mark.tone == "info")
	local aside = mark ~= nil and own and (quiet or resend ~= nil)
	local marked = mark ~= nil and not aside
	-- omp's guess, once an edit or the × took it out, waits as the placeholder
	-- for ⇥ (Reply.ghost), as omp's composer shows its ghost text; a turn
	-- whose one ask is an open question says what it asks (VAsks.placeholder).
	local placeholder = ghost or (if Model.steers(agent) then "Message it while it works…" else VAsks.placeholder(agent) or "Reply to this agent…")
	if agent.cwd_gone and not Model.steers(agent) and ghost == nil then
		placeholder = "Its folder " .. (string.match(agent.cwd, "([^/]+)/*$") or agent.cwd) .. " is gone…"
	end
	-- An empty field with no guess says what its mark is for.
	local worded = text == "" and ghost == nil and quiet and not aside
	if worded then
		placeholder = (mark :: ComposerMark.Mark).words
	end
	table.insert(kids, field_editor(ctx, agent, draft, editing, text, placeholder, true, Images.decor(text, if editing then draft.buf else nil)))
	local images = Images.strip(ctx, draft.buf, "r" .. agent.pane)
	if images ~= nil then
		table.insert(kids, images)
	end
	-- The inbox's chip, inside the field before send (lib/inbox_offer.luau).
	local inbox_chip = require("./inbox_offer").chip(ctx, "r" .. agent.pane)
	if inbox_chip ~= nil then
		table.insert(kids, inbox_chip)
	end
	local mark_node = if mark ~= nil
		then ComposerMark.inset("mark", "ar-reply-mark is-" .. mark.tone .. (if aside then " is-aside" else ""), mark.act, mark.words, { mark.face }, editing)
		else nil
	if marked then
		table.insert(kids, mark_node)
	elseif clear_act ~= nil then
		table.insert(kids, ComposerMark.inset("clear", "ar-reply-clear", clear_act, clear_label :: string, { U.icon("x") }, true))
	elseif offers then
		-- A ⇥ key cap: the key that takes the guess on a Mac (user,
		-- 2026-12-14). Drawn here, not as Tern's `kbd`, which the phone hides.
		table.insert(kids, ComposerMark.inset("take", "ar-reply-take", "guess-take=" .. agent.pane, "Use this guess", { U.text("ar-reply-cap", "⇥", "cap") }, true))
	end
	-- The second slot: the mark that did not take the lead, else Undo of a
	-- card rewind, which takes the lead when nothing holds it.
	local led, second = own or marked, aside
	if aside then
		table.insert(kids, mark_node)
	elseif RewindCard.offer(ctx, agent) then
		second = led
		table.insert(kids, ComposerMark.inset("undo", "ar-reply-mark is-undo" .. (if led then " is-aside" else ""), "rwp-undo=" .. agent.pane, "Undo the rewind", { U.icon("undo") }, editing))
		led = true
	end
	if count > 1 then
		local at = Reply.guess_at(draft)
		table.insert(kids, ComposerMark.inset("next", "ar-reply-next", "guess-next=" .. agent.pane, string.format("Next guess (%d of %d)", at % count + 1, count), {
			U.text("ar-reply-n", string.format("%d/%d", at, count), "n"),
			U.icon("chev-r"),
		}, true))
	end
	if choosing then
		table.insert(kids, mode_row(agent, draft))
	elseif filled then
		-- Inside the field at its bottom right, an icon as in Tern's composer
		-- (user, 2026-11-04: "the send button under the input wastes vertical
		-- space"); its key stays `send`, so the reveal still lands on it.
		local glyph, label = "send", Route.editor_hint(ctx)
		-- The arrow carries the send of the field's text: a held cold send's
		-- step, the judge's wait before it, or the send on its way.
		local held = mine and (step ~= nil or waiting)
		if held or ComposerMark.arrow(draft, filled) then
			if step ~= nil then
				glyph, label = step.glyph, step.label
			elseif held then
				label = "Sending"
			else
				glyph, label = ComposerMark.glyph(draft) :: string, ComposerMark.label(draft)
			end
			send_act = nil
			send_class ..= " is-flying"
			if glyph ~= "send" then send_class ..= " is-held" end
		elseif another then
			send_act, send_class, label = nil, "is-off", "Another message waits to go"
		elseif flying then
			label = "The last send is still on its way"
		end
		if resend ~= nil and not held and not another then
			label = if agent.state == "working" then "Stop, rewind and send" else "Rewind and send"
			if resend.going ~= nil then
				send_act, send_class = nil, "is-off is-flying"
			elseif agent.state == "working" then
				send_class ..= " is-danger"
			end
		end
		local send = U.ibutton("send", glyph, label, send_act, "ar-reply-send " .. send_class .. (if send_act ~= nil then " ar-press" else ""))
		if send_act == nil then send.p.attrs["aria-disabled"] = "true" end
		table.insert(kids, send)
	else
		-- The empty field's slot holds stop while the agent works. It comes
		-- before a sent arrow, so the arrow flies off over it.
		if Model.steers(agent) then
			table.insert(kids, stop_icon(ctx, agent, "ar-reply-stop", true))
		end
		if draft.state == "sent" and typed_send and ComposerMark.quiet(draft) and U.fresh(ctx.now, draft.sent_at) then
			-- The emptied field's arrow flies off once (same key, so the node
			-- that pulsed is the one that leaves) and stays gone until you type.
			-- Only while the send is new: stepping between cards draws the
			-- reply area again, which would replay the flight.
			local sent = U.ibutton("send", "send", "Sent", nil, "ar-reply-send is-sent")
			sent.p.attrs["aria-disabled"] = "true"
			table.insert(kids, sent)
		end
	end
	local class = "ar-reply"
	if editing then
		class ..= " is-active"
	end
	if predicted then
		class ..= " is-predicted"
	end
	-- The text keeps clear of the slot's buttons (cards.css). A class, not
	-- `:has()`: from 0.83.8 the phone drew the text under × and the arrow
	-- (user, 2026-11-11: "the text goes behind the x and send button").
	if filled and not choosing then
		class ..= " has-send"
	elseif not filled and Model.steers(agent) then
		class ..= " has-stop"
	end
	-- Also while a send is on its way and × is gone: the text stays put.
	if led or filled then
		class ..= " has-clear"
	end
	if second then
		class ..= " has-aside"
	end
	if worded then
		class ..= " has-words"
	end
	if count > 1 then
		class ..= " has-next"
	end
	if inbox_chip ~= nil then
		class ..= " has-inbox" .. (if require("./inbox_offer").tall(text) then " is-tall" else "")
	end
	return U.div(class, kids, "reply"), if mark ~= nil then ComposerMark.note(mark, editing) else nil
end

-- Actions --------------------------------------------------------------------------

-- The open card of an agent Tern no longer draws (user, 2026-11-04: "can you
-- differentiate between agents that stopped drawing … from user closed
-- sessions?"): why its pane looks blank, and the restart that draws it again.
-- An idle one restarts at once; for one that works or waits the restart
-- sheet says what stops with it.
local function undrawn_area(agent: C.Agent): any
	return U.div("ar-undrawn", {
		U.text("ar-card-note", "Tern stopped drawing this agent, so its pane looks blank. A restart resumes its session in its pane.", "why"),
		U.button("restart", "Restart", "restart=" .. agent.pane, { class = "is-primary ar-press", caps = Card.key("restart", "cards") }),
	}, "undrawn")
end

-- What a restart cut off in the agent's work, over its reply area: when, and
-- the wake that makes omp go on with it (lib/cut_off.luau). A failed wake says
-- why here.
local function cut_area(ctx: C.ViewCtx, agent: C.Agent): any?
	local cut = agent.cut_off
	local shown, why = require("./cut_off").shown(ctx.ui_root or ctx.ui, agent, ctx.now)
	if cut == nil or shown == nil then return nil end
	if shown ~= "cut" then
		local words = if shown == "wakes" then "Waking the agent" else "Waits for others to wake"
		return U.div("ar-cut", { U.wait_spinner(words), U.text("ar-card-note", words, "t") }, "cut")
	end
	local what = if cut.turn then "Interrupted by a restart" else U.plural(cut.subs, "subagent", "subagents") .. " interrupted by a restart"
	local kids: { any } = {
		U.text("ar-card-note", what .. " · " .. Model.age(math.max(0, ctx.now - cut.at), true), "t"),
		U.button("continue", "Continue", "cut-continue=" .. agent.pane, { class = "is-primary ar-press", title = "Wake it and go on where it stopped" }),
	}
	if why ~= nil then
		table.insert(kids, U.text("ar-card-fail-h", U.sentence(why), "why"))
	end
	return U.div("ar-cut", kids, "cut")
end

-- The agent's side question (`/btw`, lib/btw.luau) over its reply area: the
-- question, omp's answer as Markdown (it grows while omp writes it), and a ×
-- that closes it for good (user, 2026-11-04: "I'd like to show the btw
-- answer on the card (dismissible)").
local BTW_STATE: { [string]: string } = {
	cancelled = "Cancelled",
	error = "Failed",
	interrupted = "Stopped",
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
	-- Tern's spinner while omp writes (the word goes to the title); the
	-- outcomes keep their words, and `failed` its glyph, which shakes once.
	if record.status == "running" then
		table.insert(head, U.el("span", {
			key = "state",
			class = "ar-btw-state is-running",
			title = "Answering",
			attrs = { ["aria-label"] = "Answering" },
		}, { U.busy_spinner("pending") }))
	elseif BTW_STATE[record.status] ~= nil then
		local kids: { any } = {}
		if record.status == "error" then
			table.insert(kids, U.fail_glyph(U.fresh(ctx.now, record.updated), record.updated))
		end
		table.insert(kids, U.text("ar-btw-word", BTW_STATE[record.status], "t"))
		table.insert(head, U.el("span", { key = "state", class = "ar-btw-state is-bad" }, kids))
	elseif Btw.empty(record) then
		-- omp finished the turn with no text (user, 2026-11-12: "the /btw
		-- response never came through"): say so rather than show nothing.
		table.insert(head, U.el("span", { key = "state", class = "ar-btw-state is-bad", title = "omp finished this side question without any text: ask it again" }, {
			U.text("ar-btw-word", "No answer", "t"),
		}))
	end
	table.insert(head, U.ibutton("close", "x", "Close this answer", "btw-dismiss=" .. record.id, "ar-btw-x ar-press"))
	local kids: { any } = { U.div("ar-btw-head", head, "head") }
	local answer = record.answer
	if record.error ~= nil and answer == "" then
		answer = record.error
	end
	if answer ~= "" then
		-- An unfinished answer or error can end halfway through a command.
		table.insert(kids, U.div("ar-btw-body", { U.agent_md(agent, answer, "md", record.status ~= "complete" or record.error ~= nil) }, "body"))
	end
	-- A question asked a moment ago grows in; one read later (a reload, a card
	-- opened again) is just there.
	return U.div("ar-btw" .. (if ctx.now - record.created <= 6 then " is-new" else ""), kids, "btw")
end

-- Takes every action under `node`, which stays where it is.
local function disarm(node: any)
	for _, child in node.c or {} do
		if child.p ~= nil then child.p.actions = nil end
		disarm(child)
	end
end

-- A card with no composer says in a row what the field's mark and Undo say
-- elsewhere of a rewind from the card.
local function rewind_row(ctx: C.ViewCtx, agent: C.Agent, out: { any })
	local Rewind = require("./rewind_card")
	local rewind = Rewind.mark(ctx, agent)
	local kids: { any }
	if rewind == nil then
		if not Rewind.offer(ctx, agent) then return end
		kids = {
			U.text("ar-draft-text", "Rewound from the card", "t"),
			U.ibutton("undo", "undo", "Undo the rewind", "rwp-undo=" .. agent.pane, "ar-after-drop ar-press"),
		}
	else
		kids = {
			if rewind.bad then U.fail_glyph(U.fresh(ctx.now, rewind.at), rewind.at) else U.wait_spinner(rewind.words),
			U.text("ar-draft-text", U.sentence(rewind.words), "t"),
		}
		if rewind.bad then
			table.insert(kids, U.ibutton("drop", "x", "Close", "rwp-undo-drop=" .. agent.pane, "ar-after-drop ar-press"))
		end
	end
	table.insert(out, U.div("ar-queue ar-after-dialog", {
		U.el("div", { class = "ar-draft-state " .. (if rewind ~= nil and rewind.bad then "is-bad" else "is-pending"), key = "rewind" }, kids),
	}, "rewound"))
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
		rewind_row(ctx, agent, out)
		return
	end
	local cut = cut_area(ctx, agent)
	if cut ~= nil then
		table.insert(out, cut)
	end
	-- A card with no composer: a dialog waits, and live_nodes owns the
	-- persistent editor for its tapped field.
	if Model.answer_field(ctx.ui, agent) or not Model.can_send(agent) then
		-- A command picked from the menu while a dialog waited, which runs once
		-- the agent is back at its prompt (lib/after_dialog.luau), with a ×
		-- that drops it. A card with a composer says it in the field.
		local after = require("./after_dialog").of(ctx.ui, agent.pane)
		if after ~= nil then
			local label = after.label .. (if agent.state == "waiting_input" then " after you answer" elseif agent.state == "working" then " after the turn" else " when it can send")
			table.insert(out, U.div("ar-queue ar-after-dialog", {
				U.el("div", { class = "ar-draft-state is-pending", key = "after" }, {
					U.wait_glyph("clock", label, "g"),
					U.text("ar-draft-text", label, "t"),
					U.ibutton("drop", "x", "Do not run it", "after-dialog-drop=" .. agent.pane, "ar-after-drop ar-press"),
				}),
			}, "afterdlg"))
		end
		rewind_row(ctx, agent, out)
		return
	end
	-- The quick replies go while the field has the keys (user, 2026-11-04:
	-- "when the input field is active, hide the quick response buttons");
	-- ⌃1–⌃4 still send them.
	-- What the turn asks, over the bar and the field (lib/v_asks.luau). The
	-- quick row ends with the ask button, the row's one control that opens a
	-- picker: the tray, or one marked "which of these"'s pop-out (quick.css).
	local ask = VAsks.ask_button(ctx, agent)
	local draft = Reply.draft(ctx.ui, agent, ctx.now)
	local quick: any? = nil
	if ctx.ui.editing ~= agent.pane then
		-- The quick actions whose states hold (lib/v_quick.luau).
		local sending = if draft.quick ~= nil and ComposerMark.quiet(draft) and (draft.state ~= "sent" or U.fresh(ctx.now, draft.sent_at)) then draft.quick else nil
		quick = VQuick.row(ctx, agent, sending, draft.state, ask)
	end
	local tray = VAsks.tray(ctx, agent)
	if tray ~= nil then
		table.insert(out, tray)
		require("./ask_bubble").mark(quick, tray)
	end
	-- While a held send runs its cold step the row keeps its place and takes
	-- no tap.
	if quick ~= nil and VCold.held(ctx.ui_root or ctx.ui, agent.pane) then
		quick.p.class ..= " is-off"
		disarm(quick)
	end
	if quick ~= nil then
		table.insert(out, quick)
	end
	-- Keep the consequence outside both the scrolling buttons and the field:
	-- omp can fill the field or offer its guess there even after a clear.
	-- The ask button owns the row's right edge when present.
	if agent.released and agent.crew ~= nil and draft.resend == nil and not C.is_slash(C.reply_text(agent.program, Reply.text(draft))) then
		local hint = U.text("ar-crew-hint", "After you reply, this worker reports to you.", "crew-hint")
		table.insert(if quick ~= nil and ask == nil then quick.c else out, hint)
	end
	local reply, said = reply_area(ctx, agent, draft, quick ~= nil)
	if said ~= nil then
		-- Over the text's end, just above the context line: it covers no
		-- button of the card and moves nothing (cards.css).
		for i, node in out do
			if node.p.key == "ctx" then
				table.insert(out, i, said)
				break
			end
		end
	end
	table.insert(out, reply)
end

-- The forms ------------------------------------------------------------------------

-- An earlier turn's requests, each with its group word.
local function request_rows(list: { { group: string, quote: string } }): { any }
	local rows: { any } = {}
	for i, other in list do
		table.insert(rows, U.div("ar-req", {
			U.text("ar-req-g", (C.GROUP_LABEL :: { [string]: string })[other.group], "g"),
			U.text("ar-req-q", other.quote, "q"),
		}, "r" .. i))
	end
	return rows
end

-- The text box of an open needs-you card without a dialog; a card you left
-- keeps it, hidden (Card.member).
local function needs_text(ctx: C.ViewCtx, agent: C.Agent): { any }
	-- Without a dialog the roster does not request a full message. Its
	-- empty detail must not hide the question the closed card already has.
	if agent.state == "waiting_input" and agent.undrawn ~= true then
		return dialog_nodes(ctx, agent, true)
	end
	local said = if agent.text ~= "" then agent.text else nil
	local body = open_text(ctx, agent)
	-- An agent Tern no longer draws may be mid-turn, with no final
	-- message to read: Tern's last message stands in, so its open card
	-- is not blank (its current to-do is in the header already).
	if #body == 0 and agent.undrawn == true and said ~= nil then
		table.insert(body, list_text(agent))
	end
	-- omp aborted the turn (Esc in the pane, or a stop): say so, as the
	-- turn often has no text and the card would look as if it never replied
	-- (user, 2026-12-09: "why is this card in needs you with no response?").
	-- A cancelled ask's block says how that turn ended already.
	if agent.interrupted ~= nil and agent.state ~= "waiting_input" and not VCancelled.shows(ctx.detail) then
		local age = Model.age(math.max(0, ctx.now - agent.interrupted), true)
		table.insert(body, U.text("ar-card-note", "Stopped · " .. age, "interrupted"))
	end
	-- The turn failed (omp's `error`: a provider error, a refusal, a quota
	-- that ran out): the failed glyph and why, as such a turn often has no
	-- text and the tile's badge was all that showed (user, 2026-12-10: "this
	-- session stopped with an error, but the card doesnt show the error
	-- text"). With no words to quote (omp gave none, the host trimmed them,
	-- or only Tern's failed signal says so) the line still says it failed.
	local failed = agent.failed or (if agent.reason ~= nil and agent.reason.kind == "failed" then agent.since else nil)
	if failed ~= nil and agent.interrupted == nil and agent.state ~= "waiting_input" then
		local age = Model.age(math.max(0, ctx.now - failed), true)
		table.insert(body, U.el("div", { key = "failed", class = "ar-card-fail" }, {
			U.fail_glyph(U.fresh(ctx.now, agent.failed), agent.failed),
			U.div("ar-card-fail-b", {
				U.text("ar-card-fail-h", "Failed · " .. age, "h"),
				U.text("ar-card-fail-t", agent.failure or "The reason is not available here. The pane shows the whole turn.", "t"),
			}, "b"),
		}))
	end
	-- A reminder ("the decisions in my last message still need your
	-- answer") lists what it points to after the message, in the
	-- scroller: the requests of the agent's earlier turn, under a line
	-- that says how long ago it asked. In the header they pushed the
	-- reply field off a phone on its side.
	local earlier = Model.earlier_requests(agent)
	if #earlier > 0 then
		local at = if agent.reason ~= nil and agent.reason.earlier ~= nil then agent.reason.earlier.at else nil
		local age = if at ~= nil then Model.age(math.max(0, ctx.now - at), true) else nil
		local label = if age == nil then "Asked earlier" else "Asked earlier · " .. age
		local rows = request_rows(earlier)
		table.insert(rows, 1, U.text("ar-req-h", label, "h"))
		table.insert(body, U.div("ar-card-reqs is-earlier", rows, "earlier"))
	end
	return body
end

-- Returns the card's children; Card.member puts its top edge over them.
local function needs_card(ctx: C.ViewCtx, agent: C.Agent, open: boolean, tab: { any }?): { any }
	local reason = agent.reason
	local dialog = is_dialog(agent)
	local parts = if tab == nil then Card.head_parts(ctx, agent) else nil
	local main_kids: { any } = {}
	if tab == nil then
		local trail = if parts ~= nil then parts.trail else {}
		local mark = draft_mark(ctx, agent)
		if mark ~= nil then table.insert(trail, 1, mark) end
		for _, icon in Snooze.corner(ctx, agent, { close_icon(agent) }) do
			table.insert(trail, icon)
		end
		table.insert(main_kids, Card.head_row({ class = if parts ~= nil then "ar-card-head ar-hd" else "ar-card-head", key = "head" }, title_node(agent), agent.window,
			if parts ~= nil then parts.lead else { U.lamp(if agent.lane == "needs" then "needs" else "idle") }, trail))
	end
	if tab == nil and parts == nil then
		table.insert(main_kids, joined(
			"ar-card-meta",
			"meta",
			reason_node(ctx, agent),
			project_node(ctx, agent),
			U.text("ar-card-time", Model.age(math.max(0, ctx.now - agent.since)), "time"),
			if reason ~= nil and reason.source == "rules" then U.chip("By rules", nil, "rules") else nil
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
		-- The open card draws omp's own drawer when the list has its nodes
		-- (lib/v_drawer.luau), in the place of the card's question and rows;
		-- a closed card draws it folded, as omp hides it.
		local drawer = if now_dialog == nil then nil elseif open then VDrawer.card(ctx, agent, dialog_field) else VDrawer.folded(ctx, agent)
		if drawer ~= nil then
			head, ask = {}, drawer
		elseif now_dialog ~= nil and live ~= nil then
			head, ask = live_nodes(ctx, agent, now_dialog, live, open)
		else
			head = dialog_nodes(ctx, agent, open)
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
		-- With the marks on, the open card's requests go to the reply and the
		-- tray at its foot, not over the text (lib/v_asks.luau).
		local in_tray = open and VAsks.active(ctx, agent)
		if need ~= nil and not in_tray then
			-- The rule takes the reason's palette tone (rail.css --pt), also
			-- where no reason words lead it (the projects view's cards).
			local tone = Palette.mark(ctx.settings.palette, reason).tone
			table.insert(main_kids, U.text("ar-card-need is-t-" .. tone, need, "need"))
		end
		-- A turn that ended with no text (one you stopped) still says where the
		-- agent was: its current to-do.
		local current = if agent.progress ~= nil then agent.progress.current else nil
		if need == nil and said == nil and current ~= nil and current ~= "" then
			table.insert(main_kids, U.text("ar-card-todo", "To-do: " .. current, "todo"))
		end
		if open then
			body = needs_text(ctx, agent)
		elseif agent.state == "waiting_input" and agent.undrawn ~= true then
			for _, node in dialog_nodes(ctx, agent, false) do
				table.insert(main_kids, node)
			end
		elseif need == nil and said ~= nil then
			table.insert(main_kids, U.text("ar-card-text", agent.preview or said, "text"))
		end
	end
	-- The reason's words lead the need line (Card.head_parts `words`); a card
	-- with no need line under its header has the tile's badge alone.
	local at = if tab ~= nil then 1 else 2
	local after = main_kids[at]
	if after ~= nil and type(after.p) == "table" and string.match(after.p.class or "", "^ar%-card%-need ") ~= nil then
		local words = if parts ~= nil then parts.words else nil
		if tab ~= nil then
			local _, label = reason_marks(ctx, agent, Model.age(math.max(0, ctx.now - agent.since)))
			words = label
		end
		if words ~= nil then
			local tone = string.match(words.p.class, "is%-t%-%a+") or ""
			main_kids[at] = U.div("ar-card-lead " .. tone, { words, after }, "lead")
		end
	end
	-- Top to bottom: the cache line (its top edge, which Card.member puts
	-- there), the header and need sentence, the whole message (a dialog's
	-- in the scroller with its question and rows), the context line, then the
	-- quick replies and the reply field. Only the child order matters to the
	-- paths: every node keeps its key. A dialog card always draws its rows in
	-- `scroll`, open or closed, so a field's path (Model.editor_suffix) stays
	-- the same when a tap on it opens the card. The cache line acts as the
	-- header does: in the carousel it is the top of the header that shows
	-- above or below the open card (carousel.css).
	local out: { any } = {}
	if #main_kids > 0 then table.insert(out, main_area(agent, "is-needs", main_kids)) end
	if now_dialog ~= nil or dialog then
		-- The turn's work before the question first: lib/v_history.luau takes it
		-- out of the resting view, one scroll up.
		local scroll: { any } = if open then require("./v_ask_posts").work(ctx, agent, KIT) else {}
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
			local box = U.div("ar-card-scroll", scroll, "scroll")
			-- A tap in an open card's text or deck enters its live deck: on a
			-- phone the card then takes its lane (lib/deck_fill.luau). A drag
			-- (a scroll) sends no click.
			if open and live ~= nil and live.deck ~= nil then
				box.p.actions = { click = "drawer-enter=" .. agent.pane }
			end
			table.insert(out, box)
		end
	elseif #body > 0 then
		table.insert(out, body_area(agent, body, VAsks.marked(ctx, agent)))
	end
	if open then
		-- With no card under the open one, an arrival's banners hang above its
		-- context line, clear of the reply field (lib/arrival.luau).
		local anchor = Arrival.open_anchor(ctx, agent)
		if anchor ~= nil then
			table.insert(out, anchor)
		end
		table.insert(out, CtxBar.line(ctx, agent, CompactSheet.line(ctx, agent, VCold.line(ctx, agent))))
		answer_area(ctx, agent, out)
		CtxBar.decorate(agent, out)
		require("./ask_bubble").lift(out, agent.pane)
	end
	return out
end

-- The step line: the open to-do, else a fresh thought heading or message, else
-- the last call in plain words (lib/steps.luau). What a `wait` call waits for
-- has its own line (Card.wait_line).
local function step_of(agent: C.Agent): string?
	local progress = agent.progress
	if progress ~= nil and progress.current ~= nil and progress.current ~= "" then
		return progress.current
	end
	return Steps.step(agent.step, agent.tool)
end

local function progress_line(progress: C.Progress): string
	if progress.unavailable then
		return "Progress unavailable"
	end
	return Model.progress_text(progress) or string.format("%d/%d", progress.done, progress.total)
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

-- An open working-lane card can show its last message while idle.
local function fill_box(ctx: C.ViewCtx, agent: C.Agent): any?
	local kids: { any } = {}
	if agent.state == "working" then
		return nil
	end
	local detail = ctx.detail
	local text = if detail ~= nil and detail.pane == agent.pane and detail.text ~= nil then detail.text else agent.text
	if text ~= nil and string.find(text, "%S") then
		table.insert(kids, U.text("ar-fill-label", "Its last message", "ml"))
		table.insert(kids, U.text("ar-card-text", last_lines(text, 3), "said"))
	end
	if #kids == 0 then
		return nil
	end
	local box = body_area(agent, kids)
	box.p.class ..= " ar-fill"
	return box
end

-- The agents that owe a waiting one its reply, by name (past three, their
-- number), and all their names for the tooltip. `names`: a crew's (Crew.names).
function Card.owed(ctx: C.ViewCtx, panes: { number }?, names: { [number]: string }?): (string?, string?)
	local out: { string } = {}
	for _, pane in panes or {} do
		local agent = Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, pane)
		if agent ~= nil then table.insert(out, (if names ~= nil then names[pane] else nil) or require("./v_crew").short(agent)) end
	end
	if #out == 0 then return nil, nil end
	local all = table.concat(out, ", ")
	return if #out > 3 then #out .. "\u{a0}agents" else all, all
end

-- What a card waits for, in a few words beside the icon Tern gives omp's
-- `wait` call, or what its subagents do beside theirs (`helped`,
-- Steps.helped); the rest is in the tooltip.
function Card.wait_line(text: string, bad: boolean, tip: string?, helped: boolean?): any
	return U.el("span", { class = "ar-card-signal " .. (if bad then "is-bad" else "is-wait"), key = "wait", title = tip }, {
		U.icon(if bad then "x-circle" elseif helped then "users" else "timer"),
		U.text("ar-card-wait-t", text, "t"),
	})
end

-- "Waiting for you · <need>" in the request's tone (Model.waits_for_you):
-- the line of a mid-turn request's card where a working card says what it
-- waits for, closed in its header and open at its stream's end.
function Card.waits_for_you(ctx: C.ViewCtx, request: C.Reason, key: string): any
	local mark = Palette.mark(ctx.settings.palette, request)
	local need = Model.waits_for_you(request)
	return U.el("div", { key = key, class = "ar-card-you is-t-" .. mark.tone }, {
		U.mark_icon(mark.icon, "ar-card-you-i", "i"),
		U.text("ar-card-you-t", if need ~= nil then "Waiting for you · " .. need else "Waiting for you", "t"),
	})
end

-- `fill`: the card is open in a lane, where the carousel gives it the lane's
-- room (fill_box).
local function working_card(ctx: C.ViewCtx, agent: C.Agent, open: boolean, fill: boolean, tab: { any }?): { any }
	local main_kids: { any } = {}
	local stop = open and agent.state == "working" and (not Model.can_send(agent) or Model.answer_field(ctx.ui, agent))
	local parts = if tab == nil then Card.head_parts(ctx, agent) else nil
	if tab ~= nil then
		if stop then table.insert(tab, stop_icon(ctx, agent, "ar-ct-x is-stop")) end
	else
		local work = U.work(agent)
		local lead = if parts ~= nil then parts.lead else { if work ~= nil then U.star(work) else U.lamp("idle") }
		local trail = if parts ~= nil then parts.trail else {}
		local mark = draft_mark(ctx, agent)
		if mark ~= nil then table.insert(trail, 1, mark) end
		if stop then table.insert(trail, stop_icon(ctx, agent, "ar-card-x is-stop")) end
		table.insert(trail, close_icon(agent))
		table.insert(main_kids, Card.head_row({ class = if parts ~= nil then "ar-card-head ar-hd" else "ar-card-head", key = "head" }, title_node(agent), agent.window, lead, trail))
		if parts == nil then
			table.insert(main_kids, joined("ar-card-meta", "meta", reason_node(ctx, agent), project_node(ctx, agent), U.text("ar-card-time", in_state(ctx, agent), "time")))
		end
	end
	-- A mid-turn request (Model.mid_turn): the card is in needs you while the
	-- turn goes on. Its need sits under the header as a needs-you card's
	-- does, led by the reason's words, and the line that says what the
	-- agent waits for says it waits for you.
	local request = Model.mid_turn(agent)
	if request ~= nil and request.need ~= nil and request.need ~= "" then
		local tone = Palette.mark(ctx.settings.palette, request).tone
		local need: any = U.text("ar-card-need is-t-" .. tone, request.need, "need")
		local words: any? = nil
		if tab ~= nil then
			local _, label = reason_marks(ctx, agent, Model.age(math.max(0, ctx.now - agent.since)))
			words = label
		elseif parts ~= nil then
			words = parts.words
		end
		if words ~= nil then
			need = U.div("ar-card-lead is-t-" .. tone, { words, need }, "lead")
		end
		table.insert(main_kids, need)
	end
	-- The open card's stream ends with the call it runs now, so the header
	-- keeps no step line above it (user, 2026-11-07: "the current command
	-- shows immediately after the header, which breaks the oldest > newest
	-- sequencing").
	local streamed = open and ctx.detail ~= nil and ctx.detail.pane == agent.pane and ctx.detail.stream ~= nil
	local step = if streamed then nil else step_of(agent)
	if request ~= nil and not streamed then
		table.insert(main_kids, Card.waits_for_you(ctx, request, "you"))
		step = nil
	end
	if step ~= nil then
		-- The raw command is the plain line's tooltip.
		local current = agent.progress ~= nil and agent.progress.current ~= nil and agent.progress.current ~= ""
		local raw = if not current and agent.tool ~= nil then agent.tool.target else nil
		table.insert(main_kids, U.el("span", { class = "ar-card-step", key = "step", text = step, title = raw }))
	end
	-- A stuck or long step asks for a look, open or closed (0.87.0).
	local signal, kind = Steps.signal(agent.step, agent.tool, ctx.now)
	if signal ~= nil then
		table.insert(main_kids, U.el("span", { class = "ar-card-signal is-" .. tostring(kind), key = "signal" }, {
			U.icon(if kind == "stuck" then "octagon-alert" else "timer"),
			U.text("ar-card-signal-t", signal :: string, "t"),
		}))
	end
	local detail = if open and ctx.detail ~= nil and ctx.detail.pane == agent.pane then ctx.detail else nil
	local planned = detail ~= nil and detail.tasks ~= nil and #detail.tasks > 0
	local progress = agent.progress
	if progress ~= nil and not planned and (progress.total > 0 or progress.unavailable == true) then
		-- Every to-do closed while the turn goes on: it is wrapping up, and a full
		-- bar would say it is done (user, 2026-11-05: "a truthful progress line").
		local wrapping = progress.total > 0 and not progress.unavailable and progress.done >= progress.total
		if progress.total > 0 and not progress.unavailable and not wrapping then
			table.insert(main_kids, U.meter(progress.done, progress.total))
		end
		local outcome = if wrapping then Steps.outcome(agent.step) else nil
		local line = if wrapping
			then (if progress.total == 1 then "1 to-do done" else "All " .. progress.total .. " to-dos done")
				.. " · " .. (outcome or "wrapping up")
			else progress_line(progress)
		table.insert(main_kids, U.text("ar-card-progress" .. (if wrapping then " is-wrapping" else ""), line, "progress"))
	end
	-- What a `wait` call waits for, at the end of the to-dos' line, else in
	-- place of the step.
	local waits = if streamed or request ~= nil then nil else Steps.waiting(agent.step, agent.tool)
	if waits ~= nil then
		local from, all = Card.owed(ctx, waits.from)
		local text, bad = Steps.wait_text(waits, if from ~= nil then "Reply from " .. from else nil)
		local wait = Card.wait_line(text, bad, Steps.wait_tip(waits, if all ~= nil then "Reply from " .. all else nil), Steps.helped(waits))
		local last = main_kids[#main_kids]
		if last ~= nil and last.p.key == "progress" then
			main_kids[#main_kids] = U.div("ar-card-goes", { last, wait }, "goes")
		else
			table.insert(main_kids, wait)
		end
	end
	local out: { any } = {}
	if #main_kids > 0 then table.insert(out, main_area(agent, "is-working", main_kids)) end
	if open then
		local shown = Stream.render(ctx, agent, KIT, out, if request ~= nil then Card.waits_for_you(ctx, request, "you") else nil)
		if not shown then
			local box = if fill then fill_box(ctx, agent) else nil
			if box ~= nil then
				table.insert(out, box)
			end
		end
		table.insert(out, CtxBar.line(ctx, agent, CompactSheet.line(ctx, agent, VCold.line(ctx, agent))))
		answer_area(ctx, agent, out)
		CtxBar.decorate(agent, out)
		require("./ask_bubble").lift(out, agent.pane)
	end
	return out
end

-- The text box of an open idle card: the project and folder line when the
-- header has none (`where`: the projects view), then the message. A card you
-- left keeps it, hidden (Card.member).
local function idle_text(ctx: C.ViewCtx, agent: C.Agent, where: boolean): { any }
	local body: { any } = {}
	if where then
		table.insert(body, joined("ar-card-meta", "where", project_node(ctx, agent), if agent.cwd ~= "" then U.text("ar-card-cwd", agent.cwd, "cwd") else nil))
	end
	for _, node in open_text(ctx, agent) do
		table.insert(body, node)
	end
	return body
end

local function idle_row(ctx: C.ViewCtx, agent: C.Agent, open: boolean): any
	-- In the agents view the project's mark leads the header, as on the other
	-- lanes' cards, and the open card has no project and folder line under it
	-- (user, 2026-11-07: "idle cards use a dir line under the header, but they
	-- shouldve like the other lanes: project logo in header only"). The
	-- projects view keeps the line. The lane already says idle, so the agents
	-- view draws no lamp either (user, 2026-11-07: "is a lamp valuable here?
	-- its inferred by the lane?"); the projects view, which mixes states, keeps
	-- it.
	local parts = Card.head_parts(ctx, agent)
	local lead = if parts ~= nil then parts.lead else { U.lamp("idle") }
	local trail: { any } = {}
	local mark = draft_mark(ctx, agent)
	if mark ~= nil then
		table.insert(trail, mark)
	end
	local dismissed = dismissed_mark(agent)
	if dismissed ~= nil then
		table.insert(trail, dismissed)
	end
	-- In the agents view an idle-lane row carries no time (0.79.0; user,
	-- 2026-11-10: "The idle time in the header I am thinking is too much"):
	-- the tiers, the order and the cache line say enough, and an open card
	-- dates its prompt. The projects view, which mixes states, keeps it.
	if parts == nil then
		table.insert(trail, U.text("ar-hd-age", Model.age(math.max(0, ctx.now - agent.since)), "age"))
	end
	if open then
		table.insert(trail, close_icon(agent))
	end
	return Card.head_row({ key = "main", class = "ar-card-main is-row", actions = { click = "head=" .. agent.pane } }, title_node(agent), agent.window, lead, trail, "button")
end

local function idle_card(ctx: C.ViewCtx, agent: C.Agent, open: boolean, tab: { any }?): { any }
	local out: { any } = {}
	if tab == nil then
		table.insert(out, idle_row(ctx, agent, open))
	else
		local dismissed = dismissed_mark(agent)
		if dismissed ~= nil then table.insert(tab, dismissed) end
	end
	if open then
		local body = idle_text(ctx, agent, ctx.ui.view == "projects")
		if #body > 0 then
			table.insert(out, body_area(agent, body, VAsks.marked(ctx, agent)))
		end
		table.insert(out, CtxBar.line(ctx, agent, CompactSheet.line(ctx, agent, VCold.line(ctx, agent))))
		answer_area(ctx, agent, out)
		CtxBar.decorate(agent, out)
		require("./ask_bubble").lift(out, agent.pane)
	end
	return out
end

-- Open (0.83.0), a parked agent's row is followed by what it is, its folder
-- and its two actions.
local function parked_open(ctx: C.ViewCtx, agent: C.Agent): any
	local lines: { any } = {
		U.text("ar-fl-what", "Parked: in no tab, still running", "what"),
	}
	if agent.project ~= "" or agent.cwd ~= "" then
		table.insert(lines, U.text("ar-fl-where", C.project_label(ctx.settings, agent.project) .. (if agent.project ~= "" and agent.cwd ~= "" then " · " else "") .. agent.cwd, "where"))
	end
	table.insert(lines, U.div("ar-fl-acts", {
		U.button("bring", "Bring back", "unpark=" .. agent.pane, { class = "is-primary ar-press", caps = Card.key("unpark", "cards") }),
		U.button("close", "Close", "sheet-close=" .. agent.pane, { class = "ar-press", caps = Card.key("sheet-close", "cards") }),
	}, "acts"))
	return U.div("ar-fl-body", lines, "parked")
end

-- A parked agent (no verb reaches its pane): a row with its lamp, title,
-- window, project and the bring back icon, in the lane of its activity.
local function parked_card(ctx: C.ViewCtx, agent: C.Agent, open: boolean?): { any }
	local trail: { any } = {}
	local project = project_node(ctx, agent)
	if project ~= nil then
		table.insert(trail, project)
	end
	table.insert(trail, unpark_icon(agent))
	local row = Card.head_row({ key = "main", class = "ar-card-main is-row", actions = { click = "card=" .. agent.pane } }, title_node(agent), agent.window, { U.lamp(agent.state) }, trail, "button")
	return if open then { row, parked_open(ctx, agent) } else { row }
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

-- The key of an agent's text box in its card (`body`). A crew card draws a
-- box per member (`crew`), keyed by the member, so each member's tab keeps
-- its own offset (lib/scroll_memory.luau). A dialog's box is `scroll`.
function Card.box_key(agent: C.Agent, crew: boolean): string
	return if crew then "body-" .. tostring(agent.pane) else "body"
end
-- Whether it is the key of a card's text box, also of one that a step made anew
-- (lib/v_history.luau `other_key`).
function Card.is_box(key: any): boolean
	return type(key) == "string" and (string.match(key, "^body") ~= nil or string.match(key, "^scroll") ~= nil)
end

-- One text box for every card: Tern's scroller, keyed `inner` so its
-- children's paths stay stable while Tern owns the scrollbar. The working
-- stream's box also keeps to its end as the turn grows until the user
-- scrolls up, then offers `↓ N new` (user, 2026-11-09: "can the open
-- working card also auto scroll to follow new activity?").
-- `leave`: the act a tap on the field behind the text clicks while a reply
-- is typed (lib/text_leave.luau); its holder takes the click, so a stream
-- control's own tap field, a sibling, never sends it.
local function text_box(child: any, typing: boolean, bar: string?, leave: string?): any
	local wrapped = U.keep_scroll(child.p.class, child.c or {}, child.p.key, typing)
	if leave ~= nil then
		local back = wrapped.c[1].c[#wrapped.c[1].c]
		back.p.actions = { click = leave }
	end
	wrapped.p.actions = child.p.actions
	local stream = string.find(child.p.class or "", "ar-s-body", 1, true) ~= nil
	local inner = wrapped.c[1]
	wrapped.c[1] = U.node("scroll", {
		key = "inner",
		role = "ar-card-text",
		stick = if stream then "end" else nil,
		bar = bar,
	}, inner.c)
	return wrapped
end

-- What a card of an agent that rests says for `detail`, and the ctx for it. The
-- agents view, the only one that keeps boxes, draws no `where` line (idle_text).
local function text_of(ctx: C.ViewCtx, agent: C.Agent, detail: C.Detail?): (C.ViewCtx, { any })
	local text_ctx = table.clone(ctx)
	text_ctx.detail = detail
	return text_ctx, if agent.lane == "needs" or agent.snoozed then needs_text(text_ctx, agent) else idle_text(text_ctx, agent, false)
end

-- The text of a turn that was the card's own, with its message, from the agent
-- and the detail as they were (lib/v_history.luau): another turn follows it, so
-- nothing in it asks you or acts for the newest one.
function Card.turn_over(ctx: C.ViewCtx, agent: C.Agent, detail: C.Detail): { any }
	local was = table.clone(agent)
	was.reason = nil
	local text_ctx, text = text_of(ctx, was, detail)
	local child: any = { p = { key = "body", class = "ar-card-body" }, c = text }
	Prompt.decorate(text_ctx, was, child, true)
	return child.c
end

-- A closed card's or crew tab's kept box (lib/scroll_memory.luau): its text
-- box as it showed `detail`, the response you last read, hidden at `key`,
-- the path of the box it was, so Tern keeps its offset. Nil when the reply
-- draws no text, or the box is where a new one opens (lib/v_history.luau
-- `kept`).
function Card.kept_box(ctx: C.ViewCtx, agent: C.Agent, detail: C.Detail, key: string): any?
	local History = require("./v_history")
	local whole = History.kept(ctx, agent, nil)
	if whole == false then return nil end
	local text_ctx, text = text_of(ctx, agent, detail)
	if #text == 0 then return nil end
	local child = body_area(agent, text)
	child.p.key = key
	local typing = ctx.ui.search_open == true or ctx.ui.editing ~= nil
	if typing then keep_stream(child) end
	if whole then History.kept(ctx, agent, child) else Prompt.decorate(text_ctx, agent, child) end
	local box = text_box(child, typing, nil)
	if whole then History.boxed(ctx, agent, box) end
	box.p.hidden = true
	-- Tern's copy takes hidden nodes too, but a node other than an `el` that
	-- has a `text` as that text alone (view/acts.rs copy_text, Tern 1.0.2). A
	-- newline on the scroller, which draws no text of its own, keeps the reply
	-- you do not see out of the card's "Copy card text".
	box.c[1].p.text = "\n"
	return box
end

-- Where a card is drawn. `first` and `last` say the card is its lane's first
-- or last; the open one carries them (`is-first`, `is-last`), so it keeps the
-- room of the header it has no neighbour for empty and stays in the middle
-- (carousel.css). `d` is its signed distance from the open card of its lane,
-- or of its project card in the projects view (nil: none there).
-- `lane`: a card in a lane of the
-- agents view, which alone gets the arrival (lib/arrival.luau), a closed
-- card's marks (lib/v_marks.luau) and a snoozed card's wake tick and row
-- (lib/snooze.luau). `tier_start`: the first card of an idle tier after
-- another (Snooze.tier_starts).
export type Place = { first: boolean?, last: boolean?, d: number?, lane: boolean?, tier_start: boolean? }

-- The check a copy from a card's or row's menu pops on it (C11), or nil.
function Card.copied(ctx: C.ViewCtx, key: string): any?
	local stamp = if ctx.copied ~= nil then ctx.copied[key] else nil
	return if stamp ~= nil then U.copied_mark(stamp) else nil
end

-- A card's top edge: its cache line (Card.cache_edge: the time left, or the
-- dashed stretch after omp's idle compaction) and the class it gives the
-- card's outer node. One rule for every card in every lane and view
-- (0.267.0): every card has it but a working agent's in the working lane,
-- whose cache renews with each call, so its clock says nothing. A needs-you
-- card keeps it whatever state Tern lists (an agent Tern stopped drawing
-- reads as working). A crew's line is its most urgent member's (Crew.card).
function Card.top_edge(ctx: C.ViewCtx, agent: C.Agent): (any?, string)
	if agent.lane == "working" and agent.state == "working" then
		return nil, ""
	end
	return Card.cache_edge(agent, ctx.now)
end

-- The class of a card's outer node, plain or crew. Each lane remembers its
-- own cursor card (`ui.cursor[lane]`), but only the active lane (`ui.lane`)
-- shows the outline (`is-cursor`); another lane's card is only
-- `is-remembered`. In the projects view the card opened in place takes its
-- cursor from `ui.cursor.projects`. `edge`: the class its top edge adds;
-- `dialog`: it shows a dialog's rows.
function Card.classes(ctx: C.ViewCtx, agent: C.Agent, place: Place, edge: string, dialog: boolean): string
	local open = ctx.ui.open == agent.pane
	local d = place.d
	local remembered: boolean, cursor: boolean
	if ctx.ui.view == "projects" then
		remembered, cursor = false, ctx.ui.cursor.projects == agent.pane
	else
		remembered = ctx.ui.cursor[agent.lane] == agent.pane
		cursor = remembered and ctx.ui.lane == agent.lane and not C.on_closed(ctx.ui)
	end
	-- A parked agent is a row (`is-row`, as a closed window's agent is) in
	-- whichever lane: no lane's card look.
	local class = if agent.state == "parked" then "ar-card is-row is-parked"
		else "ar-card is-" .. (if agent.snoozed then "needs is-snoozed" else agent.lane)
	if cursor then
		class ..= " is-cursor"
	elseif remembered then
		class ..= " is-remembered"
	end
	if open then
		class ..= " is-open"
		if place.first then
			class ..= " is-first"
		end
		if place.last then
			class ..= " is-last"
		end
	end
	class ..= edge
	-- A card that came into the needs-you lane: in the agents view its tone,
	-- flourish and banner (lib/arrival.luau) say so, not the accent; the
	-- projects view keeps the accent light.
	if ctx.arrived ~= nil and ctx.arrived[agent.pane] and (agent.lane ~= "needs" or ctx.ui.view == "projects") then
		class ..= " is-arrived"
	end
	class ..= Arrival.card_class(ctx, agent, d)
	if ctx.started ~= nil and ctx.started[agent.pane] then
		class ..= " is-started"
	end
	if ctx.leaving ~= nil and ctx.leaving[agent.pane] then
		class ..= " is-leaving"
	end
	-- A lane move animates by Tern's layout transition (motionKey on the card,
	-- transition on the lanes container, Tern 0.9.27): no hand keyframes here.
	-- Its side question's answer shows (btw_box): on the phone the answer
	-- takes the card's height before the message does (cards.css).
	if open and ctx.btw ~= nil and ctx.btw.pane == agent.pane then
		class ..= " has-btw"
	end
	if dialog then
		class ..= " is-dialog"
	end
	class ..= Carousel.classes(ctx.carousel, "a" .. agent.pane, d)
	if agent.lane == "idle" and not agent.snoozed and (agent.dismissed or agent.seen) then
		class ..= " is-faded"
	end
	return class
end

-- The open card's text box (`body`, a crew member's `body-<pane>`, a
-- dialog's `scroll`) holds the field that keeps typing (U.keep_scroll), so
-- the box itself takes no menu (U.menu_around_fields). Each of its parts
-- takes a message menu instead (Menus.message), as Tern's chat menu: the
-- prompt bubble's Copy prompt with the bubble's Edit & resend and Rewind
-- (Prompt.held), your answers' Copy answers, the rest's Copy response; the
-- agent's own entries stay on the header. While a reply is typed the parts
-- take no touches (`.ar-keep-active`), so a hold there still lands on the
-- field. Only the card's own turn: the older ones over it, and what other
-- agents sent, have menus of their own (lib/v_history.luau).
function Card.hold_text(agent: C.Agent, box: any)
	local scroll = if type(box) == "table" and box.c ~= nil then box.c[1] else nil
	if scroll == nil or scroll.c == nil then
		return
	end
	local built: { [string]: any } = {}
	local function menu(part: string): any?
		if built[part] == nil then
			built[part] = Menus.message(agent, part, if part == "prompt" then Prompt.held(agent.pane) else nil) or false
		end
		return built[part] or nil
	end
	-- A part around a field (the bubble's pen keeps typing, U.keep_tap)
	-- passes the menu to its own parts, down to the field's neighbours.
	local function hold(nodes: { any }, own: any)
		for _, node in nodes do
			local p = if type(node) == "table" then node.p else nil
			if p ~= nil and (p.actions == nil or p.actions.menu == nil) then
				U.menu_around_fields({ node }, own)
				if (p.actions == nil or p.actions.menu == nil) and node.c ~= nil then
					hold(node.c, own)
				end
			end
		end
	end
	for _, child in require("./v_history").own_parts(scroll.c) do
		local p = if type(child) == "table" then child.p else nil
		if p ~= nil then
			local lead = "response"
			if p.key == "p-prompt" then
				lead = if string.find(p.class or "", "is-answers", 1, true) ~= nil then "answers" else "prompt"
			end
			local own = menu(lead)
			if own ~= nil then hold({ child }, own) end
		end
	end
end

-- Whether Tern's copy of `node` takes any text (view/acts.rs copy_text).
local function has_text(node: any): boolean
	local p = node.p
	if p.spans ~= nil or (p.text ~= nil and p.text ~= "") then return true end
	for _, child in node.c or {} do
		if has_text(child) then return true end
	end
	return false
end

-- `menu` without Tern's copy row, its submenus included.
local function hide_copy(menu: { any }): { any }
	local own = table.clone(menu)
	for i, entry in own do
		if type(entry) == "table" and entry.id == "copy" then
			own[i] = { id = "copy", hidden = true }
		elseif type(entry) == "table" and entry.items ~= nil then
			local sub = table.clone(entry)
			sub.items = hide_copy(entry.items)
			own[i] = sub
		end
	end
	return own
end

-- A closed card's menu sits on its outer node, so Tern's copy, which takes
-- the node that carries the menu, takes the whole card wherever you hold it:
-- its top edge has no text of its own. A card that shows a text field (a
-- dialog's, a search's tap field) keeps the menu on each part that holds
-- none, so the field keeps its own (Paste); Tern's copy then takes the held
-- part, so each names it, and one with no text has no copy row. Returns the
-- outer node's menu: nil when the parts carry it.
function Card.closed_menu(kids: { any }, menu: { any }?): { any }?
	if menu == nil then return nil end
	-- A kept box is hidden: nothing holds its field.
	local shown = {}
	for _, child in kids do
		if child.p.hidden ~= true then table.insert(shown, child) end
	end
	-- One node over all of them takes the menu only when none holds a field.
	local whole: any = { k = "el", p = {}, c = shown }
	U.menu_around_fields({ whole }, menu)
	if whole.p.actions ~= nil then return menu end
	U.menu_around_fields(shown, menu)
	for _, child in shown do
		local actions = child.p.actions
		if actions ~= nil and actions.menu == menu and not has_text(child) then
			actions.menu = hide_copy(menu)
		end
	end
	Menus.label_parts(shown, menu)
	return nil
end

-- The outer node of every card, plain or crew. `kids` are its parts, `main`
-- its tap area and `head` the header row in it (nil: `main` is the row).
-- `owner`: the agent whose menu and copy the card carries; nil: the caller
-- gave the menus and the check (a crew card, Crew.card), and `whole` is a
-- closed one's menu (Card.closed_menu). In order: the menu (menus.luau), the
-- check of a copy from it (C11), then in a lane a snoozed open card's wake
-- row right under `main` (`wake`) and the arrival (Arrival.decorate).
function Card.finish(ctx: C.ViewCtx, agent: C.Agent, kids: { any }, class: string, place: Place, owner: C.Agent?, main: any?, head: any?, wake: any?, whole: { any }?): any
	local children = kids
	local card_menu = whole
	if owner ~= nil then
		-- A right-click (or a touch and hold) on the card (menus.luau) opens
		-- its menu, except over its text fields, which keep their own (Paste).
		-- Tern's copy takes the node that carries it: all of a closed card
		-- (Card.closed_menu), one part of an open one (its header, cache line,
		-- context line, quick replies).
		local menu = Menus.agent(owner, ctx.ui.view, ctx.now, ctx.model_roles, ctx.model_cycle, Menus.place(ctx.ui, "card"), ctx.omp_keys, require("./run_layer").agent_menu(ctx, owner), ctx.list)
		if ctx.ui.open ~= agent.pane then
			card_menu = Card.closed_menu(kids, menu)
		else
			children = U.menu_around_fields(kids, menu)
			Menus.label_parts(children, menu)
			for _, child in children do
				local p = if type(child) == "table" then child.p else nil
				if p ~= nil and p.hidden ~= true and Card.is_box(p.key) then
					Card.hold_text(owner, child)
				end
			end
		end
		local copied = Card.copied(ctx, "a" .. owner.pane)
		if copied ~= nil then table.insert(children, copied) end
	end
	if wake ~= nil then
		local at = #children + 1
		for i, child in children do
			if child == main then
				at = i + 1
				break
			end
		end
		table.insert(children, at, wake)
	end
	if place.lane then
		Arrival.decorate(ctx, agent, place.d, children, head)
	end
	return U.el("div", {
		class = class .. (if place.tier_start then " is-tier-start" else ""),
		key = "a" .. agent.pane,
		motionKey = "agent:" .. agent.pane,
		actions = if card_menu ~= nil then { menu = card_menu } else nil,
	}, children)
end

-- The child of `parts` keyed `key`, one level down only.
local function part(parts: { any }?, key: string): any?
	for _, child in parts or {} do
		if type(child) == "table" and child.p ~= nil and child.p.key == key then
			return child
		end
	end
	return nil
end

-- A crew draws these parts directly under its tabs. Only the outer card
-- installs the menu, copy feedback and arrival decorations.
function Card.body_parts(ctx: C.ViewCtx, agent: C.Agent, at: Place, tab: { any }?): ({ any }, string)
	local d = at.d
	local open = ctx.ui.open == agent.pane
	local in_crew = tab ~= nil
	if tab ~= nil then
		local mark = draft_mark(ctx, agent)
		if mark ~= nil then table.insert(tab, mark) end
		local policy = Marks.policy(agent)
		if policy ~= nil then table.insert(tab, policy) end
		local window = U.window_tag(agent.window)
		if window ~= nil then table.insert(tab, window) end
	end
	-- A card you left keeps its text box (lib/scroll_memory.luau). A crew
	-- card keeps none of its own: its members' tabs do.
	local memory = if agent.crew == nil or in_crew then (ctx :: any).scroll_memory else nil
	local kept = if memory ~= nil then ScrollMemory.card(memory, ctx, agent, open) else nil
	-- Share the rendered scroller with the roster, including a crew member
	-- drawn through a cloned context. A card with no text has no target.
	local scroll_box = (ctx :: any).card_scroll_box
	if open and scroll_box ~= nil then
		scroll_box.pane, scroll_box.suffix = agent.pane, nil
	end
	local kids: { any }
	-- A snoozed agent keeps its full needs-you card, in the idle lane (0.79.0).
	if agent.state == "parked" then
		kids = if in_crew then { parked_open(ctx, agent) } else parked_card(ctx, agent, open)
	elseif Model.mid_turn(agent) ~= nil then
		-- A working agent that waits for you to act outside the chat keeps
		-- its working body: the stream, the pill and the steer field.
		kids = working_card(ctx, agent, open, d == 0 and ctx.ui.view ~= "projects", tab)
	elseif agent.lane == "needs" or agent.snoozed then
		kids = needs_card(ctx, agent, open, tab)
	elseif agent.lane == "working" then
		kids = working_card(ctx, agent, open, d == 0 and ctx.ui.view ~= "projects", tab)
	else
		kids = idle_card(ctx, agent, open, tab)
	end
	-- The conversation in the open card's text, and the rewind in it.
	local History = require("./v_history")
	if open then
		History.before(ctx, agent)
		kids = History.card(ctx, agent, kids)
	end
	-- The top edge (Card.top_edge), the same on every card; a crew member's
	-- tab has none: the crew's line stands for it (Crew.card).
	local line: any?, cache_class = nil, ""
	if not in_crew then
		line, cache_class = Card.top_edge(ctx, agent)
	end
	if line ~= nil then
		-- A snoozed card's wake point on it (lib/snooze.luau).
		if at.lane and agent.snoozed and agent.lane == "idle" then
			Snooze.tick(ctx, agent, line)
		end
		table.insert(kids, 1, line)
	end
	-- The kept box: the open card's text box, from the response you last
	-- read, hidden at the same path, so Tern keeps its offset.
	local kept_box = if kept ~= nil then Card.kept_box(ctx, agent, kept, Card.box_key(agent, false)) else nil
	-- Keep scroll drags on a field while a reply or search owns the keyboard.
	-- The wrappers are permanent, so editor paths do not change on focus.
	local typing = ctx.ui.search_open == true or ctx.ui.editing ~= nil
	-- While a reply is typed, the card headers are the way out (0.105.0;
	-- user, 2026-11-13: "it needs to stay up on scroll so ... tap the header
	-- should be the escape to drop the keyboard"): no field lies over them,
	-- so a tap on the open card's header leaves the field (Route.tap "leave")
	-- and a tap on another card's header opens that card, and on the phone a
	-- touch on a non-field puts the keyboard away. The text keeps its field,
	-- so a drag there still scrolls with the keyboard up, and a tap there
	-- leaves the reply field too (lib/text_leave.luau). A search keeps the
	-- header fields.
	local heads_leave = ctx.ui.search_open ~= true and ctx.ui.editing ~= nil
	local flash = (ctx :: any).card_scroll_flash
	local bar = if open and flash ~= nil and flash.pane == agent.pane then "always" else nil
	for i, child in kids do
		if typing then keep_stream(child) end
		if child.p ~= nil and (child.p.key == "body" or child.p.key == "scroll") then
			if in_crew and child.p.key == "body" then child.p.key = Card.box_key(agent, true) end
			-- The turn's prompt first, above the response (lib/v_prompt.luau), and
			-- the turns before it over that (lib/v_history.luau).
			if open then
				local long, between = Prompt.decorate(ctx, agent, child)
				History.decorate(ctx, agent, child, long, between)
				Prompt.remote(agent, child)
			end
			if open and scroll_box ~= nil then
				scroll_box.suffix = "." .. child.p.key .. ".inner.keep-stay"
			end
			kids[i] = text_box(child, typing, bar, if open and heads_leave then "text-leave=" .. tostring(ctx.ui.editing) else nil)
			if open then History.boxed(ctx, agent, kids[i]) end
		elseif typing and not heads_leave and child.p ~= nil and child.p.key == "main" then
			kids[i] = U.keep_tap(child, "head=" .. agent.pane)
		end
	end
	if kept_box ~= nil then table.insert(kids, kept_box) end
	-- The last state of a send stays on its card after the agent moved lanes and
	-- the card has no reply area to show it; it goes right under the header. A
	-- card that shows a dialog's rows leaves it out: it was for an earlier turn.
	local replying = open and Model.takes_text(ctx.ui, agent) and agent.state ~= "parked"
	local draft = ctx.ui.drafts[tostring(agent.pane)]
	if not replying and draft ~= nil and Model.live(agent) == nil then
		local state = state_node(draft, false, ctx.now)
		if state ~= nil then
			table.insert(kids, if in_crew then 1 elseif cache_class ~= "" then 3 else 2, U.div("ar-card-state", { state }, "drafted"))
		end
	end
	-- Messages omp never took stay readable where no field can hold them.
	if draft ~= nil and (agent.state == "parked" or not Model.takes_text(ctx.ui, agent)) then
		local rows = queue_rows(agent, draft, ctx.now, true)
		if #rows > 0 then table.insert(kids, U.div("ar-queue is-loose", rows, "queue")) end
	end
	return kids, cache_class
end

-- One agent's card (a crew's is Crew.card). `place`: where it is drawn.
function Card.member(ctx: C.ViewCtx, agent: C.Agent, place: Place?): any
	local at: Place = place or {}
	local open = ctx.ui.open == agent.pane
	local kids, cache_class = Card.body_parts(ctx, agent, at, nil)
	-- Every builder keys its tap area `main` among the card's parts; in the
	-- needs-you and working forms it holds the header row `head`, and an
	-- idle or parked row is that row itself.
	local main = part(kids, "main")
	local head = if main ~= nil then part(main.c, "head") else nil
	if open then
		Marks.header_policy(agent, head or main)
	elseif at.lane then
		Marks.place(ctx, agent, main, head)
	end
	local wake = if at.lane and agent.snoozed and agent.lane == "idle" and open and agent.crew == nil then Snooze.row(ctx, agent) else nil
	return Card.finish(ctx, agent, kids, Card.classes(ctx, agent, at, cache_class, is_dialog(agent)), at, agent, main, head, wake)
end

-- A card outside a lane: the projects view's open card, `d` 0 when the
-- carousel's project card holds it (its roll, lib/carousel.luau).
function Card.render(ctx: C.ViewCtx, agent: C.Agent, d: number?): any
	return Card.member(ctx, agent, { d = d })
end

-- One agent in a session of a closed window, in the lane of its activity
-- (0.133.0; lib/v_top.luau Top.background): a row as a parked agent's is,
-- with its lamp (the warning lamp when it needs you, working or idle), title,
-- its window's tag and, when quiet, how long. Its project is left to its
-- sheets: in a 243px lane it left the title and itself a few letters each (a
-- sandbox, 2026-11-04). Its icons mark it done (one that needs you: until
-- its next turn, lib/background.luau), bring it here (Tern's `log-in` arrow,
-- as bring back is) and close it; a tap on the row asks to bring it here too.
-- No window call reaches it, so it has no open card, cursor or keys
-- (docs/reference/troubleshooting.md).
function Card.background(ctx: C.ViewCtx, row: C.Background): any
	local pane = tostring(row.pane)
	local trail: { any } = {}
	if row.stale ~= nil then
		-- Its window answered no look since: what the row says is that old.
		-- 0: the time of that answer is not known.
		local age = if row.stale > 0 then " " .. Model.age(math.max(0, ctx.now - row.stale)) else ""
		table.insert(trail, U.text("ar-card-time", "no answer" .. age, "time"))
	elseif not row.working then
		table.insert(trail, U.text("ar-card-time", Model.age(math.max(0, ctx.now - row.since)), "time"))
	end
	if row.needs then
		table.insert(trail, U.ibutton("done", "check", "Dismiss until its next turn", "bg-done=" .. pane, "ar-card-x ar-press"))
	end
	table.insert(trail, U.ibutton("bring", "log-in", "Bring here (closes it there, resumes it in a new tab here)", "bg-here=" .. pane, "ar-card-x ar-press"))
	table.insert(trail, U.ibutton("close", "x", "Close (ends its program)", "bg-close=" .. pane, "ar-card-x is-close ar-press"))
	local children: { any } = {
		Card.head_row({ key = "main", class = "ar-card-main is-row", actions = { click = "bg-here=" .. pane } }, U.text("ar-card-title", row.title, "title"), if row.window == "" then "1" else row.window, {
			U.lamp(if row.needs then "needs" elseif row.working then "working" else "idle"),
		}, trail, "button"),
	}
	local copied = Card.copied(ctx, "g" .. pane)
	if copied ~= nil then
		table.insert(children, copied)
	end
	return U.el("div", {
		class = "ar-card is-row is-background",
		key = "g" .. pane,
		actions = { menu = Menus.background(row, Menus.place(ctx.ui, "row")) },
	}, children)
end

return Card
