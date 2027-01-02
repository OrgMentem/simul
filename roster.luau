--!strict
-- Simul's roster block, host half (it shares the host VM, so it reads the
-- transcript facts the host holds in memory). The window half lists the agents
-- and acts; this block draws and owns the UI state: view, lane, cursor, the open
-- card, drafts, the open sheet, pending receipts and the full-text request. The
-- Mac and the phone views of one block share that state; two blocks are
-- independent.
--
-- Data comes through `tern.kv`, one writer per key (lib/contracts.luau):
--   roster_v2:<pane>      the list (the roster's home window writes it)
--   roster_out_v2:<pane>  the outbox of actions (this block writes it)
--   roster_ack_v2:<pane>  the acks (the home window writes them)
--   settings              the shared settings (the window writes them)
--   roster_blocks         the open roster panes (this half writes it)
-- The past sessions of the project cards come from the host half's look in
-- memory (lib/past.luau; the block shares the host VM): the block tells it which
-- directories it shows and which sessions it is resuming.
--
-- A 250 ms timer reads those keys and renders only when something visible
-- changed: a new list revision, an ack, the settings, the past sessions, an
-- expired notice, or the next minute (ages and cache clocks). Keys and clicks
-- render themselves. Key routing is lib/route.luau (pure); the views are
-- lib/v_*.luau, built only through lib/ui.luau.

local C = require("./lib/contracts")
local Dock = require("./lib/v_dock")
local Images = require("./lib/images")
local AskKeys = require("./lib/ask_keys")
local Btw = require("./lib/btw")
local Lanes = require("./lib/v_lanes")
local Layers = require("./lib/layers")
local Model = require("./lib/model")
local New = require("./lib/new_agent")
local NewView = require("./lib/v_new")
local Past = require("./lib/past")
local Projects = require("./lib/v_projects")
local Reply = require("./lib/reply")
local Route = require("./lib/route")
local Search = require("./lib/search")
local Sheets = require("./lib/v_sheets")
local TextEdit = require("./lib/textedit")
local Top = require("./lib/v_top")
local Transcript = require("./lib/transcript")
local Subagents = require("./lib/subagents")
local Carousel = require("./lib/carousel")
local U = require("./lib/ui")
local SphereView = require("./lib/v_spheres_edit")
local ViewState = require("./lib/view_state")
-- The fixture (2,300 lines) compiles only for a fixture run; the stub answers
-- `enabled`, the only field read outside one.
local fixture: typeof(require("./prototype/fixture")) = if tern.getenv("SIMUL_FIXTURE") == "1"
	then require("./prototype/fixture")
	else { enabled = false } :: any
local simul = require("./lib/simul")
local require = require("./lib/once")(function(path: string): any return (require(path)) end)
-- The fixture's /work folders have canned commands (lib/run_layer.luau).
if fixture.enabled then require("./lib/run_layer").fixture = fixture.run_commands end
-- The hold menus' turn copies read the fixture's streams (lib/turn_copy.luau).
if fixture.enabled then require("./lib/turn_copy").from_stream(fixture.stream) end
require("./lib/quota").use(tern, if fixture.enabled then fixture.quota else nil)

-- How often the block looks for news, in milliseconds.
local LOOK_MS = 250
-- A reveal or a focus goes out after the render that follows the handler.
local FRAME_MS = 30
-- How long a notice stays in the dock, in seconds.
local NOTICE_S = 4
-- How long a settings change shows before the window's value must agree.
local PENDING_S = 10
-- The pane list is read this often (every Nth tick).
local PANES_EVERY = 8
local SETTINGS_KEY = "settings"
local SETTINGS_OPEN_KEY = "settings_open"
local SETTINGS_SEEN_KEY = "settings_open_seen"
local TITLE = "Simul"

local LANE_SET: { [string]: boolean } = { needs = true, working = true, idle = true }

-- Acks after which a record has nothing more to say (the window deletes its
-- ack once the record leaves the outbox).
local FINAL: { [string]: boolean } = {
	done = true, refused = true, failed = true, sent = true, not_sent = true, not_delivered = true, unconfirmed = true,
}

-- Acts that keep a focused editor: a click on anything else leaves it first.
local KEEPS_EDITOR: { [string]: boolean } = {
	send = true, quick = true, reply = true, edit = true, ["leave-editor"] = true, none = true,
	["send-mode"] = true, unchoose = true, clear = true, unattach = true, ["paste-mode"] = true, recall = true, unqueue = true, ["btw-dismiss"] = true, tool = true,
	["stream-toggle"] = true, ["stream-pick"] = true, ["resend-cancel"] = true,
	["guess-take"] = true, ["guess-next"] = true,
	mark = true, ["rwp-undo"] = true, ["rwp-undo-drop"] = true, ["after-dialog-drop"] = true,
}
-- The delivery modes by their ⌃ digit (lib/contracts.luau Mode).
local MODE_BY_N: { C.Mode } = { "steer", "follow_up", "interrupt" }
local MODE_SET: { [string]: boolean } = { steer = true, follow_up = true, interrupt = true }

-- Reveals scroll a node into its scroller: "nearest" (as little as needed) or
-- "start" (its top to the scroller's top, for a tapped card).
type Frame = { reveals: { { path: string, align: string } }, focus: string?, restore: (() -> ())?, scroll: { path: string, edge: string, pane: number }? }

type Handoff = { pane: number, at: number, hand_to: number?, picks: number, last: boolean, same: ((C.Agent?) -> boolean)?, step: boolean? }

type Roster = {
	cx: BlockCx,
	pane: number,
	seq: number, -- creation order: the first LIMIT.roster_blocks are served
	excess: boolean,
	rc_key: string?, -- the idle lane's closed sessions as last drawn (lib/recent_closed.luau)
	rc_landing: { [string]: any }, -- this roster's closes before the host's rows have them (RecentClosed.land), by file
	-- Cards by project ⇄ cards by layer replace most of the body. The render
	-- after the tap keeps the body it last drew (`body`) so the phone gets a
	-- small patch and lights the toggle at once; the next draws the new cards
	-- (`pivot_hold`, the `pivot` act).
	body: any?,
	pivot_hold: { body: any, n: number }?,
	-- A layer whose sheet opened or changed (lib/v_layer_sheet.luau): the
	-- next render scrolls its card into view in cards by layer.
	layer_reveal: string?,
	project_lines: { any }?, -- the projects view's lines, by file or pane (`project_order`)
	line_chosen: number?, -- the agent whose projects line you last selected
	run_hold: boolean?, -- the cursor waits on a Run row for its folder's first read (`repair_projects`)
	ask_shown: string?, -- where the dialog keys' cursor was last scrolled to
	command_role: string?, -- the last rendered dock's scope for Tern's palette
	-- When `init` ran (`os.time()`; `publish_blocks`, lib/registry.luau).
	opened_at: number,
	ui: C.Ui,
	list: C.List?,
	filtered: Search.Result?,
	projects_projection_rev: number?,
	raw_repo_projects: { C.LayerRepo }?, -- Discovery's choices before Focus
	repo_names: { list: C.List, chosen: { C.LayerRepo }, named: { C.LayerRepo } }?,
	repo_projects: { C.LayerRepo }?, -- Search.refresh limits these to the current focus
	repo_input: { text: string?, repos: { C.LayerRepo }?, choice: string, expiry: number? }?,
	repos_wanted: boolean?,
	-- All or Choose (lib/focus_view.luau); the block state keeps it (FocusView.dump).
	focus_override: { all: boolean?, spheres: { string }?, before: { string }? }?,
	-- The override a reload gave back, until the first list with a Focus resolves it.
	focus_restored: { identity: string, override: any, renames: { string }? }?,
	focus_renames: { string }?, -- renames of this roster no list has read yet
	-- The All or Choose a Focus change ended, and that Focus (lib/focus_view.luau); memory only.
	focus_ended: { override: any, mode: string? }?,
	focus_counts: any?, -- lib/focus_counts panel data, absent while off
	focus_view: C.RosterFocus?,
	list_key: string?, -- "<gen>:<rev>" of the list last read
	-- omp's own questions (lib/questions.luau): the one that each card of `list`
	-- draws, by pane, and what the reader's `changed` said at that read.
	asked: { [number]: any }?,
	asked_rev: number?,
	started: boolean, -- the first list was handled
	order: { [string]: { number } }, -- lane -> panes in display order
	settings: C.Settings,
	settings_sig: string,
	pending: { [string]: { value: any, expires: number, id: string?, source: any? } }, -- `source`: the stored quick actions once this save lands
	settings_source: any?, -- last successful shared read, before optimistic edits
	pending_appearance: { { id: string, value: C.Appearance, done: boolean?, expires: number } },
	page_hooks: any?, -- the project page's hooks, kept so a leave can save a typed name (lib/page_appearance.luau `flush`)
	stamps: { [string]: string }, -- ack id -> C.ack_stamp
	receipt_windows: { [string]: number }?, -- remote window -> last look for an already claimed receipt
	receipt_checks: { [string]: { at: number, missing: boolean } }?, -- long-held receipt -> last check of its window's beat
	saved_returns: { [string]: boolean }?, -- drafts already returned, until adopt_outbox reads their records
	outbox: { C.Action },
	out_dirty: boolean, -- the outbox in memory is not what the key holds: the timer writes it again
	closing: { [string]: { pane: number, after: ((string) -> ())?, asked: boolean?, at: number? } }, -- one pending close per action id (`asked`: a close sheet that names its draft confirmed it)
	sent_out: { [string]: Handoff }, -- action id -> the handoff at the tap, until the window answers
	folds: { [number]: Handoff }, -- pane -> the handoff that owns the visible fold, nil for a close
	dismissing: { [number]: Handoff }, -- pane -> a dismissal waiting for its slide, independent of a later close
	picks: number, -- a failed send reopens its card only if no card or crew tab was picked since it
	minute: number,
	frame: Frame,
	frame_timer: any,
	tap: Route.Tap?, -- guard controls while a card moves
	-- The open card's last failed message read: its idle spell, the reads that
	-- failed in it and when the last one did (os.time; `retry_due`).
	failed_full: { pane: number, since: number, tries: number, at: number }?,
	full_local: { key: string, has: boolean }?, -- the open card's spell and whether the host held its message at the last look (`full_moved`)
	-- The empty stored outbox (its gen, "" for none) that this roster's lost
	-- text requests wait under, since when, and the last look that saw it
	-- (os.time; sync_acks).
	lost_seen: { key: string, at: number, last: number }?,
	-- The panes listed with queued messages (Reply.lost_rows).
	rows_seen: { [number]: boolean },
	-- Notices for what your closes took with them, each shown in its turn.
	lost_said: { string },
	logo_blobs: { [string]: string | false }, -- logo path -> its image blob id; false: it could not be read
	auto_logos: any?, -- lib/auto_logos.luau State: the logos found in the projects' folders
	sphere_logos: any?, -- lib/sphere_logos.luau State at the last render
	sphere_logo_ids: { [string]: string }?, -- the spheres' logos that load, by sphere name
	focus_symbol_blobs: { [string]: string | false }, -- SF Symbol name -> its image blob id (lib/focus_symbols.luau); false: no image
	probes: { [string]: any }?, -- the host's probes by folder (kv `probes_v1`), read while a project's page is open or Health or Context is on
	probes_sig: string?, -- what Page.poll last saw of them
	probes_rev: number?,
	probes_look: number?, -- the second the Health and Context layers last read them (os.time)
	-- What changed a moment ago (tern.now() ms), for the animations that play
	-- once (ctx.arrived, ctx.bumped, ctx.leaving, ctx.images[...].fresh).
	arrived_at: { [number]: number },
	restart_returns: { [number]: any }?, -- launch receipts awaiting a new omp on the reviewed session
	arrival: any, -- lib/arrival.luau's state (Arrival.State): landings, banners, the tap guard
	read: any, -- lib/read.luau's state (Read.State): the needs-you card you read in Simul
	bumped_at: { [string]: number },
	leaving_at: { [number]: number },
	leaving_from: { [number]: string }, -- pane -> the lane its card leaves (a close; a dismissal leaves needs)
	acted_at: { [number]: any }, -- pane (and the crew card it sits on) -> your last act on it that can move it out of its lane (OwnMoves.Note; `repair`)
	attached_at: { [string]: number },
	-- Images a tap took from the inbox: their paths here and their names
	-- there. Removed from the field, one goes back (`unattach`).
	inbox_from: { [string]: string },
	copied_at: { [string]: number }, -- row origin -> a copy came from it (lib/fx.luau)
	started_at: { [number]: number }, -- pane -> the new-agent form started it and the list shows it
	starting: { [number]: number }, -- pane -> started, not listed yet
	carousel: Carousel.State, -- the carousel's last drawn distances and its roll
	btw: { pane: number, record: Btw.Record }?, -- the open card's side question (look_btw)
	settle: {}?, -- the last resize's token: its deferred place runs only while no input or resize came after it
	input_rev: number, -- input that can change an editor while a send waits
	subs: { pane: number, rows: { C.Subagent } }?, -- the open card's subagents (look_subs)
	sub_turn: number?, -- look_subs: this roster's turn among the due files it reads
	stream_second: number?,
	scroll_box: { pane: number, suffix: string }?, -- the scroller in the last rendered open card
	scroll_flash: { pane: number, until_ms: number }?, -- the card whose scrollbar a key just showed
	composer_scroll: any, -- lib/composer_scroll.luau's State for the active editor
	stream_clock: boolean?,
	image_blobs: { [string]: { blob: string, size: string? } | false }, -- an image's path, or a question's id and its picture's path (lib/images.luau `Images.load`) -> its blob id and size; false: it could not be read
	pastes: number, -- long texts pasted in this run, for their file names
	pasting: { [any]: number }, -- field buffer -> clipboard images still being saved for it (each a spinning tile)
	past_rev: number, -- the Past revision last rendered
	layers_rev: number, -- the Layers revision last rendered
	view_state: ViewState.State,
	layer_choices: string?, -- its layer choices as its last save had them (lib/layer_choices.luau)
	-- The cards' own answers to the forms they show, by pane (lib/form_answers.luau).
	forms: { [number]: any },
	-- The answers a reload gave back, until a list shows their forms again.
	forms_saved: { any },
	-- When each pane something waits on was first missing (lib/gone.luau).
	absent: { [number]: number },
	-- The last send from a card's field (tern.now() ms): a stop on that card
	-- right after it does nothing (Route.stop_ignored).
	sent_tap: Route.Tap?,
	-- Stops on their way, by pane: the record, when (tern.now() ms) and the
	-- turn it stops (its working state's `since` and session), for
	-- ctx.stopping until the window answers, TIME.stop_wait_s passes or the
	-- pane is in another turn.
	stop_sent: { [number]: { id: string, at: number, since: number, session: number? } },
}

local rosters: { [number]: Roster } = {}
-- A look that finds a phone come or go changes the Return key on a pane with
-- a phone's size (lib/return_key.luau `key_touch`): those rosters draw its
-- new hints at once, so ⏎ does what the card shows.
require("./lib/return_key").clients.changed = function()
	for _, roster in rosters do
		if roster.ui.return_touch and roster.cx ~= nil then
			pcall(function() roster.cx:render() end)
		end
	end
end
-- A client that came since the open card's text was drawn, an iPhone that comes back,
-- gets its older turns (lib/v_history.luau `greet`). It can draw the text some time
-- after the look that finds it.
require("./lib/return_key").clients.seen = function(conns: { number })
	for _, roster in rosters do
		local function greet()
			if rosters[roster.pane] ~= roster or roster.excess or roster.cx == nil then return false end
			return require("./lib/v_history").greet(roster.ui, conns, function(ops: { any }) roster.cx:frame(ops) end, true)
		end
		local ok, sent = pcall(greet)
		if ok and sent then
			for _, wait in { 1000, 3000 } do tern.timer(wait, function() pcall(greet) end) end
		end
	end
end
local next_seq = 0
-- The `roster_blocks` value this VM last wrote, as `publish_blocks` signs it.
-- It starts as the empty set's signature, so a VM that never held a roster
-- never writes the key. The app process loads this file too and holds no
-- roster; it wrote "none" after each plugin reload, over the daemon's list
-- (2026-11-14, tern.log 15:49:25, 15:50:38 and 15:56:27; at 15:50:38 both
-- processes wrote the key again three times each). The daemon writes only
-- when its own set changes, so the empty list stayed, and the window's
-- Hyper+M (`show`) found no roster and opened a second one (15:52:39, 16:04:12).
local blocks_published = "|"
local ticks = 0
local warned: { [string]: boolean } = {}

local function warn_once(key: string, ...: any)
	if not warned[key] then
		warned[key] = true
		tern.log.warn("simul roster:", ...)
	end
end

-- Small helpers ----------------------------------------------------------------------

-- These callbacks take a List rather than its agents array.
local function find_agent(list: C.List?, pane: number?): C.Agent?
	return Model.by_pane(if list ~= nil then list.agents else nil, pane)
end

local function contains(panes: { number }, pane: number): boolean
	return table.find(panes, pane) ~= nil
end

local function blank(text: string): boolean
	return string.find(text, "%S") == nil
end

local function notice(roster: Roster, text: string)
	roster.ui.notice = { text = U.sentence(text), expires = os.time() + NOTICE_S }
end

local STARTED_HIDDEN = "The new agent started. The shown spheres hide its card"

-- Saves the block state now (drafts included), instead of at the end of the hook.
local function save_now(roster: Roster): boolean
	local ok = pcall(function()
		roster.cx:save()
	end)
	return ok
end

-- Puts `text` on the clipboard (a copy entry, or text cut in an editor, ⌘X);
-- false when that failed, which the notice says.
local function copy_text(roster: Roster, text: any): boolean
	if type(text) ~= "string" or text == "" then return false end
	local ok = pcall(function()
		roster.cx:copy(text)
	end)
	if not ok then
		roster.ui.notice = { text = "Could not copy to the clipboard", expires = os.time() + 4 }
	end
	return ok
end

local function new_gen(): string
	return string.format("%x%x%08x", os.time(), math.floor(tern.now()) % 65536, math.random(0, 0x7fffffff))
end

-- A cursor entry; nil clears it.
local function set_cursor(ui: C.Ui, key: string, pane: number?)
	if pane == nil then
		ui.cursor[key] = nil
	else
		ui.cursor[key] = pane
	end
end

-- State ------------------------------------------------------------------------------------

local function restore(saved: any, ui: C.Ui)
	if type(saved) ~= "table" then
		return
	end
	if saved.view == "agents" or saved.view == "projects" then
		ui.view = saved.view
	end
	if type(saved.lane) == "string" and LANE_SET[saved.lane] then
		ui.lane = saved.lane
	end
	if type(saved.cursor) == "table" then
		for _, lane in C.LANES do
			local pane = saved.cursor[lane]
			if type(pane) == "number" then
				ui.cursor[lane] = pane
			end
		end
		if type(saved.cursor.projects) == "number" then
			ui.cursor.projects = saved.cursor.projects
		end
	end
	if type(saved.counter) == "number" and saved.counter >= 1 then
		ui.counter = math.floor(saved.counter)
	end
	C.load_desk(ui, saved.desk)
	if type(saved.drafts) == "table" then
		for _, raw in saved.drafts do
			local draft = Reply.restore(raw)
			if draft ~= nil then
				ui.drafts[tostring(draft.pane)] = draft
			end
		end
	end
	Route.Field.restore(ui, saved.fields)
	-- The folded project cards, by project name.
	if type(saved.folded) == "table" then
		local set: { [string]: boolean } = {}
		local n = 0
		for _, name in saved.folded do
			if type(name) == "string" and #name <= 4 * C.LIMIT.project and n < C.LIMIT.folded then
				set[name] = true
				n += 1
			end
		end
		ui.folded = set
	end
	if type(saved.btw_dismissed) == "table" then
		local set: { [string]: boolean } = {}
		for _, id in saved.btw_dismissed do
			if type(id) == "string" then
				set[id] = true
			end
		end
		ui.btw_dismissed = set
	end
	if type(saved.layers) == "table" then
		local on: { [string]: boolean } = {}
		for _, name in saved.layers do
			if Layers.is_name(name) then
				on[name] = true
			end
		end
		ui.layers = on
	end
	-- Agents is on until its chip turns it off.
	if type(saved.layers_off) == "table" then
		local off: { [string]: boolean } = {}
		for _, name in saved.layers_off do
			if type(name) == "string" and Layers.OWN[name] then off[name] = true end
		end
		ui.layers_off = off
	end
	-- Each layer's facts, card and options, and the layers' order
	-- (lib/layer_views.luau); views saved before Agents took in History
	-- fold it in (LayerViews.fold_history).
	local LayerViews = require("./lib/layer_views")
	ui.layer_views = LayerViews.read(saved.layer_views)
	ui.layer_order = LayerViews.read_order(saved.layer_order)
	-- The project sort and each card by layer's line order.
	require("./lib/project_sort").read(ui, saved.sort)
	require("./lib/line_order").read(ui, saved.line_orders)
	-- Only the shared choices name the pivot here; a block's own state has it
	-- in `view_state`.
	if saved.pivot == "layer" then ui.pivot = "layer" end
	if saved.layer_schema ~= LayerViews.SCHEMA then
		LayerViews.fold_history(ui, type(saved.layers_off) == "table" and table.find(saved.layers_off, "history") ~= nil)
	end
end

local function lane_orders(list: C.List?): { [string]: { number } }
	local out: { [string]: { number } } = {}
	for _, lane in C.LANES do
		local panes: { number } = {}
		if list ~= nil then
			for _, agent in Model.lane(list, lane) do
				table.insert(panes, agent.pane)
			end
		end
		out[lane] = panes
	end
	return out
end

-- Settings ---------------------------------------------------------------------------------

-- Read fresh, mutable settings for this roster. Only fixtures seed logo paths.
local function read_settings(raw: any): C.Settings
	if fixture.enabled then
		raw = if type(raw) == "table" then table.clone(raw) else {}
		if raw.logos == nil then raw.logos = fixture.logos() end
	end
	local base = simul.settings(raw)
	local settings: C.Settings = {
		sound = base.sound,
		all_windows = base.all_windows,
		other_lanes = base.other_lanes,
		auto_dismiss = base.auto_dismiss,
		ask_marks = base.ask_marks,
		update_check = base.update_check,
		update_auto = base.update_auto,
		keep_awake = base.keep_awake,
		remote_messages = base.remote_messages,
		bar_hide = base.bar_hide,
		phone_return = base.phone_return,
		follow_focus = base.follow_focus,
		arrival_banner = base.arrival_banner,
		tern_banners = base.tern_banners,
		return_key = base.return_key,
		classify_model = base.classify_model,
		palette = base.palette,
		snooze_alert = base.snooze_alert,
		snooze_return = base.snooze_return,
		key_hints = base.key_hints,
		start_budget = base.start_budget,
		discovery = base.discovery,
		project_root = base.project_root,
		actions = C.read_actions(raw),
		pins = C.read_pins(if type(raw) == "table" then raw.pins else nil),
		primary = C.read_primary(if type(raw) == "table" then raw.primary else nil),
	}
	C.read_appearance_maps(settings, raw)
	return settings
end

local function actions_sig(actions: { C.QuickAction }): string
	local parts: { string } = {}
	for _, a in actions do
		table.insert(parts, a.label .. "\1" .. a.prompt .. "\1" .. table.concat(a.when, ",") .. "\1" .. (a.mode or ""))
	end
	return table.concat(parts, "\0")
end

-- A stable signature for a project settings map.
local function map_sig(map: { [string]: any }?): string
	if not map or next(map) == nil then return "" end
	local parts: { string } = {}
	for name, value in map do
		table.insert(parts, name .. "\1" .. tostring(value))
	end
	table.sort(parts)
	return table.concat(parts, "\0")
end

local function settings_sig(s: C.Settings): string
	return table.concat({
		tostring(s.sound), tostring(s.all_windows), tostring(s.other_lanes), tostring(s.auto_dismiss), tostring(s.ask_marks), tostring(s.update_check),
		tostring(s.update_auto), tostring(s.keep_awake), tostring(s.remote_messages),
		tostring(s.bar_hide), tostring(s.phone_return), tostring(s.follow_focus), tostring(s.arrival_banner), tostring(s.tern_banners),
		tostring(s.return_key),
		tostring(s.classify_model),
		tostring(s.project_root),
		tostring(s.palette), tostring(s.snooze_alert), tostring(s.snooze_return), tostring(s.key_hints),
		tostring(s.start_budget), tostring(s.discovery),
		actions_sig(s.actions), map_sig(s.logos), map_sig(s.colors), map_sig(s.pins), map_sig(s.primary),
		map_sig(s.display_names), map_sig(s.mark_kinds), map_sig(s.mark_icons),
	}, "\2") -- project names and labels can contain "|", but not control characters
end


local refilter: (Roster) -> ()
local want_layers: (Roster, boolean?) -> ()
local remove_record: (Roster, string) -> ()

-- Reads the shared settings; a change the user just made shows at once and
-- stays until the window's value agrees or the pending change expires.
-- `rollback`: a receipt is being absorbed. Nothing expires then: another
-- save's final receipt can still wait in the same read (`sync_acks`), and
-- the look expires what is left after it.
local function sync_settings(roster: Roster, now: number, rollback: boolean?, outbox_lost: boolean?): boolean
	local queue = roster.pending_appearance
	local expired = false
	for i = #queue, 1, -1 do
		local pending = queue[i]
		if not rollback and now >= pending.expires then
			table.remove(queue, i)
			expired = true
			if not pending.done then
				remove_record(roster, pending.id)
				require("./lib/page_appearance").refused(roster.ui.page, pending.value, roster.page_hooks)
				notice(roster, "The project appearance did not save in time.")
			end
		end
	end
	local ok, raw = pcall(tern.kv.get, SETTINGS_KEY)
	if ok then
		roster.settings_source = raw
	elseif not expired and not rollback and #roster.outbox == 0 then
		return false
	end
	local effective = read_settings(roster.settings_source)
	-- A whole-file overwrite can lose the record even while the window
	-- sends heartbeats. Settle against storage once the outbox is gone
	-- beyond repair, or the window itself would refuse the expired record.
	local quick_expired = false
	for i = #roster.outbox, 1, -1 do
		local record = roster.outbox[i]
		if record.act ~= "settings" or not record.payload or record.payload.name ~= "actions" then continue end
		local pending = roster.pending.actions
		local latest = pending ~= nil and pending.id == record.id
		local deadline = if latest then pending.expires else record.at + C.TIME.action_expiry_s + 1
		if not outbox_lost and (rollback or now < deadline) then continue end
		if latest then roster.pending.actions = nil end
		local why = "Quick action save unconfirmed. Check the list before saving again"
		local recovered = require("./lib/form_drafts").finish(roster.ui, record.id, effective.actions, nil, why)
		if recovered or not C.same_actions(effective.actions, record.payload.value) then notice(roster, why) end
		if not outbox_lost then remove_record(roster, record.id) end
		expired, quick_expired = true, true
	end
	if not ok and not expired and not rollback then return false end
	local values: any = effective
	for name, pending in roster.pending do
		if now >= pending.expires then
			roster.pending[name] = nil
		elseif name == "actions" then
			if C.same_actions(effective.actions, pending.value) then
				roster.pending[name] = nil
				-- The list itself confirms the edit even when its receipt
				-- lags behind. The next editor need not wait for that receipt.
				local Drafts = require("./lib/form_drafts")
				local typed = Drafts.pending(roster.ui)
				if ok and typed and typed.id == pending.id then
					Drafts.finish(roster.ui, typed.id, effective.actions, true, "")
					save_now(roster)
				end
			else
				effective.actions = pending.value
			end
		elseif name == "pins" or name == "primary" then
			if map_sig(values[name]) == map_sig(pending.value) then
				roster.pending[name] = nil
			else
				values[name] = pending.value
			end
		elseif values[name] == pending.value then
			roster.pending[name] = nil
		else
			values[name] = pending.value
		end
	end
	-- Compare against the shared read, not another patch's optimistic values.
	if ok then
		for i = #queue, 1, -1 do
			local pending = queue[i]
			if pending.done and C.has_appearance(effective, pending.value) then table.remove(queue, i) end
		end
	end
	for _, pending in queue do C.apply_appearance(effective, pending.value) end
	if quick_expired then
		ViewState.quick(roster.ui, effective.actions, #Sheets.SETTINGS)
		save_now(roster)
	end
	local sig = settings_sig(effective)
	if sig == roster.settings_sig then
		return expired
	end
	-- The hidden counts read `all_windows` (lib/focus_counts.luau).
	local derive = (roster.list ~= nil and roster.settings.all_windows ~= effective.all_windows)
		or (Search.active(roster.ui) and map_sig(roster.settings.display_names) ~= map_sig(effective.display_names))
	local primary_changed = roster.list ~= nil and map_sig(roster.settings.primary) ~= map_sig(effective.primary)
	roster.settings, roster.settings_sig = effective, sig
	if derive then
		refilter(roster)
	end
	if primary_changed then want_layers(roster, true) end
	return true
end

-- Frame ops: reveal and focus ---------------------------------------------------------------

-- A node must exist before its reveal. Carousel and project selections go
-- with their view; the timer keeps the other reveals in order.
-- Reveals use DOT paths of keyed nodes; a slash path does
-- nothing and still succeeds. `align` (default "nearest") applies to every
-- path of this call. A path queued again moves to the end of the queue and
-- keeps a "start" it had: a later "nearest" for the same card would undo the
-- place a tap gave it. In the agents view the open card's own reveal is always
-- "start" (the carousel, Carousel.align).
local function queue_frame(roster: Roster, reveals: { string }?, focus: string?, align: string?, restore: (() -> ())?, automatic: boolean?)
	if reveals ~= nil then
		for _, path in reveals do
			local place = roster.carousel.placement
			if automatic and place ~= nil and place.pending and place.reveal.path == path then continue end
			local keep = Carousel.align(roster.ui, Search.current(roster, os.time()), path, align or "nearest")
			for i = #roster.frame.reveals, 1, -1 do
				local queued = roster.frame.reveals[i]
				if queued.path == path then
					if queued.align == "start" then
						keep = "start"
					end
					table.remove(roster.frame.reveals, i)
				end
			end
			local reveal = { path = path, align = keep }
			if automatic then Carousel.request(roster.carousel, roster.ui, roster.frame.reveals, reveal, false) end
			table.insert(roster.frame.reveals, reveal)
		end
	end
	if focus ~= nil then
		roster.frame.focus = focus
		-- A field that takes the keys takes them from the menu `m` opened.
		require("./lib/key_menu").close(roster.ui)
	end
	if restore ~= nil then roster.frame.restore = restore end
	if automatic and #roster.frame.reveals == 0 then return end
	if roster.frame_timer ~= nil then
		return
	end
	-- Tern applies one reveal per frame: a second in the same frame replaces
	-- the first (a lane tab after its card left the card unrevealed until
	-- 0.16). So the reveals go out one per timer tick, in the order queued,
	-- the focus with the last. The phone can coalesce successive frames, so
	-- no later reveal-only frame may replace the frame that restores the
	-- field's focus after a tap control or scroll backdrop takes it.
	local function flush()
		roster.frame_timer = nil
		local ops: { any } = {}
		local reveal = table.remove(roster.frame.reveals, 1)
		if reveal ~= nil then
			table.insert(ops, { "reveal", reveal.path, reveal.align })
		end
		-- A text box to open at its end or top (lib/v_prompt.luau,
		-- lib/scroll_memory.luau): a `scroll` op moves only that scroller, so
		-- it rides with the first frame.
		local scroll = roster.frame.scroll
		if scroll ~= nil then
			table.insert(ops, { "scroll", scroll.path, scroll.edge })
			roster.frame.scroll = nil
		end
		local focus = ViewState.frame_focus(roster.frame)
		if focus ~= nil and roster.ui.editing ~= nil then
			-- The card's field that omp's drawer drew since the focus was queued
			-- (lib/v_drawer.luau `focus_now`).
			focus = require("./lib/v_drawer").focus_now(roster.ui, Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, roster.ui.editing), focus)
		end
		if focus ~= nil then
			-- No field at all after a tap on the card's text (lib/text_leave.luau).
			table.insert(ops, { "focus", if focus == require("./lib/text_leave").NO_FOCUS then tern.json.null else focus })
		end
		if #ops > 0 then
			pcall(function()
				roster.cx:frame(ops)
			end)
		end
		if #roster.frame.reveals > 0 then
			roster.frame_timer = tern.timer(FRAME_MS, flush)
		end
	end
	roster.frame_timer = tern.timer(FRAME_MS, flush)
end

-- Closes the new-agent form (cancel, ×, or a started agent):
-- the keys go back to the roster at once, while the form slides
-- down for C.TIME.leave_ms (`ui.leaving`, NewView.form `is-leaving`) and
-- then gives way to the launcher, or to the page or layer it opened from
-- (`back_to`, put back by the next render: lib/new_agent.luau `restore`).
-- A start puts back no page: the new agent's card drops in under it.
local function leave_new(roster: Roster, started: boolean?)
	local ui = roster.ui
	local sheet = ui.sheet
	local origin = if sheet ~= nil then Route.extra(sheet).origin else nil
	if started and origin ~= nil then origin.page = nil end
	queue_frame(roster, nil, "main.app")
	ui.sheet = nil
	ui.opening = nil
	ui.leaving = sheet
	tern.timer(C.TIME.leave_ms, function()
		if ui.leaving == sheet then
			ui.leaving = nil
			-- A sheet opened during the exit (`,` for Settings) dropped the
			-- origin (`open_sheet`), or still holds the screen.
			if sheet ~= nil and Route.extra(sheet).origin ~= nil and ui.sheet == nil then (ui :: any).back_to = sheet end
			pcall(function()
				roster.cx:render()
			end)
		end
	end)
end

local function ctx_of(roster: Roster): C.ViewCtx
	local now = os.time()
	local Slow = require("./lib/slow_render")
	require("./lib/v_cold").sync(roster)
	Slow.mark("ctx cold")
	local list = Search.current(roster, now)
	Slow.mark("ctx search")
	Route.Crew.sync(roster.ui, list)
	if (roster :: any).focus_order then
		(roster :: any).focus_order = nil
		roster.order = require("./lib/close_undo").order(roster, lane_orders(if roster.filtered ~= nil then roster.filtered.list else list))
		want_layers(roster)
		Slow.mark("ctx order")
	end
	local filtered = roster.filtered
	Search.Focus.dialogs(list, roster.list)
	if filtered ~= nil then Search.Focus.dialogs(filtered.list, roster.list) end
	Model.colors = roster.settings.colors or {}
	local focus = (roster :: any).focus_folders
	local sheet = roster.ui.sheet
	-- The new-agent form, and the session explorer it opened, list a folder's
	-- whole history: a Find query does not narrow them.
	local filtered_history = filtered ~= nil and not (sheet ~= nil and (sheet.kind == "new" or (sheet.kind == "sessions" and Route.extra(sheet).back ~= nil)))
	local full_layers = sheet ~= nil and sheet.kind == "settings" and Sheets.page(sheet) == Sheets.PROJECTS
	-- Outside a search, each folder's whole history (lib/archive.luau
	-- `histories`): its card counts every older session, its explorer
	-- lists them all. A search's lists are its matches.
	local past = if filtered_history and filtered ~= nil then filtered.past else require("./lib/archive").histories((roster :: any).focus_past or Past.view(now), now)
	Slow.mark("ctx past")
	return {
		list = list,
		history = (roster :: any).history,
		raw_list = roster.list,
		focus_view = roster.focus_view,
		focus_ended = roster.focus_ended,
		focus_others = (roster :: any).focus_others,
		focus_counts = roster.focus_counts,
		focus_folders = if focus ~= nil then focus.folders else nil,
		focus_spheres_file = if focus ~= nil then focus.reg else nil,
		project_spheres = (roster :: any).project_spheres,
		-- As the last render drew them, for an act on the page's mark menu.
		sphere_logos = roster.sphere_logo_ids,
		sphere_marks = if roster.sphere_logos ~= nil then roster.sphere_logos.projects else nil,
		probes = roster.probes,
		visible = if filtered ~= nil then filtered.list else nil,
		matched_projects = if filtered ~= nil then filtered.projects else nil,
		projects_projection_rev = roster.projects_projection_rev or 0,
		projects_probes_rev = roster.probes_rev or 0,
		projects_filtered_history = filtered_history,
		projects_full_layers = full_layers,
		closed = if filtered ~= nil then filtered.closed else nil,
		ui = roster.ui,
		settings = roster.settings,
		now = now,
		now_ms = tern.now() :: number,
		detail = nil,
		past = past,
		summaries = Past.summaries(),
		layers = if full_layers then Layers.view() else (roster :: any).focus_layers or Layers.view(),
		repo_projects = roster.repo_projects,
		raw_repo_projects = roster.raw_repo_projects,
		inventory_wake = function()
			if SphereView.mode.get(roster.ui) then pcall(function() roster.cx:render() end) end
		end,
		roots_env = tern.getenv("SIMUL_ROOTS"),
		-- The classifier's last failure (kv `classifier_v1`, the host writes it),
		-- for the settings sheet's classifier row; read only while it is open.
		classifier = if sheet ~= nil and sheet.kind == "settings" then C.read_classifier(select(2, pcall(tern.kv.get, C.CLASSIFIER_KEY))) else nil,
		classify_stats = if sheet ~= nil and sheet.kind == "settings" then C.read_classify_stats(select(2, pcall(tern.kv.get, C.CLASSIFY_STATS_KEY))) else nil,
		tern_prefs = if sheet ~= nil and sheet.kind == "settings" then require("./lib/tern_prefs").read(select(2, pcall(tern.kv.get, "tern_prefs_v1"))) else nil,
		-- The update check and Update (lib/update.luau): the settings row and
		-- the view switch's notice.
		update = require("./lib/update").view(tern, roster.settings.update_check ~= false, sheet ~= nil and sheet.kind == "settings"),
		-- Closes waiting for their undo time (lib/close_undo.luau): out of
		-- the lanes; the newest is the row's Undo.
		held = require("./lib/close_undo").view(roster),
		undo = require("./lib/close_undo").newest(roster),
		leaving_at = roster.leaving_at,
		-- The idle lane's closed sessions (lib/recent_closed.luau, kept by the
		-- host), whether one came after the last open fold, and whether their
		-- fold line is open.
		recent_closed = (function()
			local RecentClosed = require("./lib/recent_closed")
			local ok_rows, raw = pcall(tern.kv.get, C.RECENT_CLOSED_KEY)
			local marks = RecentClosed.read_marks(tern)
			local rows = RecentClosed.rows(if ok_rows then raw else nil, marks, now)
			-- This roster's own closes first, from the moment of the close
			-- (landings); one is new while the fold is shut.
			local runs: { [string]: number } = {}
			for _, agent in (if roster.list ~= nil then roster.list.agents else {}) do
				if agent.session_file ~= nil then
					runs[agent.session_file] = agent.pane
				end
			end
			rows = RecentClosed.merge(roster.rc_landing, rows, now, runs)
			-- The line follows the view, as the lanes do (Search.refresh put
			-- the rows' folders in the map). A row whose folder is not there yet
			-- waits for the next look.
			local view = Search.Focus.view(roster)
			if view ~= nil then
				local folders = if roster.focus_folders ~= nil then roster.focus_folders.folders else {}
				local shown = {}
				for _, row in rows do
					local spheres = folders[row.cwd]
					if row.cwd == "" or (spheres ~= nil and C.in_view(spheres, view)) then
						table.insert(shown, row)
					end
				end
				rows = shown
			end
			local new = false
			for _, row in rows do
				new = new or (row.id > 0 and not RecentClosed.seen(marks, row.id))
			end
			-- As the line is drawn (lib/v_recent_closed.luau `V.has`).
			if #rows == 0 or (filtered ~= nil and (filtered.projects ~= nil or (filtered.closed ~= nil and filtered.closed.on))) then
				roster.ui.closed_cursor = nil
			end
			local open = roster.ui.closed_fold == true
			return { rows = rows, new = new or (not open and rows[1] ~= nil and rows[1].landing ~= nil),
				open = open, all = roster.ui.closed_all == true }
		end)(),
		-- The card's answers to forms (omp's drawer in the open card), and the
		-- roster's own `ui`, which a crew member's view copies.
		forms = roster.forms,
		ui_root = roster.ui,
		modal = require("./lib/modal")(roster),
	}
end

local LogoImage = require("./lib/logo_image")

-- Sets the context's logos: those chosen for the projects, then those found in
-- their folders, then what their spheres give.
local function logo_ids(roster: Roster, cx: BlockCx, ctx: C.ViewCtx)
	-- Each saved logo has one cached id. An inactive file needs no disk read.
	local Mark = require("./lib/project_mark")
	local out: { [string]: string } = {}
	local function id_of(name: string, path: string): string?
		local id = roster.logo_blobs[path]
		if id == nil then
			if not LogoImage.ready(cx, path, tern.getenv("HOME")) then return nil end
			id = LogoImage.load(cx, path, tern.getenv("HOME")) or false
			if id == false then
				warn_once("logo:" .. path, "no logo image for", name, "at", path)
			end
			roster.logo_blobs[path] = id
		end
		return if type(id) == "string" then id else nil
	end
	for name, path in roster.settings.logos or {} do
		if Mark.kind(roster.settings, name) == "file" then out[name] = id_of(name, path) end
	end
	local found, closed = require("./lib/auto_logos").fill(roster, cx, ctx, out)
	-- The logo of a project's sphere shows where its own does not.
	local function takes_sphere(name: string): boolean
		return out[name] == nil and (Mark.kind(roster.settings, name) == "sphere" or Mark.kind(roster.settings, name) == "auto")
	end
	local SphereLogos = require("./lib/sphere_logos")
	local old = roster.sphere_logos
	local state = SphereLogos.read(old, ctx, if roster.repo_names then roster.repo_names.named else nil, require("./lib/spheres_editor").home())
	roster.sphere_logos = state
	if state == nil then
		roster.sphere_logo_ids = nil
	else
		-- A changed spheres file reads a logo that did not load again.
		if old == nil or old.reg ~= state.reg then
			for _, path in state.paths do
				if roster.logo_blobs[path] == false then roster.logo_blobs[path] = nil end
			end
		end
		local ids: { [string]: string } = {}
		for sphere, path in state.paths do ids[sphere] = id_of(sphere, path) end
		roster.sphere_logo_ids = ids
		for name, mark in state.projects do
			if takes_sphere(name) then out[name] = ids[mark.sphere] end
		end
		for _, entry in if ctx.recent_closed then ctx.recent_closed.rows else {} do
			local name, mark = SphereLogos.closed(state, entry.cwd)
			if mark ~= nil and takes_sphere(name) then out[name] = ids[mark.sphere] end
		end
	end
	local page = roster.ui.page
	local edit = if page then page.edit else nil
	if edit and edit.kind == "file" then
		local path = string.match(edit.path.text, "^%s*(.-)%s*$") or ""
		if path ~= edit.checkedPath and LogoImage.ready(cx, path, tern.getenv("HOME")) then
			edit.checkedPath, edit.blob = path, LogoImage.load(cx, path, tern.getenv("HOME"))
		end
	end
	-- The second result: whether the file can only be read later.
	ctx.logo_image = function(path: string): (string?, boolean?)
		if not LogoImage.ready(cx, path, tern.getenv("HOME")) then return nil, true end
		return LogoImage.load(cx, path, tern.getenv("HOME"))
	end
	ctx.logos, ctx.found_logos, ctx.closed_logos = out, found, closed
	ctx.sphere_logos, ctx.sphere_marks = roster.sphere_logo_ids, if state then state.projects else nil
end

-- Blob ids for the images the reply drafts and new-agent prompt mention.
local function image_ids(roster: Roster, cx: BlockCx): { [string]: { blob: string, size: string?, fresh: boolean? } }?
	local ui = roster.ui
	local bufs: { any } = {}
	local away: { [any]: boolean } = {}
	local agents = if roster.list ~= nil then roster.list.agents else nil
	for _, draft in Route.Field.all(ui) do
		local agent = Model.by_pane(agents, draft.pane)
		away[draft.buf] = agent ~= nil and agent.remote ~= nil
		table.insert(bufs, draft.buf)
	end
	local sheet = ui.sheet
	if sheet ~= nil and sheet.kind == "new" then
		local form = Route.extra(sheet).form
		if form ~= nil then
			table.insert(bufs, form.prompt)
		end
	end
	for _, buf in require("./lib/new_kept").buffers(ui) do table.insert(bufs, buf) end
	local out: { [string]: { blob: string, size: string?, fresh: boolean? } }? = nil
	-- The inbox image the field's chip shows (lib/inbox_offer.luau).
	local lists: { { string } } = { require("./lib/inbox_offer").paths() }
	for _, buf in bufs do
		table.insert(lists, Images.paths(buf, away[buf]))
	end
	for _, paths in lists do
		for _, path in paths do
			local shown = Images.load(roster.image_blobs, cx, path)
			if shown ~= nil then
				local found = out or {}
				found[path] = shown
				out = found
			end
		end
	end
	return out
end

-- The paths that bring the selection into sight: its card (or its row in the
-- projects view, or the past session's line under the cursor) and, for the
-- phone, its lane's tab. The card comes last (see queue_frame).
local function reveal_paths(roster: Roster): { string }
	local ui = roster.ui
	local paths: { string } = {}
	if ui.view == "projects" then
		local pane, file = ui.cursor.projects, ui.cursor_file
		if (pane ~= nil or file ~= nil) and roster.list ~= nil then
			for _, entry in Projects.order(ctx_of(roster)) do
				if (file ~= nil and entry.file == file) or (file == nil and entry.pane == pane) then
					table.insert(paths, entry.path)
				end
			end
		end
		return paths
	end
	local pane = ui.cursor[ui.lane]
	local shown = Search.current(roster, os.time())
	local agent = Model.by_pane(if shown ~= nil then shown.agents else nil, pane)
	if pane ~= nil and agent ~= nil then
		table.insert(paths, C.path_card(agent.lane, pane))
	end
	return paths
end

-- Brings the open card of the agents view to its place in its lane: "start",
-- so it sits between the header of the card before it and the header of the
-- card after it (the carousel, carousel.css), and alone, so no other reveal
-- replaces it.
local function place_open(roster: Roster)
	local ui = roster.ui
	if ui.view == "projects" or ui.open == nil then return end
	local shown = Search.current(roster, os.time())
	local agent = Model.by_pane(if shown ~= nil then shown.agents else nil, ui.open)
	if agent ~= nil then
		queue_frame(roster, { C.path_card(agent.lane, agent.pane) }, nil, "start", nil, true)
	end
end

local function blur_search(roster: Roster)
	roster.frame.focus = nil
	pcall(function()
		roster.cx:frame({ { "focus", "main.app" } })
	end)
	queue_frame(roster, { Search.REVEAL }, nil)
end

local function leave_editor(roster: Roster, keep_search: boolean?)
	if roster.ui.search_open and not keep_search then
		Search.close(roster.ui, false)
		blur_search(roster)
	end
	local pane = roster.ui.editing
	if pane ~= nil then
		roster.ui.editing = nil
		-- It closed while you typed, and the screen does not show why (a card
		-- that stays open shows its question).
		if require("./lib/text_leave").cut_off(roster, tern.now()) == pane then
			local gone = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) == nil
			if gone or not C.card_on_screen(roster.ui, pane) then
				notice(roster, "The field closed: " .. (if gone then "the agent is gone" else "its card closed"))
			end
		end
		-- Tern keeps its own focus on the editor node, so the next click would
		-- send no focus event; moving its focus to the root frees it.
		queue_frame(roster, nil, "main.app")
	end
end

-- The node path of an agent's card in the view on screen: its lane's card in
-- the agents view, its line in the projects view. Model.editor_suffix names
-- its reply or dialog field; editor and send are children of that wrapper.
-- `ctx`: the context of the view being drawn, so none is built again.
local function card_path(roster: Roster, agent: C.Agent, ctx: C.ViewCtx?): string
	local list = if ctx ~= nil then ctx.list else Search.current(roster, os.time())
	agent = Model.by_pane(if list ~= nil then list.agents else nil, agent.pane) or agent
	if roster.ui.view == "projects" then
		for _, entry in Projects.order(ctx or ctx_of(roster)) do
			if entry.pane == agent.pane then
				return entry.path
			end
		end
	end
	if roster.ui.view == "agents" and agent.crew ~= nil then
		local crew = Route.Crew.find(list, agent.crew)
		if crew ~= nil then return C.path_card(crew.lane, crew.root) end
	end
	return C.path_card(agent.lane, agent.pane)
end


-- Keeps a reply in view: the field, then its send button (drawn while the
-- draft has text; a missing node is no reveal), each "nearest", in that order.
-- The phone's keyboard leaves the lane short, and the field grows as text
-- comes in, so the button and the field's last line stay in reach. `place`
-- (the field just took the keys, or the window changed size) brings the
-- agents view's card to the lane's top first: on the phone the card then
-- takes the lane but the next card's header while you type (user,
-- 2026-11-04: "when I tap the response field the card should be taller",
-- cards.css `is-replying`), and on the Mac a tapped card sits there already.
local function reveal_reply(roster: Roster, agent: C.Agent, place: boolean?)
	local card = if place and roster.ui.view ~= "projects" then card_path(roster, agent) else nil
	if card ~= nil then queue_frame(roster, { card }, nil, "start") end
	-- A field omp's drawer in the card draws has the drawer's path.
	local drawer, suffix = require("./lib/v_drawer").field_base(roster.ui, agent), Model.editor_suffix(roster.ui, agent)
	-- A dialog's field may be scrolled out of its box, so it keeps its reveal.
	if drawer == nil and suffix == ".reply"
		and require("./lib/text_leave").field_shows(roster.ui, agent.pane, roster.ui.drafts[tostring(agent.pane)], not place) then
		return
	end
	local path = drawer or ((card or card_path(roster, agent)) .. suffix)
	-- A working agent's send shows its modes in the send button's place.
	local last = if roster.ui.choosing == agent.pane then ".modes" else ".send"
	queue_frame(roster, { path .. ".editor", path .. last }, nil, "nearest")
end

-- An editor takes keys only while it is rendered: the agent still takes a
-- reply or an answer of your own to its dialog (Model.takes_text) and its card
-- is open in the view on screen. Otherwise the editor is left at once (and
-- Tern's focus moves to the root), so no key goes into a draft nobody can see.
local function check_editing(roster: Roster)
	local ui = roster.ui
	local pane = ui.editing
	if pane == nil then
		return
	end
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	if agent == nil or not Model.takes_text(ui, agent) or C.open_pane(ui) ~= pane then
		leave_editor(roster)
	end
end

-- Selecting a card opens it (the keyboard cursor and a click are the same). In
-- the projects view the card opens in place of the agent's line in its
-- project card, and the view stays; there `align` "start" (a tap) scrolls the
-- line before the card to the top, and keys keep "nearest". In the agents
-- view the card always goes to the carousel's place, under the header of the
-- card before it ("start", carousel.css). A step to another card of the open
-- card's stack rolls it (lib/carousel.luau).
-- `own`: the act is aimed at this agent, not at its card, so a lead opens on
-- its own tab. "field": its field opens, which holds the tab by itself, so
-- only a tab picked or followed elsewhere is in the way.
local function select_pane(roster: Roster, pane: number, align: string?, own: ("field" | "ask")?)
	local ui = roster.ui
	-- A card whose close waits for its undo time, selected on purpose, is
	-- taken back first (lib/close_undo.luau claim); its crew can come back with it.
	require("./lib/close_undo").claim(roster, pane)
	local list = Search.current(roster, os.time())
	local agent = if ui.view == "agents" and list ~= nil then Model.by_pane(list.agents, pane) else nil
	-- A tap on a header that just left is not a pick. A close already sent
	-- cannot be taken back, even while the agent is still on the list.
	local held = (ui :: any).close_held
	if (ui.view == "agents" and agent == nil) or (held ~= nil and held[pane]) then return end
	ui.closed_cursor = nil
	roster.picks += 1
	Carousel.cancel(roster.carousel, roster.frame.reveals)
	if agent ~= nil and agent.crew ~= nil and agent.crew ~= pane then
		-- The open field ends with a frame, which frees Tern's focus.
		leave_editor(roster, true)
		Route.Crew.choose(ui, list, agent.crew, pane)
		queue_frame(roster, reveal_paths(roster), nil, "start")
		return
	end
	local roll = if Carousel.step(roster.carousel, ui.open, pane, tern.now()) then roster.carousel.roll else nil
	if agent ~= nil then
		ui.lane, ui.cursor[agent.lane] = agent.lane, pane
		ui.open, ui.open_in_projects = pane, nil
		-- Tern can coalesce reveals. A row left over from closing Find
		-- must not replace the new card's reveal.
		if not ui.search_open then
			for i, reveal in roster.frame.reveals do
				if reveal.path == Search.REVEAL then table.remove(roster.frame.reveals, i); break end
			end
		end
		Carousel.request(roster.carousel, ui, roster.frame.reveals, { path = C.path_card(agent.lane, pane), align = "start" }, true)
	end
	local placement = roster.carousel.placement
	if roll ~= nil or placement ~= nil then
		local input = roster.input_rev
		local correct = placement ~= nil and Carousel.correct(roster.order[ui.lane], pane, roll)
		tern.timer((if roll ~= nil then roll.ms else Carousel.MS) + 20, function()
			-- A first open could miss by 113 px, a long lane by several cards.
			-- A later pick, even of this same pane, owns its own correction.
			local repeat_place = correct and placement ~= nil and roster.carousel.placement == placement and not placement.pending
				and roster.input_rev == input and ui.view == "agents" and ui.open == pane and ui.lane == placement.lane
				and roster.carousel.seen["a" .. pane] == 0 and ui.editing == nil and ui.sheet == nil and not ui.search_open
				and roster.frame.focus == nil and roster.frame.restore == nil and #roster.frame.reveals == 0
			if roll ~= nil and roster.carousel.roll == roll then
				-- The cleanup draw drops the roll classes even after a new pick.
				if repeat_place and placement ~= nil then placement.pending = true end
				pcall(function() roster.cx:render() end)
			elseif repeat_place and placement ~= nil then
				-- No cleanup draw: this card is already on screen.
				pcall(function() roster.cx:frame({ { "reveal", placement.reveal.path, "start" } }) end)
			end
		end)
	end
	if ui.view == "projects" then
		ui.cursor.projects, roster.line_chosen = pane, pane
		ui.cursor_file = nil
		ui.open, ui.open_in_projects = pane, true
		local reveals: { string } = {}
		if roster.list ~= nil then
			-- A tap ("start") brings the line before the card to the top, under
			-- its project's sticky header, so the card above stays one tap away
			-- (user, 2026-11-05: "we need to show the prior agents header too,
			-- else the user cant easily move up within a project").
			local before: Projects.Entry? = nil
			for _, entry in Projects.order(ctx_of(roster)) do
				if entry.pane == pane then
					local lead = if align == "start" and before ~= nil and before.box == entry.box then before else entry
					table.insert(reveals, lead.path)
					break
				end
				before = entry
			end
		end
		queue_frame(roster, reveals, nil, align)
		if ui.editing ~= nil and ui.editing ~= pane then
			leave_editor(roster)
		end
		return
	end
	local crew = if own ~= nil and ui.view == "agents" then Route.Crew.find(list, pane) else nil
	-- A crew that its last worker's close has ended can come back: on the lead,
	-- when you opened its field meanwhile.
	local ended = (roster :: any).crews_ended
	if crew ~= nil or (own == "field" and ui.view == "agents" and ended ~= nil and ended[pane] ~= nil) then
		local picks, follow = ui.crew_pick or {}, ui.crew_follow
		local shows = if own == "ask" and crew ~= nil then Route.Crew.picked(ui, crew)
			elseif follow ~= nil and follow.root == pane then follow.pane
			else picks[pane] or pane
		if shows ~= pane then
			picks[pane] = pane
			ui.crew_pick, ui.crew_follow = picks, nil
		end
	end
	Route.Crew.sync(ui, list)
	if ui.editing ~= nil and ui.editing ~= pane then
		leave_editor(roster)
	end
end

-- Puts the projects cursor on a past session's line: a card open in place
-- closes (the cursor has left it), and the line comes into sight.
local function select_file(roster: Roster, file: string)
	local ui = roster.ui
	ui.cursor_file = file
	ui.cursor.projects = nil
	if ui.open_in_projects == true then
		ui.open, ui.open_in_projects = nil, nil
	end
	leave_editor(roster)
	queue_frame(roster, reveal_paths(roster), nil, nil)
end

-- The pane under the cursor, in either view.
local function selected(roster: Roster): C.Agent?
	return Route.selected(ctx_of(roster))
end

-- The pane an act names: its value, else the selection.
local function target_pane(roster: Roster, value: string?): number?
	local pane = if value ~= nil then tonumber(value) else nil
	if pane ~= nil then
		local held = (roster.ui :: any).close_held
		if (held ~= nil and held[pane]) or (roster.ui.view == "agents" and roster.leaving_at[pane] ~= nil) then return nil end
		return pane
	end
	local agent = selected(roster)
	return if agent ~= nil then agent.pane else nil
end

-- The list changed ---------------------------------------------------------------------------

-- The card (or projects line) nearest to `gone` among `current`, by the order
-- `prev` had.
local function nearest<K>(prev: { K }, gone: K, current: { K }): K?
	if #current == 0 then
		return nil
	end
	local at = table.find(prev, gone)
	if at == nil then
		return current[1]
	end
	for step = 1, #prev do
		local after = prev[at + step]
		if after ~= nil and table.find(current, after) ~= nil then
			return after
		end
		local before = prev[at - step]
		if before ~= nil and table.find(current, before) ~= nil then
			return before
		end
	end
	return current[1]
end

-- The first list: the queue head is selected and open; a restored cursor that
-- still points at an agent stays.
local function first_select(roster: Roster)
	local ui = roster.ui
	local pane = ui.cursor[ui.lane]
	if pane == nil or not contains(roster.order[ui.lane], pane) then
		for _, lane in C.LANES do
			if #roster.order[lane] > 0 then
				ui.lane = lane
				ui.cursor[lane] = roster.order[lane][1]
				break
			end
		end
	end
	local chosen = ui.cursor[ui.lane]
	if chosen ~= nil and contains(roster.order[ui.lane], chosen) then
		ui.open = chosen
	end
end

-- In the agents view the open card is its lane's selected card too. Two
-- paths kept `open` while its lane's cursor moved on: `set_view` takes the
-- projects cursor, which is the first line when the open card's project is
-- folded, and `repair` leaves a card opened in the projects view open. Its
-- lane then drew two accented cards, one open, one only selected (the user's
-- phone, 2026-11-04: "somehow two cards became active").
local function keep_open_selected(roster: Roster, shown: C.List?)
	local ui = roster.ui
	if ui.view == "projects" then
		return
	end
	local agent = Model.by_pane(if shown ~= nil then shown.agents else nil, ui.open)
	if agent ~= nil and contains(roster.order[agent.lane], agent.pane) then
		ui.cursor[agent.lane] = agent.pane
	end
end

-- A later list: a selected agent that left (or moved to another lane) hands
-- the cursor to its lane's nearest card, and the open card follows it,
-- unless the open card goes along to its agent's new lane (below). `seen`:
-- the agent the open card showed (Crew.seen, read from the list before).
-- When the card that holds it now opened: a function for the caller to run
-- after it placed that card, so the open field's reveal goes out last
-- (`on_focus`).
local function repair(roster: Roster, prev: { [string]: { number } }, seen: number?): (() -> ())?
	local ui = roster.ui
	local OwnMoves = require("./lib/own_moves")
	local shown = Search.current(roster, os.time())
	local lane_was, open_was = ui.lane, ui.open
	for _, lane in C.LANES do
		local order = roster.order[lane]
		local pane = ui.cursor[lane]
		if pane ~= nil and not contains(order, pane) then
			if Search.Focus.hidden(roster, pane) then continue end
			-- Not a card that folded out at its send: it is not seen.
			local target = nearest(prev[lane] or {}, pane, Route.standing(roster, lane))
			set_cursor(ui, lane, target)
			-- Once: a crew card that took the open card here can be the
			-- cursor a later lane loses.
			if ui.open == pane and open_was == pane and ui.open_in_projects ~= true then
				ui.open = target
				-- The open card stays with its agent when the agent moves to
				-- another lane by itself (a message from another agent starts
				-- its turn, the turn you watch ends), and while you type in its
				-- open field: the card goes to the new lane (user, 2026-12-11:
				-- "when reading i was yanked to the top card"). A move that
				-- your own act caused (lib/own_moves.luau: a reply or answer
				-- that did not fold the card, a send to an idle card, an
				-- interrupt, a prompt in the pane you jumped to) hands the open
				-- card on to the nearest card of its old lane, or closes it in
				-- an empty lane (user, 2026-12-13: "a user prompt to a needs
				-- you card should never follow the card to working"). A
				-- dismissal that took it out of Needs you hands on too; a card
				-- you read in Idle was dismissed before. The card you type on
				-- follows also for a crew's member, whatever its lead's state.
				local typing = ui.editing ~= nil and (ui.editing == pane or ui.editing == seen)
				local yours = OwnMoves.yours(roster.acted_at, pane, lane, tern.now() :: number)
				local moved = Model.by_pane(if shown ~= nil then shown.agents else nil, pane)
				if moved ~= nil and contains(roster.order[moved.lane], pane) and lane == ui.lane
					and (typing or not (yours or (moved.dismissed and lane == "needs"))) then
					ui.lane, ui.open = moved.lane, pane
					set_cursor(ui, moved.lane, pane)
				end
			end
		elseif pane == nil and lane == ui.lane and #order > 0 then
			ui.cursor[lane] = order[1]
		end
	end
	-- The agent the open card showed is on another card now: it joined a
	-- crew or left one, or the crew ended. The card that holds it opens, on
	-- its tab, with the field you type in (as the card goes along to a new
	-- lane, above).
	local followed: (() -> ())? = nil
	if ui.view == "agents" and seen ~= nil and open_was ~= nil and ui.open_in_projects ~= true and table.find(prev[lane_was] or {}, open_was) ~= nil then
		local moved = Model.by_pane(if shown ~= nil then shown.agents else nil, seen)
		-- A crew's card stands in the crew's lane, which its root carries.
		local card = if moved ~= nil then Model.by_pane((shown :: C.List).agents, moved.crew or moved.pane) else nil
		local function yours(pane: number): boolean
			return OwnMoves.yours(roster.acted_at, pane, lane_was, tern.now() :: number)
		end
		-- A dismissal that took it out of Needs you hands on; one you read in
		-- Idle was dismissed before.
		if moved ~= nil and card ~= nil and card.pane ~= open_was and not (moved.dismissed and lane_was == "needs") and contains(roster.order[card.lane], card.pane)
			and (ui.editing == moved.pane or not (yours(moved.pane) or yours(open_was))) then
			ui.lane, ui.open = card.lane, card.pane
			set_cursor(ui, card.lane, card.pane)
			ui.crew_follow = if moved.crew ~= nil then { root = card.pane, pane = moved.pane } else nil
			Route.Crew.sync(ui, shown)
			followed = function()
				if ui.editing == moved.pane then
					-- The field is a new node on the new card: the keys go back to it.
					-- A field omp's drawer draws keeps its place inside the card;
					-- the drawer knows it by the old card until the next frame.
					local drawn = require("./lib/v_drawer").field_base(ui, moved)
					local inside = if drawn ~= nil then string.sub(drawn, #C.path_card(lane_was, open_was) + 1) else Model.editor_suffix(ui, moved)
					local editor = card_path(roster, moved) .. inside .. ".editor"
					queue_frame(roster, { editor }, editor)
				end
			end
		end
	end
	-- A card your act moved out of its lane, also one folded at its send:
	-- the new lane's cursor lands on it, so the lane toggle opens it. A
	-- dismissed card does not take the cursor.
	for pane, lane in OwnMoves.landed(roster.acted_at, roster.order, tern.now() :: number) do
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
		if lane ~= ui.lane and not (agent ~= nil and agent.dismissed) then
			set_cursor(ui, lane, pane)
		end
	end
	if ui.open ~= nil and Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, ui.open) == nil then
		ui.open, ui.open_in_projects = nil, nil
	end
	if ui.editing ~= nil and Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, ui.editing) == nil then
		leave_editor(roster)
	end
	keep_open_selected(roster, shown)
	return followed
end

-- The projects view's lines now. Each caller moves or keeps the cursor on
-- them, so they stay the ones that `repair_projects` finds a neighbour in.
local function project_order(roster: Roster): { any }
	local order = Projects.order(ctx_of(roster))
	local lines: { any } = {}
	for _, entry in order do
		table.insert(lines, entry.file or entry.pane)
	end
	roster.project_lines = lines
	return order
end

local function repair_projects(roster: Roster)
	local ui = roster.ui
	roster.run_hold = nil
	-- Cards by layer keep an agent's cursor for the way back; a cursor on a
	-- layer's line that is gone (its layer turned off) moves to the nearest.
	if ui.view ~= "projects" or (Projects.pivot(ctx_of(roster)) == "layer" and string.sub(ui.cursor_file or "", 1, 6) ~= "layer:") then
		return
	end
	if ViewState.wait_past(roster.view_state, ui, Past.all(), Past.covered) then return end
	-- After a reload a Run row comes with the first read of its folder; the
	-- tick repairs again until then.
	local run_cwd = string.match(ui.cursor_file or "", "^layer:run:(.+)$")
	if run_cwd ~= nil and require("./lib/run_layer").unread(run_cwd) then
		roster.run_hold = true
		return
	end
	if Search.Focus.keep_project(roster) then return end
	local prev = roster.project_lines or {}
	local order = project_order(roster)
	local lines = roster.project_lines :: { any }
	local held: any = ui.cursor_file or ui.cursor.projects
	if held ~= nil and table.find(lines, held) ~= nil then
		return
	end
	-- The line left: its nearest one takes the cursor, as in a lane (`repair`),
	-- so a second `x` never closes an agent at the other end of the view.
	local near = if held ~= nil then nearest(prev, held, lines) else nil
	local to = order[if near ~= nil then table.find(lines, near) or 1 else 1]
	ui.cursor_file = if to ~= nil then to.file else nil
	set_cursor(ui, "projects", if to ~= nil then to.pane else nil)
end

local function derive_search(roster: Roster, prepare_folders: boolean?)
	Search.refresh(roster, Past.view(os.time()), Layers.view(), os.time(), prepare_folders ~= false)
	roster.order = require("./lib/close_undo").order(roster, lane_orders(if roster.filtered ~= nil then roster.filtered.list else Search.current(roster, os.time())))
end

function refilter(roster: Roster, prepare_folders: boolean?)
	local prev, open = roster.order, roster.ui.open
	-- The list on the screen: a change of the view already hides a crew's lead
	-- from Search.current.
	local seen = Route.Crew.seen(roster.ui, roster.focus_scope or roster.list)
	derive_search(roster, prepare_folders)
	local followed = repair(roster, prev, seen)
	if followed ~= nil then
		open = roster.ui.open
	end
	-- A filtered-out card closes rather than opening a different agent.
	if open ~= nil and not Search.Focus.hidden(roster, open) and roster.filtered ~= nil and Model.by_pane(roster.filtered.list.agents, open) == nil then
		roster.ui.open, roster.ui.open_in_projects = nil, nil
	end
	repair_projects(roster)
	check_editing(roster)
	place_open(roster)
	if followed ~= nil then followed() end
end

local function focus_search(roster: Roster)
	leave_editor(roster, true)
	roster.ui.search_open = true
	-- The closed sessions' index looks again if its last look is a minute old.
	require("./lib/archive").want()
	Search.buffer(roster.ui)
	queue_frame(roster, { Search.REVEAL }, Search.ROW)
end

local function close_search(roster: Roster, clear: boolean)
	Search.close(roster.ui, clear)
	blur_search(roster)
	if clear then refilter(roster) end
	place_open(roster)
end


-- The spheres file shares the settings editor's cache. Read the choices again
-- when the file or discovery changes, or when a chosen repo can age out.
local function sync_repo_projects(roster: Roster, now: number): (boolean, any)
	local SpheresEditor = require("./lib/spheres_editor")
	local RP = require("./lib/repo_projects")
	local view = SpheresEditor.view({ settings = roster.settings, roots_env = tern.getenv("SIMUL_ROOTS") } :: any)
	local old = roster.repo_input
	local choice = roster.settings.discovery or "off"
	local wanted = choice ~= "off"
	local repos = if wanted then Layers.view().repos else nil
	-- A child inherits Discovery when the links resolve, without a file edit.
	local text = if repos ~= nil and view.reg.present then view.effective_text or view.text else nil
	local changed = false
	if old == nil or old.text ~= text or old.repos ~= repos or old.choice ~= choice or (old.expiry ~= nil and now >= old.expiry) then
		local chosen, expiry
		if repos ~= nil then
			local home = SpheresEditor.home()
			chosen, expiry = RP.chosen(repos, RP.read(view.reg.tree, home, tern.runtime.os == "macos"), now, choice, view.reg, home)
			if #chosen == 0 then chosen = nil end
		end
		roster.repo_input = { text = text, repos = repos, choice = choice, expiry = expiry }
		changed = chosen ~= nil or roster.raw_repo_projects ~= nil
		roster.raw_repo_projects = chosen
	end
	if wanted ~= roster.repos_wanted then
		roster.repos_wanted = wanted
		changed = true
	end
	return changed, view
end

-- The host polls only the layers and project folders an open roster needs.
-- The agents in each folder by lane go with them, for the providers that
-- ask for them (Layers.context).
function want_layers(roster: Roster, history_only: boolean?)
	local list = roster.list
	local now = os.time()
	local raw = if list then Model.projects(list, now, if roster.repo_names then roster.repo_names.named else nil) else {}
	local focus = (roster :: any).focus_folders
	local sphere_ctx: Projects.SphereCtx = { list = list, focus_folders = if focus then focus.folders else nil,
		focus_spheres_file = if focus then focus.reg else nil, project_spheres = (roster :: any).project_spheres }
	local scope: C.List? = (roster :: any).focus_scope
	local shown = if scope ~= nil and scope ~= list then Model.projects(scope, now, roster.repo_projects) else raw
	local dirs: { string } = {}
	if list ~= nil then
		-- The cards read their representative folders. New agent reads each
		-- primary instead, including the projects outside the current Focus.
		-- Only the unfiltered representatives go to layer providers.
		local Page = require("./lib/v_page")
		local history: { string } = {}
		local polled: { [string]: boolean } = {}
		local function add(cwd: string?)
			if cwd ~= nil and cwd ~= "" and not polled[cwd] then
				polled[cwd] = true
				table.insert(history, cwd)
			end
		end
		local function collect(projects: { Model.Project }, source: C.List)
			local ctx = { list = source, settings = roster.settings } :: any
			for _, project in projects do
				local cwd = project.cwd
				if projects == raw and cwd ~= nil and cwd ~= "" then table.insert(dirs, cwd) end
				add(cwd)
				add(Page.primary(ctx, project))
			end
		end
		collect(raw, list)
		if shown ~= raw and scope ~= nil then collect(shown, scope) end
		-- Sphere folders rank after every roster's projects (Past.assign).
		local extra: { string } = {}
		local key = require("./lib/spheres").place_key
		for _, root in require("./lib/new_agent").sphere_folders(sphere_ctx) do
			if not polled[root.cwd] and not polled[key(root.cwd)] then table.insert(extra, root.cwd) end
		end
		Past.want(roster.pane, history, extra)
	end
	if history_only then return end
	local on: { [string]: boolean } = {}
	for name, v in roster.ui.layers or {} do
		on[name] = v == true
	end
	on.repos = roster.repos_wanted == true
	-- The options each layer's sheet chose (providers get them in their
	-- request, Layers.options).
	local opts: { [string]: { [string]: string } } = {}
	for id, mine in roster.ui.layer_views or {} do
		if mine.opts ~= nil then opts[id] = mine.opts end
	end
	if list == nil then
		Layers.want(roster.pane, on, dirs, nil, opts)
		return
	end
	local repo_dirs: { [string]: boolean }?
	local lanes: { [string]: C.LayerLanes } = {}
	local spheres: { [string]: string } = {}
	for _, project in raw do
		local cwd = project.cwd
		if cwd ~= nil and cwd ~= "" then
			spheres[cwd] = spheres[cwd] or Projects.sphere_for(sphere_ctx, project)
			if project.repo then
				repo_dirs = repo_dirs or {}
				repo_dirs[cwd] = true
			end
			local n = lanes[cwd] or { needs = 0, working = 0, idle = 0 }
			n.needs += project.needs
			n.working += project.working
			n.idle += project.idle
			lanes[cwd] = n
		end
	end
	-- Keep polling all folders, but describe the cards the sphere focus shows.
	local shown_dirs: { [string]: boolean }? = if shown == raw then nil else {}
	local carded: { [string]: boolean } = {}
	for _, project in shown do
		local cwd = project.cwd
		if cwd ~= nil and cwd ~= "" then
			if shown_dirs ~= nil then shown_dirs[cwd] = true end
			if not project.repo then carded[cwd] = true end
		end
	end
	Layers.want(roster.pane, on, dirs, lanes, opts, repo_dirs, spheres, carded, shown_dirs)
end

-- A timed-out resume returns the draft before its outbox record goes.
local flush_outbox: (roster: Roster) -> ()

-- A session being resumed gives way to its agent's own line once the list
-- holds its pane, and that agent's card opens: the resumed agent becomes the
-- active card in the view on screen (user, 2026-11-12: "resuming a session
-- in Simul should make it the active card"). The claim then keeps the session
-- off the card's last line until the host's look sees it run. A session with
-- no agent after TIME.resume_wait_s gives its line back and shows again. A
-- search filter that hides the resumed agent is cleared.
-- Returns whether anything changed.
local function advance_resumes(roster: Roster, now: number): boolean
	local resumes = roster.ui.resumes
	if resumes == nil then
		return false
	end
	local changed = false
	for file, resume in table.clone(resumes) do
		local pane = resume.pane
		if pane ~= nil and Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) ~= nil then
			resumes[file] = nil
			Past.claim(file, now + C.TIME.past_claim_s)
			-- A filter that hides the agent goes first, as `row-open` does, or
			-- the card would open out of sight. A field you type in, find's
			-- too, keeps what you see.
			if not Search.Focus.hidden(roster, pane) and roster.ui.editing == nil and not roster.ui.search_open then
				if roster.filtered ~= nil and Model.by_pane(roster.filtered.list.agents, pane) == nil then close_search(roster, true) end
				select_pane(roster, pane, "start")
			end
			changed = true
		elseif now - resume.at > C.TIME.resume_wait_s then
			-- The new-agent form that waits for it takes your typing again.
			-- The window refuses a resume this old; its ack may still say
			-- that it ran in time (`absorb`).
			local sheet = roster.ui.sheet
			local extra = if sheet ~= nil and sheet.kind == "new" then Route.extra(sheet) else nil
			if extra ~= nil and extra.pending == resume.id then
				extra.late = { id = resume.id, text = (extra.form :: any).prompt.text }
				extra.pending, extra.error, extra.error_at = nil, "The session did not resume", os.time()
				extra.resume_error = true
				-- Persist both sides of the handoff: after a reload a late refusal
				-- must not restore a message you have since cleared (`absorb`).
				for _, record: any in roster.outbox do
					if record.id == resume.id then
						record.returned = true
						save_now(roster)
						flush_outbox(roster)
						break
					end
				end
			end
			resumes[file] = nil
			Past.release(file)
			notice(roster, "The session did not resume")
			changed = true
		end
	end
	return changed
end

-- Declared here for `adopt`, which sends a waiting back (defined with the answers).
local answer_back: (roster: Roster, value: string?) -> ()

-- The dialogs' answers as the list moves on. An answer whose ack said `done`
-- waits until the list shows its agent's dialog at another question or step
-- (or none), or TIME.answer_wait_s passed; one still on its way goes when its
-- agent no longer shows a dialog, or after TIME.receipt_timeout_s. A pane the
-- list lacks keeps its answer and its checks until lib/gone.luau says so. A
-- multi-select question's checks go once the list shows another question (they
-- stay while omp's own field is open on it, for an answer of your own or a
-- note). Returns whether anything went.
local function advance_answers(roster: Roster, now: number): boolean
	if roster.list == nil then return false end
	local ui = roster.ui
	local changed = false
	local function away(agent: C.Agent?, key: string): boolean
		return agent == nil and not require("./lib/gone").is(roster.absent, roster.list :: C.List, tonumber(key) :: number, now, tern)
	end
	local answers = ui.answers
	if answers ~= nil then
		for key, answer in table.clone(answers) do
			local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(key))
			if away(agent, key) then continue end
			local dialog: C.Dialog?, live: C.Live? = nil, nil
			if agent ~= nil then
				dialog, live = Model.live(agent)
			end
			-- The options a back stands in with (`back_to`) are not omp's move.
			local moved = dialog == nil or live == nil or ((dialog :: any).back ~= true and (dialog.question ~= answer.question or live.step ~= answer.step or live.key ~= answer.key
				or (answer.ask ~= nil and answer.ask ~= C.ask_id(dialog))
				or (live.key ~= nil and agent ~= nil and agent.since ~= answer.since)))
			local gone = if answer.done
				then moved or now - answer.at > C.TIME.answer_wait_s
				else dialog == nil or now - answer.at > C.TIME.receipt_timeout_s
			if gone then
				answers[key] = nil
				changed = true
			end
		end
	end
	local checks = ui.checks
	if checks ~= nil then
		for key, held in table.clone(checks) do
			local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(key))
			if away(agent, key) then continue end
			local dialog: C.Dialog?, live: C.Live? = nil, nil
			if agent ~= nil then
				dialog, live = Model.live(agent)
			end
			local asking = live ~= nil and (live.step == "question" or live.step == "custom" or live.step == "note")
			-- At the question itself its options count too: the same words can ask again.
			if dialog == nil or live == nil or not asking or dialog.question ~= held.question
				or (live.step == "question" and held.ask ~= nil and held.ask ~= AskKeys.id(dialog, live)) then
				checks[key] = nil
				changed = true
			end
		end
	end
	return changed
end

-- From one list to the next: the cards that came into the needs-you lane and
-- the lanes whose count went up. The first list after a load has nothing to
-- compare, so a reload animates nothing, and a card that was there before
-- the load comes back in the minute after it (a renewal of Tern's session
-- daemon reloads the roster). Such a card, and a card that comes back to a
-- lane (lists left it out for a moment, or a restart moved it to a new
-- pane), gets no landing (lib/arrival.luau `echo`), and a lane whose count went up
-- only by such cards does not pop. `list`: the whole list taken in, which
-- tells Arrival.remember what lists left out.
local function note_arrivals(roster: Roster, before: C.List?, after: C.List, list: C.List)
	local Arrival = require("./lib/arrival")
	local at = tern.now() :: number
	if before ~= nil then
		local was: { [number]: C.Lane } = {}
		local hid: { [number]: boolean } = {}
		for _, agent in before.agents do
			was[agent.pane] = agent.lane
			hid[agent.pane] = agent.hidden_in_crew == true
		end
		local came: { [string]: boolean } = {}
		local back: { [string]: boolean } = {}
		local memo = {}
		for _, agent in after.agents do
			if was[agent.pane] == agent.lane then
				-- A crew that comes apart counts its member in its lane again.
				if hid[agent.pane] and not agent.hidden_in_crew then came[agent.lane] = true end
			else
				-- A crew member under its crew's card counts in no lane
				-- (Top.counts), so it neither pops nor holds a count.
				local counted = not agent.hidden_in_crew
				if Arrival.echo(roster, after, agent, at, memo) then
					if counted then back[agent.lane] = true end
				else
					if counted then came[agent.lane] = true end
					if agent.lane == "needs" then
						roster.arrived_at[agent.pane] = at
						Arrival.note(roster, agent.pane, at)
					end
				end
			end
		end
		local all = roster.settings.all_windows
		local old_more: any, new_more: any = if all then before.background_more else nil, if all then after.background_more else nil
		local old = Top.counts(before, if all then before.background else nil, old_more)
		local new = Top.counts(after, if all then after.background else nil, new_more)
		-- A closed window's row that came into a lane pops it whatever else
		-- came back there.
		local old_bg = if all then Top.counts(nil, before.background, old_more) else nil
		local new_bg = if all then Top.counts(nil, after.background, new_more) else nil
		for lane, n in new do
			local bg = old_bg ~= nil and new_bg ~= nil and new_bg[lane] > old_bg[lane]
			if n > (old[lane] or 0) and (came[lane] or bg or not back[lane]) then
				roster.bumped_at[lane] = at
			end
		end
	end
	Arrival.remember(roster, list, after, at)
end

-- The recent changes the view animates, each for a moment; older ones go.
local ARRIVED_MS, BUMPED_MS, LEAVING_MS, ATTACHED_MS = 2500, 1500, 4000, 3000
local function recent(roster: Roster, ctx: C.ViewCtx)
	local now = tern.now() :: number
	local function keep<K>(stamps: { [K]: number }, ms: number): { [K]: boolean }?
		local out: { [K]: boolean }? = nil
		for k, at in stamps do
			if now - at > ms then
				stamps[k] = nil
			else
				local found = out or {}
				found[k] = true
				out = found
			end
		end
		return out
	end
	ctx.arrived = keep(roster.arrived_at, ARRIVED_MS)
	-- A stop breathes until the window answers it, for TIME.stop_wait_s, or
	-- until its pane is in another turn (or none).
	local stopping: { [number]: boolean }? = nil
	for pane, stop in roster.stop_sent do
		if now - stop.at > C.TIME.stop_wait_s * 1000
			or not Route.stop_holds(stop, Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)) then
			roster.stop_sent[pane] = nil
		else
			local found = stopping or {}
			found[pane] = true
			stopping = found
		end
	end
	ctx.stopping = stopping
	require("./lib/fx").view(roster, ctx)
	ctx.bumped = keep(roster.bumped_at, BUMPED_MS)
	-- A card folded at its send stays folded while the record waits for the
	-- window's ack (a form's Submit takes up to Actions.FORM_S), or while a
	-- step runs before the message.
	require("./lib/send_fold").keep(roster, now)
	-- A dismissal ends on a new need even if the pane never left Needs you.
	-- A change of Focus can hide the card without changing its need.
	for pane in roster.leaving_at do
		if require("./lib/close_undo").closing(roster, pane, now) then roster.leaving_at[pane] = now end
		local out = roster.folds[pane]
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
		if agent == nil or agent.lane ~= (roster.leaving_from[pane] or "needs") or (out ~= nil and out.same ~= nil and not out.same(agent)) then
			roster.leaving_at[pane] = nil
		end
	end
	ctx.leaving = keep(roster.leaving_at, LEAVING_MS)
	for pane in roster.leaving_from do
		local out = roster.folds[pane]
		if roster.leaving_at[pane] == nil then
			require("./lib/fold").clear(roster, pane)
		elseif out ~= nil and out.hand_to ~= nil and ctx.ui.view == "agents" and ctx.ui.open ~= pane then
			-- (A card you opened again while its send waits still shows.)
			require("./lib/fold").hide(ctx, pane)
		end
	end
	-- A folded card that shows again above the open one pushes it down, as an
	-- arrival there does (adopt): bring the open card back into place.
	if require("./lib/carousel").returned(roster.ui.open, roster.order, (roster :: any).folded, ctx.leaving) then
		place_open(roster)
	end
	;(roster :: any).folded = ctx.leaving
	local fresh = keep(roster.attached_at, ATTACHED_MS)
	if fresh ~= nil and ctx.images ~= nil then
		local images: { [string]: { blob: string, size: string?, fresh: boolean? } } = {}
		for path, shown in ctx.images do
			images[path] = if fresh[path] then { blob = shown.blob, size = shown.size, fresh = true } else shown
		end
		ctx.images = images
	end
end

local function adopt(roster: Roster, list: C.List, now: number)
	local ui = roster.ui
	local prev = roster.order
	local open_was = ui.open
	-- Read now: the crews of the list before decide which agent its card showed.
	local seen = Route.Crew.seen(ui, roster.focus_scope or roster.list)
	local kept = open_was
	local previous, previous_view = roster.list, Search.Focus.view(roster)
	-- The focus's view as it was drawn: derived again from `previous`, a card
	-- kept in its lane while reading (lib/rewind_card.luau `keep_lane`)
	-- would read as one that moved.
	local previous_scope = roster.focus_scope
	roster.list = list
	require("./lib/role_switch").listed(list.agents, list.at)
	Search.refresh(roster, Past.view(now), Layers.view(), now, true)
	local view = Search.Focus.view(roster)
	local before_visible = if previous_scope ~= nil and Search.Focus.same(previous_view, view)
		then previous_scope else Search.Focus.list(previous, view, ui)
	local after_visible = Search.current(roster, now)
	if not Search.Focus.same(previous_view, view) then
		Lanes.release(ui)
	end
	-- A report auto_dismiss took out of the queue: the dock (the bar on a
	-- phone) says where it went. Your own dismissals and snoozes say nothing.
	local note = Model.dismissed_note(before_visible, after_visible :: C.List)
	if note ~= nil then
		notice(roster, note)
	end
	note_arrivals(roster, before_visible, after_visible :: C.List, list)
	if require("./lib/fx").listed(roster, list) then
		notice(roster, STARTED_HIDDEN)
	end
	-- A lane change glides on the card's motionKey (Tern 0.9.27 layout
	-- transition): the roster keeps no move state. The open card's move is
	-- noted for the reveal below, and its needs-you arrival tint is dropped
	-- at once, so the card does not also play that entrance (its banners
	-- still show); a closed card keeps its arrival.
	local moved_path: string? = nil
	do
		local open = ui.open
		if open ~= nil and ui.view == "agents" and not ui.open_in_projects and before_visible ~= nil and roster.leaving_at[open] == nil then
			local was = Model.by_pane(before_visible.agents, open)
			local now_agent = Model.by_pane((after_visible :: C.List).agents, open)
			if was ~= nil and now_agent ~= nil and was.lane ~= now_agent.lane then
				moved_path = C.path_card(now_agent.lane, open)
				roster.arrived_at[open] = nil
			end
		end
	end
	if roster.restart_returns ~= nil and require("./lib/restart").returned(roster, tern.now()) then
		require("./lib/fx").render_later(roster, ARRIVED_MS + 100)
	end
	-- The cards' own answers to their forms stand in for the new list's
	-- dialogs before anything reads them (`check_editing` below keeps a field
	-- open on them).
	require("./lib/gone").seen(roster.absent, list)
	local function gone(pane: number): boolean
		return require("./lib/gone").is(roster.absent, list, pane, now, tern)
	end
	if #roster.forms_saved > 0 then
		roster.forms_saved = require("./lib/form_answers").restore(roster.forms, roster.forms_saved, list, find_agent, gone, Route.form_ended(roster))
	end
	if next(roster.forms) ~= nil then
		-- The answers of an ask that ended leave the saved state too.
		if require("./lib/form_answers").sync(roster.forms, list, find_agent, gone, Route.form_ended(roster)) then save_now(roster) end
	end
	-- The dialog keys go back to the view once their card's dialog is gone.
	if ui.ask_keys ~= nil then
		local asked = Model.by_pane(if list ~= nil then list.agents else nil, ui.ask_keys.pane)
		local answered = ui.answers ~= nil and ui.answers[tostring(ui.ask_keys.pane)] ~= nil
		if asked == nil or asked.dialog == nil or require("./lib/ask_keys").stale(ui, asked.dialog, answered) then
			ui.ask_keys = nil
		end
	end
	-- A refused tap's line goes once its pane shows no longer that ask (it
	-- was answered, or the agent stopped waiting): a later ask may repeat its
	-- question and its drawer's root id (a fresh omp starts its ids again).
	if ui.form_refused ~= nil then
		local held = ui.form_refused
		local shown = Model.by_pane(if list ~= nil then list.agents else nil, held.pane)
		local tree = if shown ~= nil and shown.dialog ~= nil then shown.dialog.tree else nil
		if shown == nil or shown.state ~= "waiting_input" or shown.dialog == nil or shown.dialog.question ~= held.question
			or type(tree) ~= "table" or tostring(tree.id) ~= held.id then
			ui.form_refused = nil
		end
	end
	-- A refused role switch's line goes once the session's model or role
	-- moved on (a press of your own, a later switch) or the agent is gone.
	if ui.role_refused ~= nil then
		local shown = Model.by_pane(if list ~= nil then list.agents else nil, ui.role_refused.pane)
		if shown == nil or require("./lib/role_switch").seen(shown) ~= ui.role_refused.seen then
			ui.role_refused = nil
		end
	end
	derive_search(roster)
	-- A draft whose pane is gone goes to the pane its agent runs in now.
	local listed: { [number]: C.Agent } = {}
	for _, agent in list.agents do listed[agent.pane] = agent end
	for _, draft in Route.Field.all(ui) do
		if listed[draft.pane] == nil and (draft.guess_turn ~= nil or not blank(Reply.typed(draft)) or draft.flights ~= nil or Reply.put_above(draft) ~= nil) then
			local Moves = require("./lib/moves")
			local ok_moves, raw_moves = pcall(tern.kv.get, Moves.KEY)
			local function cold(pane: number): boolean
				return require("./lib/v_cold").pending(ui, pane)
			end
			local moves = if ok_moves then Moves.read(raw_moves, now) else {}
			for old in moves do
				if listed[old] == nil then Route.Field.leave(ui, old) end
			end
			if ok_moves and Reply.carry(ui, list, moves, cold) then save_now(roster) end
			break
		end
	end
	-- A card can sleep before its first open. Remember an actual offer
	-- when it arrives, not just when the field first draws.
	local guesses_changed = false
	for _, agent in list.agents do
		if agent.prediction ~= nil and agent.guess_turn ~= nil and not ui.drafts[tostring(agent.pane)] then
			ui.drafts[tostring(agent.pane)] = Reply.blank(agent, now)
		end
	end
	-- A draft follows its agent's identity; an empty one of an agent that is gone goes.
	for key, draft in ui.drafts do
		local agent = listed[draft.pane]
		if agent ~= nil then
			local turn, choices, blocked = draft.guess_turn, draft.guesses, draft.guess_blocked
			Reply.draft(ui, agent, now)
			if turn ~= draft.guess_turn or (turn ~= nil and (choices ~= draft.guesses or blocked ~= draft.guess_blocked)) then guesses_changed = true end
			Reply.lapse(draft)
			-- Text typed just before Simul showed the console may be its answer.
			if draft.private ~= true and Model.console_input(agent) ~= nil and not blank(Reply.typed(draft)) then draft.private = true end
		-- Queued rows are text too: they stay as long as a typed draft does.
		elseif blank(Reply.typed(draft)) and draft.flights == nil and Reply.put_above(draft) == nil and (draft.state == "draft" or draft.state == "sent")
			and (draft.guess_turn == nil or gone(draft.pane)) then
			if draft.guess_turn ~= nil then guesses_changed = true end
			ui.drafts[key] = nil
		end
	end
	if guesses_changed then save_now(roster) end
	-- The cards whose answer is on its way, before the passes below end it: the
	-- question it leads to took no one's place (lib/model.luau `note_calls`).
	local answered = table.clone(ui.answers or {})
	-- esc while a note or Other… was on its way (`cancel`): omp's field now
	-- shows, so the back goes (roster.luau `answer_back`).
	for key, answer in table.clone(ui.answers or {}) do
		local agent = if answer.cancel == true then Model.by_pane(if list ~= nil then list.agents else nil, tonumber(key)) else nil
		if agent ~= nil then
			local dialog, live = Model.live(agent)
			if dialog ~= nil and live ~= nil and (live.step == "note" or live.step == "custom") and dialog.question == answer.question then
				(ui.answers :: { [string]: C.Answering })[key] = nil
				answer_back(roster, key)
			end
		end
	end
	advance_answers(roster, now)
	Model.note_calls(ui, if list ~= nil then list.agents else nil, tern.now() :: number, answered)
	-- A back on its way: the options it returns to stand in for omp's field
	-- until the list shows them (roster.luau `answer_back`).
	for key, answer in ui.answers or {} do
		local agent = if answer.back_to ~= nil then Model.by_pane(if list ~= nil then list.agents else nil, tonumber(key)) else nil
		if agent ~= nil then
			local dialog, live = Model.live(agent)
			if dialog ~= nil and live ~= nil and (live.step == "note" or live.step == "custom") and dialog.question == (answer.back_to :: C.Dialog).question then
				agent.dialog = answer.back_to
			end
		end
	end
	-- Notes on their way stand in with the options until omp shows them.
	require("./lib/saving").sync(ui, list, find_agent, now)
	local shown = Search.current(roster, now)
	Route.Crew.sync(ui, shown)
	local before, lane_was = ui.cursor[ui.lane], ui.lane
	local refocus: (() -> ())? = nil
	if not roster.started then
		roster.started = true
		if ViewState.adopt(roster.view_state, ui, list, shown) then
			repair(roster, prev)
		else
			first_select(roster)
		end
	else
		refocus = repair(roster, prev, seen)
		if refocus ~= nil then
			-- Its old card's new place is nothing to reveal.
			kept, moved_path = ui.open, nil
		end
		-- The first card into a needs-you lane left with none opens, as a
		-- close hands the open card on (lib/arrival.luau first).
		local first = require("./lib/arrival").first(roster, prev)
		if first ~= nil then
			select_pane(roster, first, "start")
		end
	end
	if kept ~= nil and not Search.Focus.hidden(roster, kept) and roster.filtered ~= nil and Model.by_pane(roster.filtered.list.agents, kept) == nil then
		ui.open, ui.open_in_projects = nil, nil
	end
	repair_projects(roster)
	Route.note_sessions(roster, list)
	-- A question that ended takes its fields along: the next key goes neither to
	-- the agent nor to the next question.
	Route.Field.adopt_old(ui, function(pane: number): C.Agent? return find_agent(list, pane) end)
	for pane, typed in Route.Field.sync(ui, function(pane: number): C.Agent? return find_agent(list, pane) end, roster.asked) do
		if ui.answer_input ~= nil and ui.answer_input.pane == pane then ui.answer_input = nil end
		if ui.editing == pane then
			leave_editor(roster)
			if typed then notice(roster, "The question ended: your text waits above the reply field") end
		end
	end
	check_editing(roster)
	advance_resumes(roster, now)
	want_layers(roster)
	-- The open card took the selection to its new lane (repair), or a first
	-- list chose a lane: its tab and card come into sight. A card that moved
	-- lane reveals in its new place, where the layout transition lands it;
	-- when its old lane's next card opened, the moved card comes into sight
	-- first and the successor after it (place_open below queues it; one
	-- reveal goes out per tick), as the hand glide did up to 0.169.0.
	local followed = ui.lane ~= lane_was
	if moved_path ~= nil and not followed then
		Carousel.cancel(roster.carousel, roster.frame.reveals)
		queue_frame(roster, { moved_path }, nil)
	elseif followed or ui.cursor[ui.lane] ~= before or ui.open ~= nil and before == nil then
		queue_frame(roster, reveal_paths(roster), nil, nil, nil, true)
	end
	-- A new path or changed slots need a placement. This includes the first
	-- list after a reload, when every lane starts at the top.
	if ui.view == "agents" and ui.open ~= nil and (followed or ui.open ~= open_was or moved_path ~= nil
		or Carousel.shifted(ui.open, prev, roster.order, before_visible, shown, (roster :: any).folded, roster.leaving_at)) then
		place_open(roster)
	end
	if refocus ~= nil then refocus() end
end

-- The outbox -----------------------------------------------------------------------------------

local function outbox_value(roster: Roster): C.Outbox
	local records: { C.Action } = tern.json.array()
	for _, record in roster.outbox do
		table.insert(records, record)
	end
	return { schema = C.SCHEMA, block = roster.pane, gen = roster.ui.gen, records = records }
end

-- One attempt to write the outbox.
local function write_outbox(roster: Roster): boolean
	local ok, err = pcall(require("./lib/kv").set, tern, C.out_key(roster.pane), outbox_value(roster))
	if not ok then
		warn_once("outbox", "cannot write the outbox", tostring(err))
	end
	return ok
end

-- Writes the outbox; a failed write leaves `out_dirty` set, and the block timer
-- writes the same records again until it works (and then wakes the window).
flush_outbox = function(roster: Roster)
	roster.out_dirty = not write_outbox(roster)
end

local function record_of(roster: Roster, id: string): C.Action?
	for _, record in roster.outbox do
		if record.id == id then
			return record
		end
	end
	return nil
end

function remove_record(roster: Roster, id: string)
	for i, record in roster.outbox do
		if record.id == id then
			table.remove(roster.outbox, i)
			if roster.receipt_checks ~= nil then roster.receipt_checks[id] = nil end
			require("./lib/spill").drop(record, tern.fs, tern.plugin.data)
			flush_outbox(roster)
			return
		end
	end
end

-- Whether the list is old enough that the window may not act on it.
local function stale_now(roster: Roster): boolean
	return roster.list == nil or Model.stale(roster.list, os.time())
end

-- The window that holds the agent when it is not the roster's own, else nil.
local function window_of(roster: Roster, pane: number): string?
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	return if agent ~= nil then agent.window else nil
end

-- Appends a record within LIMIT.out_records and out_bytes. A full outbox
-- refuses (the notice says so); it never drops a record. A long text goes
-- beside the outbox (lib/spill.luau). `direct`: the answer to a question of
-- omp's record, which goes to omp from here, once. The record is only its stub:
-- the answer never reaches kv, and no later write of the outbox sends it.
local function append(roster: Roster, record: C.Action, quiet: boolean?, stays: boolean?, direct: { id: string, answer: any }?): boolean
	if #roster.outbox >= C.LIMIT.out_records then
		if not quiet then notice(roster, "Busy, try again") end
		return false
	end
	-- An agent of another window is served by that window, not by this roster's
	-- home window (the `all_windows` setting): every record that names a pane
	-- carries its window, whoever made it.
	if direct ~= nil then
		record.window = C.HOST_WINDOW
	elseif record.window == nil and record.pane ~= nil then
		record.window = window_of(roster, record.pane)
	end
	table.insert(roster.outbox, record)
	local Spill = require("./lib/spill")
	local function over(): boolean
		return #tern.json.encode(outbox_value(roster)) > C.LIMIT.out_bytes
	end
	if over() and (not Spill.out(record, tern.fs, tern.plugin.data, os.time()) or over()) then
		table.remove(roster.outbox)
		Spill.drop(record, tern.fs, tern.plugin.data)
		local long = false
		for _, field in { "text", "prompt" } do
			local value = if record.payload ~= nil then record.payload[field] else nil
			long = long or (type(value) == "string" and #value > Spill.MAX_BYTES)
		end
		if not quiet then notice(roster, if long or #roster.outbox == 0 then "Too long to send" else "Busy, try again") end
		return false
	end
	if not write_outbox(roster) then
		-- Not on disk: the record leaves memory too, so the draft does not sit
		-- in `sending` for an action no window will ever see.
		table.remove(roster.outbox)
		Spill.drop(record, tern.fs, tern.plugin.data)
		if not quiet then notice(roster, "Could not store the action, try again") end
		return false
	end
	roster.out_dirty = false
	if direct ~= nil then
		local agent = find_agent(roster.list, record.pane) :: C.Agent
		local went, why = require("./lib/questions").shared():send(agent, record.id, direct.id, direct.answer)
		if not went then
			remove_record(roster, record.id)
			notice(roster, "Not answered: " .. (why or "omp cannot take it"))
			return false
		end
	end
	-- An act that can move its agent to another lane: when the list shows
	-- the open card's agent moved out of its lane, `repair` hands the card on
	-- (lib/own_moves.luau). `stays`: the card stays with its agent (the stop
	-- and the send of "interrupt and send", a command held for the turn's end).
	local OwnMoves = require("./lib/own_moves")
	local moving = if stays then {} else OwnMoves.panes(record, roster.list)
	if #moving > 0 then
		OwnMoves.note(roster.acted_at, moving, roster.list, Search.current(roster, os.time()), tern.now() :: number, nil, (roster :: any).crews_ended)
	end
	if direct == nil then
		require("./lib/jump").wake_window(roster, record.window)
	end
	return true
end

-- One action for the window: an id `<pane>.<gen>.<counter>`. Nothing acts
-- while the list is stale. `quiet`: an action you did not ask for (a read,
-- lib/read.luau) shows no notice when it cannot be stored. `direct`: as in
-- `append`.
local function make_action(roster: Roster, act: C.ActKind, pane: number?, identity: C.Identity?, payload: { [string]: any }?, quiet: boolean?, stays: boolean?, window: string?, direct: { id: string, answer: any }?): C.Action?
	if stale_now(roster) then
		if not quiet then notice(roster, "Not updating, try again later") end
		return nil
	end
	local ui = roster.ui
	local record: C.Action = {
		id = roster.pane .. "." .. ui.gen .. "." .. ui.counter,
		gen = ui.gen,
		act = act,
		pane = pane,
		identity = identity,
		payload = payload,
		at = os.time(),
		window = window,
	}
	if not append(roster, record, quiet, stays, direct) then
		return nil
	end
	ui.counter += 1
	return record
end

-- What lib/cut_off.luau needs to wake an agent that a restart cut off: the
-- record that does it, and a timer.
local function cut_off_deps(roster: Roster): any
	return {
		agent = function(pane: number): C.Agent?
			return Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
		end,
		make = function(agent: C.Agent): string?
			local record = make_action(roster, "wake-omp", agent.pane, Route.identity(agent))
			return if record ~= nil then record.id else nil
		end,
		later = function(ms: number, fn: () -> ())
			tern.timer(ms, function()
				fn()
				pcall(function() roster.cx:render() end)
			end)
		end,
	}
end

-- Acks -------------------------------------------------------------------------------------------

-- The open card's whole message from the host's own transcript read, when it
-- has one: an idle agent's final message, or for an agent that waits on its
-- dialog (`asking`) what the call showed with its form, the turn's text and
-- `out://` posts since the last answer included (Transcript.ask_text). The
-- read can trail the pane: a call written
-- well before this waiting began is an earlier one whose answer it has not
-- read yet, so it does not count (TIME.ask_text_s). Nil sends the card to the
-- window's read. A turn you ended by cancelling its ask has no final
-- message: what the ask showed stands in ("" for nothing), as the card shows
-- the question under it (Transcript.cancelled_ask). For `asking`, the text's
-- posts come second (Transcript.ask_posts).
local function local_text(pane: number, asking: C.Agent?): (string?, { C.AskPost }?)
	if fixture.enabled then
		return fixture.final_text(pane), if asking ~= nil then fixture.ask_posts(pane) else nil
	end
	-- omp 19.5 moved its branch inside the session (the feed's `tree`: a
	-- rewind, its Undo, /tree) to a point with no reply. The window's read,
	-- Tern's transcript of the session file, would give the newest reply of
	-- the whole file, which can be on the branch omp left (2026-12-11 sandbox,
	-- omp 19.5.0: after a rewind of the first prompt the card showed the
	-- abandoned reply). The branch has no message to show.
	local feed = if asking == nil then Transcript.feed(pane, os.time()) else nil
	-- An idle feed with no prompt and no ended turn also confirms an
	-- empty conversation after /new or /clear. Nil means a read is due;
	-- the empty string means there is nothing to read.
	if feed ~= nil and feed.turn.last == nil and (feed.tree ~= nil
		or (feed.state == "idle" and not feed.turn.working and feed.turn.started_at == nil)) then
		return "", nil
	end
	if Transcript.finished(pane) then
		local text = Transcript.full_final_text(pane)
		if text == nil and asking == nil then
			local cancelled = Transcript.cancelled_ask(pane)
			if cancelled ~= nil then
				return cancelled.said or "", nil
			end
		end
		return text, nil
	end
	if asking == nil then
		return nil, nil
	end
	local said, at = Transcript.ask_text(pane)
	if said ~= nil and at ~= nil and asking.since <= at + C.TIME.ask_text_s then
		return said, Transcript.ask_posts(pane)
	end
	return nil, nil
end

-- Applies one new or changed ack. Returns whether the view changes.
local function absorb(roster: Roster, id: string, ack: any): boolean
	local ui = roster.ui
	local status: string = ack.status
	Reply.move_ack(id, status, ack.detail)
	require("./lib/v_history").acked(ui, id, if ack.detail == "recalled" then "not_sent" else status)
	local record = record_of(roster, id)
	local changed = false
	local touched = false
	for _, draft in Route.Field.all(ui) do
		if Reply.owns(draft, id) then
			if record == nil then
				-- A restored send can still leave the field for omp's queue
				-- on its ack alone. Old progress must not revive a settled
				-- send or a timed-out row beside a different send.
				if not FINAL[status] and (draft.id ~= id or not Reply.in_flight(draft) or status == "sending") then continue end
				-- Late proof can settle an uncertain send, not a new edit
				-- of the same words or an already confirmed send.
				if draft.id == id and (draft.state == "draft" or draft.state == "sent") then continue end
			end
			Reply.on_ack(draft, ack)
			touched, changed = true, true
			if status == "not_sent" and ack.detail == "its session changed" then
				if record ~= nil and record.payload ~= nil then draft.left_session, draft.left_text = record.payload.omp_session, record.payload.text end
				-- The session that the card kept is over: with no facts of the
				-- new one (a remote omp without a feed), Tern's name counts.
				if roster.shown_sessions ~= nil then roster.shown_sessions[draft.pane] = nil end
			elseif status == "sent" then
				draft.left_session, draft.left_text = nil, nil
			end
			-- A failure's glyph shakes once; one render after the shake drops it.
			local failed = ack.status
			if failed == "not_sent" or failed == "not_delivered" or failed == "refused" or failed == "failed" then
				require("./lib/fx").render_later(roster, 3200)
			end
		end
	end
	if touched then
		-- The result is saved before its outbox record goes: a reload after
		-- this point restores the draft as it is now (cleared with `last_sent`
		-- on `sent`), not as it was when the send began.
		save_now(roster)
	end
	if record == nil then
		return changed
	end
	local final = FINAL[status] == true
	local detail = if type(ack.detail) == "string" then ack.detail else nil
	-- The rewind page's read and rewind (lib/rewind_page.luau): their errors
	-- show on the page (C17), never as a notice.
	-- Its hooks come from the page's first act (`perform`); a record from
	-- before a reload, whose page did not come back, just goes.
	if record.act == "rewind-read" or record.act == "rewind-do" or record.act == "rewind-to" then
		local hooks = (roster :: any).rewind_hooks
		if hooks ~= nil then
			require("./lib/rewind_page").absorb(ui, record, ack, final, hooks)
		end
		if final then remove_record(roster, id) end
		return true
	end
	if record.act == "text" then
		local full = ui.full
		if type(ack.text) == "string" then
			if full ~= nil and full.id == id then
				-- The window's own cut (detail "cut") goes with the text: it
				-- may back up past a character and leave the text under the
				-- limit, so cut_text alone would call it whole.
				full.text, full.cut = ack.text, detail == "cut"
				-- A retry that got the message ends the spell's failures.
				if roster.failed_full ~= nil and roster.failed_full.pane == record.pane then
					roster.failed_full = nil
				end
			end
			remove_record(roster, id)
			return true
		elseif final then
			if full ~= nil and full.id == id and record.pane ~= nil then
				local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, record.pane)
				local since = if agent ~= nil then agent.since else 0
				local failed = roster.failed_full
				local tries = if failed ~= nil and failed.pane == record.pane and failed.since == since then failed.tries + 1 else 1
				roster.failed_full = { pane = record.pane, since = since, tries = tries, at = os.time() }
			end
			remove_record(roster, id)
			return true
		end
		return changed
	end
	if final then
		if record.act == "settings" and record.payload ~= nil then
			local name, value = record.payload.name, record.payload.value
			if name == "appearance" and type(value) == "table" and type(value.project) == "string" then
				local queue = roster.pending_appearance
				for i, pending in queue do
					if pending.id ~= id then continue end
					if status == "done" then
						pending.done = true
						-- The window applied these fields after all earlier actions in this outbox.
						-- Do not revive an earlier value when this patch's read arrives first.
						for j = 1, i - 1 do
							local older = queue[j].value
							if older.project == value.project then
								for field in pending.value :: any do
									if field ~= "project" then (older :: any)[field] = nil end
								end
							end
						end
					else
						table.remove(queue, i)
						sync_settings(roster, os.time(), true)
						require("./lib/page_appearance").refused(ui.page, value, roster.page_hooks)
					end
					break
				end
			elseif name == "actions" then
				local pending = roster.pending.actions
				if pending and pending.id == id then
					if status == "done" then
						pending.expires = os.time() + PENDING_S
					else
						roster.pending.actions = nil
					end
				end
				local Drafts = require("./lib/form_drafts")
				local actions = roster.settings.actions
				if status ~= "done" then
					sync_settings(roster, os.time(), true)
					actions = C.read_actions(roster.settings_source)
				end
				Drafts.finish(ui, id, actions, status == "done", "Not saved: " .. (detail or status))
				if status ~= "done" then ViewState.quick(ui, roster.settings.actions, #Sheets.SETTINGS) end
				save_now(roster)
			elseif status ~= "done" and type(name) == "string" then
				roster.pending[name] = nil
			end
		end
		-- A read (lib/read.luau) shows nothing; one that did not land gives
		-- its pip back to the list's word.
		if record.act == "read" and (status == "refused" or status == "failed" or status == "unconfirmed") then
			require("./lib/read").settle(roster.read, record.pane, record.payload)
		end
		if record.act == "wake-omp" then
			local why = if status == "done" then nil else detail or status
			require("./lib/role_switch").answer(id, why, detail == "woke")
			require("./lib/cut_off").answer(ui, id, why, cut_off_deps(roster))
		elseif record.act ~= "send" and record.act ~= "start" and record.act ~= "resume" and record.act ~= "answer" and record.act ~= "recall" and record.act ~= "edit-turn" and record.act ~= "read" then
			if status == "refused" or status == "failed" then
				notice(roster, "Not done: " .. (detail or status))
			end
		end
		-- A queued send taken back from omp returns to the field; a refusal
		-- leaves it queued and its row says why while the card on screen draws
		-- that row (its reply area, so no dialog and no project page over it);
		-- otherwise, a draft gone too, the notice does.
		if record.act == "recall" and record.pane ~= nil then
			local draft = ui.drafts[tostring(record.pane)]
			local fid = if record.payload ~= nil then record.payload.draft else nil
			local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, record.pane)
			if draft ~= nil and type(fid) == "string" then
				draft.recalling = nil
			end
			if status == "done" then
				if type(fid) == "string" then require("./lib/v_history").acked(ui, fid, "not_sent") end
				if draft ~= nil and type(fid) == "string" then
					if Reply.take(draft, fid) then save_now(roster) end
					if agent ~= nil and agent.state == "waiting_input" then
						-- Its card offers no reply field now: a question's field keeps the keys.
						notice(roster, "Taken back: your message is in the reply field after the question")
					elseif agent ~= nil and ui.open == record.pane then
						ui.editing = record.pane
						queue_frame(roster, nil, card_path(roster, agent) .. ".reply.editor")
					end
				end
			else
				local row: C.Flight? = nil
				if draft ~= nil and agent ~= nil and Search.Focus.on_screen(roster, agent.pane) and Model.can_send(agent) and not Model.answer_field(ui, agent) then
					for _, flight in draft.flights or {} do
						if flight.id == fid and Reply.held(flight) then
							row = flight
						end
					end
				end
				local why = if status == "unconfirmed" then "Take-back not confirmed" else "Not taken back: " .. (detail or status)
				if row ~= nil then
					row.refusal = why
				else
					notice(roster, why)
				end
			end
		end
		-- A resend's rewind (lib/resend.luau) that omp refused: the edit stays
		-- in the field, with why (C17); off screen, the notice says it. Only
		-- the resend that asked: another send's state is its own.
		if record.act == "edit-turn" and record.pane ~= nil and FINAL[status] and status ~= "done" then
			local draft = ui.drafts[tostring(record.pane)]
			local owned = draft ~= nil and draft.resend ~= nil and draft.resend.record == record.id
			local why = if status == "unconfirmed" then "Rewind not confirmed" else "Not rewound: " .. (detail or status)
			if draft ~= nil and owned then
				local resend = draft.resend :: C.Resend
				draft.rewinding, resend.going, resend.record, resend.text, resend.ready = nil, nil, nil, nil, nil
			end
			if draft ~= nil and owned and Search.Focus.on_screen(roster, record.pane) and not Reply.in_flight(draft) then
				draft.state, draft.detail, draft.failed_at = "failed", why, os.time()
			else
				notice(roster, why)
			end
		end
		-- "interrupt and send": a turn that did not stop keeps the text unsent.
		if record.act == "interrupt" and status ~= "done" and record.pane ~= nil then
			local draft = ui.drafts[tostring(record.pane)]
			if draft ~= nil and draft.stopping and draft.stop_id == id then
				Reply.release(draft)
			end
		end
		-- A stop's answer ends its breath (ctx.stopping).
		if record.act == "interrupt" and record.pane ~= nil then
			local stop = roster.stop_sent[record.pane]
			if stop ~= nil and stop.id == id then roster.stop_sent[record.pane] = nil end
		end
		-- The list can show the returning omp before or after its receipt.
		if record.act == "restart" and status == "done" and type(ack.panes) == "table" and record.payload ~= nil then
			if require("./lib/restart").returned(roster, tern.now(), record.payload.targets, ack.panes) then
				require("./lib/fx").render_later(roster, ARRIVED_MS + 100)
			end
			local left = #record.payload.targets - #ack.panes
			if left > 0 then
				notice(roster, if left == 1 then "1 agent was not restarted" else left .. " agents were not restarted")
			end
		end
		-- A card folded at a send, dismissal or snooze (`fold_sent`):
		-- `done` or `sent` keeps it folded until the list moves the agent on
		-- (LEAVING_MS more); a refusal or a failed delivery brings it back,
		-- with the notice or the draft's reason and text.
		local failed = status == "not_sent" or status == "not_delivered" or status == "refused" or status == "failed"
		-- An act that did not happen moves nothing: a later move of its agent
		-- takes the open card along (lib/own_moves.luau).
		if failed then
			local OwnMoves = require("./lib/own_moves")
			for _, moving in OwnMoves.panes(record) do
				OwnMoves.forget(roster.acted_at, moving, roster.list, Search.current(roster, os.time()))
			end
		end
		-- The card of a step that ended stays folded until its message goes.
		local out = roster.sent_out[id]
		if out ~= nil then
			if status ~= "done" and status ~= "sent" then
				roster.sent_out[id] = nil
				require("./lib/fold").restore(roster, out, failed or out.step == true, select_pane)
			elseif not out.step then
				roster.sent_out[id] = nil
				if roster.folds[out.pane] == out and roster.leaving_at[out.pane] ~= nil then
					roster.leaving_at[out.pane] = tern.now() :: number
					require("./lib/fx").render_later(roster, LEAVING_MS + 50)
				end
			end
		end
		-- A reply that did not go while its card is not on screen: the notice
		-- names the agent, since the card's own line is out of sight. It does
		-- not replace a notice still showing (an answer's refusal).
		local shown = ui.notice ~= nil and ui.notice.expires > os.time()
		-- Beside a text that waits (a stop and send, a command held for the
		-- turn's end) the field's mark is the waiting text's, which goes soon
		-- and takes this send's state: the notice is the only place for it.
		local held = ui.drafts[tostring(record.pane)]
		-- (A row above the field keeps its own reason.)
		local waits = held ~= nil and held.id == id and (held.stopping or held.after_turn) == true and (failed or status == "unconfirmed")
		local agent = if record.act == "send" then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, record.pane) else nil
		-- A card that asks shows no reply field, so none of its marks.
		local covered = record.pane ~= nil and not Search.Focus.on_screen(roster, record.pane) or (agent ~= nil and agent.state == "waiting_input")
		if record.act == "send" and record.pane ~= nil and (waits or (failed or status == "unconfirmed") and covered and not shown) then
			local line = Reply.failure(status, detail) or "Not sent"
			notice(roster, if agent ~= nil then line .. " (" .. agent.title .. ")" else line)
		end
		if record.act == "answer" then
			-- The card marks the answer as gone through until the list shows the
			-- next question or step; a refusal frees the card again and says why.
			local answers = ui.answers
			local key = tostring(record.pane)
			local answer = if answers ~= nil then answers[key] else nil
			if answers ~= nil and answer ~= nil and answer.id == id then
				if status == "done" and not (record.payload ~= nil and record.payload.undo == true) then
					answer.done, answer.at = true, os.time()
				else
					-- An Undo that went frees the card at once: it can bring the
					-- deck back to the card the list still shows, which the
					-- list's question would never tell apart (the queue in
					-- lib/drawer.luau holds verdicts while undos are on their way).
					answers[key] = nil
				end
			end
			-- A deck's Undo that did not go ends the undos queued behind it.
			if status ~= "done" and record.payload ~= nil and record.payload.undo == true and ui.deck_undo ~= nil then
				ui.deck_undo[key] = nil
			end
			if record.pane ~= nil then
				require("./lib/saving").on_ack(ui, roster.list, find_agent, record.pane, id, status, os.time())
				local submit = record.payload ~= nil and record.payload.form ~= nil
				local cancel = record.payload ~= nil and record.payload.cancel == true and record.payload.at == nil
				if submit or cancel then
					-- The list can end this ask before the ack arrives. Settle its
					-- held text, but never discard the next ask's edits.
					local store = roster.forms[record.pane]
					local current = store ~= nil and store.sent_id == id
					Route.Field.form_ack(roster, record.pane, id, status)
					-- omp's check of a recorded form: the card alone holds the
					-- answers, so they stay, each reason at its field.
					if current and store ~= nil and ack.fields ~= nil then
						local FormAnswers = require("./lib/form_answers")
						FormAnswers.flag(store, ack.fields)
						local asking = find_agent(roster.list, record.pane)
						if asking ~= nil and Model.live(asking) ~= nil then FormAnswers.show(store, asking) end
					end
					-- A refused Submit with inline errors left the edits in omp.
					if current and ((cancel and status == "done") or (submit and ack.inline == true)) then
						require("./lib/form_answers").drop(roster.forms, record.pane, Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, record.pane))
					end
					save_now(roster)
				end
			end
			-- The drawer's quiet tab move (lib/drawer.luau `after`) goes again
			-- by itself: its refusal says nothing. A refusal the card on screen
			-- shows itself needs no notice: omp's errors on a form's fields
			-- (`ack.inline`, `ack.fields`; not while a Hide folds the drawer), or the open
			-- field's own answer, whose line is above that field
			-- (lib/v_card.luau `dialog_field`).
			local agent = if record.pane ~= nil then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, record.pane) else nil
			local open = if agent ~= nil and C.card_on_screen(ui, agent.pane) and Model.answer_field(ui, agent) then Route.Field.get(ui, agent) else nil
			local in_field = touched and open ~= nil and Reply.owns(open, id)
			local on_form = (ack.inline == true or ack.fields ~= nil) and agent ~= nil and C.card_on_screen(ui, agent.pane)
				and not require("./lib/v_drawer").folded_by_hide(ui, agent.pane)
			if status ~= "done" and not (record.payload ~= nil and record.payload.tab_to ~= nil) and not on_form and not in_field then
				notice(roster, if status == "unconfirmed" then detail or "Answer not confirmed" else "Not answered: " .. (detail or status))
			elseif status == "done" and record.window == C.HOST_WINDOW and detail ~= nil then
				-- What the pane held had a part in the answer, or lost it.
				notice(roster, detail)
			end
		end
		local closing = roster.closing[id]
		if record.act == "close" then
			local pane = if closing then closing.pane else nil
			roster.closing[id] = nil
			if status == "done" and pane ~= nil then
				-- The agent is closed: its draft goes with it. On any other
				-- answer the draft stays and the notice says why. Its card,
				-- folded since the confirm (`sheet_confirm`), stays folded
				-- until the list drops the agent; `repair` then hands an open
				-- card that is still this one to its lane's nearest card.
				-- What was not sent is told of, unless the close sheet did.
				Route.Field.leave(ui, pane, true)
				-- The close sheet names no answers on a form's card.
				local form = roster.forms[pane]
				roster.forms[pane] = nil
				local kept = form ~= nil and Route.Field.form_ended(roster, pane, form, Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane))
				local draft = ui.drafts[tostring(pane)]
				local lost = if draft ~= nil and (kept or not closing.asked or closing.told ~= nil and Reply.typed(draft) ~= closing.told) then Reply.unsent(draft, "the agent is closed") else nil
				if lost ~= nil then table.insert(roster.lost_said, lost) end
				ui.drafts[tostring(pane)] = nil
				if draft ~= nil or form ~= nil then save_now(roster) end
				if roster.leaving_at[pane] ~= nil then
					roster.leaving_at[pane] = tern.now() :: number
					require("./lib/fx").render_later(roster, LEAVING_MS + 50)
				end
				-- Its row in the idle lane's closed sessions resumes it now.
				require("./lib/recent_closed").landed(roster.rc_landing, pane, "closed")
			elseif pane ~= nil then
				-- Another close of it still runs: the card stays as that one left
				-- it. Else, not closed: the folded card shows again, and its closed
				-- row goes.
				for _, other in roster.closing do
					if other.pane == pane then pane = nil end
				end
			end
			if status ~= "done" and pane ~= nil then
				roster.leaving_at[pane], roster.leaving_from[pane] = nil, nil
				require("./lib/recent_closed").landed(roster.rc_landing, pane, nil)
				require("./lib/close_undo").refused(roster, pane)
				-- A worker's crew can come back with it, which moves the open card.
				local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
				if agent ~= nil and agent.hidden_in_crew then refilter(roster) else derive_search(roster) end
			end
		elseif record.act == "start" then
			-- A completed start closes the form; a failure keeps its project
			-- and message, with the reason above the form's field. The form
			-- is the one place that says it; a form no longer open for this
			-- start leaves it to a toast (the window raises none).
			local sheet = ui.sheet
			local extra = if sheet ~= nil and sheet.kind == "new" then Route.extra(sheet) else nil
			if extra ~= nil and extra.pending == id then
				if status == "done" then
					-- Where the picked card sat (lib/new_picks.luau).
					require("./lib/new_picks").record(tern, extra.pick, os.time())
					leave_new(roster, true)
				else
					extra.pending, extra.error, extra.error_at = nil, detail or status, os.time()
					require("./lib/new_worktree").forget(ui)
					require("./lib/fx").render_later(roster, 3200)
				end
				-- A finished start has no draft. Save the closed form before its ack goes.
				save_now(roster)
			elseif status ~= "done" then
				-- No form holds the message now (Esc, ×, a reload): give it
				-- back, from its file when it was long (lib/spill.luau).
				local full = require("./lib/spill").load(record, function(path: string, max: number): string?
					local ok, text = pcall(tern.fs.read, path, max)
					return if ok then text else nil
				end, tern.plugin.data)
				local prompt = if full ~= nil and full.payload ~= nil then full.payload.prompt else nil
				if full ~= nil then
					require("./lib/new_kept").failed(ui, full.payload)
					save_now(roster) -- before its record goes
				end
				local copied = type(prompt) == "string" and prompt ~= "" and pcall(function()
					roster.cx:copy(prompt :: string)
				end)
				local unknown = (ack :: any).unknown == true
				local said = if unknown then detail :: string else detail or status
				if copied then
					said ..= (if unknown then " " else ". ") .. "Your message is on the clipboard."
				end
				roster.cx:toast("error", if unknown then "Simul does not know if the new agent opened" else "Simul could not open the new agent", said)
			end
			-- The new agent's card drops in where it lands: the feedback of a
			-- start (user, 2026-11-09, C11), so no notice says so, except when
			-- the shown spheres hide the card (here or in `adopt`).
			if status == "done" and tonumber(detail) ~= nil then
				require("./lib/way_back").started(roster, tonumber(detail) :: number)
				if require("./lib/fx").started(roster, tonumber(detail) :: number) then
					notice(roster, STARTED_HIDDEN)
				end
			end
		elseif record.act == "omp-screen" then
			-- omp's card is the feedback.
			if status ~= "done" then
				(roster :: any).omp_card = nil
				notice(roster, "omp did not open: " .. (detail or status))
			end
		elseif status == "done" and (record.act == "terminal" or record.act == "git" or record.act == "files") then
			-- Tern shows it in the Mac's window, never on the phone, which still
			-- shows Simul.
			-- (`files` also closes a Files pane that is up.)
			notice(roster, if record.act == "files" then "Files is on the Mac" else "Opened on the Mac")
		elseif status == "done" and record.act == "run" and ui.return_touch == true and record.payload ~= nil
			and (record.payload.op == "add" or record.payload.op == "log") then
			-- The prompt and the run's terminal show in the Mac's window too.
			notice(roster, if record.payload.op == "add" then "Type the command on the Mac" else "Opened on the Mac")
		elseif record.act == "terminal" then
			if status ~= "done" then
				notice(roster, "No terminal: " .. (detail or status))
			end
		elseif record.act == "git" then
			if status ~= "done" then
				notice(roster, "No git block: " .. (detail or status))
			end
		elseif record.act == "files" then
			if status ~= "done" then
				notice(roster, "No Files pane: " .. (detail or status))
			end
		elseif record.act == "resume" then
			-- A past session being resumed: the agent's pane, or the session's
			-- line back when it did not open (the window raised the toast).
			local file = if record.payload ~= nil then record.payload.file else nil
			-- The new-agent form that sent its message with it waits for this,
			-- or did until the wait ran out (`advance_resumes`).
			local sheet = ui.sheet
			local form = if sheet == nil or sheet.kind == "new" then sheet else Route.extra(sheet).back
			local extra = if form ~= nil and form.kind == "new" then Route.extra(form) else nil
			local late = if extra ~= nil then extra.late else nil
			if extra ~= nil and (extra.pending == id or (late ~= nil and late.id == id)) then
				local waited = extra.pending == id
				-- A late answer leaves a form you changed since, or one that
				-- waits for another send.
				local close = status == "done" and (waited or (extra.pending == nil and late ~= nil
					and not extra.naming and extra.filter.text == "" and (extra.form :: any).prompt.text == late.text))
				extra.late = nil
				if close then
					extra.origin, ui.sheet = nil, form
					leave_new(roster, true)
				else
					if waited then extra.pending = nil end
					-- An old refusal says nothing while another send is out.
					if status == "done" or extra.pending == nil then
						extra.error = if status == "done" then "The session opened with your earlier message" else detail or status
						extra.error_at, extra.resume_error = os.time(), true
						require("./lib/fx").render_later(roster, 3200)
					end
				end
				save_now(roster)
			else
				-- A timeout already gave the message back. Neither a late refusal
				-- nor an unknown outcome may restore it or replace the clipboard.
				local full = if status == "done" or (record :: any).returned == true then nil else require("./lib/spill").load(record, function(path: string, max: number): string?
					local ok, text = pcall(tern.fs.read, path, max)
					return if ok then text else nil
				end, tern.plugin.data)
				local payload = if full ~= nil then full.payload else nil
				require("./lib/new_kept").resumed(ui, id, status == "done", payload)
				save_now(roster)
				if (ack :: any).unknown == true then
					-- No window said what became of it (the window puts it on the
					-- clipboard when it refuses).
					local text = if payload ~= nil then payload.text else nil
					local copied = type(text) == "string" and pcall(function()
						roster.cx:copy(text :: string)
					end)
					roster.cx:toast("error", "Simul does not know if the session resumed",
						(detail or status) .. (if copied then " Your message is on the clipboard." else ""))
				end
			end
			local resumes = ui.resumes
			local resume = if type(file) == "string" and resumes ~= nil then resumes[file] else nil
			if resumes ~= nil and resume ~= nil and resume.id == id then
				if status == "done" and tonumber(detail) ~= nil then
					resume.pane = tonumber(detail)
					advance_resumes(roster, os.time())
				else
					resumes[resume.file] = nil
					Past.release(resume.file)
				end
			end
		end
		remove_record(roster, id)
		if closing and closing.after then closing.after(status) end
		changed = true
	end
	return changed
end

-- Reads the acks; applies the new ones. A record from an earlier block
-- generation that the window never handled will never run (the window handles
-- only the outbox's own generation), so its draft comes back after a while. A
-- text request that another copy of this block wrote over is asked again.
local function sync_acks(roster: Roster, now: number): boolean
	-- The home window's acks, and those of each other window that holds an
	-- agent one of the outbox's records names.
	local keys: { string } = { C.ack_key(roster.pane) }
	local asked: { [string]: boolean } = {}
	-- An unconfirmed send already left the outbox. Its window still has
	-- the claimed receipt; keep reading that key, never the send itself.
	local windows = roster.receipt_windows
	if windows ~= nil then
		for window, expires in windows do
			if type(window) ~= "string" or type(expires) ~= "number" or expires <= now or #keys > C.LIMIT.out_records then
				windows[window] = nil
			else
				asked[window] = true
				table.insert(keys, C.window_ack_key(roster.pane, window))
			end
		end
		if next(windows) == nil then roster.receipt_windows = nil end
	end
	for _, record in roster.outbox do
		if record.window ~= nil and record.window ~= C.HOST_WINDOW and not asked[record.window] then
			asked[record.window] = true
			table.insert(keys, C.window_ack_key(roster.pane, record.window))
		end
	end
	-- A move into the agent's window can leave the same id under both
	-- keys. Take one answer: a result beats progress, even in the same second.
	local present: { [string]: C.Acks } = {}
	local unread: { [string]: boolean }? = nil
	for _, key in keys do
		local ok, raw = pcall(tern.kv.get, key)
		if not ok then
			unread = unread or {}
			unread[key] = true
		elseif type(raw) == "table" and raw.schema == C.SCHEMA and type(raw.acks) == "table" then
			for id, ack in raw.acks do
				if type(id) ~= "string" or type(ack) ~= "table" or type(ack.status) ~= "string" then continue end
				local old = if present[id] then present[id].acks[id] else nil
				if old == nil or (old.status == "unconfirmed" and ack.status == "sent")
					or (not FINAL[old.status] and (FINAL[ack.status] or (tonumber(ack.at) or 0) > (tonumber(old.at) or 0))) then
					present[id] = raw
				end
			end
		end
	end
	-- The answers that this block gave to omp itself.
	local direct = require("./lib/questions").shared():acks()
	for _, record in roster.outbox do
		if record.window == C.HOST_WINDOW and direct[record.id] ~= nil then
			present[record.id] = { schema = C.SCHEMA, window = C.HOST_WINDOW, gen = roster.ui.gen, acks = { [record.id] = direct[record.id] } }
		end
	end
	local changed = false
	for id, source in present do
		local ack = source.acks[id]
		local stamp = C.ack_stamp(ack)
		if roster.stamps[id] == stamp then continue end
		roster.stamps[id] = stamp
		if ack.status == "unconfirmed" and type(ack.dispatch) == "table" and type(ack.dispatch.watch_until) == "number" then
			local record = record_of(roster, id)
			if record ~= nil and record.window ~= nil then
				local kept = roster.receipt_windows or {}
				kept[record.window] = math.max(kept[record.window] or 0, ack.dispatch.watch_until + C.TIME.list_stale_s)
				roster.receipt_windows = kept
			end
		end
		if absorb(roster, id, ack) then changed = true end
		if source.window == C.HOST_WINDOW and FINAL[ack.status] then require("./lib/questions").shared():forget(id) end
	end
	if unread == nil then
		for id in roster.stamps do
			if not present[id] then roster.stamps[id] = nil end
		end
	end
	for _, record in table.clone(roster.outbox) do
		-- A failed read is not proof of a missing or stalled answer.
		if unread ~= nil and (unread[keys[1]] or (record.window ~= nil and unread[C.window_ack_key(roster.pane, record.window)])) then continue end
		local source = present[record.id]
		local answer = if source ~= nil then source.acks[record.id] else nil
		-- A lost Cancel must release the form's text when the card starts
		-- taking edits again, even if the question has since ended.
		if record.act == "answer" and record.payload ~= nil and record.payload.cancel == true and now - record.at > C.TIME.receipt_timeout_s then
			absorb(roster, record.id, { status = "unconfirmed", gen = roster.ui.gen, at = now, detail = "Cancel was not confirmed" })
			changed = true
			continue
		end
		-- The destination admits a new action only through this deadline.
		-- It may already have acted and lost the ack. A roster reload does
		-- not shorten the window's deadline or prove that it did nothing.
		if record.window ~= nil then
			if answer == nil then
				if now - record.at <= C.TIME.list_stale_s then continue end
			else
				-- A process, a dialog check or a receipt can outlive its window.
				-- Count from its last progress, not from the original tap. A
				-- command can extend its own deadline while the agent works.
				if FINAL[answer.status] or now - (if type(answer.at) == "number" then answer.at else record.at) <= C.TIME.remote_making_s then continue end
				local d = answer.dispatch
				if type(d) == "table" then
					if type(d.deadline) == "number" and now <= d.deadline + C.TIME.list_stale_s then continue end
					-- A receipt omp still holds has no time limit. Its key can
					-- stay unchanged for a whole turn in a live window.
					if answer.status == "queued" and d.receipt ~= nil and d.lost == nil then
						-- Check once per beat. A reload or a sleep can put the
						-- first look ahead of the window's next write.
						local checks = roster.receipt_checks or {}
						roster.receipt_checks = checks
						local last = checks[record.id]
						if last ~= nil and now - last.at < C.TIME.heartbeat_s then continue end
						local ok, beat = pcall(tern.kv.get, C.win_key(record.window))
						local missing = ok and not (type(beat) == "table" and beat.schema == C.SCHEMA and beat.gen == source.gen
							and type(beat.at) == "number" and now - beat.at <= C.TIME.summary_stale_s)
						if missing then
							local read, pause = pcall(tern.kv.get, C.pause_key(record.window))
							missing = read and now > Model.revive_hold(Model.read_pause(pause))
						end
						if not missing or last == nil or not last.missing or now - last.at > 2 * C.TIME.heartbeat_s then
							checks[record.id] = { at = now, missing = missing }
							continue
						end
					end
				end
			end
			local ack: C.Ack = { status = "unconfirmed", gen = roster.ui.gen, at = now }
			if record.act == "send" then
				ack.dispatch = { draft = record.id } :: any
			end
			absorb(roster, record.id, ack)
			if answer ~= nil and answer.status == "making" then
				notice(roster, "Simul cannot confirm the " .. record.act .. ". Check the agent before trying again")
			elseif record.act ~= "send" and record.act ~= "answer" and record.act ~= "recall" and record.act ~= "edit-turn"
				and record.act ~= "read" and record.act ~= "text" then
				notice(roster, "Simul cannot confirm the action. Check the agent before trying again")
			end
			changed = true
		elseif record.gen ~= roster.ui.gen and not present[record.id] and now - record.at > 2 * C.TIME.heartbeat_s then
			local ack: C.Ack = {
				status = "failed",
				gen = roster.ui.gen,
				at = now,
				detail = (if record.act == "recall" then "" else "not sent: ") .. "Simul reloaded",
			}
			-- A start with no answer may have opened its agent: say only that.
			if record.act == "start" or record.act == "resume" then
				ack.detail = "Simul reloaded before the answer came. Look for the "
					.. (if record.act == "start" then "agent" else "session") .. " before you try again.";
				(ack :: any).unknown = true
			end
			-- A queued send's record (adopt_outbox) with no ack left: its window
			-- took the text, so whether it arrived is unknown.
			for _, draft in Route.Field.all(roster.ui) do
				if draft.id ~= record.id and Reply.owns(draft, record.id) then
					ack = { status = "unconfirmed", gen = ack.gen, at = now, dispatch = { draft = record.id } :: any }
				end
			end
			-- A take-back's id is no draft's: `absorb` finds its row.
			if record.act == "recall" or record.act == "start" or record.act == "resume" or record.act == "close" then
				-- The same bookkeeping as for the window's own failure: the
				-- notice, the draft, the answer's card, a start's message.
				absorb(roster, record.id, ack)
			else
				for _, draft in Route.Field.all(roster.ui) do
					if Reply.owns(draft, record.id) then
						require("./lib/v_history").acked(roster.ui, record.id, ack.status)
						Reply.on_ack(draft, { status = ack.status, gen = ack.gen, at = ack.at, detail = ack.detail, dispatch = { draft = record.id } :: any })
					end
				end
				save_now(roster)
			end
			remove_record(roster, record.id)
			changed = true
		end
	end
	if unread ~= nil then
		roster.lost_seen = nil
		return changed
	end
	-- Tern's app can run its own copy of every block beside the daemon's, with
	-- one kv.json (the user's Tern, 2026-11-24, after an update left an outdated
	-- daemon), and each copy writes the whole outbox with its own records. No
	-- window answers a record the stored outbox does not hold: the open card
	-- said `loading the message…` until this copy wrote its outbox again, and
	-- held back every later card's text (one text request at a time). Such a
	-- lost text request goes without a write, and ensure_full asks again: a
	-- write of the outbox, so only when it drops nothing and repeats nothing.
	-- Every record of this copy is a text request or quick action save
	-- with no ack. Only text requests go again; a lost quick action save
	-- returns to its editor. The stored outbox holds no record (none the window
	-- still has to run, none whose ack another copy has not read yet: the
	-- window drops the ack of a record the outbox no longer holds), and it
	-- held that same empty value at every look (every LOOK_MS, no gap over
	-- 2 s) for Kv.GUARD_S: a write of another copy that the other process's
	-- file write undid comes back with that copy's Kv.check within its guard,
	-- and after the guard nothing would bring it back. The check and the
	-- write are not one step: a record the other copy stores between them
	-- still goes (docs/reference/limits.md).
	local ok_box, box = pcall(tern.kv.get, C.out_key(roster.pane))
	local lost = ok_box and #roster.outbox > 0 and not (type(box) == "table" and (type(box.records) ~= "table" or #box.records > 0))
	local text_lost, quick_lost = false, false
	if lost then
		for _, record in roster.outbox do
			if present[record.id] then lost = false; break end
			if record.act == "text" then
				text_lost = true
			elseif record.act == "settings" and record.payload and record.payload.name == "actions" then
				quick_lost = true
			else
				lost = false
				break
			end
		end
	end
	local seen = roster.lost_seen
	local key = if type(box) == "table" then tostring(box.gen) else ""
	if not lost then
		roster.lost_seen = nil
	elseif seen == nil or seen.key ~= key or now - seen.last > 2 then
		roster.lost_seen = { key = key, at = now, last = now }
	elseif now - seen.at >= require("./lib/kv").GUARD_S then
		roster.lost_seen = nil
		if quick_lost then sync_settings(roster, now, nil, true) end
		table.clear(roster.outbox)
		if text_lost then
			warn_once("text-lost", "another copy of this roster wrote over its text request; asking again", if key ~= "" then key else "no outbox")
		end
		changed = true
	else
		seen.last = now
	end
	return changed
end

-- The open card's detail -----------------------------------------------------------------------------

-- At most LIMIT.full_text bytes, cut on a character boundary.
local function cut_text(text: string): (string, boolean)
	local limit = C.LIMIT.full_text
	if #text < limit then
		return text, false
	end
	local at = limit
	while at > 0 do
		local byte = string.byte(text, at + 1)
		if byte == nil or byte < 0x80 or byte >= 0xC0 then
			break
		end
		at -= 1
	end
	return string.sub(text, 1, at), true
end

local function text_request_pending(roster: Roster): boolean
	for _, record in roster.outbox do
		if record.act == "text" then
			return true
		end
	end
	return false
end

-- A failed message read has tries left while TIME.full_retry_s names a wait
-- after it; one is due once that wait has passed.
local function retries_left(failed: { tries: number }): boolean
	return failed.tries <= #C.TIME.full_retry_s
end

local function retry_due(failed: { tries: number, at: number }, now: number): boolean
	return retries_left(failed) and now - failed.at >= C.TIME.full_retry_s[failed.tries]
end

-- Whether the stored outbox holds a record of another copy of this block
-- (Tern's app beside the daemon, `sync_acks`): a retry writes the whole
-- outbox and would drop it, a send among them, so the retry waits.
local function others_stored(roster: Roster): boolean
	local ok, box = pcall(tern.kv.get, C.out_key(roster.pane))
	if not ok or type(box) ~= "table" or type(box.records) ~= "table" then
		return false
	end
	for _, record in box.records do
		if type(record) == "table" and record.gen ~= roster.ui.gen then
			return true
		end
	end
	return false
end

-- Whether the open card shows the agent's whole message: an idle agent's last
-- turn, or the message an agent that waits on a dialog wrote with its question.
local function shows_full(agent: C.Agent): boolean
	return agent.state == "idle" or (agent.state == "waiting_input" and agent.dialog ~= nil)
end

-- Asks the home window for the open card's whole message when the host holds
-- none (one `text` request at a time). Called after the list or the
-- selection changes, never from a render.
local function ensure_full(roster: Roster)
	local ui = roster.ui
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, C.open_pane(ui))
	if agent == nil or not shows_full(agent) or fixture.enabled or local_text(agent.pane, if agent.state == "waiting_input" then agent else nil) ~= nil or stale_now(roster) then
		return
	end
	local full = C.full_of(ui, agent)
	if full == nil and ui.full ~= nil and ui.full.pane == agent.pane then
		-- A new idle spell: the answer is of an older turn.
		ui.full, roster.failed_full = nil, nil
	end
	if full ~= nil and (full.text ~= nil or record_of(roster, full.id) ~= nil) then
		return
	end
	local failed = roster.failed_full
	if failed ~= nil and failed.pane == agent.pane and failed.since == agent.since and (not retry_due(failed, os.time()) or others_stored(roster)) then
		return
	end
	if text_request_pending(roster) then
		return
	end
	-- For a dialog only the newest message counts: one that asked with no text
	-- has none, and an older turn's text is not what it asked with.
	local record = make_action(roster, "text", agent.pane, nil, if agent.state == "waiting_input" then { newest = true } else nil)
	if record ~= nil then
		ui.full = { pane = agent.pane, since = agent.since, id = record.id, head = agent.text, text = nil }
	elseif failed ~= nil and failed.pane == agent.pane and failed.since == agent.since then
		-- A retry the outbox refused (full, or its write failed) waits its
		-- wait again rather than being due at every look.
		failed.at = os.time()
	end
end

local function build_detail(roster: Roster): C.Detail?
	local ui = roster.ui
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, C.open_pane(ui))
	if agent == nil then
		return nil
	end
	local pane = agent.pane
	local text: string? = nil
	local posts: { C.AskPost }? = nil
	local earlier: { C.Reply }?, after: { string }? = nil, nil
	local pending, unavailable, window_cut = false, false, false
	if shows_full(agent) then
		text, posts = local_text(pane, if agent.state == "waiting_input" then agent else nil)
		if fixture.enabled then
			earlier, after = fixture.earlier(pane)
		elseif Transcript.finished(pane) then
			earlier, after = Transcript.earlier(pane)
		end
		if text == nil and not fixture.enabled then
			local full = C.full_of(ui, agent)
			if full ~= nil and full.text ~= nil then
				text, window_cut = full.text, full.cut == true
			elseif roster.failed_full ~= nil and roster.failed_full.pane == pane and roster.failed_full.since == agent.since and not retries_left(roster.failed_full) then
				unavailable = true
			else
				pending = true
			end
		elseif text == nil then
			unavailable = true
		end
	end
	-- A turn you ended by cancelling its ask: the question shows under what
	-- it said (lib/v_cancelled.luau).
	local cancelled: C.CancelledAsk? = nil
	if agent.state == "idle" then
		cancelled = if fixture.enabled then fixture.cancelled(pane) else Transcript.cancelled_ask(pane)
	end
	local cut = false
	if text ~= nil then
		text, cut = cut_text(text)
		cut = cut or window_cut
	end
	local tools = if fixture.enabled then fixture.tools(pane) else Transcript.tools(pane)
	if tools == nil and fixture.enabled and agent.tool ~= nil then
		tools = { agent.tool }
	end
	-- The open ask's form, when it says what the agent's text before it said
	-- (lib/v_ask_posts.luau folds that text then).
	local form = if posts ~= nil then require("./lib/form_answers").source(pane) else nil
	local fed = if fixture.enabled then nil else Transcript.feed(pane, os.time())
	return {
		pane = pane,
		text = text,
		posts = posts,
		form_context = if form ~= nil then require("./lib/form").has_context(form) else nil,
		cut = cut,
		earlier = earlier,
		after = after,
		unavailable = unavailable,
		pending = pending,
		tasks = if fixture.enabled then fixture.tasks(pane) else Transcript.tasks(pane),
		tools = tools,
		say = if fixture.enabled then fixture.say(pane) else Transcript.say(pane),
		subagents = if fixture.enabled then fixture.subagents(pane) elseif roster.subs ~= nil and roster.subs.pane == pane then roster.subs.rows else nil,
		work = if fixture.enabled then fixture.work(pane) else Transcript.work(pane),
		stream = if fixture.enabled then fixture.stream(pane) else Transcript.stream(pane),
		jobs = if fixture.enabled then fixture.jobs(pane) else Transcript.jobs(pane),
		-- From the same feed as `jobs`, also when it lists no subagent.
		subs_cut = if fed ~= nil then Subagents.cut(fed) else nil,
		cancelled = cancelled,
	}
end

-- The open card's message can come after the card asked for it: the host's
-- own read lands after the window's read failed (omp still loaded the
-- session), or a failed read is due again (`retry_due`). Neither changes the
-- list. Returns whether the view must render; `look` then calls
-- `ensure_full`, which sends a due read.
local function full_moved(roster: Roster, now: number): boolean
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, C.open_pane(roster.ui))
	if agent == nil or not shows_full(agent) then
		roster.full_local = nil
		Transcript.wait_for(roster.pane, nil)
		return false
	end
	local key = tostring(agent.pane) .. ":" .. tostring(agent.since)
	local has = local_text(agent.pane, if agent.state == "waiting_input" then agent else nil) ~= nil
	Transcript.wait_for(roster.pane, if has then nil else agent.pane)
	local was = roster.full_local
	roster.full_local = { key = key, has = has }
	if has then
		return was == nil or was.key ~= key or not was.has
	end
	local failed = roster.failed_full
	return failed ~= nil and failed.pane == agent.pane and failed.since == agent.since and retry_due(failed, now)
		and not text_request_pending(roster) and not stale_now(roster) and not others_stored(roster)
end

-- Reading ---------------------------------------------------------------------------------------------

-- Sends each draft held for "interrupt and send", or held as a command omp
-- refuses while it works, once its agent stopped working (defined after
-- `do_send`).
local send_stopped: (roster: Roster) -> boolean

-- One look at the keys. Returns whether the view must render. The list
-- (about 22 KB) is stored only when it changes; its window's summary (a few
-- hundred bytes) names the rev of each roster's list and beats every
-- TIME.heartbeat_s (`Model.beat`). So the summary is read first, the list only
-- when the summary does not name the rev in hand (a new rev, another window
-- half, or a window from before 0.49), and the list's age is the newer of
-- the two `at`s.
local function look(roster: Roster): boolean
	local now = os.time()
	local due = Reply.poll_moves(roster)
	local function heartbeat(list: C.List): (number?, boolean)
		local ok, raw = pcall(tern.kv.get, C.win_key(list.window))
		if not ok then return nil, false end
		local at, matches = Model.beat(list, raw, roster.pane)
		-- A live window can name a newer list that the store cannot read.
		-- Only a matching revision (or a legacy summary) refreshes this one.
		if at ~= nil and not matches and raw.lists ~= nil then return nil, false end
		return at, matches
	end
	local beat: number? = nil
	local current = false
	if roster.list ~= nil then
		beat, current = heartbeat(roster.list)
	end
	-- Read the real lane again when the rewind closes or you leave
	-- scrollback, until a list comes in, even if its revision is unchanged.
	local kept_for = (roster :: any).lane_kept
	if kept_for ~= nil and require("./lib/rewind_card").lane_owner(roster.ui, roster.acted_at) ~= kept_for then
		roster.list_key, current = nil, false
	end
	-- omp's record and a deck's verdicts change with no new list.
	local questions = require("./lib/questions").shared()
	local asked_rev = questions:changed(roster.pane)
	if asked_rev ~= roster.asked_rev then
		roster.asked_rev = asked_rev
		roster.list_key, current = nil, false
	end
	if not current then
		local ok, raw = pcall(require("./lib/store").get, tern, C.list_key(roster.pane))
		if ok and type(raw) == "table" then
			local key = tostring(raw.gen) .. ":" .. tostring(raw.rev)
			if roster.list == nil or key ~= roster.list_key then
				local list = Model.read(raw)
				if list ~= nil then
					questions:fill(list, roster.pane, roster.forms_saved, roster.ui.fields)
					roster.asked_rev = questions:changed(roster.pane)
				end
				-- While the thumb moves, a card that would come into the needs-you
				-- lane keeps its last place (lib/arrival.luau `hold`); the list is
				-- read again at each look until it comes in. A question that moved
				-- comes in at once, so it counts as another list.
				local take, again = list, false
				if list ~= nil then
					take, again = require("./lib/arrival").hold(roster, list, key .. ":" .. tostring(roster.asked_rev))
				end
				if take ~= nil then
					local kept, pane = require("./lib/rewind_card").keep_lane(roster.ui, roster.list, take, roster.acted_at)
					if kept ~= nil then take = kept end
					(roster :: any).lane_kept = pane
				end
				if take ~= nil then
					local asked: { [number]: any } = {}
					for _, agent in take.agents do
						asked[agent.pane] = questions:question(agent.pane)
					end
					roster.asked = asked
					adopt(roster, take, now)
					-- A rejected list can become readable at the same revision.
					roster.list_key = if again then nil else key
					send_stopped(roster)
					due = true
					beat = heartbeat(list :: C.List)
				end
			elseif roster.list ~= nil and type(raw.at) == "number" and raw.at > roster.list.at then
				-- A heartbeat of a window from before 0.49, which beats in the list.
				roster.list.at = raw.at
			end
		end
	end
	local list = roster.list
	if list ~= nil and beat ~= nil and beat > list.at then
		list.at = beat
	end
	-- So do the answers on a card whose pane is missing: kept, they would hold
	-- back an update.
	for _, state in roster.forms do
		if state.missed and list ~= nil then
			local function gone(pane: number): boolean
				return require("./lib/gone").is(roster.absent, list, pane, now, tern)
			end
			if require("./lib/form_answers").sync(roster.forms, list, find_agent, gone, Route.form_ended(roster)) then
				save_now(roster)
				due = true
			end
			break
		end
	end
	-- A form's text can arrive after the last new list: saved answers go back
	-- on it now, before a tap starts an empty store.
	if #roster.forms_saved > 0 and list ~= nil then
		local FormAnswers = require("./lib/form_answers")
		local waiting = #roster.forms_saved
		local function gone(pane: number): boolean
			return require("./lib/gone").is(roster.absent, list, pane, now, tern)
		end
		roster.forms_saved = FormAnswers.restore(roster.forms, roster.forms_saved, list, find_agent, gone, Route.form_ended(roster))
		if #roster.forms_saved < waiting then
			FormAnswers.sync(roster.forms, list, find_agent, gone, Route.form_ended(roster))
			due = true
		end
	end
	if sync_acks(roster, now) then
		due = true
		-- An ack may clear a held command's way (the draft's other send ended,
		-- or the outbox has room again): it goes now, not at the next list.
		send_stopped(roster)
	end
	for pane in Route.Field.settle(roster.ui) do
		roster.rows_seen[pane] = true
		due = true
	end
	-- A stop that does not come gives up on time (`send_stopped`), also while
	-- the list stands still, as for an agent stuck at working.
	for _, draft in roster.ui.drafts do
		if (draft.stopping and draft.stop_at ~= nil and now - draft.stop_at >= C.TIME.stop_wait_s)
			or (draft.resend ~= nil and draft.resend.going ~= nil) then
			-- With the pane missing, only a change draws.
			local shown = list == nil or Model.by_pane(list.agents, draft.pane) ~= nil
			if send_stopped(roster) or shown then due = true end
			break
		end
		-- A hold whose pane is missing ends in time, with no new list.
		if (draft.after_turn or draft.stopping) and list ~= nil and Model.by_pane(list.agents, draft.pane) == nil then
			if send_stopped(roster) then due = true end
			break
		end
	end
	-- A held text whose wait at omp's prompt is due (`send_stopped`): a new
	-- look at omp's feed, with no new list.
	for _, draft in roster.ui.drafts do
		if (draft.stopping or draft.after_turn) and draft.settle_at ~= nil and draft.settle_at > 0 and tern.now() >= draft.settle_at then
			if send_stopped(roster) then due = true end
			break
		end
	end
	-- One notice at a time: the next pane's waits.
	if list ~= nil and (roster.ui.notice == nil or roster.ui.notice.expires <= os.time()) then
		local function gone(pane: number): boolean
			local Moves = require("./lib/moves")
			local ok, raw = pcall(tern.kv.get, Moves.KEY)
			return require("./lib/gone").is(roster.absent, list, pane, now, tern)
				and not (ok and (Moves.read(raw, now))[pane] ~= nil) and not require("./lib/v_cold").pending(roster.ui, pane)
		end
		-- What you typed for a question of an agent that is gone is told of too.
		for _, draft in table.clone(roster.ui.fields or {}) do
			if find_agent(list, draft.pane) == nil and not Reply.in_flight(draft) and gone(draft.pane) and Route.Field.leave(roster.ui, draft.pane) then
				roster.rows_seen[draft.pane] = true
			end
		end
		local words = table.remove(roster.lost_said, 1) or Reply.lost_rows(roster.ui, roster.rows_seen, list, gone)
		if words ~= nil then
			notice(roster, words)
			due = true
		end
	end
	-- A pick that waited on a dialog whose way cleared without a new list or
	-- ack (a draft you cleared, room back in the outbox) goes now.
	if require("./lib/after_dialog").run(roster) then
		due = true
	end
	if full_moved(roster, now) then
		due = true
	end
	if due then
		ensure_full(roster)
	end
	if sync_settings(roster, now) then
		due = true
	end
	-- The probes the open project page shows (lib/v_page.luau), and the
	-- Health and Context layers while on: they read them once a second (the
	-- host looks every two) and ask for the next batch of probes
	-- (lib/health_layers.luau).
	local layers_on: { [string]: boolean } = roster.ui.layers or {}
	local HealthLayers = require("./lib/health_layers")
	local auto = layers_on.health == true or layers_on.context == true
	local probes_wanted = (auto or HealthLayers.pending(roster.ui)) and roster.probes_look ~= now
	if probes_wanted then roster.probes_look = now end
	if (roster.ui.page ~= nil or probes_wanted) and require("./lib/v_page").poll(roster) then
		due = true
	end
	if require("./lib/v_move").poll(roster, function(from: string, to: string, stale_page: boolean)
		SphereView.mode.after_folder_move(roster.ui)
		if stale_page then require("./lib/move_keys").view(roster.ui, roster.view_state, from, to) end
	end, function()
		local ctx = ctx_of(roster)
		return ctx, require("./lib/spheres_editor").view(ctx).reg
	end) then
		due = true
	end
	if probes_wanted then
		HealthLayers.ask(roster.ui, roster.probes, now, auto)
	end
	-- A session being resumed may have run out of time.
	local resumes = roster.ui.resumes
	if resumes ~= nil and next(resumes) ~= nil and advance_resumes(roster, now) then
		due = true
	end
	-- An answered dialog whose list did not move may have waited long enough.
	local answers, checks = roster.ui.answers, roster.ui.checks
	if ((answers ~= nil and next(answers) ~= nil) or (checks ~= nil and next(checks) ~= nil)) and advance_answers(roster, now) then
		check_editing(roster)
		due = true
	end
	-- The open session explorer's sessions: the host half reads their summaries
	-- (lib/past.luau); none while it is closed.
	local sheet = roster.ui.sheet
	Past.ask(roster.pane, if sheet ~= nil and sheet.kind == "sessions" then require("./lib/v_sessions").asked(ctx_of(roster), sheet) else nil)
	local rev = Past.rev()
	if rev ~= roster.past_rev then
		roster.past_rev = rev
		derive_search(roster)
		repair_projects(roster)
		due = true
	end
	-- The layout file's revision too (lib/layout.luau): both only grow, so
	-- their sum moves when either does.
	local layers_rev = Layers.rev() + require("./lib/layout").rev()
	local repos_changed, sphere_file = sync_repo_projects(roster, now)
	local groups_changed = require("./lib/project_spheres").refresh(roster, sphere_file, tern.now())
	local spheres = SphereView.mode.get(roster.ui)
	if spheres and tern.now() >= (spheres.next_check or 0) then
		spheres.next_check = tern.now() + 1500
		due = true
	end
	if repos_changed or groups_changed or layers_rev ~= roster.layers_rev then
		roster.layers_rev = layers_rev
		derive_search(roster)
		if repos_changed or groups_changed then
			want_layers(roster)
			repair_projects(roster)
		end
		due = true
	end
	-- Find's closed sessions (lib/archive.luau): a look that changed the index
	-- derives an open search again.
	local archive_rev = require("./lib/archive").revision()
	if archive_rev ~= (roster :: any).archive_rev then
		(roster :: any).archive_rev = archive_rev
		if Search.active(roster.ui) then
			derive_search(roster)
		end
		-- The cards' older counts and the explorer come from the index too.
		due = true
	end
	if Search.Focus.refresh_folders(roster, tern.now()) then
		refilter(roster, false)
		want_layers(roster)
		due = true
	end
	if roster.out_dirty then
		flush_outbox(roster)
		if not roster.out_dirty then
			require("./lib/jump").wake_window(roster)
		end
	end
	local minute = now // 60
	if minute ~= roster.minute then
		roster.minute = minute
		due = true
	end
	-- The idle lane's closed sessions changed (the host's rev, the marks); the
	-- rows an open fold drew (`ui.closed_drawn`, lib/v_recent_closed.luau) are
	-- seen.
	local RecentClosed = require("./lib/recent_closed")
	local ok_rc, raw_rc = pcall(tern.kv.get, C.RECENT_CLOSED_KEY)
	local marks = RecentClosed.read_marks(tern)
	-- New rows can name folders the map does not hold yet.
	local rows_rev = if ok_rc and type(raw_rc) == "table" then raw_rc.rev else nil
	if rows_rev ~= (roster :: any).rc_rows_rev then
		(roster :: any).rc_rows_rev = rows_rev
		if roster.focus_view ~= nil then derive_search(roster) end
	end
	-- A close cleared here before the host had it (RecentClosed.clear).
	if next(roster.rc_landing) ~= nil then
		local late = RecentClosed.cleared_landings(roster.rc_landing, RecentClosed.rows(raw_rc, marks, now))
		RecentClosed.mark_rows(tern, C.RECENT_CLOSED_CLEARED_KEY, C.RECENT_CLOSED_CLEARED_IDS_KEY, late, now)
	end
	if roster.ui.closed_fold then
		for _, id in roster.ui.closed_drawn or {} do
			if not RecentClosed.seen(marks, id) then
				RecentClosed.mark_rows(tern, C.RECENT_CLOSED_SEEN_KEY, C.RECENT_CLOSED_SEEN_IDS_KEY, roster.ui.closed_drawn, now)
				break
			end
		end
	end
	local rc_key = tostring(if ok_rc and type(raw_rc) == "table" then raw_rc.rev else nil) .. ":" .. marks.key
	if rc_key ~= roster.rc_key then
		roster.rc_key = rc_key
		due = true
	end
	-- Stream durations tick even when the feed has no new content.
	if roster.stream_clock and roster.stream_second ~= now then
		roster.stream_second = now
		due = true
	end
	-- A card's "Loading the question" has run out of time.
	if roster.ui.loading_until ~= nil and roster.ui.loading_until <= now then
		roster.ui.loading_until = nil
		due = true
	end
	local shown = roster.ui.notice
	if shown ~= nil and shown.expires <= now then
		roster.ui.notice = nil
		due = true
	end
	return due
end

-- Stores the open rosters' ids when they changed; closed ones drop out and
-- blocks past the limit are marked (they show a line and stay empty). A roster
-- drops out only when a window reported its pane closed (lib/registry.luau):
-- The user's daemon (29 October, under app 0.9.12) leaves a live roster's block
-- pane out of the host's `tern.pane.list()`, so absence from it says nothing.
-- The windows' reports are read only while some roster's pane is not listed.
-- Each drop and each new set of rosters goes to the log, so a roster that
-- stops getting its list can be traced.
local function publish_blocks()
	local Registry = require("./lib/registry")
	local live: { [number]: boolean } = {}
	for _, info in tern.pane.list() do
		live[info.pane] = true
	end
	local closed: { [number]: number }? = nil
	local ordered: { Roster } = {}
	for pane, roster in rosters do
		local now_live = live[pane] == true
		if closed == nil and not now_live then
			closed = Registry.closed(tern.kv.get)
		end
		local closed_at = if closed ~= nil then closed[pane] else nil
		if Registry.keep(now_live, closed_at, roster.opened_at) then
			table.insert(ordered, roster)
		else
			tern.log.warn("simul roster:", string.format("roster %d left the registry: a window reported it closed at %d (init %d)", pane, closed_at or 0, roster.opened_at))
			rosters[pane] = nil
			Transcript.wait_for(pane, nil)
			roster.pivot_hold = nil
			require("./lib/model_pick").unwatch((roster :: any).mp_api)
			require("./lib/health_layers").close(roster.ui)
			require("./lib/ctx_bar").close(roster.ui)
			require("./lib/new_kit_waiting").close(roster.ui)
			require("./lib/kit_arena").leave(roster.ui)
			Past.want(pane, nil)
			Layers.want(pane, nil)
		end
	end
	table.sort(ordered, function(a: Roster, b: Roster): boolean
		return a.seq < b.seq
	end)
	-- The rosters past the limit are stored too (`excess`), so a window
	-- reports their close as well: only a report drops a roster, and an
	-- excess one left behind would take a served roster's place.
	local panes: { number } = {}
	local extra: { number } = {}
	for i, roster in ordered do
		local excess = i > C.LIMIT.roster_blocks
		if excess ~= roster.excess then
			roster.excess = excess
			pcall(function()
				roster.cx:render()
			end)
		end
		table.insert(if excess then extra else panes, roster.pane)
	end
	table.sort(panes)
	table.sort(extra)
	local signature = table.concat(panes, ",") .. "|" .. table.concat(extra, ",")
	if signature ~= blocks_published then
		blocks_published = signature
		tern.log.warn("simul roster:", "rosters served: " .. (if #panes == 0 then "none" else table.concat(panes, ",")) .. (if #extra > 0 then "; past the limit: " .. table.concat(extra, ",") else ""))
		local list = tern.json.array()
		for _, pane in panes do
			table.insert(list, pane)
		end
		local over = tern.json.array()
		for _, pane in extra do
			table.insert(over, pane)
		end
		require("./lib/kv").set(tern, C.BLOCKS_KEY, { panes = list, excess = over })
	end
end

-- The palette's "Simul settings" writes kv `settings_open` (the window is
-- its one writer) and shows the roster. The first roster there is consumes the
-- request, whether it existed before the command or was opened by it; a request
-- no roster has consumed stays. The host half remembers what it consumed in
-- `settings_open_seen` (its own key). A request older than a minute is stale.
local open_seen: string? = nil
local open_loaded = false

local function consume_settings_open()
	local ok, raw = pcall(tern.kv.get, SETTINGS_OPEN_KEY)
	if not ok or type(raw) ~= "table" or raw.at == nil then
		return
	end
	if not open_loaded then
		open_loaded = true
		local ok_seen, seen = pcall(tern.kv.get, SETTINGS_SEEN_KEY)
		open_seen = if ok_seen and type(seen) == "string" then seen else nil
	end
	local at = tostring(raw.at)
	if at == open_seen then
		return
	end
	local target: Roster? = nil
	for _, roster in rosters do
		if not roster.excess and (target == nil or roster.seq < target.seq) then
			target = roster
		end
	end
	if target == nil then
		return
	end
	open_seen = at
	pcall(require("./lib/kv").set, tern, SETTINGS_SEEN_KEY, at)
	if type(raw.time) == "number" and os.time() - raw.time > 60 then
		return
	end
	local chosen: Roster = target
	if chosen.ui.sheet == nil then
		leave_editor(chosen)
		chosen.ui.sheet = Route.sheet("settings")
		pcall(function()
			chosen.cx:render()
		end)
	end
end

-- Revive --------------------------------------------------------------------------------------------------------
-- Tern drops a window half whose load runs past its budget (500 ms of wall
-- time on a busy Mac) and loads it again only at the next plugin reload, with
-- no retry (Tern 0.9.9; the user's Tern, 2026-11-02 10:22:10 to 10:24:44): its
-- rosters keep their last list, every send says `not updating`, and the bar
-- and the toasts stop. When this host run has watched a roster's list stay
-- stale (Model.revive_next), the block reloads Simul with the Tern CLI
-- the host half publishes (kv `cli`), says so in a toast and writes kv
-- `revive_v1`, so a stale spell gets only a few reloads, further and further
-- apart, and a window half that cannot load is not reloaded in a loop. A
-- reload restarts every plugin and, on a busy Mac, trips the next loads too
-- (2026-11-05: each revive was followed by 3 failed loads), so none runs
-- while the home window's hooks are paused (its pause key, `C.pause_key`):
-- a paused hook stops the list by design and resumes on its own.
local revive_watched: { [number]: number } = {} -- roster pane -> os.time() its list was first seen stale
local revive_beat = os.time() -- the last tick's time: a longer gap (a sleep) restarts the watch
local REVIVE_BEAT_S = 5

local function revive(roster: Roster, record: C.Revive)
	local now = record.at
	require("./lib/kv").set(tern, C.REVIVE_KEY, { schema = C.SCHEMA, at = now, list_at = record.list_at, tries = record.tries })
	local raw = tern.kv.get("cli")
	local cli = if type(raw) == "table" and type(raw.path) == "string" and raw.path ~= "" then raw.path else nil
	if cli == nil then
		warn_once("revive", "the window half stopped writing the list; no Tern CLI to reload the plugin with")
		return
	end
	tern.log.warn("simul roster: the window half stopped writing the list; reloading the plugin", string.format("list %d s old, reload %d", now - record.list_at, record.tries))
	pcall(function()
		roster.cx:toast("info", "Simul stopped updating", "Reloading it")
	end)
	local started, err = pcall(tern.process.run, { cli, "plugin", "reload", tern.plugin.id }, { timeout_ms = 30000 }, function(result: ProcessResult, _cx: any)
		if result.status ~= 0 then
			tern.log.warn("simul roster: the reload failed", result.status, result.stderr)
		end
	end)
	if not started then
		warn_once("revive-run", "cannot run", cli, tostring(err))
	end
end

-- One look per tick at every roster's list age (Model.revive_next).
local function watch_windows()
	local now = os.time()
	local gap = now - revive_beat > REVIVE_BEAT_S
	revive_beat = now
	local due: Roster?, record: C.Revive? = nil, nil
	local last: C.Revive? = nil
	local read = false
	for pane, roster in rosters do
		local list = roster.list
		if gap or roster.excess or list == nil or not Model.stale(list, now) then
			revive_watched[pane] = nil
		elseif revive_watched[pane] == nil then
			revive_watched[pane] = now
		elseif due == nil then
			if not read then
				read, last = true, Model.read_revive(tern.kv.get(C.REVIVE_KEY))
			end
			record = Model.revive_next(list, revive_watched[pane], last, now)
			if record ~= nil then
				-- The pause key is read only when a reload is otherwise due.
				local ok_pause, raw_pause = pcall(tern.kv.get, C.pause_key(list.window))
				local hold = Model.revive_hold(if ok_pause then Model.read_pause(raw_pause) else nil)
				record = Model.revive_next(list, revive_watched[pane], last, now, hold)
				if record == nil then
					warn_once("revive-hold", "the list is stale while the window's hooks are paused; no reload until", hold)
				end
			end
			if record ~= nil then
				due = roster
			end
		end
	end
	for pane in revive_watched do
		if rosters[pane] == nil then
			revive_watched[pane] = nil
		end
	end
	if due ~= nil and record ~= nil then
		revive(due, record)
	end
end

-- The open card's side question (lib/btw.luau): the BTW history beside its
-- agent's session file, read every BTW_EVERY ticks; a finished record is
-- read again only every Btw.AGAIN_S seconds (omp rewrites one while its answer
-- streams, and again when a follow-up is asked in its BTW sheet).
local BTW_EVERY = 4
local btw_cache: { [string]: { record: Btw.Record, at: number } } = {}
local btw_cached = 0

-- The open card's subagents (lib/subagents.luau): every agent its agent
-- started, from the session folder (`task` and eval subagents, their own
-- subagents and `/tan` background agents), listed by one `stat` process per
-- look while the card's agent works, else every SUB_LIST_IDLE_MS (an agent at
-- rest starts no subagent; a background one still shows its change then); the
-- tail of one agent's file per look gives its last tool call and whether its
-- turn ended. The due files take turns: those no tail has read (they show no
-- row until then) and those the listing shows changed since their read (an
-- mtime in whole seconds: a tail taken within a second of the change may have
-- missed its end, so that one is read again). A file that cannot be read waits
-- its turn like the others. Each folder has its own read slot, so one card's
-- reads never hold up another's. Returns whether the rows changed.
local SUB_TAIL_BYTES = 65536
local SUB_LIST_IDLE_MS = 5000
-- Each folder's last listing, so two windows' cards never replace each
-- other's: a bounded map by folder (`Subagents.entry`).
local sub_folders = Subagents.cache(8)
local sub_reading: { [string]: boolean } = {} -- folder -> a tail read runs
-- What the tails read, by the file's full path: its last tool call, whether its
-- turn ended, and the record of its last tail (its mtime then, and when
-- (`os.time()`) it began). One map, bounded, the least recently used out first
-- (lib/subagents.luau): the daemon lives for days.
local sub_cache = Subagents.cache()
local function look_subs(roster: Roster): boolean
	local pane = C.open_pane(roster.ui)
	local agent = if pane ~= nil then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) else nil
	local dir = if pane ~= nil then Transcript.sub_dir(Transcript.session(pane)) else nil
	local before = tern.json.encode(roster.subs or {})
	local feed = if pane ~= nil then Transcript.feed(pane, os.time()) else nil
	if feed ~= nil and pane ~= nil and agent ~= nil and (dir == nil or not Subagents.feed_history(feed)) then
		local rows = Transcript.subagents(pane) or {}
		roster.subs = if #rows > 0 then { pane = pane, rows = rows } else nil
		return tern.json.encode(roster.subs or {}) ~= before
	end
	if pane == nil or agent == nil or dir == nil then
		roster.subs = nil
		return before ~= "[]" and before ~= "{}"
	end
	local here = dir :: string
	local ms = tern.now()
	local folder = Subagents.entry(sub_folders, here)
	if not folder.listing and (agent.state == "working" or folder.listed_at == nil or ms - folder.listed_at >= SUB_LIST_IDLE_MS) then
		folder.listing = true
		folder.listed_at = ms
		local now = os.time()
		local since = Subagents.since(Transcript.turn_start(pane), agent.state == "working", now)
		local started = pcall(tern.process.run, Subagents.argv(here, since, now), { timeout_ms = 2000 }, function(result: ProcessResult, _cx: any)
			folder.listing = false
			if result.status == 0 then
				folder.files = Subagents.parse_stat(result.stdout, here)
			end
		end)
		if not started then
			folder.listing = false
		end
	end
	local listed = folder.files or {}
	local tasks: { [string]: string } = {}
	for _, sub in Transcript.subagents(pane) or {} do
		if sub.task ~= nil then
			tasks[sub.name] = sub.task
		end
	end
	local reads: { [string]: Subagents.Entry } = {}
	for path in listed do
		local held = Subagents.lookup(sub_cache, here .. "/" .. path)
		if held ~= nil then
			reads[path] = held
		end
	end
	local rows, due = Subagents.rows({
		files = listed,
		now = os.time(),
		started = Transcript.turn_start(pane),
		working = agent.state == "working",
		tasks = tasks,
		tans = Transcript.tan_paths(pane, here),
		reads = reads,
	})
	local fed: { [string]: boolean } = {}
	if feed ~= nil then
		for _, sub in feed.subagents do
			if sub.path ~= nil then
				fed[sub.path] = true
			end
		end
		rows = Subagents.merge_feed(feed, rows, listed)
	end
	roster.subs = if #rows > 0 then { pane = pane, rows = rows } else nil
	-- One tail per look, in turn, among the due files the feed does not cover.
	local reading: { { path: string, mtime: number } } = {}
	for _, file in due do
		if not fed[file.path] then
			table.insert(reading, { path = here .. "/" .. file.path, mtime = file.mtime })
		end
	end
	if #reading > 0 and not sub_reading[here] then
		-- Its own turn: two windows that read in the same looks each go round.
		local turn = (roster.sub_turn or 0) + 1
		roster.sub_turn = turn
		local pick = reading[(turn - 1) % #reading + 1]
		local path = pick.path
		sub_reading[here] = true
		Subagents.entry(sub_cache, path).tailed = { mtime = pick.mtime, at = os.time() }
		local started = pcall(tern.process.run, { "/usr/bin/tail", "-c", tostring(SUB_TAIL_BYTES), path }, { timeout_ms = 2000 }, function(result: ProcessResult, _cx: any)
			sub_reading[here] = nil
			if result.status ~= 0 then
				Subagents.read_failed(sub_cache, path)
				return
			end
			local entries: { any } = {}
			for line in string.gmatch(result.stdout, "[^\n]+") do
				-- Its replies, what it was given since (a prompt, a message, a
				-- job's result: a session reopened after its exit runs) and
				-- omp's `session_exit` once it closed the session.
				if string.find(line, '"role":"assistant"', 1, true) or string.find(line, '"role":"user"', 1, true)
					or string.find(line, '"type":"custom_message"', 1, true) or string.find(line, '"customType":"session_exit"', 1, true) then
					local ok, value = pcall(tern.json.decode, line)
					if ok then
						table.insert(entries, value)
					end
				end
			end
			local tool, done, end_at = Transcript.last_tool(entries)
			local held = Subagents.entry(sub_cache, path)
			if tool ~= nil then
				held.tool = tool
			end
			held.ended = done or nil
			held.end_at = end_at
			held.read = true
		end)
		if not started then
			sub_reading[here] = nil
			Subagents.read_failed(sub_cache, path)
		end
	end
	return tern.json.encode(roster.subs or {}) ~= before
end

local function look_btw(roster: Roster): boolean
	local ui = roster.ui
	local pane = C.open_pane(ui)
	-- A fixture agent's side questions sit beside its stand-in session file.
	local session = if pane ~= nil then (if fixture.enabled then fixture.session(pane) else Transcript.session(pane)) else nil
	local dir = Btw.dir(session)
	local before = roster.btw
	local records: { Btw.Record } = {}
	if dir ~= nil then
		local ok, names = pcall(tern.fs.list, dir)
		if ok and type(names) == "table" then
			for _, name in Btw.newest_names(names) do
				local path = dir .. "/" .. name
				local cached = btw_cache[path]
				local now = os.time()
				if cached == nil or Btw.running(cached.record) or now - cached.at >= Btw.AGAIN_S then
					local read_ok, text = pcall(tern.fs.read, path, Btw.MAX_BYTES)
					local decoded_ok, raw = false, nil
					if read_ok and type(text) == "string" then
						decoded_ok, raw = pcall(tern.json.decode, text)
					end
					local record = if decoded_ok then Btw.from(raw) else nil
					if record ~= nil then
						if btw_cache[path] == nil then
							btw_cached += 1
						end
						cached = { record = record, at = now }
						btw_cache[path] = cached
					end
				end
				if cached ~= nil then
					table.insert(records, cached.record)
				end
			end
		end
	end
	if btw_cached > 400 then
		btw_cache, btw_cached = {}, 0
	end
	local pick = Btw.pick(records, ui.btw_dismissed, os.time())
	roster.btw = if pick ~= nil and pane ~= nil then { pane = pane, record = pick } else nil
	local after = roster.btw
	if before == nil or after == nil then
		return before ~= after
	end
	local a, b = before.record, after.record
	return before.pane ~= after.pane or a.id ~= b.id or a.question ~= b.question or a.status ~= b.status or a.answer ~= b.answer
end

local function tick()
	-- Armed first, so an error below never stops the loop.
	tern.timer(LOOK_MS, tick)
	ticks += 1
	-- A kv write that the other process's write undid goes out again (lib/kv.luau).
	local ok_kv, wrote = pcall(require("./lib/kv").check, tern)
	if ok_kv and #wrote > 0 then
		tern.log.warn("simul roster: a kv write was lost; written again", table.concat(wrote, ", "))
	end
	if ticks % PANES_EVERY == 0 then
		local ok, err = pcall(publish_blocks)
		if not ok then
			warn_once("publish", "cannot list the rosters", tostring(err))
		end
	end
	local ok_open, err_open = pcall(consume_settings_open)
	if not ok_open then
		warn_once("settings_open", "cannot read the settings request", tostring(err_open))
	end
	-- Hyper+A's request (lib/queue_open.luau): a roster the command has just
	-- opened missed its event.
	local ok_queue, err_queue = pcall(require("./lib/queue_open").consume)
	if not ok_queue then
		warn_once("queue_open", "cannot read the queue request", tostring(err_queue))
	end
	-- A quote that waits for its agent to reach the list (lib/quote.luau).
	local ok_quote, err_quote = pcall(require("./lib/quote").consume)
	if not ok_quote then
		warn_once("quote", "cannot place the quote", tostring(err_quote))
	end
	-- The runs the windows report and your own commands (lib/run_layer.luau),
	-- once a second.
	local runs_due = false
	local update_completion: string? = nil
	if ticks % 4 == 0 then
		local ok_runs, due_runs = pcall(require("./lib/run_layer").look)
		if not ok_runs then warn_once("runs", "cannot read the runs", tostring(due_runs)) end
		runs_due = ok_runs and due_runs == true
		if runs_due then Projects.runs_changed() end
		-- Keep the update guard live until its busy marker clears, even
		-- after the last roster closes.
		local any_roster = next(rosters)
		local guard, now = require("./lib/update_auto"), os.time()
		local ok_busy, idle = true, false
		if tern.runtime.os ~= "ios" and (any_roster ~= nil or tern.fs.exists(tern.plugin.data .. guard.BUSY_MARKER)) then
			local busy = guard.holds(rosters, Reply.typed, SphereView.mode.get)
			ok_busy, idle = pcall(guard.publish_busy, tern, now, busy)
			if not ok_busy then warn_once("update_busy", "cannot report whether Simul is busy", tostring(idle)) end
		end
		-- Check for updates and show their progress while a roster is open.
		if any_roster ~= nil then
			local first = rosters[any_roster]
			local enabled, auto = first.settings.update_check ~= false, first.settings.update_auto == true
			local update = require("./lib/update")
			local ok_update, update_due, completion, auto_version = pcall(update.tick, tern, now, enabled, auto, not ok_busy or idle ~= true)
			if not ok_update then
				warn_once("update", "cannot check for updates", tostring(update_due))
			else
				runs_due = runs_due or update_due == true
				update_completion = completion
				if auto_version ~= nil then
					local saved = true
					for _, open in rosters do
						if not open.excess and not save_now(open) then saved = false; break end
					end
					if saved then
						local ok_start, started = pcall(function()
							if not guard.shared_idle(tern, os.time()) then return false end
							local settings = tern.kv.get(SETTINGS_KEY)
							if type(settings) ~= "table" or settings.update_check == false or settings.update_auto ~= true then
								return false
							end
							local handled = update.act(tern, "update-auto", now, auto_version)
							return handled
						end)
						if not ok_start then warn_once("update_auto", "cannot start the automatic update", tostring(started)) end
						runs_due = runs_due or (ok_start and started == true)
					else
						warn_once("update_save", "cannot save the open Simul views before the automatic update")
					end
				end
			end
		end
	end
	for _, roster in rosters do
		if not roster.excess then
			if update_completion ~= nil then notice(roster, update_completion) end
			local ok, due = pcall(look, roster)
			local asked = false
			local back_ok, back_err = pcall(require("./lib/way_back").look, tern, roster, os.time(), warn_once)
			if not back_ok then
				warn_once("way_back", "cannot bring the phone back", tostring(back_err))
			end
			if ticks % BTW_EVERY == 0 then
				local btw_ok, btw_due = pcall(look_btw, roster)
				if not btw_ok then
					warn_once("btw", "cannot read the side questions", tostring(btw_due))
				else
					asked = btw_due == true
				end
				local subs_ok, subs_due = pcall(look_subs, roster)
				if not subs_ok then
					warn_once("subs", "cannot read the subagents", tostring(subs_due))
				elseif subs_due == true then
					asked = true
				end
			end
			-- The inbox's offer changed: a new offer on a reply comes into view.
			local Offer = require("./lib/inbox_offer")
			if Offer.poll(roster.ui) then
				asked = true
				local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, Offer.reveal_pane(roster.ui))
				if agent ~= nil then queue_frame(roster, { card_path(roster, agent) .. ".reply" }, nil, "nearest") end
			end
			local flash = roster.scroll_flash
			if flash ~= nil and tern.now() >= flash.until_ms then
				roster.scroll_flash = nil
				asked = true
			end
			if roster.run_hold then
				repair_projects(roster)
				if not roster.run_hold then asked = true end
			end
			-- End caret follow even if nothing else needs a render after typing.
			local scroll = roster.composer_scroll
			if scroll ~= nil and scroll.until_ms ~= nil and tern.now() >= scroll.until_ms then
				asked = true
			end
			if not ok then
				warn_once("look", "cannot read the roster", tostring(due))
			end
			if ok and due then
				-- omp's tab follows the open card's form tab (lib/drawer.luau).
				pcall(require("./lib/drawer").after, roster)
			end
			if (ok and due) or asked or runs_due then
				pcall(function()
					roster.cx:render()
				end)
			end
		end
	end
	local ok_watch, err_watch = pcall(watch_windows)
	if not ok_watch then
		warn_once("revive-watch", "cannot watch the lists' age", tostring(err_watch))
	end
end

-- Acts --------------------------------------------------------------------------------------------------------

local function step_card(roster: Roster, step: number)
	local ui = roster.ui
	if ui.view == "projects" then
		-- Use the current reading order, including while a pivot holds its old body.
		local order = project_order(roster)
		if #order == 0 then
			return
		end
		local at: number? = nil
		for i, entry in order do
			if (ui.cursor_file ~= nil and entry.file == ui.cursor_file) or (ui.cursor_file == nil and entry.pane ~= nil and entry.pane == ui.cursor.projects) then
				at = i
			end
		end
		local entry = order[if at == nil then (if step > 0 then 1 else #order) else math.clamp(at + step, 1, #order)]
		if entry.file ~= nil then
			select_file(roster, entry.file)
		elseif entry.pane ~= nil then
			select_pane(roster, entry.pane)
		end
		return
	end
	local current = ui.cursor[ui.lane]
	local panes = Route.standing(roster, ui.lane)
	if C.on_closed(ui) then
		-- From the idle lane's line of closed sessions: up to the last card.
		if step < 0 and #panes > 0 then select_pane(roster, panes[#panes]) end
		return
	end
	local at = if current ~= nil then table.find(panes, current) else nil
	if step > 0 and (at == #panes or #panes == 0) and require("./lib/v_recent_closed").select(ctx_of(roster), roster, leave_editor, queue_frame) then return end
	if #panes == 0 then
		return
	end
	-- From a card that folds out, the keys go on from its place.
	local place = if at == nil and current ~= nil then table.find(roster.order[ui.lane], current) else nil
	if place ~= nil then
		at = if step > 0 then 0 else 1
		for i = 1, place do
			if roster.leaving_at[roster.order[ui.lane][i]] == nil then at = (at :: number) + 1 end
		end
	end
	local to = if at == nil then (if step > 0 then 1 else #panes) else math.clamp(at + step, 1, #panes)
	select_pane(roster, panes[to])
end

-- The next lane with agents in that direction, or the idle lane's line of
-- closed sessions.
local function step_lane(roster: Roster, step: number)
	local ui = roster.ui
	local at = table.find(C.LANES, ui.lane) or 1
	local to = at + step
	while to >= 1 and to <= #C.LANES do
		local lane = C.LANES[to]
		local panes = Route.standing(roster, lane)
		if #panes == 0 and lane == "idle" then
			local was = ui.lane
			ui.lane = "idle"
			if require("./lib/v_recent_closed").select(ctx_of(roster), roster, leave_editor, queue_frame) then return end
			ui.lane = was
		end
		if #panes > 0 then
			local pane = ui.cursor[lane]
			if pane == nil or not contains(panes, pane) then
				pane = panes[1]
			end
			ui.lane = lane
			select_pane(roster, pane, nil)
			return
		end
		to += step
	end
end

-- A tap on a lane's tab (the phone) or header: the lane's card opens in its
-- place, as a tapped card does (the carousel), after the tab comes into sight.
local function set_lane(roster: Roster, lane: string)
	if not LANE_SET[lane] then
		return
	end
	local ui = roster.ui
	ui.lane = lane :: C.Lane
	local panes = Route.standing(roster, lane)
	local pane = ui.cursor[lane]
	if pane == nil or not contains(panes, pane) then
		pane = panes[1]
		set_cursor(ui, lane, pane)
	end
	if pane ~= nil then
		select_pane(roster, pane, "start")
	else
		-- Nothing stands here yet. Do not leave another lane's card open
		-- when a failed send or the next list restores this lane's cursor.
		ui.open, ui.open_in_projects = nil, nil
		Route.Crew.sync(ui, nil)
		leave_editor(roster)
	end
end

local function set_view(roster: Roster, view: C.View, selecting: boolean?)
	local ui = roster.ui
	if ui.view == view then
		-- A project page opened from Agents would cover the card you go to.
		if view == "agents" then ui.page = nil end
		return
	end
	Carousel.cancel(roster.carousel, roster.frame.reveals)
	if view == "agents" and (ui :: any).arena_kit then require("./lib/kit_arena").leave(ui, true) end
	leave_editor(roster)
	ui.page = nil
	local pane = Route.selected_pane(ui)
	ui.view = view
	require("./lib/cursor_mark").hide(ui)
	ui.cursor_file = nil
	if view == "projects" then
		roster.line_chosen = nil
		-- Cards by layer have no agent lines. Keep the agent left in Agents
		-- as the cursor for cards by project.
		local order = project_order(roster)
		local found = Projects.pivot(ctx_of(roster)) == "layer" and pane ~= nil
		for _, entry in order do
			if pane ~= nil and entry.pane == pane then
				found = true
			end
		end
		set_cursor(ui, "projects", if found then pane else (if order[1] ~= nil then order[1].pane else nil))
	else
		-- The mark of a card opened in place counts in Projects only: here it
		-- is the open card, which moves with its agent and takes your keys.
		ui.open_in_projects = nil
		-- A crew has one card here: a member opened or selected there is that
		-- card, on the member's tab.
		local shown = Search.current(roster, os.time())
		local agents = if shown ~= nil then shown.agents else nil
		local opened = Model.by_pane(agents, ui.open)
		if opened ~= nil and opened.crew ~= nil and opened.crew ~= opened.pane and Model.by_pane(agents, opened.crew) ~= nil then
			Route.Crew.choose(ui, shown, opened.crew, opened.pane)
		end
		local agent = Model.by_pane(agents, ui.cursor.projects)
		local card = agent
		if agent == nil then
			-- One a sphere hides stays the selection, by its own row.
			card = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, ui.cursor.projects)
		elseif agent.crew ~= nil and agent.crew ~= agent.pane then
			local lead = Model.by_pane(agents, agent.crew)
			if lead ~= nil then
				card = lead
				-- Its tab, when you selected the line; not one the view put the
				-- cursor on.
				if roster.line_chosen == agent.pane then
					local picks = ui.crew_pick or {}
					picks[lead.pane] = agent.pane
					ui.crew_pick = picks
				end
			end
		end
		if card ~= nil then
			ui.lane = card.lane
			ui.cursor[card.lane] = card.pane
		end
		Route.Crew.sync(ui, shown)
		keep_open_selected(roster, shown)
		-- The open card takes your keys, so its lane shows, also when the
		-- Projects cursor was on an agent of another lane.
		local card = Model.by_pane(agents, ui.open)
		if card ~= nil and contains(roster.order[card.lane], card.pane) then
			ui.lane = card.lane
			if not selecting then place_open(roster) end
			return
		end
	end
	-- When Focus hides the open card, show the visible cursor instead.
	-- A row opening another card supplies its own placement.
	if not selecting then queue_frame(roster, reveal_paths(roster), nil, nil, nil, true) end
end

local function open_confirm(roster: Roster, kind: C.SheetKind, pane: number?)
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	if agent == nil then
		notice(roster, "That agent is gone")
		return
	end
	local sheet = Route.sheet(kind, agent.pane)
	local extra = Route.extra(sheet)
	local identity = Route.identity(agent)
	extra.identity, extra.title = identity, agent.title
	if kind == "close" and identity.parked_file ~= nil then
		identity.review, extra.stops = require("./lib/actions").close_review(tern, identity.parked_file, agent.pane, os.time())
	end
	require("./lib/new_kept").keep(roster)
	roster.ui.sheet = sheet
end

-- A background agent's sheet (C.Background): `bring` it here, or `close` it.
-- The row is frozen in the sheet, as a confirmation freezes an agent's
-- identity: its window and session file go with the action.
local function open_background(roster: Roster, kind: C.SheetKind, pane: number?)
	local row: C.Background? = nil
	for _, found in (if roster.list ~= nil then roster.list.background else nil) or {} do
		if found.pane == pane then
			row = found
		end
	end
	if row == nil then
		notice(roster, "That agent is gone")
		return
	end
	leave_editor(roster)
	local sheet = Route.sheet(kind, row.pane)
	local extra = Route.extra(sheet)
	extra.title, extra.background = row.title, row
	extra.review, extra.stops = require("./lib/actions").close_review(tern, row.file, row.pane, os.time())
	require("./lib/new_kept").keep(roster)
	roster.ui.sheet = sheet
end

-- The directory of the selected agent or the projects view's past session.
local function selection_cwd(roster: Roster): string?
	local ctx = ctx_of(roster)
	if roster.ui.view == "projects" then
		return Route.cursor_cwd(ctx)
	end
	local agent = Route.selected(ctx)
	return if agent ~= nil and agent.cwd ~= "" then agent.cwd else nil
end

-- Past sessions --------------------------------------------------------------------------------------

-- A past session on a card's lines (claims left out), with its directory; else
-- a closed session find showed (lib/archive.luau), in the folder it ran in.
local function past_session(file: string): (C.PastSession?, string?)
	for cwd, sessions in Past.view(os.time()) do
		for _, session in sessions do
			if session.file == file then
				return session, cwd
			end
		end
	end
	local entry = require("./lib/archive").lookup(file)
	if entry ~= nil and entry.cwd ~= "" then
		return { file = entry.file, title = entry.title, at = entry.at }, entry.cwd
	end
	-- A closed session of the idle lane's fold (lib/recent_closed.luau).
	local ok_rows, raw_rows = pcall(tern.kv.get, C.RECENT_CLOSED_KEY)
	local recent = require("./lib/recent_closed").lookup(if ok_rows then raw_rows else nil, file, os.time())
	if recent ~= nil and recent.cwd ~= "" then
		return { file = recent.file, title = recent.title, at = recent.at }, recent.cwd
	end
	return nil, nil
end

-- Resumes a past session (a tap on its line, ⏎ on it): the window opens omp on
-- it in a new tab of the project's session (`resume`), and its card shows a
-- line with a spinner at the top until the agent is listed. The session is
-- claimed, so it leaves the card's last line at once and a second tap cannot
-- resume it twice. The cursor on it moves to the line that takes its place.
-- Whether the resume went to the window (false: nothing was asked).
local function resume_session(roster: Roster, file: string?, text: string?): boolean
	local ui = roster.ui
	if file == nil or file == "" then
		return false
	end
	local resumes = ui.resumes or {}
	ui.resumes = resumes
	-- A resume another Simul pane sent for it holds its claim (Past.claim).
	if resumes[file] ~= nil or Past.claimed(file, os.time()) then
		return false
	end
	local session, cwd = past_session(file)
	-- A close of this roster that the host's rows do not have yet
	-- (lib/recent_closed.luau, landings).
	local landing = if session == nil then require("./lib/recent_closed").landing(roster.rc_landing, file) else nil
	if landing ~= nil and landing.cwd ~= "" then
		session, cwd = { file = landing.file, title = landing.title, at = landing.at }, landing.cwd
	end
	if session == nil or cwd == nil then
		return false
	end
	local record = make_action(roster, "resume", nil, nil, { cwd = cwd, file = file, text = text })
	if record == nil then
		return false
	end
	local now = os.time()
	resumes[file] = { file = file, cwd = cwd, title = session.title, id = record.id, pane = nil, at = now }
	if ui.cursor_file == file then
		local sessions = Past.view(now)[cwd] or {}
		local next_file: string? = nil
		for i, other in sessions do
			if other.file == file then
				local after = sessions[i + 1] or sessions[i - 1]
				next_file = if after ~= nil then after.file else nil
			end
		end
		ui.cursor_file = next_file
	end
	Past.claim(file, now + C.TIME.past_claim_s)
	return true
end

-- Folds a project card to its header, or unfolds it (a tap on the header,
-- `fold=p:<project name>`; user, 2026-11-02: "I'd also like to collapse a
-- project card by tapping its header"). Its lines leave the screen and j/k
-- (Projects.order): a cursor on one goes to the next line below the card,
-- else the one above, and an agent's card open in place in it closes.
local function toggle_fold(roster: Roster, value: string?)
	local ui = roster.ui
	local name = string.match(value or "", "^p:(.*)$")
	if name == nil or roster.list == nil then
		return
	end
	local set = ui.folded or {}
	ui.folded = set
	if set[name] then
		set[name] = nil
		if ui.view == "projects" then project_order(roster) end
		return
	end
	local index: number? = nil
	local ctx = ctx_of(roster)
	for i, project in Model.projects(ctx.list :: C.List, ctx.now, ctx.repo_projects) do
		if project.name == name then
			index = i
		end
	end
	if index == nil then
		return
	end
	local order = Projects.order(ctx)
	local at: number? = nil
	for i, entry in order do
		if entry.box == index and entry.pane ~= nil and entry.pane == ui.open and ui.open_in_projects == true then
			ui.open, ui.open_in_projects = nil, nil
		end
		if (ui.cursor_file ~= nil and entry.file == ui.cursor_file) or (ui.cursor_file == nil and entry.pane ~= nil and entry.pane == ui.cursor.projects) then
			at = i
		end
	end
	if at ~= nil and order[at].box == index then
		local pick: Projects.Entry? = nil
		for i = at + 1, #order do
			if order[i].box ~= index then
				pick = order[i]
				break
			end
		end
		if pick == nil then
			for i = at - 1, 1, -1 do
				if order[i].box ~= index then
					pick = order[i]
					break
				end
			end
		end
		ui.cursor_file = if pick ~= nil then pick.file else nil
		set_cursor(ui, "projects", if pick ~= nil then pick.pane else nil)
	end
	set[name] = true
end

-- Opens the session explorer of a card's directory (its `N older ›` button,
-- `older=<directory>`; `o` for the cursor's card), on the cursor's session
-- when it is one of the directory's (lib/v_sessions.luau).
local function open_explorer(roster: Roster, value: string?)
	local cwd = if value ~= nil and value ~= "" then value else selection_cwd(roster)
	if cwd == nil or cwd == "" then
		return
	end
	leave_editor(roster)
	require("./lib/new_kept").keep(roster)
	roster.ui.sheet = require("./lib/v_sessions").open(ctx_of(roster), cwd)
	queue_frame(roster, { require("./lib/v_sessions").row_path(roster.ui.sheet.sel) }, nil)
end

-- Whether a search text is a message (lib/new_kept.luau `keep`).
require("./lib/new_kept").carrying = function(roster: Roster, text: string): boolean return New.carrying(ctx_of(roster), text) end

-- Saves the quick action being edited (defined with the quick actions below).
local commit_quick: (Roster) -> boolean

-- `brief` (a new agent): the message the form starts with; nothing is sent.
local function open_sheet(roster: Roster, kind: C.SheetKind, value: string?, brief: string?)
	local ui = roster.ui
	-- A sheet opened while a new-agent form slides away: that form puts
	-- nothing back (`leave_new`).
	if ui.leaving ~= nil then Route.extra(ui.leaving).origin = nil end
	-- What the new-agent form closes, to put back when it leaves.
	local origin = if kind == "new" then New.origin(ui) else nil
	-- A sheet replaces any open popover (lib/pop.luau); a project page keeps
	-- its appearance menu under it.
	require("./lib/pop").close_all(ui, true)
	-- A settings sheet that another sheet replaces saves its open field
	-- (lib/v_sheets.luau `leave`).
	if ui.sheet ~= nil and ui.sheet.kind == "settings" then
		local missed = Sheets.leave(ctx_of(roster), ui.sheet, (roster :: any).mp_api, function() return commit_quick(roster) end)
		if missed ~= nil then notice(roster, missed) end
	end
	require("./lib/new_kept").keep(roster)
	leave_editor(roster)
	if kind == "new" then
		ui.page = nil
		local direct = value ~= nil and value ~= ""
		local ctx = ctx_of(roster)
		-- The page's project by its folder: a project of the same name in
		-- another Focus is not it (lib/new_agent.luau `restore`).
		if origin ~= nil and origin.page ~= nil then
			local project = require("./lib/v_page").project(ctx, origin.page.name)
			origin.page_cwd = if project ~= nil then project.cwd else nil
		end
		ctx.past = (roster :: any).focus_past or Past.view(ctx.now)
		local ok_roles, roles = pcall(tern.kv.get, "model_roles")
		ctx.model_roles = if ok_roles and type(roles) == "table" then roles else nil
		local ok_cycle, cycle = pcall(tern.kv.get, "model_cycle")
		ctx.model_cycle = require("./lib/model_role").order(if ok_cycle then cycle else nil)
		local ok_keys, keys = pcall(tern.kv.get, "omp_keys")
		ctx.omp_keys = if ok_keys and type(keys) == "table" then keys else nil
		-- The projects view's cursor is a project you chose to look at, so it
		-- leads step 1. The agents view's selection is an agent you read, not
		-- where new work goes: the list keeps its own order there (a replay
		-- of the user's sessions, 2026-11-24: the newest running session's
		-- project was the next start's 29 % of the time, the most started 41 %).
		local cursor = if direct or ui.view ~= "projects" then nil else Route.cursor_cwd(ctx)
		local seed = if direct then value elseif cursor ~= nil then New.listed_cwd(ctx, cursor) else nil
		local sheet = New.create(ctx, seed, direct, brief)
		-- A message that a closed form kept comes back, unless this form opens
		-- with a draft of its own.
		if brief == nil then
			local Kept = require("./lib/new_kept")
			local kept = Kept.take(ui, if direct then value else nil)
			if kept ~= nil then Kept.fill(sheet, kept) end
		else
			(sheet :: any).brief = true
		end
		-- Where a new project goes: the new projects folder setting, else
		-- SIMUL_ROOTS' first folder, else `~`; a sandbox's is its own
		-- folder under /tmp, so no fixture run makes a real folder.
		Route.extra(sheet).root = require("./lib/new_folder").root(
			roster.settings.project_root,
			tern.getenv("SIMUL_ROOTS"),
			if fixture.enabled then (tern.getenv("SIMUL_FIXTURE_NEW_ROOT") or require("./lib/new_folder").FIXTURE_ROOT) else nil
		)
		-- On a narrow screen step 1's search is the one row's field
		-- (lib/v_row.luau `row`); resize moves it.
		local extra = Route.extra(sheet)
		extra.row = C.narrow(ui.settings_cols, ui.settings_rows)
		ui.sheet = sheet
		extra.origin = origin
		-- Esc then n can replace a list still sliding out. Never reuse its offset.
		ui.new_list_id = (ui.new_list_id or 0) + 1
		ui.leaving = nil
		-- The roster stays drawn under the rising form until the rise is over
		-- (lib/v_new.luau `has_form`), but not a project page, which the form
		-- closes for good.
		ui.opening = nil
		if origin == nil or origin.page == nil then
			ui.opening = sheet
			tern.timer(C.TIME.open_ms, function()
				if ui.opening == sheet then
					ui.opening = nil
					pcall(function()
						roster.cx:render()
					end)
				end
			end)
		end
		if extra.step == 2 then
			-- The tapped plus raises the keyboard; move to the shared field
			-- before hiding the roster that held the plus.
			queue_frame(roster, nil, Sheets.field_path(sheet))
		else
			-- The launcher is a button: on a touch screen the keyboard stays
			-- down until a tap on the search. In the row, ＋ is the search's
			-- own field, so its tap raised the keyboard there (and `n` reaches
			-- it too). On the Mac a letter goes to the search anyway, so it
			-- has the typing from the start and shows it (0.159.2: the empty
			-- search had no active edge or caret). On the phone the list
			-- itself sticks to the first card until you scroll (NewView.form).
			if extra.row or not ui.return_touch then
				extra.searching = true
			end
			queue_frame(roster, nil, if extra.searching then Sheets.field_path(sheet) else "main.app")
		end
	elseif kind == "restart" then
		-- The review lists and sends the targets of this moment, however the
		-- list changes while the sheet is open. A pane (a card menu's restart)
		-- makes the review for that agent alone.
		local pane = tonumber(value)
		local sheet = Route.sheet("restart", pane)
		Route.extra(sheet).targets = Route.targets(Search.current(roster, os.time()), pane)
		ui.sheet = sheet
	else
		ui.sheet = Route.sheet(kind)
		if kind == "settings" then
			-- omp's model catalogue loads while the sheet opens (lib/model_pick.luau).
			require("./lib/model_pick").prefetch((roster :: any).mp_api, os.time(), ui.sheet)
		end
	end
end

local function close_sheet(roster: Roster)
	local sheet = roster.ui.sheet
	require("./lib/new_kept").keep(roster)
	if sheet ~= nil and sheet.kind == "new" then
		leave_new(roster)
		return
	end
	-- An open field saves what was typed (lib/v_sheets.luau `leave`); what
	-- cannot be saved stays as its draft, and the notice says why.
	if sheet ~= nil and sheet.kind == "settings" then
		local missed = Sheets.leave(ctx_of(roster), sheet, (roster :: any).mp_api, function() return commit_quick(roster) end)
		if missed ~= nil then notice(roster, missed) end
	end
	queue_frame(roster, nil, "main.app")
	roster.ui.sheet = nil
end

-- A text field of a sheet gets the focus.
local function focus_field(roster: Roster, sheet: C.Sheet, field: string?)
	Route.extra(sheet).field = field
	local path = if field ~= nil then Sheets.field_path(sheet) else nil
	-- The field is revealed inside the sheet's scroller, then focused.
	queue_frame(roster, if path ~= nil then { path } else nil, path or "main.app")
end

local function text_buf(text: string): any
	return { text = text, cursor = utf8.len(text) or #text }
end

-- Saves the quick actions for every window; they show at once and stay until
-- the window's value agrees.
-- `quiet`: the caller shows why at the field (commit_quick), so no notice;
-- the second value says why it failed.
-- `row`: the one row that the save removes or puts back. The window keeps
-- the data of the others, also when two look the same.
local function save_actions(roster: Roster, list: { C.QuickAction }, quiet: boolean?, typed: any?, change: any?, row: C.ActionChange?): (boolean, string?)
	-- The whole list goes through the outbox (LIMIT.out_bytes), so it keeps
	-- to LIMIT.actions_bytes encoded.
	local bytes = #tern.json.encode(list)
	if bytes > C.LIMIT.actions_bytes then
		local why = string.format("The quick actions are too long to save (%d of %d bytes): shorten a prompt or remove an action", bytes, C.LIMIT.actions_bytes)
		if not quiet then notice(roster, why) end
		return false, why
	end
	-- What the settings hold once the saves before this one land.
	local pending = roster.pending.actions
	local source = if pending ~= nil and pending.source ~= nil then pending.source else roster.settings_source
	local saved = { actions = if type(source) == "table" then source.actions else nil }
	local removed = if change ~= nil then change.removed else nil
	if removed ~= nil then
		removed.row = C.action_row(saved, roster.settings.actions, removed.n)
		row = { remove = removed.n, row = removed.row }
	elseif change ~= nil and change.reset ~= nil then
		local previous = change.reset
		-- The visible list alone cannot put back skipped rows or extensions.
		-- Check the complete Undo payload before replacing anything.
		if type(saved.actions) == "table" and not require("./lib/kv").equal(saved.actions, previous) then
			if not C.same_actions(C.read_actions(saved), previous) then
				notice(roster, "Not saved: the list changed in another window")
				return false
			end
			change.reset = saved.actions
			row = { reset = saved.actions }
		else
			row = { reset = true }
		end
		if #tern.json.encode({ previous, { restore = row.reset } }) > C.LIMIT.actions_bytes then
			notice(roster, "The quick actions are too long to undo a reset")
			return false
		end
	elseif row ~= nil and #tern.json.encode({ list, row }) > C.LIMIT.actions_bytes then
		notice(roster, "The quick actions are too long to restore")
		return false
	end
	local base = C.built_on("actions", roster.settings.actions)
	local record = make_action(roster, "settings", nil, nil, { name = "actions", value = list, base = base, change = row }, quiet)
	if record == nil then
		return false, if stale_now(roster) then "Not saved: Simul is not updating, try again later" else "Not saved: busy, try again"
	end
	roster.lost_seen = nil
	require("./lib/form_drafts").submitted(roster.ui, record.id, list, typed, change)
	-- Another window's list there: this save is refused, so nothing follows it.
	local lands = pcall(C.apply_list, saved, "actions", C.copy_actions(list), base, row)
	roster.pending.actions = { id = record.id, value = list, expires = record.at + C.TIME.action_expiry_s + 1, source = if lands then saved else nil }
	roster.settings.actions = list
	roster.settings_sig = settings_sig(roster.settings)
	return true
end

-- Starts editing quick action `n` (the count + 1 starts a new one): its button
-- text, what it sends, its states and its mode. A touch on a plain button
-- opens the draft without focusing either field.
local function begin_quick(roster: Roster, n: number, part: string?, inactive: boolean?)
	local sheet = roster.ui.sheet
	if sheet == nil or sheet.kind ~= "settings" or n < 1 or n > #roster.settings.actions + 1 then
		return
	end
	local extra = Route.extra(sheet)
	-- A tap on another action's field saves the open edit first; one that
	-- cannot be saved stays open with its error (C17).
	if extra.field == "quick" and extra.edit ~= nil then
		if sheet.sel == #Sheets.SETTINGS + n then
			-- The open edit itself: its typing stays.
			extra.part = if inactive then nil else part or extra.part or "label"
			focus_field(roster, sheet, "quick")
			return
		end
		local count = #roster.settings.actions
		if not commit_quick(roster) then return end
		-- A save that removed an earlier action (both fields empty) moved this one up.
		local removed = extra.removed
		if #roster.settings.actions < count and removed ~= nil and removed.n < n then n -= 1 end
	end
	local a = roster.settings.actions[n]
	sheet.sel = #Sheets.SETTINGS + n
	-- What a close could not save (lib/v_sheets.luau `leave`), while its
	-- place still holds the action it was opened on; it opens with its error.
	local draft = require("./lib/form_drafts").take(roster.ui, require("./lib/form_drafts").quick_key(a))
	extra.qa_error = if draft ~= nil then draft.error else nil
	local when: { [string]: boolean } = {}
	for _, w in if a ~= nil then a.when else { "turn" } do
		when[w] = true
	end
	extra.edit = if draft ~= nil
		then { label = text_buf(draft.label), prompt = text_buf(draft.prompt), when = draft.when, mode = draft.mode }
		else {
			label = text_buf(if a ~= nil then a.label else ""),
			prompt = text_buf(if a ~= nil then a.prompt else ""),
			when = when,
			mode = if a ~= nil and a.mode == "after" then "after" else "now",
		}
	-- The action it opened on (nil: a new one): a save writes only what
	-- changed, to the line that holds this action then (commit_quick).
	extra.edit.was = if a ~= nil then C.copy_actions({ a })[1] else nil
	extra.part = if inactive then nil else part or "label"
	focus_field(roster, sheet, "quick")
	-- The states under the button text come into view too.
	queue_frame(roster, { Sheets.row_path(sheet) .. ".r.when" }, Sheets.field_path(sheet) or "main.app")
end

-- Saves the edited quick action through Contracts.action: a label alone sends
-- itself, a prompt alone is its own label, two empty fields remove it.
-- The edit follows its action when another window moved it.
-- False when the save failed: the edit stays open.
function commit_quick(roster: Roster): boolean
	local sheet = roster.ui.sheet
	if sheet == nil then
		return true
	end
	local extra = Route.extra(sheet)
	local n = sheet.sel - #Sheets.SETTINGS
	local edit = extra.edit
	local list = C.copy_actions(roster.settings.actions)
	local function close()
		extra.edit, extra.part, extra.qa_error = nil, nil, nil
		focus_field(roster, sheet, nil)
	end
	-- A save that fails keeps the edit open and says why at the field (C17).
	local function failed(why: string?): boolean
		extra.qa_error = why or "Not saved: try again"
		return false
	end
	if edit == nil or n < 1 then
		close()
		return true
	end
	local when: { string } = {}
	for key, on in edit.when or {} do
		if on then table.insert(when, key) end
	end
	local a = C.action(edit.label.text, edit.prompt.text, when, edit.mode)
	-- The action the edit opened on (nil: a new one). Nothing changed since:
	-- nothing to save, whatever the list holds now.
	local was: C.QuickAction? = edit.was
	local function same(x: C.QuickAction?, y: C.QuickAction?): boolean
		if x == nil or y == nil then return x == y end
		return x.label == y.label and x.prompt == y.prompt and table.concat(x.when, ",") == table.concat(y.when, ",") and x.mode == y.mode
	end
	if same(a, was) then
		close()
		return true
	end
	-- One typed save at a time: a second sends the first's change too, and
	-- neither could tell the other's text back.
	if require("./lib/form_drafts").pending(roster.ui) then
		return failed("Not saved: the last change is still being saved. Try again")
	end
	-- Its place holds another action now (a move or a save in another
	-- window): the edit goes where its action is, never onto another.
	if was ~= nil and not same(list[n], was) then
		local at: number? = nil
		for i, x in list do
			if same(x, was) then at = i; break end
		end
		if at == nil then return failed("Not saved: this action changed in another window") end
		n = at
	end
	if a == nil then
		local removed = list[n]
		table.remove(list, n)
		local saved, why = save_actions(roster, list, true, nil, { removed = { a = removed, n = n } })
		if not saved then return failed(why) end
		close()
		return true
	end
	if was == nil and #list >= C.LIMIT.actions then
		return failed("Not saved: the list is full. Remove an action first")
	end
	-- A new action goes at the end, after any that another window added.
	if was ~= nil then list[n] = a else table.insert(list, a) end
	-- A save that fails (too long, or a full outbox) keeps the edit open.
	local saved, why = save_actions(roster, list, true,
		{ sent = a, was = was, label = edit.label.text, prompt = edit.prompt.text, when = table.clone(edit.when or {}), mode = edit.mode })
	if not saved then
		return failed(why)
	end
	close()
	return true
end

-- The list acts of the Replies page (lib/v_quick.luau): `n` the action.
local function quick_list_act(roster: Roster, act: string, value: string?)
	local sheet = roster.ui.sheet
	if sheet == nil or sheet.kind ~= "settings" then
		return
	end
	local extra = Route.extra(sheet)
	-- The preview's fold is a view choice: no open edit to save first.
	if act == "qa-prev" then
		extra.qa_prev = value == "1"
		return
	end
	local n = tonumber(string.match(value or "", "^(%d+)") or "")
	-- begin_quick saves only when switching rows. A press on the current
	-- action (including its preview) just focuses the editor.
	if act == "qa-edit" then
		if n ~= nil then begin_quick(roster, n, nil, roster.ui.return_touch) end
		return
	end
	-- Another unsaved version in the open editor: nothing is saved.
	if act == "qa-draft" then
		local edit = extra.edit
		if edit == nil or n == nil or sheet.sel ~= #Sheets.SETTINGS + n then return end
		local draft = require("./lib/form_drafts").next_quick(roster.ui, edit, extra.qa_error)
		if draft == nil then return end
		extra.edit = { label = text_buf(draft.label), prompt = text_buf(draft.prompt), when = draft.when, mode = draft.mode, was = edit.was }
		extra.qa_error = draft.error
		queue_frame(roster, nil, Sheets.field_path(sheet))
		return
	end
	if act ~= "qa-when" and act ~= "qa-mode" and extra.field == "quick" then
		-- An open edit is saved before the list changes, so its index still
		-- names its action; a save that fails leaves the list as it is. When
		-- the save removed an earlier action (both texts empty), the clicked
		-- line moved up one; when it removed that line, there is nothing to do.
		local count = #roster.settings.actions
		if not commit_quick(roster) then
			return
		end
		if n ~= nil and #roster.settings.actions < count and extra.removed ~= nil then
			if extra.removed.n < n then
				n -= 1
			elseif extra.removed.n == n then
				return
			end
		end
	end
	local list = C.copy_actions(roster.settings.actions)
	if act == "qa-when" or act == "qa-mode" then
		local key = string.match(value or "", "^%d+:(.+)$")
		local edit = extra.edit
		if edit == nil or n == nil or key == nil or sheet.sel ~= #Sheets.SETTINGS + n then
			return
		end
		if act == "qa-mode" then
			if key == "now" or key == "after" then edit.mode = key end
		else
			edit.when = edit.when or {}
			edit.when[key] = if edit.when[key] then nil else true
		end
		-- The text field keeps the keys.
		queue_frame(roster, nil, Sheets.field_path(sheet))
		return
	elseif act == "qa-up" or act == "qa-down" then
		local to = if n ~= nil then n + (if act == "qa-up" then -1 else 1) else nil
		if n == nil or to == nil or list[n] == nil or list[to] == nil then
			return
		end
		list[n], list[to] = list[to], list[n]
		if save_actions(roster, list) and sheet.sel == #Sheets.SETTINGS + n then
			sheet.sel = #Sheets.SETTINGS + to
			queue_frame(roster, { Sheets.row_path(sheet) }, nil)
		end
	elseif act == "qa-place" then
		-- A line dragged from place `n` to place `to` (Sheets.dragged). The
		-- cursor stays on its action.
		local to = tonumber(string.match(value or "", "^%d+:(%d+)$") or "")
		if n == nil or to == nil or list[n] == nil then
			return
		end
		to = math.clamp(to, 1, #list)
		if to == n then
			return
		end
		table.insert(list, to, table.remove(list, n))
		if save_actions(roster, list) then
			local cur = sheet.sel - #Sheets.SETTINGS
			if cur == n then
				sheet.sel = #Sheets.SETTINGS + to
			elseif cur >= math.min(n, to) and cur <= math.max(n, to) and cur <= #list then
				sheet.sel += if n < to then -1 else 1
			end
		end
	elseif act == "qa-del" then
		if n == nil or list[n] == nil then
			return
		end
		local removed = table.remove(list, n)
		save_actions(roster, list, nil, nil, { removed = { a = removed, n = n } })
	elseif act == "qa-undo" then
		-- Undo puts back the removed action, or the list "Restore defaults"
		-- replaced while the list is still the defaults.
		local removed, reset = extra.removed, extra.reset
		if reset ~= nil and C.is_default_actions(list) then
			local previous = C.read_actions({ actions = reset })
			local snapshot = if require("./lib/kv").equal(previous, reset) then true else reset
			save_actions(roster, previous, nil, nil, {}, { restore = snapshot })
			return
		end
		if removed == nil or #list >= C.LIMIT.actions then
			return
		end
		local at = math.min(removed.n, #list + 1)
		table.insert(list, at, removed.a)
		save_actions(roster, list, nil, nil, {}, { insert = at, row = removed.row })
	elseif act == "qa-defaults" then
		if C.is_default_actions(list) then
			return
		end
		save_actions(roster, C.default_actions(), nil, nil, { reset = list })
	end
end

-- Pin and primary-folder edits send maps. An appearance edit sends only one
-- project so the window can merge it with the latest settings from all rosters.
local function commit_map(roster: Roster, name: string, value: any): boolean
	local appearance: C.Appearance? = nil
	if name == "appearance" then
		local change, why = C.appearance(roster.settings, value)
		if not change then
			notice(roster, why or "Invalid project appearance")
			return false
		end
		if change.label == nil and change.kind == nil and change.icon == nil and change.path == nil and change.color == nil then return true end
		if #roster.pending_appearance >= C.LIMIT.out_records then
			notice(roster, "Busy, try again")
			return false
		end
		appearance = change
	elseif name ~= "pins" and name ~= "primary" then
		return false
	end
	local base = if appearance then nil else C.built_on(name, (roster.settings :: any)[name] or {})
	local record = make_action(roster, "settings", nil, nil, { name = name, value = appearance or value, base = base })
	if not record then return false end
	local expires = os.time() + PENDING_S
	local renamed = false
	if appearance then
		renamed = appearance.label ~= nil and C.project_label(roster.settings, appearance.project)
			~= (if appearance.label ~= "" then appearance.label else appearance.project)
		-- Ack reconciliation may trim a shadowed field, never the queued wire payload.
		table.insert(roster.pending_appearance, { id = record.id, value = table.clone(appearance), expires = expires })
		C.apply_appearance(roster.settings, appearance)
	else
		roster.pending[name] = { value = value, expires = expires }
		;(roster.settings :: any)[name] = value
		if name == "primary" then want_layers(roster, true) end
	end
	roster.settings_sig = settings_sig(roster.settings)
	if renamed and Search.active(roster.ui) then
		refilter(roster)
	end
	return true
end

-- A choice (C.CHOICES) takes `chosen`, or steps `step` places from its value
-- (wrapping; one when nil); a switch flips. False when nothing was queued.
local function toggle_setting(roster: Roster, name: string, chosen: string?, step: number?): boolean
	local values: any = roster.settings
	local value: any
	local options = C.CHOICES[name]
	if options ~= nil then
		if chosen ~= nil then
			if C.read_choice(name, chosen) ~= chosen then return false end
			value = chosen
		else
			local current = C.read_choice(name, values[name])
			local at = 1
			for i, option in options do
				if option[1] == current then
					at = i
				end
			end
			value = options[(at - 1 + (step or 1)) % #options + 1][1]
		end
	elseif name == "classify_model" then
		-- An omp role or model (lib/model_pick.luau); never stepped.
		if chosen == nil or C.read_model(chosen) ~= chosen then return false end
		value = chosen
	else
		if type(values[name]) ~= "boolean" then return false end
		value = not values[name]
	end
	if make_action(roster, "settings", nil, nil, { name = name, value = value }) == nil then
		return false
	end
	roster.pending[name] = { value = value, expires = os.time() + PENDING_S }
	values[name] = value
	roster.settings_sig = settings_sig(roster.settings)
	if name == "discovery" and sync_repo_projects(roster, os.time()) then
		refilter(roster)
		want_layers(roster)
	end
	return true
end

local function reset_setting(roster: Roster, row: number?)
	local sheet = roster.ui.sheet
	if sheet == nil or sheet.kind ~= "settings" then return end
	local index = row or sheet.sel
	local field = Sheets.SETTINGS[index]
	if field ~= nil then
		local options = C.CHOICES[field.name]
		if field.name == "classify_model" then
			toggle_setting(roster, field.name, C.CLASSIFY.model)
		elseif options ~= nil then
			toggle_setting(roster, field.name, field.default :: string)
		elseif (roster.settings :: any)[field.name] ~= field.default then
			toggle_setting(roster, field.name)
		end
	end
end

-- The project cards and back chip return focus to the stable form field.
-- A form that opened at step 2 has no step 1 behind it: back leaves it.
local function new_step(roster: Roster, cwd: string?)
	local sheet = roster.ui.sheet
	if sheet == nil or sheet.kind ~= "new" then return end
	local ctx = ctx_of(roster)
	if cwd ~= nil then
		New.select(sheet, ctx, cwd)
		focus_field(roster, sheet, "prompt")
		return
	end
	if New.leaves(sheet) then
		close_sheet(roster)
		return
	end
	New.back(sheet, ctx)
	local extra = Route.extra(sheet)
	if extra.naming == true then
		-- A new project's message goes back to its name.
		focus_field(roster, sheet, "prompt")
	else
		-- A tap on a button drops the phone's keyboard, and the next tap on the
		-- search raises it again; on the Mac the search keeps the typing (see
		-- `open_sheet` "new"). The project it came from is in sight.
		extra.searching = not roster.ui.return_touch
		extra.field = "prompt"
		extra.project_reveal = "pick"
		queue_frame(roster, nil, if extra.searching then Sheets.field_path(sheet) else "main.app")
	end
end

-- Resumes a past session from the new-agent form (its `Pick up where you
-- left off` line, or the session explorer it opened): the form's message goes
-- into the session's composer unsent, trimmed, its images and long pastes
-- written out as a start's first message has them. With a message the form
-- stays, as for a start, until the window answers (`absorb`): a refusal, a
-- late window or a reload keeps it. A paste whose file is gone keeps the form
-- open (the form says so).
local function resume_from_form(roster: Roster, form: C.Sheet, file: string)
	local fields = Route.extra(form).form
	if fields ~= nil and roster.pasting[fields.prompt] ~= nil then
		roster.ui.sheet = form
		notice(roster, Images.PASTING)
		return
	end
	local text = if fields ~= nil then string.match(fields.prompt.text, "^%s*(.-)%s*$") :: string else ""
	local message: string? = nil
	if fields ~= nil and text ~= "" then
		local missing
		message, missing = require("./lib/pastes").expand(require("./lib/images").expand(text, fields.prompt.images), fields.prompt.pastes)
		if message == nil then
			roster.ui.sheet = form
			notice(roster, string.format("Pasted text #%d is gone: paste it again", missing or 0))
			return
		end
	end
	-- The form leaves only once the resume is on its way: a refused one
	-- (not updating, a full outbox) keeps it, message and all.
	if not resume_session(roster, file, message) then
		roster.ui.sheet = form
		focus_field(roster, form, "prompt")
		return
	end
	roster.ui.sheet = form
	if message == nil then
		Route.extra(form).origin = nil
		close_sheet(roster)
		return
	end
	local resume = (roster.ui.resumes :: { [string]: any })[file]
	local extra = Route.extra(form)
	extra.pending, extra.error, extra.late = resume.id, nil, nil
end

-- ⏎ on a settings row or a past session.
local function sheet_change(roster: Roster)
	local sheet = roster.ui.sheet
	if sheet == nil then
		return
	end
	if sheet.kind == "settings" then
		-- "save" in the dock: a quick action being edited is committed (as ⏎ does).
		local field = Route.extra(sheet).field
		if field == "quick" then
			commit_quick(roster)
			return
		elseif field == "model" then
			require("./lib/model_pick").commit(sheet, (roster :: any).mp_api)
			return
		elseif Sheets.page(sheet) == Sheets.PROJECTS and require("./lib/spheres_editor").state(roster.ui).field ~= nil then
			-- Settings › Projects: "save" commits the spheres field with the typing.
			if require("./lib/spheres_editor").field_commit(ctx_of(roster)) then
				queue_frame(roster, nil, "main.app")
			end
			return
		end
		local setting = Sheets.SETTINGS[sheet.sel]
		if setting ~= nil and setting.name == "classify_model" then
			require("./lib/model_pick").begin(sheet, sheet.sel, (roster :: any).mp_api)
		elseif setting ~= nil then
			toggle_setting(roster, setting.name)
		elseif sheet.sel <= Sheets.last_row(#roster.settings.actions) then
			begin_quick(roster, sheet.sel - #Sheets.SETTINGS)
		end
	elseif sheet.kind == "sessions" then
		-- ⏎ or `resume` in the session explorer resumes the selected session
		-- (as a tap on its line does) and closes the sheet; one opened from
		-- the new-agent form closes it too and takes its message.
		local session = require("./lib/v_sessions").selected(ctx_of(roster), sheet)
		local form = Route.extra(sheet).back
		if session ~= nil and form ~= nil then
			resume_from_form(roster, form, session.file)
		elseif session ~= nil then
			resume_session(roster, session.file)
			close_sheet(roster)
		end
	end
end

-- ⇥ while a quick action is edited selects its other field.
local function sheet_field(roster: Roster)
	local sheet = roster.ui.sheet
	if sheet == nil or sheet.kind ~= "settings" then return end
	local extra = Route.extra(sheet)
	if extra.field == "quick" then
		extra.part = if extra.part == "label" then "prompt" else "label"
		focus_field(roster, sheet, "quick")
	end
end

-- A key for the sheet's active text field.
local function field_key(roster: Roster, key: any)
	local sheet = roster.ui.sheet
	if sheet == nil then
		return
	end
	local extra = Route.extra(sheet)
	if extra.field == "quick" then
		local edit = extra.edit
		local result, payload
		if edit ~= nil and (extra.part ~= nil or key.name == "enter") then
			local buf = if extra.part == "prompt" then edit.prompt else edit.label
			-- TextEdit.key returns `"cut", text` for ⌘X; its inferred type has one value.
			result, payload = (TextEdit.key :: any)(buf, key, false)
		end
		if result == "submit" then
			commit_quick(roster)
		elseif result == "cut" then
			copy_text(roster, payload)
		end
	elseif sheet.kind == "new" and extra.form ~= nil then
		local filtering = extra.step == 1
		-- While the start runs the form closes with the message it sent: more
		-- text would go with it (also in lib/native.luau and `paste_target`).
		if not filtering and extra.pending ~= nil then return end
		local buf = if filtering then extra.filter else extra.form.prompt
		if buf == nil then return end
		local result, payload = (TextEdit.key :: any)(buf, key, not filtering)
		if result == "cut" then copy_text(roster, Images.copied(payload, buf)) end
		if filtering then
			-- A key on the Mac reaches the search (or the name): its pill is active.
			extra.searching = true
		end
		if filtering and (result == "changed" or result == "cut") then
			sheet.sel, extra.sel_mark = 1, nil
			extra.project_reveal = "first"
		end
		if filtering and extra.naming ~= true then return end
		local path = Sheets.field_path(sheet)
		if path ~= nil then
			queue_frame(roster, { path, "main.app.new.body.foot.send" }, nil, "nearest")
		end
	end
end

-- Esc (the phone's pull too) closes the sheet; in Settings an open field
-- keeps what was typed as its draft (`close_sheet`).
local function sheet_cancel(roster: Roster)
	local sheet = roster.ui.sheet
	if sheet == nil then
		return
	end
	-- Esc in a session explorer opened from the new-agent form goes back to
	-- the form, its message and options as they were.
	local form = if sheet.kind == "sessions" then Route.extra(sheet).back else nil
	if form ~= nil then
		roster.ui.sheet = form
		focus_field(roster, form, "prompt")
		return
	end
	close_sheet(roster)
end

-- The card folds out of its lane at once (`is-leaving`, as a dismissal's
-- does) and stays folded until the list moves the agent on, LEAVING_MS
-- passes, or the act is refused. Returns the card an open card hands on to:
-- its lane's nearest card that is not leaving too (nil closes the card).
local function fold_out(roster: Roster, agent: C.Agent, target: number?): number?
	local ui = roster.ui
	local pane = agent.pane
	-- A close takes over the slide, not a dismissal waiting to go.
	roster.folds[pane] = nil
	roster.leaving_at[pane] = tern.now() :: number
	roster.leaving_from[pane] = agent.lane
	-- The card shows again if the list still holds it when the mark ends.
	require("./lib/fx").render_later(roster, LEAVING_MS + 50)
	-- By the lane it stands in on screen: a lead whose crew ends with a close
	-- in its undo time has left its crew's lane (Links.without_ending).
	local list = Search.current(roster, os.time())
	local shown = Model.by_pane(if list ~= nil then list.agents else nil, pane) or agent
	local hand_to = target or require("./lib/fold").target(roster, shown, nearest)
	if hand_to == nil and ui.open == pane and ui.view == "agents" and not ui.open_in_projects then
		ui.open = nil
	end
	return hand_to
end

-- A final answer, reply or dismissal hands the open card on at the tap.
-- A dismissal without a successor waits for its slide before it gets a record.
-- `step`: the send runs before a message that waits for it, and the card
-- stays folded until that message went (lib/send_fold.luau).
local function fold_sent(roster: Roster, agent: C.Agent, id: string?, target: number?, step: boolean?): Handoff?
	if agent.lane ~= "needs" or agent.crew ~= nil or roster.leaving_at[agent.pane] ~= nil then
		return nil
	end
	Lanes.release(roster.ui)
	local opened = roster.ui.open == agent.pane
	local hand_to = fold_out(roster, agent, target)
	if hand_to ~= nil then
		select_pane(roster, hand_to, "start")
	end
	local out: Handoff = { pane = agent.pane, at = os.time(), hand_to = hand_to, picks = roster.picks, last = opened and roster.ui.open == nil, step = step }
	roster.folds[agent.pane] = out
	if id ~= nil then roster.sent_out[id] = out end
	return out
end

-- The confirm button (⏎ on a confirmation, ⌘⏎ in the new-agent sheet): a
-- confirmation on Cancel closes with no action; a confirmed sheet asks the
-- window for exactly one action and closes. A close with an undo
-- (lib/close_undo.luau) comes here twice: with `hold` at once, which folds
-- the card and hands the open card on but sends nothing yet, and with `held`
-- (the sheet it froze) when its undo time ends, which sends the close.
local function sheet_confirm(roster: Roster, held: C.Sheet?, hold: boolean?)
	local ui = roster.ui
	local sheet = held or ui.sheet
	if sheet == nil or (sheet.kind == "new" and Route.extra(sheet).pending ~= nil) then
		return
	end
	if sheet.kind == "new" then
		local fields = Route.extra(sheet).form
		if fields ~= nil and roster.pasting[fields.prompt] ~= nil then
			notice(roster, Images.PASTING)
			return
		end
	end
	if Route.confirmation(sheet.kind) and sheet.cancel then
		close_sheet(roster)
		return
	end
	if held == nil and sheet.kind == "close" and not Route.close_ready(sheet, roster.list) then
		close_sheet(roster)
		notice(roster, "The crew changed. Review the crew before closing it.")
		return
	end
	local outcome = Route.outcome(sheet, roster.list)
	if outcome == nil then
		if sheet.kind == "new" then
			notice(roster, "A directory and a prompt are needed")
		else
			close_sheet(roster)
		end
		return
	end
	-- A new agent's first message holds each long paste of its field
	-- (lib/pastes.luau); a paste whose file is gone keeps the sheet open.
	local payload = if outcome.act == "start" then outcome.payload else nil
	local form = if payload ~= nil then Route.extra(sheet).form else nil
	if payload ~= nil and form ~= nil then
		local prompt, missing = require("./lib/pastes").expand(payload.prompt, form.prompt.pastes)
		if prompt == nil then
			notice(roster, string.format("Pasted text #%d is gone: paste it again", missing or 0))
			return
		end
		payload.prompt = prompt
		if payload.make ~= nil then
			local extra = Route.extra(sheet)
			local bundles, why = require("./lib/new_kit").chosen(ctx_of(roster), sheet)
			if why ~= nil then
				extra.error, extra.resume_error, extra.error_at = why, nil, os.time()
				require("./lib/fx").render_later(roster, 3200)
				return
			end
			-- `choices` comes back with the message if the start fails after the form closed (lib/new_kept.luau).
			payload.make.bundles, payload.make.choices = bundles, extra.bundles
		end
	end
	local record = if hold then nil elseif outcome.act == "restart" then Route.send_restart(outcome.payload, function(pane) return window_of(roster, pane) end, function(part, window) return make_action(roster, "restart", nil, nil, part, nil, nil, window) end)
		else make_action(roster, outcome.act, outcome.pane, outcome.identity, outcome.payload)
	if record == nil and not hold then
		-- Busy or not updating: the sheet stays, so nothing is lost. A held
		-- close has no sheet left: its card comes back.
		if held ~= nil and outcome.pane ~= nil and Route.extra(sheet).members == nil then
			roster.leaving_at[outcome.pane], roster.leaving_from[outcome.pane] = nil, nil
			require("./lib/recent_closed").landed(roster.rc_landing, outcome.pane, nil)
			require("./lib/close_undo").refused(roster, outcome.pane)
		end
		return
	end
	if record ~= nil and sheet.kind == "new" and Route.extra(sheet).bx_base ~= nil then
		-- A new project in a sphere: that sphere becomes the one used last (lib/spheres_editor.luau).
		local extra = Route.extra(sheet)
		if extra.form ~= nil and extra.form.fresh ~= nil and extra.form.fresh.kind == "project" then
			local SpheresEditor = require("./lib/spheres_editor")
			SpheresEditor.bind(roster)
			SpheresEditor.started(ctx_of(roster), extra)
		end
	end
	local hand_to: number? = nil
	local worker: number? = nil -- a crew's worker whose close went from its own sheet
	if outcome.act == "close" and outcome.pane ~= nil then
		Lanes.release(ui)
		local pane = outcome.pane
		if record ~= nil then
			local after = nil
			if Route.extra(sheet).members ~= nil then
				after = function(status: string)
					if Route.close_next(sheet, status) then
						sheet_confirm(roster, sheet)
					elseif status ~= "done" then
						notice(roster, "Crew close stopped. Check the remaining agents.")
					end
				end
			end
			-- What the fields held when you confirmed, a crew's all at once:
			-- only that did the sheet tell you goes.
			local told: { [number]: string } = Route.extra(sheet).told
			if told == nil then
				told = {}
				for _, draft in ui.drafts do told[draft.pane] = Reply.typed(draft) end
				Route.extra(sheet).told = told
			end
			roster.closing[record.id] = { pane = pane, after = after, asked = held == nil and Route.extra(sheet).background == nil or Route.extra(sheet).members ~= nil, told = told[pane] or "", at = tern.now() :: number }
		end
		-- Fold the card now. Only the window's acknowledgement drops its draft.
		local closed = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
		if closed ~= nil and (outcome.payload == nil or outcome.payload.window == nil) then
			hand_to = fold_out(roster, closed)
			if record ~= nil and held == nil and Route.extra(sheet).members == nil and closed.hidden_in_crew then worker = pane end
		end
		local ok_rc, raw_rc = pcall(tern.kv.get, C.RECENT_CLOSED_KEY)
		if require("./lib/recent_closed").land(roster.rc_landing, if ok_rc then raw_rc else nil, pane, closed, if hold then "held" else "sent", os.time()) then
			roster.bumped_at.closed = tern.now() :: number
			if roster.focus_view ~= nil then derive_search(roster) end
			require("./lib/fx").render_later(roster, BUMPED_MS + 100)
		end
	elseif outcome.act == "start" then
		-- The sheet stays open until the window answers: `done` closes it, a
		-- failure shows its reason and keeps both fields.
		local extra = Route.extra(sheet)
		extra.pending, extra.error, extra.resume_error = if record ~= nil then record.id else nil, nil, nil
		if record ~= nil then extra.late = nil end
		return
	end
	if held == nil then
		close_sheet(roster)
	end
	if worker ~= nil then
		require("./lib/close_undo").sent(roster, worker, { api = tern, confirm = sheet_confirm, refresh = refilter, order = derive_search })
	end
	if hand_to ~= nil then
		select_pane(roster, hand_to, "start")
	end
end

-- The card's own answers to its agent's form (lib/form_answers.luau): the
-- store, made at the first change from the form the pane shows. Every caller
-- is a tap on the card: when no store can start, the open card says so above
-- the drawer's buttons (`ui.form_refused`, lib/v_drawer.luau), and the dock
-- only for a card that is not on screen.
local function form_store(roster: Roster, agent: C.Agent): any?
	local FormAnswers = require("./lib/form_answers")
	local held = roster.forms[agent.pane]
	if held ~= nil then
		return held
	end
	local dialog, live = Model.live(agent)
	if dialog == nil or live == nil or live.form ~= true then
		notice(roster, "Answer this form in its pane")
		return nil
	end
	local state = FormAnswers.open(agent.pane, dialog, live, roster.forms_saved)
	if state ~= nil then
		FormAnswers.bind(state, agent)
		roster.forms[agent.pane] = state
		roster.ui.form_refused = nil
	else
		-- The line needs omp's drawer in the open card (a large dialog keeps
		-- the card's own rows, and Hide folds the drawer); it is bound to
		-- that ask's root id, new for each ask, so a later ask with the same
		-- question shows none.
		local tree = dialog.tree
		local drawn = type(tree) == "table" and not require("./lib/v_drawer").folded_by_hide(roster.ui, agent.pane)
		roster.ui.form_refused = if drawn then { pane = agent.pane, question = dialog.question, id = tostring((tree :: any).id), at = os.time() } else nil
		if not drawn or not C.card_on_screen(roster.ui, agent.pane) then
			notice(roster, "Answer this form in its pane")
		end
	end
	return state
end

-- Submit with no error the card can see: the fields the card changed go as
-- one `answer` record (`payload.form`), which the window brings into omp's
-- form before it presses Submit (lib/actions.luau `act_form`). The card shows
-- them on their way until omp's form goes; a refusal with errors on omp's
-- fields drops the store. The answers to a form of omp's record go to omp from
-- here, whole, and the record names only the form (`append`).
local function form_submit(roster: Roster, agent: C.Agent, state: any)
	local dialog, live = Model.live(agent)
	if dialog == nil or live == nil then
		return
	end
	local FormAnswers = require("./lib/form_answers")
	local target: any = FormAnswers.target(state)
	local images: boolean? = nil
	local direct: { id: string, answer: any }? = nil
	if FormAnswers.recorded(state) then
		local Drawer = require("./lib/drawer")
		local asked = Drawer.asked(roster, agent, dialog)
		if asked == nil then
			notice(roster, Drawer.STALE)
			return
		end
		target = { ask = target.ask }
		direct = { id = asked.id, answer = FormAnswers.answer(state, tern.json) }
		Drawer.read(roster, agent)
	end
	for path in if direct == nil then state.pictures or {} else {} do
		for _, field in target.changes do
			local words = (field.text or "") .. "\n" .. (field.own or "")
			for _, note in field.notes do words ..= "\n" .. note end
			if string.find(words, path, 1, true) ~= nil then images = true end
		end
	end
	-- Submit takes several steps. Even for a local agent, keep its window
	-- on the record so a moved roster still reads that window's answer.
	local window = agent.window or (if roster.list ~= nil then roster.list.window else nil)
	local record = make_action(roster, "answer", agent.pane, Route.identity(agent),
		{ form = target, question = dialog.question, step = live.step, images = images }, nil, nil, window, direct)
	if record == nil then
		return
	end
	Route.Field.answered(roster.ui, agent.pane, "edit:" .. tostring(tern.now()))
	Route.Crew.clear(roster.ui, Search.current(roster, os.time()), agent.pane)
	local answers = roster.ui.answers or {}
	roster.ui.answers = answers
	answers[tostring(agent.pane)] = { id = record.id, question = dialog.question, step = live.step, ask = target.ask, done = false, at = os.time() }
	state.sent_id, state.went, state.unsure = record.id, nil, nil
	fold_sent(roster, agent, record.id)
end

-- One change to the card's answers (lib/form_answers.luau `apply`), shown at
-- once; a Submit with no error sends them. Returns what `apply` said, or nil
-- (no store, or the answers are already on their way).
local function form_change(roster: Roster, agent: C.Agent, change: { [string]: any }): string?
	if Model.answering(roster.ui, agent) ~= nil then
		notice(roster, "The answers are on their way")
		return nil
	end
	local state = form_store(roster, agent)
	if state == nil then
		return nil
	end
	local FormAnswers = require("./lib/form_answers")
	local said = FormAnswers.apply(state, change)
	FormAnswers.show(state, agent)
	if said == "ready" then
		form_submit(roster, agent, state)
	end
	return said
end

-- Save a form's field and close its editor. Leaving it through another
-- drawer control only saves input the user edited, not the prefilled text.
local function form_text(roster: Roster, agent: C.Agent, leaving: boolean?): boolean
	local ui = roster.ui
	local dialog, live = Model.live(agent)
	if dialog == nil or live == nil or live.form ~= true or not Model.answer_field(ui, agent) then
		return false
	end
	local key = Model.answer_input_key(ui, agent)
	local field = tonumber(string.match(key, "^f(%d+)$"))
	local note = tonumber(string.match(key, "^note(%d+)$"))
	local group = Model.answer_input_group(ui, agent)
	if field == nil and (note == nil or group == nil) then
		return false
	end
	-- A field opened for another form keeps its text in its draft, and that
	-- text never goes to this one.
	local state = form_store(roster, agent)
	if state == nil then
		return not leaving
	end
	local opened = (ui.answer_input :: any).form
	if opened ~= nil and opened ~= state.key then
		local typed = Route.Field.leave(ui, agent.pane)
		ui.answer_input = nil
		if ui.editing == agent.pane then
			leave_editor(roster)
		end
		notice(roster, "The question changed" .. (if typed then ": what you typed waits above the reply field" else ""))
		return not leaving
	end
	local draft = Route.Field.of(ui, agent, os.time())
	if roster.pasting[draft.buf] ~= nil then
		notice(roster, Images.PASTING)
		return true
	end
	-- TextEdit.set seeds the editor and clears its history. A Save is
	-- explicit even when its text and the prefill look identical.
	if leaving and draft.buf.undo == nil and draft.buf.text == (draft.seed or "") then
		if field ~= nil then
			form_change(roster, agent, { field = field, other = false })
		end
	else
		-- A long paste goes into the answer as its text (lib/pastes.luau), an
		-- image as omp's mention (lib/images.luau).
		local full, missing = require("./lib/pastes").expand(draft.buf.text, draft.buf.pastes)
		if full == nil then
			notice(roster, string.format("Pasted text #%d is gone: paste it again", missing or 0))
			return true
		end
		local pictured = Images.expand(full, draft.buf.images)
		-- For the Submit (`form_submit`): these paths are files of this machine.
		if pictured ~= full then
			state.pictures = state.pictures or {}
			for _, path in draft.buf.images or {} do state.pictures[path] = true end
			full = pictured
		end
		for _, paste in draft.buf.pastes or {} do
			if paste.mode == "file" then
				state.pictures = state.pictures or {}
				state.pictures[paste.path] = true
			end
		end
		local change = if field ~= nil then { field = field, text = full }
			else { field = group, note = note, text = full }
		if form_change(roster, agent, change) == nil then
			return true
		end
	end
	Route.Field.close(ui, agent)
	ui.answer_input = nil
	if ui.editing == agent.pane then
		leave_editor(roster)
	end
	return true
end

-- Sends to an agent through its draft: the typed text (⌘⏎, the send button)
-- or, with `prompt`, a quick reply's prompt, which leaves the typed text in
-- the editor. A resend of the typed text, or any send after one that may
-- already have arrived, asks once more; a quick reply may repeat ("continue"
-- again after the next turn). For an agent whose dialog takes an answer of
-- your own (Model.answer_field) the typed text goes as that answer (act
-- `answer`), with no resend check: omp's field takes it. A form's field
-- keeps its text in the card's answers until Submit (`form_text`).
-- A send to a working agent (Model.steers) needs `mode`: without one, its card
-- shows the modes first (`ui.choosing`), and the pick sends.
-- `still`: a send drawn for one turn (a quick reply's option or a sign-in's
-- done) goes only while it holds, also when a cold cache held the send first
-- (lib/v_cold.luau): the turn may have changed meanwhile.
-- `via` says where the text came from, for the send counts
-- (lib/send_counts.luau): "field" (the reply field: an unedited guess or
-- typed), "option", "action:<key>", or a source a held or delayed send kept;
-- nil (the card menu's commands, a crew's reminder) counts nothing.
-- `later`: no act of yours starts this send now (a held text at the turn's
-- end, a resend after its rewind, a cold cache's release, a pick that waited
-- on a dialog): it leaves no field but its own agent's, and moves no card of
-- another agent.
-- `target`: the session a hold or a deferred pick began in, also across
-- a second wait for a cold cache.
-- `step`: the command runs before a message that a cold cache holds, and the
-- card folds with it as it would with that message; "now" within your own
-- send, "later" once that send had to wait first (for the judge or a pick).
local function do_send(roster: Roster, pane: number, prompt: string?, mode: C.Mode?, submitted: string?, literal: boolean?, still: (() -> boolean)?, via: string?, after_stop: boolean?, later: boolean?, target: string?, step: ("now" | "later")?)
	local ui = roster.ui
	later = later or after_stop
	-- A send leaves its own field, never one you type in for another agent.
	-- With no field open, one of your own act also closes find.
	local function leave(): boolean
		if ui.editing ~= pane and (ui.editing ~= nil or later) then return false end
		leave_editor(roster)
		return true
	end
	-- Your own send brings the card back to your newest message, also one that
	-- waits (for the turn's end, a stop, a pick for a cold cache).
	local function back()
		if not later then require("./lib/v_history").sent(ui, pane) end
	end
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	if agent == nil then
		notice(roster, "That agent is gone")
		return
	end
	if still ~= nil and not still() then
		notice(roster, "Not sent: the agent asks something else now")
		return
	end
	-- The field's own text is a question's while its field is open.
	local own = if prompt == nil then Route.Field.get(ui, agent) else nil
	if prompt == nil and submitted == nil and (own == nil or blank(own.buf.text)) then
		return
	end
	if stale_now(roster) then
		notice(roster, "Not updating, try again later")
		return
	end
	-- The image would miss the message.
	if submitted == nil and own ~= nil and roster.pasting[own.buf] ~= nil then
		notice(roster, Images.PASTING)
		return
	end
	-- The window would deliver it with the wake, before the switch's first key.
	-- The field's message waits for the switch (below); what has no field, a
	-- command, code or an edit of a sent message does not.
	if require("./lib/role_switch").waking(pane) then
		-- A held cold choice ends too: its next send asks again.
		require("./lib/v_cold").cancel(roster, pane)
		-- Read whole, as the check for code below does: a long paste shows as a token.
		local text = if prompt == nil and submitted == nil and not later and own ~= nil and own.resend == nil
			then require("./lib/pastes").expand(Reply.text(own), own.buf.pastes) else nil
		local words = if text ~= nil then C.reply_text(agent.program, text) else nil
		if words == nil or C.is_command(words) or C.runs_code(words) ~= nil then
			notice(roster, "Not sent: the agent wakes for your role or level change. Send it after that")
			return
		end
	end
	-- Text typed for a console goes to that console only (Reply.console_refusal).
	local refused = if prompt == nil then Reply.console_refusal(own, Model.console_input(agent)) else nil
	if refused ~= nil then
		notice(roster, refused)
		return
	end
	if prompt == nil and form_text(roster, agent) then
		return
	end
	local dialog, live = Model.live(agent)
	local answer: { question: string, step: string, field: number?, input: string? }? = nil
	-- A note or Other… still on its way to omp: the text is for the field it
	-- opens, and waits in the window until omp shows it (lib/actions.luau).
	local pending = Model.answering(ui, agent)
	local opening = if pending ~= nil and (pending.pick == "note" or pending.pick == "other") then pending.pick else nil
	if prompt == nil and dialog ~= nil and live ~= nil and Model.answer_field(ui, agent) then
		-- A form's field: the one the card opened (Model.answer_input_key f<n>).
		local field = if live.form then tonumber(string.match(Model.answer_input_key(ui, agent), "^f(%d+)$")) else nil
		-- A console's answer names the console it is for (lib/actions.luau
		-- `act_console`), so it never goes to a later one.
		answer = { question = dialog.question, step = if opening == "note" then "note" elseif opening == "other" then "custom" else live.step :: string, field = field, input = if live.step == "console" then live.input else nil }
	elseif not Model.can_send(agent) then
		notice(roster, "Cannot take a reply now")
		return
	end
	-- A text that omp runs as code (`!…` bash, `$ …` Python; C.runs_code)
	-- does something in the agent's pane: it goes on a second send only. The
	-- card's field says so above it (Reply.arm), naming a quick action's text
	-- (the field holds other text); a card not on screen has no field to say
	-- it, so the notice does.
	local draft = if prompt == nil then (Route.Field.of(ui, agent, os.time())) else Reply.draft(ui, agent, os.time())
	-- A resend (lib/resend.luau): the send asks omp to rewind first, while
	-- the card still shows the message; the edited text goes once omp gave
	-- the message back (`send_stopped`).
	local resend = draft.resend
	-- An answer to a question is no send of the edit.
	if prompt == nil and submitted == nil and resend ~= nil and not Model.answer_field(ui, agent) then
		-- Another send of this card's on its way, or held, keeps the field:
		-- omp drops its queue when it rewinds.
		-- A row that did not go waits beside the edit.
		if Reply.in_flight(draft) or Reply.newest_held(draft) ~= nil or draft.stopping or draft.after_turn then
			notice(roster, "Wait for the current send to finish, then send your edit")
		elseif resend.going == nil and not blank(draft.buf.text) then
			local detail = if C.open_pane(ui) == pane then build_detail(roster) else nil
			local record: C.Action? = nil
			local wanted = C.reply_text(agent.program, draft.buf.text)
			if require("./lib/resend").live(draft, if detail ~= nil then detail.stream else nil) == nil then
				Reply.end_edit(draft, "edit:" .. tostring(tern.now()))
				notice(roster, "The card no longer shows that message; your text stays")
			elseif C.is_slash(wanted) or C.runs_code(wanted) ~= nil then
				-- A resend sends a message; omp runs a command or code beside
				-- its turn, which no rewind can follow.
				draft.state, draft.detail, draft.failed_at = "failed", "Only a message can be resent; send a command or code as a reply", os.time()
			else
				record = make_action(roster, "edit-turn", pane, draft.identity, { text = resend.prompt, wake = if agent.sleep == "asleep" then true else nil,
					images = if Reply.pictures(draft) then true else nil })
			end
			if record ~= nil then
				-- What the field holds now is what goes; later typing stays.
				-- The wait for omp's answer counts from the end of a wake.
				local from = os.time() + (if agent.sleep == "asleep" then require("./lib/rewind_card").WAKE_S else 0)
				resend.going, resend.record, resend.text, draft.rewinding = from, record.id, draft.buf.text, from
				draft.state, draft.detail, draft.sent_edited = "draft", nil, nil
				if ui.choosing == pane then
					ui.choosing = nil
				end
			end
		end
		return
	end
	-- The next text waits in its field until the last send ends. (A handoff
	-- says its own words, below.)
	if prompt == nil and submitted == nil and not later and Reply.in_flight(draft) and not Reply.handing_off(draft) then
		notice(roster, "The last send is still on its way")
		return
	end
	-- Told apart now: a hold or a cold cache's delay can change the field
	-- before the text goes (Reply.replace, the interrupt drop the guess).
	local source = if via ~= "field" then via
		elseif prompt == nil and draft.predicted ~= nil and draft.buf.text == draft.predicted then "guess"
		elseif prompt == nil and draft.composed ~= nil and draft.buf.text == draft.composed then "option"
		else "typed"
	local text = submitted or prompt or Reply.text(draft)
	local shown = Route.shown_session(roster, agent) or agent.exact_session
	local held_session = target or (if agent.guessed then agent.exact_session else shown)
	local composer = answer == nil and not literal
	local wanted = if composer then C.reply_text(agent.program, text) else text
	-- The gates look at what omp gets: a long paste's text, not its token
	-- (a change of its way, Inline to File, is another text to confirm).
	local Pastes = require("./lib/pastes")
	local pasted = if prompt == nil and composer and #Pastes.tokens(text) > 0 then Pastes.expand(text, draft.buf.pastes) else nil
	-- This is the held text's own go (`send_stopped`): for the turn's end, or a
	-- message that waited for a switch.
	local waited = later and draft.after_turn == true and (after_stop or draft.after_switch ~= nil)
	local gate = if pasted ~= nil then C.reply_text(agent.program, pasted) else wanted
	local code = if composer then C.runs_code(gate) else nil
	local quoted = if prompt ~= nil then "“" .. simul.clip(wanted, 40) .. "”" else nil
	local said = if code == "shell" then (if quoted ~= nil then quoted .. " runs as a shell command: send it again to run it" else "This runs as a shell command: send again to run it")
		else "omp runs " .. (quoted or "this") .. " as Python: send " .. (if quoted ~= nil then "it " else "") .. "again to run it"
	if code ~= nil then
		-- A held command edited into code since: the hold ends, and the code
		-- runs only on a send of yours (`after_stop` with `after_turn`: the
		-- held text's own go, `send_stopped`).
		local held = waited
		if held then
			Reply.release(draft)
			draft.armed = nil
		end
		if Reply.arm(draft, gate, said, tern.now() :: number) then
			if held then save_now(roster) end
			if not Search.Focus.on_screen(roster, pane) then
				notice(roster, said)
			end
			return
		end
	end
	-- The field's text waits in it, for the turn's end or for a switch.
	local function hold()
		-- The field's arrow carries it, not an earlier quick reply's chip.
		-- The hold for the turn's end replaces one for a stop.
		Reply.release(draft)
		draft.after_turn, draft.held_source, draft.quick = true, source, nil
		draft.held_session = held_session
		draft.held_before = if agent.exact_session ~= held_session then agent.exact_session else nil
		draft.feed_working = held_session ~= nil and require("./lib/feed").turn(tern, held_session, pane, os.time()) == "working"
		Reply.keep_guess(draft)
		if ui.choosing == pane then
			ui.choosing = nil
		end
		save_now(roster)
		leave()
		back()
	end
	-- You pressed Send for a message, and changed it while it waited for a
	-- switch: a command, also a pasted one, needs a Send of its own.
	if waited and draft.after_switch ~= nil and composer and C.is_command(gate) then
		Reply.release(draft)
		draft.state, draft.detail, draft.failed_at = "failed", "Not sent: it is a command now. Send it again", os.time()
		save_now(roster)
		return
	end
	-- A slash command: omp refuses some while it works (lib/commands.luau
	-- `check`), which then wait in the field for the turn to end, and some
	-- would go to the model as a message, which never go.
	if composer and C.is_command(wanted) then
		local verdict, why = require("./lib/commands").check(wanted, Model.steers(agent) and Model.has_composer(agent))
		if verdict == "refuse" then
			-- A held command edited into one omp refuses: its wait ends.
			if waited then
				Reply.release(draft)
				draft.state, draft.detail, draft.failed_at = "failed", why or "omp would not run this", os.time()
				save_now(roster)
				if Search.Focus.on_screen(roster, pane) then return end
			end
			notice(roster, why or "omp would not run this")
			return
		elseif verdict == "hold" and prompt == nil then
			hold()
			return
		elseif verdict == "hold" then
			-- Nothing holds this one: the field keeps its own text.
			notice(roster, "omp refuses this while it works: choose it again when the turn ends")
			return
		end
	end
	-- A send while omp hands the context off (its field is free meanwhile,
	-- Reply.on_ack) stays in the field: Simul does not send it later for you,
	-- since only you can tell whether it still fits once the handoff ends. A
	-- command held for the turn's end (above) still waits as before.
	if composer and Reply.handing_off(draft) then
		notice(roster, "The handoff is still running: send it when it ends")
		return
	end
	if answer ~= nil or not Model.steers(agent) then
		-- An idle agent takes a plain reply, also one that stopped working
		-- while you picked a mode.
		mode = nil
		if ui.choosing == pane then
			ui.choosing = nil
		end
	elseif literal then
		notice(roster, "Wait for the turn to end before sending this answer")
		return
	elseif mode == nil and C.is_slash(wanted) and Model.has_composer(agent) then
		-- A slash command runs in omp at once, beside the turn: there is no
		-- queue to pick (user, 2026-11-04: "sending a /btw message is async
		-- so the queueing options shouldn't apply"). Code picks a way like a
		-- plain text: the block cannot tell omp from another agent, and the
		-- window sends omp's code through its composer whichever way it is.
		mode = "steer"
	elseif mode == nil and prompt ~= nil then
		-- Simul's own words (a crew's Land) are not in the field, so a choice
		-- of mode could not send them: they wait for the turn to end.
		mode = "follow_up"
	elseif mode == nil then
		ui.choosing = pane
		if not later or C.open_pane(ui) == pane then reveal_reply(roster, agent) end
		return
	end
	-- Another program has no omp composer: a working one takes only a stop and
	-- send.
	if answer == nil and mode ~= nil and mode ~= "interrupt" and not Model.has_composer(agent) then
		notice(roster, "Only omp takes a message while it works: use interrupt and send")
		return
	end
	if mode == "interrupt" then
		-- The turn stops first (act `interrupt`, omp's own esc); the text waits
		-- in its field and goes as a plain reply once the agent is at its
		-- prompt (`send_stopped`).
		if prompt ~= nil or blank(draft.buf.text) then
			return
		end
		-- The card stays with its agent through the stop and the send
		-- (`after_stop`): neither moves it as your act (lib/own_moves.luau).
		local identity = Route.identity(agent)
		identity.omp_session = held_session
		local stop = make_action(roster, "interrupt", pane, identity, if Reply.pictures(draft) then { images = true } else nil, nil, true)
		if stop == nil then
			return
		end
		Reply.release(draft)
		draft.stopping, draft.held_source, draft.quick = true, source, nil
		draft.stop_id = stop.id
		draft.held_session = held_session
		draft.held_before = if agent.exact_session ~= held_session then agent.exact_session else nil
		draft.feed_working = held_session ~= nil and require("./lib/feed").turn(tern, held_session, pane, os.time()) == "working"
		-- The stop replaces an earlier hold for the turn's end.
		draft.after_turn = nil
		-- The guess is your pick now: a new one does not replace it.
		Reply.keep_guess(draft)
		ui.choosing = nil
		save_now(roster)
		leave_editor(roster)
		back()
		return
	end
	-- A send that may have arrived asks once more: it could land twice. The
	-- same text as the last send goes at once (user, 2026-12-10: "the 'you
	-- sent this text before' and need to press send twice is annoying"). A
	-- quick reply asks only when it is the text that may have arrived, and so
	-- does the field's text beside one; its own warning is in `doubt` then. Both
	-- ask when a row above the field holds the text that may have arrived.
	local doubt = if prompt == nil then draft.doubt else nil
	if answer == nil and (draft.state == "unconfirmed" and (if prompt == nil then not Reply.foreign(draft, draft.buf.text) else prompt == draft.sent_text)
		or not later and Reply.unsure_row(draft, text)
		or doubt ~= nil and doubt.state == "unconfirmed" and doubt.text == draft.buf.text) and Reply.arm(draft, if pasted ~= nil then pasted else text, "May have arrived: send again to confirm", tern.now() :: number) then
		if not Search.Focus.on_screen(roster, pane) then
			notice(roster, (draft.armed :: { text: string, said: string }).said)
		end
		return
	end
	-- The card shows the role or the level you picked from the pick on. A
	-- message that would start a turn before omp is on it, or whose cache this
	-- roster still knows for the old model, waits. A command and code run beside
	-- the model.
	local to = if mode == nil and answer == nil and submitted == nil and code == nil and not later and not C.is_command(wanted)
		then require("./lib/v_cold").switching(tern, ui, agent, os.time()) else nil
	if to ~= nil then
		if prompt ~= nil then
			notice(roster, if to.till == nil and to.model == nil and to.role == nil then "Not sent: the agent still wakes. Send it again in a moment"
				else "Not sent: omp changes to the model you picked. Send it again in a moment")
			return
		end
		-- This Send has answered the doubt above.
		draft.doubt = nil
		if draft.state == "unconfirmed" then draft.state, draft.detail = "draft", nil end
		hold()
		draft.after_switch, draft.settle_at = to, tern.now() + C.TIME.feed_again_ms
		return
	end
	if #roster.outbox >= C.LIMIT.out_records then
		notice(roster, "Busy, try again")
		return
	end
	local begins: ("now" | "later")? = if after_stop then nil elseif later then "later" else "now"
	if answer == nil and not Reply.in_flight(draft) and require("./lib/v_cold").hold(roster, agent, wanted,
		function(submitted_text) do_send(roster, pane, prompt, mode, submitted_text, literal, still, source, after_stop, true, target) end,
		function(command) do_send(roster, pane, "/" .. command, nil, nil, nil, nil, nil, nil, true, nil, begins) end, still, prompt == nil, later) then
		if begins ~= nil then begins = "later" end
		-- The cold cache holds the text now, for your pick: a hold for the
		-- turn's end would send it again at the next look.
		if prompt == nil then Reply.release(draft) end
		save_now(roster)
		leave()
		back()
		return
	end
	local rollback, counter = Reply.send_rollback(draft), ui.counter
	local record, note_session = Reply.action(ui, draft, roster.pane, os.time(), prompt, answer, mode, submitted, agent.omp_session)
	if record == nil then
		if prompt ~= nil or Reply.in_flight(draft) then
			notice(roster, "The last send is still on its way")
		end
		return
	end
	back()
	if literal and record.payload ~= nil then record.payload.literal = true end
	-- The omp session the card showed: the window sends to no other. For some
	-- seconds after `/new` Tern names the new session while the card still has
	-- the old one's reply. A send after that refusal, or after a `/new` of this
	-- card's own, is for the session omp has. A held text has its own check.
	if record.payload ~= nil then
		local told = draft.left_session ~= nil and draft.left_session == shown
			and (prompt == nil or draft.left_text == record.payload.text)
		local own = draft.last_sent ~= nil and draft.sent_at ~= nil and os.time() - draft.sent_at < 30 and require("./lib/commands").leaves_session(draft.last_sent)
		record.payload.omp_session = if target ~= nil then target
			elseif told or own then nil
			elseif agent.exact_session ~= nil then shown
			else nil
	end
	-- A reply to a released worker (its lead closed or finished with it)
	-- makes it report to you, as Leave crew does, with no button; a command
	-- (`/…`) does not (CONTEXT.md: released worker).
	if agent.released and answer == nil and not C.is_slash(wanted) then
		require("./lib/crew_choice").save(tern, roster.list, agent, true, function(t) notice(roster, t) end, function()
			require("./lib/own_moves").note(roster.acted_at, { pane }, roster.list, Search.current(roster, os.time()), tern.now() :: number)
		end)
	end
	-- The draft (text, id, `sending`) is saved before the record is written:
	-- a reload in between brings the text back with a notice, never loses it.
	save_now(roster)
	local input_rev, editor, open = roster.input_rev, ui.editing, C.open_pane(ui)
	local view, sheet, page, search = ui.view, ui.sheet, ui.page, ui.search_open
	local waiting_for_note = false
	-- A held message (`submitted`) that stays here after its step: the card
	-- that folded at the step shows it.
	local function kept()
		local SendFold = require("./lib/send_fold")
		if submitted ~= nil and SendFold.release(roster, pane, true) then SendFold.tell(roster, pane) end
	end
	local function dispatch()
		if draft.id ~= record.id then
			Reply.move_ack(record.id, "not_sent")
			kept()
			return
		end
		-- (What omp gets, with a note of a move; a long one leaves the record for a file.)
		local goes = if answer == nil and code == nil and (literal or not C.is_command(wanted)) and record.payload ~= nil then record.payload.text else nil
		if not append(roster, record, nil, after_stop) then
			Reply.move_ack(record.id, "not_sent")
			rollback()
			-- Another draft may have sent while the note waited.
			if not note_session then ui.counter = counter end
			kept()
			save_now(roster)
			return
		end
		require("./lib/v_history").expect(ui, agent, record.id, goes)
		require("./lib/role_switch").sent(pane, draft)
		-- A menu's command sent beside a hold leaves that hold in place.
		if prompt == nil then
			Reply.release(draft)
		end
		-- Only the held send goes on from its step, not a command of a menu.
		if submitted ~= nil or step ~= nil then require("./lib/send_fold").take(roster, pane, record.id, step ~= nil) end
		if answer ~= nil then Route.Field.answered(ui, pane, "edit:" .. tostring(tern.now())) end
		if source ~= nil and answer == nil then
			local kind, key = string.match(source, "^(action):(.+)$")
			require("./lib/send_counts").add(tern, agent, kind or source, key, roster.settings.actions or {}, os.time())
		end
		-- The options show a dialog note until omp's list shows it.
		if answer ~= nil and answer.step == "note" and dialog ~= nil and live ~= nil then
			local key = tostring(pane)
			local answers = ui.answers
			if answers ~= nil and answers[key] ~= nil and answers[key].pick == "note" then
				answers[key] = nil
			end
			local held = ui.answer_input
			local n = if held ~= nil and held.pane == pane then tonumber(string.match(held.key, "^note(%d+)$")) else nil
			if held ~= nil and n ~= nil and held.before ~= nil then
				require("./lib/saving").start(ui, agent, held.before, n, text, record.id, os.time())
			end
		end
		-- The send still belongs to its draft, but the view belongs to
		-- whichever editor the person used while the note waited.
		if waiting_for_note and (roster.input_rev ~= input_rev or ui.editing ~= editor or (editor ~= nil and editor ~= pane)
			or C.open_pane(ui) ~= open or ui.view ~= view or ui.sheet ~= sheet or ui.page ~= page or ui.search_open ~= search) then
			return
		end
		-- The crew card keeps the member you are on through a later send of
		-- another one of that crew.
		local on = if later then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, ui.crew_active) else nil
		if on == nil or on.pane == pane or on.crew ~= agent.crew then
			Route.Crew.clear(ui, Search.current(roster, os.time()), pane)
		end
		if ui.choosing == pane then ui.choosing = nil end
		-- Leave the field so the card has its keys again.
		if prompt == nil and leave() and mode ~= nil then
			place_open(roster)
		end
		-- Only a plain reply ends the wait and folds the card, or the step
		-- that runs before it; the text of "interrupt and send" does not (the
		-- card stays with its agent). A later one folds nothing under find, a
		-- sheet or a page.
		if answer == nil and mode == nil and not after_stop and (literal or step ~= nil or not C.is_command(wanted))
			and not (later and step ~= "now" and (ui.search_open or ui.sheet ~= nil or ui.page ~= nil)) then
			fold_sent(roster, agent, record.id, nil, step ~= nil)
		end
	end
	waiting_for_note = Reply.hold_move(roster, record, note_session, dispatch)
	if not waiting_for_note then dispatch() end
end

send_stopped = function(roster: Roster): boolean
	local changed = false
	if roster.list == nil then
		return changed
	end
	require("./lib/after_dialog").run(roster)
	for _, draft in roster.ui.drafts do
		local resend = draft.resend
		local now = os.time()
		if resend ~= nil and resend.ready then
			-- omp gave the message back: the edited text goes in its place
			-- once the agent is at its prompt (a stopped turn can still be
			-- listed as working), or fails after TIME.stop_wait_s. The
			-- window sends it only while omp is still at that rewind.
			local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, draft.pane)
			if agent == nil or agent.state == "exited" or agent.state == "parked" then
				if agent == nil and not require("./lib/gone").is(roster.absent, roster.list, draft.pane, now, tern) then continue end
				local absent = if agent == nil then Reply.absent(roster.list, draft.pane) else nil
				if absent ~= nil then
					notice(roster, Reply.lost(resend.text or Reply.text(draft), absent, draft))
					draft.told = draft.buf.text
				end
				draft.resend = nil
				Reply.unhold(draft, agent, absent)
				save_now(roster)
				changed = true
			elseif not Model.steers(agent) and Model.can_send(agent) then
				draft.resend, changed = nil, true
				local text = resend.text or draft.buf.text
				if resend.key == nil then
					draft.state, draft.detail, draft.failed_at = "failed", "omp did not rewind: try again", now
				else
					-- The send stands for that rewind's message, and the
					-- window checks omp is still there (Reply.action takes
					-- `resending` with it, also after a cold cache's wait).
					draft.from_rewind, draft.resending = resend.key, true
					do_send(roster, draft.pane, nil, nil, text, nil, nil, "field", nil, true)
					if Reply.in_flight(draft) then
						require("./lib/resend").sent(draft.pane, text, now)
					end
				end
			elseif now - (resend.going or now) >= C.TIME.stop_wait_s + 15 then
				draft.resend, changed = nil, true
				draft.state, draft.detail, draft.failed_at = "failed", "The turn did not stop: try again", now
			end
		elseif resend ~= nil and resend.going ~= nil and now - resend.going > 16 then
			-- No rewind came back (a list that stands still draws no card).
			draft.rewinding, resend.going, resend.record, resend.text = nil, nil, nil, nil
			changed = true
			draft.state, draft.detail, draft.failed_at = "failed", "omp did not rewind: try again", now
		elseif draft.stopping or draft.after_turn then
			local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, draft.pane)
			local RoleSwitch = require("./lib/role_switch")
			-- The pick that the list does not show yet: a later one takes a
			-- message that waits for a switch with it.
			local to = if agent ~= nil and draft.after_switch ~= nil then RoleSwitch.pending(agent, draft.pane) else nil
			if to ~= nil then draft.after_switch = to end
			-- The hold is for the omp session it began in (/new, /resume).
			local held = draft.held_session
			-- Only the file that already lagged at the pick may lag now.
			-- Once it catches up, a return to that file is a real switch.
			if agent ~= nil and agent.exact_session == held then draft.held_before = nil end
			local moved = agent ~= nil and held ~= nil and (
				(not agent.guessed and agent.omp_session ~= nil and agent.omp_session ~= held)
				or (agent.exact_session ~= nil and agent.exact_session ~= held and agent.exact_session ~= draft.held_before))
			if agent == nil or Model.steers(agent) or not Model.can_send(agent) then
				draft.settle_at = nil
				-- A hold for the turn's end counts its limit from the end.
				if draft.after_turn then draft.stop_at = nil end
			end
			-- Back in its own session: a later list without the name is no doubt.
			if held ~= nil and agent ~= nil and agent.exact_session == held then draft.missed = nil end
			if Reply.text(draft) ~= "" and (agent == nil or agent.state == "exited" or agent.state == "parked") then
				if agent == nil then draft.missed = true end
				-- Another send of this draft's ends first.
				if Reply.in_flight(draft) or (agent == nil and not require("./lib/gone").is(roster.absent, roster.list, draft.pane, now, tern)) then continue end
				-- Its card is gone too.
				local absent = if agent == nil then Reply.absent(roster.list, draft.pane) else nil
				if absent ~= nil then
					notice(roster, Reply.lost(Reply.text(draft), absent, draft))
					draft.told = draft.buf.text
				end
				Reply.unhold(draft, agent, absent)
				save_now(roster)
				changed = true
			elseif agent ~= nil and draft.missed and (held == nil or agent.exact_session == nil) then
				-- Back from a list without it, with no session to tell that it
				-- is the agent the text was for.
				Reply.unhold(draft)
				save_now(roster)
				changed = true
			elseif Reply.text(draft) == "" then
				Reply.release(draft)
				changed = true
			elseif (draft.after_turn or moved) and Reply.in_flight(draft) then
				-- Another send (a menu's /switch) is on its way: the held
				-- command goes once it has an outcome.
				continue
			elseif moved then
				Reply.release(draft)
				draft.state, draft.detail, draft.failed_at = "failed", "Not sent: its session changed", os.time()
				save_now(roster)
				changed = true
			elseif not Model.steers(agent) and Model.can_send(agent) then
				if draft.after_switch ~= nil then
					local ViewCold = require("./lib/v_cold")
					if (to ~= nil and ViewCold.switching(tern, roster.ui, agent, now) ~= nil) or ViewCold.waking(tern, roster.ui, agent, draft.after_switch, now) then
						draft.settle_at = tern.now() + C.TIME.feed_again_ms
						continue
					elseif not RoleSwitch.on(require("./lib/feed").live(tern, agent, now, RoleSwitch.since(agent, draft.after_switch.woken)), draft.after_switch) then
						Reply.release(draft)
						draft.state, draft.detail, draft.failed_at = "failed", "Not sent: the agent is not on the model you picked", now
						save_now(roster)
						changed = true
						continue
					end
				end
				-- An image still being saved: the hold stays, "interrupt and
				-- send" too.
				if roster.pasting[draft.buf] ~= nil then continue end
				-- Another send of this draft's (a quick action's) ends first:
				-- the field takes no second one. One that gets no answer in
				-- time ends the wait instead.
				if Reply.in_flight(draft) then
					draft.waits_at = draft.waits_at or now
					if now - draft.waits_at < C.TIME.stop_wait_s then
						draft.settle_at = tern.now() + C.TIME.feed_again_ms
					else
						Reply.release(draft)
						notice(roster, "The waiting message was not sent: the send before it got no answer. It stays in the field")
						save_now(roster)
						changed = true
					end
					continue
				end
				if draft.waits_at ~= nil then draft.waits_at, draft.settle_at = nil, nil end
				-- Tern lists omp idle a little before it names a new
				-- session's file (/new). omp's feed tells: a turn it ended
				-- reads idle and the hold goes at once; through /new the old
				-- feed stays working, then goes. With no fresh feed the hold
				-- goes only if the agent is still at its prompt, in this
				-- session, TIME.settle_ms later. The window then reads the
				-- session file again before it types. `look` calls this again
				-- at `settle_at` (0: nothing more to wait for).
				local said = if held ~= nil then require("./lib/feed").turn(tern, held, draft.pane, os.time()) else nil
				if said == "working" or (said == "gone" and draft.feed_working) then
					draft.feed_working = true
					local now = os.time()
					draft.stop_at = draft.stop_at or now
					if now - draft.stop_at < C.TIME.stop_wait_s then
						draft.settle_at = tern.now() + C.TIME.feed_again_ms
					else
						Reply.release(draft)
						draft.state, draft.detail, draft.failed_at = "failed", "The turn did not stop", now
						save_now(roster)
						changed = true
					end
					continue
				end
				draft.feed_working = nil
				if said ~= "idle" then
					draft.settle_at = draft.settle_at or tern.now() + C.TIME.settle_ms
					if tern.now() < draft.settle_at then continue end
				end
				draft.settle_at = 0
				-- A held command keeps its hold until its send is in the
				-- outbox (`do_send` drops it then), so a send refused now is
				-- tried again at the next look.
				-- The text of "interrupt and send", or a command you typed
				-- while the agent worked: the card stays with its agent.
				-- A message that waited for a switch goes as any other.
				local after_stop = draft.stopping == true or (draft.after_turn == true and draft.after_switch == nil)
				draft.stopping, draft.stop_at = nil, nil
				changed = true
				do_send(roster, draft.pane, nil, nil, nil, nil, nil, draft.held_source, after_stop, true, held)
			elseif draft.stopping then
				-- The interrupt's ack says only that omp got its esc: a turn
				-- that goes on (a tool that cannot stop, or Tern still listing
				-- a refused prompt as working) keeps the text unsent, with why,
				-- instead of a stop glyph with no end.
				local now = os.time()
				draft.stop_at = draft.stop_at or now
				if now - draft.stop_at >= C.TIME.stop_wait_s then
					Reply.release(draft)
					draft.state, draft.detail, draft.failed_at = "failed", "The turn did not stop", now
					changed = true
				end
			end
		end
	end
	return changed
end

-- Answers ---------------------------------------------------------------------------------------

-- The agent a dialog act names (`answer=7:2` names 7; with no value, the card
-- in focus) and its dialog read from the pane, when an answer may go now: the
-- dialog is still there and no other answer to it is on its way.
local function dialog_target(roster: Roster, value: string?): (C.Agent?, C.Dialog?, C.Live?)
	local pane = tonumber(string.match(value or "", "^(%d+)")) or target_pane(roster, nil)
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	if agent == nil then
		return nil, nil, nil
	end
	local dialog, live = Model.live(agent)
	if dialog == nil or live == nil then
		notice(roster, "The question is gone")
		return nil, nil, nil
	end
	if Model.answering(roster.ui, agent) ~= nil then
		notice(roster, "An answer is on its way")
		return nil, nil, nil
	end
	return agent, dialog, live
end

-- One answer for the window (act `answer`): the payload names the question
-- and step the card shows, and the card marks it on its way. A form's
-- answers do not come here: the card holds them until Submit (`form_change`).
-- False when no record went.
local function send_answer(roster: Roster, agent: C.Agent, dialog: C.Dialog, live: C.Live, payload: { [string]: any }, pick: (number | string)?, note: number?): boolean
	payload.question, payload.step, payload.key = dialog.question, live.step, live.key
	-- A deck's card on top: a verdict that crossed another one refuses (lib/ask.luau
	-- `deck_plan`). The drawer's acts name the card they were drawn for.
	if live.deck ~= nil then payload.at = payload.at or live.deck.at end
	if live.deck ~= nil or payload.cancel == true then payload.ask = payload.ask or C.ask_id(dialog) end
	-- A question of omp's record takes its answer from here (`append`).
	local Drawer = require("./lib/drawer")
	local asked = Drawer.asked(roster, agent, dialog)
	local direct: { id: string, answer: any }? = nil
	if asked ~= nil then
		local answer = Drawer.answer(asked, agent, live, payload)
		if answer == nil then
			notice(roster, Drawer.STALE)
			return false
		end
		direct = { id = asked.id, answer = answer }
		Drawer.read(roster, agent)
	end
	local record = make_action(roster, "answer", agent.pane, Route.identity(agent), payload, nil, nil, nil, direct)
	if record == nil then
		return false
	end
	if payload.cancel == true and live.form then
		local store = roster.forms[agent.pane]
		if store ~= nil then store.sent_id = record.id end
	end
	-- This answer's flow takes over from the note shown on its way (the card
	-- keeps showing it: lib/saving.luau).
	require("./lib/saving").drop(roster.ui, roster.list, find_agent, agent.pane, true)
	-- A deck's verdict decides one card: the crew moves on at its Submit.
	local deck_step = live.deck ~= nil and payload.submit ~= true and payload.cancel ~= true
	-- An option that only changes omp's approval leaves the card where it is.
	local step_only = live.steps ~= nil and type(payload.pick) == "number" and live.steps[payload.pick] == true
	if payload.pick ~= "other" and payload.note == nil and not payload.back and not payload.show and payload.tab == nil and not deck_step and not step_only then
		-- Neither a move to another tab nor a Cancel is an answer.
		if payload.tab_to == nil and payload.cancel ~= true then
			Route.Field.answered(roster.ui, agent.pane, "edit:" .. tostring(tern.now()))
		end
		Route.Crew.clear(roster.ui, Search.current(roster, os.time()), agent.pane)
	end
	local answers = roster.ui.answers or {}
	roster.ui.answers = answers
	local shown = agent.dialog or dialog
	answers[tostring(agent.pane)] = { id = record.id, question = shown.question, step = if shown.live ~= nil then shown.live.step else live.step, pick = pick, note = note, done = false, at = os.time(), key = if shown.live ~= nil then shown.live.key else live.key, since = agent.since, ask = payload.ask }
	-- The Review's Submit, or the pick or checks of an ask's only question
	-- (a deck's card is one of several, whatever it shows).
	local only = live.step == "question" and (live.of or 1) <= 1 and live.deck == nil and not step_only
	if payload.submit == true or (only and (type(payload.pick) == "number" or payload.picks ~= nil)) then
		fold_sent(roster, agent, record.id)
	end
	return true
end

-- A multi-select question's checks as the card shows them, kept for the
-- question: the list's at the first tap.
local function checks_for(roster: Roster, agent: C.Agent, dialog: C.Dialog, live: C.Live): { boolean }
	local checks = roster.ui.checks or {}
	roster.ui.checks = checks
	local key = tostring(agent.pane)
	local held = checks[key]
	if held == nil or held.question ~= dialog.question or (held.ask ~= nil and held.ask ~= AskKeys.id(dialog, live)) then
		held = { question = dialog.question, ask = AskKeys.id(dialog, live), picked = table.clone(live.picked) }
		checks[key] = held
	end
	return held.picked
end

-- A tap on an option (`answer=<pane>:<n>`, `answer-check=<pane>:<n>`, ⌃n): a
-- single-select question takes it as its answer at once; on a multi-select
-- one it checks or unchecks the option, and the button sends the checks.
local function answer_option(roster: Roster, value: string?, n: number?)
	local agent, dialog, live = dialog_target(roster, value)
	if agent == nil or dialog == nil or live == nil or live.step ~= "question" then
		return
	end
	local row, drawn = string.match(value or "", "^%d+:(%d+):?(.*)$")
	local at = tonumber(row) or n
	if at == nil or dialog.options[at] == nil then
		return
	end
	local refused = Model.call_refusal(roster.ui, agent, live, drawn, tern.now() :: number)
	if refused ~= nil then
		notice(roster, refused)
		return
	end
	if live.deck ~= nil and require("./lib/drawer").asked(roster, agent, dialog) ~= nil then
		-- A recorded deck keeps its verdicts on the card, so none goes as a pick.
		local act = ({ "drawer-yes", "drawer-no", "drawer-skip" })[at]
		if act ~= nil then require("./lib/drawer").act(roster, act, tostring(agent.pane)) end
		return
	end
	if live.multi then
		local picked = checks_for(roster, agent, dialog, live)
		picked[at] = not (picked[at] == true)
		return
	end
	send_answer(roster, agent, dialog, live, { pick = at, label = dialog.options[at] }, at)
end

-- The dialog's button (`answer-go=<pane>`, ⌥⏎): a multi-select question's
-- checks with its Next or Submit, the review's Submit, a hidden question's
-- Show; a form's Next or Submit changes the card's own answers, and a Submit
-- with no error sends them (`form_change`). A console's Show has its own act
-- (`console-show`), so a dialog that replaced the console never takes it.
local function answer_go(roster: Roster, value: string?)
	local held = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(string.match(value or "", "^(%d+)")) or target_pane(roster, nil))
	if held ~= nil then
		local asked, shown = Model.live(held)
		if shown ~= nil and shown.form then
			local drawn = string.match(value or "", "^%d+:(.+)$")
			if drawn ~= nil and not require("./lib/drawer").current_button(roster, held, asked, shown, drawn) then return end
		end
		if asked ~= nil and shown ~= nil and require("./lib/drawer").unfold(roster.ui, held, asked, shown) then
			select_pane(roster, held.pane, nil, "ask")
			return
		end
		if shown ~= nil and shown.form == true and (shown.step == "question" or shown.step == "review") then
			if not require("./lib/drawer").commit_open(roster, held.pane) then
				return
			end
			form_change(roster, held, if shown.step == "review" then { submit = true } else { go = true })
			return
		end
	end
	local agent, dialog, live = dialog_target(roster, value)
	if agent == nil or dialog == nil or live == nil then
		return
	end
	-- `answer-go=<pane>:<id>` names the question its button was drawn for.
	local refused = if live.key == nil and live.step ~= "console"
		then Model.call_refusal(roster.ui, agent, live, string.match(value or "", "^%d+:(.+)$"), tern.now() :: number) else nil
	if refused ~= nil then
		notice(roster, refused)
		return
	end
	if live.step == "question" and live.multi then
		local picked = checks_for(roster, agent, dialog, live)
		local picks: { number } = {}
		for n = 1, #dialog.options do
			if picked[n] == true then
				table.insert(picks, n)
			end
		end
		send_answer(roster, agent, dialog, live, { picks = picks, count = #dialog.options }, nil)
	elseif live.step == "review" then
		send_answer(roster, agent, dialog, live, { submit = true }, nil)
	elseif live.step == "hidden" then
		send_answer(roster, agent, dialog, live, { show = true }, nil)
	end
end

-- The card opens with its field in focus, for the text omp's own field takes.
local function open_field(roster: Roster, agent: C.Agent)
	local ui = roster.ui
	select_pane(roster, agent.pane, nil, "field")
	Route.Field.of(ui, agent, os.time())
	ui.editing = agent.pane
	local editor = (require("./lib/v_drawer").field_base(ui, agent) or (card_path(roster, agent) .. Model.editor_suffix(ui, agent))) .. ".editor"
	queue_frame(roster, { editor }, editor)
end

-- A form's option (`answer-field=<pane>:<field>:<n>`): the card's answer
-- picks it (a check toggles); nothing goes until Submit.
local function answer_form_option(roster: Roster, value: string?)
	local pane, fi, n = string.match(value or "", "^(%d+):(%d+):(%d+)$")
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(pane))
	if agent == nil or fi == nil or n == nil or not require("./lib/drawer").commit_open(roster, agent.pane) then
		return
	end
	form_change(roster, agent, { field = tonumber(fi), pick = tonumber(n) })
end

-- A tap on a form's text field, or its choice's own answer (field key
-- f<n>): the card's field opens with what the card's answer holds; its send
-- keeps the text there (`form_text`). A tap on Other picks it at once, as
-- omp does (a radio's pick leaves it); a field that closes blank puts the
-- pick back (`form_text`, `answer_back`).
local function answer_form_field(roster: Roster, agent: C.Agent, fi: number)
	if not require("./lib/drawer").commit_open(roster, agent.pane, "f" .. fi, nil, true) then
		return
	end
	local state = form_store(roster, agent)
	if state == nil then
		return
	end
	local FormAnswers = require("./lib/form_answers")
	FormAnswers.apply(state, { field = fi, other = true })
	FormAnswers.show(state, agent)
	local dialog, live = Model.live(agent)
	local field = if live ~= nil and live.step == "question" and live.fields ~= nil then live.fields[fi] else nil
	if dialog == nil or field == nil or (field.kind ~= "text" and not field.other) then
		return
	end
	local index = state.spec.tabs[state.tab].fields[fi]
	local asked = state.spec.fields[index]
	local secret = asked ~= nil and asked.password == true
	-- The one that was open is saved already (`commit_open`).
	if Model.answer_input_key(roster.ui, agent) ~= "f" .. fi then Route.Field.close(roster.ui, agent) end
	roster.ui.answer_input = { pane = agent.pane, question = dialog.question, key = "f" .. fi, form = state.key, card = C.ask_id(dialog), secret = secret or nil }
	-- The field starts from the card's answer, unless you typed in it.
	local draft, made = Route.Field.of(roster.ui, agent, os.time())
	if made or (draft.buf.undo == nil and draft.buf.text == (draft.seed or "")) then
		local value = FormAnswers.value(asked, state.fields[index])
		TextEdit.set(draft.buf, if field.kind == "text" then value.text else value.own)
		draft.seed = draft.buf.text
	end
	draft.secret = secret or nil
	open_field(roster, agent)
end

-- Other… (`answer-other=<pane>`, ⇥): omp opens its own field (a pick of
-- `other`) and the card opens with its field in focus for the answer; when
-- omp's field is open already (for an answer of your own or a note), only the
-- card's field.
local function answer_other(roster: Roster, value: string?)
	local pane = tonumber(string.match(value or "", "^(%d+)")) or target_pane(roster, nil)
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	if agent == nil then
		return
	end
	local dialog, live = Model.live(agent)
	if dialog == nil or live == nil then
		notice(roster, "The question is gone")
		return
	end
	if live.step == "question" then
		if not live.other or not require("./lib/drawer").commit_open(roster, agent.pane, nil, nil, true) then
			return
		end
		local target, d, l = dialog_target(roster, tostring(agent.pane))
		if target == nil or d == nil or l == nil then
			return
		end
		send_answer(roster, target, d, l, { pick = "other" }, "other")
		if Model.answering(roster.ui, agent) == nil then
			return
		end
		roster.ui.answer_input = { pane = agent.pane, question = dialog.question, key = "other", before = dialog }
	elseif live.step ~= "custom" and live.step ~= "note" then
		return
	end
	open_field(roster, agent)
end

-- A note on an option (`answer-note=<pane>:<n>`, its note field): omp opens
-- its field for the note on that option, and the card opens with its field in
-- focus for it. omp sends a note only with its option picked, so a note on a
-- multi-select question also checks the option on the card. A form's
-- (`<pane>:<field>:<n>`) opens the card's own field: the note stays in the
-- card's answers until Submit (`form_text`).
local function answer_note(roster: Roster, value: string?)
	local form_pane, fi, on = string.match(value or "", "^(%d+):(%d+):(%d+)$")
	if form_pane ~= nil then
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(form_pane))
		if agent ~= nil and not require("./lib/drawer").commit_open(roster, agent.pane, nil, nil, true) then
			return
		end
		local state = if agent ~= nil then form_store(roster, agent) else nil
		if agent == nil or state == nil then
			if agent == nil then
				notice(roster, "Answer this form in its pane")
			end
			return
		end
		require("./lib/form_answers").show(state, agent)
		local dialog, live = Model.live(agent)
		local group, at = tonumber(fi) :: number, tonumber(on) :: number
		local field = if live ~= nil and live.fields ~= nil then live.fields[group] else nil
		if dialog == nil or field == nil or field.options[at] == nil or (field.disabled ~= nil and field.disabled[at]) then
			return
		end
		-- The field opens with the option's note, as omp's own note editor does.
		Route.Field.close(roster.ui, agent)
		roster.ui.answer_input = { pane = agent.pane, question = dialog.question, key = "note" .. at, group = group, form = state.key, card = C.ask_id(dialog) }
		local draft, made = Route.Field.of(roster.ui, agent, os.time())
		if made then
			local index = state.spec.tabs[state.tab].fields[group]
			local value = require("./lib/form_answers").value(state.spec.fields[index], state.fields[index])
			TextEdit.set(draft.buf, value.notes[tostring(at)] or "")
			draft.seed = draft.buf.text
		end
		open_field(roster, agent)
		return
	end
	local agent, dialog, live = dialog_target(roster, value)
	if agent == nil or dialog == nil or live == nil or live.step ~= "question" then
		return
	end
	local at = tonumber(string.match(value or "", "^%d+:(%d+)$"))
	local label = if at ~= nil then dialog.options[at] else nil
	if at == nil or label == nil then
		return
	end
	-- omp takes one note after the other.
	if Route.Field.sending(roster.ui, agent.pane) then
		notice(roster, "The last note is still on its way")
		return
	end
	if not require("./lib/drawer").commit_open(roster, agent.pane, nil, nil, true) then
		return
	end
	send_answer(roster, agent, dialog, live, { note = at, label = label }, "note", at)
	if Model.answering(roster.ui, agent) == nil then
		return
	end
	local shown = agent.dialog or dialog
	roster.ui.answer_input = { pane = agent.pane, question = shown.question, key = "note" .. at, before = shown }
	if live.multi then
		checks_for(roster, agent, dialog, live)[at] = true
	end
	-- The field opens with the option's note, as omp's own note editor does
	-- (user, 2026-11-13: a second note on the same option opened blank).
	-- A note before it that did not go is no text of this one: it is a row.
	Route.Field.leave(roster.ui, agent.pane)
	local noted = Route.Field.of(roster.ui, agent, os.time())
	TextEdit.set(noted.buf, if live.note ~= nil and live.note.n == at then live.note.text else "")
	noted.seed = noted.buf.text
	open_field(roster, agent)
end

-- Back to the options (`answer-back=<pane>`, esc in the field): omp's own
-- field closes as its Keep does, and what the card's field held goes. Before
-- omp's field shows (a note or Other… on its way), the card's field closes
-- at once and the back goes when the field shows (`cancel`, `adopt`).
answer_back = function(roster: Roster, value: string?)
	local pane = tonumber(string.match(value or "", "^(%d+)")) or target_pane(roster, nil)
	-- The card's own field of a form (a note, a text field, Other's): it
	-- closes, and the card's answer stays as it was (an Other the tap that
	-- opened its field picked, with no text yet, goes again).
	local waiting = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	if waiting ~= nil and Model.form_field_open(roster.ui, waiting) then
		local fi = tonumber(string.match(Model.answer_input_key(roster.ui, waiting), "^f(%d+)$"))
		local store = roster.forms[waiting.pane]
		if fi ~= nil and store ~= nil then
			local FormAnswers = require("./lib/form_answers")
			FormAnswers.apply(store, { field = fi, other = false })
			FormAnswers.show(store, waiting)
		end
		Route.Field.close(roster.ui, waiting)
		roster.ui.answer_input = nil
		if roster.ui.editing == waiting.pane then
			leave_editor(roster)
		end
		return
	end
	local pending = if waiting ~= nil then Model.answering(roster.ui, waiting) else nil
	if waiting ~= nil and pending ~= nil and (pending.pick == "note" or pending.pick == "other") and pending.cancel ~= true then
		Route.Field.close(roster.ui, waiting)
		pending.cancel = true
		if roster.ui.editing == waiting.pane then
			leave_editor(roster)
		end
		return
	end
	local agent, dialog, live = dialog_target(roster, value)
	if agent == nil or dialog == nil or live == nil or (live.step ~= "custom" and live.step ~= "note") then
		return
	end
	if roster.ui.editing == agent.pane then
		leave_editor(roster)
	end
	-- The options the field opened from show at once (`back_to`), until the
	-- list shows omp's (user, 2026-11-13: "esc has a delay").
	local held = roster.ui.answer_input
	local before = if held ~= nil and held.pane == agent.pane and held.before ~= nil and held.before.question == dialog.question then held.before else nil
	local key = Route.Field.key(roster.ui, agent)
	if send_answer(roster, agent, dialog, live, { back = true }, "back") then
		if key ~= nil then Route.Field.close(roster.ui, agent, key) end
		local answer = if roster.ui.answers ~= nil then roster.ui.answers[tostring(agent.pane)] else nil
		if before ~= nil and answer ~= nil then
			local shown = table.clone(before);
			(shown :: any).back = true
			answer.back_to = shown
			agent.dialog = shown
		end
	end
end

-- The dialog keys (lib/ask_keys.luau) ---------------------------------------------------------

-- ⇥ on a card that shows a dialog (`dialog-focus`): the card opens and its
-- dialog takes the keys, the cursor on the recommended option.
local function ask_focus(roster: Roster)
	local pane = target_pane(roster, nil)
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	if agent == nil then
		return
	end
	local dialog, live = Model.live(agent)
	if dialog == nil or live == nil then
		return
	end
	select_pane(roster, agent.pane, nil, "ask")
	if require("./lib/drawer").unfold(roster.ui, agent, dialog, live) then
		return
	end
	AskKeys.focus(roster.ui, agent, dialog, live)
end

-- The card whose dialog has the keys, its dialog, and the stop under the cursor.
local function ask_stop(roster: Roster): (C.Agent?, C.Dialog?, C.Live?, AskKeys.Stop?)
	local held = roster.ui.ask_keys
	local agent = if held ~= nil then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, held.pane) else nil
	if agent == nil then
		return nil, nil, nil, nil
	end
	local dialog, live = Model.live(agent)
	if dialog == nil or live == nil then
		return nil, nil, nil, nil
	end
	local at = AskKeys.at(roster.ui, agent, dialog, live)
	return agent, dialog, live, if at ~= nil then AskKeys.stops(dialog, live)[at] else nil
end

-- Scrolls the open card to the row under the cursor, if it is out of view:
-- after a render drew the cursor in a new place (a key, or the next question).
local function ask_reveal(roster: Roster)
	if roster.ui.ask_keys == nil then
		roster.ask_shown = nil
		return
	end
	local agent, dialog, live, stop = ask_stop(roster)
	local shown = if agent ~= nil and dialog ~= nil and live ~= nil then AskKeys.where(roster.ui, agent, dialog, live) else nil
	if shown == roster.ask_shown then return end
	roster.ask_shown = shown
	if agent ~= nil and live ~= nil and stop ~= nil then
		local path = require("./lib/v_drawer").stop_path(roster.ui, agent, live, stop, card_path(roster, agent))
		if path ~= nil then queue_frame(roster, { path }, nil, "nearest") end
	end
end

-- space (`dialog-pick`): the option under the cursor as a tap on it does (a
-- single-select question's answer, a check, a form's pick), or the field of
-- your own opens; on the review or a hidden question, its button.
local function ask_pick(roster: Roster)
	local agent, _, live, stop = ask_stop(roster)
	if agent == nil or live == nil then
		return
	end
	local pane = tostring(agent.pane)
	if live.step ~= "question" then
		answer_go(roster, pane)
	elseif stop == nil then
		return
	elseif stop.kind == "other" then
		answer_other(roster, pane)
	elseif stop.kind == "field" then
		answer_form_field(roster, agent, stop.fi :: number)
	elseif live.form then
		answer_form_option(roster, string.format("%s:%d:%d", pane, stop.fi :: number, stop.n :: number))
	else
		answer_option(roster, string.format("%s:%d:%s", pane, stop.n :: number, live.key or ""))
	end
end

-- The Return key setting's send key (`dialog-send`): a single-select question
-- takes the option under the cursor; checks, a form's tab, the review and a
-- hidden question go with their button.
local function ask_send(roster: Roster)
	local agent, _, live = ask_stop(roster)
	if agent == nil or live == nil then
		return
	end
	if live.step == "question" and not live.multi and not live.form then
		ask_pick(roster)
	else
		answer_go(roster, tostring(agent.pane))
	end
end

-- h l ← → ⇥ ⇧⇥ (`dialog-tab`), or the card's back button (`answer-prev`): the
-- previous or next question, as omp's own keys; a form's tab is the card's
-- own (`form_change`).
local function tab_step(roster: Roster, pane: number, n: number)
	local form_agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	if form_agent ~= nil then
		local _, shown = Model.live(form_agent)
		if shown ~= nil and shown.form == true then
			if not require("./lib/drawer").commit_open(roster, pane) then
				return
			end
			form_change(roster, form_agent, { tab = n })
			return
		end
	end
	local agent, dialog, live = dialog_target(roster, tostring(pane))
	if agent == nil or dialog == nil or live == nil then
		return
	end
	-- A deck has no tabs: its Back would only be refused.
	if live.deck ~= nil or (live.step ~= "review" and (live.step ~= "question" or (live.of or 0) < 2)) then
		return
	end
	send_answer(roster, agent, dialog, live, { tab = n }, nil)
end

local function ask_tab(roster: Roster, n: number)
	local held = roster.ui.ask_keys
	if held ~= nil then
		tab_step(roster, held.pane, n)
	end
end



local function do_reply(roster: Roster, pane: number)
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	if agent == nil or not Model.can_send(agent) then
		return
	end
	local ui = roster.ui
	select_pane(roster, pane, nil, "field")
	Reply.draft(ui, agent, os.time())
	ui.editing = pane
	-- Reveal the editor itself (a long open question pushes it below the fold),
	-- then focus it, in one frame call.
	local editor = card_path(roster, agent) .. ".reply.editor"
	queue_frame(roster, { editor }, editor)
end

-- A tap names the action it showed. ⌃n always means the n-th button the
-- card shows now, even while the editor hides the row.
-- To a working agent, text goes as a steer or, set to go after its
-- turn, to omp's follow-up queue; a command omp refuses while it works waits
-- in the field for the turn's end, as a typed one does (lib/commands.luau
-- `check`).
local function do_quick(roster: Roster, pane: number, n: number, tap: string?)
	local ui = roster.ui
	if ui.view == "agents" and roster.leaving_at[pane] ~= nil then return end
	local agent = Route.Crew.agent(Search.current(roster, os.time()), pane)
	if agent == nil or not Model.can_send(agent) or Model.answer_field(ui, agent) then return end
	local actions = roster.settings.actions
	local Quick = require("./lib/quick")
	local at: number? = nil
	if tap ~= nil then
		if not C.card_on_screen(ui, pane) or ui.editing == pane or require("./lib/v_cold").held(ui, pane) then return end
		-- The card also omits plain replies to an open question, advice
		-- beside a recommendation, and steers without an omp composer.
		for _, item in Quick.items(actions, agent, Quick.no_plain(agent)) do
			if item.n == n and require("./lib/v_quick").tap(agent, n, item.a) == tap then
				at = n
				break
			end
		end
	else
		at = Quick.at_key(actions, agent, Quick.no_plain(agent), n)
	end
	if at == nil then return end
	local a = actions[at]
	local text = a.prompt
	local wanted = C.reply_text(agent.program, text)
	local steering = Model.steers(agent)
	local draft = Reply.draft(roster.ui, agent, os.time())
	local via = "action:" .. require("./lib/send_counts").id(a)
	if steering and C.is_command(wanted) and require("./lib/commands").check(wanted, true) == "hold" then
		if Reply.typed(draft) == "" and not Reply.in_flight(draft) and not draft.stopping and not draft.after_turn then
			-- The field would keep the command while an image is saved.
			if roster.pasting[draft.buf] ~= nil then
				notice(roster, Images.PASTING)
				return
			end
			Reply.replace(draft, text)
			do_send(roster, pane, nil, nil, nil, nil, nil, via)
		else
			-- The field keeps your text, so the command cannot wait in it.
			notice(roster, if Reply.in_flight(draft) then "The last send is still on its way"
				else "omp refuses this while it works: choose it again when the turn ends")
		end
		return
	end
	do_send(roster, pane, text, if not steering then nil elseif a.mode == "after" and not C.is_slash(wanted) then "follow_up" else "steer", nil, nil, nil, via)
	-- The send names its action, so its button shows it (lib/v_quick.luau).
	if Reply.in_flight(draft) and draft.sent_text == text then
		draft.quick = at
	end
end

local function edit_key(roster: Roster, key: any)
	local ui = roster.ui
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, ui.editing)
	if agent == nil then
		leave_editor(roster)
		return
	end
	local draft = Route.Field.of(ui, agent, os.time())
	local before, was = draft.buf.text, Reply.console(draft)
	local result, payload = Reply.key(draft, key, roster.settings.return_key, require("./lib/return_key").key_touch(ui))
	if draft.buf.text ~= before then
		Reply.bind_console(draft, Model.console_input(agent), before, was, key)
	end
	-- An edit of the text closes the choice after a send (lib/v_card.luau
	-- `mode_row`): the arrow comes back for the new text.
	if draft.buf.text ~= before and ui.choosing == agent.pane then
		ui.choosing = nil
	end
	local quick = if result ~= nil then tonumber(string.match(result, "^quick:(%d+)$")) else nil
	-- A field that closes while you type keeps your next keys off the card
	-- (lib/text_leave.luau); your own send or esc is no such close.
	local TextLeave = require("./lib/text_leave")
	if result == "send" or result == "leave" or quick ~= nil then
		TextLeave.release(roster)
	elseif TextLeave.typing(key) then
		TextLeave.typed(roster, agent.pane, tern.now())
	end
	if result == "send" then
		do_send(roster, agent.pane, nil, nil, nil, nil, nil, "field")
	elseif quick ~= nil then
		-- A dialog's field takes no quick reply: its agent waits on the dialog.
		if Model.can_send(agent) then
			do_quick(roster, agent.pane, quick)
		end
	elseif result == "leave" and draft.resend ~= nil and draft.resend.going == nil then
		-- esc while you edit a resend's message: the field gets back what it held.
		require("./lib/resend").cancel(draft)
	elseif result == "leave" then
		leave_editor(roster)
		-- The keyboard goes down: the open card takes its place again (the
		-- resize hook does too, but it does not always come).
		place_open(roster)
	elseif result == "cut" then
		copy_text(roster, Images.copied(payload, draft.buf))
	elseif result == nil then
		-- The field grows a line at a time as text comes in.
		reveal_reply(roster, agent)
	end
end

-- The new-agent message or the reply (or dialog answer) being typed.
-- The draft, when the field has one.
local function paste_target(roster: Roster): (any?, C.Draft?)
	local ui = roster.ui
	local sheet = ui.sheet
	if sheet ~= nil then
		local extra = Route.extra(sheet)
		if sheet.kind == "new" and extra.step == 2 and extra.form ~= nil and extra.pending == nil then
			return extra.form.prompt, nil
		end
		return nil, nil
	end
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, ui.editing)
	if agent == nil then
		return nil, nil
	end
	local draft = Route.Field.of(ui, agent, os.time())
	return draft.buf, draft
end

-- Puts an image's token (`path`), or a long pasted text's (`text`;
-- lib/pastes.luau), at the field's cursor. A paste whose file cannot be
-- written goes in as text.
local function attach_token(roster: Roster, buf: any, draft: C.Draft?, path: string?, text: string?)
	-- Saved after its field went (its question ended): it joins no other text.
	if draft ~= nil and not Route.Field.alive(roster.ui, draft) then
		notice(roster, "Its field is gone: the image is not attached")
		return
	end
	-- An attachment is an edit: it ends a cold hold, as a typed key does,
	-- before its token takes the text the hold gives back.
	if draft ~= nil then require("./lib/v_cold").cancel(roster, draft.pane, "the draft changed") end
	local token: string? = nil
	if text ~= nil then
		roster.pastes += 1
		token = require("./lib/pastes").attach(buf, text, os.time(), roster.pastes, roster.ui.gen)
		if token == nil then
			local Pastes = require("./lib/pastes")
			-- The folder is not known yet, or was refused: ask again for the next paste.
			Pastes.start(tern.process.run, tern.plugin.dir .. "/tools/private-dir.sh")
			local why = Pastes.why()
			notice(roster, "Could not keep the pasted text in a file: it is in the field" .. (if why ~= nil then ". " .. why .. ". Check that folder's owner and mode" else ""))
			token = Pastes.clean(text)
		end
	elseif path ~= nil then
		roster.attached_at[path] = tern.now() :: number
		token = Images.attach(buf, TextEdit.before(buf), path)
	end
	if token == nil then
		return
	elseif draft ~= nil then
		-- Text typed for a console stays its answer.
		local before, was = draft.buf.text, Reply.console(draft)
		Reply.insert(draft, token)
		local owner = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, draft.pane)
		Reply.bind_console(draft, if owner ~= nil then Model.console_input(owner) else nil, before, was)
	else
		TextEdit.insert(buf, token)
	end
end

-- A paste into a text field. An image: Tern gives the block no image, only
-- a paste with no text (or a copied file's path), so the Mac's clipboard
-- image is saved to a file (tools/clip-image.sh) and the field mentions it.
-- A long text (lib/pastes.luau `Pastes.big`) goes to a file and the field
-- holds its token. False for a short text, or when no field takes it: the
-- paste goes on as a key.
local function paste_into(roster: Roster, key: any): boolean
	if key.name ~= "paste" then
		return false
	end
	local text = if type(key.text) == "string" then key.text else ""
	local buf, draft = paste_target(roster)
	if buf == nil then
		return false
	end
	if draft ~= nil then require("./lib/text_leave").typed(roster, draft.pane, tern.now()) end
	-- A console's field takes a paste as typed text (lib/native.luau): a
	-- path stays a path, and a clipboard image goes nowhere. So does a form's
	-- password field: a long one must not go to a file.
	local owner = if draft ~= nil then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, draft.pane) else nil
	local console = if owner ~= nil then Model.console_input(owner) else nil
	if draft ~= nil and (console ~= nil or draft.secret) then
		if text ~= "" then
			local before, was = draft.buf.text, Reply.console(draft)
			Reply.insert(draft, text)
			Reply.bind_console(draft, console, before, was)
		end
		return true
	end
	local path = Images.pasted_path(text)
	local long = text ~= "" and path == nil and require("./lib/pastes").big(text)
	if text ~= "" and path == nil and not long then
		return false
	end
	if long then
		attach_token(roster, buf, draft, nil, text)
		return true
	elseif path ~= nil then
		attach_token(roster, buf, draft, path)
		return true
	end
	-- The script picks the file: a new one under a unique name in this
	-- user's own folder (tools/private-dir.sh).
	local argv = { "/bin/bash", tern.plugin.dir .. "/tools/clip-image.sh" }
	-- A tile spins under the field until the file is saved: from the iPhone,
	-- the Mac's clipboard waits for Universal Clipboard to bring the image.
	local settled = Images.hold(roster.pasting, buf)
	local started, err = pcall(tern.process.run, argv, { timeout_ms = 10000 }, function(result: ProcessResult, _cx: any)
		settled()
		local saved = string.match(result.stdout, "^(/[^\n]+)")
		if result.status == 0 and saved ~= nil then
			attach_token(roster, buf, draft, saved)
		elseif result.status == 2 then
			-- From the iPhone this means Universal Clipboard brought nothing: the
			-- phone's own clipboard can still hold the image (Tern gives the
			-- block no image of a paste), so name the Mac's clipboard.
			notice(roster, "The Mac's clipboard holds no image")
		else
			notice(roster, Images.save_failure(result.stderr))
			tern.log.warn("simul roster: clip-image.sh failed", result.status, result.stderr)
		end
		pcall(function()
			roster.cx:render()
			roster.cx:save()
		end)
	end)
	if not started then
		settled()
		notice(roster, "Could not save the clipboard's image")
		warn_once("clip-image", "cannot run clip-image.sh", tostring(err))
	end
	return true
end

-- An image the inbox gave, gone from the field `buf`, goes back there to
-- be offered again: a copy, as a send on its way can still name the file.
local function give_back_inbox(roster: Roster, buf: any, path: string)
	local name = roster.inbox_from[path]
	if name == nil or table.find(Images.paths(buf), path) ~= nil then
		return
	end
	roster.inbox_from[path] = nil
	require("./lib/inbox").give_back({ { path = path, name = name } }, true)
	require("./lib/inbox_offer").returned(name)
end

-- The × on an image or a long paste removes its token or mention; a way on
-- a paste's tile (`|p<n>:<mode>`, act `paste-mode`) sets how it goes. The
-- field is `r<pane>` (a reply) or `f` (the new-agent prompt).
local function unattach(roster: Roster, value: string?)
	local field, n_text = string.match(value or "", "^(.*)|([tmp]%d+[:%a]*)$")
	if field == nil then
		return
	end
	local ui = roster.ui
	local buf: any, draft: C.Draft? = nil, nil
	local kind, rest = string.sub(field, 1, 1), string.sub(field, 2)
	if kind == "f" then
		local sheet = ui.sheet
		local form = if sheet ~= nil and sheet.kind == "new" then Route.extra(sheet).form else nil
		buf = if form ~= nil then form.prompt else nil
	elseif kind == "r" then
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(rest))
		draft = if agent ~= nil then Route.Field.get(ui, agent) else ui.drafts[rest]
	end
	if draft ~= nil then
		buf = draft.buf
	end
	if buf == nil then
		return
	end
	local kind_n, n, mode = string.match(n_text, "^([tmp])(%d+):?(%a*)$")
	local text: string? = nil
	local path: string? = nil
	if kind_n == "p" and mode ~= "" then
		require("./lib/pastes").set_mode(buf, tonumber(n) :: number, mode :: string)
		return
	elseif kind_n == "p" then
		text = require("./lib/pastes").without_token(buf.text, tonumber(n) :: number)
	elseif kind_n == "t" then
		text = Images.without_token(buf.text, tonumber(n) :: number)
		path = (buf.images or {})[tonumber(n) :: number]
	elseif kind_n == "m" then
		path = Images.mentioned(buf.text)[tonumber(n) :: number]
		text = if path ~= nil then Images.without(buf.text, path) else nil
	end
	if text == nil then
		return
	end
	if draft ~= nil then
		-- A removed attachment is an edit: text typed for a console stays its
		-- answer.
		local before, was = draft.buf.text, Reply.console(draft)
		Reply.replace(draft, text)
		local owner = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, draft.pane)
		Reply.bind_console(draft, if owner ~= nil then Model.console_input(owner) else nil, before, was)
	else
		TextEdit.set(buf, text)
	end
	if path ~= nil then
		give_back_inbox(roster, buf, path)
	end
end

-- Jumps to an agent (lib/jump.luau): a window of this machine by the jump link
-- (`C.jump_url`), the phone by Tern's own `focus`. The fixture's agents have
-- no panes to focus.
local function jump_to(roster: Roster, pane: number)
	local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
	if Search.Focus.hidden(roster, pane) then return end
	if not fixture.enabled and require("./lib/return_key").away((roster :: any).client, roster.ui) then
		local window = if agent ~= nil and agent.window ~= nil then agent.window elseif roster.list ~= nil then roster.list.window else "main"
		local back = require("./lib/way_back").opened(roster, agent, os.time())
		require("./lib/jump").follow(tern, pane, C.window_arg(window), function(why: string)
			require("./lib/way_back").failed(roster, back)
			notice(roster, "Cannot open the pane: " .. why)
			pcall(function() roster.cx:render() end)
		end)
	else
		local url = C.jump_url(pane, if agent ~= nil then agent.session else nil)
		local ok, err = pcall(function()
			roster.cx:open(url)
		end)
		if not ok then
			notice(roster, "Cannot jump: " .. tostring(err))
			return
		end
	end
	-- A prompt you type in the pane is your act until your next tap or key
	-- in Simul: the open card then hands on (lib/own_moves.luau).
	require("./lib/own_moves").note(roster.acted_at, { pane }, roster.list, Search.current(roster, os.time()), tern.now() :: number, true)
end

-- A tap on a card or a row (Route.tap; `head`: on a card's header). On the
-- Headers toggle cards. Body clicks only leave the reply field.
local function tap_card(roster: Roster, pane: number, typing: number?, head: boolean)
	local ui = roster.ui
	local what = Route.tap(ui, pane, typing, head)
	if what == "close" then
		ui.open, ui.open_in_projects = nil, nil
		roster.tap = { pane = pane, at = tern.now() :: number, closed = true }
	elseif what == "open" then
		select_pane(roster, pane, "start")
		roster.tap = { pane = pane, at = tern.now() :: number }
	elseif what == "leave" then
		-- The first tap only left the reply field (perform did): the keyboard
		-- goes down, and the card takes its place again.
		place_open(roster)
	end
end

-- One act: a key's command, a click's act, or a dock tap. An act without a
-- value works on the current selection.
-- The open card hands on without a slide. Other cards wait for `is-leaving`
-- (cards.css, 260 ms), so the list cannot cut the slide short.
local LEAVE_MS = 270
local function dismiss_soon(roster: Roster, pane: number, mode: string?)
	-- A card's targets come from the list on screen: Focus can hide some of
	-- a crew's members (Search.current).
	local shown = Search.current(roster, os.time())
	local agent = Model.by_pane(if shown ~= nil then shown.agents else nil, pane)
	-- At once: the record can wait for the card's fold.
	local CutOff = require("./lib/cut_off")
	CutOff.drop(roster.ui, pane)
	if agent ~= nil and agent.crew ~= nil then
		-- A crew's card: a dismissal takes the member on it; a snooze takes
		-- every member that needs you, the warmest first (lib/snooze.luau).
		local sent = false
		if mode == "snooze" then
			local Snooze = require("./lib/snooze")
			local ctx = ctx_of(roster)
			local targets = Snooze.targets(shown, agent, os.time())
			-- One group for the crew's snoozes, so the members wake together
			-- and a snooze that lands after they woke is dropped.
			local group = tostring(roster.pane) .. "." .. tostring(roster.ui.gen) .. "." .. tostring(roster.ui.counter)
			local panes: { number } = {}
			for _, member in targets do
				table.insert(panes, member.pane)
				CutOff.drop(roster.ui, member.pane)
			end
			for _, member in targets do
				sent = make_action(roster, "dismiss", member.pane, nil, Model.on_card(member, { mode = "crew-snooze", alert = Snooze.start_alert(ctx, member), group = group, panes = panes })) ~= nil or sent
			end
		else
			local request = Model.mid_turn(agent)
			sent = make_action(roster, "dismiss", pane, nil, if request ~= nil and request.at ~= nil then { mode = "request", at = request.at } else Model.on_card(agent, {})) ~= nil
		end
		if sent then
			Lanes.release(roster.ui)
			Route.Crew.clear(roster.ui, Search.current(roster, os.time()), pane)
		end
		return
	end
	-- `mode` "snooze" (0.79.0) leaves as a dismissal does, marked snoozed, with
	-- a shorter wake time when the cache has less than the setting's left.
	local payload: any = if mode ~= nil then { mode = mode } else nil
	if mode == "snooze" and agent ~= nil and Model.mid_turn(agent) ~= nil then
		return -- the request came after the button was drawn (Snooze.targets)
	end
	-- A mid-turn request's card dismisses that request alone, so a finished
	-- turn that came meanwhile stays (window.luau dismiss_agent).
	local request = if agent ~= nil and mode == nil then Model.mid_turn(agent) else nil
	if request ~= nil and request.at ~= nil then
		payload = { mode = "request", at = request.at }
	elseif agent ~= nil then
		payload = Model.on_card(agent, { mode = mode, alert = if mode == "snooze" then require("./lib/snooze").start_alert(ctx_of(roster), agent) else nil })
	end
	if agent == nil or agent.lane ~= "needs" then
		if make_action(roster, "dismiss", pane, nil, payload) ~= nil then
			Lanes.release(roster.ui)
		end
		return
	end
	-- A step's fold is no dismissal: its agent still shows in the projects view.
	local SendFold = require("./lib/send_fold")
	if (roster.leaving_at[pane] ~= nil and not SendFold.stepping(roster, pane)) or roster.dismissing[pane] ~= nil then return end
	if stale_now(roster) then
		notice(roster, "Not updating, try again later")
		return
	elseif #roster.outbox >= C.LIMIT.out_records then
		notice(roster, "Busy, try again")
		return
	end
	local Fold = require("./lib/fold")
	SendFold.release(roster, pane, false)
	local target = Fold.target(roster, agent, nearest)
	local record = if target ~= nil then make_action(roster, "dismiss", pane, nil, payload) else nil
	if target ~= nil and record == nil then return end
	local out = fold_sent(roster, agent, if record ~= nil then record.id else nil, target)
	if out == nil then return end
	local same = Fold.guard(Model.by_pane((roster.list :: C.List).agents, pane))
	out.same = same
	if record ~= nil then return end
	roster.dismissing[pane] = out
	tern.timer(LEAVE_MS, function()
		if roster.dismissing[pane] ~= out then return end
		roster.dismissing[pane] = nil
		if not same(Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)) then
			if roster.folds[pane] == out then Fold.clear(roster, pane) end
		else
			local record = make_action(roster, "dismiss", pane, nil, payload)
			if record == nil then
				Fold.restore(roster, out, true, select_pane)
			elseif roster.folds[pane] == out then
				roster.sent_out[record.id] = out
			end
		end
		pcall(function()
			roster.cx:render()
			roster.cx:save()
		end)
	end)
end

-- omp's commands and role switches (`cmd`, `role-switch`, `role-level`):
-- from a tap through `perform`, and with none of a tap's other effects
-- (search, field, callout) once a dialog they waited for is answered
-- (lib/after_dialog.luau `run`, `picked`).
require("./lib/after_dialog").perform = function(roster: Roster, act: string, value: string, picked: string?)
	if act == "cmd" then
		-- An omp command from a card's menu or the context row
		-- (`cmd=<pane>:handoff`, `…:compact`, `…:compact <method>`,
		-- `…:switch <model>`): it goes as
		-- typed in the card's field, so it waits for a working agent's turn
		-- to end where omp refuses it then, and its outcome shows in the
		-- field's mark (lib/commands.luau). Text you typed there stays: the
		-- command goes beside it, now or not at all.
		local pane_text, command = string.match(value or "", "^(%d+):(.+)$")
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(pane_text))
		local text = if command ~= nil and (command == "handoff" or command == "compact" or command == "shake"
			or require("./lib/commands").compact_method(command) ~= nil
			or command == "context" or command == "model"
			or command == "simul-uncompact snapcompact" or command == "simul-uncompact full"
			or string.match(command, "^switch [%w%._:/%-]+$") ~= nil) then "/" .. command else nil
		if agent ~= nil and text ~= nil then
			local draft = Reply.draft(roster.ui, agent, os.time())
			-- With an image still being saved the command cannot go through
			-- the field (`do_send` keeps it there): it goes beside it, and one
			-- omp would hold for the turn's end waits to be picked again.
			local pasting = roster.pasting[draft.buf] ~= nil
			if pasting and Model.steers(agent) and require("./lib/commands").check(C.reply_text(agent.program, text), true) == "hold" then
				notice(roster, Images.PASTING)
			elseif not pasting and Model.can_send(agent) and Reply.typed(draft) == "" and not Reply.in_flight(draft) and not draft.stopping and not draft.after_turn then
				Reply.replace(draft, text)
				do_send(roster, agent.pane, nil, nil, nil, nil, nil, nil, nil, picked ~= nil, picked)
			else
				do_send(roster, agent.pane, text, nil, nil, nil, nil, nil, nil, picked ~= nil, picked)
			end
		end
	else
		-- A role from a card's menu (`role-switch=<pane>:<role>`, also a cold
		-- choice's): omp's own model-cycle chord, one press at a time. The
		-- menu's `role-level` for the role the session is on puts its own
		-- level back with omp's thinking chord (lib/role_switch.luau), and its
		-- Effort entries (`effort-set=<pane>:<level>:<model>`) press that chord until
		-- the session is set to the level; they need no roles.
		local pane_text, role = string.match(value or "", "^(%d+):([%w_%-]+)$")
		local from: string? = nil
		if act == "effort-set" then pane_text, role, from = string.match(value or "", "^(%d+):([%w_%-]+):?(.*)$") end
		local pane = tonumber(pane_text)
		local ok_roles, roles = pcall(tern.kv.get, "model_roles")
		local ok_keys, keys = pcall(tern.kv.get, "omp_keys")
		local ok_cycle, cycle = pcall(tern.kv.get, "model_cycle")
		local effort = if act == "effort-set" then role else nil
		if not (ok_roles and type(roles) == "table") then
			roles = if effort ~= nil then {} else nil
		end
		if pane ~= nil and role ~= nil and roles ~= nil then
			local RoleSwitch = require("./lib/role_switch")
			local function current(): any
				local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
				return require("./lib/feed").live(tern, agent, os.time(), RoleSwitch.since(agent, RoleSwitch.woken(pane)))
			end
			if roster.ui.role_refused ~= nil and roster.ui.role_refused.pane == pane then
				roster.ui.role_refused = nil
			end
			-- The omp session: a hibernated agent has no `session_file`.
			local function session_of(agent: any): string?
				return if agent ~= nil then agent.omp_session or agent.exact_session
					or (if agent.session_file ~= nil then require("./lib/feed").session_id(agent.session_file) else nil) else nil
			end
			local session = picked or session_of(current())
			RoleSwitch.start(pane, role, {
				drawn = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane),
				roles = roles,
				order = require("./lib/model_role").order(if ok_cycle then cycle else nil),
				keys = require("./lib/omp_keys").read(if ok_keys then keys else nil),
				level = act == "role-level",
				effort = effort,
				from = if from ~= "" then from else nil,
				agent = current,
				pick = function(want): (string?, string?)
					local agent = current()
					if agent == nil or session == nil or agent.omp_session ~= session then return nil, "its session changed" end
					if require("./lib/folder_move").fenced(agent.cwd, pane) then return nil, "its folder is moving" end
					return require("./lib/picks").ask(tern, pane, session, want)
				end,
				bound = function(): number?
					return if session ~= nil then require("./lib/picks").bound(tern, pane, session) else nil
				end,
				picked = function(id: string): any
					return require("./lib/picks").result(tern, pane, session :: string, id)
				end,
				press = function(chord: string): boolean
					local agent = current()
					if agent == nil then return false end
					local identity = Route.identity(agent)
					identity.omp_session = session
					return make_action(roster, "model-cycle", pane, identity, { chord = chord }) ~= nil
				end,
				wake = function(): string?
					local agent = current()
					local record = if agent ~= nil then make_action(roster, "wake-omp", pane, Route.identity(agent)) else nil
					return if record ~= nil then record.id else nil
				end,
				-- On the card's reply field (C17), while the pane runs the
				-- session the switch began in; a short notice too when that
				-- field is not in sight: another card is open, or this one draws
				-- a dialog or no field (lib/v_card.luau answer_area).
				refuse = function(text: string, toast: boolean?)
					local agent = current()
					local same = agent ~= nil and session ~= nil and session_of(agent) == session
					if same then
						roster.ui.role_refused = { pane = pane, text = text, at = os.time(), seen = RoleSwitch.seen(agent) }
					end
					local on_card = same and Search.Focus.on_screen(roster, pane) and agent.undrawn ~= true
						and not Model.answer_field(roster.ui, agent) and Model.can_send(agent)
					if toast or not on_card then notice(roster, text) end
					pcall(function() roster.cx:render() end)
				end,
				-- A message that waited for the switch (`do_send`) stays in the
				-- field when the switch failed.
				ended = function(why: string?)
					local draft = roster.ui.drafts[tostring(pane)]
					if why ~= nil and draft ~= nil and draft.after_switch ~= nil then
						Reply.release(draft)
						draft.state, draft.detail, draft.failed_at = "failed", "Not sent. " .. why, os.time()
						save_now(roster)
					elseif why == nil then
						send_stopped(roster)
					end
					pcall(function() roster.cx:render() end)
				end,
				now = function(): number return tern.now() / 1000 end,
				after = function(ms: number, fn: () -> ()) tern.timer(ms, fn) end,
			})
			-- A message that waits for an earlier pick goes with this one.
			local agent, draft = current(), roster.ui.drafts[tostring(pane)]
			if agent ~= nil and draft ~= nil and draft.after_switch ~= nil then
				draft.after_switch = RoleSwitch.pending(agent, pane) or draft.after_switch
			end
		end
	end
end

require("./lib/after_dialog").fresh = function(roster: Roster): boolean
	return not stale_now(roster)
end
require("./lib/after_dialog").room = function(roster: Roster, agent: C.Agent): boolean
	return #roster.outbox < C.LIMIT.out_records
		and #tern.json.encode(outbox_value(roster)) + #tern.json.encode(Route.identity(agent)) + C.LIMIT.after_dialog_bytes <= C.LIMIT.out_bytes
end

local function perform(roster: Roster, act: string, value: string?, n: number?, key: any?)
	local ui = roster.ui
	-- A row or its note menu names the question that drew it. Check it
	-- before leaving the editor. Keyboard picks use the current question.
	if (act == "answer-note" or act == "answer-field") and value ~= nil then
		local bare, pane, stamp = string.match(value, "^((%d+):[%d:]+)(%-q%x+%-%x+)$")
		if stamp ~= nil then
			local target = tonumber(pane) :: number
			local Drawer = require("./lib/drawer")
			if not Drawer.current_field(roster, target, stamp, act == "answer-note") then
				if act == "answer-note" then Drawer.missed(roster, target) end
				return
			end
			value = bare
		end
	end
	-- A button names what it showed; a tap that came too late does nothing.
	if value ~= nil then
		local bare, why = require("./lib/shown").admit(roster, act, value, tern.now() :: number)
		if bare == nil then
			if why ~= nil then notice(roster, why) end
			return
		end
		value = bare
	end
	if act == "inbox-add" then
		require("./lib/inbox_offer").perform(ui, value, {
			attach = function(buf: any, draft: C.Draft?, path: string, name: string?)
				if name ~= nil then roster.inbox_from[path] = name end
				attach_token(roster, buf, draft, path)
			end,
			agent = function(pane: number?) return Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) end,
			open_field = function(agent: C.Agent) open_field(roster, agent) end,
			reveal = function(agent: C.Agent) queue_frame(roster, { card_path(roster, agent) .. ".reply" }, nil, "nearest") end,
			hold = function(buf: any) return Images.hold(roster.pasting, buf) end,
			notice = function(text: string) notice(roster, text) end,
			render = function() pcall(function() roster.cx:render(); roster.cx:save() end) end,
		})
		return
	end
	-- omp's own compaction before the next send stays out, by its composer
	-- chip's cancel (lib/actions.luau `cold-skip`; lib/v_cold.luau
	-- `run_choice`, before a pick's message). No tap of yours: none of a tap's
	-- effects below.
	if act == "cold-skip" then
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(value))
		if agent ~= nil then make_action(roster, "cold-skip", agent.pane, Route.identity(agent), nil, true) end
		return
	end
	-- A text tap whose field has gone already (find, an earlier tap of the
	-- same view) does nothing, and keeps the wait that tap started.
	if act == "text-leave" and ui.editing ~= tonumber(value) then
		return
	end
	-- The second tap on a mark's note (lib/composer_mark.luau) lands on what
	-- the note hung over: the text, or the context line's compaction.
	if (act == "text-leave" or act == "compact-open")
		and require("./lib/composer_mark").settling(ui.drafts[string.match(value or "", "^%d+") or ""], tern.now()) then
		return
	end
	-- Every other act ends the wait for keys after a click on the card's text
	-- (lib/text_leave.luau).
	require("./lib/text_leave").stop(roster)
	-- Your own send or esc from the field, which closes it: your next keys act.
	if act == "send" or act == "send-mode" or act == "leave-editor" or act == "answer-back" or act == "resend-cancel" then
		require("./lib/text_leave").release(roster)
	end
	-- Taps outside a popover are filtered at the event boundary
	-- (lib/pop.luau `outside`); here a trigger may replace the open one.
	-- `pop-stay` (a tap inside a popover) and `pop-close` (the app root
	-- behind one) do nothing more: lib/pop.luau `outside` closed it already.
	if act == "pop-stay" or act == "pop-close" then return end
	-- Any act but the appearance menu's own field acts leaves its fields: a
	-- typed name or path saves first (lib/page_appearance.luau).
	if ui.page and ui.page.edit and roster.page_hooks and act ~= "page-key" and act ~= "page-title" and act ~= "page-logo"
		and act ~= "page-undo" and act ~= "page-title-reset" then
		require("./lib/page_appearance").flush(ui.page, roster.settings, roster.page_hooks)
	end
	require("./lib/pop").before(ui, act, value)
	-- An ⓘ's callout (lib/info.luau): `info=<id>` opens or closes it, and any
	-- other act closes the open one, as a tap past a popover would.
	if require("./lib/info").act(ui, act, value) then return end
	if act == "quote-insert" then
		local ok, payload = pcall(tern.json.decode, value or "")
		payload = if ok then payload else nil
		local pane = if payload then tonumber(payload.pane) else nil
		if pane ~= nil and type(payload.text) == "string" then
			require("./lib/quote").take(roster, pane, payload.text)
		else
			notice(roster, "Select text in an omp chat first")
		end
		return
	elseif act == "quote-open" then
		local pane = tonumber(value)
		if pane ~= nil then require("./lib/quote").take(roster, pane, nil) end
		return
	elseif act == "quote-status" then
		notice(roster, value or "Cannot reach Simul's reply field")
		return
	end
	-- The open card's conversation (lib/v_history.luau).
	if string.sub(act, 1, 5) == "hist-" then
		require("./lib/v_history").act(act, value, n, require("./lib/v_history").hands(roster), (roster :: any).client, if key ~= nil then key.id else nil)
		return
	end
	-- The rewind page (lib/rewind_page.luau); roster.luau is at Luau's local
	-- limit, so its hooks live on the roster.
	if string.sub(act, 1, 4) == "rwp-" then
		local held: any = roster
		local hooks = held.rewind_hooks
		if hooks == nil then
			hooks = {
				agent = function(pane: number?): C.Agent? return Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) end,
				draft = function(pane: number): C.Draft? return roster.ui.drafts[tostring(pane)] end,
				identity = Route.identity,
				action = function(kind: C.ActKind, pane: number, identity: C.Identity?, payload: { [string]: any }): C.Action?
					return make_action(roster, kind, pane, identity, payload)
				end,
				close = function() close_sheet(roster) end,
				reveal = function(path: string, align: string?) queue_frame(roster, { path }, nil, align) end,
				field = function(agent: C.Agent)
					if C.open_pane(roster.ui) == agent.pane then
						roster.ui.editing = agent.pane
						queue_frame(roster, nil, card_path(roster, agent) .. ".reply.editor")
					end
				end,
				store = function(key: string): any
					local ok, value = pcall(require("./lib/store").get, tern, key)
					return if ok then value else nil
				end,
				roster_pane = roster.pane,
				note = function(url: string) pcall(function() roster.cx:open(url) end) end,
				render_later = function(ms: number) require("./lib/fx").render_later(roster, ms) end,
				now = os.time,
				-- Where a tap puts the card: the agents view's card (a crew's
				-- card for its member) at "start" (Carousel.align); in the
				-- projects view the line before it, so the card above stays
				-- one tap away (select_pane).
				place = function(pane: number)
					local list = Search.current(roster, os.time())
					local agent = Model.by_pane(if list ~= nil then list.agents else nil, pane)
					if agent == nil then return end
					if roster.ui.view ~= "projects" then
						queue_frame(roster, { card_path(roster, agent) }, nil, "start")
						return
					end
					local before: Projects.Entry? = nil
					for _, entry in Projects.order(ctx_of(roster)) do
						if entry.pane == pane then
							local lead = if before ~= nil and before.box == entry.box then before else entry
							queue_frame(roster, { lead.path }, nil, "start")
							return
						end
						before = entry
					end
				end,
				text = function(what: string, pane: number, step: number?): boolean?
					local History: any = require("./lib/v_history")
					if what ~= "move" then return History[what](roster.ui, pane) end
					History.move(roster.ui, pane, step or 1, History.hands(roster))
					return nil
				end,
				fill = function(agent: C.Agent, text: string, linked: boolean, attached: boolean?): boolean
					local now = os.time()
					return Reply.fill_rewound(Reply.draft(roster.ui, agent, now), text, agent.omp_session, now, linked, attached)
				end,
				unfill = function(pane: number, text: string)
					local draft = roster.ui.drafts[tostring(pane)]
					if draft ~= nil then Reply.unfill_rewound(draft, text) end
				end,
			}
			held.rewind_hooks = hooks
		end
		-- The field's own Undo and failure mark keep the field.
		if not KEEPS_EDITOR[act] or ui.search_open then
			leave_editor(roster)
		end
		local drafted = ui.drafts[value or ""]
		if (act == "rwp-undo" or act == "rwp-undo-drop") and require("./lib/composer_mark").settling(drafted, tern.now()) then
			-- The second tap on × or a mark, whose place Undo or its failure
			-- just took.
			return
		elseif drafted ~= nil and (act == "rwp-undo" or act == "rwp-undo-drop") then
			drafted.mark_tap = tern.now()
		end
		require("./lib/rewind_page").act(ui, act, value, n, hooks)
		return
	end
	-- Settings and the project page open the same Kit sheets as Arena.
	local kit_form, kit_project, kit_bundle = nil, nil, nil
	if act == "page-kit-attach" or act == "page-kit-detach" then
		local cwd = ui.page and ui.page.cwd
		if not cwd or not value or ui.sheet then return end
		if act == "page-kit-detach" then
			-- Match the full folder on screen, including any colons in its name.
			if string.sub(value, 1, #cwd + 2) ~= cwd .. ":/" then return end
			kit_bundle = string.sub(value, #cwd + 2)
		elseif value ~= cwd then return end
		kit_form = if kit_bundle then "kit-w-project-detach" else "kit-w-project-attach"
		kit_project = cwd
		act, value = "view-kit", nil
	elseif act == "settings-kit" then
		-- A project edit keeps Kit closed (`view-kit` below), so Settings stays.
		if not ui.sheet or ui.sheet.kind ~= "settings" or (ui.page and ui.page.edit) then return end
		if value == "open" then
			local folder = require("./lib/kit_settings").folder(ctx_of(roster))
			if folder then roster.cx:open(folder) end
			return
		end
		close_sheet(roster)
		kit_form = if value == "existing" then "kit-w-init-existing" else "kit-w-setup-folder"
		act, value = "view-kit", nil
	end
	if act == "view-kit" or act == "sph:kit" then
		-- The foot row stays over Settings and Keys: its Kit half closes them.
		if act == "view-kit" and ui.sheet ~= nil and (ui.sheet.kind == "settings" or ui.sheet.kind == "keys") then close_sheet(roster) end
		if ui.page and ui.page.edit or ui.sheet then return end
		local spheres = SphereView.mode.get(ui)
		if spheres then
			if act ~= "sph:kit" then return end
			value = SphereView.mode.kit_link(spheres)
			if not value then return end
			SphereView.mode.act(spheres, "sph:cancel", nil, nil)
			SphereView.mode.act(spheres, "sph:done", nil, nil)
		end
		if ui.search_open then close_search(roster, false) end
		set_view(roster, "projects")
		ui.page, ui.ask_pop, roster.pivot_hold = nil, nil, nil
		require("./lib/pop").close_all(ui)
		require("./lib/kit_arena").select(roster, (roster :: any).restored_kit_view, queue_frame, function(brief: string)
			open_sheet(roster, "new", nil, brief)
		end, value)
		;(roster :: any).restored_kit_view = nil
		if kit_form then
			local Kit = require("./lib/kit_state")
			Kit.queue(Kit.get(ui), kit_form, kit_project, kit_bundle)
		end
		return
	end
	if act == "sph:open" or act == "sph:pick-open" or act == "kit-new-sphere" then
		if ui.sheet and ui.sheet.kind ~= "settings" then return end
		close_sheet(roster)
		if ui.search_open then close_search(roster, true) end
		if (ui :: any).arena_kit then require("./lib/kit_arena").leave(ui, false) end
		ui.view, ui.page, ui.open, ui.open_in_projects, ui.editing, ui.ask_pop = "projects", nil, nil, nil, nil, nil
		ui.vm_sort_open, ui.layers_open, roster.pivot_hold = nil, nil, nil
		require("./lib/pop").close_all(ui)
		local cwd, name
		if act == "sph:pick-open" and value then
			local n, rest = string.match(value, "^(%d+):(.+)$")
			if n and rest then cwd, name = string.sub(rest, 1, tonumber(n)), string.sub(rest, tonumber(n) + 1) end
		end
		local ready = require("./lib/spheres_presence")
		local function check(done: (string) -> ())
			ready.check(tern, done)
		end
		-- Entry installs this Simul's Spheres when that is absent or older. The
		-- install reloads every plugin: `spheres_reopen` (saved with the view)
		-- opens Edit spheres again in the new roster.
		local request = {}
		;(ui :: any).spheres_request = request
		local function current(): boolean
			return (ui :: any).spheres_request == request and ui.view == "projects" and ui.sheet == nil
				and ui.page == nil and not (ui :: any).arena_kit
		end
		ready.ensure(tern, function(result: string)
			(ui :: any).spheres_reopen = nil
			if not current() then return end
			(ui :: any).spheres_request = nil
			(ui :: any).spheres_status = if result == "ready" then nil else result
			if result == "ready" then
				local ctx: any = ctx_of(roster)
				local st = SphereView.mode.open(ctx, require("./lib/spheres_roster"),
					function() pcall(function() roster.cx:render() end) end,
					function(path: string) queue_frame(roster, nil, path) end, cwd, name, function() return ctx_of(roster) end)
				st.authorize = check
				-- Also beside the sphere that Edit spheres proposes for the default projects
				-- folder: Kit shows only the ones in the file.
				if act == "kit-new-sphere" then SphereView.mode.act(st, "sph:new") end
				st.renamed = function(from: string, to: string)
					Search.Focus.rename(roster, from, to)
					pcall(function() roster.cx:save() end)
				end
			end
			roster.cx:render()
		end, {
			live = current,
			starting = function()
				(ui :: any).spheres_reopen = true
				pcall(function() roster.cx:save() end)
			end,
		})
		return
	elseif act == "sph:repos-grid" then
		(ui :: any).sph_repos_grid = not (ui :: any).sph_repos_grid
		return
	elseif act == "sph:found-grid" and value ~= nil then
		-- A sphere's found cards past the first few (lib/v_projects.luau).
		local open = (ui :: any).sph_found_open or {}
		open[value] = not open[value] or nil;
		(ui :: any).sph_found_open = open
		return
	elseif string.sub(act, 1, 4) == "sph:" then
		local st = SphereView.mode.get(ui)
		if st then
			SphereView.mode.sync(st, ctx_of(roster))
			SphereView.mode.act(st, act, value, key)
		end
		return
	end
	if require("./lib/line_order").act(ui, act, value) then return end
	if require("./lib/new_kit").act(roster, act, value, key, queue_frame) then return end
	if act == "layer-act" then
		-- The start page visit whose line made this act (on_focus sets
		-- `start_fill` = { sheet, visit } around it), else nil (a project
		-- card's).
		local origin = (roster :: any).start_fill
		require("./lib/layer_act").run(act, value, {
			columns = function(): { any }
				return if rosters[roster.pane] == roster then Projects.columns(ctx_of(roster)) else {}
			end,
			open_new = function(cwd: string, prompt: string?, deferred: boolean?)
				-- A draft from the start page puts its prompt in that form's
				-- message, after what you typed, as one step ⌘Z takes back
				-- (lib/start_lane.luau), now or when its provider answers; it
				-- does nothing once that visit to step 2 is over.
				if origin ~= nil then
					local open = roster.ui.sheet
					local form = if open == origin.sheet and open.kind == "new" and Route.extra(open).step == 2 then Route.extra(open).form else nil
					-- Nor while its agent starts: the draft would go with the form.
					if form == nil or Route.extra(open).pending ~= nil or form.cwd ~= cwd or form.fresh ~= nil or rosters[roster.pane] ~= roster
						or not require("./lib/start_lane").current(open, origin.visit, form.cwd) then return end
					if prompt ~= nil and prompt ~= "" then
						local buf = form.prompt
						local empty = buf.text == ""
						buf.cursor, buf.anchor = math.huge, nil
						require("./lib/textedit").insert(buf, if empty then prompt else "\n\n" .. prompt)
						-- Unchanged, it is the layer's draft, not a message of yours.
						if empty then (open :: any).brief, (open :: any).opened_with = true, buf.text end
					end
					focus_field(roster, open :: C.Sheet, "prompt")
					if deferred then roster.cx:render() end
					return
				end
				if deferred and (rosters[roster.pane] ~= roster or roster.excess or roster.ui.view ~= "projects"
					or roster.ui.sheet ~= nil or roster.ui.page ~= nil or roster.ui.editing ~= nil) then return end
				open_sheet(roster, "new", cwd, prompt)
				if deferred then roster.cx:render() end
			end,
			say = function(text: string, deferred: boolean)
				if rosters[roster.pane] ~= roster then return end
				notice(roster, text)
				if deferred then roster.cx:render() end
			end,
			open_file = function(path: string) require("./lib/own_tab").here(tern, roster, path) end,
			open_url = function(url: string) perform(roster, "open-url", url, nil, nil) end,
			-- The cards this roster shows (its sphere focus applied).
			shown = function(cwd: string): boolean
				local scope: C.List? = (roster :: any).focus_scope or roster.list
				if scope == nil then return false end
				for _, project in Model.projects(scope, os.time(), roster.repo_projects) do
					if project.cwd == cwd then return true end
				end
				return false
			end,
			-- The Run layer's buttons (lib/run_layer.luau): a `run` record for
			-- the home window, which holds the runs this roster shows.
			run = function(a: any, cwd: string?, item: string?)
				Projects.runs_changed()
				require("./lib/run_layer").act(a, cwd, item, {
					open = function(url: string) require("./lib/own_tab").here(tern, roster, url) end,
					send = function(payload: { [string]: any })
						make_action(roster, "run" :: C.ActKind, nil, nil, payload)
					end,
					ui = roster.ui,
					window = if roster.list ~= nil then roster.list.window else nil,
				})
			end,
		})
		return
	end
	-- omp's drawer in the open card (lib/drawer.luau).
	if string.sub(act, 1, 7) == "drawer-" and require("./lib/drawer").act(roster, act, value) then return end
	if act == "ask-tray" and tonumber(value) ~= nil then
		-- The ask bubble's motion (lib/ask_bubble.luau), before the act turns it.
		local pane = tonumber(value) :: number
		require("./lib/ask_bubble").toggle(pane, (ui.asks or {})[tostring(pane)], function() pcall(function() roster.cx:render() end) end)
	end
	-- The context line's panels (lib/ctx_bar.luau), which also see the acts below.
	if require("./lib/ctx_bar").act(roster, act, value, function(a, v) perform(roster, a, v, nil, nil) end) then return end
	-- The compaction sheet (lib/compact_sheet.luau) and the cold choices' plans.
	if require("./lib/compact_sheet").act(roster, act, value, function(a, v) perform(roster, a, v, nil, nil) end) then return end
	if require("./lib/v_cold").act(roster, act, value, function(a, v) perform(roster, a, v, nil, nil) end) then return end
	-- The list of projects an agent can move to (lib/session_move.luau), and its pick.
	if require("./lib/session_move").act(ui, roster.list, act, value) then return end
	if act == "move-go" and value ~= nil then
		local at, to = string.match(value, "^(%d+):(.*)$")
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(at))
		if agent ~= nil then
			make_action(roster, "session-move", agent.pane, Route.identity(agent), if to ~= "" then { to = to, session = agent.omp_session } else nil)
		end
		return
	end
	if require("./lib/quota").act(roster.ui, act, value) then return end
	if act == "bare-guide" then
		perform(roster, "open-url", require("./lib/bare_omp").GUIDE, nil, nil)
		return
	end
	if string.sub(act, 1, 7) == "update-" or act == "bare-review" then
		-- The update row in Settings › Alerts (lib/update.luau), and the row
		-- under it (lib/bare_omp.luau).
		if act == "update-restart" or act == "bare-review" then
			if ui.sheet ~= nil and ui.sheet.kind == "settings" then
				local missed = Sheets.leave(ctx_of(roster), ui.sheet, (roster :: any).mp_api, function() return commit_quick(roster) end)
				if missed ~= nil then notice(roster, missed) end
			end
			local sheet = Route.sheet("restart")
			local extra = Route.extra(sheet)
			if act == "bare-review" then
				extra.restart_reason, extra.targets = "extension", Route.bare_targets(Search.current(roster, os.time()))
			else
				extra.restart_reason = "feed"
				extra.targets, extra.restart_elsewhere = Route.feed_targets(roster.list)
			end
			require("./lib/pop").close_all(ui, true)
			require("./lib/new_kept").keep(roster)
			ui.sheet = sheet
			return
		end
		if act == "update-run" or act == "update-retry" then
			-- The install can reload every roster before this hook returns.
			-- Save the Updates row as the sheet's destination, not its old cursor.
			local sheet = ui.sheet
			if sheet ~= nil and sheet.kind == "settings" then
				for index, field in Sheets.SETTINGS do
					if field.name == "update_check" then
						sheet.sel, Route.extra(sheet).page = index, field.page
						break
					end
				end
			end
			for _, open in rosters do
				if not open.excess and not save_now(open) then
					roster.cx:toast("error", "Simul did not start the update", "Could not save the open Simul views. Try again")
					return
				end
			end
		end
		local handled, url, command = require("./lib/update").act(tern, act, os.time())
		if handled then
			if url ~= nil then perform(roster, "open-url", url, nil, nil) end
			if command ~= nil then copy_text(roster, command) end
			return
		end
	end
	if act == "mp-pick" or act == "mp-off" then
		-- The classifier model row (lib/model_pick.luau).
		require("./lib/model_pick").act(ui.sheet, act, value, roster.settings.classify_model or C.CLASSIFY.model, (roster :: any).mp_api)
		return
	end
	if string.sub(act, 1, 3) == "fc-" then
		require("./lib/focus_controls").act(ctx_of(roster), act, value, n, key,
			function(a, v, direction, input) perform(roster, a, v, direction, input) end,
			function(path) queue_frame(roster, if path ~= nil then { path } else nil, Search.ROW) end)
		return
	end
	if act == "focus-follow" or act == "focus-all" or act == "focus-sphere" or act == "focus-toggle-all" or act == "focus-choose" then
		-- Follow Focus in the Spheres menu turns following back on (0.244.0:
		-- Settings has no switch for it; "Stop following Focus" turns it off).
		if act == "focus-follow" and roster.settings.follow_focus == false then toggle_setting(roster, "follow_focus") end
		Search.current(roster, os.time())
		if Search.Focus.change(roster, act, value) then
			Lanes.release(ui)
			refilter(roster)
			want_layers(roster)
		end
		return
	end
	-- "Stop following Focus" in the Spheres menu (lib/focus_controls.luau):
	-- follow_focus goes off, then the All or Choose a Focus change ended
	-- comes back (Search.Focus.stop), else the one picked while following.
	if act == "focus-stop" then
		local ended = roster.focus_ended or (if roster.focus_override ~= nil then { override = roster.focus_override } else nil)
		if roster.settings.follow_focus ~= false then toggle_setting(roster, "follow_focus") end
		Search.current(roster, os.time())
		Search.Focus.stop(roster, ended)
		Lanes.release(ui)
		refilter(roster)
		want_layers(roster)
		return
	end
	if act == "focus-map" then
		require("./lib/spheres_editor").bind(roster)
		require("./lib/focus_ui").act(ctx_of(roster), act, value)
		return
	end
	if string.sub(act, 1, 3) == "bx-" then
		-- Settings › Projects' spheres and the new-project step's spheres (lib/spheres_editor.luau).
		local SpheresEditor = require("./lib/spheres_editor")
		SpheresEditor.bind(roster)
		local sheet = ui.sheet
		local setup = SpheresEditor.setup(ui)
		local Setup = require("./lib/project_setup")
		if act == "bx-add" and sheet ~= nil and sheet.kind == "new" then
			SpheresEditor.open_setup(ctx_of(roster), Route.extra(sheet), {
				focus = function(path: string) queue_frame(roster, nil, path) end,
				outstanding = function()
					local st = require("./lib/kit_state").get(ui) or (roster :: any).restored_kit_view
					return st and (st.recover_id or st.write_busy or st.consent_pending)
				end,
				record = function(id: string?, undo: string?)
					local st = require("./lib/kit_state").get(ui)
					if st == nil then
						st = (roster :: any).restored_kit_view or {};
						(roster :: any).restored_kit_view = st
					end
					return Setup.remember(st, id, undo, function() return roster.cx:save() end)
				end,
				finish = function(path: string, receipt: string?)
					if New.finish_name(sheet, path) then focus_field(roster, sheet, "prompt") end
				end,
			})
			return
		elseif setup then
			if act == "bx-folder" and value then Setup.choose_folder(setup, value)
			elseif act == "bx-template" then Setup.pick(setup, Route.extra(sheet :: C.Sheet).filter.text, value or "")
			elseif act == "bx-recover" then Setup.recover(setup, value)
			elseif act == "bx-adjust" then Setup.adjust(setup)
			elseif act == "bx-once" then Setup.once(setup) end
			return
		end
		SpheresEditor.act(ctx_of(roster), if ui.sheet ~= nil then Route.extra(ui.sheet) else nil, act, value, function(cwd: string, brief: string)
			open_sheet(roster, "new", cwd, brief)
		end)
		return
	end
	if act == "move-checkout" and value ~= nil then
		require("./lib/v_move").open_from_link(roster, ctx_of(roster), value)
		return
	end
	if act == "move-cancel" or act == "move-confirm" or act == "move-wait" or act == "move-stop-run" or act == "move-parked-fix" or act == "move-dismiss"
		or act == "move-search-longer" or act == "move-fold" or act == "move-kit-done" or act == "move-kit-undo" then
		local move = require("./lib/v_move")
		local copied = move.act(ctx_of(roster), act, value, move.owner(roster))
		if copied then roster.cx:copy(copied) end
		return
	end
	if string.sub(act, 1, 5) == "page-" then
		-- A project's page (lib/v_page.luau): what it needs of this file comes in
		-- as hooks (roster.luau is at Luau's local limit).
		local Page = require("./lib/v_page")
		if act == "page-open" or act == "page-runs" or act == "page-at" or act == "page-move-at" then
			leave_editor(roster)
		end
		if act == "page-key" then
			local page = ui.page
			if page and page.edit and page.edit.field then
				-- TextEdit.key returns `"cut", text` for ⌘X; its inferred type has one value.
				local result, payload = (TextEdit.key :: any)(page.edit[page.edit.field], key, false)
				if result == "submit" then
					perform(roster, "page-field-done", nil, nil, nil)
				elseif result == "cut" then
					copy_text(roster, payload)
				end
			end
			return
		end
		local before_page = ui.page
		roster.page_hooks = roster.page_hooks or {
			ctx = function(): C.ViewCtx
				return ctx_of(roster)
			end,
			logo_image = function(path: string): string?
				-- Recheck on Save even when the path has not changed since the preview.
				local id = LogoImage.load(roster.cx, path, tern.getenv("HOME"))
				if id then roster.logo_blobs[path] = id end
				return id
			end,
			look = function(folder: string): any
				return require("./lib/logo_files").search(tern, { folder }, nil, {}, 12, function()
					pcall(function() roster.cx:render() end)
				end)
			end,
			find_logo = function(name: string)
				require("./lib/auto_logos").again(roster.auto_logos, name)
			end,
			commit = function(name: string, value: any): boolean
				return commit_map(roster, name, value)
			end,
			action = function(kind: string, payload: { [string]: any })
				if kind == "open-file" then return require("./lib/own_tab").here(tern, roster, payload.path) end
				make_action(roster, kind :: C.ActKind, nil, nil, payload)
			end,
			open_new = function(cwd: string, brief: string?)
				open_sheet(roster, "new", cwd, brief)
			end,
			focus = function(path: string?)
				queue_frame(roster, nil, path or "main.app")
			end,
			notice = function(text: string)
				notice(roster, text)
			end,
			settings = function(tab: string)
				perform(roster, "sheet-settings", tab, nil, nil)
			end,
			reveal = function(path: string)
				queue_frame(roster, { path }, nil, "start")
			end,
		}
		Page.act(roster, act, value, roster.page_hooks)
		if act == "page-move-at" and ui.page ~= before_page then
			local spheres = SphereView.mode.get(ui)
			if spheres then SphereView.mode.act(spheres, "sph:done", nil, nil) end
		end
		return
	end
	if act == "session-glimpse" and value ~= nil then
		roster.cx:open(require("./lib/glimpse").url(value))
		-- The glimpse shows in the Mac's window, never on the phone.
		if ui.return_touch == true then notice(roster, "Opened on the Mac") end
		return
	end
	local previous = if ui.answer_input ~= nil then C.open_pane(ui) else nil
	local typing = if ui.search_open then C.open_pane(ui) else ui.editing
	-- The copy button under a prompt or your answers (lib/v_prompt.luau) keeps
	-- the field, find's too; the menu's entry, a bare pane, leaves it as any
	-- menu pick.
	local copies_beside = (act == "copy-prompt" or act == "copy-answers") and string.match(value or "", "^q%d+|") ~= nil
	if ui.search_open and string.sub(act, 1, 6) ~= "search" and act ~= "none" and not copies_beside then
		close_search(roster, false)
	end
	if ui.editing ~= nil and not KEEPS_EDITOR[act] and not copies_beside then
		leave_editor(roster)
	end
	if act == "none" then
		return
	elseif string.sub(act, 1, 4) == "ask-" then
		-- What a reply asks, marked on it (lib/asks.luau): a pick writes its
		-- line into the field; "write" gives the field the keys. omp's guess
		-- is not your text: a pick replaces it (Reply.typed).
		local pane = tonumber(string.match(value or "", "^(%d+)") or "")
		-- As the card draws it: a crew root with its own reason.
		local agent = if pane ~= nil then Route.Crew.agent(Search.current(roster, os.time()), pane) else nil
		if agent ~= nil then
			local Asks = require("./lib/asks")
			-- A chip writes only in the turn it was drawn for (Asks.turn_key).
			if act == "ask-pick" or act == "ask-all" then
				local pick, turn = string.match(value or "", "^(.*):(%x+)$")
				if turn ~= Asks.turn_key(agent) then
					notice(roster, "The agent asks something else now")
					return
				end
				value = pick
			end
			local draft = Reply.draft(ui, agent, os.time())
			if (act == "ask-pick" or act == "ask-all") and Reply.console(draft) ~= nil then
				-- What you typed for a console is no part of this answer.
				Reply.park_console(draft)
				if Reply.console(draft) ~= nil then
					notice(roster, "The last send is still on its way")
					return
				end
			end
			local effect = Asks.act(ui, agent, act, value, Reply.typed(draft), Asks.text(build_detail(roster), agent))
			if effect.text ~= nil then
				Reply.replace(draft, effect.text)
				-- The answer the marks wrote counts as the agent's option while
				-- it holds a pick of theirs and stays as they wrote it
				-- (lib/send_counts.luau); a written answer or a problem is your
				-- own text, and so is the field once no pick is left in it.
				local picked = false
				for _, pick in Asks.read(Asks.items(agent), effect.text) do
					if pick ~= "answer" and pick ~= "fails" then
						picked = true
					end
				end
				draft.composed = if picked then effect.text else nil
				if effect.cursor ~= nil then
					draft.buf.cursor = effect.cursor
				end
				save_now(roster)
			end
			if effect.focus then
				open_field(roster, agent)
			elseif effect.reveal ~= nil then
				-- A crew member's box is keyed by the member (Card.box_key), as
				-- card_path finds its crew card.
				local crewed = roster.ui.view == "agents" and agent.crew ~= nil
					and Route.Crew.find(Search.current(roster, os.time()), agent.crew) ~= nil
				local box = require("./lib/v_card").box_key(agent, crewed)
				queue_frame(roster, { card_path(roster, agent) .. require("./lib/v_history").path(roster.ui, agent.pane, box) .. ".text" .. effect.reveal }, nil)
			end
		end
	elseif act == "crew-pick" or act == "crew-step" then
		local root, pane = string.match(value or "", "^(%d+):(%d+)$")
		local list = Search.current(roster, os.time())
		local crew = Route.Crew.find(list, tonumber(root) or ui.open)
		if crew ~= nil then
			local shown = Route.Crew.shown(ui, crew)
			local pick = tonumber(pane)
			if act == "crew-step" then
				-- Held at the first and the last tab (Crew.step).
				pick = Route.Crew.step(Route.Crew.order(shown), Route.Crew.picked(ui, crew), n or 1)
			end
			if pick ~= nil and table.find(shown.members, pick) ~= nil then
				leave_editor(roster)
				-- The root need not change for a pick to end a send's handoff.
				roster.picks += 1
				Route.Crew.choose(ui, list, crew.root, pick)
				queue_frame(roster, reveal_paths(roster), nil, "start")
				-- The picked tab after the card, so the tab row scrolls to it
				-- (lib/v_crew.luau `crew-tabs`).
				queue_frame(roster, { C.path_card(crew.lane, crew.root) .. ".crew-tabs.t" .. pick }, nil, "nearest")
			end
		end
	elseif act == "search" then
		focus_search(roster)
	elseif act == "search-toggle" then
		if Search.toggle(ui) then focus_search(roster) else close_search(roster, false) end
	elseif act == "search-clear" then
		close_search(roster, true)
	elseif act == "search-keep" then
		close_search(roster, false)
		if ui.view == "projects" then
			local first = Projects.order(ctx_of(roster))[1]
			ui.cursor_file = if first ~= nil then first.file else nil
			set_cursor(ui, "projects", if first ~= nil then first.pane else nil)
			-- Its first agent opens in place (lib/v_row.luau).
			if first ~= nil and first.pane ~= nil then
				select_pane(roster, first.pane, "start")
			end
		else
			for _, lane in C.LANES do
				-- The first visible match, not the place of a folded reply.
				local first = roster.order[lane][1]
				if first ~= nil and roster.leaving_at[first] ~= nil then first = Route.standing(roster, lane)[1] end
				if first ~= nil then
					select_pane(roster, first, "start")
					break
				end
			end
		end
		if ui.view == "projects" then queue_frame(roster, reveal_paths(roster), nil) end
	elseif act == "search-edit" then
		local result, cut = TextEdit.key(Search.buffer(ui), key, false)
		if result == "cut" then copy_text(roster, cut) end
		if result == "changed" or result == "cut" then refilter(roster) end
		queue_frame(roster, { Search.REVEAL }, nil)
	elseif act == "row-open" or act == "agent-needs" then
		-- A hold of the one row (lib/v_row.luau) names an agent. The Agents
		-- line of a folder names a project: take its first card in Needs you.
		local pane = if act == "row-open" then tonumber(value) else nil
		if act == "agent-needs" and value ~= nil then
			local list = Search.current(roster, os.time())
			if list == nil then return end
			-- A member stands in the lane by its crew's card. Do not take
			-- back a close by picking a tab the crew has dropped.
			local held = (ui :: any).close_held
			local mine: { [number]: number } = {}
			for _, project in Model.projects(list, os.time(), roster.repo_projects) do
				if project.cwd ~= value then continue end
				for _, agent in project.agents do
					if agent.lane == "needs" and agent.state ~= "parked" and not (held ~= nil and held[agent.pane]) then
						local card = agent.crew or agent.pane
						mine[card] = mine[card] or agent.pane
					end
				end
			end
			for _, card in Route.standing(roster, "needs") do
				if mine[card] ~= nil then pane = mine[card]; break end
			end
		end
		if pane ~= nil and not Search.Focus.hidden(roster, pane) and Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) ~= nil then
			local held = (ui :: any).close_held
			if held ~= nil and held[pane] and not require("./lib/close_undo").held(roster, pane) then return end
			local hidden = roster.filtered ~= nil and Model.by_pane(roster.filtered.list.agents, pane) == nil
			if ui.search_open or hidden then close_search(roster, hidden) end
			set_view(roster, "agents", true)
			-- The project's match can be the lead itself, not a saved tab.
			select_pane(roster, pane, "start", if act == "agent-needs" then "ask" else nil)
		end
	elseif act == "row-clear" then
		-- The × in the one row's open field: the text goes, the keyboard stays.
		TextEdit.set(Search.buffer(ui), "")
		refilter(roster)
		queue_frame(roster, nil, Search.ROW)
	elseif act == "row-back" then
		-- ‹ in the one row: as ⏎, the keyboard goes, the filter stays and its
		-- first match opens; with nothing typed, only the keyboard goes.
		if Search.active(ui) then
			perform(roster, "search-keep", nil, nil, nil)
		else
			close_search(roster, true)
		end
	elseif act == "row-note" then
		-- Another window's line in the view switch's hold: news only.
	elseif act == "edit" then
		edit_key(roster, key)
	elseif act == "card-menu" then
		-- `m`: the selected card's or line's right-click menu, by its keys. In a
		-- crew card the open tab's menu, as the card's other keys act on it.
		local function path(): string?
			if C.on_closed(ui) then return C.PATH_CLOSED end
			local paths = reveal_paths(roster)
			return paths[#paths]
		end
		local tab = if ui.view == "agents" and ui.open ~= nil and ui.open == ui.cursor[ui.lane] then ui.crew_active else nil
		require("./lib/key_menu").toggle(ui, path, if tab ~= nil then "t" .. tab else nil)
	elseif act == "rc-show" then
		-- "Resume a closed session" of an empty Needs you: Idle, its line open.
		set_lane(roster, "idle")
		ui.closed_fold = true
	elseif act == "rc-more" then
		ui.closed_all = true
	elseif act == "rc-fold" or act == "rc-clear" then
		-- The idle lane's line of closed sessions (lib/v_recent_closed.luau): a
		-- tap opens or folds it (an open fold marks the rows it drew seen, in
		-- `look`), and Clear takes away the rows the frame listed (its value:
		-- ids, and the panes of landings), not a close that came after or one
		-- of a hidden sphere. A Clear kv did not take leaves the fold open and
		-- says so.
		local RecentClosed = require("./lib/recent_closed")
		local clear = act == "rc-clear"
		local ids: { number }, panes: { [number]: boolean } = {}, {}
		for _, part in string.split(if clear then value or "" else "", ",") do
			local pane = tonumber(string.match(part, "^p(%d+)$"))
			if pane ~= nil then
				panes[pane] = true
			else
				table.insert(ids, tonumber(part))
			end
		end
		if clear and not RecentClosed.mark_rows(tern, C.RECENT_CLOSED_CLEARED_KEY, C.RECENT_CLOSED_CLEARED_IDS_KEY, ids, os.time()) then
			notice(roster, "Simul could not clear the closed sessions")
			return
		end
		-- Folding keeps what the fold drew seen, before the look could.
		local seen = table.clone(ui.closed_drawn or {})
		table.move(ids, 1, #ids, #seen + 1, seen)
		RecentClosed.mark_rows(tern, C.RECENT_CLOSED_SEEN_KEY, C.RECENT_CLOSED_SEEN_IDS_KEY, seen, os.time())
		if clear then
			RecentClosed.clear(roster.rc_landing, panes)
		end
		ui.closed_fold = if not clear and not ui.closed_fold then true else nil
		ui.closed_all, ui.closed_drawn = nil, nil
	elseif act == "step-card" then
		step_card(roster, n or 1)
	elseif act == "step-lane" then
		step_lane(roster, n or 1)
	elseif act == "card" or act == "head" then
		local pane = tonumber(value)
		if pane ~= nil then
			tap_card(roster, pane, typing, act == "head")
		end
	elseif act == "lane" then
		if value ~= nil then
			-- A lane chip in the projects view's bar opens that lane.
			set_view(roster, "agents")
			set_lane(roster, value)
		end
	elseif act == "close-card" then
		ui.open, ui.open_in_projects = nil, nil
	elseif act == "view-agents" then
		set_view(roster, "agents")
	elseif act == "view-projects" then
		if (ui :: any).arena_kit then require("./lib/kit_arena").leave(ui, false) end
		set_view(roster, "projects")
	elseif act == "sheet-settings" then
		open_sheet(roster, "settings", nil)
		-- `sheet-settings=<tab>[.<group>]` (a card part's menu, a check's fix,
		-- Edit mapping) opens that tab, at that group.
		if value ~= nil and value ~= "" then perform(roster, "settings-page", value, nil, nil) end
	elseif act == "sheet-keys" then
		open_sheet(roster, "keys", nil)
	elseif act == "sheet-restart" then
		-- The review of every idle agent on an older omp (`r` off such a card,
		-- the lane toggle's hold).
		open_sheet(roster, "restart", nil)
	elseif act == "restart" then
		-- One agent's restart (`r` on its card, its menu's entry, the Restart
		-- of a card Tern no longer draws): an idle one restarts at once, and
		-- its card lights when the window has done it (`absorb`); one that
		-- works or waits, or cannot restart now, gets the review, which says
		-- what stops or why not (Route.restart_at_once). `idle`: the window
		-- reads it once more just before omp stops, and a turn that started
		-- meanwhile is left alone (window.luau `restart_agents`).
		local pane = target_pane(roster, value)
		if pane ~= nil then
			local targets = Route.targets(Search.current(roster, os.time()), pane)
			if Route.restart_at_once(targets) then
				Route.send_restart({ targets = { { pane = targets[1].pane, identity = targets[1].identity } }, idle = true,
					reason = if targets[1].bare then "feed" else nil },
					function(pane) return window_of(roster, pane) end, function(part, window) return make_action(roster, "restart", nil, nil, part, nil, nil, window) end)
			else
				open_sheet(roster, "restart", tostring(pane))
			end
		end
	elseif act == "sheet-new" then
		open_sheet(roster, "new", value)
	elseif act == "crew-close" and value ~= nil then
		local root = tonumber(value)
		if root ~= nil then
			require("./lib/new_kept").keep(roster)
			ui.sheet = Route.close_crew(ui, Search.current(roster, os.time()), root, function(file, member)
				return require("./lib/actions").close_review(tern, file, member, os.time())
			end)
			if ui.sheet == nil then notice(roster, "That crew is gone") end
		end
	elseif act == "interrupt" then
		-- The stop of a working card, or `i`: Ctrl-C at once, as "interrupt
		-- and send" does; the agent keeps its partial output and waits for the
		-- next prompt. A stop right after a send from the same card's field is
		-- the second tap of a double tap on send, and does nothing
		-- (Route.stop_ignored). The stop breathes until the window answers
		-- (ctx.stopping); the turn's end is the result.
		local pane = target_pane(roster, value)
		if pane ~= nil and not Route.stop_ignored(roster.sent_tap, pane, tern.now() :: number) then
			local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
			if agent == nil then
				notice(roster, "That agent is gone")
			elseif agent.state ~= "working" then
				notice(roster, "Nothing to interrupt: it is not working")
			elseif roster.stop_sent[pane] == nil or not Route.stop_holds(roster.stop_sent[pane], agent)
				or (tern.now() :: number) - roster.stop_sent[pane].at > C.TIME.stop_wait_s * 1000 then
				-- One stop for each turn: a stop on its way for an earlier
				-- turn holds back none for this one.
				local record = make_action(roster, "interrupt", pane, Route.identity(agent), nil)
				if record ~= nil then
					roster.stop_sent[pane] = { id = record.id, at = tern.now() :: number, since = agent.since, session = agent.session }
					require("./lib/fx").render_later(roster, C.TIME.stop_wait_s * 1000 + 100)
				end
			end
		end
	elseif act == "sheet-close" then
		local pane = target_pane(roster, value)
		if pane ~= nil then
			open_confirm(roster, "close", pane)
			-- Outside the working lane a close asks nothing: it waits for its
			-- undo time instead (lib/close_undo.luau).
			if ui.sheet ~= nil and ui.sheet.kind == "close" then
				require("./lib/close_undo").hold(roster, ui.sheet, pane, { api = tern, confirm = sheet_confirm, refresh = refilter, order = derive_search })
			end
		end
	elseif act == "close-undo" then
		-- The undo line's button (`close-undo=<pane>`), or `u` (the newest).
		local back = require("./lib/close_undo").undo(roster, tonumber(value), { api = tern, confirm = sheet_confirm, refresh = refilter, order = derive_search })
		if back ~= nil then
			-- Back in its lane's order, and open; a filter that hides it goes,
			-- as row-open's does. The filter runs again first: a last worker is
			-- found with its crew, which only now is back. A closed window's row
			-- counts among the found.
			refilter(roster)
			local found = roster.filtered ~= nil and Model.by_pane(roster.filtered.list.agents, back) ~= nil
			for _, row in (if roster.filtered ~= nil then roster.filtered.list.background else nil) or {} do
				if row.pane == back then found = true end
			end
			local hidden = roster.filtered ~= nil and not found
			if hidden then
				close_search(roster, true)
			end
			if ui.view == "agents" then
				select_pane(roster, back, "start")
			elseif ui.view == "projects" then
				-- Arena's cursor goes back to its line, as a cancelled sheet left it.
				ui.cursor_file = nil
				set_cursor(ui, "projects", back)
			end
		end
	elseif act == "bg-here" or act == "bg-close" then
		local pane = tonumber(value)
		open_background(roster, if act == "bg-here" then "bring" else "close", pane)
		-- A closed window's row closes with an undo too, unless it works.
		if act == "bg-close" and pane ~= nil and ui.sheet ~= nil and ui.sheet.kind == "close" then
			require("./lib/close_undo").hold(roster, ui.sheet, pane, { api = tern, confirm = sheet_confirm, refresh = refilter, order = derive_search })
		end
		-- An idle agent comes here at once: its new tab here is the result.
		-- The sheet stays only for one whose turn, open question, background
		-- jobs or subagents the close would stop (its omp's feed tells).
		if act == "bg-here" and ui.sheet ~= nil and ui.sheet.kind == "bring" then
			local extra = Route.extra(ui.sheet)
			local row = extra.background
			if row ~= nil and extra.stops == nil and not row.working then sheet_confirm(roster) end
		end
	elseif act == "bg-done" then
		-- A closed window's agent marked done (lib/background.luau): the host
		-- half that looks moves its `seen` forward and stores the look again.
		local pane = tonumber(value)
		if pane ~= nil then
			local Background = require("./lib/background")
			if not require("./lib/kv").change(tern, Background.DONE_KEY, function(raw) return Background.mark_done(raw, pane, os.time()) end) then
				notice(roster, "Could not mark the agent done, try again")
			end
		end
	elseif act == "closed-toggle" then
		-- Find's "+N closed" chip (lib/v_row.luau). Off holds until the search
		-- is cleared, so it does not come back by itself (lib/search.luau).
		local filtered = roster.filtered
		if filtered ~= nil and filtered.closed.on then
			ui.closed_on, ui.closed_refused = nil, true
		else
			ui.closed_on, ui.closed_refused = true, nil
		end
		refilter(roster)
	elseif act == "find-window" then
		-- The note's closed window (lib/v_top.luau): find shows its agents, in
		-- the agents view (the projects view draws no closed window's agent) and,
		-- one lane at a time, in the lane of the one that needs you (else the first).
		set_view(roster, "agents")
		focus_search(roster)
		TextEdit.set(Search.buffer(ui), Top.window_query(value or ""))
		refilter(roster)
		local rows = if roster.filtered ~= nil then roster.filtered.list.background or {} else {}
		local pick = rows[1]
		for _, row in rows do
			if row.needs then pick = row; break end
		end
		if pick ~= nil then
			set_lane(roster, Top.background_lane(pick))
		end
	elseif act == "sheet-cancel" then
		sheet_cancel(roster)
	elseif act == "settings-close" then
		close_sheet(roster)
	elseif act == "tern-settings" then
		-- Settings › Alerts › Open Tern Settings (lib/tern_prefs.luau): the
		-- window half opens Tern's Settings.
		roster.cx:open(require("./lib/tern_prefs").OPEN)
	elseif act == "hints-reset" then
		-- Settings › Display › Start over (lib/hints.luau): every key hint
		-- shows again.
		require("./lib/hints").reset(tern)
		close_sheet(roster)
	elseif act == "show-tour" then
		-- The keys sheet's Show the tour (lib/tour.luau): from its first step,
		-- in this roster. The tour points at the lanes, so it goes to them.
		require("./lib/tour").restart(ui)
		close_sheet(roster)
		local spheres = SphereView.mode.get(ui)
		if spheres then SphereView.mode.act(spheres, "sph:done", nil, nil) end
		set_view(roster, "agents")
	elseif act == "settings-page" or string.match(act, "^settings%-page%-%d$") ~= nil then
		local sheet = ui.sheet
		if sheet ~= nil and sheet.kind == "settings" then
			-- A tab by number (its button, `1` to `4`), or by name with a group to
			-- open at (`replies`, `projects.focus`: Sheets.page_named).
			local name, group = string.match(value or "", "^(%a+)%.?([%a%-]*)$")
			local requested = tonumber(value) or tonumber(string.match(act, "(%d)$")) or (if name ~= nil then Sheets.page_named(name) else nil)
			local extra = Route.extra(sheet)
			-- The open field saves (lib/v_sheets.luau `leave`). A quick action
			-- that cannot be saved keeps its page, so the keys still reach it.
			if extra.field == "quick" and not commit_quick(roster) then return end
			local missed = Sheets.leave(ctx_of(roster), sheet, (roster :: any).mp_api, function() return commit_quick(roster) end)
			if missed ~= nil then notice(roster, missed) end
			local page = requested or ((Sheets.page(sheet) - 1 + (n or 1)) % #Sheets.PAGES + 1)
			Sheets.select_page(ctx_of(roster), page)
			-- A tab opens at its first row, or at the heading of the group named
			-- (lib/v_sheets.luau `group`).
			local top = if group ~= nil and group ~= "" then "layer.scrim.sheet.content.body.inner.g-" .. group
				else Sheets.row_path(sheet)
			queue_frame(roster, { top, "layer.scrim.sheet.content.tabs" }, "main.app", "start")
			if group ~= nil and group ~= "" then
				-- A sheet that this act opened is still rising, and its scroller
				-- takes no reveal until the rise (260 ms) is over: as the
				-- new-agent list's (open_sheet), the group's comes again after it.
				tern.timer(320, function()
					if roster.ui.sheet == sheet and Sheets.page(sheet) == page then
						queue_frame(roster, { top }, nil, "start")
					end
				end)
			end
		end
	elseif act == "settings-reset" then
		reset_setting(roster, tonumber(value))
	elseif act == "quick-move" then
		-- ⌥↑ ⌥↓ on the Replies page: the action at the cursor, one place.
		local sheet = ui.sheet
		local at = if sheet ~= nil and sheet.kind == "settings" then sheet.sel - #Sheets.SETTINGS else 0
		if at >= 1 and n ~= nil then
			quick_list_act(roster, if n < 0 then "qa-up" else "qa-down", tostring(at))
		end
	elseif string.sub(act, 1, 3) == "qa-" then
		-- The Replies page's list (lib/v_quick.luau): states, mode, move,
		-- remove, undo, defaults, the note, a closed line's edit.
		quick_list_act(roster, act, value)
	elseif act == "sheet-confirm" then
		if ui.sheet ~= nil and Route.extra(ui.sheet).from_menu then (roster :: any).menu_return = tern.now() end
		sheet_confirm(roster)
	elseif act == "sheet-do" then
		-- A click on the confirm button confirms whatever the cursor chose.
		if ui.sheet ~= nil then
			ui.sheet.cancel = false
		end
		sheet_confirm(roster)
	elseif act == "sheet-change" then
		sheet_change(roster)
	elseif act == "sheet-move" then
		if ui.sheet ~= nil then
			if ui.sheet.kind == "settings" then
				local first, last = Sheets.page_bounds(ctx_of(roster))
				ui.sheet.sel = math.clamp(ui.sheet.sel + (n or 1), first, math.max(first, last))
			elseif ui.sheet.kind == "sessions" then
				require("./lib/v_sessions").move(ctx_of(roster), ui.sheet, n or 1)
			else
				Route.move(ui.sheet, n or 1, Sheets.rows(ctx_of(roster)))
			end
			-- The cursor row stays in sight inside the sheet's own scroller.
			local path = if ui.sheet.kind == "sessions" then require("./lib/v_sessions").row_path(ui.sheet.sel) else Sheets.row_path(ui.sheet)
			queue_frame(roster, { path }, nil)
		end
	elseif act == "sheet-toggle" then
		if ui.sheet ~= nil then
			Route.toggle(ui.sheet)
		end
	elseif act == "sheet-field" then
		sheet_field(roster)
	elseif act == "field-key" then
		field_key(roster, key)
		if ui.sheet ~= nil and ui.sheet.kind == "settings" then
			local path = Sheets.field_path(ui.sheet)
			if path ~= nil then queue_frame(roster, { path }, nil, "nearest") end
		end
	elseif act == "new-next" or act == "new-pick" then
		local sheet = ui.sheet
		if sheet ~= nil and sheet.kind == "new" then
			local ctx = ctx_of(roster)
			local extra = Route.extra(sheet)
			-- The tap carries the rendered folder, not its position in a list
			-- that can change before the focus event arrives.
			if act == "new-pick" then
				if extra.step ~= 1 or extra.naming or not value then return end
				for _, project in New.rows(ctx, extra.filter.text) do
					if project.cwd == value then new_step(roster, value); break end
				end
				return
			end
			if extra.naming == true then
				-- ⏎, the keyboard's return or the arrow in the name field: the
				-- message in the folder the name makes; a name that makes none
				-- shakes its folder line.
				-- The sphere picker supplies the projects folder. Other folder
				-- can also open the setup step before the message.
				local SpheresEditor = require("./lib/spheres_editor")
				SpheresEditor.bind(roster)
				local how, root = "message", extra.root or require("./lib/new_folder").DEFAULT_ROOT
				extra.bx_base = nil
				if SpheresEditor.adding(ui) or SpheresEditor.on(ctx) then
					local made, projects_folder = SpheresEditor.finish(ctx, sheet)
					how, root = made, projects_folder or root
				end
				if how == "stay" or (how == "message" and New.finish_name(sheet, root)) then
					focus_field(roster, sheet, "prompt")
				else
					extra.nudge, extra.nudge_at = (extra.nudge or 0) + 1, os.time()
					require("./lib/fx").render_later(roster, 3200)
				end
			elseif not New.may_pick(sheet, ctx) then
				-- A message in the search and no arrow has chosen a project for
				-- it: ⏎ does not guess, the line over the search shakes.
				extra.nudge, extra.nudge_at = (extra.nudge or 0) + 1, os.time()
				require("./lib/fx").render_later(roster, 3200)
			else
				local rows = New.rows(ctx, if extra.filter ~= nil then extra.filter.text else "")
				local row = rows[New.sync(sheet, rows)]
				if row ~= nil then new_step(roster, row.cwd) end
			end
		end
	elseif act == "new-back" then
		new_step(roster, nil)
	elseif act == "new-line" then
		-- A layer's line on the start page (lib/start_lane.luau
		-- `st<visit>v<n>`) does its tap or action (`layer-act=…`; a draft
		-- fills the message), then the typing goes back to the message.
		local sheet = ui.sheet
		local extra = if sheet ~= nil and sheet.kind == "new" then Route.extra(sheet) else nil
		local visit, line = string.match(value or "", "^(%d+)v(%d+)$")
		if extra == nil or extra.step ~= 2 or visit == nil or extra.form.fresh ~= nil then return end
		local line_act = require("./lib/start_lane").tap(sheet, tonumber(visit) :: number, tonumber(line) :: number, extra.form.cwd)
		local line_kind, line_value = string.match(line_act or "", "^([^=]+)=(.*)$")
		if line_kind ~= nil then
			local holder: any = roster
			holder.start_fill = { sheet = sheet, visit = tonumber(visit) }
			perform(roster, line_kind, line_value, nil, nil)
			holder.start_fill = nil
		end
		if ui.sheet == sheet then focus_field(roster, sheet :: C.Sheet, "prompt") end
	elseif act == "new-older" then
		-- `N older ›` on step 2's `Pick up where you left off`: the session
		-- explorer of the form's folder, on the first session the form does
		-- not list. The form waits under it (`back`): esc returns to it, and a
		-- resume takes its message (`sheet_cancel`, `sheet_change`).
		local sheet = ui.sheet
		local extra = if sheet ~= nil and sheet.kind == "new" then Route.extra(sheet) else nil
		if extra == nil or extra.step ~= 2 or extra.pending ~= nil or extra.form == nil then return end
		local Sessions = require("./lib/v_sessions")
		local ctx = ctx_of(roster)
		local explorer = Sessions.open(ctx, extra.form.cwd)
		Route.extra(explorer).back = sheet
		-- The session after the form's last line, found by its file.
		local project = New.project(ctx, extra.form.cwd)
		local after = if project ~= nil then project.past[(tonumber(value) or 0) + 1] else nil
		if after ~= nil then Sessions.choose(ctx, explorer, after.file) end
		ui.sheet = explorer
		queue_frame(roster, { Sessions.row_path(explorer.sel) }, "main.app")
	elseif act == "new-open" or act == "new-resume" then
		-- A row of step 2's Agents panel (lib/v_new.luau `agent_sections`):
		-- a running agent's card, or a past session to resume, instead of a
		-- new agent. The form closes for good: no page or layer comes back.
		local sheet = ui.sheet
		local extra = if sheet ~= nil and sheet.kind == "new" then Route.extra(sheet) else nil
		if extra == nil or extra.step ~= 2 or extra.pending ~= nil then return end
		if act == "new-resume" then
			-- The line's session by its file (the list can change under the
			-- form): one that left it (claimed, now live) is not resumed.
			local project = New.project(ctx_of(roster), extra.form.cwd)
			for _, session in if project ~= nil then project.past else {} do
				if session.file == value then
					resume_from_form(roster, sheet :: C.Sheet, session.file)
					return
				end
			end
			return
		end
		local pane = tonumber(value)
		if pane == nil or Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) == nil then return end
		extra.origin = nil
		close_sheet(roster)
		if roster.filtered ~= nil and Model.by_pane(roster.filtered.list.agents, pane) == nil then close_search(roster, true) end
		-- The projects view opens a card in place of its agent's line; a
		-- project card that draws no such line (Agents' row leaves out the
		-- agent's lane, as its default dots do, or cards by layer) has no
		-- place for it, so the card opens in the agents view, as the one
		-- row's hold does (`row-open`). Before, the form closed onto the
		-- projects view and no card showed (user, 2026-11-29).
		if ui.view == "projects" then
			local drawn = false
			for _, entry in Projects.order(ctx_of(roster)) do
				if entry.pane == pane then drawn = true; break end
			end
			if not drawn then set_view(roster, "agents") end
		end
		select_pane(roster, pane, "start")
	elseif act == "new-project" or act == "new-temp" then
		local sheet = ui.sheet
		if sheet ~= nil and sheet.kind == "new" then
			if act == "new-project" then
				require("./lib/spheres_editor").begin(ui, ctx_of(roster))
				New.begin_name(sheet, ctx_of(roster))
			else
				-- The roster's own count of temp taps keeps two starts of one second apart.
				local taps: any = roster
				taps.temp_seq = (taps.temp_seq or 0) + 1
				New.begin_temp(sheet, ctx_of(roster), require("./lib/new_folder").temp_stamp(os.date("%m%d-%H%M%S"), roster.pane, taps.temp_seq))
			end
			focus_field(roster, sheet, "prompt")
		end
	elseif act == "new-name-off" then
		local sheet = ui.sheet
		local SpheresEditor = require("./lib/spheres_editor")
		local setup = SpheresEditor.setup(ui)
		if setup ~= nil then
			require("./lib/project_setup").cancel(setup)
		elseif sheet ~= nil and sheet.kind == "new" then
			New.end_name(sheet)
			Route.extra(sheet).project_reveal = "pick"
			queue_frame(roster, nil, "main.app")
		end
	elseif act == "new-backspace" then
		local sheet = ui.sheet
		if sheet ~= nil and sheet.kind == "new" then
			if New.backspace(sheet, tern.now()) then
				new_step(roster, nil)
			else
				field_key(roster, key)
			end
		end
	elseif act == "new-clear" then
		-- The × beside the message: it empties the field.
		local sheet = ui.sheet
		if sheet ~= nil and sheet.kind == "new" and Route.extra(sheet).pending == nil then
			local buf = Route.extra(sheet).form.prompt
			TextEdit.set(buf, "")
			buf.images, buf.pastes = nil, nil
			focus_field(roster, sheet, "prompt")
		end
	elseif act == "new-option" or act == "new-model-prev" then
		local sheet = ui.sheet
		if sheet ~= nil and sheet.kind == "new" then
			if value ~= "worktree" or not require("./lib/new_worktree").tap(roster) then New.option(sheet, if act == "new-model-prev" then "model" else value or "", if act == "new-model-prev" then -1 else n) end
			focus_field(roster, sheet, "prompt")
		end
	elseif act == "new-move" or act == "new-filter-clear" then
		local sheet = ui.sheet
		if sheet ~= nil and sheet.kind == "new" then
			local extra = Route.extra(sheet)
			if act == "new-filter-clear" and value == "esc" and require("./lib/new_kept").message(roster, extra.filter.text) then
				-- A message typed into the search is not thrown away: esc closes
				-- the form, which keeps it.
				sheet_cancel(roster)
				return
			elseif act == "new-filter-clear" then
				TextEdit.set(extra.filter, "")
				sheet.sel, extra.sel_mark = 1, nil
			elseif not New.first_arrow(sheet, ctx_of(roster)) then
				local rows = New.rows(ctx_of(roster), extra.filter.text)
				sheet.sel = New.move(New.sync(sheet, rows), n or 1, #rows)
			end
			extra.project_reveal = if act == "new-move" then "pick" else "first"
		end
	elseif act == "choice" then
		-- `choice=<name>:<value>`: a segment of a choice row in settings.
		local name, chosen = string.match(value or "", "^([%w_]+):(.+)$")
		if name ~= nil and C.CHOICES[name] ~= nil then
			toggle_setting(roster, name, chosen)
		end
	elseif act == "setting-step" then
		local setting = if ui.sheet ~= nil then Sheets.SETTINGS[ui.sheet.sel] else nil
		local options = if setting ~= nil then C.CHOICES[setting.name] else nil
		if setting ~= nil and setting.name == "classify_model" then
			-- ← → turn the classifier off, and back to the model it had.
			require("./lib/model_pick").toggle_off(roster.settings.classify_model or C.CLASSIFY.model, (roster :: any).mp_api)
		elseif setting ~= nil and options ~= nil then
			if n == 0 then
				reset_setting(roster)
			else
				toggle_setting(roster, setting.name, nil, n or 1)
			end
		end
	elseif act == "set" then
		if value ~= nil then
			local quick = string.match(value, "^quick:(%d+)$")
			if quick ~= nil then
				begin_quick(roster, tonumber(quick) :: number)
			else
				toggle_setting(roster, value)
			end
		end
	elseif act == "copy-row" then
		-- A message a card with no reply area shows (lib/v_card.luau): its
		-- words as they would have gone.
		local pane_text, fid = string.match(value or "", "^(%d+):(.+)$")
		local draft = ui.drafts[pane_text or ""]
		for _, flight in (if draft ~= nil then draft.flights else nil) or {} do
			if flight.id == fid then
				local shown = Images.expand(flight.text, flight.images)
				if copy_text(roster, require("./lib/pastes").expand(shown, flight.pastes) or shown) then
					notice(roster, "Message copied")
				end
			end
		end
	elseif act == "copy-path" then
		-- A right-click entry (lib/menus.luau): a folder or a session file's
		-- path. A check pops on the row it came from (lib/fx.luau), no notice.
		if value ~= nil and value ~= "" then
			local Fx = require("./lib/fx")
			local origin, path = Fx.origin(value)
			if copy_text(roster, path) and origin ~= nil then
				Fx.copied(roster, origin)
			end
		end
	elseif act == "copy-prompt" or act == "copy-answers" then
		-- A hold menu's entry (lib/menus.luau) or the button under the prompt
		-- (lib/v_prompt.luau): the prompt that began the agent's turn as its
		-- sender wrote it, or your answers to its newest ask
		-- (lib/turn_copy.luau). A check pops on the card, or on the button its
		-- value names; a prompt the read cut says so, as a cut message does.
		local TurnCopy = require("./lib/turn_copy")
		local origin, of = require("./lib/fx").origin(value or "")
		local pane = tonumber(of)
		if pane ~= nil then
			local text: string?, whole = nil, true
			if act == "copy-prompt" then
				text, whole = TurnCopy.prompt(pane)
			else
				text = TurnCopy.answers(pane)
			end
			if copy_text(roster, text) then
				if whole then
					require("./lib/fx").copied(roster, origin or "a" .. tostring(pane))
				else
					notice(roster, "Prompt copied (shortened)")
				end
			end
		end
	elseif act == "copy-text" or act == "copy-turn" then
		-- A hold menu's entry: the agent's response, whole when the roster
		-- can read it (an idle agent's transcript, the full text the open
		-- card asked for, or what an open ask showed), else the list's own
		-- text, cut at LIMIT.text. `copy-turn`: the prompt, your answers and
		-- that response as Markdown (lib/turn_copy.luau).
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(value))
		if agent ~= nil then
			local text: string? = nil
			local shortened = false
			if agent.state == "waiting_input" then
				text = if fixture.enabled then local_text(agent.pane, agent) else Transcript.ask_text(agent.pane)
				if text ~= nil then
					text, shortened = cut_text(text)
				end
			elseif agent.state == "idle" then
				-- The last message only: never a cancelled ask's posts.
				text = if fixture.enabled then local_text(agent.pane)
					elseif Transcript.finished(agent.pane) then Transcript.full_final_text(agent.pane) else nil
				if text == nil then
					text = C.full_message(ui, agent)
				end
				if text ~= nil then
					text, shortened = cut_text(text)
				end
			end
			if text == nil and agent.text ~= nil then
				text = agent.text
				shortened = (utf8.len(text) or #text) >= C.LIMIT.text
			end
			if act == "copy-turn" and text ~= nil and text ~= "" then
				local TurnCopy = require("./lib/turn_copy")
				local prompt, whole = TurnCopy.prompt(agent.pane)
				text = if prompt ~= nil then TurnCopy.turn(prompt, TurnCopy.answers(agent.pane), text) else nil
				shortened = shortened or not whole
			end
			if copy_text(roster, text) then
				-- A cut message changes what a paste gives: that stays a notice.
				if shortened then
					notice(roster, if act == "copy-turn" then "Turn copied (shortened)" else "Message copied (shortened)")
				else
					require("./lib/fx").copied(roster, "a" .. tostring(agent.pane))
				end
			end
		end
	elseif act == "copy-resume" then
		-- A right-click entry on a past session's line: the shell command that
		-- resumes it (`value` is its file), as the resume tab runs it.
		-- From an agent's card (`a<pane>|<file>`): its own session file, in
		-- its folder.
		local Fx = require("./lib/fx")
		local origin, file = Fx.origin(value or "")
		local session, cwd = past_session(file)
		local live = if session == nil and origin ~= nil and string.sub(origin, 1, 1) == "a"
			then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(string.sub(origin, 2))) else nil
		if live ~= nil and (live.session_file or live.tern_file) == file and live.cwd ~= "" then
			session, cwd = { file = file, title = live.title, at = live.since }, live.cwd
		end
		if session ~= nil and cwd ~= nil then
			if simul.has_control(cwd) or simul.has_control(session.file) then
				notice(roster, "no resume command: a name has a control character")
			else
				if copy_text(roster, "cd -- " .. simul.shell_quote(cwd) .. " && omp --resume " .. simul.shell_quote(session.file)) and origin ~= nil then
					Fx.copied(roster, origin)
				end
			end
		end
	elseif act == "omp-screen" then
		-- `<screen>:<folder>` from a project page's "in omp" buttons: omp opens
		-- on that screen in a card over Simul (the window starts it). The mark
		-- goes up now: the card must not show before its style (omp-card.css).
		local screen, cwd = string.match(value or "", "^([a-z]+):(.+)$")
		-- `renew`: nothing here waits for this pane or is not in `dump`: a send
		-- on its way or held for the turn's end or a cold cache, an unstarted
		-- edit, an unsent form answer or password, a command picked for after
		-- an answer, an image still being pasted, a setting or Kit text that
		-- was not saved, a notice not yet said
		-- (lib/omp_card.luau).
		local renew = #roster.outbox == 0 and next(roster.forms) == nil and next(roster.pasting) == nil
			and next(ui.after_dialog or {}) == nil and #roster.lost_said == 0
			and not require("./lib/form_drafts").holds(ui) and not require("./lib/form_drafts").holds(roster.page_hooks)
			and not require("./lib/form_drafts").holds((roster :: any).mp_api) and not require("./lib/kit_arena").unsaved(ui)
		for _, draft in Route.Field.all(ui) do
			renew = renew and not (Reply.in_flight(draft) or draft.after_turn or draft.stopping or draft.held_source ~= nil
				or draft.resend ~= nil or (draft.secret and draft.buf.text ~= "") or require("./lib/v_cold").pending(ui, draft.pane))
		end
		if screen ~= nil and make_action(roster, "omp-screen", nil, nil, { cwd = cwd, screen = screen, renew = renew }) ~= nil then
			(roster :: any).omp_card = true
		end
	elseif act == "omp-card-close" then
		-- The dim round an omp screen, or ⎋ on Simul: the card goes, then the
		-- window says so (`OMP_CARD_ACT`).
		make_action(roster, "omp-card-close", nil, nil, nil, true)
	elseif act == "terminal" then
		-- A right-click entry: a shell tab in the folder (the window opens it).
		if value ~= nil and value ~= "" then
			make_action(roster, "terminal", nil, nil, { cwd = value })
		end
	elseif act == "git" then
		-- A project's git facts open its folder in Tern's git block.
		if value ~= nil and string.sub(value, 1, 1) == "/" then
			make_action(roster, "git", nil, nil, { cwd = value })
		end
	elseif act == "run-page" then
		-- The project page's Commands card (lib/run_layer.luau page_card).
		if type(value) == "string" then
			Projects.runs_changed()
			require("./lib/run_layer").page_act(value, {
				open = function(url: string) require("./lib/own_tab").here(tern, roster, url) end,
				send = function(payload: { [string]: any })
					make_action(roster, "run" :: C.ActKind, nil, nil, payload)
				end,
				ui = roster.ui,
				window = if roster.list ~= nil then roster.list.window else nil,
			})
		end
	elseif act == "open-url" then
		-- A forge row (Forge Queue filtered to its repository) or count (its
		-- page on the forge; lib/layer_sources.luau forge_fact), or a
		-- provider's `link` action (lib/layer_act.luau).
		local url = Layers.link_url(value)
		if url ~= nil then
			local ok, err = pcall(function() roster.cx:open(url) end)
			if not ok then notice(roster, "Cannot open " .. url .. ": " .. tostring(err)) end
		end
	elseif act == "git-agent" then
		-- `g` or the open card's branch icon: the agent's folder in the git
		-- block, beside the agent's pane.
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, target_pane(roster, value))
		if agent ~= nil and string.sub(agent.cwd, 1, 1) == "/" then
			make_action(roster, "git", nil, nil, { cwd = agent.cwd, pane = agent.pane })
		end
	elseif act == "files-agent" then
		-- The card menu's "show its folder in the Files pane": the agent's pane
		-- comes forward and takes the focus, then Tern's Files pane shows.
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, target_pane(roster, value))
		if agent ~= nil and string.sub(agent.cwd, 1, 1) == "/" then
			make_action(roster, "files", nil, nil, { pane = agent.pane })
		end
	elseif act == "dismiss-all" then
		-- A right-click entry on a project card (`dismiss-all=p:<needs>:<name>`,
		-- each a Shown.need): the check of the cards that needed you when the
		-- menu was built, so one that arrives or asks anew keeps its place.
		local Shown = require("./lib/shown")
		local needs, name = string.match(value or "", "^p:([^:]*):(.*)$")
		if name ~= nil and roster.list ~= nil then
			local listed: { [string]: string } = {}
			for _, mark in string.split(needs :: string, ",") do listed[string.match(mark, "^%d*") or ""] = mark end
			for _, agent in (Search.current(roster, os.time()) :: C.List).agents do
				-- A crew's lead can stand in its worker's lane (lib/links.luau): it does not need you itself.
				local mark = listed[tostring(agent.pane)]
				if mark ~= nil and Shown.asks(mark, agent) and (agent.own_lane or agent.lane) == "needs" and agent.project == name then
					dismiss_soon(roster, agent.pane)
				end
			end
		end
	elseif (act == "cmd" or act == "role-switch" or act == "role-level" or act == "effort-set") and value ~= nil
		and require("./lib/after_dialog").waits(require("./lib/feed").live(tern, Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(string.match(value, "^(%d+):"))), os.time()), act) then
		-- Picked while the agent waits on a dialog: what it would type now goes
		-- to the dialog, so it runs once the dialog is answered
		-- (lib/after_dialog.luau). The open card shows it, with a way to drop
		-- it; a card not on screen has only the notice to say so.
		local AfterDialog = require("./lib/after_dialog")
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, tonumber(string.match(value, "^(%d+):"))) :: C.Agent
		AfterDialog.put(ui, agent, act, value, os.time())
		if not C.card_on_screen(ui, agent.pane) then
			notice(roster, AfterDialog.label(act, value) .. " after you answer")
		end
	elseif act == "after-dialog-drop" then
		local pane = tonumber(value)
		if pane ~= nil then
			require("./lib/after_dialog").drop(ui, pane)
			local draft = ui.drafts[tostring(pane)]
			if draft ~= nil then draft.mark_tap = tern.now() end
		end
	elseif act == "cmd" or act == "role-switch" or act == "role-level" or act == "effort-set" then
		local AfterDialog = require("./lib/after_dialog")
		-- This role or effort is the newer one: one that waits for an answer goes.
		local pane = tonumber(string.match(value or "", "^(%d+):"))
		local waits = if act ~= "cmd" and pane ~= nil then AfterDialog.of(ui, pane) else nil
		if waits ~= nil and waits.act ~= "cmd" then AfterDialog.drop(ui, pane :: number) end
		AfterDialog.perform(roster, act, value or "")
	elseif act == "jump" then
		local pane = target_pane(roster, value)
		if pane ~= nil then
			jump_to(roster, pane)
		end
	elseif act == "cut-continue" or act == "cut-all" then
		local CutOff = require("./lib/cut_off")
		local panes: { number } = {}
		if act == "cut-continue" then
			local pane = target_pane(roster, value)
			if pane ~= nil then panes = { pane } end
		else
			-- The list the lane draws: Find narrows the count and the press alike.
			local shown = if roster.filtered ~= nil then roster.filtered.list else Search.current(roster, os.time())
			if shown ~= nil then panes = CutOff.count(ui, shown, os.time()) end
		end
		CutOff.start(ui, panes, act == "cut-all", cut_off_deps(roster))
	elseif act == "dismiss" or act == "unpark" or act == "snooze" or act == "wake" then
		local pane = target_pane(roster, value)
		if pane ~= nil then
			local shown = Search.current(roster, os.time())
			local agent = Model.by_pane(if shown ~= nil then shown.agents else nil, pane)
			if act == "snooze" and (agent == nil or not require("./lib/snooze").can(agent, os.time(), shown)) then
				-- A cold card is not snoozed (0.83.0): `s` does nothing.
				return
			elseif act == "dismiss" or act == "snooze" then
				dismiss_soon(roster, pane, if act == "snooze" then "snooze" else nil)
			elseif act == "wake" then
				-- A snoozed card back into the queue, lit as it arrives (0.79.0);
				-- a crew's card with all its snoozed members.
				local woke = false
				for _, member in require("./lib/snooze").snoozed_in(shown, agent or { pane = pane } :: any) do
					if make_action(roster, "dismiss", member.pane, nil, { mode = "wake", group = member.snooze_group or "", at = member.dismissed_at }) ~= nil then
						roster.arrived_at[member.pane] = tern.now()
						woke = true
					end
				end
				if woke then
					roster.arrived_at[pane] = tern.now()
				end
			else
				make_action(roster, act :: C.ActKind, pane, nil, if agent ~= nil then { file = agent.parked_file } else nil)
			end
		end
	elseif act == "crew-land" then
		-- An unreported worker's "ask LEAD to land W1": a prompt to its lead
		-- (CONTEXT.md: land, cleanup duty).
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, target_pane(roster, value))
		local lead = if agent ~= nil then require("./lib/v_crew").parent(roster.list, agent :: C.Agent) else nil
		if agent ~= nil and lead ~= nil then
			local name = string.match(agent.title, "([%w_%-]+):") or agent.title
			do_send(roster, lead.pane, string.format("%s (pane %d) is still open from your last task. Land its work, then close it.", name, agent.pane))
			-- The cold cache's question about it shows on the lead's own tab.
			local shown = Search.current(roster, os.time())
			local member, top = Route.Crew.agent(shown, agent.pane), Route.Crew.agent(shown, lead.pane)
			if member ~= nil and top ~= nil and top.crew ~= nil and top.crew == member.crew and require("./lib/v_cold").waiting(ui, lead.pane) then
				leave_editor(roster, true)
				Route.Crew.choose(ui, shown, top.crew, lead.pane)
			end
		end
	elseif act == "crew-leave" or act == "crew-join" then
		-- Your leave or join choice (lib/crew_choice.luau).
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, target_pane(roster, value))
		if agent ~= nil then
			local pane = agent.pane
			require("./lib/crew_choice").save(tern, roster.list, agent, act == "crew-leave", function(text) notice(roster, text) end, function()
				-- The crew card moves at the next poll: your act (lib/own_moves.luau).
				require("./lib/own_moves").note(roster.acted_at, { pane }, roster.list, Search.current(roster, os.time()), tern.now() :: number)
			end)
		end
	elseif act == "snooze-alert" then
		-- `<pane>:<minutes>`: a snoozed card's own wake time (0.83.0); on a
		-- crew's card, the wake time of each snoozed member.
		local pane, minutes = string.match(value or "", "^(%d+):(%d+)$")
		local shown = Search.current(roster, os.time())
		local agent = if pane ~= nil then Model.by_pane(if shown ~= nil then shown.agents else nil, tonumber(pane)) else nil
		local members = if agent ~= nil then require("./lib/snooze").snoozed_in(shown, agent) else {}
		if #members == 0 and pane ~= nil then
			make_action(roster, "dismiss", tonumber(pane), nil, { mode = "alert", alert = minutes })
		end
		for _, member in members do
			make_action(roster, "dismiss", member.pane, nil, { mode = "alert", alert = minutes })
		end
	elseif act == "tier-next" or act == "tier-prev" then
		-- J / K in the idle lane (0.83.0, lib/snooze.luau).
		local list = roster.filtered and roster.filtered.list or Search.current(roster, os.time())
		-- A close waiting for its undo time is no tier's card (lib/close_undo.luau).
		local held = require("./lib/close_undo").view(roster)
		local Snooze = require("./lib/snooze")
		-- The line of closed sessions is below every tier.
		local target = if list == nil then nil
			elseif C.on_closed(ui) then (if act == "tier-prev" then Snooze.last(list, os.time(), held) else nil)
			else Snooze.jump(list, os.time(), ui.open or ui.cursor.idle, act == "tier-next", held)
		if target ~= nil then
			select_pane(roster, target, "start")
		end
	elseif act == "reply" then
		local pane = target_pane(roster, value)
		if pane ~= nil then
			do_reply(roster, pane)
		end
	elseif act == "leave-editor" then
		leave_editor(roster)
		place_open(roster)
	elseif act == "text-leave" then
		-- A tap on the open card's text (lib/text_leave.luau): the field was
		-- left above. Tern is asked for no focus, which puts a phone's keyboard
		-- away; what a Mac's keys type next goes back into the field.
		local TextLeave = require("./lib/text_leave")
		TextLeave.left(roster, tonumber(value))
		queue_frame(roster, nil, TextLeave.NO_FOCUS)
		place_open(roster)
	elseif act == "new-here" then
		-- `n` while the projects view's cursor line is out of sight opens the
		-- project list, the cursor's project first (`open_sheet`'s seed):
		-- the press opens the form at once and picks no project you cannot
		-- see (lib/cursor_mark.luau).
		local key_press = value == nil or value == ""
		local cwd = if not key_press then value elseif require("./lib/cursor_mark").hidden(ui) then nil else selection_cwd(roster)
		open_sheet(roster, "new", cwd)
	elseif act == "resume" then
		-- A past session's line (`resume=<file>`), or ⏎ with the cursor on one.
		resume_session(roster, if value ~= nil and value ~= "" then value else ui.cursor_file)
	elseif act == "stop-go" then
		-- A layer's line or row (Projects.order): ⏎ on the cursor, or a tap on
		-- a native table row. On a table click, match the rendered action too:
		-- a newer provider answer may have changed the row under the pointer.
		local id, expected: string? = ui.cursor_file, nil
		if value ~= nil then
			local size, first = string.match(value, "^(%d+):()")
			if size == nil then return end
			local last = (first :: number) + (tonumber(size) :: number) - 1
			if last >= #value then return end
			id, expected = string.sub(value, first :: number, last), string.sub(value, last + 1)
		end
		local ctx = ctx_of(roster)
		local order = if expected ~= nil then require("./lib/v_layer_cards").order(ui) else Projects.order(ctx)
		for _, entry in order do
			if id ~= nil and entry.file == id and entry.act ~= nil and (expected == nil or entry.act == expected) then
				if (expected ~= nil or ui.pivot == "layer") and Projects.layer_action(ctx, id) ~= entry.act then break end
				if value ~= nil and value ~= "" then
					ui.cursor_file = id
					ui.cursor.projects = nil
				end
				local name, rest = string.match(entry.act, "^([^=]+)=(.*)$")
				if name ~= nil and name ~= "stop-go" then perform(roster, name, rest, nil, nil) end
				break
			end
		end
	elseif act == "older" then
		-- The `N older ›` button (`older=<directory>`), or `o` for the cursor's
		-- card: the session explorer.
		open_explorer(roster, value)
	elseif act == "sessions-pick" or act == "sessions-back" or act == "sessions-more" then
		-- A row of the session explorer, its back control (the phone), or its
		-- `Show more` row.
		require("./lib/v_sessions").act(ctx_of(roster), ui.sheet, act, value)
	elseif act == "fold" then
		-- A project card's header (`fold=p:<project name>`).
		toggle_fold(roster, value)
	elseif act == "header-facts" and value ~= nil then
		Projects.toggle_header_facts(ui, value)
	elseif act == "layer" then
		if type(value) == "string" and Layers.OWN[value] then
			local off = ui.layers_off or {}
			ui.layers_off = off
			off[value] = if off[value] then nil else true
			if off[value] and ui.layer_edit == value then ui.layer_edit = nil end
		elseif Layers.is_name(value) then
			local on = ui.layers or {}
			ui.layers = on
			on[value] = if on[value] then nil else true
			if not on[value] and ui.layer_edit == value then ui.layer_edit = nil end
			want_layers(roster)
		end
	elseif act == "layers" or act == "layer-edit" or act == "layer-view" then
		-- The view menu and a layer's sheet (lib/view_menu.luau,
		-- lib/v_layer_sheet.luau). Find's eye drops the keyboard and keeps
		-- the filter.
		if act == "layers" and ui.search_open and (value == "menu"
			or (value == "grid-sort" and ui.view == "projects" and ui.page == nil and ui.pivot ~= "layer")) then
			close_search(roster, false)
		end
		local reveal = require("./lib/v_layer_sheet").act(ui, act, value or "", SphereView.mode.get(ui) ~= nil)
		if reveal ~= nil then roster.layer_reveal = reveal end
		-- An option goes to the provider's request.
		if act == "layer-view" then want_layers(roster) end
	elseif act == "pivot" then
		-- What a projects card stands for (lib/v_projects.luau Projects.pivot);
		-- from Agents it opens Projects in that pivot (the row's projects
		-- toggle).
		if value == "project" or value == "layer" then
			local was = if ui.pivot == "layer" then "layer" else "project"
			ui.pivot = value
			-- Cards by layer have no project sort: its list goes with its chip.
			if value == "layer" then ui.vm_sort_open = nil end
			-- Cards by layer draw no agent card: the card open in Projects
			-- leaves Projects (Agents keeps it open); the cursor stays.
			if value == "layer" and ui.open_in_projects == true then
				ui.open_in_projects = nil
			end
			-- From Projects, the tap's own render keeps the cards it drew and
			-- changes only the toggle; the new cards follow PIVOT_HOLD_MS later
			-- (user, 2026-11-24: the Sphere/Layer toggle lagged on the iPhone
			-- where the lane toggle did not: a lane tap changes a few classes,
			-- a pivot tap about two thirds of the tree, and the toggle waited
			-- for all of it). The cursor's reveal goes with the new cards.
			local held = ui.view == "projects" and ui.page == nil and roster.body ~= nil and value ~= was
			set_view(roster, "projects")
			if value == "project" then repair_projects(roster) end
			if held then
				local PIVOT_HOLD_MS = 40
				local hold = roster.pivot_hold
				local n = if hold ~= nil then hold.n + 1 else 1
				roster.pivot_hold = { body = if hold ~= nil then hold.body else roster.body, n = n }
				tern.timer(PIVOT_HOLD_MS, function()
					local now = roster.pivot_hold
					if now == nil or now.n ~= n then return end
					roster.pivot_hold = nil
					if ui.pivot == "project" or ui.cursor_file ~= nil then queue_frame(roster, reveal_paths(roster), nil) end
					pcall(function() roster.cx:render() end)
				end)
			elseif value == "project" then
				queue_frame(roster, reveal_paths(roster), nil)
			end
		end
	elseif act == "send" then
		-- `send=7:steer` is a mode's button on a working agent's card.
		local pane_text, mode_text = string.match(value or "", "^(%d+):([%a_]+)$")
		local pane = tonumber(pane_text or value) or ui.editing or target_pane(roster, nil)
		local mode: C.Mode? = if mode_text ~= nil and MODE_SET[mode_text] then mode_text :: C.Mode else nil
		if pane ~= nil and (ui.view ~= "agents" or roster.leaving_at[pane] == nil) then
			do_send(roster, pane, nil, mode, nil, nil, nil, "field")
			-- The emptied field puts stop where send was (Route.stop_ignored).
			roster.sent_tap = { pane = pane, at = tern.now() :: number }
		end
	elseif act == "send-mode" then
		-- ⌃1..⌃3 (or ⌘⏎ again) in the field of a working agent whose send waits.
		local pane = ui.choosing
		local mode = MODE_BY_N[n or 1]
		if pane ~= nil and mode ~= nil and (ui.view ~= "agents" or roster.leaving_at[pane] == nil) then
			do_send(roster, pane, nil, mode, nil, nil, nil, "field")
			roster.sent_tap = { pane = pane, at = tern.now() :: number }
		end
	elseif act == "unchoose" then
		-- Back to the text: the modes give way to the send button.
		ui.choosing = nil
	elseif act == "unattach" or act == "paste-mode" then
		unattach(roster, value)
	elseif act == "stream-toggle" then
		require("./lib/v_stream").toggle(ui, value)
	elseif act == "stream-pick" then
		require("./lib/v_stream").pick(ui, value)
	elseif act == "btw-dismiss" then
		-- The × on the card's side question: it stays closed.
		if type(value) == "string" and value ~= "" then
			local dismissed = ui.btw_dismissed or {}
			dismissed[value] = true
			ui.btw_dismissed = dismissed
			roster.btw = nil
		end
	elseif act == "rewind-edit" then
		-- The pen beside the open card's prompt (`rewind-edit=7:<turn start>`,
		-- lib/v_prompt.luau): the message goes to the field for an edit, and
		-- nothing reaches omp until the send (lib/resend.luau). A second tap
		-- cancels the edit. Only while the card still shows that turn, the
		-- message is whole and no send of the card's is on its way.
		local pane_text, turn_text = string.match(value or "", "^(%d+):([%d.]+)$")
		local pane = tonumber(pane_text)
		local agent = if pane ~= nil and C.open_pane(ui) == pane then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) else nil
		local detail = if agent ~= nil then build_detail(roster) else nil
		local stream = if detail ~= nil then detail.stream else nil
		local prompt = if stream ~= nil then stream.prompt else nil
		if agent ~= nil and stream ~= nil and string.format("%.3f", stream.started or 0) == turn_text
			and type(prompt) == "string" and string.find(prompt, "%S") ~= nil and not U.clipped(prompt, C.LIMIT.prompt) then
			local draft = Reply.draft(ui, agent, os.time())
			local Resend = require("./lib/resend")
			if draft.resend ~= nil then
				Resend.cancel(draft)
			elseif not (Reply.in_flight(draft) or Reply.newest_held(draft) ~= nil or draft.stopping or draft.after_turn or draft.rewinding ~= nil) then
				Resend.start(draft, prompt, turn_text)
				ui.editing = agent.pane
				queue_frame(roster, nil, card_path(roster, agent) .. ".reply.editor")
			end
		end
	elseif act == "resend-cancel" then
		-- Cancel under a resend's field, or esc in it (lib/resend.luau).
		local draft = ui.drafts[value or tostring(ui.editing or "")]
		if draft ~= nil then
			require("./lib/resend").cancel(draft)
			draft.mark_tap = tern.now()
		end
	elseif act == "rewind-undo" then
		-- Undo on the mark of a rewind made in omp's pane
		-- (`rewind-undo=7:<its Rewound.key>`): omp goes back to the session
		-- it left (lib/rewound.luau `Rewound.from`), and the message it gave
		-- back leaves the field with omp's copy. The window refuses when omp
		-- holds another rewind's message by then.
		local pane_text, key = string.match(value or "", "^(%d+):(.+)$")
		local pane = tonumber(pane_text)
		local agent = if pane ~= nil then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) else nil
		if agent ~= nil and key ~= nil then
			local draft = Reply.draft(ui, agent, os.time())
			make_action(roster, "undo-rewind", agent.pane, draft.identity, { rewound = key })
		end
	elseif act == "resend-undo" then
		-- Undo on a card resend's "edited" mark (`resend-undo=7`): omp goes
		-- back to the session the resend's rewind left (lib/rewound.luau
		-- `Rewound.resent_from`); the window refuses once omp moved on.
		local pane = tonumber(value)
		local agent = if pane ~= nil then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) else nil
		if agent ~= nil then
			local draft = Reply.draft(ui, agent, os.time())
			make_action(roster, "undo-rewind", agent.pane, draft.identity, { resend = true })
		end
	elseif act == "recall" or act == "unqueue" then
		-- A pinned queued send (`recall=7:<id>`): the newest one omp holds
		-- comes back from omp's queue (its Edit); one that did not go through
		-- comes back at once; `unqueue` drops one that did not go through.
		local pane_text, fid = string.match(value or "", "^(%d+):(.+)$")
		local pane = tonumber(pane_text)
		local draft = if pane ~= nil then ui.drafts[tostring(pane)] else nil
		if draft ~= nil and fid ~= nil then
			local held = Reply.newest_held(draft)
			if act == "unqueue" then
				-- An exited agent holds none.
				local owner = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
				if held == nil or held.id ~= fid or (owner ~= nil and owner.state == "exited") then
					Reply.drop(draft, fid)
				end
			elseif held ~= nil and held.id == fid then
				if draft.recalling ~= fid then
					-- The text omp holds: the images as mentions, each long paste put in.
					local shown = Images.expand(held.text, held.images)
					local text = Reply.move_wire(fid, require("./lib/pastes").expand(shown, held.pastes) or shown)
					local record = make_action(roster, "recall", pane, draft.identity, { draft = fid, text = text })
					if record ~= nil then
						draft.recalling, held.refusal = fid, nil
					end
				end
			else
				for _, flight in draft.flights or {} do
					if flight.id == fid and not Reply.held(flight) then
						if Reply.field_waits(draft) then
							notice(roster, "Your last reply is still on its way")
						else
							Reply.take(draft, fid)
						end
						break
					end
				end
			end
		end
	elseif act == "clear" then
		-- The × in the reply field empties it; a prediction there stays out.
		-- The guess the take button just put in sits under the × now: a
		-- second tap of a quick double tap does not take it out again. Nor
		-- does the second tap on a mark whose end brought the × back.
		local pane = tonumber(value) or ui.editing
		local draft = if pane ~= nil then ui.drafts[tostring(pane)] else nil
		if draft ~= nil and not (draft.predicted ~= nil and draft.guess_took ~= nil and tern.now() - draft.guess_took < Reply.GUESS_TAP_MS)
			and not require("./lib/composer_mark").settling(draft, tern.now()) then
			Reply.clear(draft)
			draft.mark_tap = tern.now()
			if ui.choosing == pane then
				ui.choosing = nil
			end
		end
	elseif act == "mark" then
		-- The reply field's mark or its note (lib/composer_mark.luau):
		-- `mark=<pane>:<id>`.
		local pane_text, id = string.match(value or "", "^(%d+):(.+)$")
		local pane = tonumber(pane_text)
		if pane ~= nil and id ~= nil then
			require("./lib/composer_mark").tap(ui, pane, id, tern.now())
		end
	elseif act == "guess-take" or act == "guess-next" then
		-- The empty field's guess buttons (lib/v_card.luau `reply_area`): take
		-- the guess it offers, or offer the next.
		local pane = tonumber(value) or ui.editing
		local draft = if pane ~= nil then ui.drafts[tostring(pane)] else nil
		if draft ~= nil then
			if act == "guess-next" then
				Reply.step_guess(draft, 1)
			elseif not require("./lib/composer_mark").settling(draft, tern.now()) and Reply.use_guess(draft) then
				draft.guess_took = tern.now()
			end
		end
	elseif act == "quick" then
		if value ~= nil then
			local pane_text, n_text = string.match(value, "^(%d+):(%d+):")
			if pane_text ~= nil then
				do_quick(roster, tonumber(pane_text) :: number, tonumber(n_text) :: number, value)
			end
		elseif n ~= nil then
			local pane = target_pane(roster, nil)
			if pane ~= nil then do_quick(roster, pane, n) end
		end
	elseif act == "quick-opt" then
		-- An option of the one pick a turn asks (lib/v_quick.luau,
		-- `quick-opt=<pane>:<k>:<key>`) sends its words as written, only
		-- while the card asks the pick the button was drawn for (its
		-- question and the option's words, Asks.pick_key), whatever steps
		-- stand beside it.
		local pane_text, k_text, key_text = string.match(value or "", "^(%d+):(%d+):(%x+)$")
		local pane = tonumber(pane_text or "")
		local k = tonumber(k_text or "")
		local Asks = require("./lib/asks")
		-- The option the card asks now, in `list`: the shown list for the
		-- tap, the whole one for a send a cold cache held (a focus sphere that
		-- hides the card meanwhile changes nothing it asks).
		local function option(list: any): string?
			local agent = if pane ~= nil then Route.Crew.agent(list, pane) else nil
			local it = if agent ~= nil then Asks.asks(Asks.items(agent)) else {}
			local same = k ~= nil and #it == 1 and it[1].answer == "choice" and Asks.pick_key(it[1], k) == key_text
			return if same then (it[1].options :: { string })[k :: number] else nil
		end
		local shown = Search.current(roster, os.time())
		local agent = if pane ~= nil then Route.Crew.agent(shown, pane) else nil
		local text = option(shown)
		if agent ~= nil and text ~= nil and Model.can_send(agent) and (ui.view ~= "agents" or roster.leaving_at[agent.pane] == nil) then
			do_send(roster, agent.pane, text, nil, nil, true, function(): boolean
				return option(roster.list) == text
			end, "option")
		end
	elseif act == "quick-done" then
		-- The bar's "done" for a turn whose one ask is a sign-in
		-- (lib/v_quick.luau, `quick-done=<pane>:<key>`), sent at once, only
		-- while the card asks the sign-in the button was drawn for
		-- (Asks.signin_key).
		local pane_text, key_text = string.match(value or "", "^(%d+):(%x*)$")
		local pane = tonumber(pane_text or "")
		local Asks = require("./lib/asks")
		-- Whether the card asks that sign-in now, in `list` (as `quick-opt`).
		local function asked(list: any): boolean
			local agent = if pane ~= nil then Route.Crew.agent(list, pane) else nil
			local it = if agent ~= nil then Asks.asks(Asks.items(agent)) else {}
			return agent ~= nil and #it == 1 and it[1].group == "sign_in" and Asks.signin_key(agent, it[1]) == key_text
		end
		local shown = Search.current(roster, os.time())
		local agent = if pane ~= nil then Route.Crew.agent(shown, pane) else nil
		if agent ~= nil and asked(shown) and Model.can_send(agent) and (ui.view ~= "agents" or roster.leaving_at[agent.pane] == nil) then
			do_send(roster, agent.pane, Asks.SIGNED_IN, nil, nil, true, function(): boolean
				return asked(roster.list)
			end, "option")
		end
	elseif act == "answer" or act == "answer-check" then
		-- An option of a dialog: `answer=7:2` (a tap), or ⌃n on the card in focus.
		answer_option(roster, value, n)
	elseif act == "answer-go" then
		answer_go(roster, value)
	elseif act == "console-show" then
		-- Show on a minimized omp console (`console-show=<pane>:<job>`): only
		-- while the card still shows that console, and the window checks it
		-- again (lib/actions.luau `act_console`). No answer is marked on its
		-- way: the console showing in the pane is all it does.
		local job = string.match(value or "", "^%d+:(.+)$")
		local agent, dialog, live = dialog_target(roster, value)
		if agent ~= nil and dialog ~= nil and live ~= nil and live.step == "console" and job ~= nil and live.job == job then
			make_action(roster, "answer", agent.pane, Route.identity(agent), { question = dialog.question, step = live.step, show = true, job = job })
		end
	elseif act == "deck" then
		-- ← ↑ → ⌫ ⇧⌫ on an open card's swipe deck: omp's drawer act for its
		-- card on top (lib/drawer.luau), as a button or a swipe sends it.
		local pane = target_pane(roster, nil)
		if pane ~= nil and (value == "yes" or value == "no" or value == "skip" or value == "undo" or value == "restart") then
			require("./lib/drawer").act(roster, "drawer-" .. value, tostring(pane))
		end
	elseif act == "answer-other" then
		answer_other(roster, value)
	elseif act == "answer-prev" then
		-- The card's back button (`answer-prev=<pane>`): the previous question.
		local pane = tonumber(value) or target_pane(roster, nil)
		if pane ~= nil then
			tab_step(roster, pane, -1)
		end
	elseif act == "answer-back" then
		answer_back(roster, value)
	elseif act == "answer-note" then
		answer_note(roster, value)
	elseif act == "answer-field" then
		answer_form_option(roster, value)
	elseif act == "dialog-focus" then
		ask_focus(roster)
	elseif act == "dialog-leave" then
		roster.ui.ask_keys = nil
	elseif act == "dialog-move" then
		local agent, dialog, live = ask_stop(roster)
		if agent ~= nil and dialog ~= nil and live ~= nil then
			AskKeys.move(roster.ui, agent, dialog, live, n or 1)
		end
	elseif act == "dialog-pick" then
		ask_pick(roster)
	elseif act == "dialog-send" then
		ask_send(roster)
	elseif act == "dialog-tab" then
		ask_tab(roster, n or 1)
	elseif act == "dialog-note" then
		-- n: the note on the option under the cursor, as omp's own `n`.
		local agent, _, live, stop = ask_stop(roster)
		if agent ~= nil and live ~= nil and live.step == "question" and stop ~= nil and stop.kind == "option" then
			answer_note(roster, if live.form then string.format("%d:%d:%d", agent.pane, stop.fi :: number, stop.n :: number) else string.format("%d:%d", agent.pane, stop.n :: number))
		end
	end
	-- A deliberate switch of cards keeps the old card's answer even after
	-- a tap away from the editor. Esc and Back discard it in `answer_back`.
	if previous ~= nil and ui.answer_input ~= nil and ui.answer_input.pane == previous then
		local opened = C.open_pane(ui)
		if opened ~= nil and opened ~= previous then
			require("./lib/drawer").commit_open(roster, previous)
		end
	end
	ensure_full(roster)
end

-- A click on an editor arrives as a focus event: the editor is now active.
local function on_focus(roster: Roster, id: string)
	local ui = roster.ui
	local cold_pane = tonumber(string.match(id, "%.a(%d+)%.reply%."))
	if cold_pane ~= nil then require("./lib/v_cold").cancel(roster, Route.Crew.of_card(ui, Search.current(roster, os.time()), cold_pane), "you went to the draft") end
	-- A tap in a reply field closes the choice after a send (lib/v_card.luau
	-- `mode_row`); the field keeps the text and the arrow comes back.
	if ui.choosing ~= nil and string.find(id, "%.reply%.editor$") ~= nil then
		ui.choosing = nil
	end
	if ui.sheet ~= nil and ui.sheet.kind == "settings" and Sheets.page(ui.sheet) == Sheets.PROJECTS then
		-- A spheres field of Settings › Projects takes the typing (lib/spheres_editor.luau).
		local SpheresEditor = require("./lib/spheres_editor")
		SpheresEditor.bind(roster)
		local path = SpheresEditor.focus(ctx_of(roster), id)
		if path ~= nil then
			queue_frame(roster, nil, path)
			return
		end
	end
	local keep = string.match(id, "%.keep%-([^%.]+)%.editor$")
	if keep ~= nil then
		keep = string.gsub(keep, "%%(%x%x)", function(byte) return string.char(tonumber(byte, 16) :: number) end)
		local typing = tonumber(string.match(keep, "^drawer%-other=(%d+)") or string.match(keep, "^drawer%-note=(%d+)"))
		if typing ~= nil and ui.search_open then
			-- A stale field must not close find.
			if not require("./lib/drawer").current_field(roster, typing, string.match(keep, "(%-q%x+%-%x+)$"), true) then return end
			close_search(roster, false)
		end
		local searching = ui.search_open == true and (keep == "stay" or keep == "row-clear" or string.match(keep, "^view%-") ~= nil
			or string.match(keep, "^lane=") ~= nil or string.match(keep, "^layer=") ~= nil
			or string.match(keep, "^fold=") ~= nil or string.match(keep, "^stream%-") ~= nil
			or string.match(keep, "^focus%-") ~= nil or string.match(keep, "^fc%-") ~= nil or string.match(keep, "^info=") ~= nil
			or keep == "closed-toggle")
		if keep ~= "stay" then
			local act, value = string.match(keep, "^([^=]+)=(.*)$")
			if act == "new-here" and not Projects.has_plus(ctx_of(roster), value) then return end
			perform(roster, act or keep, value, nil, nil)
			if typing ~= nil and ui.editing == nil then require("./lib/drawer").missed(roster, typing) end
		end
		-- `fc-ffo`, find's eye with find closed, opened find (lib/focus_controls.luau).
		if (searching or ((keep == "fc-open" or keep == "fc-ffo") and ui.search_open)) and ui.sheet == nil then
			focus_search(roster)
		elseif ui.sheet ~= nil then
			local path = Sheets.field_path(ui.sheet)
			if path ~= nil then queue_frame(roster, nil, path) end
		elseif ui.editing ~= nil then
			local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, ui.editing)
			if agent ~= nil then queue_frame(roster, nil, (require("./lib/v_drawer").field_base(ui, agent) or (card_path(roster, agent) .. Model.editor_suffix(ui, agent))) .. ".editor") end
		else
			-- A `keep-stay` field with nothing to type into asks for no focus, as
			-- a tap on the card's text does (lib/text_leave.luau): its focus
			-- event must not replace that op if it comes after the click.
			queue_frame(roster, nil, if keep == "stay" then require("./lib/text_leave").NO_FOCUS else "main.app")
		end
		return
	end
	-- Check a form's group before closing find or moving the keys. A drawer
	-- path may already have fallen out of the last render's focus map.
	local card = string.match(id, "%.a(%d+)%.scroll[%w%-]*%.inner%.ask[%-%d]*%.")
	if card ~= nil then
		local pane = tonumber(string.match(id, "%.ask%-(%d+)%.") or card) :: number
		local drawer = string.find(id, "%.ask[%-%d]*%.drawer%.") ~= nil
		local stamp = string.match(id, "%.g%d+(%-q%x+%-%x+)%.")
		local Drawer = require("./lib/drawer")
		if (stamp ~= nil and not Drawer.current_field(roster, pane, stamp, drawer))
			or (stamp == nil and string.find(id, "%.g[1-9]%d*%.") ~= nil)
			or (drawer and (not C.card_on_screen(ui, pane) or require("./lib/v_drawer").focus_target(ui, id) == nil)) then
			Drawer.missed(roster, pane)
			return
		end
		if drawer then
			if ui.search_open then close_search(roster, false) end
			Drawer.focus(roster, id)
			if ui.editing == nil then Drawer.missed(roster, pane) end
			return
		end
	end
	if id == Search.ROW then
		-- A tap in find closes the eye's menu (find hides it); ⇥'s own stays.
		if ui.focus_panel ~= true then require("./lib/view_menu").close(ui) end
		if ui.sheet == nil then focus_search(roster) end
		return
	elseif ui.search_open then
		close_search(roster, false)
		-- The close frees search's focus; the field the finger just touched
		-- must then retain the caret, even when its handler needs no focus op.
		queue_frame(roster, nil, id)
	end
	if id == New.ROW and ui.sheet == nil then
		-- ＋'s field (lib/v_row.luau): the tap raised the keyboard, and the
		-- form opens with its search in the row.
		open_sheet(roster, "new", nil)
		return
	end
	local Page = require("./lib/v_page")
	if ui.sheet == nil and ui.page ~= nil and (id == Page.TITLE or id == Page.PATH) then
		local title = id == Page.TITLE
		if ui.page.edit == nil or ui.page.edit.field ~= (if title then "title" else "path") then
			perform(roster, if title then "page-title" else "page-logo", nil, nil, nil)
		end
		return
	end
	local sheet = ui.sheet
	if sheet ~= nil then
		local field, n, part = Sheets.parse_focus(id)
		local extra = Route.extra(sheet)
		if sheet.kind == "new" then
			if extra.step == 1 and id == Sheets.field_path(sheet) then
				-- The tap raised the keyboard into the search (or the name).
				extra.searching = true
			elseif extra.step == 1 and string.match(id, "%.also%.mk%.tap%.editor$") ~= nil then
				perform(roster, "new-project", nil, nil, nil)
			elseif extra.step == 1 and string.match(id, "%.also%.tmp%.tap%.editor$") ~= nil then
				perform(roster, "new-temp", nil, nil, nil)
			elseif extra.step == 1 and string.match(id, "%.prompt%.next%.tap%.editor$") ~= nil then
				perform(roster, "new-next", nil, nil, nil)
			elseif extra.step == 2 then
				-- The field behind the details, or a line's field on the start
				-- page: the typing goes back to the message. A line's click
				-- does its job (`new-open`, `new-resume`, `new-line`), as the
				-- phone sends no click for a touch and hold or a drag that
				-- scrolls nothing, where it does send this focus. A drag that
				-- scrolls the details sends no focus, so the keyboard stays up.
				if string.match(id, "%.context%.inner%.tap%.editor$") ~= nil
					or string.match(id, "%.lines%.%w+%.tap%.editor$") ~= nil
					or string.match(id, "%.head%.older%.tap%.editor$") ~= nil then
					focus_field(roster, sheet, "prompt")
					return
				end
				-- The composer's own bar (lib/v_new.luau `options`).
				local option = string.match(id, "%.prompt%.bar%.opts%.(%w+)%.tap%.editor$")
				-- The model chip's chevron opens the model picker (lib/new_model_pick.luau).
				if option == "pick" then
					require("./lib/new_model_pick").open(roster, (roster :: any).mp_api, function(p: string) queue_frame(roster, nil, p) end)
				elseif option ~= nil then
					if option ~= "worktree" or not require("./lib/new_worktree").tap(roster) then New.option(sheet, option) end
					focus_field(roster, sheet, "prompt")
				end
			end
			return
		end
		if field == "quick" and sheet.kind == "settings" and n ~= nil then
			if extra.field ~= "quick" or sheet.sel ~= #Sheets.SETTINGS + n then
				begin_quick(roster, n, part)
			elseif part ~= nil then
				-- A tap on the quick reply's other field moves the typing there.
				extra.part = part
			end
		end
		return
	end
	local list = Search.current(roster, os.time())
	-- A dialog's field sits in its card's scroller (v_card.luau, `scroll` >
	-- `ask`, a form's under its field's group; Model.editor_suffix).
	local dialog_pane, field_key = string.match(id, "%.a(%d+)%.scroll[%w%-]*%.inner%.ask[%-%d]*%.(%w+)%.editor$")
	if dialog_pane == nil then
		dialog_pane, field_key = string.match(id, "%.a(%d+)%.scroll[%w%-]*%.inner%.ask[%-%d]*%.(note%d+)%.target%.editor$")
	end
	if dialog_pane == nil then
		dialog_pane, field_key = string.match(id, "%.a(%d+)%.scroll[%w%-]*%.inner%.ask[%-%d]*%.g%d+%-q%x+%-%x+%.(f%d+)%.editor$")
	end
	-- A form option's pencil, under its field's group g<n>: that field's note.
	local note_group: string? = nil
	if dialog_pane == nil then
		dialog_pane, note_group, field_key = string.match(id, "%.a(%d+)%.scroll[%w%-]*%.inner%.ask[%-%d]*%.g(%d+)%-q%x+%-%x+%.(note%d+)%.target%.editor$")
	end
	if dialog_pane ~= nil then
		-- A crew worker's question names the worker (C.ask_key).
		local pane = tonumber(string.match(id, "%.ask%-(%d+)%.")) or tonumber(dialog_pane) :: number
		dialog_pane = tostring(pane)
		local agent = Model.by_pane(if list ~= nil then list.agents else nil, pane)
		local form_field = tonumber(string.match(field_key, "^f(%d+)$"))
		if agent == nil then
			require("./lib/drawer").missed(roster, pane)
			return
		end
		if form_field ~= nil then
			-- A form's field: the card's own field opens there.
			if ui.editing == pane and Model.answer_input_key(ui, agent) == field_key then
				return
			end
			answer_form_field(roster, agent, form_field)
		elseif note_group ~= nil then
			-- A form option's note: the card's own field opens there.
			if ui.editing == pane and Model.answer_input_key(ui, agent) == field_key and Model.answer_input_group(ui, agent) == tonumber(note_group) then
				return
			end
			answer_note(roster, dialog_pane .. ":" .. note_group .. ":" .. (string.match(field_key, "^note(%d+)$") or ""))
		elseif ui.editing == pane then
			return
		elseif Model.answer_field(ui, agent) then
			open_field(roster, agent)
		elseif field_key == "other" then
			answer_other(roster, dialog_pane)
		else
			local note = string.match(field_key, "^note(%d+)$")
			if note ~= nil then
				answer_note(roster, dialog_pane .. ":" .. note)
			end
		end
		if ui.editing == nil then
			require("./lib/drawer").missed(roster, pane)
			queue_frame(roster, nil, "main.app")
		end
		return
	end
	-- The overlays of the field's buttons (×, the guess's take and next) keep
	-- the keyboard up: the field opens for typing if it was not open (user,
	-- 2026-12-14: "the cursor still doesnt land in the composer if i use x to
	-- enter the field"), and the caller's `Native.path` gives the focus to its
	-- editor. Only the button's click acts.
	local cleared = tonumber(string.match(id, "%.a(%d+)%.reply%.clear%.tap%.editor$")
		or string.match(id, "%.a(%d+)%.reply%.take%.tap%.editor$")
		or string.match(id, "%.a(%d+)%.reply%.next%.tap%.editor$"))
	-- The overlays of the mark, Undo and the note lie there only while the
	-- field is in use: they never open it.
	local noted = tonumber(string.match(id, "%.a(%d+)%.reply%.mark%.tap%.editor$")
		or string.match(id, "%.a(%d+)%.reply%.undo%.tap%.editor$")
		or string.match(id, "%.a(%d+)%.note%.b%.tap%.editor$")
		or string.match(id, "%.a(%d+)%.note%.b%.drop%.tap%.editor$"))
	local pane = cleared or noted or tonumber(string.match(id, "%.a(%d+)%.reply%.editor$"))
	if pane ~= nil then pane = Route.Crew.of_card(ui, list, pane) end
	if pane == nil then
		return -- not an editor of ours
	end
	local agent = Model.by_pane(if list ~= nil then list.agents else nil, pane)
	if ui.editing == pane then
		return -- Tern echoing the focus we sent, or an overlay of the open field
	end
	if noted ~= nil then
		return
	end
	if cleared ~= nil and require("./lib/composer_mark").settling(ui.drafts[tostring(pane)], tern.now()) then
		-- The second tap on a mark in a field not in use: no keyboard.
		queue_frame(roster, nil, "main.app")
		return
	end
	if agent == nil or not Model.takes_text(ui, agent) then
		if cleared ~= nil then
			queue_frame(roster, nil, "main.app")
		end
		return
	end
	if ui.answer_input ~= nil and ui.answer_input.pane ~= pane then
		require("./lib/drawer").commit_open(roster, ui.answer_input.pane)
	end
	if ui.view == "projects" then
		ui.cursor.projects, roster.line_chosen = pane, pane
	elseif agent.crew ~= nil then
		Route.Crew.choose(ui, list, agent.crew, pane)
	else
		ui.lane = agent.lane
		ui.cursor[agent.lane] = pane
		ui.open, ui.open_in_projects = pane, nil
	end
	-- The card's top, then the field: a card taller than its lane would keep
	-- its top in view and push the field out, so the field's reveal comes
	-- last (the phone's keyboard makes the lane short; the `resize` hook
	-- keeps the field in view as it opens).
	reveal_reply(roster, agent, true)
	Route.Field.of(ui, agent, os.time())
	ui.editing = pane
end

-- The block ---------------------------------------------------------------------------------------------------

local function dump(roster: Roster): any
	local ui = roster.ui
	-- The app can put back an older outbox before Kv.check repairs it,
	-- or the write can fail. Keep the handoff ids with the form too, even
	-- when clearing and closing it leaves no draft to carry its `late` id.
	local returned: { [string]: boolean }? = nil
	for _, record: any in roster.outbox do
		if record.act == "resume" and record.returned == true then
			returned = returned or {}
			returned[record.id] = true
		end
	end
	local drafts = tern.json.array()
	for _, draft in ui.drafts do
		if draft.buf.text ~= "" or draft.guess_turn ~= nil or draft.state == "sending" or draft.state == "queued" or draft.state == "confirming" or draft.flights ~= nil or draft.rewound_off ~= nil or Reply.put_above(draft) ~= nil then
			table.insert(drafts, Reply.dump(draft, require("./lib/v_cold").own(roster.ui, draft.pane)))
		end
	end
	-- The folded project cards, by name (at most LIMIT.folded, in name order).
	local names: { string } = {}
	for name in ui.folded or {} do
		table.insert(names, name)
	end
	table.sort(names)
	local folded = tern.json.array()
	for i = 1, math.min(#names, C.LIMIT.folded) do
		table.insert(folded, names[i])
	end
	-- Keep the same saved list, including enabled providers that may return.
	local layers = tern.json.array()
	for name, v in ui.layers or {} do
		if v and Layers.is_name(name) then
			table.insert(layers, name)
		end
	end
	table.sort(layers)
	-- Agents, while its chip has turned it off.
	local layers_off = tern.json.array()
	for name in ui.layers_off or {} do
		table.insert(layers_off, name)
	end
	-- The side questions closed on the card (at most 40).
	local dismissed = tern.json.array()
	for id in ui.btw_dismissed or {} do
		if #dismissed < 40 then
			table.insert(dismissed, id)
		end
	end
	return {
		view = ui.view,
		lane = ui.lane,
		cursor = table.clone(ui.cursor),
		counter = ui.counter,
		desk = C.save_desk(ui),
		drafts = drafts,
		receipt_windows = roster.receipt_windows,
		returned_resumes = returned,
		fields = tern.json.array(Route.Field.dump(ui)),
		forms = tern.json.array(require("./lib/form_answers").dump(roster.forms, roster.forms_saved, roster.list, find_agent, ui.answers, roster.outbox, (roster :: any).forms_out)),
		-- The verdicts on omp's recorded decks, which no pane holds.
		questions = require("./lib/questions").shared():dump(),
		folded = folded,
		layers = layers,
		layers_off = layers_off,
		layer_views = ui.layer_views,
		layer_order = if ui.layer_order ~= nil then tern.json.array(table.clone(ui.layer_order)) else nil,
		sort = require("./lib/project_sort").dump(ui),
		line_orders = require("./lib/line_order").dump(ui),
		layer_schema = require("./lib/layer_views").SCHEMA,
		btw_dismissed = dismissed,
		focus = Search.Focus.dump(roster, tern.json.array),
		-- The open session explorer's selection saves as its session's file
		-- (lib/v_sessions.luau `sel_file`, on the sheet), not by index.
		view_state = ViewState.dump(ui, Past.all(), roster.view_state, Sheets.layout(), if roster.list ~= nil then roster.list.agents else nil),
		kit_view = require("./lib/kit_arena").save(ui) or (roster :: any).restored_kit_view,
	}
end

-- Adopts the outbox a previous generation of this block left: only the
-- records whose sends are still in flight stay (their acks are still coming),
-- a start's, and a resume's with a message, which the restored new-agent form
-- waits on again, or which give their message back if they fail; the new generation's records are never
-- handled by older ones.
local function adopt_outbox(roster: Roster)
	local ok, raw = pcall(tern.kv.get, C.out_key(roster.pane))
	if ok and type(raw) == "table" and raw.schema == C.SCHEMA and type(raw.records) == "table" then
		for _, record in raw.records do
			if type(record) == "table" and type(record.id) == "string" and type(record.gen) == "string" and type(record.act) == "string" and type(record.at) == "number" then
				-- A close that waits for its process ends after the reload: its
				-- answer still takes the draft, or says why it stays.
				if record.act == "close" and type(record.pane) == "number" then
					roster.closing[record.id] = { pane = record.pane, asked = false, at = tern.now() :: number }
				end
				local keep = record.act == "start" or record.act == "close"
					or (record.act == "resume" and type(record.payload) == "table" and (record.payload.text ~= nil or record.payload.spill ~= nil))
				for _, draft in Route.Field.all(roster.ui) do
					-- A take-back names the queued send it is for.
					local recalls = if record.act == "recall" and record.pane == draft.pane and type(record.payload) == "table"
						then record.payload.draft else nil
					if type(recalls) == "string" and Reply.owns(draft, recalls) and #roster.outbox < C.LIMIT.out_records then
						draft.recalling = recalls
						keep = true
					end
					-- A queued send's own record (`flights`) too: its ack is still
					-- coming, under another window's key when the agent is that
					-- window's, which only the record makes sync_acks read.
					keep = keep or Reply.owns(draft, record.id)
				end
				if keep and #roster.outbox < C.LIMIT.out_records then
					if record.act == "resume" and roster.saved_returns ~= nil and roster.saved_returns[record.id] == true then
						record.returned = true
					end
					table.insert(roster.outbox, record :: C.Action)
				end
			end
		end
	end
	roster.saved_returns = nil
	-- The window can drop receipts as soon as this generation publishes
	-- its outbox. Read them first, including those for settings we discard.
	local ack_ok, acks = pcall(tern.kv.get, C.ack_key(roster.pane))
	local map: any = if ack_ok and type(acks) == "table" and type(acks.acks) == "table" then acks.acks else {}
	-- Never replay a Cancel. Discard only its own edits, and save that
	-- decision before the window can forget the receipt.
	local discarded = false
	for i = #roster.forms_saved, 1, -1 do
		local item = roster.forms_saved[i]
		if type(item.cancel_id) ~= "string" then continue end
		-- The roster may have moved into the agent's window before Cancel ran.
		local ack = map[item.cancel_id]
		local done = type(ack) == "table" and ack.status == "done"
		if not done and type(item.cancel_window) == "string" then
			local read, remote = pcall(tern.kv.get, C.window_ack_key(roster.pane, item.cancel_window))
			if read and type(remote) == "table" and type(remote.acks) == "table" then
				ack = remote.acks[item.cancel_id]
				done = type(ack) == "table" and ack.status == "done"
			end
		end
		if done then
			table.remove(roster.forms_saved, i)
			discarded = true
		else
			item.cancel_id, item.cancel_window = nil, nil
		end
	end
	if discarded then save_now(roster) end
	flush_outbox(roster)
	-- A new-agent form saved while its start waited (lib/view_state.luau).
	local form: any = roster.ui.sheet
	if form ~= nil and form.kind == "new" and form.reloaded ~= nil then
		local waiting = record_of(roster, form.reloaded)
		if waiting ~= nil then
			form.pending, form.error = form.reloaded, nil
			local payload = if waiting.act == "resume" then waiting.payload else nil
			local file = if payload ~= nil then payload.file else nil
			local cwd = if payload ~= nil then payload.cwd else nil
			if type(file) == "string" and type(cwd) == "string" then
				-- Its wait still ends, counted from the send (`advance_resumes`).
				local session = past_session(file)
				local resumes = roster.ui.resumes or {}
				roster.ui.resumes = resumes
				resumes[file] = { file = file, cwd = cwd, title = if session ~= nil then session.title else "Past session",
					id = waiting.id, pane = nil, at = waiting.at }
				Past.claim(file, waiting.at + C.TIME.past_claim_s)
			end
		end
		form.reloaded = nil
	end
	-- Settings records never cross generations. Recover only the editor and
	-- the Undo choice, never the old write.
	local recovered = require("./lib/form_drafts").reload(roster.ui, roster.settings.actions, map)
	local why = ViewState.quick(roster.ui, roster.settings.actions, #Sheets.SETTINGS)
	if why then
		notice(roster, why)
	elseif recovered then
		notice(roster, "Quick action save unconfirmed. Check your draft in Replies")
	end
	-- A restored send with neither a record nor an ack never ran: the draft
	-- comes back with its text and says so (a send whose ack shows `sent` is
	-- cleared by the first look, with `last_sent`).
	for _, draft in Route.Field.all(roster.ui) do
		if ack_ok and draft.id ~= nil and Route.lost(draft.state, record_of(roster, draft.id) ~= nil, map[draft.id] ~= nil) then
			Reply.move_ack(draft.id, "not_sent")
			require("./lib/v_history").acked(roster.ui, draft.id, "not_sent")
			local ack: C.Ack = { status = "failed", gen = roster.ui.gen, at = os.time(), detail = "not sent: Simul reloaded" }
			Reply.on_ack(draft, ack)
		end
		-- A queued send whose record and ack are both gone: its receipt is
		-- lost, so it may or may not have arrived.
		for _, flight in table.clone(draft.flights or {}) do
			if ack_ok and Route.lost(flight.state, record_of(roster, flight.id) ~= nil, map[flight.id] ~= nil) then
				Reply.on_ack(draft, { status = "unconfirmed", gen = roster.ui.gen, at = os.time(), dispatch = { draft = flight.id } :: any })
			end
		end
	end
end

local function new_roster(cx: BlockCx, saved: any): Roster
	next_seq += 1
	local ui: C.Ui = {
		view = "agents",
		return_touch = require("./lib/return_key").touch(cx.cols, cx.rows),
		settings_cols = cx.cols,
		settings_rows = cx.rows,
		lane = "needs",
		cursor = {},
		open = nil,
		editing = nil,
		drafts = {},
		fields = {},
		sheet = nil,
		full = nil,
		folded = {},
		layers = {},
		resumes = {},
		notice = nil,
		gen = new_gen(),
		counter = 1,
	}
	-- A pane with no state of its own starts with the shared layer choices.
	restore(if saved ~= nil then saved else require("./lib/layer_choices").last(tern), ui)
	local view_state = ViewState.restore(if type(saved) == "table" then saved.view_state else nil, ui, Sheets.layout())
	-- A new-agent form saved open puts its search in the row on a narrow pane.
	if ui.sheet ~= nil and ui.sheet.kind == "new" then
		Route.extra(ui.sheet).row = C.narrow(cx.cols, cx.rows)
	end
	-- The shared settings now, not the defaults: the first list resolves the
	-- Focus view, and a kept Choose needs the real follow_focus (FocusView.load).
	local ok_settings, raw_settings = pcall(tern.kv.get, SETTINGS_KEY)
	local settings = read_settings(if ok_settings then raw_settings else nil)
	if type(saved) == "table" then require("./lib/questions").shared():restore(saved.questions) end
	return {
		cx = cx,
		pane = cx.pane,
		seq = next_seq,
		excess = false,
		opened_at = os.time(),
		ui = ui,
		list = nil,
		list_key = nil,
		started = false,
		order = lane_orders(nil),
		settings = settings,
		settings_sig = settings_sig(settings),
		settings_source = if ok_settings then raw_settings else nil,
		focus_restored = Search.Focus.load(saved),
		pending = {},
		pending_appearance = {},
		stamps = {},
		receipt_windows = if type(saved) == "table" and type(saved.receipt_windows) == "table" then saved.receipt_windows else nil,
		saved_returns = if type(saved) == "table" and type(saved.returned_resumes) == "table" then saved.returned_resumes else nil,
		outbox = {},
		out_dirty = false,
		closing = {},
		sent_out = {},
		folds = {},
		dismissing = {},
		picks = 0,
		input_rev = 0,
		minute = os.time() // 60,
		frame = { reveals = {}, focus = nil },
		frame_timer = nil,
		tap = nil,
		failed_full = nil,
		full_local = nil,
		logo_blobs = {},
		focus_symbol_blobs = {},
		image_blobs = {},
		arrived_at = {},
		stop_sent = {},
		arrival = require("./lib/arrival").new(),
		read = require("./lib/read").new(),
		bumped_at = {},
		rc_landing = {},
		leaving_at = {},
		leaving_from = {},
		acted_at = {},
		attached_at = {},
		inbox_from = {},
		copied_at = {},
		started_at = {},
		starting = {},
		carousel = Carousel.new(),
		pastes = 0,
		pasting = {},
		lost_seen = nil,
		scroll_box = nil,
		scroll_flash = nil,
		past_rev = -1,
		layers_rev = -1,
		view_state = view_state,
		forms = {},
		absent = {},
		rows_seen = {},
		lost_said = {},
		forms_saved = require("./lib/form_answers").saved(if type(saved) == "table" then saved.forms else nil),
	}
end

local function render_main(roster: Roster, ctx: C.ViewCtx): any
	local ui = roster.ui
	local spheres = SphereView.mode.get(ui)
	if spheres then
		SphereView.mode.sync(spheres, ctx)
		local board = Projects.render(ctx)
		local app = U.div("ar-app sph-app sph-view" .. (if ctx.settings.bar_hide then " is-barless" else "")
			.. C.pane_class((C.desk(ui))),
			{ U.div("ar-body", { board }, "body"), SphereView.bar(spheres) }, "app")
		if ui.vm_sort_open then app.p.actions = { click = "pop-close" } end
		local reveal = SphereView.tour(spheres, app)
		if reveal then queue_frame(roster, { reveal }, nil, "start") end
		return U.node("col", nil, { app })
	end
	-- The page or layer a closed new-agent form opened from (`leave_new`),
	-- unless another sheet opened since. A page comes back only while its
	-- project is in the list (a Focus change or its last session's close
	-- can take it out).
	local back_to = (ui :: any).back_to
	if back_to ~= nil then
		(ui :: any).back_to = nil
		local Page = require("./lib/v_page")
		local reveal = if ui.sheet ~= nil then nil else New.restore(ui, back_to, function(name: string, cwd: string?): boolean
			local project = Page.project(ctx, name)
			return project ~= nil and (cwd == nil or project.cwd == cwd)
		end)
		if reveal ~= nil then queue_frame(roster, { reveal }, nil, "start") end
	end
	Lanes.prepare(ctx)
	-- The ask's form may come from the transcript after the list that showed
	-- its card, so each render settles omp 19's folded choices' kinds.
	if roster.list ~= nil then
		require("./lib/form_answers").kinds(roster.list, roster.forms)
	end
	-- The spheres over find: shown or folded (lib/find_spheres.luau). When they
	-- begin to fold, one more render after the fold drops them.
	if require("./lib/find_spheres").sync(ui, ui.search_open == true, Search.buffer(ui).text, tern.now()) then
		require("./lib/fx").render_later(roster, require("./lib/find_spheres").FOLD_MS + 20)
	end
	-- The one row is the foot row at every size (lib/v_row.luau; 0.197.0,
	-- the header on a wide window from 0.93.0).
	local children: { any } = {}
	local note = Top.note(ctx)
	if note ~= nil then
		table.insert(children, note)
	end
	-- An open project page takes the body's place (lib/v_page.luau).
	-- The rewind page takes it before a project page (lib/rewind_page.luau);
	-- a page that went some other way than its own acts closes omp's page.
	require("./lib/rewind_page").sync(ui, (roster :: any).rewind_hooks)
	local rewinding = require("./lib/rewind_page").takeover(ctx)
	local page = rewinding or require("./lib/v_page").render(ctx)
	local kit = page == nil and ui.view == "projects" and (ui :: any).arena_kit == true
	-- A pivot tap's own render keeps the cards it last drew (the `pivot` act).
	local hold = roster.pivot_hold
	if hold ~= nil and (page ~= nil or ui.view ~= "projects") then
		roster.pivot_hold, hold = nil, nil
	end
	if page ~= nil or ui.view ~= "projects" then Projects.hide_layer(ui) end
	-- While the new-agent form holds the screen, the roster under it is hidden
	-- (new-agent.css), so it keeps the body it last drew (`covered`, set by
	-- the view hook): every key typed in the form renders again, and drawing
	-- the hidden roster afresh cost more than the form itself. The render
	-- after the form leaves draws it anew.
	local new_form = NewView.has_form(ui)
	local covered = if page == nil and hold == nil and (ctx :: any).covered == true then roster.body else nil
	local body = page or (if kit then require("./lib/kit_arena").body(ui, roster.cx) else nil) or covered
		or (if hold ~= nil then hold.body elseif ui.view == "projects" then Projects.render(ctx) else Lanes.render(ctx))
	require("./lib/slow_render").mark((if kit then "kit" elseif page ~= nil then "page" elseif covered ~= nil then "kept" else ui.view) .. " body")
	if not kit then roster.body = body end
	(roster :: any).on_screen = body
	-- What the body drew from: a new list or new layer facts draw it again
	-- even under the form, so a card that left its lane and came back while
	-- the form was open gets new nodes (a fresh scroller), as with no form.
	if covered == nil then
		(roster :: any).body_list, (roster :: any).body_layers = roster.list, Layers.rev()
	end
	local bodies = { body }
	if kit and roster.body ~= nil and roster.body.p and roster.body.p.key == "main" then
		local parked = table.clone(roster.body)
		parked.p = table.clone(parked.p)
		parked.p.hidden = true
		table.insert(bodies, parked)
	end
	table.insert(children, U.div("ar-body", bodies, "body"))
	if page == nil then
		table.insert(children, NewView.form(ctx))
		require("./lib/slow_render").mark("form")
	end
	if kit and not new_form then
		for _, node in require("./lib/kit_view").footer(require("./lib/kit_state").get(ui)) do table.insert(children, node) end
	end
	local Row = require("./lib/v_row")
	ui.recent = Row.note_open(ui.recent, ui.open)
	table.insert(children, Row.render(ctx))
	if kit and not new_form then
		local display = require("./lib/kit_view").floating(require("./lib/kit_state").get(ui))
		if display then table.insert(children, display) end
	end
	-- A phone's view menu, or a layer's sheet in its place (lib/view_menu.luau).
	for _, node in require("./lib/v_layer_sheet").floating(ctx) do
		table.insert(children, node)
	end
	-- The region is the path's first segment ("main.app…"), as in the Desk
	-- prototype: the wrapping col carries no key of its own.
	-- `bar_hide` hides Tern's phone top bar (base.css).
	local class = C.root_class(ui, ctx.list) .. (if new_form then " has-new-form" else "") .. (if page ~= nil then " has-page" else "") .. (if rewinding ~= nil then " has-rewind" else "") .. NewView.app_class(ctx) .. (if ctx.settings.bar_hide == true then " is-barless" else "") .. require("./lib/arrival").root_class(ctx) .. C.pane_class((C.desk(ui)))
	if kit then class ..= " is-kit" end
	if page == nil and not kit and not new_form then class ..= require("./lib/text_leave").root_class(ui, ctx.list) end
	-- The phone's keyboard goes down after the field let go (lib/text_leave.luau).
	local closing, began = require("./lib/text_leave").closing_class(roster, page == nil and not kit and not new_form, tern.now())
	class ..= closing
	if began then
		tern.timer(require("./lib/text_leave").CLOSE_MS + 10, function() roster.cx:render() end)
	end
	-- The open card whose omp swipe deck you entered takes its lane on a
	-- phone; once its deck ended, it goes back to its place (lib/deck_fill.luau).
	class ..= require("./lib/deck_fill").root_class(roster, ui, ctx.list)
	if require("./lib/deck_fill").ended(roster) then place_open(roster) end
	class = Lanes.root_class(ctx, class)
	-- A layer whose sheet opened or changed: its card scrolls into view in
	-- cards by layer, once this render has given it its place.
	local reveal = roster.layer_reveal
	roster.layer_reveal = nil
	local path = if reveal ~= nil and page == nil and ui.view == "projects" and ui.pivot == "layer"
		then require("./lib/v_layer_cards").card_path(ui, reveal) else nil
	if path ~= nil then
		queue_frame(roster, { path }, nil, "start")
	end
	ask_reveal(roster)
	local app = U.div(class, children, "app")
	-- With no scrim, a tap on the content's empty room closes the open
	-- popover (lib/pop.luau); drags and wheels still scroll the content.
	require("./lib/pop").prune_huds(ui)
	if require("./lib/pop").open_kind(ui) then app.p.actions = { click = "pop-close" } end
	-- The first-run tour's scrim, ring and card (lib/tour.luau).
	if not (ctx :: any).move_open then require("./lib/tour").decorate(app, ui, ctx.settings.key_hints) end
	return U.node("col", nil, { app })
end

-- The whole form of a pane's open ask, which the cards' own answers to it
-- start from (lib/form_answers.luau): omp's record, else the transcript's ask
-- call, or the fixture's.
require("./lib/form_answers").source = function(pane: number, ask: string?): any
	if fixture.enabled then
		return fixture.ask_form(pane)
	end
	return require("./lib/questions").shared():source(pane, ask) or Transcript.ask_form(pane, ask)
end

-- The agent's last turn's calls, for the cold choices' cost and room
-- recommendation (lib/v_cold.luau `calls`, Cold.decide_warm).
require("./lib/v_cold").calls = function(pane: number): number?
	local work = if fixture.enabled then fixture.work(pane) else Transcript.work(pane)
	return if work ~= nil then work.calls else nil
end

-- How a card that folded at a send that failed opens again.
require("./lib/send_fold").select = select_pane

-- What the open card's conversation asks of its roster (lib/v_history.luau).
require("./lib/v_history").wire({
	perform = perform,
	agent = function(roster) return Route.Crew.agent(Search.current(roster, os.time()), C.open_pane(roster.ui)) end,
	frame = queue_frame,
	place = place_open,
	fixture = if fixture.enabled then fixture.history else nil,
})

-- What the controls of omp's drawer in the open card call (lib/drawer.luau).
require("./lib/drawer").wire({
	-- Another card's field could not be kept: that card opens, and the line
	-- that said why names its agent.
	blocked = function(roster, agent)
		local said = roster.ui.notice
		select_pane(roster, agent.pane, nil, "ask")
		if said ~= nil then
			notice(roster, said.text .. " (" .. agent.title .. ")")
		end
	end,
	perform = perform,
	form_change = form_change,
	send_answer = send_answer,
	make_action = make_action,
	identity = Route.identity,
	answer_form_field = answer_form_field,
	open_field = open_field,
	commit = function(roster, agent) return form_text(roster, agent, true) end,
	verdict = function(roster)
		look(roster)
		save_now(roster)
	end,
	find_agent = find_agent,
	notice = notice,
})

-- What a quote does in this roster (lib/quote.luau).
require("./lib/quote").wire({
	rosters = rosters,
	insert = function(roster: Roster, agent: C.Agent, text: string, stay: boolean): boolean
		if not stay then select_pane(roster, agent.pane, nil, "field") end
		local draft = Reply.draft(roster.ui, agent, os.time())
		-- `send_stopped` sends the whole field once the turn ends: a quote in it
		-- would go without your words, or behind a command.
		if draft.stopping or draft.after_turn then return false end
		require("./lib/v_cold").cancel(roster, agent.pane, "the draft changed")
		Reply.park_console(draft)
		-- A console's answer still on its way stands alone.
		if Reply.console(draft) ~= nil then return false end
		-- omp's guess is not your text: the quote takes its place.
		if draft.predicted ~= nil and draft.buf.text == draft.predicted then Reply.replace(draft, "") end
		Reply.insert(draft, text)
		if stay then return true end
		roster.ui.editing = agent.pane
		local editor = card_path(roster, agent) .. ".reply.editor"
		queue_frame(roster, { editor }, editor)
		return true
	end,
	reply = do_reply,
	-- As Hyper+A opens a card: a project page, Kit or the find goes, an edit or
	-- a sheet stays. So does a sheet of Kit's own (its tour is none): leaving
	-- Kit would drop its form.
	card = function(roster: Roster, pane: number): boolean
		local ui = roster.ui
		if ui.sheet ~= nil or require("./lib/modal")(roster) or SphereView.mode.get(ui) ~= nil or (ui.page ~= nil and ui.page.edit ~= nil) then return false end
		if ui.view == "projects" and (ui :: any).arena_kit then
			local kit = require("./lib/kit_state").get(ui)
			if (kit == nil or kit.tour == nil) and require("./lib/kit_arena").layer(ui) ~= nil then return false end
		end
		if ui.view ~= "agents" or ui.search_open or not C.card_on_screen(ui, pane) then
			perform(roster, "row-open", tostring(pane), nil, nil)
			local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
			if ui.view == "agents" and agent ~= nil and agent.crew ~= nil then Route.Crew.choose(ui, roster.list, agent.crew, pane) end
		end
		return ui.view == "agents" and C.card_on_screen(ui, pane)
	end,
	notice = notice,
	show = function(roster: Roster)
		require("./lib/drawer").after(roster)
		pcall(function()
			roster.cx:render()
			roster.cx:save()
		end)
	end,
	now = function(): number
		return os.time()
	end,
})

-- What Hyper+A's request calls (lib/queue_open.luau): an act as a tap makes
-- it, then the render and save a tap's hook would do.
require("./lib/queue_open").wire({
	rosters = rosters,
	perform = function(roster: Roster, act: string, value: string?)
		perform(roster, act, value, nil, nil)
		require("./lib/drawer").after(roster)
		pcall(function()
			roster.cx:render()
			roster.cx:save()
		end)
	end,
	notice = function(roster: Roster, text: string)
		notice(roster, text)
		pcall(function()
			roster.cx:render()
		end)
	end,
	busy = function(roster: Roster): boolean
		local page = roster.ui.page
		return SphereView.mode.get(roster.ui) ~= nil or (page ~= nil and page.edit ~= nil)
	end,
	-- As `jump_to`, without its Focus check: Hyper+A's head comes from the
	-- window's queue, which the roster's own Focus choice may hide. A key on
	-- the Mac: always by the link, which the phone does not follow.
	jump = function(roster: Roster, pane: number)
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
		local ok, err = pcall(function()
			roster.cx:open(C.jump_url(pane, if agent ~= nil then agent.session else nil))
		end)
		if not ok then
			notice(roster, "Cannot jump: " .. tostring(err))
		end
	end,
	get = tern.kv.get,
	set = function(key: string, value: any)
		require("./lib/kv").set(tern, key, value)
	end,
	now = function(): number
		return os.time()
	end,
})

-- Slow renders time themselves on Tern's wall clock (lib/slow_render.luau).
require("./lib/slow_render").clock = tern.now

tern.block.define("roster", {
	-- Native editing (lib/native.luau): a click or tap places the caret in the
	-- field that holds Tern's focus, a drag or ⇧-arrows select, and an edit over
	-- a selection arrives as an `edit` event. Not "undo": ⌘Z stays a key.
	features = { "edit" },
	init = function(cx: BlockCx, _args: { string }, saved: any): Roster
		-- In place of an older block of this host (lib/omp_card.luau `renew`):
		-- its state, before it closes.
		local taken = if saved == nil and _args and _args[1] == "take" then rosters[tonumber(_args[2]) or -1] else nil
		if taken ~= nil then saved = dump(taken) end
		local roster = new_roster(cx, saved)
		if taken ~= nil and taken.ui.page ~= nil then roster.ui.page = { name = taken.ui.page.name } end
		local pane = cx.pane
		if _args and _args[1] == "move-checkout" and _args[2] then
			tern.timer(0, function()
				if rosters[pane] == roster then require("./lib/v_move").open_from_link(roster, ctx_of(roster), _args[2]) end
			end)
		end
		-- What lib/model_pick.luau needs of this file (the classifier model row).
		;(roster :: any).mp_api = {
			set = function(v: string): boolean return toggle_setting(roster, "classify_model", v) end,
			notice = function(text: string) notice(roster, text) end,
			focus = function(path: string?) queue_frame(roster, if path ~= nil then { path } else nil, path or "main.app") end,
			reveal = function(paths: { string }) queue_frame(roster, paths, nil, "nearest") end,
			rerender = function(interest: any)
				local sheet = roster.ui.sheet
				if rosters[pane] == roster and not roster.excess and sheet ~= nil
					and (if sheet.kind == "settings" then sheet == interest elseif sheet.kind == "new" then Route.extra(sheet).mpick == interest else false) then
					pcall(function() roster.cx:render() end)
				end
			end,
			fixture = function() return if fixture.enabled then fixture.models else nil end,
		}
		-- A reopened pane can replace its block before the registry sees the close.
		local old = rosters[pane]
		if old ~= nil then
			old.pivot_hold = nil
			require("./lib/model_pick").unwatch((old :: any).mp_api)
			require("./lib/health_layers").close(old.ui)
			require("./lib/ctx_bar").close(old.ui)
		end
		rosters[pane] = roster
		if type(saved) == "table" then (roster :: any).restored_kit_view = saved.kit_view end
		if roster.ui.view == "projects" and (roster.ui :: any).arena_kit == true then
			require("./lib/kit_arena").select(roster, (roster :: any).restored_kit_view, queue_frame,
				function(brief: string) open_sheet(roster, "new", nil, brief) end)
			;(roster :: any).restored_kit_view = nil
		end
		-- Edit spheres asked for, then Spheres installed and every plugin reloaded.
		if (roster.ui :: any).spheres_reopen then
			(roster.ui :: any).spheres_reopen = nil
			if roster.ui.view == "projects" and not (roster.ui :: any).arena_kit then perform(roster, "sph:open") end
		end
		-- Long pasted texts go to files in this user's own folder: learn its path now.
		pcall(function()
			require("./lib/pastes").start(tern.process.run, tern.plugin.dir .. "/tools/private-dir.sh")
		end)
		local ok, err = pcall(publish_blocks)
		if not ok then
			warn_once("publish", "cannot list the rosters", tostring(err))
		end
		if not roster.excess then
			pcall(function()
				adopt_outbox(roster)
				look(roster)
			end)
		end
		return roster
	end,

	title = function(roster: Roster): string?
		local list = Search.current(roster, os.time())
		if roster.excess or list == nil then
			return TITLE
		end
		-- With `all_windows` on, a closed window's agent that needs you counts
		-- here too (0.133.0), as it does in the lanes. A card or row whose close
		-- waits for its undo time has left the lanes and counts in neither, nor
		-- does a card that folded out (Model.settled_count).
		local needs = list.facts.counts.needs
		local held = require("./lib/close_undo").view(roster)
		for _, agent in list.agents do
			local pane = agent.pane
			if agent.lane == "needs" and not agent.hidden_in_crew
				and ((held ~= nil and held[pane] ~= nil) or (roster.leaving_at[pane] ~= nil and pane ~= roster.ui.open)) then needs -= 1 end
		end
		if roster.settings.all_windows then
			for _, row in list.background or {} do
				if row.needs and (held == nil or held[row.pane] == nil) then needs += 1 end
			end
			needs += if list.background_more ~= nil then list.background_more.needs else 0
		end
		return if needs == 0 then TITLE else string.format("%s (%d)", TITLE, needs)
	end,

	view = function(roster: Roster, cx: BlockCx): BlockView
		roster.cx = cx
		local ui = roster.ui
		-- The pane whose compaction sheet this draw shows: only a sheet on the
		-- screen takes keys (lib/modal.luau). Every other draw clears it.
		local drawn: any = roster
		drawn.compact_drawn, drawn.compact_asks, drawn.session_move_drawn = nil, nil, nil
		require("./lib/pop").prepare(ui, SphereView.mode.get(ui) ~= nil)
		C.note_size(roster.ui, cx.cols, cx.rows, tern.now())
		if roster.excess then
			return {
				main = U.node("col", nil, {
					U.div("ar-app", { U.text("ar-muted", "One Simul per window") }, "app"),
				}),
			}
		end
		require("./lib/slow_render").start()
		-- The tour's step places the roster before anything reads it, and the
		-- card it opens comes to its lane's top (lib/tour.luau).
		local move = require("./lib/v_move")
		local move_open = move.owned_sheet(move.owner(roster)) ~= nil
		local tour_card = if move_open then nil else require("./lib/tour").prepare(roster)
		require("./lib/slow_render").mark("tour")
		local ctx: C.ViewCtx = ctx_of(roster)
		require("./lib/slow_render").mark("ctx rest")
		if tour_card ~= nil then
			queue_frame(roster, { card_path(roster, tour_card, ctx) }, nil, "start")
		end
		local scroll_box: { pane: number?, suffix: string? } = {}
		local extra: any = ctx
		extra.move_open = move_open
		-- The row's hints are drawn before the layer is chosen.
		extra.modal = extra.modal or (ui.sheet == nil and (require("./lib/compact_sheet").up(ui, ctx.list) or require("./lib/session_move").up(ui, ctx.list)))
		extra.card_scroll_box = scroll_box
		extra.card_scroll_flash = roster.scroll_flash
		-- A crew member can draw the reply from a shallow copy of ctx.
		if ui.editing ~= nil or ui.sheet ~= nil then
			local scroll = roster.composer_scroll or {}
			scroll.seen = false
			extra.composer_scroll = scroll
		end
		-- Where the open card's drawer draws its rows and fields (lib/v_drawer.luau).
		extra.card_path = function(open: C.Agent): string
			return card_path(roster, open, ctx)
		end
		local restore_ready = roster.started
		logo_ids(roster, cx, ctx)
		local focus_list = ctx.raw_list or ctx.list
		ctx.focus_symbols = require("./lib/focus_symbols").ids(roster.focus_symbol_blobs, cx, if focus_list then focus_list.focus else nil)
		ctx.images = image_ids(roster, cx)
		-- A picture of question `ask` of omp's record, read when the drawer draws it.
		extra.picture = function(path: string, ask: string): any
			return Images.load(roster.image_blobs, cx, path, ask)
		end
		ctx.pasting = if next(roster.pasting) ~= nil then roster.pasting else nil
		require("./lib/slow_render").mark("blobs")
		recent(roster, ctx)
		ctx.arrival = require("./lib/arrival").view(roster, ctx)
		-- The needs-you card you read here (lib/read.luau): its spell counts as
		-- seen. Never a notice: with the list stale or the outbox full it
		-- waits for a later render.
		require("./lib/read").view(roster, ctx, function(pane: number, since: number, state: string, request: number?): boolean?
			if not roster.started or stale_now(roster) or #roster.outbox >= C.LIMIT.out_records then
				return nil
			end
			return make_action(roster, "read", pane, nil, { at = since, state = state, request = request }, true) ~= nil
		end)
		require("./lib/slow_render").mark("recent+arrival")
		-- 0.79.0, the `snooze_return` setting at `back`: a snoozed or done card
		-- whose cache reached the alert time wakes into the queue, once a spell.
		if roster.started and not roster.excess and not stale_now(roster) then
			local extra = roster :: any
			extra.woken = extra.woken or {}
			extra.woken_at = extra.woken_at or {}
			-- A wake the window refused (0.83.6: a window half that just
			-- reloaded has no agents until its first poll, so it answers "not
			-- snoozed") is tried again 30 s later while the card stays.
			for pane, at in extra.woken_at do
				if ctx.now - at > 30 then
					extra.woken[pane], extra.woken_at[pane] = nil, nil
				end
			end
			-- A crew snooze group whose wake began keeps waking until none of
			-- its members is snoozed, also when a wake did not fit in the outbox.
			extra.crew_waking = extra.crew_waking or {}
			local ok_marks, marks = pcall(tern.kv.get, C.CREW_WOKE_KEY)
			for _, pane in require("./lib/snooze").to_wake(if (roster :: any).focus_scope ~= nil then { list = roster.list, settings = ctx.settings, now = ctx.now } :: any else ctx, extra.woken, extra.crew_waking, if ok_marks then marks else nil) do
				local woke = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
				-- `at`: the dismissal this wake judged, so the window leaves a
				-- newer one alone (0.379.2).
				if make_action(roster, "dismiss", pane, nil, { mode = "wake", group = if woke ~= nil then woke.snooze_group or "" else nil, at = if woke ~= nil then woke.dismissed_at else nil }) ~= nil then
					if woke ~= nil and woke.crew ~= nil then
						extra.crew_waking[require("./lib/snooze").group_key(woke)] = true
					end
					roster.arrived_at[pane] = tern.now()
					extra.woken[pane] = if woke ~= nil then woke.since else nil
					extra.woken_at[pane] = ctx.now
				end
			end
		end
		require("./lib/slow_render").mark("snooze")
		ctx.detail = build_detail(roster)
		require("./lib/slow_render").mark("detail")
		-- The images the open card's prompt names (lib/images.luau `Images.sent`).
		local stream = if ctx.detail ~= nil then ctx.detail.stream else nil
		-- One on another host names that host's files.
		local shows = if ctx.detail ~= nil then Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, ctx.detail.pane) else nil
		if stream ~= nil and stream.start_irc == nil and stream.guest == nil and stream.prompt ~= nil and not (shows ~= nil and shows.remote ~= nil) then
			for _, path in Images.mentioned(stream.prompt) do
				local shown = Images.load(roster.image_blobs, cx, path)
				if shown ~= nil then
					local found = ctx.images or {}
					if found[path] == nil then
						found[path] = shown
					end
					ctx.images = found
				end
			end
		end
		local detail = ctx.detail
		local agent = if detail ~= nil then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, detail.pane) else nil
		roster.stream_clock = agent ~= nil and agent.lane == "working" and detail ~= nil and detail.stream ~= nil
		ctx.btw = roster.btw
		-- omp's model roles, cycle order and chords for an omp card menu's
		-- role switch entries (lib/menus.luau), read at each render: an entry
		-- names the level the presses leave (RoleSwitch.passed), and the
		-- switch reads them when it starts, so both see the same ones.
		local ok_roles, roles = pcall(tern.kv.get, "model_roles")
		local ok_cycle, cycle = pcall(tern.kv.get, "model_cycle")
		local ok_keys, keys = pcall(tern.kv.get, "omp_keys")
		ctx.model_roles = if ok_roles and type(roles) == "table" then roles else nil
		ctx.model_cycle = require("./lib/model_role").order(if ok_cycle then cycle else nil)
		ctx.omp_keys = if ok_keys and type(keys) == "table" then keys else nil
		local now = tern.now()
		Carousel.decorate(roster.carousel, ctx, now)
		-- The new-agent form holds the screen: the hidden roster keeps the body
		-- it last drew (render_main), so this render draws no card, and the
		-- cards' scroll and prompt bookkeeping below waits for one that does.
		local covered = roster.body ~= nil and roster.pivot_hold == nil and ui.page == nil
			and (ui :: any).back_to == nil and NewView.has_form(ui)
			and (roster :: any).body_list == roster.list and (roster :: any).body_layers == Layers.rev()
		extra.covered = covered
		-- The text boxes of the cards you left (lib/scroll_memory.luau). A box
		-- whose scroll still waits for its frame when its card closed would
		-- come back unscrolled: it is forgotten before this render draws it.
		local pending = roster.frame.scroll
		if not covered and pending ~= nil and (agent == nil or pending.pane ~= agent.pane) then
			require("./lib/scroll_memory").forget(roster, pending.pane)
		end
		extra.scroll_memory = if covered then nil else require("./lib/scroll_memory").begin(roster, ctx)
		-- A card that opened shows its response first, its prompt above it
		-- (lib/v_prompt.luau): this render's text boxes only.
		if not covered then require("./lib/v_prompt").begin() end
		-- (The projects view tells it after its draw: lib/v_projects.luau `order`.)
		ctx.open_path = if agent ~= nil and ui.view == "agents" then card_path(roster, agent, ctx) else nil
		require("./lib/slow_render").mark("before")
		require("./lib/new_kit_waiting").sync(roster)
		require("./lib/new_worktree").sync(roster, tern, function(text: string) notice(roster, text) end)
		local main = render_main(roster, ctx)
		require("./lib/slow_render").mark("rest")
		if not covered then
			roster.scroll_box = if scroll_box.pane ~= nil and scroll_box.suffix ~= nil
				then { pane = scroll_box.pane :: number, suffix = scroll_box.suffix :: string } else nil
			-- A kept box whose node the open card's box takes over without its
			-- place (another turn, no reply yet, an agent that now works) starts
			-- as a new box would: at its end by the peek, else at its top; a
			-- working stream at its end, where it follows the turn again
			-- (lib/scroll_memory.luau). A long reply you come back to keeps its
			-- place: it has no peek.
			local memory = extra.scroll_memory
			-- The open card's agent, not `ui.open`: a crew card's text box belongs
			-- to its picked member (`Contracts.open_pane`), whose body drew it.
			local prompt_at, shown, edge = require("./lib/v_prompt").peek(ctx, agent, roster.view_state.prompt_shown, function(a: C.Agent): string
				return card_path(roster, a)
			end)
			if roster.started then roster.view_state.prompt_shown = shown end
			local box = roster.scroll_box
			local deck_held = agent ~= nil and require("./lib/deck_fill").holds(roster, agent.pane)
			if prompt_at ~= nil and not deck_held then
				roster.frame.scroll = { path = prompt_at, edge = edge, pane = (agent :: C.Agent).pane }
				queue_frame(roster, nil, nil)
			elseif memory ~= nil and memory.replaced and agent ~= nil and box ~= nil and box.pane == agent.pane and not require("./lib/v_history").can(agent) then
				-- A crew's root by its own lane, as its tab draws it (Crew.agent).
				local own = Route.Crew.agent(ctx.list, agent.pane) or agent
				roster.frame.scroll = { path = card_path(roster, agent) .. box.suffix, edge = if own.lane == "working" then "end" else "start", pane = agent.pane }
				queue_frame(roster, nil, nil)
			end
			-- The turns before the open card's join its text (lib/v_history.luau).
			require("./lib/v_history").after(require("./lib/v_history").hands(roster),
				ctx.open_path or (if agent ~= nil then card_path(roster, agent, ctx) else nil), (roster :: any).on_screen)
			-- On a phone the entered deck's top comes into view once, and after
			-- each answer (lib/deck_fill.luau): a "start" reveal of the drawer.
			local deck_pane, deck_done = require("./lib/deck_fill").reveal(roster, ui, ctx.list)
			if deck_pane ~= nil and agent ~= nil and agent.pane == deck_pane then
				if deck_done and box ~= nil and box.pane == deck_pane then
					-- Every card answered: the tally's Submit at the box's end.
					roster.frame.scroll = { path = card_path(roster, agent) .. box.suffix, edge = "end", pane = deck_pane }
					queue_frame(roster, nil, nil)
				else
					-- An end scroll still queued for this box would undo it.
					if roster.frame.scroll ~= nil and roster.frame.scroll.pane == deck_pane then roster.frame.scroll = nil end
					queue_frame(roster, { card_path(roster, agent) .. "." .. C.ask_box(ui, agent.pane) .. ".inner." .. C.ask_key(agent) }, nil, "start")
				end
			end
		end
		-- The pop-out by a marked request (lib/v_asks.luau) when no sheet is
		-- up; one that no longer draws (its card closed, its turn ended) goes,
		-- so ⎋ is not taken for it.
		local open_agent = Route.Crew.agent(ctx.list, C.open_pane(ui))
		local layer = (if move_open then move.sheet(ctx, require("./lib/spheres_editor").home, move.owner(roster)) else nil)
			or Sheets.render(ctx) or require("./lib/new_model_pick").layer(ctx, (roster :: any).mp_api)
		if layer == nil then layer = require("./lib/new_kit_waiting").layer(ui) end
		local spheres = SphereView.mode.get(ui)
		if spheres and layer == nil then layer = SphereView.layer(spheres, ctx) end
		if layer == nil then layer = require("./lib/project_setup").layer(require("./lib/spheres_editor").setup(ui), ctx) end
		if layer == nil and ui.view == "projects" and (ui :: any).arena_kit == true then layer = require("./lib/kit_arena").layer(ui) end
		if layer == nil and ui.ask_pop ~= nil and ui.sheet == nil then
			layer = require("./lib/v_asks").popover(ctx, open_agent, if open_agent ~= nil then card_path(roster, open_agent) else nil)
			if layer == nil then
				ui.ask_pop = nil
			end
		end
		-- The compaction sheet (lib/compact_sheet.luau) when no sheet or pop-out is up.
		if layer == nil and ui.sheet == nil then
			layer, drawn.compact_drawn, drawn.compact_asks = require("./lib/compact_sheet").layer(ctx, open_agent)
		end
		-- The projects an agent can move to (lib/session_move.luau).
		if layer == nil and ui.sheet == nil then
			layer, drawn.session_move_drawn = require("./lib/session_move").layer(ctx)
		end
		-- The open card's Context or Model panel (lib/ctx_bar.luau), above its context line.
		if layer == nil and ui.sheet == nil and not covered then
			layer = require("./lib/ctx_bar").layer(ctx, open_agent, if open_agent ~= nil then card_path(roster, open_agent, ctx) else nil)
		else
			require("./lib/ctx_bar").close(ui)
		end
		if layer == nil and ui.sheet == nil and not covered then
			layer = require("./lib/key_menu").layer(ui, main)
		else
			require("./lib/key_menu").close(ui)
		end
		extra.modal = require("./lib/modal")(roster)
		local view = { main = main, dock = if spheres then nil else Dock.render(ctx), layer = layer }
		require("./lib/roster_commands").decorate(roster, view)
		-- An omp screen floats over Simul (lib/omp_card.luau): the mark turns on
		-- its styles, and the dim takes the clicks beside it.
		local omp_card, omp_old = (roster :: any).omp_card, (roster :: any).omp_old
		if omp_card or omp_old then
			table.insert(main.c, U.div("ar-omp-card" .. (if omp_card then " is-up" else "") .. (if omp_card == "shown" or omp_card == "plain" then " is-" .. omp_card else "") .. (if omp_old then " is-ending" else ""), nil, "omp-card"))
			-- It blurs Simul, and stays for the way back while the old omp saves.
			if view.layer == nil then
				view.layer = U.node("col", nil, { U.el("div", { key = "omp-back", class = if omp_card then "ar-omp-back" else "ar-omp-back is-out",
					actions = if omp_card then { click = "omp-card-close" } else nil }) })
			end
		end
		local scroll = extra.composer_scroll
		roster.composer_scroll = if scroll and scroll.seen then scroll else nil
		if roster.view_state.pending then
			local sheet = ui.sheet
			local focus = if sheet ~= nil then Sheets.field_path(sheet)
				elseif ui.search_open then Search.ROW
				elseif ui.editing ~= nil and agent ~= nil then (require("./lib/v_drawer").field_base(ui, agent) or (card_path(roster, agent) .. Model.editor_suffix(ui, agent))) .. ".editor"
				else nil
			if sheet ~= nil and sheet.kind == "settings" and focus == nil then
				ViewState.cancel(roster.view_state)
				local input, row = roster.input_rev, sheet.sel
				-- The settings scroller cannot reveal a row during the sheet's rise.
				tern.timer(320, function()
					if rosters[roster.pane] == roster and ui.sheet == sheet and sheet.sel == row and roster.input_rev == input then
						queue_frame(roster, { Sheets.row_path(sheet) }, nil, "start")
					end
				end)
			else
				ViewState.rendered(roster.view_state, view, restore_ready, ViewState.layout(ui, cx.cols, cx.rows), focus,
					function(callback) queue_frame(roster, nil, nil, nil, callback) end,
					function(path) roster.frame.focus = path end)
			end
		end
		require("./lib/slow_render").mark("after")
		local slow = require("./lib/slow_render").finish()
		if slow ~= nil then tern.log.warn("simul roster: slow render", slow) end
		Carousel.drawn(roster.carousel, ctx, cx, roster.frame)
		-- Send the selection with its cards. A later reveal can undo a wheel
		-- or swipe: the client scrolls without sending the block an event.
		if ctx.new_project_path ~= nil then
			-- Tern keeps just the last reveal. The hidden roster and the
			-- previous form page must not replace this one. Keep the focus.
			table.clear(roster.frame.reveals)
			cx:frame({ { "reveal", ctx.new_project_path, "nearest" } })
		end
		return view
	end,

	save = function(roster: Roster): any
		local saved = dump(roster)
		require("./lib/layer_choices").share(tern, roster, saved)
		return saved
	end,

	-- The phone's keyboard makes the window short as it opens (and a phone
	-- turns): the text field being typed in, a reply or a sheet's, is brought
	-- back into view in the new layout. With no field in use, the open card
	-- takes its place again (the keyboard went down, the phone turned back,
	-- or the pane took the size of the other device's window). Tern 0.9.10
	-- did not always call this hook on a window resize in a sandbox (a
	-- window behind others), so leaving the field places the card too.
	-- The place goes out once more after the layout settles, so it is the
	-- last reveal the phone gets: the phone can coalesce frames that come
	-- close together (queue_frame). A phone back
	-- from its lock screen showed the open card off its place, the top of
	-- the lane's first card cut (user, 2026-11-09). Only the last resize's
	-- second place goes out, and none after a key or an event: its frame
	-- would come after the focus a tap on a field sends.
	resize = function(roster: Roster, cols: number, rows: number, cx: BlockCx)
		roster.cx = cx
		roster.view_state.prompt_shown = nil
		if (roster.ui :: any).arena_kit then require("./lib/kit_arena").resized(roster.ui) end
		C.note_size(roster.ui, cols, rows, tern.now())
		-- The new-agent form's search sits in the one row on a narrow pane.
		local narrow = C.narrow(cols, rows)
		local new_sheet = roster.ui.sheet
		if new_sheet ~= nil and new_sheet.kind == "new" then
			local extra = Route.extra(new_sheet)
			if narrow ~= (extra.row == true) then
				extra.row = narrow
				queue_frame(roster, nil, Sheets.field_path(new_sheet))
			end
			if extra.step == 1 and extra.naming ~= true then
				-- Only an arrow or Back asks to keep the target of Return
				-- in sight. The initial list scrolls freely on each client.
				if extra.project_reveal == "follow" then extra.project_reveal = "pick" end
				roster.settle = nil
				return
			end
		end
		local function place()
			local ui = roster.ui
			if ui.search_open then
				queue_frame(roster, { Search.REVEAL }, nil)
			elseif ui.sheet ~= nil then
				local path = Sheets.field_path(ui.sheet)
				if path ~= nil then
					queue_frame(roster, { path }, nil, "nearest")
				end
			elseif ui.editing ~= nil then
				local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, ui.editing)
				if agent ~= nil then
					reveal_reply(roster, agent, true)
				end
			else
				place_open(roster)
			end
		end
		place()
		local token = {}
		roster.settle = token
		tern.timer(Carousel.MS + 20, function()
			if roster.settle == token then
				roster.settle = nil
				pcall(place)
			end
		end)
	end,

	key = function(roster: Roster, key: any, cx: BlockCx): boolean?
		roster.cx = cx
		require("./lib/slow_render").key(if type(key) == "table" then key.name or key.char else nil)
		roster.input_rev += 1
		ViewState.cancel(roster.view_state)
		roster.settle = nil -- newer input: a resize's deferred place must not follow it
		if roster.excess then
			require("./lib/slow_render").drop_key()
			return false
		end
		if require("./lib/ctx_bar").key(roster.ui, key) then
			cx:render()
			return true
		end
		-- Whether this key, with its modifiers, comes as fast after the one
		-- before as a held key's repeats do. Your own presses in quick
		-- succession must all act (lib/close_undo.luau), so the limit is well
		-- under their pace. A held key's first repeat comes after the system's
		-- longer delay and acts too: two cards at most.
		local held = false
		if type(key) == "table" and type(key.name) == "string" then
			local stroke = (if key.ctrl then "c-" else "") .. (if key.alt then "a-" else "")
				.. (if key.meta then "m-" else "") .. (if key.shift then "s-" else "") .. key.name
			local last: any, now = (roster :: any).last_stroke, tern.now()
			held = last ~= nil and last.stroke == stroke and now - last.at < 150
			;(roster :: any).last_stroke = { stroke = stroke, at = now }
			-- A ⏎ that took a row of `m`'s menu, or answered a question that such a
			-- row opened, must not go on into what comes next. Tern does not mark
			-- the repeats of a held key, and the first comes after up to 1.8 s. So
			-- ⏎ (also ⇧⏎, which takes a row too) does nothing until another key, an
			-- edit or a click (`event`), or two seconds without it.
			local spent: number? = (roster :: any).menu_return
			if spent ~= nil then
				local repeats = (stroke == "enter" or stroke == "s-enter") and now - spent < 2000
				;(roster :: any).menu_return = if repeats then now else nil
				if repeats then return true end
			end
		end
		-- An omp screen floats over Simul, which has the focus (Tern's "Focus
		-- follows mouse"): no key reaches the cards it covers. esc is the
		-- card's, and a chord goes back to Tern.
		if (roster :: any).omp_card and type(key) == "table" then
			if key.meta or key.ctrl or key.alt then
				require("./lib/slow_render").drop_key()
				return false
			end
			if key.name == "escape" then
				make_action(roster, "omp-card-close", nil, nil, nil, true)
			end
			return true
		end
		-- The Return key follows the looks that ended since the last render.
		C.note_input(roster.ui, cx.cols, cx.rows, tern.now());
		(roster :: any).client = require("./lib/return_key").typing(roster.ui) -- whose key it is (jump_to)
		require("./lib/arrival").touch(roster) -- input for the tap guard
		require("./lib/own_moves").touched(roster.acted_at) -- a prompt in a pane you jumped to is no longer yours
		require("./lib/way_back").touched(roster)
		require("./lib/read").touch(roster.read, tern.now()) -- input for a card's read
		check_editing(roster)
		if require("./lib/text_leave").held(roster, key, tern.now()) then
			cx:render()
			return true
		end
		-- A click on the open card's text left its field; what a Mac's keys type
		-- next goes back into it, and esc only ends the wait
		-- (lib/text_leave.luau).
		local leave_how, back = require("./lib/text_leave").key(roster, key)
		if back ~= nil then
			roster.ui.editing = back.pane
			Route.Field.of(roster.ui, back, os.time())
			queue_frame(roster, nil, (require("./lib/v_drawer").field_base(roster.ui, back) or (card_path(roster, back) .. Model.editor_suffix(roster.ui, back))) .. ".editor")
		elseif leave_how == "esc" and not require("./lib/pop").open_kind(roster.ui) then
			cx:render()
			return true
		end
		-- The folder move sheet lies over every other layer: esc is its own, and
		-- its other keys are the modal layer's (below). Tern's chords pass, and
		-- no layer under it gets a key.
		local move = require("./lib/v_move")
		local moving = move.owned_sheet(move.owner(roster))
		if moving and type(key) == "table" and key.name == "escape" then
			move.run.cancel(moving.generation)
			cx:render()
			return true
		end
		-- The menu `m` opened has the keys while it is up.
		local menu_up = require("./lib/key_menu").is_open(roster.ui)
		local menu_key, taken = require("./lib/key_menu").key(roster.ui, key)
		-- A chord that is not the menu's closes it, also when Tern takes the chord.
		if menu_up and not menu_key then cx:render() end
		if menu_key then
			if taken ~= nil then
				local name, rest = string.match(taken, "^([^=]+)=(.*)$")
				local before = roster.ui.sheet
				perform(roster, name or taken, rest, nil, nil)
				;(roster :: any).menu_return = tern.now()
				-- A question that this ⏎ opened starts on Cancel.
				local sheet = roster.ui.sheet
				if sheet ~= nil and sheet ~= before and Route.confirmation(sheet.kind) then sheet.cancel, Route.extra(sheet).from_menu = true, true end
				require("./lib/drawer").after(roster)
				cx:save()
			end
			cx:render()
			return true
		end
		-- Esc closes the open popover (lib/pop.luau) before anything else.
		if type(key) == "table" and key.name == "escape"
			and not key.meta and not key.ctrl and not key.alt and require("./lib/pop").open_kind(roster.ui) then
			local page = roster.ui.page
			if page and page.edit then
				if roster.page_hooks then require("./lib/page_appearance").flush(page, roster.settings, roster.page_hooks) end
				queue_frame(roster, nil, "main.app")
			end
			require("./lib/pop").close_all(roster.ui)
			cx:render()
			return true
		end
		-- Esc closes a layer's sheet, then the sort's list, then the view menu.
		if roster.ui.editing == nil and not roster.ui.search_open and roster.ui.sheet == nil and type(key) == "table"
			and key.name == "escape" and not key.meta and not key.ctrl and not key.alt
			and require("./lib/v_layer_sheet").escape(roster.ui) then
			cx:render()
			return true
		end
		-- Esc closes the compaction sheet (lib/compact_sheet.luau).
		if require("./lib/compact_sheet").key(roster, key, function(a, v) perform(roster, a, v, nil, nil) end) then
			cx:render()
			return true
		end
		-- The list of projects has every key while it is up.
		if (roster :: any).session_move_drawn ~= nil
			and require("./lib/session_move").key(ctx_of(roster), key, (roster :: any).session_move_drawn, function(a, v) perform(roster, a, v, nil, nil) end) then
			cx:render()
			return true
		end
		-- The new-agent model picker has every key while it is open.
		if not moving and require("./lib/new_model_pick").key(roster, key, function(p: string) queue_frame(roster, nil, p) end, (roster :: any).mp_api) then
			cx:render()
			return true
		end
		if not moving and type(key) == "table" and require("./lib/new_kit_waiting").key(roster, key, queue_frame) then
			return true
		end
		-- The open list of a new project's bundles has its own keys; any other closes it.
		if not moving and require("./lib/new_kit").key(roster, key, queue_frame) then
			return true
		end
		if not moving and require("./lib/project_setup").editor_key(require("./lib/spheres_editor").setup(roster.ui), key) then
			cx:render()
			return true
		end
		-- Under a modal layer only Tern's chords go on. A send held to ask in the
		-- compaction sheet keeps Return, and typing in its field cancels it.
		if require("./lib/modal")(roster) then
			local VCold, pane = require("./lib/v_cold"), C.open_pane(roster.ui)
			local held: any = roster
			if pane ~= nil and held.compact_drawn == pane and VCold.popped(roster.ui, pane) then
				if VCold.key(roster, key, function(p) do_reply(roster, p) end) then return true end
				-- Typing in its field cancelled the send: the sheet goes with it.
				if not VCold.popped(roster.ui, pane) then held.compact_drawn = nil end
			end
			if require("./lib/modal")(roster) then
				if Route.key(Route.state(ctx_of(roster)), key) ~= nil then
					-- A hold that ended just now, with no draw, takes its sheet with it.
					if held.compact_drawn ~= nil and not require("./lib/compact_sheet").up(roster.ui, roster.list) then cx:render() end
					return true
				end
				require("./lib/slow_render").drop_key()
				return false
			end
		end
		local spheres = SphereView.mode.get(roster.ui)
		-- A sphere field or sheet keeps its own ⌘Z. Otherwise this chord
		-- undoes the newest pending agent close; plain `u` stays with the mode.
		if type(key) == "table" and key.name == "z" and key.meta == true and key.shift ~= true and key.ctrl ~= true and key.alt ~= true
			and (not spheres or (not spheres.sheet and not spheres.find))
			and roster.ui.editing == nil and roster.ui.sheet == nil and roster.ui.search_open ~= true and roster.ui.page == nil
			and require("./lib/close_undo").view(roster) ~= nil then
			perform(roster, "close-undo", nil, nil, nil)
			cx:render()
			return true
		end
		if spheres and roster.ui.sheet == nil then
			if SphereView.mode.key_act(key) == "sph:keys" and not spheres.sheet and not spheres.find and not spheres.tour_drawn then
				open_sheet(roster, "keys", nil, nil)
				cx:render()
				return true
			end
			if SphereView.mode.key(spheres, key) then
				cx:render()
				return true
			end
			require("./lib/slow_render").drop_key()
			return false
		end
		if roster.ui.view == "projects" and (roster.ui :: any).arena_kit and require("./lib/kit_arena").key(roster.ui, key) then
			return true
		end
		if paste_into(roster, key) then
			return true
		end
		if require("./lib/v_cold").key(roster, key, function(pane) do_reply(roster, pane) end) then return true end
		-- The classifier model row's field (lib/model_pick.luau).
		if roster.ui.sheet ~= nil and require("./lib/model_pick").key(roster.ui.sheet, key, (roster :: any).mp_api, function(text: string) copy_text(roster, text) end) then
			cx:render()
			return true
		end
		-- The spheres fields of Settings › Projects, and ⇥ over the spheres while naming a new
		-- project (lib/spheres_editor.luau).
		if roster.ui.sheet ~= nil and type(key) == "table" then
			local SpheresEditor = require("./lib/spheres_editor")
			SpheresEditor.bind(roster)
			if SpheresEditor.roster_key(ctx_of(roster), roster.ui.sheet, key, function(path: string)
				queue_frame(roster, nil, path)
			end) then
				cx:render()
				return true
			end
		end
		-- ⎋ closes the pop-out by a marked request first (lib/v_asks.luau).
		if roster.ui.ask_pop ~= nil and type(key) == "table" and key.name == "escape" and roster.ui.sheet == nil then
			roster.ui.ask_pop = nil
			cx:render()
			return true
		end
		-- While its card shows, the first-run tour has the plain keys the
		-- popovers, the cold choices and a marked request's pop-out above did
		-- not take (lib/tour.luau).
		if require("./lib/tour").key(roster.ui, key) then
			cx:render()
			return true
		end
		local key_ctx = ctx_of(roster)
		local route_state = Route.state(key_ctx)
		local command = Route.key(route_state, key)
		if command == nil then
			-- Not ours: the chord goes back to Tern.
			require("./lib/slow_render").drop_key()
			return false
		end
		-- A held key does not run down the cards: the repeats of a close, a
		-- dismiss, a snooze or a deck's verdict end here. Moves repeat.
		if held and (command.act == "sheet-close" or command.act == "dismiss" or command.act == "snooze"
			or command.act == "deck" and command.value ~= "undo" and command.value ~= "restart") then
			return true
		end
		-- Each dock hint in sight for this key counts a use (lib/hints.luau).
		if roster.settings.key_hints == "learn" and not roster.ui.return_touch then
			require("./lib/hints").learn(tern, Dock.shown(key_ctx), key, "learn")
		end
		-- The projects view's hidden cursor line shows, in sight, before a key
		-- acts on it (lib/cursor_mark.luau).
		-- A step with no layer cursor must pick a line rather than show one.
		if require("./lib/cursor_mark").key(roster.ui, command.act)
			and not (command.act == "step-card" and roster.ui.pivot == "layer"
				and string.sub(roster.ui.cursor_file or "", 1, 6) ~= "layer:") then
			queue_frame(roster, reveal_paths(roster), nil)
			cx:render()
			return true
		end
		if command.act == "scroll-card" then
			local box = roster.scroll_box
			local agent = if box ~= nil and box.pane == C.open_pane(roster.ui) then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, box.pane) else nil
			if box ~= nil and agent ~= nil and command.value ~= nil then
				local path = card_path(roster, agent) .. box.suffix
				local flash = roster.scroll_flash
				local stepped = require("./lib/v_history").release_step(roster.ui, agent.pane)
				local redraw = stepped
				if flash == nil or flash.pane ~= agent.pane then
					flash = { pane = agent.pane, until_ms = 0 }
					roster.scroll_flash = flash
					redraw = true
				end
				flash.until_ms = tern.now() + 1200
				if redraw then cx:render() end
				local ops: { any } = {}
				-- Tern adds equal ops that it has not drawn yet. The other way first
				-- keeps your key out of a scroll that Simul asked for (V.release_step).
				local other = ({ ["line-down"] = "line-up", ["line-up"] = "line-down", ["page-down"] = "page-up", ["page-up"] = "page-down" })[command.value]
				if stepped and other ~= nil then table.insert(ops, { "scroll", path, other }) end
				for _ = 1, command.n or 1 do table.insert(ops, { "scroll", path, command.value }) end
				cx:frame(ops)
			end
			return true
		end
		-- Esc goes back to your newest turn before it closes the card.
		if command.act == "close-card" and require("./lib/v_history").escape(roster.ui, C.open_pane(roster.ui) or 0) then
			cx:render()
			return true
		end
		perform(roster, command.act, command.value, command.n, command.key)
		require("./lib/drawer").after(roster)
		if command.act == "view-kit" or command.act == "view-projects" or command.act == "view-agents" then cx:save() end
		return true
	end,

	event = function(roster: Roster, ev: UiEvent, cx: BlockCx)
		roster.cx = cx
		-- The home window stored this roster's list or acks: look now. Not
		-- input: no double tap, scroll restore or settle changes.
		if ev.ev == "action" and ev.act == C.WAKE_ACT then
			if not roster.excess then
				local ok, due = pcall(look, roster)
				if ok and due then
					pcall(require("./lib/drawer").after, roster)
				end
			end
			return
		end
		-- The open card's text came to rest (lib/v_history.luau): not input either.
		if (ev :: any).ev == "scroll" and not roster.excess and require("./lib/v_history").event(roster, ev) then return end
		-- What became of the omp screen over Simul (lib/omp_card.luau): not input either.
		if ev.ev == "action" and ev.act == C.OMP_CARD_ACT then
			-- `omp_card`: a card is up ("shown": with its dialog, "plain": omp
			-- has none); `omp_old`: a
			-- closed one's omp runs on.
			if (ev.value == "shown" or ev.value == "plain") and (roster :: any).omp_card then (roster :: any).omp_card = ev.value end
			if ev.value == "up" then (roster :: any).omp_card = true end
			if ev.value == "tab" then notice(roster, "omp opened in a tab on the Mac. Send your unsent replies, then close Simul and open it again: then it opens here.") end
			if ev.value == "ending" or ev.value == "gone" or ev.value == "tab" then (roster :: any).omp_card = nil end
			if ev.value == "ending" or ev.value == "settling" then
				(roster :: any).omp_old = true
			elseif ev.value == "settled" then
				(roster :: any).omp_old = nil
			end
			cx:render()
			return
		end
		-- A `select` is a tap on a row (omp's drawer, a list).
		if ev.ev == "action" or ev.ev == "select" then require("./lib/text_leave").release(roster) end
		-- Hyper+A asked for a card, or ⌃⌥⌘n for a dismissal of the open one
		-- (lib/queue_open.luau): not input either.
		local Q = if ev.ev == "action" then require("./lib/queue_open") else nil
		if Q ~= nil and (ev.act == Q.ACT or ev.act == Q.DISMISS_ACT) then
			(roster :: any).menu_return = nil
			if ev.act == Q.DISMISS_ACT then
				pcall(Q.dismiss, roster)
			else
				pcall(Q.consume, roster, ev.value)
			end
			return
		end
		roster.input_rev += 1
		ViewState.cancel(roster.view_state)
		roster.settle = nil
		if roster.excess then
			return
		end
		C.note_input(roster.ui, cx.cols, cx.rows, tern.now());
		(roster :: any).client = (ev :: any).client -- whose tap it is (jump_to)
		require("./lib/return_key").tapped(roster.ui, (ev :: any).client, tern.now())
		if (ev :: any).client ~= nil then
			require("./lib/v_history").greet(roster.ui, { (ev :: any).client }, function(ops: { any }) cx:frame(ops) end)
		end
		require("./lib/arrival").touch(roster) -- input for the tap guard
		-- Input for a card's read, and a prompt in a pane you jumped to is no
		-- longer yours (lib/own_moves.luau), but not Spheres' move link, which
		-- arrives as an action event without your hand on Simul (lib/v_move.luau).
		if not (ev.ev == "action" and ev.act == "move-checkout") then
			require("./lib/read").touch(roster.read, tern.now())
			require("./lib/own_moves").touched(roster.acted_at)
			require("./lib/way_back").touched(roster)
			-- Your hand, so the next ⏎ is a new one. Tern sends `focus` for a click
			-- alone, never for a focus that Simul sets.
			if ev.ev == "action" or ev.ev == "select" or ev.ev == "focus" or ev.ev == "edit" or ev.ev == "undo" then
				(roster :: any).menu_return = nil
			end
		end
		if ev.ev == "action" and ev.act == "roster-command" then
			local act = require("./lib/roster_commands").action(roster, ev.value)
			if not act then return end
			if act == "kit-find" then
				require("./lib/kit_arena").event(roster, { ev = "action", act = act })
			else
				perform(roster, act, nil, nil, nil)
				require("./lib/drawer").after(roster)
			end
			cx:render()
			cx:save()
			return
		end
		if require("./lib/project_setup").editor_event(require("./lib/spheres_editor").setup(roster.ui), ev) then
			cx:render()
			return
		end
		if require("./lib/new_kit").event(roster, ev, queue_frame) then
			return
		end
		if require("./lib/new_kit_waiting").event(roster, ev, queue_frame) then
			return
		end
		local spheres = SphereView.mode.get(roster.ui)
		if spheres and SphereView.mode.event(spheres, ev) then
			cx:render()
			return
		end
		if roster.ui.view == "projects" and (roster.ui :: any).arena_kit
			and not require("./lib/v_move").owned_sheet(require("./lib/v_move").owner(roster)) and require("./lib/kit_arena").event(roster, ev) then
			return
		end
		-- The tour card's buttons (lib/tour.luau), with the layout that drew them.
		if ev.ev == "action" and type(ev.act) == "string" and require("./lib/tour").act(roster.ui, ev.act, ev.value) then
			cx:render()
			return
		end
		-- A pointer in or beside the menu `m` opened (lib/key_menu.luau).
		if require("./lib/key_menu").event(roster.ui, ev) then
			cx:render()
			return
		end
		if ev.ev == "action" then require("./lib/cursor_mark").hide(roster.ui) end
		-- A tap outside the open popover only closes it (lib/pop.luau).
		local was = require("./lib/pop").open_kind(roster.ui)
		local open_page = roster.ui.page
		if was == "palette" and open_page and roster.page_hooks and (ev.ev == "action" or ev.ev == "focus") and ev.act ~= "page-undo"
			and ev.id ~= require("./lib/page_appearance").TITLE and ev.id ~= require("./lib/page_appearance").PATH then
			-- A tap outside closes the menu; it saves a typed name first.
			require("./lib/page_appearance").flush(open_page, roster.settings, roster.page_hooks)
		end
		if require("./lib/pop").outside(roster.ui, ev) then
			roster.tap = nil
			-- A cancelled palette lets go of its title field too, so the next
			-- tap on the title focuses it again.
			if ev.ev == "focus" then queue_frame(roster, nil, "main.app") end
			cx:render()
			return
		end
		-- A tap past the appearance menu closed it and goes on: the title
		-- field lets go, so the next tap on the title focuses it again.
		if was == "palette" and not require("./lib/pop").open_kind(roster.ui) then queue_frame(roster, nil, "main.app") end
		if (roster :: any).session_move_drawn ~= nil
			and require("./lib/session_move").event(ctx_of(roster), ev, function(a, v) perform(roster, a, v, nil, nil) end) then
			cx:render()
			return
		end
		if require("./lib/new_model_pick").event(roster, ev, function(p: string) queue_frame(roster, nil, p) end, (roster :: any).mp_api) then
			cx:render()
			return
		end
		-- What lib/native.luau needs of this file's locals (it is at Luau's
		-- local limit, so the module takes them as arguments).
		local function native_hooks(): any
			return {
				find_agent = find_agent,
				card_path = card_path,
				check_editing = check_editing,
				refilter = refilter,
				reveal_reply = reveal_reply,
				queue_frame = queue_frame,
				attach = attach_token,
				-- A long paste over a selection: its token, to go in with the
				-- selection's deletion as one edit (nil: the file failed).
				paste_token = function(r: Roster, buf: any, text: string): string?
					r.pastes += 1
					return require("./lib/pastes").attach(buf, text, os.time(), r.pastes, r.ui.gen)
				end,
			}
		end
		if ev.ev == "select" and type((ev :: any).item) == "string" and string.match(ev.id or "", "%.l%-[^%.]+%.table") ~= nil then
			-- A row of a layer's table card (lib/v_layer_shapes.luau): its
			-- folder's line, as a tap on a list's line.
			perform(roster, "stop-go", (ev :: any).item, nil, nil)
			cx:render()
			return
		elseif ev.ev == "action" and type((ev :: any).item) == "string" and string.match(ev.id or "", "%.l%-[^%.]+%.table") ~= nil
			and ev.act == require("./lib/v_layer_shapes").PAGE_MENU then
			-- The menu entry of a row of a layer's table card
			-- (lib/v_layer_shapes.luau): the row's project page.
			local cwd = require("./lib/v_layer_shapes").row_folder((ev :: any).item)
			if cwd ~= nil then perform(roster, "page-at", "top:" .. cwd, nil, nil) end
			cx:render()
			return
		elseif ev.ev == "select" and require("./lib/drawer").select(roster, ev) then
			-- A row or a tab of omp's drawer in the open card (lib/drawer.luau).
		elseif ev.ev == "focus" and type(ev.id) == "string" then
			-- A tap on the classifier model row's field (lib/model_pick.luau).
			local picked = require("./lib/model_pick").focus(roster.ui.sheet, ev.id, (roster :: any).mp_api)
			if picked ~= nil then
				queue_frame(roster, nil, picked)
				pcall(function() cx:render() end)
				return
			end
			local tap = roster.tap
			-- The field, or the overlay of one of its buttons.
			local field = tonumber(string.match(ev.id, "%.a(%d+)%.reply%.editor$")
				or string.match(ev.id, "%.a(%d+)%.reply%.%a+%.tap%.editor$"))
			if tap ~= nil and field == tap.pane and tern.now() - tap.at <= Route.DOUBLE_MS then
				-- The reply field slid under the pointer. Return focus to the card.
				-- An overlay keeps the tap: its button's click comes next and
				-- must be ignored as the second tap (Route.second_tap).
				if string.match(ev.id, "%.reply%.editor$") ~= nil then
					roster.tap = nil
				end
				queue_frame(roster, nil, "main.app", nil)
			else
				on_focus(roster, ev.id)
				-- Native editing (lib/native.luau) acts on the field that holds
				-- Tern's focus: whichever field the finger landed on, the one
				-- that takes the text gets it.
				local Native = require("./lib/native")
				local path = Native.path(roster, native_hooks())
				if path ~= nil then
					queue_frame(roster, nil, path)
				end
			end
		elseif ev.ev == "edit" then
			local cold_pane = tonumber(string.match(ev.id or "", "%.a(%d+)%.reply%."))
			-- A move of the caret changes nothing of a message that waits.
			if cold_pane ~= nil and (ev.text ~= "" or ev.from ~= ev.to) then require("./lib/v_cold").cancel(roster, Route.Crew.of_card(roster.ui, Search.current(roster, os.time()), cold_pane), "the draft changed") end
			if not require("./lib/model_pick").edit(roster.ui.sheet, ev) and not require("./lib/focus_controls").native(ctx_of(roster), ev,
				function(a, v, direction, input) perform(roster, a, v, direction, input) end,
				function(_) focus_search(roster) end)
				and not require("./lib/spheres_editor").edit(roster.ui, ev) and not require("./lib/native").event(roster, ev, native_hooks()) then
				return
			end
			if ev.ev == "edit" and roster.ui.editing ~= nil and (ev.text ~= "" or ev.from ~= ev.to) then
				require("./lib/text_leave").typed(roster, roster.ui.editing, tern.now())
			end
		elseif ev.ev == "action" and type(ev.act) == "string" then
			local act, value = ev.act, if type(ev.value) == "string" then ev.value else nil
			-- A dragged layer row in the view menu, or a dragged line of a
			-- settings list (Tern 0.9.32 `drag`).
			local drag_act, drag_value = require("./lib/view_menu").dragged(roster.ui, ev)
			if drag_act == nil then drag_act, drag_value = Sheets.dragged(ev) end
			if drag_act ~= nil then act, value = drag_act, drag_value end
			if value == nil then
				-- Tern splits `name=value` itself; this covers an unsplit one.
				local name, rest = string.match(act, "^([^=]+)=(.*)$")
				if name ~= nil then
					act, value = name, rest
				end
			end
			-- Ignore a second tap on the moving card. Neighbouring headers still work.
			-- The Spheres acts carry a sphere's name, which may start with digits,
			-- never a pane (lib/focus_controls.luau `list_control`). A tap on the
			-- open card's text while you reply only leaves the field.
			local tap = roster.tap
			local second = if act == "layer-act" or act == "text-leave" or string.sub(act, 1, 6) == "focus-" then nil
				else Route.second_tap(tap, act, value, tern.now(), if act == "hist-list" then C.open_pane(roster.ui) else nil)
			roster.tap = nil
			if second == nil then
				-- A card menu can outlive a change of Find or Focus. Check
				-- the target before a late tap can leave the current editor.
				local reply = act == "send" or act == "quick-opt" or act == "quick-done"
				if value ~= nil and value ~= "" and (reply or act == "sheet-close" or act == "restart" or act == "crew-close"
					or act == "head" or act == "card" or act == "crew-pick") then
					local ui = roster.ui
					local pane = tonumber(string.match(value, "^%d+") or "")
					if pane == nil then return end
					local held = (ui :: any).close_held
					if held ~= nil and held[pane] then return end
					if act == "crew-pick" and (ui.view ~= "agents" or ui.open ~= pane) then return end
					if reply then
						if not C.card_on_screen(ui, pane) then return end
						if act ~= "send" and (ui.editing == pane or require("./lib/v_cold").held(ui, pane)) then return end
					end
					local list = Search.current(roster, os.time())
					local filtered = roster.filtered
					local agent = Model.by_pane(if filtered ~= nil then filtered.list.agents elseif list ~= nil then list.agents else nil, pane)
					if agent == nil then return end
					-- Find keeps an entire crew in Agents, but only matching
					-- lines of that crew in Projects.
					if ui.view == "projects" and filtered ~= nil and Model.by_pane(filtered.projects[agent.project], pane) == nil then return end
				end
				perform(roster, act, value, nil, if act == "hist-arrow" or act == "hist-prompt" or string.sub(act, 1, 4) == "sph:" then ev else nil)
				if act == "info" and value ~= nil and roster.ui.info == value then
					local path = require("./lib/info").settings_path(ev.id)
					if path ~= nil then queue_frame(roster, { path }, nil, "nearest") end
				end
			end
		else
			-- No `change` here: a settings row's switch and the page's pin switch
			-- take no pointer (sheets.css, page.css), so a click or tap reaches
			-- the row, whose action flips the setting once. Tern 0.9.58 sent the
			-- switch's change and then the row's click, which flipped it twice.
			return
		end
		-- omp's tab follows the tab the open card's drawer shows.
		require("./lib/drawer").after(roster)
	end,
})

tern.timer(0, tick)
