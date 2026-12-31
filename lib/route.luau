--!strict
-- Key routing for the roster block, pure (no `tern`): roster.luau, the dock and
-- the keys sheet all ask it, so the KEYS table's `when` decides everything.
--
-- Input order (plan 3.9): the open sheet, then the focused editor, then the
-- ⌃digit chords (quick replies, a dialog's options) and ⌥⏎, then the current view.
-- `Route.key` returns the command the block runs, or nil when the key is not
-- the block's: the block's `key` hook then returns false, so the chord goes
-- back to Tern. A plain key that a sheet or an editor owns but does nothing
-- with is `none` (consumed).

local AskKeys = require("./ask_keys")
local C = require("./contracts")
local Images = require("./images")
local Keys = require("./keys")
local Model = require("./model")
local ReturnKey = require("./return_key")
local Reply = require("./reply")
local OmpKeys = require("./omp_keys")
local New = require("./new_agent")
local NewFolder = require("./new_folder")
local Crew = require("./v_crew")
local Page = require("./v_page")
local VDrawer = require("./v_drawer")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Route = {}
Route.Crew = Crew
Route.Field = require("./field") -- roster.luau has no local left for it

-- What `FormAnswers.sync` and `restore` call for a form whose question ended.
function Route.form_ended(roster: any): (pane: number, state: any, agent: any) -> ()
	return function(pane: number, state: any, agent: any)
		if Route.Field.form_ended(roster, pane, state, agent) and agent ~= nil and require("./focus_view").on_screen(roster, pane) then
			roster.ui.notice = { text = "The question ended: your text waits above the reply field", expires = os.time() + 4 }
		end
	end
end

-- The omp session whose reply the card of `agent` shows. For some seconds after
-- `/new` the list has the old session's facts, then none, and the card keeps the
-- old reply all that time: `note_sessions` holds the last one named. Nil for a
-- card with no reply.
function Route.shown_session(roster: any, agent: any): string?
	if agent.omp_session ~= nil then return agent.omp_session end
	local last = if roster.shown_sessions ~= nil then roster.shown_sessions[agent.pane] else nil
	return if last ~= nil and type(agent.text) == "string" and string.find(agent.text, "%S") ~= nil then last else nil
end

function Route.note_sessions(roster: any, list: any)
	roster.shown_sessions = roster.shown_sessions or {}
	for _, agent in if list ~= nil then list.agents else {} do
		if agent.omp_session ~= nil then roster.shown_sessions[agent.pane] = agent.omp_session end
	end
end

-- The lane's cards that the keys can go to: not one that folds out after your
-- send or close, which is not seen. One that has moved to another lane since
-- stands there, and a dismissed one stands again once it has a new need.
function Route.standing(roster: any, lane: string): { number }
	local out: { number } = {}
	for _, pane in roster.order[lane] or {} do
		local fold = if roster.folds ~= nil then roster.folds[pane] else nil
		if roster.leaving_at[pane] == nil or (roster.leaving_from[pane] or "needs") ~= lane
			or (fold ~= nil and fold.same ~= nil and not fold.same(Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane))) then
			table.insert(out, pane)
		end
	end
	return out
end

-- `act` names a block action (a KEYS `act`, or one of the step and sheet acts
-- below); `n` is a direction or a number, `key` the key an editor field gets.
export type Command = { act: string, value: string?, n: number?, key: any? }

-- The new-agent sheet's directory and message buffer. `fresh`: the folder is
-- made by the start, not picked: a new project (`name` as typed, `git`: run
-- `git init` in it) or a temp agent's throwaway folder.
export type Fresh = { kind: string, cwd: string, name: string, git: boolean }
export type Form = { cwd: string, prompt: any, fresh: Fresh? }

-- What a sheet holds beyond the frozen Contracts.Sheet. All optional; the
-- block and lib/v_sheets.luau read and write them through `Route.extra`.
--   field     the settings field with focus; "prompt" for the new-agent field
--   edit      the quick reply being edited: buffers `label` and `prompt`
--   part      which of them has the focus: "label" or "prompt"
--   form      the new-agent sheet's fields
--   root      where a plain name of a new project goes (lib/new_folder.luau)
--   naming    step 1's search is the name of a new project
--   searching step 1's search has the typing (the phone's keyboard is up
--             for it, or a key reached it): its pill looks active
--   row       step 1's search (or the name) is in the one row, on a narrow
--             screen (lib/v_row.luau, NewAgent.ROW), not in the form
--   moved     the search text an arrow chose a project for (a message typed
--             into the search goes with the pick only then)
--   nudge     how many times ⏎ was refused for a message no project was
--             chosen for (the line over the search shakes; `nudge_at`: when)
--   identity  what the block saw of the agent a confirmation names
--   title     that agent's title (a fallback when it has left the list)
--   targets   the restart review's frozen targets
--   pending   the id of the start action in flight (the sheet stays open)
--   error     why the last start failed (the fields stay)
--   background the background agent a bring or a close names, as the block
--             saw it (its window and session file go with the action)
-- A restart target. `undrawn`: Tern no longer draws it, and it restarts in any
-- live state (its sheet says what stops with it).
export type Target = { pane: number, identity: C.Identity, title: string, project: string, versions: string, latest: string?, undrawn: boolean?, stops: string?, bare: boolean?, unchecked: boolean? }
export type Extra = {
	page: number?,
	field: string?,
	edit: any?,
	part: string?,
	-- The Replies page (lib/v_quick.luau): the action removed last and its
	-- place, until undo or another removal; the list before "Restore
	-- defaults", while the list is still the defaults; whether the edited
	-- line's note is open. `row`: what the settings held for the removed action.
	removed: { a: C.QuickAction, n: number, row: any? }?,
	reset: { C.QuickAction }?,
	-- Why the edited quick action was not saved (roster.luau `commit_quick`).
	qa_error: string?,
	info: boolean?,
	form: Form?,
	root: string?,
	naming: boolean?,
	searching: boolean?,
	-- A filter shows its first result once. A pick (arrow or Back) follows
	-- the chosen project on resize, regardless of its rank. Opening sends none.
	project_reveal: ("first" | "pick" | "follow")?,
	-- The projects in the order the list shows them, for this search
	-- (lib/new_agent.luau `keep_order`).
	shown: { query: string, ids: { string } }?,
	row: boolean?,
	moved: string?,
	-- What a close or Bring here stops, frozen when the sheet opens.
	stops: string?,
	review: C.CloseReview?,
	nudge: number?,
	nudge_at: number?,
	step: number?,
	filter: any?,
	options: { worktree: boolean, model: string, thinking: string }?,
	model_roles: { [string]: string }?,
	omp_keys: any?, -- omp's chords (lib/omp_keys.luau), snapshotted when the form opens
	backspace_at: number?,
	bundles: { [string]: boolean }?, -- a new project's Kit, as you chose it (lib/new_kit.luau)
	kit_lost: { [string]: boolean }?, -- the bundles that the form said Kit cannot do any more: the next send goes without them
	kit_list: { cursor: number?, quiet: boolean? }?, -- its list of bundles is open; `quiet`: the message has no caret
	identity: C.Identity?,
	title: string?,
	targets: { Target }?,
	members: { { identity: C.Identity, title: string, stops: string? } }?,
	restart_reason: ("feed" | "extension")?,
	from_menu: boolean?, -- a question that ⏎ in `m`'s menu opened (roster.luau `menu_return`)
	restart_elsewhere: number?,
	pending: string?,
	late: { id: string, text: string }?, -- a resume the form no longer waits for, and the message as it was then
	error: string?,
	resume_error: boolean?, -- `error` is about a resume: it says itself what failed
	error_at: number?, -- epoch s the start failed, for the failed glyph's one shake (never saved)
	background: C.Background?,
	cwd: string?, -- the session explorer's project directory (lib/v_sessions.luau)
	detail: boolean?, -- the session explorer shows the selected summary in place of the list (the phone)
	sel_file: string?, -- the session explorer's selected session (lib/v_sessions.luau `sync`): `sel` follows it
	pages: number?, -- the session explorer's pages of rows shown (lib/v_sessions.luau `shown`)
	back: C.Sheet?, -- the new-agent form the session explorer opened from (`new-older`): esc goes back to it, Resume takes its message
}

-- What a confirmed sheet asks the window to do (the block adds id, gen, at).
export type Outcome = { act: C.ActKind, pane: number?, identity: C.Identity?, payload: { [string]: any }? }

-- The state routing needs, taken from the view context.
export type State = {
	view: C.View,
	kit: boolean?,
	return_sends: boolean?,
	sheet: C.SheetKind?,
	rewind_card: boolean?, -- the rewind sheet is the one on a card (lib/rewind_card.luau)
	cancel: boolean, -- the open confirmation is on Cancel
	field: string?,
	quick_row: boolean?, -- the settings sheet's cursor is on a quick action
	setting_row: boolean?, -- it is on a setting, not on a quick action nor on the line that adds one
	editing: boolean,
	page: boolean, -- a project's page is open (lib/v_page.luau)
	page_edit: boolean, -- a project page field owns the keys
	search: boolean?,
	focus_panel: boolean?,
	new_step: number?,
	new_filter: boolean?, -- the project filter contains text
	new_naming: boolean?, -- step 1's search is the name of a new project
	new_made: boolean?, -- step 2 starts in a new project's folder (its `git init` pill)
	new_worktree: boolean?, -- the Worktree control and its dock hint
	new_kit: boolean?, -- the line of a new project's Kit
	new_kit_list: boolean?, -- its list has the arrows, space, ⏎ and esc
	new_prompt: boolean?, -- the message contains text
	omp_keys: OmpKeys.Bindings?, -- the open form's omp chords for model and thinking
	answer_line: boolean, -- the editor takes an answer of your own to a dialog (no quick replies)
	card: boolean, -- an agent is selected
	open: boolean, -- a card is open
	crew: boolean?,
	needs: boolean,
	snoozed: boolean, -- the selected card is snoozed (0.79.0), or its crew has snoozed members
	snoozable: boolean, -- the selected card can be snoozed (Snooze.can), a crew's from any tab
	idle_lane: boolean, -- the agents view is on the idle lane (J / K, 0.83.0)
	on_closed: boolean?, -- the cursor is on the idle lane's line of closed sessions
	held: boolean?, -- a close waits for its undo time (u takes it back; lib/close_undo.luau)
	can_send: boolean,
	working: boolean,
	choosing: boolean, -- the focused draft's send waits for how a working omp takes it
	composer: boolean?, -- false: the focused agent has no omp composer, so no steer and no follow-up
	parked: boolean,
	outdated: boolean, -- some agent runs an older omp
	restartable: boolean?, -- the selected agent is idle on an older omp: `r` restarts it at once
	undrawn: boolean, -- Tern no longer draws the selected agent (its card restarts it)
	draft: boolean, -- the draft of the agent in focus has text and is not on its way
	sending: boolean?, -- it has text, and its last send is still on its way
	guess: boolean?, -- the reply field being typed in is empty and offers omp's guess for ⇥ (Reply.ghost)
	guessing: boolean?, -- it holds one of omp's guesses unedited, and omp has more (Reply.guess_count)
	past: boolean, -- the projects cursor is on a past session's line
	stop: boolean, -- the projects cursor is on a layer's line or row (⏎ does its act)
	older: boolean, -- the projects cursor's card has older sessions (the `older` button)
	-- The dialog of the selected agent's pane (Model.live), with no answer to
	-- it on its way: its options take ⌃1..⌃8 (`dialog`), its button ⌥⏎ (a
	-- multi-select question or the review: `dialog_go`; a hidden question:
	-- `dialog_hidden`), and ⇥ its keys (`dialog_keys`, lib/ask_keys.luau)
	-- or, while omp's field is open, the answer of your own (`dialog_other`)
	-- or the note (`dialog_note`).
	dialog: boolean,
	dialog_go: boolean,
	dialog_hidden: boolean,
	dialog_keys: boolean,
	dialog_other: boolean,
	dialog_note: boolean,
	-- The open card's dialog takes the keys (⇥ put them there): its cursor's
	-- keys come before the view's.
	asking: boolean,
	folded: boolean?, -- the card's Hide folded the question: ⇥ space ⏎ ⌥⏎ show it
	modal: boolean?, -- a modal layer with no `sheet` covers the view (lib/modal.luau)
	asking_question: boolean?, -- its dialog shows a question, not the review nor a hidden one
	asking_button: boolean?, -- its dialog shows a button alone: the review's Submit, a hidden question's Show
	asking_tabs: boolean?, -- its dialog has more than one question to step through
	-- The editor is the card's field for omp's note or own answer, open or
	-- on its way: esc closes it, back to the options.
	field_back: boolean,
	-- The open card's swipe deck (lib/ask.luau `read_deck`) has the dialog
	-- keys (⇥ gave them, `asking`), even while an answer to it is on its
	-- way: ← ↑ → decide the card on top and ⌫ undoes, as omp's own deck
	-- takes them; once every card is decided (`deck_done`), ⏎ sends.
	deck: boolean?,
	-- The open card's field holds a resend's message before its send
	-- (lib/resend.luau): esc cancels the edit.
	resend: boolean,
	rewindable: boolean?,
	deck_done: boolean?,
}

local CONFIRM: { [string]: boolean } = { close = true, restart = true, bring = true }

-- Draft states in which a send is on its way (lib/reply.luau).
local IN_FLIGHT: { [string]: boolean } = { sending = true, queued = true, confirming = true }

-- ⌃1..⌃8 carry the block's digit chords: Tern binds ⌥1..⌥9 and ⌘1..⌘9 to
-- its tabs (`goto_tab`), and a plugin cannot take a chord Tern binds.

-- What the editor itself does with a chord (lib/textedit.luau): every other
-- ⌘, ⌥ or ⌃ chord is not the editor's and goes back to Tern.
local EDIT_CTRL: { [string]: boolean } = { b = true, f = true, a = true, e = true, p = true, n = true, h = true, d = true, w = true, u = true, k = true }
local EDIT_META: { [string]: boolean } = {
	enter = true, a = true, x = true, z = true, y = true,
	left = true, right = true, up = true, down = true, backspace = true, delete = true,
}
local EDIT_ALT: { [string]: boolean } = {
	left = true, right = true, up = true, down = true, b = true, f = true, backspace = true, delete = true,
}

-- Selection ------------------------------------------------------------------

-- The pane in focus: the agents view's cursor in the cursor lane, or the
-- projects view's own cursor.
function Route.selected_pane(ui: C.Ui): number?
	if ui.view == "projects" then
		-- Cards by layer show no agent: the cursor waits for the way back,
		-- and no agent shortcut acts on a card that is not drawn.
		return if ui.pivot == "layer" then nil else ui.cursor.projects
	end
	return if C.on_closed(ui) then nil else ui.cursor[ui.lane]
end

function Route.selected(ctx: C.ViewCtx): C.Agent?
	local pane = Route.selected_pane(ctx.ui)
	-- Keep the cursor's place for j/k and Undo, but not as an action target.
	if pane ~= nil and ctx.ui.view == "agents" and ((ctx.leaving_at ~= nil and ctx.leaving_at[pane] ~= nil)
		or (ctx.leaving ~= nil and ctx.leaving[pane]) or (ctx.held ~= nil and ctx.held[pane] ~= nil)) then
		return nil
	end
	local crew = if ctx.ui.view == "agents" then Crew.find(ctx.list, pane) else nil
	return if crew ~= nil then Crew.agent(ctx.list, Crew.picked(ctx.ui, crew)) else Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, pane)
end

-- The directory of the project card that holds the projects cursor: the card
-- of its past session's line, or of its agent's line; a layer stop's folder
-- (`layer:<id>:<cwd>`, in either pivot). nil outside a card.
function Route.cursor_cwd(ctx: C.ViewCtx): string?
	local file = ctx.ui.cursor_file
	local stop = if file ~= nil then string.match(file, "^layer:[^:]+:(.+)$") else nil
	if stop ~= nil then return stop end
	-- Cards by layer show no session line: no shortcut acts on a hidden one.
	if ctx.ui.view == "projects" and ctx.ui.pivot == "layer" then return nil end
	if file ~= nil then
		for cwd, sessions in ctx.past or {} do
			for _, session in sessions do
				if session.file == file then
					return cwd
				end
			end
		end
		return nil
	end
	local agent = Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, ctx.ui.cursor.projects)
	if agent == nil or ctx.list == nil then
		return nil
	end
	for _, project in Model.projects(ctx.list, ctx.now) do
		for _, member in project.agents do
			if member.pane == agent.pane then
				return Page.primary(ctx, project)
			end
		end
	end
	return nil
end

-- What the block saw of an agent; the window checks it again right before it acts.
function Route.identity(agent: C.Agent): C.Identity
	local identity: C.Identity = { pane = agent.pane, cwd = agent.cwd, session = agent.session, state = agent.state, since = agent.since }
	if agent.state == "working" or agent.state == "waiting_input" then
		identity.turn_started, identity.omp_session = agent.turn_started, agent.omp_session
	elseif agent.state == "parked" then
		identity.parked_file = agent.parked_file
		identity.parked_working = agent.parked_state == "working"
		if identity.parked_working then identity.turn_started = agent.turn_started end
	end
	return identity
end

-- The agents a restart review lists: idle ones on an older omp (an idle loop
-- member counts: its program is idle, it only waits on its partner).
function Route.restartable(list: C.List?): { C.Agent }
	local out: { C.Agent } = {}
	if list == nil then
		return out
	end
	for _, agent in list.agents do
		if agent.omp ~= nil and agent.omp.outdated and agent.state == "idle" then
			table.insert(out, agent)
		end
	end
	return out
end

-- Whether an agent that Tern no longer draws can restart from its card: it is
-- a local omp (the window knows its omp) that is idle, works or waits.
local function undrawn_restart(agent: C.Agent): boolean
	return agent.undrawn == true
		and agent.omp ~= nil
		and (agent.state == "idle" or agent.state == "working" or agent.state == "waiting_input")
end

local function target_of(agent: C.Agent): Target
	local identity = Route.identity(agent)
	if agent.omp ~= nil then
		identity.restart_pid = agent.omp.pid
		identity.restart_session = agent.exact_session or agent.omp.session
	end
	return {
		pane = agent.pane,
		identity = identity,
		title = agent.title,
		project = agent.project,
		versions = Route.versions(agent),
		latest = if agent.omp ~= nil then agent.omp.latest else nil,
		undrawn = if agent.undrawn == true then true else nil,
		stops = if agent.omp ~= nil then agent.omp.stops else nil,
		-- Only a feed names background work: without one it is unknown, not none.
		unchecked = if agent.omp ~= nil and agent.omp.bare == true then true else nil,
		-- Tern draws an undrawn one again by its own restart.
		bare = if agent.omp ~= nil and agent.omp.bare == true and agent.omp.no_extension ~= true and agent.undrawn ~= true then true else nil,
	}
end

-- Offer a restart only if this profile might load the extension.
function Route.bare_targets(list: C.List?): { Target }
	local out: { Target } = {}
	for _, agent in if list ~= nil then list.agents else {} do
		if agent.omp ~= nil and agent.omp.bare == true and agent.omp.no_extension ~= true and agent.state == "idle" then
			table.insert(out, target_of(agent))
		end
	end
	return out
end

-- The restart review's targets, frozen when the sheet opens: the sheet shows
-- exactly these and a confirm sends exactly these. A pane (a card menu's
-- restart, or the restart of a card Tern no longer draws) keeps that agent alone.
function Route.targets(list: C.List?, pane: number?): { Target }
	local out: { Target } = {}
	if pane ~= nil and list ~= nil then
		for _, agent in list.agents do
			if agent.pane == pane and undrawn_restart(agent) then
				table.insert(out, target_of(agent))
				return out
			end
		end
	end
	for _, agent in Route.restartable(list) do
		if pane == nil or agent.pane == pane then
			table.insert(out, target_of(agent))
		end
	end
	if pane ~= nil and #out == 0 then
		for _, target in Route.bare_targets(list) do
			if target.pane == pane then table.insert(out, target) end
		end
	end
	return out
end

-- A restart that one gesture names (`r` on a card, the card menu's entry,
-- the Restart of a card Tern no longer draws) applies at once when that one
-- target is idle: no turn stops, no question closes, and its session resumes
-- in its pane (dev/kit-decisions.md decision 35). Several targets, none, or
-- one that works or waits (an undrawn agent) keep the review, and so does one
-- whose background jobs or subagents the restart would stop, or whose work
-- Simul cannot check.
function Route.restart_at_once(targets: { Target }): boolean
	return #targets == 1 and targets[1].identity.state == "idle" and targets[1].stops == nil and not targets[1].unchecked
end

-- A restart's payload for each window that holds some of its targets (`false`:
-- the roster's own): only that window can restart them.
function Route.restart_by_window(payload: { [string]: any }, window_of: (number) -> string?): { { window: string?, payload: { [string]: any } } }
	local out, by = {}, {} :: { [any]: any }
	for _, target in payload.targets do
		local window = window_of(target.pane)
		local key: any = window or false
		if by[key] == nil then
			by[key] = table.clone(payload)
			by[key].targets = {}
			table.insert(out, { window = window, payload = by[key] })
		end
		table.insert(by[key].targets, target)
	end
	return out
end

-- Sends a restart's records, one for each such window (`send`). The first
-- one; nil when it could not be stored (a later one has its own notice).
function Route.send_restart(payload: { [string]: any }, window_of: (number) -> string?, send: ({ [string]: any }, string?) -> C.Action?): C.Action?
	local first: C.Action? = nil
	for _, part in Route.restart_by_window(payload, window_of) do
		local record = send(part.payload, part.window)
		first = first or record
		if first == nil then break end
	end
	return first
end

-- Count idle restart targets from other windows in a merged roster, but
-- only send targets from this window.
function Route.feed_targets(list: C.List?): ({ Target }, number)
	local out: { Target } = {}
	local elsewhere = 0
	if list ~= nil then
		for _, agent in list.agents do
			if agent.state == "idle" and agent.omp ~= nil and agent.omp.restartable == true then
				if agent.window == nil or agent.window == list.window then
					table.insert(out, target_of(agent))
				else
					elsewhere += 1
				end
			end
		end
	end
	return out, elsewhere
end

-- An agent's current omp version as the restart review shows it (the target
-- version shows once, above the rows); for one Tern no longer draws, that first.
function Route.versions(agent: C.Agent): string
	local omp = agent.omp
	local versions = if omp ~= nil and omp.version ~= nil then "omp " .. omp.version else "Older omp"
	if agent.undrawn == true then
		return if omp ~= nil and omp.outdated then "not drawn · " .. versions else "not drawn"
	end
	return versions
end

local function blank(text: string): boolean
	return string.find(text, "%S") == nil
end

-- A sheet's extra fields (see Extra).
function Route.extra(sheet: C.Sheet): Extra
	return sheet :: any
end

function Route.state(ctx: C.ViewCtx): State
	local ui = ctx.ui
	local sheet = ui.sheet
	local agent = Route.selected(ctx)
	local open = C.open_pane(ui)
	-- A folded cursor is only a place for navigation. Do not turn its
	-- single-card restart into a review of every outdated agent.
	local cursor = if agent == nil and ui.view == "agents" then Route.selected_pane(ui) else nil
	local leaving = cursor ~= nil and ((ctx.leaving_at ~= nil and ctx.leaving_at[cursor] ~= nil)
		or (ctx.leaving ~= nil and ctx.leaving[cursor]) or (ctx.held ~= nil and ctx.held[cursor] ~= nil))
	-- An editor takes keys only while it is rendered: its agent takes a reply
	-- (or an answer of your own to its dialog) and its card is open in the
	-- view on screen.
	local edited = Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, ui.editing)
	local replying = ui.editing ~= nil and edited ~= nil and Model.takes_text(ui, edited) and open == ui.editing
	local editing = replying or ui.search_open == true
	-- The verbs of a card (reply, dismiss, stop, close, quick replies) act on
	-- the card that is open: the projects view's cursor row may have none.
	local verbs = if agent ~= nil and (ui.view == "agents" or open == agent.pane) then agent else nil
	-- While an editor has the focus, its draft is the one that counts.
	local focus = if editing then edited else verbs
	local draft = if focus ~= nil then require("./field").get(ui, focus) else nil
	local projects = ui.view == "projects"
	local cwd = if projects then Route.cursor_cwd(ctx) else nil
	local sessions = if cwd ~= nil and ctx.past ~= nil then ctx.past[cwd] else nil
	-- The selected agent's dialog, while no answer to it is on its way.
	local live: C.Live? = nil
	local shown: C.Live? = nil
	local folded = false
	if verbs ~= nil then
		local dialog, found = Model.live(verbs)
		shown = found
		if found ~= nil and Model.answering(ui, verbs) == nil then
			live = found
			folded = dialog ~= nil and VDrawer.question_folded(ctx.ui_root or ui, verbs.pane, dialog, found)
		end
	end
	-- A question the card's Hide folded counts as hidden.
	local step = if folded then "hidden" elseif live ~= nil then live.step else nil
	-- The Keys sheet marks the keys that work once it closes.
	local asking = not editing and (sheet == nil or sheet.kind == "keys") and ui.page == nil
		and verbs ~= nil and AskKeys.active(ui, verbs)
	-- A deck takes its keys only once ⇥ gave the card the dialog keys, as
	-- every other dialog does (user, 2026-12-04).
	local deck = if asking and shown ~= nil then shown.deck else nil
	local pending = if verbs ~= nil then Model.answering(ui, verbs) else nil
	local field_pending = pending ~= nil and (pending.pick == "note" or pending.pick == "other") and pending.cancel ~= true
	local answer_line = replying and edited ~= nil and Model.answer_field(ui, edited)
	local extra = if sheet ~= nil and sheet.kind == "new" then Route.extra(sheet) else nil
	local new_kit = extra ~= nil and require("./new_kit").facts(ctx, sheet) ~= nil
	return {
		kit = projects and (ui :: any).arena_kit == true and ui.page == nil,
		view = ui.view,
		return_sends = ReturnKey.sends(ctx.settings.return_key, ReturnKey.key_touch(ui)),
		sheet = if sheet ~= nil then sheet.kind else nil,
		rewind_card = sheet ~= nil and sheet.kind == "rewind" and (sheet :: any).card == true,
		cancel = sheet ~= nil and sheet.cancel,
		field = if sheet ~= nil then Route.extra(sheet).field else nil,
		quick_row = sheet ~= nil and sheet.kind == "settings" and Route.quick_row(sheet),
		setting_row = sheet == nil or sheet.kind ~= "settings" or sheet.sel <= Route.settings_count,
		editing = editing,
		page = ui.page ~= nil,
		page_edit = ui.page ~= nil and ui.page.edit ~= nil,
		search = ui.search_open == true,
		focus_panel = ui.focus_panel == true, -- ⇥'s cursor in the spheres over find
		new_step = if extra ~= nil then extra.step or 1 else nil,
		new_filter = extra ~= nil and extra.filter ~= nil and extra.filter.text ~= "",
		new_naming = extra ~= nil and extra.naming == true,
		new_made = extra ~= nil and extra.form ~= nil and extra.form.fresh ~= nil and extra.form.fresh.kind == "project",
		new_worktree = extra ~= nil and require("./new_worktree").visible(ui),
		new_kit = new_kit,
		new_kit_list = new_kit and extra ~= nil and extra.kit_list ~= nil,
		new_prompt = extra ~= nil and extra.form ~= nil and extra.form.prompt.text ~= "",
		omp_keys = if extra ~= nil then OmpKeys.read(extra.omp_keys) else nil,
		answer_line = replying and edited ~= nil and Model.answer_field(ui, edited),
		card = agent ~= nil,
		open = open ~= nil,
		crew = ui.view == "agents" and Crew.find(ctx.list, ui.open) ~= nil,
		needs = verbs ~= nil and verbs.lane == "needs",
		snoozable = verbs ~= nil and require("./snooze").can(verbs, ctx.now, ctx.list),
		snoozed = verbs ~= nil and #require("./snooze").snoozed_in(ctx.list, verbs) > 0,
		idle_lane = ui.view == "agents" and ui.lane == "idle",
		on_closed = C.on_closed(ui),
		held = ctx.undo ~= nil,
		can_send = verbs ~= nil and Model.can_send(verbs),
		working = focus ~= nil and focus.state == "working",
		composer = focus == nil or Model.has_composer(focus),
		choosing = editing and focus ~= nil and ui.choosing == focus.pane and Model.steers(focus) and draft ~= nil and draft.resend == nil and not blank(draft.buf.text) and not IN_FLIGHT[draft.state],
		parked = verbs ~= nil and verbs.state == "parked",
		outdated = not leaving and ctx.list ~= nil and ctx.list.facts.outdated > 0,
		restartable = verbs ~= nil and verbs.undrawn ~= true and verbs.state == "idle" and verbs.omp ~= nil and verbs.omp.outdated == true,
		undrawn = verbs ~= nil and undrawn_restart(verbs),
		sending = not ui.search_open and draft ~= nil and not blank(draft.buf.text) and IN_FLIGHT[draft.state] == true,
		draft = not ui.search_open and draft ~= nil and not blank(draft.buf.text) and not IN_FLIGHT[draft.state] and not draft.stopping and not draft.after_turn,
		guess = replying and not answer_line and not ui.search_open and draft ~= nil and Reply.ghost(draft) ~= nil,
		guessing = replying and not answer_line and not ui.search_open and draft ~= nil and draft.predicted ~= nil and Reply.guess_count(draft) > 1,
		past = projects and ui.cursor_file ~= nil and cwd ~= nil and string.sub(ui.cursor_file, 1, 6) ~= "layer:",
		stop = projects and ui.cursor_file ~= nil and string.sub(ui.cursor_file, 1, 6) == "layer:",
		older = sessions ~= nil and #sessions > 1,
		-- ⌃n answers a dialog's options; a form's are taps (lib/v_card.luau).
		dialog = step == "question" and live ~= nil and not live.form,
		dialog_go = (step == "question" and live ~= nil and (live.multi or live.form == true)) or step == "review",
		dialog_hidden = step == "hidden",
		dialog_keys = not asking and (step == "question" or step == "review" or step == "hidden"),
		dialog_other = step == "custom",
		dialog_note = step == "note",
		asking = asking,
		folded = folded,
		modal = ctx.modal,
		asking_question = asking and shown ~= nil and shown.step == "question",
		asking_button = asking and shown ~= nil and (shown.step == "review" or shown.step == "hidden"),
		asking_tabs = asking and shown ~= nil and (shown.step == "review" or (shown.step == "question" and (shown.of or 0) > 1)),
		field_back = answer_line and (step == "note" or step == "custom" or field_pending or (edited ~= nil and Model.form_field_open(ui, edited))),
		deck = deck ~= nil,
		resend = editing and draft ~= nil and draft.resend ~= nil and draft.resend.going == nil,
		rewindable = verbs ~= nil and open == verbs.pane and require("./v_history").can(verbs) and require("./rewind_page").can(verbs, ui.drafts[tostring(verbs.pane)]),
		deck_done = deck ~= nil and deck.done,
	}
end

-- Whether the settings sheet's cursor is on a quick action (not on a setting
-- nor on the line that adds one): its keys differ (lib/keys.luau).
-- `settings_count`: the settings above them (lib/v_sheets.luau sets it).
Route.settings_count = math.huge

function Route.quick_row(sheet: C.Sheet): boolean
	local count = (Route.extra(sheet) :: any).qa_count or C.LIMIT.actions
	return sheet.kind == "settings" and sheet.sel > Route.settings_count and sheet.sel <= Route.settings_count + count
end

-- Which KEYS rows apply ----------------------------------------------------------

-- Whether a `when` of lib/keys.luau holds.
function Route.holds(state: State, when: string?): boolean
	if when == nil or when == "always" then
		return true
	elseif when == "focus-panel" then
		return state.search == true and state.focus_panel == true
			and state.sheet == nil and not state.page
	elseif when == "focus-open" then
		return state.search == true and state.focus_panel ~= true
			and state.sheet == nil and not state.page and not state.asking
	elseif when == "focus-toggle" then
		return Route.holds(state, "focus-panel") or (state.sheet == nil and not state.page
			and not state.editing and not state.search and not state.asking)
	elseif when == "crew" then
		return state.crew == true and state.open
	elseif when == "page" then
		return state.page and not state.page_edit
	elseif when == "page-edit" then
		return state.page_edit
	elseif when == "search" then
		return state.search == true
	elseif when == "not-search" then
		return state.search ~= true and not state.choosing
	elseif when == "field-leave" then
		return state.search ~= true and not state.choosing and not state.field_back and not state.resend
	elseif when == "resend" then
		return state.resend and state.search ~= true and not state.choosing
	elseif when == "field-back" then
		return state.field_back
	elseif when == "card" then
		return state.card
	elseif when == "jump" then
		return state.card and not state.folded
	elseif when == "folded" then
		-- Return shows what Hide folded, but not on a line with its own Return.
		return state.folded == true and not state.past and not state.stop
	elseif when == "open" then
		return state.open
	elseif when == "reply" then
		return not state.search and not state.answer_line and not state.working
	elseif when == "needs" then
		return state.needs
	elseif when == "snoozed" then
		return state.snoozed
	elseif when == "snoozable" then
		return state.snoozable
	elseif when == "idle-lane" then
		return state.idle_lane
	elseif when == "on-closed" then
		return state.on_closed == true
	elseif when == "menu" then
		return state.card or state.on_closed == true or state.past or state.stop
	elseif when == "held" then
		return state.held == true
	elseif when == "can-send" then
		return state.can_send
	elseif when == "can-quick" then
		return state.can_send and not state.working
	elseif when == "choosing" then
		return state.choosing
	elseif when == "choosing-omp" then
		return state.choosing and state.composer ~= false
	elseif when == "draft" then
		-- While a working agent's send waits for its mode, the modes replace send.
		return state.draft and not state.choosing
	elseif when == "guess" then
		return state.guess == true
	elseif when == "guessing" then
		return state.guessing == true
	elseif when == "working" then
		return state.working
	elseif when == "rewindable" then
		return state.rewindable == true
	elseif when == "parked" then
		return state.parked
	elseif when == "outdated" then
		-- On the card of an idle agent on an older omp, or of one Tern no
		-- longer draws, `r` restarts that agent; elsewhere it reviews them all.
		return state.outdated and not state.undrawn and state.restartable ~= true
	elseif when == "restartable" then
		return state.restartable == true and not state.undrawn
	elseif when == "undrawn" then
		return state.undrawn
	elseif when == "past" then
		return state.past
	elseif when == "stop" then
		return state.stop
	elseif when == "older" then
		return state.older
	elseif when == "dialog" then
		return state.dialog
	elseif when == "dialog-go" then
		return state.dialog_go
	elseif when == "dialog-hidden" then
		return state.dialog_hidden and not state.folded
	elseif when == "dialog-other" then
		return state.dialog_other
	elseif when == "dialog-note" then
		return state.dialog_note
	elseif when == "dialog-keys" then
		return state.dialog_keys
	elseif when == "asking" then
		return state.asking
	elseif when == "asking-cursor" then
		-- A deck shows no cursor: its arrows decide its card on top.
		return state.asking and state.asking_question == true and state.deck ~= true
	elseif when == "asking-button" then
		return state.asking and state.asking_button == true
	elseif when == "asking-tabs" then
		return state.asking and state.asking_tabs == true and state.deck ~= true
	elseif when == "asking-send" then
		return state.asking and (state.deck ~= true or state.deck_done == true)
	elseif when == "deck" then
		return state.deck == true
	elseif when == "deck-card" then
		return state.deck == true and state.deck_done ~= true
	end
	local kind = string.match(when, "^sheet:(.+)$")
	if kind == nil or state.sheet == nil then
		return false
	end
	if state.new_kit_list == true then
		-- The open list of a new project's bundles has the keys.
		return kind == "new-kit-list"
	elseif kind == "confirm" then
		return CONFIRM[state.sheet] == true
	elseif kind == "rewind-card" then
		return state.sheet == "rewind" and state.rewind_card == true
	elseif kind == "rewind-page" then
		return state.sheet == "rewind" and state.rewind_card ~= true
	elseif kind == "new1" then
		return state.sheet == "new" and (state.new_step or 1) == 1
	elseif kind == "new-list" then
		return state.sheet == "new" and (state.new_step or 1) == 1 and state.new_naming ~= true
	elseif kind == "new-naming" then
		return state.sheet == "new" and (state.new_step or 1) == 1 and state.new_naming == true
	elseif kind == "new-close" then
		return state.sheet == "new" and state.new_naming ~= true
	elseif kind == "new2" then
		return state.sheet == "new" and state.new_step == 2
	elseif kind == "new-worktree" then
		return state.new_worktree == true
	elseif kind == "new-kit" then
		return state.new_kit == true
	elseif kind == "new-made" then
		return state.sheet == "new" and state.new_step == 2 and state.new_made == true
	elseif kind == "new2-empty" then
		return state.sheet == "new" and state.new_step == 2 and not state.new_prompt
	elseif kind == "settings-field" then
		-- ⇥ moves between a quick action's two fields; the folder field has one.
		return state.sheet == "settings" and state.field == "quick"
	elseif kind == "settings-model" then
		-- The classifier model row's list (lib/model_pick.luau).
		return state.sheet == "settings" and state.field == "model"
	elseif kind == "settings-pages" then
		return state.sheet == "settings" and state.field == nil
	elseif kind == "settings-row" then
		return state.sheet == "settings" and state.field == nil and state.setting_row ~= false
	elseif kind == "settings-quick" then
		return state.sheet == "settings" and state.field == nil and state.quick_row == true
	elseif kind == "settings-choice" then
		-- Every tab has choice rows (lib/v_sheets.luau `SETTINGS`).
		return state.sheet == "settings" and state.field == nil
	end
	return kind == state.sheet
end

-- Resolve the key rows that depend on the Return setting, and the rows of omp's
-- own chords (`omp`, lib/omp_keys.luau) from the open form's snapshot.
function Route.binding(row: Keys.Key, sends: boolean, omp: OmpKeys.Bindings?): Keys.Key
	if row.omp ~= nil and omp ~= nil then
		-- The first of omp's chords for the action, as omp's own file sets it.
		local chord = ((omp :: any)[row.omp] or {})[1]
		if type(chord) == "string" then
			local resolved = table.clone(row)
			local caps, upper = OmpKeys.caps(chord)
			resolved.keys, resolved.upper = caps, upper or nil
			return resolved
		end
	end
	if sends or row.newline_keys == nil then return row end
	local resolved = table.clone(row)
	resolved.keys = row.newline_keys
	return resolved
end

function Route.editor_hint(ctx: C.ViewCtx): string
	local sends = ReturnKey.sends(ctx.settings.return_key, ReturnKey.key_touch(ctx.ui))
	local parts: { string } = {}
	for _, row in Keys do
		if row.scope == "editor" and row.newline_keys ~= nil then
			table.insert(parts, table.concat(Route.binding(row, sends).keys, "") .. " " .. row.label)
		end
	end
	return table.concat(parts, " · ")
end

-- What a project's page takes from the view under it (`page_key`).
local PAGE_KEEPS: { [string]: boolean } = { ["new-here"] = true, ["sheet-keys"] = true, ["sheet-settings"] = true }

-- The rows valid in the focus, in the input order: the open sheet's keys, else
-- the editor's, else both views' keys and the current view's. With `behind`,
-- an open sheet is ignored (the keys sheet marks the rows of the view under
-- it). `send` also shows while a draft has text and no editor has the focus.
function Route.rows(state: State, behind: boolean?): { Keys.Key }
	local out: { Keys.Key } = {}
	if state.modal then return out end
	local sheet = if behind == true then nil else state.sheet
	if behind == true and state.sheet ~= nil then
		state = table.clone(state)
		state.sheet = nil
	end
	for _, row in Keys do
		local scope = row.scope
		local include = false
		if sheet ~= nil then
			include = row.when ~= nil and string.sub(row.when, 1, 6) == "sheet:"
		elseif state.page then
			-- An open page takes the view's place, including while a page field owns the keys.
			-- Outside a field `n`, `?` and `,` keep their meaning (`page_key`).
			include = scope == "page" or (behind == true and not state.page_edit and row.act ~= nil and PAGE_KEEPS[row.act] == true)
		elseif state.kit then
			include = scope == "kit" or scope == "views" and row.act ~= "search"
		elseif Route.holds(state, "focus-panel") then
			include = scope == "focus"
		elseif state.editing then
			include = scope == "editor" or scope == "focus"
		elseif state.asking then
			-- The cursor's keys, and the dialog's ⌃n and ⌥⏎.
			include = scope == "answer" or (scope == "cards" and string.sub(row.when or "", 1, 6) == "dialog")
		else
			include = scope == "views" or scope == "cards" or scope == state.view or scope == "focus"
				or (scope == "editor" and row.act == "send" and state.can_send)
		end
		if include and Route.holds(state, row.when) then
			table.insert(out, Route.binding(row, state.return_sends ~= false, state.omp_keys))
		end
	end
	return out
end

-- Whether a view act is valid in the focus: some row of both views' scopes or
-- the current view's with that `act` has a `when` that holds.
local function allowed(state: State, act: string): boolean
	for _, row in Keys do
		if row.act == act and (row.scope == "views" or row.scope == "cards" or row.scope == state.view) and Route.holds(state, row.when) then
			return true
		end
	end
	return false
end

-- Keys ----------------------------------------------------------------------------

local function plain(key: any): boolean
	return key.ctrl ~= true and key.alt ~= true and key.meta ~= true
end

-- The key as one string: its text when it types any ("X" for shift+x), else
-- its name.
local function char(key: any): string?
	local text = key.text
	local k = if type(text) == "string" and text ~= "" then text else key.name
	if type(k) ~= "string" then
		return nil
	end
	if key.shift == true and #k == 1 then
		k = string.upper(k)
	end
	return k
end

local function is_escape(key: any): boolean
	return plain(key) and (key.name == "escape" or key.name == "esc")
end

-- The number a ⌃digit key asks for (⌃1..⌃`max`), or nil.
local function option_number(key: any, max: number): number?
	if key.ctrl ~= true or key.alt == true or key.meta == true then
		return nil
	end
	local n = tonumber(key.name)
	if n ~= nil and n >= 1 and n <= max and n == math.floor(n) then
		return n
	end
	return nil
end

-- The quick reply a key asks for (⌃1..⌃4), or nil.
local function quick_number(key: any): number?
	return option_number(key, C.LIMIT.quick)
end

-- Whether a text field takes the key (typing, moving, deleting, pasting, and
-- the chords lib/textedit.luau and lib/reply.luau know). Any other chord is
-- not the field's.
local function editor_owns(key: any): boolean
	local name = key.name
	if name == "paste" then
		return true
	end
	local ctrl, alt, meta = key.ctrl == true, key.alt == true, key.meta == true
	if not (ctrl or alt or meta) then
		return true
	elseif ctrl and not alt and not meta then
		return EDIT_CTRL[name] == true or quick_number(key) ~= nil
	elseif meta and not alt and not ctrl then
		return EDIT_META[name] == true
	elseif alt and not meta and not ctrl then
		if EDIT_ALT[name] == true then
			return true
		end
		-- An Option character types its text.
		return type(key.text) == "string" and key.text ~= "" and key.text ~= name
	end
	return false
end

local function none(): Command
	return { act = "none" }
end

function Route.sheet_key(state: State, key: any): Command?
	local kind: string = state.sheet or ""
	local name = key.name
	local k = char(key)
	local is_plain = plain(key)
	if kind == "new" then
		if name == "tab" and not (state.new_step == 2 and state.omp_keys ~= nil and OmpKeys.any(state.omp_keys.thinking, key)) then return none() end
		if is_escape(key) then
			if (state.new_step or 1) == 1 and state.new_naming then
				return { act = "new-name-off" }
			end
			if (state.new_step or 1) == 1 and state.new_filter then return { act = "new-filter-clear", value = "esc" } end
			return { act = "sheet-cancel" }
		end
		-- ⌃⌥: the two other ways to start, chords no editor takes.
		local chord = key.alt == true and key.ctrl == true and not key.meta
		if (state.new_step or 1) == 1 and not state.new_naming and chord and name == "n" then
			return { act = "new-project" }
		elseif (state.new_step or 1) == 1 and not state.new_naming and chord and name == "t" then
			return { act = "new-temp" }
		end
		if (state.new_step or 1) == 1 then
			if state.new_naming then
				-- The name is a one-line field: the arrows move its caret.
				if name == "enter" and not key.shift and not key.alt and not key.ctrl then
					return { act = "new-next" }
				end
			elseif is_plain and (name == "up" or name == "down" or name == "left" or name == "right") then
				return { act = "new-move", n = if name == "up" or name == "left" then -1 else 1 }
			elseif name == "enter" and not key.shift and not key.alt and not key.ctrl then
				return { act = "new-next" }
			end
		elseif state.omp_keys ~= nil and OmpKeys.any(state.omp_keys.model_next, key) then
			-- omp's own chords (lib/omp_keys.luau), before the editor sees the key.
			return { act = "new-option", value = "model", n = 1 }
		elseif state.omp_keys ~= nil and OmpKeys.any(state.omp_keys.model_prev, key) then
			return { act = "new-option", value = "model", n = -1 }
		elseif state.omp_keys ~= nil and OmpKeys.any(state.omp_keys.thinking, key) then
			return { act = "new-option", value = "thinking", n = 1 }
		elseif key.alt == true and key.ctrl == true and not key.meta and name == "w" then
			-- omp has no worktree chord; Control keeps macOS from typing the Option character.
			return { act = "new-option", value = "worktree", n = 1 }
		elseif chord and name == "g" then
			-- A new project's `git init` pill.
			return { act = "new-option", value = "git", n = 1 }
		elseif chord and name == "k" and state.new_kit == true then
			return { act = "new-bundles", key = key }
		elseif is_plain and name == "backspace" then
			return { act = "new-backspace", key = key }
		elseif ReturnKey.submit(key, state.return_sends ~= false) then
			return { act = "sheet-confirm" }
		end
		return if editor_owns(key) then { act = "field-key", key = key } else nil
	end
	if is_escape(key) then
		-- The rewind page closes omp's own page with it (lib/rewind_page.luau).
		return { act = if kind == "rewind" then "rwp-cancel" else "sheet-cancel" }
	end
	if kind == "settings" then
		if state.field ~= nil then
			-- A quick action's two fields: ⇥ goes between the button text and what it sends.
			if is_plain and name == "tab" then
				return { act = if state.field == "quick" then "sheet-field" else "settings-page", n = if key.shift == true then -1 else 1 }
			end
			if editor_owns(key) then
				return { act = "field-key", key = key }
			end
			return nil
		end
		if is_plain and name == "tab" then
			return { act = "settings-page", n = if key.shift == true then -1 else 1 }
		elseif key.alt == true and not key.ctrl and not key.meta and (name == "up" or name == "down") then
			-- ⌥↑ ⌥↓: the quick action at the cursor moves one place (lib/v_quick.luau).
			return { act = "quick-move", n = if name == "up" then -1 else 1 }
		elseif is_plain and (k == "1" or k == "2" or k == "3" or k == "4") then
			return { act = "settings-page", value = k }
		elseif is_plain and name == "backspace" then
			return { act = "settings-reset" }
		elseif is_plain and (name == "space" or k == " ") then
			return { act = "sheet-change" }
		end
		if is_plain and k == "," then
			return { act = "sheet-cancel" }
		end
		if is_plain and (name == "left" or name == "right" or k == "h" or k == "l") then
			return { act = "setting-step", n = if name == "left" or k == "h" then -1 else 1 }
		end
	elseif kind == "keys" then
		if is_plain and k == "?" then
			return { act = "sheet-cancel" }
		end
		return if is_plain then none() else nil
	elseif kind == "sessions" then
		-- The session explorer's rows take j k ↑ ↓ and ⏎ below.
	elseif kind == "rewind" then
		-- The rewind (lib/rewind_page.luau): j k ↑ ↓ move omp's pick, or the cut
		-- in the card's text; ⏎ rewinds there.
		if not is_plain then
			return nil
		end
		if name == "down" or k == "j" then
			return { act = "rwp-move", n = 1 }
		elseif name == "up" or k == "k" then
			return { act = "rwp-move", n = -1 }
		elseif name == "enter" then
			return { act = "rwp-go" }
		elseif k == "p" then
			return { act = "rwp-mode" }
		end
		return none()
	else
		-- A confirmation: ⇥ ← → switch between Cancel and the confirm button.
		if not is_plain then
			return nil
		end
		if name == "tab" or name == "left" or name == "right" then
			return { act = "sheet-toggle" }
		elseif name == "enter" then
			return { act = "sheet-confirm" }
		end
		return none()
	end
	-- The settings rows and session rows have a cursor.
	if not is_plain then
		return nil
	end
	if name == "down" or k == "j" then
		return { act = "sheet-move", n = 1 }
	elseif name == "up" or k == "k" then
		return { act = "sheet-move", n = -1 }
	elseif name == "enter" then
		return { act = "sheet-change" }
	end
	return none()
end

local function editor_key(state: State, key: any): Command?
	if state.search then
		if is_escape(key) then return { act = "search-clear" } end
		if key.name == "enter" and plain(key) then return { act = "search-keep" } end
		if editor_owns(key) then return { act = "search-edit", key = key } end
		return nil
	end
	-- A working agent's send waits for how omp takes it: ⌃1 (or ⌘⏎ again)
	-- steers, ⌃2 after the turn, ⌃3 interrupts first; esc goes back.
	if state.choosing then
		if is_escape(key) then
			return { act = "unchoose" }
		end
		local mode = option_number(key, 3)
		if mode ~= nil then
			return { act = "send-mode", n = mode }
		end
		if ReturnKey.submit(key, state.return_sends ~= false) then
			return { act = "send-mode", n = 1 }
		end
	end
	if is_escape(key) then
		-- omp's own field open for a note or an answer of your own: esc closes
		-- it as omp's esc (Keep) does, back to the options (user, 2026-11-13:
		-- "a keyboard way to exit the note without saving").
		if state.field_back then
			return { act = "answer-back" }
		end
		if state.resend then
			return { act = "resend-cancel" }
		end
		return { act = "leave-editor" }
	end
	if ReturnKey.submit(key, state.return_sends ~= false) then
		-- The same send guard applies to Return and ⌘⏎.
		return if state.draft or state.sending then { act = "send" } else none()
	end
	if editor_owns(key) then
		return { act = "edit", key = key }
	end
	return nil
end

-- An open project page: esc goes back, `n` starts an agent in its primary
-- folder, `?` and `,` open their sheets; while a page field owns the keys,
-- ⏎ saves the field and esc closes the menu.
local function page_key(state: State, key: any): Command?
	if state.page_edit then
		if is_escape(key) then
			return { act = "page-edit-close" }
		elseif key.name == "enter" and plain(key) then
			return { act = "page-field-done" }
		end
		return if editor_owns(key) then { act = "page-key", key = key } else nil
	end
	if not plain(key) then
		return nil
	end
	local k = char(key)
	if is_escape(key) then
		return { act = "page-close" }
	elseif k == "e" then
		return { act = "page-title" }
	elseif k == "n" then
		return { act = "page-new" }
	elseif k == "?" then
		return { act = "sheet-keys" }
	elseif k == "," then
		return { act = "sheet-settings" }
	end
	return none()
end

-- The open card's dialog keys (lib/ask_keys.luau), as omp's own dialog takes
-- them: j k ↑ ↓ move the cursor, h l ← → ⇥ ⇧⇥ go to the previous or next
-- question, space picks or checks, n opens the note on the option, the
-- Return key setting's send key sends (plain ⏎ picks when it makes new
-- lines), esc gives the keys back. Every other letter does nothing, as in
-- omp's dialog (user, 2026-11-13: `n` opened the new-agent sheet); the
-- rest (1 2 / , ?) stay the view's.
local function ask_key(state: State, key: any): Command?
	local name = key.name
	-- The keys do what the dialog's step offers, as the KEYS rows' `when` say:
	-- no cursor on the review or a hidden question, no tabs on a lone one.
	local cursor, tabs = Route.holds(state, "asking-cursor"), Route.holds(state, "asking-tabs")
	if ReturnKey.submit(key, state.return_sends ~= false) then
		return { act = "dialog-send" }
	end
	if name == "tab" and key.ctrl ~= true and key.alt ~= true and key.meta ~= true then
		if state.dialog_other or state.dialog_note then
			return { act = "answer-other" }
		end
		return if tabs then { act = "dialog-tab", n = if key.shift == true then -1 else 1 } else none()
	end
	if not plain(key) then
		return nil
	end
	local k = char(key)
	if is_escape(key) then
		return { act = "dialog-leave" }
	elseif k == "j" or name == "down" then
		return if cursor then { act = "dialog-move", n = 1 } else none()
	elseif k == "k" or name == "up" then
		return if cursor then { act = "dialog-move", n = -1 } else none()
	elseif k == "h" or name == "left" then
		return if tabs then { act = "dialog-tab", n = -1 } else none()
	elseif k == "l" or name == "right" then
		return if tabs then { act = "dialog-tab", n = 1 } else none()
	elseif name == "space" or k == " " or name == "enter" then
		-- ⏎ makes no new line here: when the Return key does not send, it picks.
		return if cursor or Route.holds(state, "asking-button") then { act = "dialog-pick" } else none()
	elseif k == "n" then
		return if cursor then { act = "dialog-note" } else none()
	elseif k ~= nil and string.match(k, "^%a$") ~= nil then
		return none()
	end
	return nil
end

local function view_key(state: State, key: any): Command?
	if not plain(key) then
		return nil
	end
	local name = key.name
	local k = char(key)
	local act: string = ""
	if k == "1" then
		act = "view-agents"
	elseif k == "2" then
		act = "view-projects"
	elseif k == "3" then
		act = "view-kit"
	elseif k == "/" then
		act = "search"
	elseif k == "," then
		act = "sheet-settings"
	elseif k == "?" then
		act = "sheet-keys"
	elseif state.crew and (k == ";" or k == "'") then
		return { act = "crew-step", n = if k == ";" then -1 else 1 }
	elseif k == "j" or name == "down" then
		return { act = "step-card", n = 1 }
	elseif k == "k" or name == "up" then
		return { act = "step-card", n = -1 }
	elseif name == "enter" then
		-- On a past session's line ⏎ resumes it; on a layer's line or row it
		-- does that line's act; on an agent's it jumps.
		act = if state.on_closed then "rc-fold" elseif state.past then "resume" elseif state.stop then "stop-go"
			elseif state.folded then "dialog-focus" else "jump"
	elseif k == "n" then
		-- A new agent: in the projects view the plus of the cursor's project card,
		-- elsewhere the new-agent sheet.
		act = if state.view == "projects" then "new-here" else "sheet-new"
	elseif state.view == "projects" and k == "o" then
		act = "older"
	elseif state.view == "projects" and k == "e" then
		act = "sph:open"
	elseif state.view == "agents" and (k == "h" or name == "left") then
		return { act = "step-lane", n = -1 }
	elseif state.view == "agents" and (k == "l" or name == "right") then
		return { act = "step-lane", n = 1 }
	elseif state.folded and (name == "space" or k == " ") then
		act = "dialog-focus"
	-- The verbs of a card work in both views, on the card that is open.
	elseif name == "tab" then
		-- omp's field open for an answer of your own or a note takes it; any
		-- other dialog takes its keys (lib/ask_keys.luau); any other card a reply.
		if state.dialog_other or state.dialog_note then
			act = "answer-other"
		elseif state.dialog_keys then
			act = "dialog-focus"
		else
			act = "reply"
		end
	-- x closes the selected agent in every lane, as its header's x does
	-- (user, 2026-11-06: "make the x key match the icon"; 2026-11-12: the
	-- idle lane's shift+x "should be the same as the other lanes"); d marks
	-- a needs-you card done.
	elseif k == "x" then
		act = "sheet-close"
	elseif k == "u" and state.held then
		-- Takes the newest close waiting for its undo time back.
		act = "close-undo"
	elseif k == "d" then
		act = "dismiss"
	elseif k == "s" then
		act = "snooze"
	elseif k == "S" then
		act = "wake"
	elseif k == "J" and state.idle_lane then
		act = "tier-next"
	elseif k == "K" and state.idle_lane then
		act = "tier-prev"
	elseif k == "m" then
		act = "card-menu"
	elseif k == "b" then
		act = "unpark"
	elseif k == "i" then
		act = "interrupt"
	elseif k == "g" then
		act = "git-agent"
	elseif k == "w" then
		act = "rwp-open"
	elseif k == "r" then
		act = if state.restartable or state.undrawn then "restart" else "sheet-restart"
	elseif name == "escape" or name == "esc" then
		act = "close-card"
	end
	if act ~= "" and allowed(state, act) then
		return { act = act }
	end
	return nil
end

-- The command for a key, or nil when the key is not the block's.
function Route.key(state: State, key: any): Command?
	if type(key.name) ~= "string" then
		return nil
	end
	-- A modal layer takes what the view behind it would; the rest is Tern's.
	if state.modal then
		if plain(key) then return none() end
		local behind = table.clone(state)
		behind.modal = false
		return if Route.key(behind, key) ~= nil then none() else nil
	end
	if state.sheet ~= nil then
		return Route.sheet_key(state, key)
	end
	if state.page then
		return page_key(state, key)
	end
	if state.kit then
		if not plain(key) then return nil end
		local acts: { [string]: string } = { ["1"] = "view-agents", ["2"] = "view-projects", ["3"] = "view-kit",
			[","] = "sheet-settings", ["?"] = "sheet-keys", n = "sheet-new" }
		local act = acts[char(key) or ""]
		return if act then { act = act } else nil
	end
	-- The panel owns every key before search, including chords that would
	-- otherwise scroll, answer or send to a card.
	if Route.holds(state, "focus-panel") then
		local name = key.name
		if name == "tab" or is_escape(key) then return { act = "fc-close" } end
		if plain(key) then
			if name == "up" or name == "down" then
				return { act = "fc-move", n = if name == "down" then 1 else -1 }
			elseif name == "left" or name == "right" then
				return { act = "fc-lens", n = if name == "right" then 1 else -1 }
			elseif name == "enter" then
				return { act = "fc-activate", value = "close" }
			elseif name == "space" or key.text == " " then
				return { act = "fc-activate" }
			elseif char(key) == "f" then
				return { act = "focus-toggle-all" }
			end
		end
		return { act = "fc-type", key = key }
	end
	if Route.holds(state, "focus-open") and key.name == "tab" and plain(key) then
		return { act = "fc-open" }
	end
	if state.editing then
		return editor_key(state, key)
	end
	-- From turn to turn of yours in the open card's text (lib/v_history.luau).
	if state.open and state.card and key.alt and key.shift and not key.ctrl and not key.meta and (key.name == "up" or key.name == "down") then
		return { act = "hist-step", n = if key.name == "up" then -1 else 1 }
	end
	-- Scroll only the open card, never a focused text field or a sheet.
	if state.open and state.card and not key.shift and not key.meta then
		if key.alt and not key.ctrl then
			if key.name == "up" then return { act = "scroll-card", value = "page-up" } end
			if key.name == "down" then return { act = "scroll-card", value = "page-down" } end
		elseif key.ctrl and not key.alt then
			if key.name == "y" then return { act = "scroll-card", value = "line-up" } end
			if key.name == "e" then return { act = "scroll-card", value = "line-down" } end
			if key.name == "u" then return { act = "scroll-card", value = "line-up", n = 6 } end
			if key.name == "d" then return { act = "scroll-card", value = "line-down", n = 6 } end
			if key.name == "b" then return { act = "scroll-card", value = "page-up" } end
			if key.name == "f" then return { act = "scroll-card", value = "page-down" } end
		end
	end
	-- ⌃1..⌃4 send a quick reply to an agent that takes one; ⌃1..⌃8 answer the
	-- dialog of one that asks (a check on a multi-select question).
	local n = option_number(key, C.LIMIT.options)
	if n ~= nil then
		if n <= C.LIMIT.quick and Route.holds(state, "can-quick") then
			return { act = "quick", n = n }
		elseif Route.holds(state, "dialog") then
			return { act = "answer", n = n }
		end
		return nil
	end
	-- ⌥⏎ presses the dialog's button: the checks or the review go, a hidden
	-- question shows.
	if key.name == "enter" and key.alt == true and key.meta ~= true and key.ctrl ~= true then
		if Route.holds(state, "dialog-go") or Route.holds(state, "dialog-hidden") or state.folded then
			return { act = "answer-go" }
		end
		return nil
	end
	-- A deck with the dialog keys takes omp's own: ← no, ↑ skip, → yes on the
	-- card on top, ⌫ undo, and the card's own ⇧⌫ start over; ⏎ (the dialog's
	-- send, below) sends the answers once every card is decided. The drawer
	-- refuses a verdict while another is on its way, and holds an undo.
	if state.deck and plain(key) then
		local name = key.name
		local back = if key.shift == true then "restart" else "undo"
		local verdict = if name == "left" then "no" elseif name == "right" then "yes" elseif name == "up" then "skip" elseif name == "backspace" then back else nil
		if verdict ~= nil then
			if state.deck_done and verdict ~= "undo" and verdict ~= "restart" then
				return none()
			end
			return { act = "deck", value = verdict }
		end
	end
	if state.asking then
		local command = ask_key(state, key)
		if command ~= nil then
			return command
		end
	end
	if Route.holds(state, "focus-toggle") and plain(key) and char(key) == "f" then
		return { act = "focus-toggle-all" }
	end
	return view_key(state, key)
end

-- Taps ------------------------------------------------------------------------------

-- Ignore rapid taps on controls that slide under the pointer as a card moves.
Route.DOUBLE_MS = 450

export type Tap = { pane: number, at: number, closed: boolean? }

-- A send from a working agent's field empties it, and the empty field holds
-- stop in the slot where send just was (lib/v_card.luau `reply_area`): a
-- second tap of a double tap on send lands on stop. So a stop on `pane`
-- within STOP_GUARD_MS after a send from that pane's field (`sent`: the
-- pane and tern.now() ms of the send) does nothing; any later stop, or a
-- stop on another agent, interrupts at once.
Route.STOP_GUARD_MS = 700

function Route.stop_ignored(sent: Tap?, pane: number, now: number): boolean
	return sent ~= nil and sent.pane == pane and now - sent.at < Route.STOP_GUARD_MS
end

-- A stop on its way (roster.luau `stop_sent`: the `since` and session of the
-- turn it stops) holds back another stop only for that turn: once the agent
-- is in another turn, or not working, a stop is the new turn's own.
function Route.stop_holds(stop: { since: number, session: number? }, agent: C.Agent?): boolean
	return agent ~= nil and agent.state == "working" and agent.since == stop.since and agent.session == stop.session
end


-- What a tap on the card or row of `pane` does, in the view on screen. `head`:
-- the tap landed on the header of a card that has an open form (act `head`);
-- else on the open card's text, a parked or exited agent's row (no open form)
-- or a line of the projects view (act `card`).
-- "open" on any card but the open one (it opens, in place in the projects
-- view, and the view stays). On the open card: "leave" while its reply field
-- has the focus (`typing`: the first tap only leaves the field, on the phone
-- it puts the keyboard away); else "close" on its header, as esc does (user,
-- 2026-11-02: "make tapping an agent card header collapse the card"), and
-- "stay" anywhere else. An open crew card shows its picked member
-- (`crew_active`, the pane C.open_pane gives), but its header acts on the
-- crew's root (`ui.open`), so a tap there closes the crew card too.
function Route.tap(ui: C.Ui, pane: number, typing: number?, head: boolean?): string
	local open = C.open_pane(ui)
	local crew_head = head == true and ui.view == "agents" and ui.open == pane
	if open ~= pane and not crew_head then
		return "open"
	end
	if typing == open then
		return "leave"
	end
	return if head == true then "close" else "stay"
end

-- Protect moving controls, but allow a copy and the open card's turn list.
function Route.second_tap(tap: Tap?, act: string, value: string?, now: number, open: number?): number?
	if tap == nil or now - tap.at > Route.DOUBLE_MS or string.sub(act, 1, 5) == "copy-" then
		return nil
	end
	-- Acts on one agent carry its pane first: `head=7`, `dismiss=7`, `quick=7:2:…`.
	local pane = tonumber(string.match(value or "", "^(%d+)"))
	if (act == "card" or act == "head") and tap.closed then
		return tap.pane
	end
	if pane == tap.pane then
		if act == "hist-list" and not tap.closed and pane == open then return nil end
		return tap.pane
	end
	return nil
end

-- Sheets ----------------------------------------------------------------------------

-- A newly opened sheet. A confirmation starts on its confirm button, the one
-- with the ⏎ cap, so the key that opened it and ⏎ do it (user, 2026-11-06:
-- "x then enter should close the card (per the tooltip), but enter actually
-- cancels"); ⇥ ← → go to Cancel and esc cancels.
function Route.sheet(kind: C.SheetKind, pane: number?): C.Sheet
	return { kind = kind, pane = pane, sel = 1, cancel = false }
end

-- Freeze just the members on this card, not a hidden branch of the crew
-- or an agent that joins while the confirmation is open.
function Route.close_crew(ui: C.Ui, list: C.List?, root: number, review: ((string, number) -> (C.CloseReview?, string?))?): C.Sheet?
	local crew = Crew.find(list, root)
	if crew == nil or list == nil then return nil end
	local sheet = Route.sheet("close", root)
	local members = {}
	for _, pane in Crew.order(Crew.shown(ui, crew)) do
		local agent = Model.by_pane(list.agents, pane)
		if agent == nil then return nil end
		local identity = Route.identity(agent)
		local stops: string? = nil
		if identity.parked_file ~= nil and review ~= nil then
			identity.review, stops = review(identity.parked_file, pane)
		end
		table.insert(members, { identity = identity, title = agent.title, stops = stops })
	end
	Route.extra(sheet).members = members
	return sheet
end

-- Before sending the first close, reject an already stale confirmation.
-- Each window still checks its own member immediately before stopping it.
function Route.close_ready(sheet: C.Sheet, list: C.List?): boolean
	local members = Route.extra(sheet).members
	if members == nil then return true end
	local Actions = require("./actions")
	for _, member in members do
		local agent = Model.by_pane(if list then list.agents else nil, member.identity.pane)
		local id = member.identity
		if agent == nil or not Actions.identity_ok(agent, id) then return false end
		-- A queued prompt can start without changing the working spell.
		-- Catch a stale lead before closing any of its workers.
		if id.turn_started ~= nil and agent.turn_started ~= nil and id.turn_started ~= agent.turn_started then return false end
		if id.omp_session ~= nil and agent.omp_session ~= nil and id.omp_session ~= agent.omp_session then return false end
		if id.state == "parked" and (id.parked_file ~= agent.parked_file or id.parked_working ~= (agent.parked_state == "working")) then return false end
	end
	return true
end

-- Only a successful close releases the next member. A refusal, timeout
-- or lost acknowledgement must never release the lead.
function Route.close_next(sheet: C.Sheet, status: string): boolean
	local members = Route.extra(sheet).members
	if members == nil or status ~= "done" or #members <= 1 then return false end
	table.remove(members)
	return true
end

function Route.confirmation(kind: C.SheetKind): boolean
	return CONFIRM[kind] == true
end

-- ⇥ ← → on a confirmation: Cancel or the confirm button.
function Route.toggle(sheet: C.Sheet)
	if CONFIRM[sheet.kind] then
		sheet.cancel = not sheet.cancel
	end
end

-- The row cursor, kept inside the rows.
function Route.move(sheet: C.Sheet, step: number, rows: number)
	sheet.sel = math.clamp(sheet.sel + step, 1, math.max(1, rows))
end

-- What the confirm button of a sheet asks for. nil: a confirmation on Cancel
-- (nothing is asked), a sheet that has nothing to confirm, or a form that is
-- not ready. A crew close takes one member at a time, the lead last.
function Route.outcome(sheet: C.Sheet, list: C.List?): Outcome?
	local extra = Route.extra(sheet)
	if CONFIRM[sheet.kind] and sheet.cancel then
		return nil
	end
	if sheet.kind == "close" then
		local members = extra.members
		if members ~= nil then
			local identity = members[#members].identity
			return { act = "close", pane = identity.pane, identity = identity }
		end
		-- A background agent's close names its window (no identity: no window
		-- call reaches it, lib/actions.luau `act_background`).
		local row = extra.background
		if row ~= nil then
			-- `idle` false: the sheet said that the close stops its turn. A row
			-- seen idle closes only while the window still finds it idle.
			return { act = "close", pane = row.pane, payload = { window = row.window, file = row.file, idle = row.working ~= true, review = extra.review } }
		end
		if sheet.pane == nil or extra.identity == nil then
			return nil
		end
		return { act = "close", pane = sheet.pane, identity = extra.identity }
	elseif sheet.kind == "bring" then
		local row = extra.background
		if row == nil then
			return nil
		end
		-- A row seen idle came without a review (roster.luau `bg-here`): it
		-- comes only while the window still finds it idle (`idle`).
		return { act = "bring", pane = row.pane, payload = { window = row.window, file = row.file, idle = if row.working then nil else true, review = extra.review } }
	elseif sheet.kind == "restart" then
		-- The targets frozen when the sheet opened, not the list as it is now.
		-- When all were idle, the window reads each once more just before omp
		-- stops, as for one tap's restart (`idle`). `stops` is the work the
		-- sheet named: the window leaves an agent with other work alone.
		local targets: { { pane: number, identity: C.Identity, stops: string? } } = {}
		local idle, bare = true, false
		for _, target in extra.targets or {} do
			table.insert(targets, { pane = target.pane, identity = target.identity, stops = target.stops })
			idle = idle and target.identity.state == "idle"
			bare = bare or target.bare == true
		end
		if #targets == 0 then
			return nil
		end
		-- "feed": the window restarts an omp of any version.
		return { act = "restart", payload = { targets = targets, reason = if extra.restart_reason ~= nil or bare then "feed" else nil, idle = if idle then true else nil } }
	elseif sheet.kind == "new" then
		local form = extra.form
		-- A start in flight is not asked for twice.
		if form == nil or extra.step ~= 2 or extra.pending ~= nil then
			return nil
		end
		-- This is the selected folder, not search input. Worktree checks this exact path.
		local cwd = form.cwd
		local prompt = string.match(form.prompt.text, "^%s*(.-)%s*$") :: string
		if string.find(cwd, "%S") == nil or prompt == "" then
			return nil
		end
		local fresh = form.fresh
		return {
			act = "start",
			payload = {
				cwd = cwd,
				prompt = Images.expand(prompt, form.prompt.images),
				options = New.options(sheet),
				-- A new folder: the window makes it (and runs `git init` when asked) before omp opens there.
				-- A temp start's folder is the window's own new one; `temp` is its stamp.
				make = if fresh ~= nil then { git = fresh.git, temp = if fresh.kind == "temp" then NewFolder.temp_stamp_of(cwd) or "" else nil } else nil,
			},
		}
	end
	return nil
end

-- A draft restored in flight after a reload: whether its send is lost. A send
-- with neither an outbox record nor an ack never ran (the window handles only
-- the outbox of the block generation it has seen), so its draft comes back with
-- its text and a notice; one with an ack or a record still has its answer coming.
function Route.lost(state: string, has_record: boolean, has_ack: boolean): boolean
	return IN_FLIGHT[state] == true and not has_record and not has_ack
end

return Route
