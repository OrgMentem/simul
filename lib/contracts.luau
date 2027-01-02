--!strict
-- Simul 0.14 contracts, frozen in wave 0 (2026-10-29). Every module takes
-- its shapes, kv keys, limits, thresholds and node paths from here; a change
-- goes through the orchestrator.
--
-- Halves: the window half lists agents, publishes them and acts (50 ms per
-- call); the block half (roster) renders and owns the roster's UI state (2 s per
-- call); the host half reads transcripts and runs the classifier.
--
-- kv rules: `tern.kv` has only `get` and `set`, so a key has ONE
-- writer and is named after an id both sides already know (a roster pane, a
-- window key), or its comment names its writers, which use `Kv.shared`. Most
-- values carry `schema`, and a reader ignores any other value.
-- The 0.13 keys (`roster`, `roster_action`, `roster_handled`) have no reader
-- and no writer; `tools/kv-sweep.sh` removes them, and leaked lists of closed
-- rosters (`roster_v2:<pane>`, `store_v1:roster_v2:<pane>` and its slot
-- files), from a kv.json offline.

local Cold = require("./cold")
local Mark = require("./project_mark")
local LogoImage = require("./logo_image")
local StartBudget = require("./start_budget")
local TranscriptReader = require("./transcript_reader")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Contracts = {}

Contracts.SCHEMA = 2

-- The one focus match rule, shared by both VMs. A nil view is everything.
-- Items with no spheres (remote agents, folders in no sphere) are in every view:
-- no Focus or choice can place them, so hiding them would hide an agent that
-- waits for the person (user, 2026-11-15).
function Contracts.in_view(spheres: { string }?, view: { string }?): boolean
	if view == nil or spheres == nil or #spheres == 0 then return true end
	return table.find(view, spheres[1]) ~= nil
end

export type Focus = {
	mode: string?, view: { string }?, how: string?,
	-- The spheres the Focus maps to, also while follow_focus is off (`view`
	-- is then nil); nil means everything.
	mapped: { string }?,
	known: { string }?, looks: { [string]: { symbol: string?, tint: string? } }?,
	known_present: boolean?,
	by: string?, at: number?,
	direct: { string }?, -- direct file names before spheres file resolution; nil means no list
	unknown: { string }?, -- direct names absent from this poll's spheres file
	source: string?, -- where the Focus came from: "file" (a written focus file) or "mac" (macOS itself)
	blocked: string?, -- with no source, why the Mac was not read: "denied" (no Full Disk Access), "absent", "error"
}

export type RosterFocus = {
	kind: "follow" | "all" | "choose", spheres: { string }?,
	file: Focus, how: string?, unknown: { string }?,
	follow: boolean, -- the follow_focus setting this view was resolved with
}

local function focus_strings(raw: any): { string }?
	if type(raw) ~= "table" then return nil end
	local out: { string } = {}
	for _, name in ipairs(raw) do
		if type(name) == "string" and name ~= "" then table.insert(out, name) end
	end
	return out
end

-- Optional data in a roster or export from an enabled window; never disk IO.
function Contracts.read_focus(raw: any): Focus?
	if type(raw) ~= "table" then return nil end
	local looks = {}
	if type(raw.looks) == "table" then
		for name, look in raw.looks do
			if type(name) == "string" and name ~= "" and type(look) == "table" then
				local symbol = if type(look.symbol) == "string" and look.symbol ~= "" then look.symbol else nil
				local tint = if type(look.tint) == "string" and look.tint ~= "" then look.tint else nil
				if symbol ~= nil or tint ~= nil then looks[name] = { symbol = symbol, tint = tint } end
			end
		end
	end
	return {
		mode = if type(raw.mode) == "string" then raw.mode else nil,
		view = focus_strings(raw.view),
		mapped = focus_strings(raw.mapped),
		how = if type(raw.how) == "string" then raw.how else nil,
		known = focus_strings(raw.known), looks = looks,
		known_present = raw.known_present == true,
		direct = focus_strings(raw.direct), unknown = focus_strings(raw.unknown),
		by = if type(raw.by) == "string" then raw.by else nil,
		at = if type(raw.at) == "number" then raw.at else nil,
		source = if raw.source == "file" or raw.source == "mac" then raw.source else nil,
		blocked = if type(raw.blocked) == "string" then raw.blocked else nil,
	}
end

-- Quoted names preserve boundaries, including mode names with separators.
-- Export keys use mode/view only; roster keys retain metadata for its UI.
function Contracts.focus_key(focus: Focus, full: boolean?): string
	local parts = { if focus.mode ~= nil then string.format("%q", focus.mode) else "null" }
	table.insert(parts, if focus.view == nil then "all" else "view")
	for _, name in focus.view or {} do table.insert(parts, string.format("%q", name)) end
	if full then
		table.insert(parts, "meta")
		table.insert(parts, "mapped")
		for _, name in focus.mapped or {} do table.insert(parts, string.format("%q", name)) end
		table.insert(parts, string.format("%q", focus.how or ""))
		table.insert(parts, string.format("%q", focus.by or ""))
		table.insert(parts, tostring(focus.at))
		table.insert(parts, if focus.direct ~= nil then "direct" else "no-direct")
		for _, name in focus.direct or {} do table.insert(parts, string.format("%q", name)) end
		table.insert(parts, "unknown")
		for _, name in focus.unknown or {} do table.insert(parts, string.format("%q", name)) end
		table.insert(parts, if focus.known_present then "known-list" else "no-known-list")
		table.insert(parts, "source:" .. (focus.source or "") .. ":" .. (focus.blocked or ""))
		for _, mode in focus.known or {} do table.insert(parts, string.format("%q", mode)) end
		table.insert(parts, "looks")
		local names = {}
		for name in focus.looks or {} do table.insert(names, name) end
		table.sort(names)
		for _, name in names do
			local look = (focus.looks :: any)[name]
			table.insert(parts, string.format("%q:%q:%q", name, look.symbol or "", look.tint or ""))
		end
	end
	return table.concat(parts, "|")
end

-- kv keys --------------------------------------------------------------------

Contracts.window_name = require("./move_panes").window_name

-- The agent list a roster block shows. Writer: the roster's home window (the
-- window whose sessions hold the roster pane).
function Contracts.list_key(roster_pane: number): string
	return "roster_v2:" .. tostring(roster_pane)
end

-- The rewind page's turns (lib/rewind_page.luau) the window read for one
-- roster's open page, in lib/store.luau. One key per roster: each read
-- replaces the last.
function Contracts.rewind_key(roster_pane: number): string
	return "rewind_v2:" .. tostring(roster_pane)
end

-- The action a home window sends a roster block (`cx.session:event`) when
-- its list or its acks changed: the block looks at its keys at once.
Contracts.WAKE_ACT = "simul-wake"
-- The window half tells a roster what became of the omp screen over it
-- (lib/omp_card.luau `mark`). Not input either.
Contracts.OMP_CARD_ACT = "omp-card"

-- A roster block's outbox of actions. Writer: that block (`Kv.set`). The
-- window that served it deletes it (`Kv.set`) once the roster closed: its
-- list (`list_key`) is still that window's or gone (window.luau
-- `wind_down`). It never deletes it while another window's list says that
-- window serves the roster now.
function Contracts.out_key(roster_pane: number): string
	return "roster_out_v2:" .. tostring(roster_pane)
end

-- The home window's answers to that outbox: acks, dispatch records, receipts,
-- full texts. Writer: the roster's home window.
function Contracts.ack_key(roster_pane: number): string
	return "roster_ack_v2:" .. tostring(roster_pane)
end

-- The answers of another window to the records of that outbox that name one of
-- its agents (`Action.window`; see `all_windows`). Writer: that window.
function Contracts.window_ack_key(roster_pane: number, window: string): string
	return "roster_ack_v2:" .. tostring(roster_pane) .. ":" .. window
end

-- `Action.window` of an answer that the block itself gives to omp
-- (lib/questions.luau): no window has this name, so none takes the record,
-- and its ack comes from memory, not from a key.
Contracts.HOST_WINDOW = "@host"

-- A window's whole agent list, for the rosters of the other windows (the
-- `all_windows` setting). Writer: that window, and only while the setting is on.
function Contracts.win_list_key(window_key: string?): string
	return "roster_winlist_v2:" .. Contracts.window_name(window_key)
end

-- The key `tern --window` takes for a window's name in keys and notes.
function Contracts.window_arg(name: string): string
	return if name == "main" then "" else name
end

-- A window's summary for the other-window note. Writer: that window.
function Contracts.win_key(window_key: string?): string
	return "roster_win_v2:" .. Contracts.window_name(window_key)
end

-- What a window remembers of its Tern sessions' projects (lib/places.luau), so
-- a session whose last pane closed keeps its card. Writer: that window.
function Contracts.places_key(window_key: string?): string
	return "places_v1:" .. Contracts.window_name(window_key)
end

-- The new-agent form's messages that wait for a resumed omp's composer
-- (lib/actions.luau `fills`): `{ [pane]: { text, at } }` as JSON, a file in
-- the plugin's data folder (a message can be long, and kv.json is rewritten
-- whole), so a reload keeps them. Writer: that window.
function Contracts.fills_file(window_key: string?): string
	return "resume_fills_v1-" .. (string.gsub(Contracts.window_name(window_key), "[^%w_-]", "_")) .. ".json"
end

-- The runs a window started (lib/runs.luau): `{ rev, at, runs: { Run } }`.
-- Writer: that window. The rosters read every window's (lib/run_layer.luau).
function Contracts.runs_key(window_key: string?): string
	return "runs_v1:" .. Contracts.window_name(window_key)
end
-- Your own commands by folder, `{ [cwd]: { { label, cmd } } }`: every window
-- writes it (`Kv.shared`). Your pins by folder, `{ [cwd]: { key } }` in
-- your order: the windows write it (`Kv.shared`), also after a folder move.
Contracts.RUN_CMDS_KEY = "run_cmds_v1"
Contracts.RUN_PINS_KEY = "run_pins_v1"
-- One run (lib/runs.luau): a shell pane in the deck, running `cmd` in `cwd`.
-- `status`: starting, running, done, failed (`code`), stopped. `prev`: the
-- pane's last command before this run; `seen`: it showed `running`.
export type Run = {
	id: string, cwd: string, key: string, label: string, cmd: string, pane: number,
	started: number, status: string, code: number?, ended: number?, url: string?,
	parked: boolean?, seen: boolean?, prev: string?, stopping: boolean?, shown: boolean?,
}

-- The window keys a home window probes for summaries (no key listing exists).
Contracts.WINDOW_NAMES = { "main", "2", "3", "4", "5", "6", "7", "8", "9" }

-- A window's local omp panes and their folders, by pane. The host half takes
-- the union (host.luau `omp_panes`). Writer: that window. Window halves before
-- these keys wrote one map for all windows, `omp` (and `omp_files`): still read.
function Contracts.omp_key(window_key: string?): string
	return "omp_v1:" .. Contracts.window_name(window_key)
end

-- The session file Tern's agent list names for each local omp pane of a window,
-- by pane. Writer: that window. Only a hint: when it changes, the host half
-- runs `tern inspect` at once.
function Contracts.omp_files_key(window_key: string?): string
	return "omp_files_v1:" .. Contracts.window_name(window_key)
end
Contracts.OMP_FILES_KEY = "omp_files"

-- Transcript facts per pane. Writer: the host half.
Contracts.TURNS_KEY = "turns_v2"
Contracts.LINKS_KEY = "links_v1" -- open messages by sender, turn rows, released workers' sessions (Links.released_sessions); host is the only writer
Contracts.CREW_WOKE_KEY = "crew_woke_v1" -- crew snooze group id -> when a member woke with it (simul.woke_mark); windows write it
Contracts.CLASSIFIER_KEY = "classifier_v1" -- the classifier's last failure (ClassifierFailure); host is the only writer, deleted after an answer
Contracts.CLASSIFY_STATS_KEY = "classifier_stats_v1" -- the classifier's last calls (ClassifyStats); host is the only writer
Contracts.CLASSIFY_STATS_N = 20

-- A ClassifyStats from a kv value, or nil when it is none.
function Contracts.read_classify_stats(raw: any): ClassifyStats?
	if type(raw) ~= "table" or type(raw.model) ~= "string" or type(raw.calls) ~= "table" then
		return nil
	end
	local calls: { ClassifyCall } = {}
	for _, c in raw.calls do
		if type(c) == "table" and type(c.ms) == "number" and type(c.ok) == "boolean" then
			table.insert(calls, { ms = c.ms, out = if type(c.out) == "number" then c.out else nil, ok = c.ok })
		end
	end
	while #calls > Contracts.CLASSIFY_STATS_N do
		table.remove(calls, 1)
	end
	return { model = raw.model, calls = calls }
end

-- The stats after one more call with `model`: the call joins the list of the
-- same model, the oldest goes past CLASSIFY_STATS_N; another model starts anew.
function Contracts.classify_stats_after(prev: ClassifyStats?, model: string, call: ClassifyCall): ClassifyStats
	local calls: { ClassifyCall } = {}
	if prev ~= nil and prev.model == model then
		for _, c in prev.calls do
			table.insert(calls, c)
		end
	end
	table.insert(calls, call)
	while #calls > Contracts.CLASSIFY_STATS_N do
		table.remove(calls, 1)
	end
	return { model = model, calls = calls }
end

-- A ClassifierFailure from a kv value, or nil when it is none.
function Contracts.read_classifier(raw: any): ClassifierFailure?
	if type(raw) ~= "table" or type(raw.kind) ~= "string" or type(raw.why) ~= "string" or type(raw.at) ~= "number" then
		return nil
	end
	return {
		kind = string.sub(raw.kind, 1, 16),
		why = string.sub(raw.why, 1, 160),
		at = raw.at,
		model = if type(raw.model) == "string" then raw.model else nil,
		pause_until = if type(raw.pause_until) == "number" then raw.pause_until else nil,
		recheck = if raw.recheck == true then true else nil,
	}
end

-- What kv `classifier_v1` holds after a classifier call, from what it held
-- (`prev`): returns the value and whether to write it. `kind` nil is an
-- answer: the failure is cleared. `skipped` is the classifier's rest after an
-- earlier failure (omp was not asked): it records nothing, so the failure
-- that set the pause keeps its text and its time. Any other kind is a
-- failure; `at` (when this failure began) stays when the same kind, text and
-- model failed before. `pause_until` is the end of the rest that
-- this failure started (lib/gateway.luau), nil when it started none (a timeout
-- before the last of its row, a refused request or model, a bad answer): it is stored as given, so a
-- failure that comes back after a pause ended and starts a new one replaces
-- the old end. `recheck` marks the failure of the second request that a
-- merged pick asks for: the first answer stood, so no turn was left to the
-- phrase rules by it.
function Contracts.classifier_after(prev: ClassifierFailure?, model: string, kind: string?, why: string?, now: number, pause_until: number?, recheck: boolean?): (ClassifierFailure?, boolean)
	if kind == "skipped" then
		return prev, false
	end
	if kind == nil or why == nil then
		return nil, prev ~= nil
	end
	why = string.sub(why, 1, 160)
	local began = now
	local again = if recheck == true then true else nil
	if prev ~= nil and prev.kind == kind and prev.why == why then
		if prev.model == model and prev.pause_until == pause_until and prev.recheck == again then
			return prev, false
		end
		began = prev.at
	end
	return { kind = kind, why = why, model = model, at = began, pause_until = pause_until, recheck = again }, true
end
-- Leave crew and join crew, one key per child session (`report_key`): only a
-- tap writes it, one session's row, so two windows never write one value. A
-- session with no key of its own takes the choice of the nearest session it
-- continues (`choice`).
function Contracts.report_key(session: string): string
	return "reports_v1." .. session
end

-- Small liveness memo only; one writer: the host feed reader.
Contracts.FEED_PIDS_KEY = "feed_pids_v1"

-- Large values live in lib/store's A/B files. These names identify values;
-- only the separate pointer key is written to kv after migration.
Contracts.PAST_KEY = "past"
Contracts.VERSIONS_KEY = "versions"
Contracts.MERGED_KEY = "merged_rosters_v1"
Contracts.STORE_SCHEMA = 1
export type StorePointer = { file: string, rev: number }
function Contracts.store_key(value_key: string): string
	return "store_v1:" .. value_key
end

-- Tern may flatten `omp.turn.usage` into the assistant's text. Match only
-- omp's final line: `[duration · ]N tok[ · $cost] this turn`.
function Contracts.without_omp_turn_usage(text: string): string
	-- The plain find first: the pattern is slow on a long text without the line.
	if string.find(text, " this turn", 1, true) == nil then
		return text
	end
	local stop = string.find(text, " this turn[ \t\r\n]*$")
	if stop == nil then
		return text
	end
	local start = stop
	while start > 1 and string.byte(text, start - 1) ~= 10 do
		start -= 1
	end
	local line = string.sub(text, start, stop - 1)
	local usage = string.match(line, "^%d+%.?%d*[dhms]%d*[hms]? · (.+)$") or line
	if string.match(usage, "^%d+%.?%d*[KMB]? tok$") == nil
		and string.match(usage, "^%d+%.?%d*[KMB]? tok · <?%$%d+%.%d%d$") == nil then
		return text
	end
	local last = math.max(0, start - 2)
	if last > 0 and string.byte(text, last) == 13 then
		last -= 1
	end
	return string.sub(text, 1, last)
end

-- The open roster panes (kept from 0.13): `{ panes, excess }`, the served ones
-- and those past LIMIT.roster_blocks. Writer: the block (host VM).
Contracts.BLOCKS_KEY = "roster_blocks"

-- The roster panes a window saw close (`pane_closed`), so the block drops them
-- from `roster_blocks` also when `tern.pane.list()` never listed them
-- (lib/registry.luau): `{ schema, panes = { { pane, at } } }`, `at` in
-- `os.time()`. Writer: that window.
function Contracts.closed_key(window_key: string?): string
	return "roster_closed_v1:" .. Contracts.window_name(window_key)
end

-- The roster's last reload of Simul for a window half that stopped
-- (`Model.revive_next`): `{ schema, at, list_at, tries }`, the time of the
-- reload, of the list that had stopped, and the reloads in that stale spell.
-- Writer: the block (host VM).
Contracts.REVIVE_KEY = "revive_v1"
export type Revive = { at: number, list_at: number, tries: number }

-- The idle lane's closed sessions and every listed omp pane's session
-- (lib/recent_closed.luau `value`): `{ schema, rev, seq, rows, live }`.
-- Writer: the primary host VM.
Contracts.RECENT_CLOSED_KEY = "recent_closed_v1"
-- What you did with that line in any Simul pane (RecentClosed.mark): the
-- highest row id an open fold drew, and the highest one Clear took away; each
-- only grows. Writers: the rosters (`Kv.shared`); the host prunes by cleared.
Contracts.RECENT_CLOSED_SEEN_KEY = "recent_closed_seen_v1"
Contracts.RECENT_CLOSED_CLEARED_KEY = "recent_closed_cleared_v1"
-- The ids above each of those marks that are seen or cleared too
-- (RecentClosed.mark_rows).
Contracts.RECENT_CLOSED_SEEN_IDS_KEY = "recent_closed_seen_ids_v1"
Contracts.RECENT_CLOSED_CLEARED_IDS_KEY = "recent_closed_cleared_ids_v1"
-- When a window's script closed each pane of a closed window, by the pane's id
-- as text (window.luau `background_done`, read for RecentClosed.merge, and by
-- the host half, which keeps no old row of such a pane).
Contracts.BACKGROUND_CLOSED_KEY = "background_closed_v1"

-- The layer choices of the Simul pane where you last changed one
-- (lib/layer_choices.luau), in the shape a roster saves them; a new pane
-- starts with them. Writers: the rosters (`Kv.shared`).
Contracts.LAYER_CHOICES_KEY = "layer_choices_v1"

-- A window half's paused hooks, as Tern's `budget` events told it (a block
-- hears no such event): `{ schema, gen, hook, paused_until, at }`, the hook
-- that holds off a reload longest (`Model.revive_hold`) and when its pause
-- began and ends (`os.time()`). The window writes only when the hold grows,
-- never on a resume.
function Contracts.pause_key(window_key: string?): string
	return "roster_pause_v1:" .. Contracts.window_name(window_key)
end
export type Pause = { gen: string, hook: string, paused_until: number, at: number }

-- The jump link -----------------------------------------------------------------

-- A block cannot move a window's view, so the roster jumps by opening this link
-- (`cx:open`): Tern hands it to the `tern.route.link` of the window whose tap
-- or key it is, and that window shows the agent (lib/jump.luau, which has
-- another way for the phone). Opened without one, it goes to every window that
-- shows the roster's pane. `session` is the agent's Tern session when the list
-- knows it.
function Contracts.jump_url(pane: number, session: number?): string
	local url = "simul:jump?pane=" .. tostring(pane)
	if session ~= nil then
		url ..= "&session=" .. tostring(session)
	end
	return url
end

-- The pane and the session a jump link names; nil for any other URL.
function Contracts.parse_jump(url: string): (number?, number?)
	local pane = string.match(url, "^simul:jump%?pane=(%d+)")
	if pane == nil then
		return nil, nil
	end
	local session = string.match(url, "&session=(%d+)")
	return tonumber(pane), if session ~= nil then tonumber(session) else nil
end

-- A phone showing every window gets these hints too. Tern drops an
-- unclaimed tern- link instead of asking the system to open it.
function Contracts.act_url(roster_pane: number, remote: boolean?): string
	local url = "tern-simul:act?roster=" .. tostring(roster_pane)
	return if remote then url .. "&remote=1" else url
end

-- The roster pane and whether this hint is for another window's agent.
function Contracts.parse_act(url: string): (number?, boolean)
	local pane = string.match(url, "^tern%-simul:act%?roster=(%d+)$")
	if pane ~= nil then return tonumber(pane), false end
	pane = string.match(url, "^tern%-simul:act%?roster=(%d+)&remote=1$")
	if pane ~= nil then return tonumber(pane), true end
	-- The window can reload before the block on a package change.
	pane = string.match(url, "^simul:act%?roster=(%d+)$")
	return if pane ~= nil then tonumber(pane) else nil, false
end

-- Limits ---------------------------------------------------------------------

-- Characters unless the name says bytes or records.
Contracts.LIMIT = {
	title = 120,
	tag = 16,
	project = 40,
	context_total = 12, -- the context window as omp writes it ("1M")
	text = 600, -- a card's last message
	-- Why a turn failed, as its open card says it (lib/failure.luau); omp's
	-- own text of it in the feed (FEED.md `turn.last.error`) is cut at
	-- `failure_raw`.
	failure = 400,
	failure_raw = 2000,
	need = 160, -- the classifier's quote on a card
	prediction = 600, -- omp's predicted next message (its composer's ghost text)
	-- omp's guesses at your next message (FEED.md §4.15): how many, and one's
	-- characters (omp drops a line over 500 UTF-16 units).
	guesses = 4,
	guess = 500,
	-- A prompt a rewind gave back to omp's composer (lib/rewound.luau), which
	-- the card's field mirrors; a longer one stays in the pane alone.
	rewound = 16000,
	step = 120, -- the current to-do task
	tool = 120, -- a tool call's target
	todo_items = 30, -- the to-do list of the open card only
	todo_text = 120,
	tools = 8, -- last tool calls of the open card only
	tool_full = 600, -- a tool call's whole input, shown when its line is tapped
	edit_files = 50, -- the files one edit call is read to name
	say = 400, -- omp's newest text of the current turn, on the open card
	subagents = 8, -- subagent rows the open card draws; the counts take all of them
	-- The open working card's stream (lib/v_stream.luau): the current turn's
	-- items, newest kept; an omp message, a thought's text, a call's output
	-- tail; the prompt that began the turn; omp's background jobs.
	stream_items = 60,
	stream_text = 2000,
	stream_think = 1200,
	stream_title = 120,
	call_out = 600,
	prompt = 2000,
	answered = 8, -- the fields of the user's newest `ask` answer (the prompt bubble; Stream.answers)
	answer_text = 600, -- one such field's answer; its question takes LIMIT.question
	jobs = 12,
	question = 600, -- a dialog's question; also an answer of your own (the card's field, omp's field)
	-- omp's console (C.Live.screen): its last lines, and one line's characters.
	console_lines = 12,
	console_line = 160,
	-- omp's approval of a tool call (lib/ask.luau `read_approval`): the call's
	-- text on the open card; a longer one is approved in its pane. And the
	-- lines a closed card shows, which takes no answer to a longer one.
	approval = 6000,
	approval_closed = 4,
	-- ms a call must show before it takes an answer, as in omp: a tap or key
	-- meant for the call before it goes nowhere.
	approval_arm_ms = 500,
	pills = 4, -- the pills omp shows on a folded choice (its PILL_LIMIT)
	options = 8, -- a dialog's options on a card (the list drops the rest: Live.more)
	field_options = 20, -- a form field's options on a card, which no number key picks (FormField.more)
	fields = 40, -- a form's fields on a card (the list drops the rest: Live.more)
	option = 80,
	answers = 8, -- a dialog review's rows
	answer = 200, -- one review row's answer, or a question's name
	full_text = 65536, -- bytes: the open card's whole message
	posts = 8, -- of each kind (a message's text, an `out://` write): the posts of a turn an asking card shows above the text it asked with (the newest kept)
	out_records = 20,
	out_bytes = 8192,
	-- The room a pick that waited on a dialog keeps free in the outbox beside
	-- its agent's identity before it goes (lib/after_dialog.luau): the rest
	-- of a command's or a model-cycle chord's record is a few hundred bytes.
	after_dialog_bytes = 1024,
	-- A send's or a start's text: one that would pass out_bytes goes beside
	-- the outbox in a file (lib/spill.luau).
	send_bytes = 1048576,
	ack_records = 40,
	ack_bytes = 32768, -- plus one full text while it waits to be consumed
	turns_bytes = 4194304, -- includes bounded schema-1 feed payloads
	store_bytes = 8388608, -- envelope cap, also for the merged window lists
	-- What a finished turn's replies keep for the phrase rules: the end of a
	-- turn's first reply, the end of each later one; at most `rule_sentences`
	-- sentences of them. The feed sends `reply_tail` of every reply, so the
	-- open card can show a later reply whole.
	reply_tail = 6000,
	reply_later = 1500,
	rule_sentences = 60,
	-- A turn's complete replies before the one that ended it (a rule check, an
	-- advisor or a background job made omp go on): the first one and the
	-- newest after it. The feed sends the end of each (reply_tail).
	replies = 4,
	after_kinds = 4, -- what came between two replies, as omp's kinds of hidden message
	-- Another agent's messages that omp took into a running turn as steers
	-- (TurnFacts.steers), the newest kept.
	steers = 16,
	-- The classifier (Contracts.CLASSIFY): the turn's visible text it reads,
	-- the end kept when longer, and the requests a reason keeps.
	classify_text = 20000,
	classify_tries = 3, -- reads of one turn the classifier did not answer (TIME.classify_retry_s apart)
	requests = 6,
	request_options = 8, -- the options a request keeps (Contracts.request_options)
	request_option = 120, -- one such option's words
	after_kind = 40, -- one such kind (omp's `customType`)
	quick = 4, -- quick actions with a key: ⌃1..⌃4 send the first four a card shows
	actions = 40, -- quick actions in the settings
	action_label = 24, -- a quick action's button text
	action_prompt = 600, -- what a quick action sends
	actions_bytes = 6144, -- the quick actions encoded: a save goes through the outbox (out_bytes)
	logos = 64, -- projects with a logo path in the settings
	marks = 64, -- projects in each project settings map
	project_key = 1024, -- bytes in a canonical project name in the settings
	display_name = 80, -- Unicode code points in a project display name
	logo_path = LogoImage.PATH_BYTES,
	roster_blocks = 2, -- one per window; a third block shows `One Simul per window`
	past = 10, -- past sessions per project directory: the last closed one and the nine before it
	past_head = 4096, -- bytes read from the start of a session file for its title (omp's picker reads as many)
	past_bytes = 49152, -- the host's `past` value in its store file (lib/store.luau), encoded
	-- A session explorer's summaries (lib/past.luau SUMMARY_SCRIPT), per session file:
	summary_tail = 262144, -- bytes read from the end (the last reply and the end time)
	summary_tail_max = 4194304, -- the longest tail read, when a shorter one holds no reply
	summary_text = 16384, -- bytes of the first prompt and of the last reply
	summary_scan = 134217728, -- a larger file gets no turn count and no file list (no whole-file scan)
	summary_files = 40, -- files edited or written, listed
	summary_keep = 40, -- summaries kept in memory beyond the ones an open explorer shows
	places = 32, -- Tern sessions whose project a window remembers and lists
	place_path = 1024, -- bytes: a session project's directory
	revive_tries = 3, -- reloads of the plugin for one stale list (Model.revive_next)
	folded = 64, -- folded project cards a roster remembers
	background = 20, -- agents in the sessions of closed windows that a list carries
}

-- Times ----------------------------------------------------------------------

Contracts.TIME = {
	-- The list (`list_key`) is stored only when it changes (its rev grows);
	-- the window's summary (`win_key`) carries the beat, and a reader takes the
	-- newer `at` of the two (`Model.beat`).
	heartbeat_s = 10, -- the summary is rewritten at least this often
	list_stale_s = 30, -- a list with no newer beat shows `not updating` and turns actions off
	summary_stale_s = 60, -- an older summary drops out of the other-window note
	write_min_ms = 1000, -- at most one list write per second, except after an act of yours and for a roster that just opened
	action_expiry_s = 600,
	remote_making_s = 120, -- how long another window has to finish an action after its first `making` ack
	receipt_poll_ms = 500,
	receipt_early_ms = 350, -- one look after a send: the feed writer batches changes for 250 ms
	settle_ms = 1000, -- a held text with no fresh feed waits this long at omp's prompt (roster.luau `send_stopped`)
	feed_again_ms = 200, -- and reads a feed that says the turn still runs again after this
	leave_ms = 200, -- the closed new-agent form slides down within this (new-agent.css `ar-a0`, 180 ms)
	open_ms = 260, -- the opened new-agent form rises over the roster within this (new-agent.css `ar-a3`, 260 ms)
	receipt_timeout_s = 60, -- then `delivery not confirmed`
	stop_wait_s = 30, -- "interrupt and send": a turn still running this long after the interrupt did not stop
	receipt_last = 12, -- transcript messages read for a full text (act `text`)
	-- A failed read of the open card's whole message goes out again after
	-- each of these, then the card says the message is unavailable. The
	-- window reads omp's chat, which holds no reply yet while omp loads a
	-- resumed session (a 92 MB session, 2026-12-02).
	full_retry_s = { 2, 5, 10 },
	-- The classifier's request to its omp child (lib/gateway.luau), which
	-- needs no omp start since 0.297.0. A timeout leaves that turn to the
	-- phrase rules; Gateway.TIMEOUTS of them in a row rest the classifier.
	classify_omp_s = 14,
	-- A turn the classifier did not answer keeps the phrase rules' reason and is
	-- read again after this, past the classifier's rest after a failure
	-- (Gateway.PAUSE_S, 600 s); sooner once another turn gets an answer.
	classify_retry_s = 660,
	-- A working agent's newest text goes to the classifier as a possible
	-- mid-turn request once the agent wrote nothing newer for this long: an
	-- agent often reads or edits on after it asks (host.luau Classify.settle_mid).
	midturn_quiet_s = 15,
	-- Such a read that got no answer is read again after this
	-- (LIMIT.classify_tries reads in all): the request is urgent.
	midturn_retry_s = 30,
	progress_first_bytes = TranscriptReader.FIRST_BYTES, -- first read of a transcript
	progress_line_bytes = TranscriptReader.LINE_BYTES,
	progress_out_bytes = TranscriptReader.OUT_BYTES,
	progress_process_s = 2,
	past_s = 600, -- the past sessions are looked at again at least this often (and on each change trigger)
	past_claim_s = 60, -- a session being resumed stays off its card's last line this long, unless a look sees it run first
	resume_wait_s = 30, -- a resumed session whose agent is not listed by then gives its line back
	places_s = 5, -- the window looks at its Tern sessions' projects at most this often
	answer_wait_s = 15, -- an answered dialog's card waits this long for the list to show the next question or step
	-- An open card whose agent leaves its lane within this of one of
	-- Simul's own acts on it (Contracts.MOVING_ACTS) hands on to the nearest
	-- card of that lane; a later move, or one with no act, takes the card
	-- along (roster.luau `repair`, lib/own_moves.luau). A jump to the
	-- agent's pane counts until your next tap or key, at most own_jump_ms.
	own_move_ms = 60000,
	own_jump_ms = 600000,
	way_back_s = 1800, -- a message in a pane you opened on the phone brings you back to Simul this long (lib/way_back.luau)
	ask_text_s = 2, -- an ask call the host read is the dialog the list shows when the waiting began within this of the call
	-- A window half that stopped: Tern drops one whose load runs past its
	-- budget and loads it again only at the next reload (Model.revive_next).
	-- A reload on a busy Mac makes the next load trip too, and every reload
	-- restarts every plugin (the user's log, 2026-11-05: 12 of 12 reloads came
	-- from revives, each followed by 3 failed loads), so the first waits past
	-- the relay's 120 s takeover (simul.TAKEOVER_MS) and the next ones wait long.
	revive_after_s = 150, -- a list this old, from a window that stopped writing it
	revive_watch_s = 10, -- and seen stale this long, without a gap, by this host run
	revive_gap_s = 600, -- between two reloads of the plugin (a reload that did not bring the list back most likely failed its load); four times as long for each further one in a stale spell
	pause_grace_s = 30, -- after a paused hook of the home window resumes, no reload for this long (Model.revive_hold)
}

-- Resolved by omp for its current model and settings, never by Simul.
export type ContextThresholds = { warn: number, bad: number }

function Contracts.read_context_thresholds(raw: any): ContextThresholds?
	if type(raw) ~= "table" then return nil end
	local warn, bad = raw.warn, raw.bad
	if type(warn) ~= "number" or type(bad) ~= "number"
		or not (warn >= 0 and warn <= bad and bad <= 1) then return nil end
	return { warn = warn, bad = bad }
end

-- The classifier ---------------------------------------------------------------

-- One chat-model call per finished turn copies out each request the agent's
-- text makes of the user and gives it one of the REQUEST_KINDS. Measured
-- 2026-11-08 on 400 turns of the user's sessions against two other models (verb
-- study, tests 4 to 10): with this exact prompt (the plugin's own
-- Reasons.classify_prompt), GLM 5.3 agreed at a mean kappa of 0.785 over the
-- kinds and 0.897 on whether the turn asks anything (0.44 for omp's judge
-- alone on the whole turn). GLM 5.3 Flash costs a seventh as much but varied
-- from run to run (needs-you kappa 0.897, 0.850, 0.843 for one prompt), and
-- its no-request turns held a request another model marked as required in 3
-- of 4 runs; GLM 5.3 had none that both others marked in 3 runs. The
-- auto-dismiss evidence is in WModel.auto_dismissals. The texts below are the
-- measured ones; change them only with a new measurement. The `answer` field
-- (0.96.0) came later and was checked only on a handful of turns (CHANGELOG,
-- Changes in 0.96.0): the study found that the kinds cannot tell a permission
-- from a choice, so the quick-reply row treats a missing or unsure one as
-- yes or no. 0.128.0 added `several`, `options`, `recommended` and two rules
-- (a request asked again is one entry; an option keeps its limits),
-- measured against the old prompt on 100 turns, two runs against three
-- (CHANGELOG, Changes in 0.128.0): turn-level agreement stayed within the old
-- prompt's own run-to-run spread. The prompt is
-- assembled as:
--   head, "\n\n", schema, "\n\n", rules, "\n\nCategories for \"what the user must do\":\n",
--   the numbered kinds ("N. Name — definition Excludes: excludes"), "\n0. none of these",
--   "\n\n", opening_head, "\n<<<\n", the prompt that started the turn, "\n>>>\n\n",
--   blocks_head, then each visible text block as "[after LABEL]\n<<<\nTEXT\n>>>",
--   joined by "\n" (LABEL from AFTER, or a hidden message's kind).
Contracts.CLASSIFY = {
	-- The user's setting (`classify_model`) overrides it: any omp role or
	-- model selector (Contracts.read_model). The default is omp's `smol`
	-- role (0.126.0), so the plugin names no model of its own; the
	-- measurement above was made with GLM 5.3.
	model = "@smol",
	reasoning = "low", -- unless the selector ends with a level (Reasons.model_effort)
	max_tokens = 4000,
	head = "You read one turn of work between the user and an AI coding agent. A turn runs from the message that started it to the point where the agent stopped and waited for the user. You see the agent's visible text in order; each block says what came just before it.\n\nFind every request that the agent's text makes of the user.",
	schema = 'Return only JSON, no prose:\n{"requests": [{"quote": "<the shortest exact span of the agent\'s text that holds this request, copied character for character>",\n               "need": "<what the user must do, 4-12 plain words, starting with a verb>",\n               "category": <the number of the one category below that fits this request best>,\n               "required": <true if the agent cannot go on without it; false if it is optional, a suggestion, or a next step after finished work>,\n               "only_user": <true if only the user can do it (their decision, their account, their device, a physical step); false if the agent could do it itself>,\n               "answer": "<yes_no if a plain yes or no answers it; choice if the user must pick one of two or more options the agent names; several if the user may pick any number of items the agent lists; open if the user must write the answer in their own words>",\n               "options": ["<for choice or several only: each option the agent names, in the agent\'s order, 1-8 words; start with the agent\'s own label for it (A, 1, Option 2) when it has one>"],\n               "recommended": "<the option the agent recommends, copied from options; for yes_no: yes or no; empty when the agent recommends nothing>"}],\n "waits": [{"quote": "<exact span>", "on": "<who or what the agent waits for, other than the user, 2-6 words>"}]}',
	rules = 'Rules:\n- Write each need in your own plain words. Give each request the number of the one category below that fits it best.\n- A request is anything the agent asks of the user: to do, decide, choose, give, check, test, permit or answer something. An offer ("say go and I will") is a request with "required": false.\n- One entry for each separate request. Two requests in one sentence are two entries. The same request asked again (for example in a closing summary) is one entry.\n- No request: "requests": []. Nothing awaited from others: "waits": [].\n- Copy each quote exactly. Do not fix typos, shorten words or join separate sentences.\n- Keep every limit the agent puts on an option (only, except, at most, first) in its words.',
	opening_head = "THE MESSAGE THAT STARTED THE TURN (from %s; context only, find no requests in it):", -- %s: "the user or the system", or "another agent"
	blocks_head = "THE AGENT'S VISIBLE TEXT:",
	-- The second message after a merged pick (Reasons.merged_pick): %s the
	-- pick's quote, the item labels ("1, 2, 4"), the quote again. Asked once
	-- per turn; on the 2026-11-16 turn (GLM 5.3) it split the items in 20
	-- runs of 20, where the first prompt alone split them in 15 of 20.
	recheck = 'Your answer makes "%s" a pick between the listed items. Items %s of that list ask their own questions. Give each of those questions its own entry, keep "%s" as one entry, and return the whole JSON again.',
	WHO = { user = "the user or the system", agent = "another agent" }, -- the opening's sender
	AFTER = {
		opening = "the message that started the turn",
		tools = "tool results",
		answer = "the user's answer in a dialog",
		own = "its own earlier text",
		hidden = "a hidden system message to the agent",
	},
}

-- The kinds of request, in the prompt's order (category N is the Nth entry).
-- `group` is what the request costs the user, as the card shows it.
-- `blocks`: the share of requests of the kind that the agent could not go on
-- without (study, 1,027 requests in 400 turns), for the queue order.
Contracts.REQUEST_KINDS = {
	{ id = "decide", name = "Decide", group = "decide", blocks = 0.37,
		definition = 'Give consent to one action that the agent proposes, choose between courses of action, or answer an open question about what to do next. This includes offers ("Do you want me to…?", "I can…"), a plan to approve, and a confirmation before an action.',
		excludes = "A judgment about a fact or a result, or confirming completion, is Provide information or Check or test. Actual sign-in or credential entry is Authenticate. Setting a value that has already been specified is Make changes." },
	{ id = "inform", name = "Provide information", group = "tell", blocks = 0.44,
		definition = "Tell the agent a fact, preference, clarification, status, result, location, or explanation; supply requested text, files, identifiers, or output.",
		excludes = "A preference requested as a decision is Decide; an approval is Decide. Sending or posting to someone other than the agent is Contact others. Entering credentials into a sign-in flow is Authenticate." },
	{ id = "check", name = "Check or test", group = "step", blocks = 0.07,
		definition = "Inspect, review, compare, monitor, measure, diagnose, or test something to establish its state, behavior, quality, or risks, including running checks or reading their results.",
		excludes = "Reporting an already known result is Provide information. A click, command, or restart whose stated purpose is testing belongs here; one that performs an operational change without a verification purpose belongs in another action category." },
	{ id = "sign_in", name = "Authenticate", group = "sign_in", blocks = 0.65,
		definition = "Sign in, unlock a device or account, or complete an authentication step such as entering a password, passkey, or verification code.",
		excludes = "Approving an access or trust prompt is Decide. Creating, rotating, storing, or configuring credentials is Make changes; supplying ordinary non-authentication information is Provide information." },
	{ id = "run", name = "Run commands", group = "step", blocks = 0.17,
		definition = "Execute a specified terminal command, script, or command sequence to perform an operational task.",
		excludes = "Commands explicitly requested to test, inspect, or diagnose are Check or test. Commands used as part of signing in are Authenticate. Installing, configuring, or changing something without a specified command is Make changes." },
	{ id = "change", name = "Make changes", group = "step", blocks = 0.06,
		definition = "Create, edit, install, configure, remove, restore, publish, or otherwise manage code, files, accounts, credentials, settings, infrastructure, work records, or resources.",
		excludes = "Executing a specified command is Run commands unless its purpose is checking or authentication. Selecting what change to make is Decide. Simple navigation or process control without a persistent change is Use interface; posting a message or asking another person is Contact others." },
	{ id = "use", name = "Use interface", group = "step", blocks = 0.12,
		definition = "Operate an application or device by opening, closing, clicking, tapping, typing, navigating, starting, stopping, restarting, or using a shortcut, when no more specific purpose takes precedence.",
		excludes = "Interaction for verification is Check or test; signing in is Authenticate; approving a prompt is Decide. Persistent configuration, installation, and other substantive changes are Make changes." },
	{ id = "contact", name = "Contact others", group = "step", blocks = 0.11,
		definition = "Ask, notify, report to, delegate to, or send or post a message, document, request, or feedback to a person or external audience.",
		excludes = "Information sent back to the agent is Provide information. Creating or updating a work item without a communication request is Make changes; deciding whether or where to send something is Decide." },
	{ id = "wait", name = "Wait or refrain", group = "wait", blocks = 0.16,
		definition = "Wait for a time, event, or process; remain available; keep a current state; or avoid an action or practice.",
		excludes = "Actively monitoring for a result is Check or test. Actively stopping a process is Use interface or Run commands. A request to change a persistent setting or resource is Make changes." },
}

-- The card's groups, in the order a card picks its main request: the first
-- request (in the agent's order) of the earliest group in this list.
-- Decide, tell and sign in held 75 % of the blocking requests (43 % of all).
Contracts.REQUEST_GROUPS = { "decide", "tell", "sign_in", "step", "wait" }
-- The card's words for the groups (`step` shows as "do"; `do` is a Luau keyword).
-- Classifier states: lowercase (kit C9 exception).
Contracts.GROUP_LABEL = { decide = "decide", tell = "tell", sign_in = "sign in", step = "do", wait = "wait" }

-- A classifier's `answer` word, or nil for anything else.
function Contracts.request_answer(v: any): RequestAnswer?
	return if v == "yes_no" or v == "choice" or v == "open" or v == "several" then v :: RequestAnswer else nil
end

-- `text` with each Markdown link `[label](target)` on one line as its label.
-- One pass: as a pattern, a run of `[`, or of `[a](` with no `)`, is
-- quadratic.
local function unlink(text: string): string
	if string.find(text, "](", 1, true) == nil then
		return text
	end
	local out: { string } = {}
	local copied, at = 1, 1
	local unclosed = 0 -- no `)` ends a target that starts at or before this
	while true do
		local open = string.find(text, "[", at, true)
		if open == nil then
			break
		end
		local close = string.find(text, "[%]\n]", open + 1)
		if close == nil then
			break
		end
		-- A `[` before `close` shares it, so none of them does better.
		at = close + 1
		if close > open + 1 and close >= unclosed and string.find(text, "^%]%(", close) ~= nil then
			local stop = string.find(text, "[%)\n]", close + 2)
			if stop ~= nil and string.byte(text, stop) == 41 then
				table.insert(out, string.sub(text, copied, open - 1))
				table.insert(out, string.sub(text, open + 1, close - 1))
				copied, at = stop + 1, stop + 1
			else
				unclosed = stop or #text
			end
		end
	end
	if copied == 1 then
		return text
	end
	table.insert(out, string.sub(text, copied))
	return table.concat(out)
end

-- `text` without its inline markdown marks: bold (`**`, `__x__`), inline
-- code and links (their text stays). Single `*` and `_` stay: they also
-- appear in plain text and identifiers.
function Contracts.unmark(text: string): string
	local out = string.gsub(text, "%*%*", "")
	out = string.gsub(out, "__([^_\n]+)__", "%1")
	out = string.gsub(out, "`+", "")
	return unlink(out)
end

-- One option or recommendation as the card shows and sends it: trimmed,
-- white space runs as one space, markdown marks gone (the classifier copies
-- a bold label as `**A. Plain files**`).
local function option_words(v: string): string
	local words = string.gsub(Contracts.unmark(v), "%s+", " ")
	return string.match(words, "^ ?(.-) ?$") or words
end

-- The options of a pick (`answer` choice or several): strings with words,
-- in option_words's form, each once, at most LIMIT.request_options of at
-- most LIMIT.request_option characters; nil for any other answer, or when fewer than two
-- are left.
function Contracts.request_options(v: any, answer: RequestAnswer?): { string }?
	if (answer ~= "choice" and answer ~= "several") or type(v) ~= "table" then
		return nil
	end
	local out: { string } = {}
	for _, item in v do
		if #out >= Contracts.LIMIT.request_options then
			break
		end
		if type(item) == "string" then
			local words = option_words(item)
			if words ~= "" and (utf8.len(words) or #words) <= Contracts.LIMIT.request_option and table.find(out, words) == nil then
				table.insert(out, words)
			end
		end
	end
	return if #out >= 2 then out else nil
end

-- What the agent recommends: one of `options` word for word (both in
-- option_words's form), or yes / no for a yes-or-no question; nil for
-- anything else.
function Contracts.request_recommended(v: any, options: { string }?, answer: RequestAnswer?): string?
	if type(v) ~= "string" then
		return nil
	end
	local words = option_words(v)
	if options ~= nil then
		return if table.find(options, words) ~= nil then words else nil
	end
	return if answer == "yes_no" and (words == "yes" or words == "no") then words else nil
end

-- The group of a request kind (`decide`, `tell`, `sign_in`, `step` or
-- `wait`); nil for a kind that is not one of the REQUEST_KINDS.
function Contracts.request_group(kind: string): RequestGroup?
	for _, entry in Contracts.REQUEST_KINDS do
		if entry.id == kind then
			return entry.group :: RequestGroup
		end
	end
	return nil
end

-- The request a card and the queue read first: the first one (in the agent's
-- order) of the earliest group of REQUEST_GROUPS.
function Contracts.main_request(requests: { Request }?): Request?
	local best: Request? = nil
	local best_rank = math.huge
	for _, request in requests or {} do
		local group = Contracts.request_group(request.kind)
		local rank = if group ~= nil then table.find(Contracts.REQUEST_GROUPS, group) else nil
		if rank ~= nil and rank < best_rank then
			best, best_rank = request, rank
		end
	end
	return best
end

-- What made omp go on after a complete reply, by the kind of hidden message
-- that came before the next one: omp's `customType` of a `custom_message`
-- (or of a `custom` role message), `developer` for its reminders ("You
-- stopped with 2 incomplete todo item(s)", "Continue."), `agent` for a
-- message another agent sent. A kind not listed is "an omp message"; none
-- (a stop hook leaves no entry) is "an omp continuation".
Contracts.AFTER = {
	["ttsr-injection"] = "a rule check",
	advisor = "an advisor review",
	["async-result"] = "a background job result",
	["launch-completion"] = "a process exit",
	["irc:incoming"] = "another agent's message",
	agent = "another agent's message",
	["mid-run-todo-nudge"] = "a to-do reminder",
	developer = "an omp reminder",
	["goal-continuation"] = "a goal continuation",
	["lsp-late-diagnostic"] = "late diagnostics",
} :: { [string]: string }

-- The words for what came before a later reply, each label once, in order:
-- "a rule check", "an advisor review and a background job result".
function Contracts.after_label(kinds: { string }): string
	local labels: { string } = {}
	for _, kind in kinds do
		local label = Contracts.AFTER[kind] or "an omp message"
		if not table.find(labels, label) then
			table.insert(labels, label)
		end
	end
	if #labels == 0 then
		return "an omp continuation"
	end
	local last = table.remove(labels) :: string
	return if #labels == 0 then last else table.concat(labels, ", ") .. " and " .. last
end

-- Shapes ---------------------------------------------------------------------

-- Three lanes (0.133.0; user, 2026-11-16: "I think Fleet is not actually a
-- good lane"): a parked agent or one in a closed window sits in its activity
-- lane with a mark, an exited agent is history (Tern closes its pane), and
-- the care cards became marks on the cards.
export type Lane = "needs" | "working" | "idle"
Contracts.LANES = { "needs", "working", "idle" } :: { Lane }
export type State = "working" | "waiting_input" | "idle" | "exited" | "parked"
-- `finished`: a finished turn whose reason is not known yet (no classifier or
-- rules answer for this turn so far); the card shows the plain label. `undrawn`:
-- Tern lists the agent but draws no surface for it (its pane looks blank).
-- `midturn`: a mid-turn request (CONTEXT.md): a working agent waits for you
-- to act outside the chat (TurnFacts.midturn); its turn has not finished.
-- `cut_off`: a restart cut its work off (Agent.cut_off).
export type ReasonKind = "undrawn" | "cut_off" | "dialog" | "waiting" | "failed" | "blocked" | "asks" | "offers" | "done" | "unsure" | "finished" | "awaits" | "not_taken" | "unanswered" | "midturn"
export type ReasonSource = "signal" | "classifier" | "rules"
-- What a restart cut off in a session (lib/cut_off.luau): when it last wrote
-- something (epoch s), whether its own turn was cut off, and how many of its
-- subagents were.
export type CutOff = { at: number, turn: boolean, subs: number }
function Contracts.read_cut_off(value: any): CutOff?
	if type(value) ~= "table" or type(value.at) ~= "number" or type(value.turn) ~= "boolean" or type(value.subs) ~= "number" then return nil end
	return { at = value.at, turn = value.turn, subs = value.subs }
end
export type Tone = "warm" | "expiring" | "cold" | "unknown"

export type RequestKind = "decide" | "inform" | "check" | "sign_in" | "run" | "change" | "use" | "contact" | "wait"
export type RequestGroup = "decide" | "tell" | "sign_in" | "step" | "wait"
-- One request of the user, as the classifier copied it from the agent's text.
-- `need` (what the user must do, 4-12 plain words), `required` (the agent
-- cannot go on without it) and `only_user` (the agent could not do it
-- itself) are the classifier's own answers; lib/asks.luau reads them.
-- `answer`: what answers it (the classifier's word, 0.96.0): a plain yes or
-- no, a pick of the options the agent names, or the user's own words.
-- 0.128.0 adds `several` (any number of the listed items), `options` (each
-- option the agent names, its own label first; Contracts.request_options)
-- and `recommended` (one of the options, or yes / no;
-- Contracts.request_recommended).
export type RequestAnswer = "yes_no" | "choice" | "open" | "several"
export type Request = { quote: string, kind: RequestKind, need: string?, required: boolean?, only_user: boolean?, answer: RequestAnswer?, options: { string }?, recommended: string? }
-- The requests of an earlier classified turn of the same agent, kept on a
-- reason whose text points back to them (Reasons.refers_back): `at` is when
-- that turn's message was written (unknown after some reloads).
export type Earlier = { at: number?, requests: { Request } }

-- Why a needs-you agent needs the user. `need` is a sentence copied from the
-- message (never generated); `open_todos` shows next to any finished label.
export type Reason = {
	kind: ReasonKind,
	source: ReasonSource,
	need: string?,
	confidence: number?,
	open_todos: number?,
	-- The classifier's requests in the agent's order (at most LIMIT.requests);
	-- `need` is the main request's quote (REQUEST_GROUPS order).
	requests: { Request }?,
	-- An `asks` whose text points back to an earlier message ("the decisions
	-- in my last message still need your answer"): that turn's requests, so
	-- the open card can show what it points to. Display only.
	earlier: Earlier?,
	-- A `midturn` reason's time (epoch s): when omp wrote the text or the
	-- `needs_you` call that asks. A dismissal before it does not hide it.
	at: number?,
}

-- An open omp question dialog. `question` and `options` come from the
-- transcript (the ask call's first question and options as text) or, with
-- `live`, from the dialog in the agent's pane
-- (lib/ask.luau), which the card answers (act `answer`).
-- `tree`: omp's drawer as the pane drew it (lib/ask.luau `Ask.tree`), which
-- the open card draws again (lib/v_drawer.luau); nil without one.
-- `ask`: just the root id when the card is too large to publish its tree.
-- `form` and `form_session`: the card store's form key and the session
-- evidence it opened with, for stable editor paths as more evidence arrives.
export type Dialog = { question: string, options: { string }, more: number?, live: Live?, tree: any?, ask: string?, form: string?, form_session: string? } -- `more`: options of the `ask` call that `options` leaves out

function Contracts.ask_id(dialog: Dialog?): string?
	if dialog == nil then return nil end
	local id = if type(dialog.tree) == "table" then dialog.tree.id else dialog.ask
	return if type(id) == "string" and id ~= "" then id else nil
end

-- What the dialog in the pane shows now (omp 18.15, read through
-- `cx.session:surface`). `step`: question (its options), custom (omp's own
-- field for an answer of your own is open), note (the same field, open for a
-- note on the option named `note_for`), review (several questions: the
-- answers before Submit; `question` then holds the questions' names joined
-- with " · "), hidden (Hide in the pane: the question only). `picked` follows
-- `options` (the checks, or the single answer given); `other`: the dialog
-- takes an answer of your own (`Other…`), `own` that answer once given;
-- `note`: the question's note and the option it is on (omp keeps one note
-- per question, and it goes with the answer only while that option is
-- picked); `at` and `of`: the question's place when there are several, `tab`
-- its name; `submit`: the label of the button that sends (Next or Submit),
-- set when a tap does not send by itself (a multi-select question, the
-- review); `notice` and `answers`: the review's line and its question names
-- and answers; `text`: what omp's own field holds; `more`: options the list
-- left out (LIMIT.options). `form`: an omp 18.18 HTML form (lib/ask.luau),
-- whose question step shows `fields` (the shown tab's, at most
-- LIMIT.fields) in place of `options`; its taps change the form in the
-- pane, and `submit` (Next or Submit) moves on. `all`: omp 19's ask card,
-- which has no tabs: `fields` holds every field of the form, in order.
-- `deck`: omp 19.4's swipe deck (lib/ask.luau `read_deck`), its card on top
-- a question of three options (yes, no, Skip), done a review of the tally.
-- `bare`: omp's selector (lib/ask.luau `read_selector`): a pick answers it,
-- and it takes no note.
-- `console`: omp's console of a bash call it runs with a terminal (lib/ask.luau
-- `read_console`), whose program waits for typed input: `question` is
-- "Console: <command>", `screen` the console's last lines, the prompt last.
-- `job`: omp minimized the console into its jobs row (this is omp's console
-- id), and the card offers Show for that console. `input`: the shown
-- console's id when omp takes an answer for it as an action on its node;
-- the card's field then sends text and Return there. Without it the card
-- sends nothing to the program.
-- `key`: omp's approval of a tool call (lib/ask.luau `read_approval`), a
-- fingerprint of all of it: an answer names it, so it never goes to another
-- call. `screen` is then the call's text, `notice` why the card cannot approve
-- it, and `steps` marks the options that change the approval and do not answer
-- it (Show all details, Remember across sessions).
export type AskStep = "question" | "custom" | "note" | "review" | "hidden" | "console"
-- `card`: the id of omp's node of the card on top (lib/ask.luau `deck_plan`).
export type Deck = { at: number, of: number, done: boolean, card: string? }
export type Live = {
	step: AskStep,
	multi: boolean,
	picked: { boolean },
	recommended: number?,
	other: boolean,
	own: string?,
	note: { n: number, text: string }?,
	note_for: string?,
	at: number?,
	of: number?,
	tab: string?,
	submit: string?,
	notice: string?,
	answers: { { k: string, v: string } }?,
	text: string?,
	more: number?,
	form: boolean?,
	fields: { FormField }?,
	all: boolean?,
	deck: Deck?,
	bare: boolean?,
	screen: string?,
	job: string?,
	input: string?,
	key: string?,
	steps: { boolean }?,
}

-- One field of a form's shown tab: its label; `kind` "one" (radios or a
-- select), "many" (checkboxes) or "text"; a choice's `options` and `picked`,
-- `other` when it takes typed text (`own`: that text); a text field's
-- `value`; `open`: omp's live editor is on it (a text field's, or Other's);
-- `error`: what omp found wrong with it at Submit ("Enter a number").
export type FormField = {
	label: string,
	-- The question the field answers, when `label` is not it: omp names an open
	-- field by its label or legend, and asks with the text above it if it has no
	-- label. The same while the field is open and folded.
	asks: string?,
	kind: "one" | "many" | "text",
	options: { string },
	picked: { boolean },
	-- By option number, not by a folded pill's position in `options`.
	disabled: { boolean }?,
	other: boolean,
	own: string?,
	-- Other is picked though `own` holds no text yet: the card's answers
	-- pick it on the tap that opens its field, as omp does (lib/form_answers.luau).
	other_on: boolean?,
	value: string?,
	open: boolean,
	error: string?,
	-- omp 18.20's note on each option that has one, by option number as a
	-- string (the list goes through JSON, where a sparse array loses keys).
	notes: { [string]: string }?,
	-- omp 19 folds every field but the one it shows open: a folded choice
	-- shows its options as pills (only the first few, and no sign of
	-- checkboxes against radios).
	folded: boolean?,
	-- The options past LIMIT.field_options: how many the card leaves out, and
	-- the numbers of those that are picked. The card never changes them.
	more: number?,
	beyond: { number }?,
	-- A folded choice's pills are not its first options: the option number of
	-- each entry in `options`. `partial`: omp shows "+N" for more. `unseen`:
	-- so many are ticked that a tick may be among those it leaves out.
	at: { number }?,
	partial: boolean?,
	unseen: boolean?,
}

function Contracts.disable_option(field: FormField, n: number)
	-- Keep the array dense through JSON even when only a late pill is disabled.
	local disabled = field.disabled or table.create(Contracts.LIMIT.field_options, false)
	disabled[n] = true
	field.disabled = disabled
end

-- The prompt cache clock, with the bar's colour rule. Whether you have seen
-- the agent never changes how it draws (0.265.0: a seen card's line was
-- faded, though a reply costs the same).
-- `compacts_at`: when omp's idle compaction is expected, before the deadline
-- (lib/idle.luau), and `compacts_with` the method omp tries first then (an
-- id such as "remote"; nil when the feed has no plan). `undo_until`: after omp's idle summary (Cold.summary), when
-- the context from before it stops being cached (cache.State), and
-- `compacted_at` when that summary was written; both nil after any other
-- compaction, whose full context Simul never restores (lib/wmodel.luau).
export type Cache = { tone: Tone, left_s: number?, deadline: number?, ttl: number?, compacts_at: number?, compacts_with: string?, undo_until: number?, compacted_at: number? }

-- Normalized to-do progress (never raw `details`).
export type Progress = {
	phase: string?,
	phase_i: number?,
	phase_n: number?,
	done: number,
	total: number,
	current: string?,
	tasks: { Task }?, -- the open card only
	unavailable: boolean?, -- a cap stopped the extractor
}

-- A tool call. `target` is its one-line target (`facts.tool` carries only
-- name and target); the open card's memory also keeps `id` (to match the
-- result), `full` (the whole input, cut at LIMIT.tool_full), `failed` (its
-- result was an error) and `running` (the feed saw it start and not end; a
-- call read from the transcript alone never says so).
-- `more`: the other files of an edit call that names several; `target` is the first.
export type Tool = { name: string, target: string?, more: { string }?, id: string?, full: string?, failed: boolean?, running: boolean? }

-- What a working card says beside its step (lib/steps.luau `Steps.facts`):
-- a fresh thought heading or message (`lead`), when the running call began
-- (`since`), failed runs of the last call's input (`fails`), files edited
-- (`files`), the last test run's result (`tests`: "pass" or "fail") and,
-- while a `wait` call runs, what it waits for (`waits`, Steps.waits).
export type Step = { lead: string?, since: number?, fails: number?, files: number?, tests: string?, waits: Waits? }

-- What a running `wait` call waits for (user, 2026-11-30: "Using wait" is
-- opaque): the subagents and omp background jobs that run, or ended since the
-- call began or beside a subagent that still runs (Steps.waits); `doing` is a
-- running subagent's last call in plain words. `reply`:
-- a message of this turn expects a reply; `from`: the listed agents that owe
-- one (Links.owed). omp's `wait` takes no input, so this
-- is everything that can wake it, not what the call names.
export type WaitSub = { name: string, state: string, doing: string? }
-- `name`: the job in a few words; nil when omp gives only a long command.
export type WaitJob = { name: string?, status: string, caption: string? }
-- `more_*`: running ones the lists left out; `*_plus`: there may be more.
export type Waits = {
	subagents: { WaitSub }, jobs: { WaitJob }, reply: boolean?, from: { number }?,
	more_agents: number?, more_jobs: number?, agents_plus: boolean?, jobs_plus: boolean?,
}
-- What the feed writer's lists leave out (lib/subagents.luau Subagents.cut).
export type SubCut = { live: number?, other: number?, maybe: boolean? }

-- A to-do of the open card, with the name of its phase.
export type Task = { text: string, status: string, phase: string? }

-- An agent the open card's agent started (lib/subagents.luau): the name the
-- card shows, its kind ("agent": a `task` or eval subagent, "nested": a
-- subagent's own, "tan": a `/tan` background agent), its file (relative to
-- the session folder), what a `task` call asked of it (one line), "running"
-- or "done", and while it runs its last tool call.
-- `id` (omp's registry id; before its session starts `job`, the id of the job
-- that runs it), `started` and `ended` (epoch s) come with the feed; a
-- transcript-only row has none.
export type Subagent = { name: string, id: string?, job: string?, kind: string?, path: string?, task: string?, state: string, tool: Tool?, started: number?, ended: number? }

-- One item of the open working card's stream, in the turn's order:
--   text   omp's message (`text`, cut at LIMIT.stream_text; a reply of the
--          turn, wherever it stands, can stand whole, up to LIMIT.reply_tail)
--   think  a thinking block: `title` (its bold heading, else its first words,
--          at most LIMIT.stream_title) and `text` (cut at LIMIT.stream_think;
--          nil when omp wrote none, a redacted block)
--   call   a tool call: `id`, `name`, `target` (one line), `full` (its input,
--          LIMIT.tool_full), `out` (the end of its result, LIMIT.call_out;
--          nil when not read: the transcript keeps only errors), `failed`,
--          `started` and `ended` (epoch s; `ended` nil while it runs; both nil
--          when unknown)
-- `todo` and `ask` calls are left out (the plan and the dialog show them).
export type StreamItem = {
	k: string,
	text: string?,
	-- The assistant entry and its one-based text/narration block, when known (the block can be known alone).
	message: string?,
	block: number?,
	title: string?,
	id: string?,
	name: string?,
	target: string?,
	-- The other files of an edit call that names several.
	more: { string }?,
	full: string?,
	out: string?,
	failed: boolean?,
	-- omp ended the call, which is no failure: "skipped" (it never ran) or
	-- "stopped" (cut while it ran).
	halt: string?,
	started: number?,
	ended: number?,
	-- How many agents a `task` call starts, when more than one.
	agents: number?,
	bg: string?,
	job_end: number?,
}

export type IrcStart = { id: string, from: string, label: string? }

-- The current turn as a stream: its last LIMIT.stream_items items, oldest
-- first; `omitted` items before them were left out (or not read: `whole`
-- false); the prompt that began it (LIMIT.prompt; nil when not read) and
-- when (epoch s); the user's newest `ask` answers of the turn, when,
-- whether omp's timeout submitted them, and whether the user cancelled that
-- question instead (`answers` then empty; the open card's bubble shows them
-- in place of the prompt). `answers_after`: how many of the turn's items,
-- the omitted ones included, came before them (nil: not known).
-- `guest`: the name of the `/collab` guest who wrote the prompt.
-- `prompt_id`: the session entry of that prompt, not the reply or a later steer.
export type Stream = { items: { StreamItem }, omitted: number, whole: boolean, prompt: string?, prompt_id: string?, started: number?, start_irc: IrcStart?, guest: string?,
	answers: { Answer }?, answers_at: number?, answers_after: number?, answers_timed_out: boolean?, answers_cancelled: boolean? }

-- One field of an omp `ask` form as omp's result shows it: the question and
-- the answer text (a multi-select's labels joined with ", ", free text as
-- `Other: …`, "" when left empty, a password masked).
export type Answer = { question: string, answer: string }

-- An `ask` you cancelled at the end of a finished turn (Transcript.cancelled_ask):
-- what the agent showed with it (`said`, its text and `out://` posts since the
-- last answer), its form with sections (lib/form.luau Spec from `parse_parts`;
-- nil without html), the first question of an ask without html, and when you
-- cancelled it (epoch s).
export type CancelledAsk = { said: string?, form: any?, dialog: Dialog?, at: number? }

-- One of omp's background jobs (its async job manager, through the feed):
-- id (`bg_3`), agent (the id of the subagent a `task` job runs, when it is
-- not the job's own), kind (omp's job type: "bash", "task", …), label, command,
-- status "running" | "completed" | "failed" | "cancelled", caption (omp's
-- one-line summary of its progress), started and ended (epoch s).
export type Job = { id: string, agent: string?, kind: string?, label: string, command: string?, status: string, caption: string?, started: number?, ended: number? }

export type PromptEnv = { id: string, from_pane: number, from_title: string, expects_reply: boolean, reply_to: string? }
-- Who spawned an omp session and whom it reports to (CONTEXT.md: spawn,
-- reports to), from the session's newest `tern-radar-lineage` entry (the
-- `simul_spawn` tool's; omp/FEED.md `lineage`). `parent_session` names the parent by
-- its omp session id, so a parent that resumed in another pane is still found,
-- and so is one that continues it in a new session (Contracts.stands_for).
export type ReportsTo = "parent" | "user"
export type Lineage = { parent_session: string, parent_pane: number, reports_to: ReportsTo, spawn_id: string, at: number }
-- Your leave or join choice for one child session (CONTEXT.md): the newest
-- choice and when, and the lead's messages your leaves cancelled. A choice
-- older than the session's lineage does not count.
export type Report = { reports_to: ReportsTo, at: number, cancelled: { string }? }
-- `delivered`: the receiver's turn took it (the message's receipt, omp/FEED.md `turn.hands`).
-- `recalled`: read from the session after omp ended (Transcript.parse `reported`).
export type Hand = { to: number, at: number, id: string?, expects_reply: boolean?, reply_to: string?, delivered: boolean?, recalled: boolean? }
export type Edge = { from: number, to: number, at: number, awaits: boolean, id: string?, expects_reply: boolean?, reply_to: string? }
export type Ledger = { schema: number, panes: { [string]: { Edge } } }
-- `needs`: the members that need you, in queue order; `queue`: the crew card's
-- place in the needs-you queue, its first such member's (Links.crews).
export type Crew = { root: number, members: { number }, edges: { Edge }, lane: Lane, needs: { number }, queue: number? }

-- `stops`: what a restart stops in an idle or undrawn agent (Feed.stops).
-- `bare`: it runs without Simul's extension (lib/bare_omp.luau).
-- `unfed`: this process wrote no feed that Simul knows, live or ended.
-- `no_extension`: this bare omp's profile lacks or disables the extension;
-- false means it can load it, nil means the window cannot tell yet.
export type Omp = { version: string?, latest: string?, outdated: boolean, restartable: boolean?, stops: string?, bare: boolean?, unfed: boolean?, no_extension: boolean?, pid: number?, session: string? }

-- What the block saw; the window checks it again right before an action.
export type CloseReview = {
	pid: number,
	turn: number?,
	wait: number?,
	work: { { any } }?,
}
export type Identity = {
	pane: number, cwd: string, session: number?, state: State, since: number,
	restart_pid: number?, restart_session: string?,
	turn_started: number?, omp_session: string?,
	parked_file: string?, parked_working: boolean?, review: CloseReview?,
}

-- `restart`: with reason `needs_restart`, the items a restart would close and
-- the touched spheres that closed each (omp/FEED.md §4.2).
export type RestartItem = { item: string, spheres: { string } }
export type SpherePolicy = {
	state: "applied" | "not_configured" | "unavailable" | "degraded",
	reason: string?,
	restart: { RestartItem }?,
}

local function read_restart(raw: any): { RestartItem }?
	if type(raw) ~= "table" then return nil end
	local items = {}
	for _, entry in raw do
		if #items == 6 then break end
		local item = if type(entry) == "table" then entry.item else nil
		if type(item) ~= "string" or #item > 200 or not string.find(item, "^[a-z]+:.") then continue end
		local spheres = {}
		if type(entry.spheres) == "table" then
			for _, name in entry.spheres do
				if type(name) == "string" and name ~= "" and #name <= 80 and #spheres < 4 then table.insert(spheres, name) end
			end
		end
		table.insert(items, { item = item, spheres = spheres })
	end
	return if #items > 0 then items else nil
end

function Contracts.read_sphere_policy(raw: any): SpherePolicy?
	if type(raw) ~= "table" then return nil end
	local state = raw.state
	if state ~= "applied" and state ~= "not_configured" and state ~= "unavailable" and state ~= "degraded" then return nil end
	local reason = raw.reason
	reason = if type(reason) == "string" and #reason <= 40 and string.match(reason, "^[a-z][a-z0-9_]*$") then reason else nil
	return { state = state, reason = reason, restart = if reason == "needs_restart" then read_restart(raw.restart) else nil }
end

export type Agent = {
	pane: number,
	lane: Lane,
	state: State,
	since: number, -- epoch s the state began
	wait_since: number?, -- the tracked wait start when `since` shows an earlier transcript time
	title: string, -- the omp session title as omp names it (icon and tag included)
	project: string, -- "" when unknown
	cwd: string,
	home: string?, -- `cwd` in the main checkout when the agent runs in a linked worktree (omp's `worktree.onStart`)
	spheres: { string }?, -- the display sphere, or empty for Other
	sphere_local: boolean?, -- the window matched this pane against this host's spheres file
	sphere_policy: SpherePolicy?,
	session: number?,
	program: string?, -- the pane's program; only omp expands its reply shortcuts
	omp_session: string?, -- the omp session id (the feed's `session_id`)
	forked_from: { string }?, -- the omp sessions it continues, nearest first (Contracts.read_forked_from)
	cleared: boolean?, -- `/clear` emptied its session and nothing followed (Feed.cleared_at); the host's ledger only
	guessed: boolean?, -- `omp_session` was matched by the pane's folder alone (TurnFacts.guessed)
	lineage: Lineage?,
	reports_to: ReportsTo?, -- whom it reports to now (Contracts.reports_to); nil: you, with no lineage
	cancelled: { string }?, -- the lead's messages your leave cancelled (Links.edge_key), kept after a join
	model: string?,
	text: string?, -- the last message, at most LIMIT.text
	preview: string?, -- `text` without its tables, for a closed card; nil when the same or blank
	-- The start of the last message as written, for an open card until its whole
	-- message is read: it holds at least the words of `text`; nil when `text` is
	-- the same.
	markdown: string?,
	reason: Reason?, -- set for needs-you agents
	dialog: Dialog?,
	cache: Cache?,
	context: number?, -- fraction 0..1
	context_total: string?, -- the context window as omp writes it ("1M")
	context_thresholds: ContextThresholds?, -- fresh feed.context.thresholds; nil on older omp
	-- Fresh feed detail for cold-return prices and safe compaction undo.
	model_key: string?, -- current model, else the last request's provider/model
	current_model: string?, -- fresh feed.model; nil for older feed writers
	model_images: boolean?, -- fresh feed.images: the current model takes images; nil when unknown
	spotlight: boolean?, -- fresh feed.spotlight: false when omp's Spotlight compaction cannot run; nil when unknown
	compact_server: boolean?, -- fresh feed.idle_compaction.plan.server: `/compact remote` runs on the provider; nil when unknown
	cold_plan: { string }?, -- what omp runs before the next send once the cache is cold (its plan's cold step at or above its idle threshold); empty for none, nil when unknown
	model_role: string?, -- display role or the marker for an unassigned pick
	cycle_role: string?, -- raw marker when the Ctrl+P position differs from the display role
	-- The roles this agent's omp runs on selectors other than the global
	-- `modelRoles` (kv `model_roles`): role -> selector. omp's `--model` sets
	-- `default` (FEED.md `role_overrides`). `{}` when none; nil when unknown.
	role_overrides: { [string]: string }?,
	effort: string?, -- fresh feed.effort: the thinking level it runs at now, for display only
	-- fresh feed.effort_configured: what the session is set to, "auto" or a
	-- fixed level; under "auto", `effort` is the level auto chose last and can
	-- change at the next prompt. nil when unknown.
	effort_configured: string?,
	picks: boolean?, -- its omp takes a role or an effort without keys (lib/picks.luau)
	-- The fresh feed's keys: the model-cycle and thinking chords this agent's
	-- omp answers to (FEED.md `keys`, read when its TUI started), which a
	-- role switch types (lib/role_switch.luau). nil without a feed.
	omp_keys: { model_next: { string }, model_prev: { string }, thinking: { string }, follow_up: { string } }?,
	session_file: string?,
	-- The id in the session file Tern names for the pane, nil without one.
	-- Unlike `omp_session` it is never guessed from the folder and is as new as
	-- `state`: what a send and a hold are checked against.
	exact_session: string?,
	other_session: string?, -- the name of the Tern session its tab is in, when that is not its project's (lib/session_move.luau)
	-- The session file Tern names, while no feed gives `session_file`: only for
	-- the menu's copies.
	tern_file: string?,
	context_tokens: number?,
	-- The fresh feed's context window in tokens (`context.window`): set by
	-- lib/wmodel.luau, read by lib/cold.luau when the model table has none.
	context_window: number?,
	compaction: Cold.Compaction?,
	restore: Cold.Restore?, -- outcome of the last context restore (lib/v_cold.luau's shake fallback)
	-- The length of the last finished turn's final message in code points
	-- (the feed's `turn.last.final_chars`); nil without a feed. Quick actions'
	-- `long` state reads it (lib/quick.luau).
	turn_chars: number?,
	progress: Progress?,
	tool: Tool?,
	step: Step?,
	turn_started: number?,
	hands: { Hand }?,
	closed_hands: { [string]: boolean }?, -- reconciliation-only suppression; hands retain completion evidence
	prompt_from: string?,
	prompt_env: PromptEnv?,
	start_irc: IrcStart?, -- omp message that began this turn, independent of Simul routing
	steers: { PromptEnv }?, -- TurnFacts.steers: messages that came into this turn, not its sender's
	-- How the agent's turn ended (its reason's kind), in any lane: a dismissed
	-- agent has no `reason` (Links.released).
	turn_reason: ReasonKind?,
	prompt_sender: number?, -- pane that started this turn, resolved by the host ledger
	user_prompt_at: number?, -- newest direct prompt; prevents a closed edge returning
	reported: string?, -- the id of this turn's report that its turn sender or lead took, kept for the whole turn (Links.prepare)
	reported_to: string?, -- the omp session that took `reported`
	task: string?, -- TurnFacts.task: the request this turn works on
	re_question: boolean?, -- TurnFacts.re_question: the prompt answers a question of this agent (true) or its report or reply (false)
	turn_id: string?, -- the last message of the finished turn (Links.turn_id)
	from_read: boolean?, -- its turn's facts come from a transcript read, not the live feed
	answers: { [string]: boolean }?, -- placement only: ids of this turn's replies to a request (Links.prepare)
	settled: boolean?, -- placement only: this turn began after its sender's request had its report (Links.prepare)
	crew: number?,
	hidden_in_crew: boolean?,
	-- A released worker (Links.released): its lead closed or finished, and no
	-- message between them is open. A message from you makes it report to you.
	released: boolean?,
	-- A released worker whose live lead never took its report nor used it
	-- (Links.unreported): the member list's Land.
	unreported: boolean?,
	-- Its folder no longer exists (WModel.Input `gone`).
	cwd_gone: boolean?,
	-- A crew's root: its own lane, while it stands in its crew's (Links.project).
	own_lane: Lane?,
	omp: Omp?,
	queue: number?, -- 1-based place in simul.attention; nil when not queued
	seen: boolean,
	dismissed: boolean,
	-- When it was dismissed (os.time()); nil for a dismissal stored before
	-- 0.378.3. `snooze_return` at `back` returns only a card dismissed before
	-- its wake time (Snooze.to_wake).
	dismissed_at: number?,
	-- The `snooze_alert` setting when it was dismissed, which judges whether
	-- that came after its wake time (Snooze.to_wake); nil before 0.378.3.
	dismissed_alert: string?,
	-- What it waits for now (FEED.md `wait.ids`), and when omp's feed said so: a
	-- dismissal names both.
	waits: { string }?,
	waits_at: number?,
	-- The dismissal was automatic: the experimental `auto_dismiss` setting took
	-- a finished turn the classifier read as a report out of the queue. Nil otherwise.
	auto_dismissed: boolean?,
	-- Snoozed (0.79.0): a dismissal that keeps its needs-you card at the top
	-- of the idle lane and wakes back into the queue (simul.wake).
	snoozed: boolean?,
	-- A snoozed card's own wake time (0.83.0): minutes of cache left, one of
	-- the `snooze_alert` choices; nil takes the setting.
	snooze_alert: string?,
	-- When the snooze began (a crew's members wake on a need after it).
	snoozed_at: number?,
	-- A crew snooze's group id and members, and the group a woken member woke
	-- with (lib/snooze.luau).
	snooze_group: string?,
	snooze_panes: { number }?,
	woke_group: string?,
	alert: boolean,
	-- omp's prediction of your next message: the ghost text its composer
	-- offers after a turn (`composer.predictions`), while its field is empty.
	prediction: string?,
	-- All of omp's guesses, most likely first, the first being `prediction`
	-- (`composer.predictionAlternatives`, Feed.guesses); nil for one guess.
	-- The card's field steps through them (Reply.next).
	guesses: { string }?,
	-- A finished message in omp_session. Nil while unknown, "" when a
	-- prompt or branch change leaves no applicable turn.
	guess_turn: string?,
	guess_blocked: boolean?, -- true: text, false: empty, nil: no reading
	-- The prompt omp's Edit & resend (or Rewind to here…) gave back to its
	-- composer, while the composer holds it word for word (lib/rewound.luau):
	-- the card's field shows it too (Reply.sync_rewound). `rewound_in`: the
	-- session it showed in, its identity with the text (Rewound.key).
	-- `rewound_card`: a card's own resend asked for it, so no roster marks
	-- it as a rewind made in the pane.
	rewound: string?,
	rewound_in: string?,
	rewound_card: boolean?,
	-- Undo on the rewind mark (`rewound_undo`) and beside a card resend's
	-- "edited" (`resend_undo`) can go: omp 19.4's `/resume` of the session
	-- the rewind left (lib/rewound.luau). Nil hides it: a rewind that stayed
	-- in its session (omp 19.5; its own Undo and rewind page undo it), a
	-- Simul reload.
	rewound_undo: boolean?,
	resend_undo: boolean?,
	-- Tern lists it but no longer draws it (its pane looks blank): a restart
	-- draws it again. Nil for every other agent.
	undrawn: boolean?,
	-- It runs on another host; nil on this machine.
	remote: Remote?,
	-- Tern hibernated this pane (not Simul's Snooze).
	sleep: "asleep"?,
	bound_at: number?, -- when the omp of its live feed bound the session
	listed_at: number?, -- when its own window built this row; a merged or held list is newer
	-- A restart cut its work off, and it sleeps: omp goes on with it once the
	-- pane wakes (lib/cut_off.luau).
	cut_off: CutOff?,
	-- Its last turn was interrupted (omp's `aborted`): when that turn ended,
	-- epoch s. The open card says so, as such a turn often has no text.
	interrupted: number?,
	-- Its last turn failed (omp's `error`: a provider error, a refusal, a
	-- quota): when that turn ended, epoch s, and why (`failure`, cut at
	-- LIMIT.failure; nil when omp gave no words). The open card says so.
	failed: number?,
	failure: string?,
	-- omp works on a /handoff sent from a roster (lib/handoffs.luau), sent at
	-- this epoch s: the agent keeps its real state but sits in the working
	-- lane until the handoff ends. Nil for every other agent.
	handing_off: number?,
	-- Its pane is in no tab (parked, 0.133.0: in its activity lane with the
	-- bring back icon). No verb reaches it until it is back in a tab.
	parked: boolean?,
	parked_file: string?, -- Tern's path for close and bring back; the feed can already name a new session
	parked_state: State?, -- what a parked agent's program does there
	unlisted: boolean?, -- this window knows the pane only from the host's parked list
	-- The window whose sessions hold it, by name, when that is not the window
	-- of this list: a roster with `all_windows` on lists the agents of the other
	-- windows too, and their actions go to that window. Nil for an agent of the
	-- list's own window.
	window: string?,
}

-- One agent of a window's summary, by its own lane. `crew` names the crew of
-- the pane of the lead it reports to (`up`): a view counts a crew once
-- (Contracts.count_rows).
export type FocusRow = { spheres: { string }, lane: Lane, pane: number?, up: number? }

-- Another window's counts, for the note.
export type Other = { window: string, needs: number, working: number, idle: number, bar: boolean, focus_agents: { FocusRow }? }

export type Facts = {
	-- Needs you counts cards (a crew once: Contracts.lane_counts); working and
	-- idle count agents, each by its own lane.
	counts: { needs: number, working: number, idle: number },
	-- The members whose own lane is not their crew card's lane, by own lane
	-- (Links.project): the working ones show as `+N in crews` in the roster.
	in_crews: { needs: number, working: number, idle: number }?,
	next_cold_s: number?, -- until the queue head's cache goes cold
	context_warm: number, -- agents from their own omp warning step to their error step
	context_hot: number, -- agents at or above their own omp error step
	oldest_idle_s: number?,
	outdated: number, -- agents on an older omp
	restartable: number, -- idle ones among them
	has_extension: boolean?, -- a listed local omp has Simul's extension
	no_extension: boolean?, -- an omp runs without Simul's extension, and none has it (lib/bare_omp.luau)
	latest: string?,
	projects: number, -- the projects view's cards: the agents' projects and the places
	others: { Other },
	-- The slash commands the listed live agents' omp sessions know from
	-- extensions, skills and prompt templates (each feed's `commands`): the
	-- sorted, de-duplicated union, at most 200. Nil when no listed agent's
	-- feed has the field. Omp's own commands (the builtins) are not in it.
	commands: { string }?,
	-- omp's idle compaction settings (FEED.md `idle_compaction`, lib/idle.luau
	-- `Idle.Settings`) from the first listed agent's fresh feed that has
	-- them, one with omp's idle order before one without; nil when none has.
	idle: { enabled: boolean, threshold: number, timeout_s: number, order: { string }?, warm: { string }?,
		plan: { timer: { string }, cold: { string }, persistent: boolean, server: boolean? }?, changed_at: number? }?,
}

-- The facts' lane counts (Facts.counts) from a list's agents: needs you
-- counts the cards in that lane (an agent with no crew, or a crew card that
-- sits there), since a member that needs you always pulls its crew card into
-- needs you (user, 2026-11-23: a crew's needy member is one tab away on its
-- card); working and idle count every agent by its own lane, so a working
-- member of a crew in needs you still counts as working.
function Contracts.lane_counts(agents: { Agent }): { needs: number, working: number, idle: number }
	local out = { needs = 0, working = 0, idle = 0 }
	for _, agent in agents do
		local own = agent.own_lane or agent.lane
		if own ~= "needs" then (out :: any)[own] += 1 end
		if agent.lane == "needs" and not agent.hidden_in_crew then out.needs += 1 end
	end
	return out
end

-- Each crew member's lead at the top, by pane, from each worker's lead
-- (`parent`). `shown`: the panes of a view, which splits a crew at a lead it
-- leaves out (lib/focus_view.luau draws it so). A cycle (two sessions naming
-- each other) has no top and makes no crew.
function Contracts.crew_roots(parent: { [number]: number }, shown: { [number]: boolean }?): { [number]: number }
	local function up(pane: number): number?
		local lead = parent[pane]
		return if lead ~= nil and (shown == nil or shown[lead]) then lead else nil
	end
	local roots: { [number]: number } = {}
	for pane in parent do
		if shown ~= nil and not shown[pane] then continue end
		local seen: { [number]: boolean } = {}
		local at = pane
		while up(at) ~= nil and not seen[at] do
			seen[at] = true
			at = up(at) :: number
		end
		if up(at) == nil then
			if at ~= pane then roots[pane], roots[at] = at, at end
		end
	end
	return roots
end

-- The members whose own lane is not the lane of their crew's card, by own lane
-- (Facts.in_crews), for a list whose agents were filtered or held back.
function Contracts.in_crews(agents: { Agent }): { needs: number, working: number, idle: number }
	local by: { [number]: Agent } = {}
	for _, agent in agents do by[agent.pane] = agent end
	local out = { needs = 0, working = 0, idle = 0 }
	for _, agent in agents do
		local root = if agent.crew ~= nil then by[agent.crew] else nil
		local own = agent.own_lane or agent.lane
		if root ~= nil and own ~= root.lane then (out :: any)[own] += 1 end
	end
	return out
end

-- Adds the summary rows inside `view` to `out`. A crew needs you once there,
-- if any of its members that need you is in the view.
function Contracts.count_rows(out: any, rows: { FocusRow }, view: { string }?)
	local parent: { [number]: number } = {}
	local shown: { [number]: boolean } = {}
	for _, row in rows do
		if row.pane ~= nil and Contracts.in_view(row.spheres, view) then
			shown[row.pane] = true
			if row.up ~= nil then parent[row.pane] = row.up end
		end
	end
	local roots = Contracts.crew_roots(parent, shown)
	local counted: { [number]: boolean } = {}
	for _, row in rows do
		if not Contracts.in_view(row.spheres, view) then continue end
		local crew = if row.pane ~= nil and row.lane == "needs" then roots[row.pane] else nil
		if crew ~= nil then
			if counted[crew] then continue end
			counted[crew] = true
		end
		out[row.lane] += 1
	end
end

-- A Tern session's project (lib/places.luau) that no agent's project names: a
-- card with no agent line. `session` is that Tern session, where a new or a
-- resumed agent of the card goes.
export type Place = { name: string, cwd: string, session: number }

-- An omp agent in a session of a closed Tern window. Tern keeps a closed
-- window's sessions and their programs running until its next launch, and no
-- plugin call of another window reaches them (proven in a 0.9.10 sandbox,
-- 2026-11-04); the host half finds them with `tern inspect --window <key>`.
-- It is another window's agent (0.133.0): with `all_windows` on it is a row in
-- its activity lane with its window's tag; off, the note counts it and find
-- shows it. It needs you once it went quiet after the host half first saw it
-- (or after you marked it done): a turn that ended with no window open.
export type Background = {
	pane: number,
	window: string, -- the closed window's key, as `tern --window` takes it ("2")
	title: string,
	project: string, -- "" when unknown
	cwd: string,
	file: string, -- omp's session file, which bring here resumes
	working: boolean,
	since: number, -- epoch s it went quiet; for a working one, when it was seen working
	needs: boolean, -- quiet since a turn that ended after `seen` (lib/background.luau)
	stale: number?, -- epoch s its window last answered a look, when the latest got no answer from it (0: not known)
}

-- The list a roster shows. `gen`: the window half's OWNER token (the same token
-- the export lease stores); `rev` grows on each semantic change; `at` is when
-- it was built, and the list is stored only on a change: the beat is in the
-- window's summary.
export type List = {
	schema: number,
	window: string,
	gen: string,
	rev: number,
	at: number,
	agents: { Agent },
	crews: { Crew }?,
	facts: Facts,
	places: { Place }?, -- nil in a list from before 0.23.0
	focus: Focus?, -- snapshot from the window's enabled poll
	focus_spheres_file: string?, -- exact spheres file text from this poll, for roster-only folders
	focus_home: string?, -- expansion home of that spheres file snapshot
	folder_spheres: { [string]: { string } }?, -- poll-owned places and background folders
	background: { Background }?, -- nil in a list from before 0.36.0
	background_more: { needs: number, working: number, idle: number }?, -- rows past LIMIT.background
}

-- A window's summary (`win_key`): its counts for the other windows' note, and
-- its beat. `lists`: the rev of each roster list this window stored, by roster
-- pane, so a roster reads its 22 KB list only when its rev moved; stored after
-- the lists, so a rev it names is already in its list.
export type Summary = {
	schema: number,
	window: string,
	gen: string,
	at: number,
	needs: number,
	working: number,
	idle: number,
	focus_agents: { FocusRow }?,
	lists: { [string]: number }?,
}

export type ActKind =
	"dismiss"
	| "send"
	| "interrupt"
	| "close" -- with payload.window: a background agent's pane, closed in that window; payload.idle not false: only while a fresh look shows it not working
	| "start" -- omp in payload.cwd, opened without moving the focus, with payload.prompt as its first message (the new-agent sheet; a project card's line, on the send)
	| "unpark"
	| "restart" -- payload { targets, reason? = "feed", idle? }: with `idle` (all were idle) or "feed", a target that started working is left out; so is one whose running work is not its `stops` (what the review named)
	| "session-move" -- the agent's session to another project, payload { to = its folder, session = the omp session }; with no payload, only its tab, to its own project's Tern session (lib/session_move_window.luau)
	| "text" -- ask for the open card's full text
	| "consumed" -- the block has read an ack's full text
	| "settings"
	| "omp-screen" -- omp's own screen payload.screen (/extensions …) in payload.cwd: a card over the roster, no model turn; payload.renew: a new roster may replace one nothing floats over
	| "omp-card-close" -- a click on the dim round that card: it goes
	| "terminal" -- open a shell tab in payload.cwd and focus it
	| "git" -- Tern's git block for payload.cwd (an open one shown, else a new one; beside agent payload.pane's pane when given)
	| "files" -- Tern's Files pane (the file tree) for agent payload.pane's folder: its tab comes forward, it takes the focus and the pane shows
	| "resume" -- omp resumes payload.file, a past session of payload.cwd (a project card's last line or the session explorer)
	| "answer" -- answers the dialog open in the agent's pane (lib/ask.luau `Ask.plan` names the payloads)
	| "bring" -- a background agent: its pane in window payload.window closes, then omp resumes payload.file in payload.cwd, a new tab here; payload.idle: only while a fresh look shows it not working
	| "recall" -- takes the newest message out of a working omp's queue (its Edit), payload { draft = the send's id, text = its text as sent }
	| "edit-turn" -- omp's Edit & resend on the agent's newest message, payload { text = it as the card shows it, wake = the block knew the pane sleeps, and waits for its wake } (lib/rewound.luau)
	| "rewind-read" -- the rewind page: omp's own rewind page (payload.open opens it first), from omp's payload.turns newest messages, stored under Contracts.rewind_key (lib/rewind_page.luau); payload { card = true }: the rewind on the card, the extension's outline, after a wake of a hibernated pane (lib/rewind_card.luau)
	| "rewind-do" -- a move on omp's rewind page, payload { op = RewindPage.Op, turns }, then a read as rewind-read (lib/rewind_page.luau)
	| "rewind-to" -- Rewind here on omp's rewind page, payload { pick = omp's picked node, sf = its page }, or { cancel = true } (lib/rewind_page.luau); the card's, payload { card = true, target = an outline entry } or { card = true, undo = true } (lib/rewind_card.luau)
	| "undo-rewind" -- omp's `/resume` of the session a rewind left, payload { rewound = the linked prompt's Rewound.key } or { resend = true } for a card resend's "edited" mark (lib/rewound.luau)
	| "model-cycle" -- one press of omp's model-cycle chord payload.chord (`ctrl+p`) in an omp at its prompt or working (lib/role_switch.luau)
	| "wake-omp" -- wakes a pane Tern hibernated, done once omp is back; done at once on a live one (lib/role_switch.luau)
	| "cold-skip" -- cancels omp's own compaction before the next send of an idle omp by its composer chip (lib/v_cold.luau run_choice)
	| "run" -- the Run layer (lib/runs.luau): payload.op run, stop, log, hide, open, close, stop-all, add or forget, with its fields
	| "read" -- you read the needs-you card of agent `pane` in Simul (lib/read.luau): its spell payload.at (the card's `since`) counts as seen; no feedback

-- The acts that can move their agent to another lane: a turn starts or
-- stops, or the card leaves needs you. When the list shows the open card's
-- agent out of its lane within TIME.own_move_ms of one, the act moved it,
-- and the open card hands on in its old lane (roster.luau `repair`); `text`,
-- `consumed` and the rest never move an agent.
Contracts.MOVING_ACTS = {
	dismiss = true, send = true, answer = true, interrupt = true, close = true, unpark = true,
	restart = true, ["session-move"] = true, ["edit-turn"] = true, ["undo-rewind"] = true, ["rewind-to"] = true,
} :: { [string]: boolean }

-- One action. `id` = "<roster pane>.<block gen>.<counter>" (the counter is kept
-- in the block's save result, so a reused pane never repeats an id).
export type Action = {
	id: string,
	gen: string, -- the block generation
	act: ActKind,
	pane: number?,
	-- The window that holds the agent, by name, when it is not the roster's
	-- own: only that window handles the record, and it stores its acks under
	-- `Contracts.window_ack_key`. Nil: the roster's home window.
	window: string?,
	identity: Identity?, -- required for send, interrupt, close, answer
	-- send: { text, draft, mode? (a working agent's delivery) }; start: { cwd, prompt, options, make? = { git } (the window makes the folder, and runs git init when asked, first) }; resume: { cwd, file };
	-- settings: { name, value }; answer: { question, step } and one of pick,
	-- picks, submit, text (with draft), show, back.
	payload: { [string]: any }?,
	at: number,
}

export type Outbox = { schema: number, block: number, gen: string, records: { Action } }

export type Status =
	"done"
	| "refused" -- the identity or the state no longer allows it
	| "failed"
	| "making" -- a start waits for `git init`, or a close, a bring or a restart for its process; the final ack follows
	| "sending"
	| "queued"
	| "confirming"
	| "sent" -- omp took the text (its receipt), or Tern did where no receipt can come
	| "not_sent" -- refused before `ask` (the agent changed, or waits for input)
	| "not_delivered" -- an explicit `delivery_error`
	| "unconfirmed" -- no receipt in the wait; never retried

-- Queued in kv BEFORE `ask` (not a disk barrier). A reload adopts it read-only:
-- the new window generation resumes the receipt and never calls `ask` again.
-- Kept until the block has consumed its final state.
export type Dispatch = {
	draft: string,
	pane: number,
	identity: Identity,
	-- Actions.fingerprint of the text as sent (a slash command to omp goes as
	-- lib/commands.luau `Commands.wire` gives it), as omp's receipts name it.
	text_fp: string,
	-- Actions.loose of that text: a receipt under this one is the send's when
	-- none has `text_fp` (omp changed an emoticon).
	loose_fp: string?,
	-- When omp got its newest submission before this record was made (0:
	-- none; a second before the send when it read no feed; nil: a record of
	-- an older Simul): the send's receipt comes after it
	-- (FEED.md §4.11).
	floor: number?,
	-- `floor` is this machine's time, not that of the omp's receipts: the send
	-- read no feed. Another host's clock can differ.
	floor_here: boolean?,
	-- The `at` of the receipt it claimed, so a later send of the same text
	-- takes the next one.
	receipt: number?,
	-- Epoch s the receipts went missing (the feed, or the claimed one):
	-- unconfirmed once they stay missing for the receipt wait.
	lost: number?,
	deadline: number, -- epoch s by which a receipt must come
	gen: string, -- the window generation that sent it
	state: Status,
	-- A working agent's delivery: omp holds a steer until the running tool
	-- ends and a follow-up until the turn ends (its receipt says `held`).
	mode: Mode?,
	literal: boolean?, -- a picked answer for the main agent, not composer input
	-- Tern holds the text for a pane that was not ready, and the agent keeps
	-- no receipts: `tick` asks Tern's listing what became of it.
	tern_holds: boolean?,
	omp_session: string?, -- the session shown on the card, or the session at dispatch when the send bypasses the guard
	bypass: boolean?, -- check receipts against omp_session without asking omp to guard the send
	prompt: boolean?, -- the first ack identifies an ordinary prompt; older `sending` records may be commands
	watch_until: number?, -- passive proof only, after an unconfirmed send (epoch s)
	told: string?, -- the session of the feed whose omp heard which session it is for (lib/send_guard.luau)
	-- The prompt a rewind gave back to omp's composer that the text stands
	-- for, as lib/rewound.luau `Rewound.key` names it: that prompt, when
	-- omp's composer still holds it, does not come back after the send.
	rewound: string?,
	-- A resend's edit (lib/resend.luau): it goes only into the conversation
	-- omp rewound to (window.luau `ask`).
	resend: boolean?,
	-- A slash command, code or omp's continue shortcut (lib/actions.luau
	-- `command_step`): its name ("handoff" or "compact" for a compaction,
	-- "btw" for a side question, "shell" or "python" for code, "continue"),
	-- its text, when it went (epoch s), and whether a turn ran then. Its
	-- outcome comes from omp's extension (omp/FEED.md), never from omp's
	-- words: a compaction's or a side question's run (`feed`: §4.12, §4.13),
	-- else the text's receipt (§4.11, `receipt` above). `floor` is the newest
	-- run of its kind omp had before the send (this send's run comes after
	-- it; nil when the feed was missing), and `run` the `at` of the run it
	-- claimed. `after` is the newest transcript node before the send (nil
	-- when that read failed): omp's words after it are display text only.
	-- `asked`: a compaction's method as the feed writer names it for the
	-- sent text (lib/commands.luau `Commands.asked`); only a run asked the
	-- same is the send's. `live`: the feed gave its live facts at a /switch
	-- (lib/actions.luau `receipt_step`; a /switch with arguments), and
	-- `model` and `effort` the model and thinking level it named then (the
	-- feed's `effort_configured`; nil: none): the switch's outcome is the
	-- feed's model or level. `settled`: when the /switch's receipt left
	-- `held` (epoch s). `qfp`: a side question's fingerprint of its question
	-- (lib/actions.luau `Actions.fingerprint` of the text after `/btw`), as
	-- the feed's runs name it (FEED.md §4.13).
	-- Continue: the turn and feed run that already existed before submission.
	command: { name: string, text: string, after: string?, at: number, beside: boolean?, feed: boolean?, floor: number?, run: number?, asked: string?, live: boolean?, model: string?, effort: string?, settled: number?, qfp: string?, turn_before: number?, run_before: number? }?,
}

-- `check`: an answer that went to omp's dialog, while the window waits to see
-- the dialog change (lib/actions.luau `check_answers`): the pane, the
-- dialog's signature before (lib/ask.luau `Ask.signature`), and when it went.
-- `call` marks an approval of a tool call, and `since` the wait it answered: a
-- later wait is another call, also when it looks the same.
-- `cancel`: the root that must go away. An edit on that root is not a Cancel.
export type AnswerCheck = { pane: number, sig: string, at: number, since: number?, call: boolean?, cancel: string? }

-- `inline`: the card itself shows this failure (omp's errors on a refused
-- form's fields), so the roster adds no notice.
-- `fields`: what omp found wrong with a recorded form's answers, by field number; the card still holds the answers.
-- `resume_receipt`: SHA-256 of the complete intended edit, or "clipboard" for a claimed fallback.
export type Ack = { status: Status, gen: string, at: number, detail: string?, dispatch: Dispatch?, text: string?, check: AnswerCheck?, inline: boolean?, fields: { [number]: string }?, resume_receipt: string?, rewind: any?, panes: { number }? } -- `rewind`: what a rewind page's pending ack waits for (lib/rewind_page.luau Check); `panes`: the panes a restart left its agents in

export type Acks = { schema: number, window: string, gen: string, acks: { [string]: Ack } }

-- Progress can change twice in one second while a command stays confirming.
function Contracts.ack_stamp(ack: Ack): string
	return ack.status .. "@" .. tostring(ack.at) .. (if type(ack.detail) == "string" then ":" .. ack.detail else "")
end

-- Host facts per pane from the bounded transcript reader and the judge.
export type TurnFacts = {
	at: number,
	feed: any?, -- validated schema-1 feed payload; consumers enforce freshness
	turn: string?, -- id of the last finished turn (its last assistant message)
	turn_at: number?, -- epoch s that message was written; a reason applies to the idle spell it began
	guessed: boolean?, -- the transcript was matched by the pane's folder alone (`Feed.kept`)
	-- The text of `turn` as written, cut at LIMIT.text. Cards take it over Tern's
	-- last message, which can be a notice omp wrote when it resumed the session.
	text: string?,
	-- Set from `/clear` (or a new session) until a reply of this conversation
	-- has text: Tern's last message is not this conversation's, so the card
	-- shows this instead, the turn's own newest text ("" while it has none).
	cleared: string?,
	progress: Progress?,
	tool: Tool?,
	step: Step?,
	turn_started: number?, -- epoch s of the current/last prompt
	handoffs: { Hand }?, -- every Simul delivery in this turn, oldest first (persisted key)
	prompt_from: string?, -- NAME from a "[NAME session]" prompt prefix
	prompt_env: PromptEnv?, -- the envelope of the prompt that began the turn
	start_irc: IrcStart?, -- native omp message that began the turn (omp/FEED.md §4.3)
	-- Another agent's messages that omp took while this turn ran (`steering`,
	-- an envelope): part of the turn, so its sender stays the prompt's
	-- (omp/FEED.md, `turn.steers`). Each one counts as delivered.
	steers: { PromptEnv }?,
	-- The request this turn works on (omp/FEED.md `turn.task`): its prompt's
	-- when that expects a reply, else the one that an answered question of
	-- this agent was about; once its report answered a later one, that one.
	-- Nil from a transcript read with no report entry or an older writer.
	task: string?,
	-- What the prompt that began this turn answers (omp/FEED.md
	-- `turn.re_question`): a question of this agent (true), or a hand of it
	-- that asked nothing, such as its report (false). Nil when the prompt
	-- answers nothing or names a hand the writer did not see, and from a
	-- transcript read or an older writer.
	re_question: boolean?,
	-- The feed's `session_id` and `lineage`; kept while the feed is away
	-- (a transcript read carries them over for the same session).
	omp_session: string?,
	forked_from: { string }?, -- the feed's `forked_from` (Contracts.read_forked_from)
	lineage: Lineage?,
	dialog: Dialog?,
	reason: Reason?, -- the classifier's (or the phrase rules') reason of `turn`
	-- The working turn's open mid-turn request (host.luau `Classify.settle_mid`):
	-- a `midturn` reason from the agent's `needs_you` call (source "signal")
	-- or from the classifier's reading of its newest text after
	-- TIME.midturn_quiet_s of silence (source "classifier"). Nil when none is
	-- open; it never stands for `turn`, the finished one.
	midturn: Reason?,
	-- "aborted" when the user stopped `turn` (omp's errorMessage
	-- OmpWords.USER_INTERRUPT), "error" when it failed (omp's `error`, a
	-- provider's refusal too), else nil: omp's own aborts, other stops and a
	-- turn the next prompt replaced carry none.
	stop: string?,
	-- With stop "error": why, as lib/failure.luau puts it (nil when omp gave
	-- no words).
	error: string?,
	-- What the session ran on when its feed ended (Feed.last), for the card of
	-- an agent Tern hibernated; nil while a feed runs, and unknown before one did.
	last: LastRun?,
	-- Of an omp on another host (lib/remote_feed.luau): what this machine's
	-- clock shows more than that one's. The turn's times here are that host's.
	remote: { skew: number }?,
}

-- An agent on another host (lib/remote_window.luau): the host's name, and how
-- the feed that host sends for it does: `ready`, or why the card shows less
-- or something older (`offline`, `silent`, `mute`, `missing`, `old`, `tern`, `here`,
-- `nofeed`, `clock`). `history`: it sends the conversation, too.
export type Remote = { host: string, state: string, history: boolean? }

-- The feed's own words for the session's model, role, thinking level, chords
-- and context size (omp/FEED.md). Only for showing: an act reads the live feed.
export type LastRun = {
	model: string?, model_role: string?, cycle_role: string?, role_overrides: { [string]: string }?,
	effort: string?, effort_configured: string?, keys: any?,
	tokens: number?, window: number?, images: boolean?, spotlight: boolean?,
	compaction: any?, compact_server: boolean?,
	thresholds: any?,
	picks: number?, -- the pane whose omp takes picks (lib/picks.luau)
	pid: number?, -- the omp that wrote it; nil from an older Simul
}

-- `sessions`: a window's view of `turns_v2` adds every omp session it names,
-- of any window (the host's facts cover the machine).
export type Turns = { schema: number, at: number, panes: { [string]: TurnFacts }, sessions: { [string]: boolean }? }

-- Why the classifier's last call gave no reason (lib/gateway.luau Result's
-- `kind`, or `output` for an answer of the wrong shape): kv `classifier_v1`,
-- one writer (the host), gone after an answer. `at` is when this same failure began.
export type ClassifierFailure = { kind: string, why: string, at: number, model: string?, pause_until: number?, recheck: boolean? } -- `model`: the setting's value when it failed; `pause_until`: when the pause this failure started ends, if it started one; `recheck`: it was the second request of a merged pick, whose first answer stood

-- The classifier's last calls with the model the setting names (kv
-- `classifier_stats_v1`, one writer: the host), newest last, at most
-- CLASSIFY_STATS_N. `ms`: the whole call (omp's start included); `out`: the
-- output tokens omp reported, reasoning included; `ok`: Simul used the answer
-- (false: the phrase rules read that turn). A new model starts a new list.
export type ClassifyCall = { ms: number, out: number?, ok: boolean }
export type ClassifyStats = { model: string, calls: { ClassifyCall } }

-- Block-side UI state, one per roster block (the Mac and the phone share it).
export type View = "agents" | "projects"
export type SheetKind = "settings" | "keys" | "restart" | "close" | "new" | "bring" | "sessions" | "rewind"
export type Sheet = { kind: SheetKind, pane: number?, sel: number, cancel: boolean }
export type DraftState = "draft" | Status
-- An edit of the card's own message before omp rewinds (lib/resend.luau; not
-- saved): `prompt` as the card shows it, `turn` its start (`%.3f`), `before`
-- the field as it was before the pen (its buffer and its link to a rewind
-- made in the pane), `going` (epoch s) once the send asked omp to rewind
-- (`record`, that action's id; `text`, the field's text then, which is what
-- goes), `ready` once omp gave the message back.
export type Resend = {
	prompt: string,
	turn: string,
	before: { buf: any, rewound: string?, rewound_off: string?, from_rewind: string?, predicted: string?, dropped: string?, state: Status, detail: string?, id: string?, sent_text: string?, beside: boolean?, doubt: any? },
	going: number?,
	record: string?,
	text: string?,
	ready: boolean?,
	-- The Rewound.key of the message omp gave back: the send stands for it.
	key: string?,
}
-- The question a field of the card is for (Model.holds): its words, and for a
-- form the form, its card and the wait it opened on (FormAnswers.bind).
export type Asked = { question: string, form: string?, card: string?, since: number?, session: string?, feed: string? }
export type Draft = {
	pane: number,
	-- A question's field (lib/field.luau): the question, and the text the field
	-- opened with.
	asked_by: Asked?,
	seed: string?,
	-- The session a send was refused for, and its text: the next one of the
	-- field's text, or of that quick reply, is for the session omp has (not saved).
	left_session: string?,
	left_text: string?,
	-- Its question ended with the answer still on its way (Field.settle).
	ended: boolean?,
	-- The field's text that a notice said did not go (not saved).
	told: string?,
	-- The field was edited for a console: no notice
	-- repeats this draft's words (`Reply.lost`) until `Reply.lapse`.
	private: boolean?,
	-- The field's earlier texts that were for a console, each to its console, for
	-- an undo (not saved).
	asked: { [string]: string }?,
	-- The send id of a cold hold's step, while it waits (not saved).
	stepping: string?,
	identity: Identity, -- refreshed from the list each time the block shows the agent
	buf: any, -- lib/textedit.luau buffer
	-- `buf` is for a form's password field (roster.luau `answer_field`): it is
	-- never saved.
	secret: boolean?,
	-- The omp console (C.Live.input) the text was typed for, and that text
	-- (lib/reply.luau `Reply.console`): its field sends only to that console,
	-- and a reply or another dialog never takes text typed for a console
	-- (roster.luau `do_send`). Text that the field gets in another way (a
	-- guess, a send taken back) is not the bound text, so it has no console.
	console: { id: string, text: string }?,
	id: string?, -- the send action's id once sent
	state: DraftState,
	detail: string?,
	at: number,
	last_sent: string?, -- the text of the last send to this agent
	sent_text: string?, -- the text of the send in flight; `sent` clears the editor only while it still holds this text
	-- An edit since that send reached into its text (Reply `touched`): a
	-- queued steer or follow-up leaves the field whole, not only what follows.
	sent_edited: boolean?,
	-- The confirming command has freed the field for the next reply.
	command_released: boolean?,
	-- The last send went beside the field (a quick reply, a command).
	beside: boolean?,
	-- The send in flight is a console's answer (lib/reply.luau `Reply.on_ack`
	-- keeps no copy of it).
	sent_console: boolean?,
	-- A send with long pastes (lib/pastes.luau): its pastes as they went (a
	-- queued send keeps them).
	sent_pastes: { Paste }?,
	sent_images: { string }?,
	-- The agent's prediction while the editor holds it unedited (Reply.sync):
	-- the card styles it apart and sends it as it is. Any edit makes it text.
	predicted: string?,
	-- The last prediction cleared (×), edited, passed over for your own text
	-- or sent: it does not fill the field again; the empty field shows it as
	-- its placeholder and ⇥ puts it back (Reply.ghost). With more guesses
	-- (Agent.guesses), it names them by the first.
	dropped: string?,
	-- The guess that came while you were in the empty field: it is offered
	-- there, and fills the field when you leave it empty (Reply.sync).
	late: string?,
	-- Keep the set and the choice only for this session's finished turn.
	guess_session: string?,
	guess_turn: string?,
	guess_blocked: boolean?, -- the last reading found text in omp's composer
	guess_hidden: boolean?, -- suspended until the same turn is idle and the pane's field empty
	-- Which guess the field holds or offers (1-based; nil is the first).
	guesses: { string }?,
	guess_n: number?,
	-- When the take button put a guess in (tern.now ms; not saved).
	guess_took: number?,
	-- When a tap last changed what the field's first slot holds: a mark
	-- ended, × emptied the field (tern.now ms; not saved).
	mark_tap: number?,
	-- You tapped away the warning of an unconfirmed send; the state stays, so
	-- the next send still asks (not saved).
	unsure_seen: boolean?,
	-- The prompt a rewind gave back (`Agent.rewound`) while the field holds
	-- it unedited: it follows omp's composer, and the field empties when the
	-- prompt leaves omp (sent or edited in the pane). An edit makes it text.
	rewound: string?,
	-- That prompt, once cleared, edited or sent: it does not fill the field
	-- again while omp's composer holds it.
	rewound_off: string?,
	-- Until when (epoch s) a prompt a rewind from the card put in the field
	-- stays while the window has not read it in omp's composer yet
	-- (Reply.fill_rewound). Not saved.
	rewound_hold: number?,
	-- The message a rewind from the card put in the field, until an edit
	-- (Reply.fill_rewound): only that copy goes with its Undo. Not saved.
	rewound_fill: string?,
	-- Epoch s the card asked omp to rewind for a resend (not saved): its pen
	-- flies, and no other send goes until omp gives the message back.
	rewinding: number?,
	resend: Resend?,
	-- Set around a resend's own send (roster.luau `send_stopped`, not
	-- saved): its dispatch carries `resend`, so the window sends it only
	-- while omp is at that rewind.
	resending: boolean?,
	-- The prompt the field's text began as (filled, or put above a draft),
	-- as `Rewound.key` names it: its send stands for that prompt
	-- (Dispatch.rewound). An emptied field drops it.
	from_rewind: string?,
	mode: Mode?, -- the delivery of the send in flight to a working agent
	-- "interrupt and send": the turn was asked to stop; the text goes as a
	-- plain reply once the agent is at its prompt.
	stopping: boolean?,
	-- That stop's record: only its refusal ends the wait (not saved: a reload
	-- drops the record).
	stop_id: string?,
	-- When this roster first saw the agent still working after the stop, so
	-- a turn that does not stop gives up after TIME.stop_wait_s (not saved).
	stop_at: number?,
	-- A command such as /compact remote waits in the field until the turn ends
	-- when lib/commands.luau `check` returns "hold".
	missed: boolean?, -- a hold's agent was missing from a list (roster.luau `send_stopped`)
	waits_at: number?, -- epoch s a hold began to wait for another send of this draft
	after_turn: boolean?,
	-- `after_turn` waits for a role or level you picked instead of the turn's
	-- end: that pick (lib/role_switch.luau `Ahead`; not saved).
	after_switch: any,
	-- Where a text held for the turn's end or for "interrupt and send" came
	-- from, so it counts as that when it goes (lib/send_counts.luau; not saved).
	held_source: string?,
	-- The session the card showed when the hold began: it goes to no other.
	held_session: string?,
	-- Tern's older file id while it catches up to the held session.
	held_before: string?,
	-- Ms (`tern.now`) at which such a hold at omp's prompt is looked at again;
	-- 0 once it has nothing more to wait for (not saved).
	settle_at: number?,
	-- omp's feed showed the turn of such a hold working, so a feed file that
	-- is then gone is a new session's doing (not saved).
	feed_working: boolean?,
	-- The answer the marks on the reply last wrote into the field (lib/asks.luau):
	-- sent as it is, it counts as the agent's option (not saved).
	composed: string?,
	-- Sends omp took into its queue (a steer or follow-up to a working agent),
	-- oldest first, pinned over the field until the transcript shows them; the
	-- field is free for the next one (user, 2026-11-04: "queued messages
	-- should be pinned at the top of the composer, but leave the composer
	-- empty").
	flights: { Flight }?,
	-- The warning on the field's text, kept while another message goes beside
	-- it (lib/reply.luau `Reply.doubt`).
	doubt: { text: string, state: Status, detail: string? }?,
	recalling: string?, -- the queued send a recall is on its way for (not saved)
	failed_at: number?, -- epoch s the send last failed, for the failure glyph's one shake (not saved)
	sent_at: number?, -- epoch s the send was last taken, for the arrow's or chip's one send flourish (not saved)
	quick: number?, -- the quick reply slot of the send in flight or just sent, nil for typed text (not saved)
	-- Epoch s (whole) the send was last taken, saved: a turn that starts after
	-- it ends a slash command's outcome (Reply.draft).
	outcome_at: number?,
	-- A send gate's warning (code that runs, a send that may have arrived):
	-- `text` goes on the next send, and the field's mark says `said` until
	-- then; an edit drops it (not saved). `id` and `at` (tern.now() ms) tell
	-- a tap from before it (lib/shown.luau); a warning that holds no send has
	-- none.
	armed: { text: string, said: string, id: number?, at: number? }?,
}
-- One queued send (Draft.flights): its action id, the field text it had
-- (image tokens, with their files), how the agent takes it, and its state:
-- queued or confirming while omp holds it; not_delivered, unconfirmed or
-- failed when it did not go through (the text can come back to the field).
-- `refusal`: why omp did not give a held one back (its row says it).
export type Flight = { id: string, text: string, images: { string }?, pastes: { Paste }?, mode: Mode?, state: Status, detail: string?, at: number, pinned: number?, failed_at: number?, refusal: string?, console: { id: string, text: string }? } -- console: as Draft.console, on a row;  pinned: epoch s it left the field; failed_at: epoch s it failed; refusal (none saved)
-- A long text pasted into a field (lib/pastes.luau): its file, its size,
-- its first line, and how the send puts it in (`inline`, `wrapped`, `file`).
export type Paste = { path: string, lines: number, chars: number, head: string, mode: string }
-- How a reply reaches a working omp: `steer` (omp's Enter) at its next step,
-- after the running tool; `follow_up` (omp's ⌃Q) once the turn ends;
-- `interrupt` stops the turn first, then sends it as the next prompt.
export type Mode = "steer" | "follow_up" | "interrupt"
-- A past session of a project directory (lib/past.luau): an omp session file
-- that no pane writes, its title as omp's own picker shows it, and when it was
-- last written (epoch s).
export type PastSession = { file: string, title: string, at: number }
-- A closed session in find's index (lib/archive.luau): `at` the file's
-- modification time, `cwd` the folder it ran in ("" unknown), `hay` the
-- lower-case title, first prompt and folder the search matches.
export type ClosedSession = { file: string, at: number, cwd: string, title: string, prompt: string?, hay: string }
-- What the session explorer says of a past session (lib/past.luau
-- `parse_summaries`, read from its file on demand): the first user message,
-- the last assistant text (Markdown), the times of its first and last entries
-- (epoch s), the user messages, the model of the last reply and the files its
-- edit and write calls named, first named first (`more`: there were more than
-- LIMIT.summary_files). nil fields were not found; `turns` and `files` are nil
-- for a file over LIMIT.summary_scan. `tail_cut`: the file is longer than
-- LIMIT.summary_tail_max and its tail held no assistant text, so `outcome` is nil
-- because the read was bounded, not because the session had no reply (one may
-- cross the tail's cut).
export type PastSummary = {
	prompt: string?,
	outcome: string?,
	outcome_cut: boolean?, -- the byte cap cut the last reply
	started: number?,
	ended: number?,
	turns: number?,
	model: string?,
	files: { string }?,
	more: boolean?,
	tail_cut: boolean?,
}
-- A past session being resumed (`resume`): its record, its pane once the
-- window answers. A line with a spinner at the top of its project card until
-- its agent is listed.
export type Resume = { file: string, cwd: string, title: string, id: string, pane: number?, at: number }
-- An answer to the dialog of an agent's pane (act `answer`): its record, the
-- question and step it answers, and what it chose (`pick`: an option number,
-- "other", or "note" with `note` the option the note is for; nil for a
-- submit, a show, a back, an answer of your own, and a form's answers in one
-- go). While its ack is not final the card shows it on its way and takes no
-- other answer; after `done` it waits (`done`) until the list shows another
-- question or step, or TIME.answer_wait_s passed.
-- `back_to`: the options step a back (`pick` "back": omp's field closes)
-- returns to, which the card shows at once (roster.luau `answer_back`).
-- `cancel`: esc while a note or Other… waits for omp's field: the back goes
-- when the field shows.
export type Answering = { id: string, question: string, step: AskStep, pick: (number | string)?, note: number?, done: boolean, at: number, back_to: Dialog?, cancel: boolean?, key: string?, since: number?, ask: string? }
-- The dialog keys' cursor (lib/ask_keys.luau): the card, the question its
-- stop `at` belongs to, and that stop (`row`), which keeps its place when a
-- row above it comes or goes.
export type AskKeys = { pane: number, question: string, at: number, row: { kind: string, n: number?, fi: number? }? }
-- A note sent from the card on a plain ask, shown under its option until
-- omp's list shows it (lib/saving.luau): the send's record `id`, the
-- question, option `n`, the note as the list shows it, the last options step
-- the list showed (`base`) and its dialog (`truth`), and when the send went
-- and was acked done. The session, wait and turn belong to that send.
export type Saving = {
	id: string, session: string?, since: number, turn_started: number?,
	n: number, text: string, base: Dialog, truth: Dialog?, at: number, done_at: number?,
}
-- The project page keeps one appearance draft until Save or Cancel. Its title
-- and path are independent text buffers; the current field can also be nil.
-- `confirm`: the worktree removal that asks a second tap (the project's folder
-- and the leftover's path: the second tap must be on the same one).
-- `back_at`: the section a new-agent form started from it scrolls back to
-- when the form leaves (lib/new_agent.luau `restore`).
-- `cwd`: the folder whose checks the page last drew (Page.render); Page.poll
-- asks for it again when it is due (Page.due).
-- `confirm.stamp`: an ovnfs checkout's Checks.Fix stamp when the first tap
-- asked; a new look at the checkout asks again.
export type PageUi = {
	name: string, edit: any?, confirm: { cwd: string, path: string, stamp: string? }?, passing: boolean?,
	asked: number?, asked_cwd: string?, back_at: string?, cwd: string?, kit_counts: { [string]: string }?,
}
-- The marks' tray for one agent's turn (lib/asks.luau): `key` names the
-- turn; folded (nil: folded until the first tap on a mark), whether a tap on
-- a mark unfolded it (`auto`: a phone keeps it behind its ask button), and
-- the request whose quote it shows.
export type AskUi = { key: string, folded: boolean?, auto: boolean?, quote: number? }
-- The question's field that a card has open (`Ui.answer_input`). `seed`, the
-- text it opened with, is of a state saved up to 0.485.0; now its draft has it.
export type AnswerInput = { pane: number, question: string, key: string, before: Dialog?, group: number?, form: string?, card: string?, seed: string?, secret: boolean? }

export type Ui = {
	return_touch: boolean?,
	-- omp's approval each card asks for (C.Live.key) and when the list first
	-- showed it (tern.now() ms): Model.call_refusal. Never saved.
	calls: { [string]: { key: string, question: string, since: number, at: number, replaced: boolean } }?,
	closed_fold: boolean?, -- the idle lane's fold line of closed sessions is open (lib/v_recent_closed.luau)
	closed_cursor: boolean?, -- j went on from the idle lane's last card to that line (Contracts.on_closed)
	closed_all: boolean?, -- the open fold shows every closed session, not the first five
	loading_until: number?, -- when the first "Loading the question" a card drew lapses (lib/v_card.luau); the look draws again
	closed_drawn: { number }?, -- the row ids the open fold drew, with those older (lib/v_recent_closed.luau); the look marks it seen
	-- When the pane took the phone's size it has (tern.now() ms; nil while
	-- the size is not a phone's): Contracts.note_size. Never saved.
	touch_since: number?,
	settings_cols: number?,
	settings_rows: number?,
	-- The pane's last size that is not a phone's (Contracts.note_size): the
	-- Mac's layout follows it. Saved with the block (Contracts.save_desk).
	desk_cols: number?,
	desk_rows: number?,
	focus_panel: boolean?,
	focus_cursor: number?,
	info: string?, -- the open ⓘ's id (lib/info.luau)
	view: View,
	search: any?, -- UTF-8 text buffer; shared by both views, saved
	search_open: boolean?, -- the search editor owns the keys
	-- The agents opened last, newest first (lib/v_row.luau, ＋'s hold). Saved.
	recent: { number }?,
	lane: Lane, -- the phone's active lane and the Mac's cursor lane
	cursor: { [string]: number }, -- lane -> selected pane
	-- The projects view's cursor on a past session's line (its file): then
	-- `cursor.projects` is nil. Saved.
	cursor_file: string?,
	-- Whether the projects view draws its cursor line (lib/cursor_mark.luau):
	-- only once a key moved or showed it, until a tap or a view change. Never
	-- saved, so the phone never draws it.
	cursor_keys: boolean?,
	open: number?, -- the pane whose card is open
	crew_pick: { [number]: number }?,
	crew_active: number?,
	-- The tab the open card followed its agent to (roster.luau `repair`): it
	-- holds only while that card is open, and is not saved.
	crew_follow: { root: number, pane: number }?,
	-- Whether the projects view opened that card, in place of the agent's line
	-- in its project card. nil: the agents view opened it, so the projects view
	-- shows no open card (`Contracts.open_pane`).
	open_in_projects: boolean?,
	-- The projects whose cards are folded to their header (a tap on it), by
	-- project name ("" for the unknown project). Saved.
	folded: { [string]: boolean }?,
	header_facts_open: { [string]: boolean }?,
	-- The projects view's layer chips that are on (git, forge and the
	-- providers' ids). Saved.
	layers: { [string]: boolean }?,
	-- Agents (Layers.OWN), while its chip has turned it off.
	-- Saved.
	layers_off: { [string]: boolean }?,
	-- Each layer's facts in the header, in its row and on the new-agent
	-- form's start page, its card in cards by layer and its options, over
	-- the layer's suggestion; the layers' order (lib/layer_views.luau). Saved.
	layer_views: { [string]: { shape: string?, head: { string }?, row: { string }?, start: { string }?, opts: { [string]: string }?, place: string? } }?,
	layer_order: { string }?,
	-- The view menu (lib/view_menu.luau): it is up, the sort's list is open,
	-- the sort's pick count and time (the chip's pop), the layer rows' order
	-- for a drop, and the layer whose sheet is open in its place.
	layers_open: boolean?,
	vm_sort_open: boolean?,
	vm_sort_n: number?,
	vm_sort_at: number?,
	vm_drag_ids: { string }?,
	layer_edit: string?,
	-- Messages of new-agent forms closed without a start (lib/new_kept.luau).
	new_kept: { any }?,
	-- The spheres over find (lib/find_spheres.luau): shown, or folded into
	-- find's eye. Never saved.
	find_spheres: any?,
	-- The project cards' sort (lib/project_sort.luau): its key and whether
	-- it runs the other way. Saved (`sort`).
	vm_sort: string?,
	vm_sort_rev: boolean?,
	-- Each card by layer's line order (lib/line_order.luau), by layer id;
	-- the layer whose list is open; its default key; the last pick's
	-- count, time and layer (the chip's pop). `vm_lines` is saved
	-- (`line_orders`); the rest is not.
	vm_lines: { [string]: { key: string, rev: boolean? } }?,
	vm_lines_open: string?,
	vm_lines_default: { [string]: string }?,
	vm_lines_n: number?,
	vm_lines_at: number?,
	vm_lines_id: string?,
	-- What a projects card stands for: "project" (default) or "layer"
	-- (lib/v_projects.luau Projects.pivot). Saved.
	pivot: string?,
	btw_dismissed: { [string]: boolean }?, -- side questions closed on the card (lib/btw.luau ids)
	-- The open working card's stream (lib/v_stream.luau): `folds` holds the
	-- folds, calls, thoughts and hub rows that are open, as `<pane>:<id>`;
	-- `picks` the pill segment whose hovercard is open, by pane. Saved.
	folds: { [string]: boolean }?,
	picks: { [number]: string }?,
	-- The past sessions being resumed, by session file.
	resumes: { [string]: Resume }?,
	-- Find's closed sessions (0.134.0, lib/archive.luau): `closed_on` the
	-- "+N closed" chip turned on; `closed_refused` it was turned off, so it
	-- does not turn on by itself until the search is cleared.
	closed_on: boolean?,
	closed_refused: boolean?,
	editing: number?, -- the pane whose editor has the focus
	page: PageUi?, -- the project page that is open (lib/v_page.luau); not saved
	-- The working agent whose send waits for you to pick how omp takes it
	-- (Mode): its card shows the choices in place of the send button. Saved.
	choosing: number?,
	drafts: { [string]: Draft }, -- the agents' replies, by pane
	fields: { [string]: Draft }?, -- the questions' fields (lib/field.luau)
	sheet: Sheet?,
	-- The new-agent form that just closed, drawn as it slides down for
	-- C.TIME.leave_ms (`is-leaving`); then nil. Not saved.
	leaving: Sheet?,
	-- The new-agent form that just opened over the roster, which stays drawn
	-- under it as it fades for C.TIME.open_ms (`is-new-opening`); then nil.
	-- Not saved.
	opening: Sheet?,
	new_list_id: number?, -- a fresh scroll area for each opening, even during the previous exit
	full: { pane: number, since: number, id: string, head: string?, text: string?, cut: boolean? }?, -- a pending or answered full-text request (`full_of`); since: the idle spell it asked in; head: the list's text then; cut: the window cut the text at LIMIT.full_text
	notice: { text: string, expires: number }?, -- a short note in the dock ("busy, try again")
	-- The dialogs' answers on their way, by pane. Not saved.
	answers: { [string]: Answering }?,
	-- A swipe deck's undos on their way, by pane, while the list has not
	-- caught up (lib/drawer.luau `send_undos`): the ask (its root id), the
	-- card omp shows once they land (`next`), Start over's (`all`), and when
	-- the last tap went (`at`, epoch s). Not saved.
	deck_undo: { [string]: { ask: string, next: number, all: boolean?, behind: number?, at: number } }?,
	-- The tapped dialog field keeps its key while omp changes dialog steps.
	-- One active field is enough: the roster has one text cursor. Saved as
	-- `question_field` (lib/view_state.luau); its text is in `fields`.
	-- `before`: the options step the field opened from (a note or Other…).
	-- `group`: a form option's note on the card, the field (in the shown tab)
	-- it is on (lib/form_answers.luau).
	answer_input: AnswerInput?,
	-- The open field that a Simul up to 0.485.0 saved (Field.adopt_old).
	old_input: AnswerInput?,
	-- A tap on a form the card could not take (no `ask` call's form for it,
	-- or one that does not match what the pane shows): the open card says
	-- so above the drawer's buttons while that ask (its drawer's root `id`)
	-- waits.
	form_refused: { pane: number, question: string, id: string, at: number }?,
	-- A role switch from a card's menu that did not end on its role
	-- (lib/role_switch.luau): the open card's reply field says why
	-- (`text`) while the session's model and role stay as they were then
	-- (`seen`, RoleSwitch.seen), until the next switch of that pane.
	role_refused: { pane: number, text: string, at: number, seen: string }?,
	-- omp's context and model commands picked from a card's menu while its
	-- agent waits on a dialog, by pane: they go once it answered
	-- (lib/after_dialog.luau). Not saved.
	after_dialog: { [string]: { act: string, value: string, label: string, session: string?, at: number } }?,
	-- By pane, the reply field's mark (its id) whose note a tap opened or
	-- closed (lib/composer_mark.luau). Not saved.
	mark_flip: { [string]: string }?,
	-- A multi-select question's checks while you make them, by pane, with the
	-- question they belong to (the list's `picked` at the first tap). Saved.
	checks: { [string]: { question: string, ask: string?, picked: { boolean } } }?,
	-- What a reply asks, marked on it (lib/asks.luau): the tray's state by
	-- pane, and the pop-out open by a mark. Not saved.
	asks: { [string]: AskUi }?,
	ask_pop: { pane: number, n: number, turn: string }?,
	-- The card whose dialog takes the keys (lib/ask_keys.luau): its cursor's
	-- stop on the question it was on. Not saved.
	ask_keys: AskKeys?,
	-- Notes on their way to omp, by pane (lib/saving.luau). Not saved.
	saving: { [string]: Saving }?,
	gen: string, -- this block generation
	counter: number, -- next action number (saved)
}

-- A quick action (0.91.0; user, 2026-11-11, after the quick prototype: "card
-- a, settings p"): its button text, what it sends, the states a card shows it
-- in (lib/quick.luau), and how it goes to a working agent: `nil` now (a
-- steer), `after` its turn (omp's follow-up queue).
export type When = "asks" | "choice" | "open" | "offers" | "done" | "failed" | "blocked" | "long" | "context" | "working" | "turn" | "undone"
export type QuickAction = { label: string, prompt: string, when: { When }, mode: ("after")? }

export type Settings = {
	sound: boolean,
	-- List the agents of the other Tern windows too, and act on them (user,
	-- 2026-11-04: "its probably worth building the feature and having a user
	-- toggle"). Each window then publishes its whole list.
	all_windows: boolean,
	-- Desktop lanes beside an open card: normal, dim, or compact (headers only).
	other_lanes: string?,
	-- A finished turn the classifier reads as a report (it found no request)
	-- leaves the queue by itself (user, 2026-11-07: "default stay,
	-- experimental dismiss setting"); WModel.auto_dismissals. Off by default.
	auto_dismiss: boolean,
	-- The open card marks what its reply asks, where the agent wrote it, and
	-- a tap answers it in the field (lib/asks.luau). On by default; it needs
	-- the classifier (Asks.on).
	ask_marks: boolean?,
	-- Asks the public repository once a day for a newer version
	-- (lib/update.luau). On by default.
	update_check: boolean?,
	-- Installs minor and patch releases when update checks are on. Off by default.
	update_auto: boolean?,
	-- Pins the panes of Needs you so Tern does not hibernate them
	-- (lib/keep_awake.luau). On by default.
	keep_awake: boolean?,
	-- Carries `simul_message` between this machine and the hosts its windows
	-- show (lib/remote_mail.luau). Off by default.
	remote_messages: boolean?,
	return_key: string?,
	-- The omp role (`@smol`, the default: CLASSIFY.model) or model selector
	-- the classifier asks, or `off`: phrase rules only (Contracts.read_model,
	-- lib/model_pick.luau). Read by the host half.
	classify_model: string?,
	-- The colour scheme of the rail's pips, the card's reason pill and the
	-- projects view's reason glyph (Contracts.CHOICES, lib/palette.luau).
	palette: string?,
	-- Snooze (0.79.0): the alert time in minutes of cache left ("5" default;
	-- a snoozed card wakes then, and since 0.83.0 sets its own), and what then
	-- happens to a card marked done: `stay` (default; the idle lane's rail pip
	-- and count turn red) or `back` (it wakes into the queue, once a spell,
	-- when it was dismissed before that time: Snooze.to_wake).
	snooze_alert: string?,
	snooze_return: string?,
	-- On the phone, Tern's own top bar goes while the roster is on screen
	-- (0.168.0; user, 2026-11-18: "deploy the top-bar hide (configurable)",
	-- then "works! make it default"); base.css, root class `is-barless`. On
	-- by default since 0.169.0.
	bar_hide: boolean?,
	-- On the phone, your first message in a pane you opened from Simul brings
	-- the phone back to Simul (lib/way_back.luau). On by default.
	phone_return: boolean?,
	-- Whether a roster starts at "Follow Focus" and the window's export and
	-- jumps take the Focus's spheres (0.234.0; user, 2026-11-25: "build the
	-- follow mac focus setting, on by default"). Off: Simul still reads the
	-- Focus for the Focus table in Settings › Projects, but no view follows
	-- it; a roster starts at "All" and keeps "All" or "Choose" across Focus
	-- changes (lib/focus_view.luau). Nil reads as on. Since 0.244.0 the Spheres
	-- menu turns it (Follow Focus, Stop following Focus); Settings has no switch.
	follow_focus: boolean?,
	-- Which banners announce an agent while the roster is the focused pane of
	-- the tab shown (0.173.0; user, 2026-11-19: "separate to two toggles, one
	-- for simul and one for tern ... a no banner at all case (zen-like
	-- mode)"). `arrival_banner` (Contracts.CHOICES; 0.387.0, user,
	-- 2026-12-12: "banners only show when in needs you. id like to extend
	-- this to other screens, and make configurable"): Simul's own banner for
	-- a card that comes into the needs-you lane (lib/arrival.luau),
	-- `everywhere` (default; also over Arena, Kit, a project page and the
	-- other lanes), `lane` (Needs you only, as before 0.387.0) or `off` (the
	-- card's sheen, badge and rail pulse stay). The boolean it was reads as
	-- `everywhere` (true) or `off` (false). `tern_banners`: `hide` (default)
	-- Tern's finished, failed and waiting banners and needs-you cards (root
	-- class `is-tern-quiet`, base.css) or `show` them. `fallback` went in
	-- 0.387.0 (user, 2026-12-12: "drop fallback"): Tern 0.9.52's needs-you
	-- cards stay until answered, so they came and went with every field and
	-- sheet; it reads as `hide`.
	arrival_banner: string?,
	tern_banners: string?,
	-- The Mac dock's key hints (0.262.0, lib/hints.luau): `learn` (default;
	-- a hint goes once its key is learned), `always` or `off`.
	key_hints: string?,
	-- The start budget (0.198.0; user, 2026-11-21: one global number, on
	-- with a sensible default): the tokens a new agent should start with at
	-- most, `32000` (default; omp's own start is about 20k, so a project
	-- trips it when it adds about 10k), another count or `off`
	-- (Contracts.CHOICES, Contracts.budget). A start over it is a failing
	-- check (lib/checks.luau), and the Context layer draws it as a mark
	-- across every bar (lib/health_layers.luau).
	start_budget: string?,
	discovery: string?, -- "7", "30" or "off" (default)
	-- The quick actions, in card order (Contracts.read_actions); defaults: ACTIONS.
	actions: { QuickAction },
	-- The original image path stays even when the project uses an initial or icon.
	logos: { [string]: string }?,
	mark_kinds: { [string]: string }?, -- Mark.kind; absent: a legacy logo, else "auto"
	mark_icons: { [string]: string }?, -- selected glyph, including while another mark is active
	-- The new projects folder (0.92.0; lib/new_folder.luau `read_setting`):
	-- `~`, `~/…` or `/…`; nil: SIMUL_ROOTS, else the home folder.
	project_root: string?,
	-- What a project's page sets (lib/v_page.luau; each is project name -> value,
	-- Contracts.read_colors, read_pins, read_primary; absent: none): a colour
	-- 1..8 in place of the one its name gives (Model.color), a pin that puts its
	-- card first in the projects view, and its primary folder (an absolute path
	-- that is still one of its folders), where its plus starts an agent.
	colors: { [string]: number }?,
	pins: { [string]: boolean }?,
	primary: { [string]: string }?,
	display_names: { [string]: string }?, -- canonical project name -> display name
}

-- The setting choices in display and key order. The settings sheet draws
-- each as a segmented row (`choice=<name>:<value>`), ← → step through it,
-- and the window accepts only these values.
Contracts.CHOICES = {
	return_key = { { "auto", "Auto" }, { "send", "Send" }, { "newline", "New line" } },
	palette = { { "signal", "Signal" }, { "multicolour", "Multicolour" }, { "mono", "Mono" } },
	snooze_alert = { { "5", "5m" }, { "2", "2m" }, { "10", "10m" }, { "15", "15m" } },
	snooze_return = { { "stay", "Stay idle" }, { "back", "Return" } },
	other_lanes = { { "normal", "Normal" }, { "dim", "Dim" }, { "compact", "Compact" } },
	key_hints = { { "learn", "Learning" }, { "always", "Always" }, { "off", "Off" } },
	arrival_banner = { { "everywhere", "Everywhere" }, { "lane", "Needs you" }, { "off", "Off" } },
	tern_banners = { { "hide", "Hide" }, { "show", "Show" } },
	start_budget = StartBudget.CHOICES,
	discovery = { { "7", "7 d" }, { "30", "30 d" }, { "off", "Off" } },
} :: { [string]: { { string } } }

-- The start budget in tokens, nil when it is off (Settings.start_budget).
function Contracts.budget(settings: any): number?
	local value = if type(settings) == "table" then Contracts.read_choice("start_budget", settings.start_budget) else nil
	return if value ~= nil and value ~= "off" then tonumber(value) else nil
end

-- `value` when it is one of the choice's values, else its default; nil for a
-- name that is not a choice.
function Contracts.read_choice(name: string, value: any): string?
	local options = Contracts.CHOICES[name]
	if options == nil then
		return nil
	end
	for _, option in options do
		if option[1] == value then
			return value
		end
	end
	return if name == "discovery" then "off" else options[1][1]
end

-- An omp role (`@name`) or model selector (`provider/id`,
-- `provider/id:thinking`, or a name omp matches), with no spaces or control
-- characters, at most 160 bytes. `off` passes too. Keep catalogue ids in
-- sync with START_SELECTOR in omp/simul-feed.ts, including ~ and parentheses.
function Contracts.model_selector(value: any): boolean
	if type(value) ~= "string" or #value == 0 or #value > 160 then
		return false
	end
	if string.sub(value, 1, 1) == "@" then
		return string.match(value, "^@[%w_%-]+$") ~= nil
	end
	return string.match(value, "^[%w~][%w%._%-/:@~+()]*$") ~= nil
end

-- The `classify_model` setting: `value` when it is a role, a selector or
-- `off`, else the default.
function Contracts.read_model(value: any): string
	return if Contracts.model_selector(value) then value else Contracts.CLASSIFY.model
end

local function session_id(v: any): boolean
	return type(v) == "string" and #v > 0 and #v <= 128 and string.match(v, "^[A-Za-z0-9._%-]+$") ~= nil
end

local function irc_text(value: any, limit: number): boolean
	if type(value) ~= "string" or value == "" then return false end
	local len = utf8.len(value)
	return len ~= nil and len <= limit
end

-- The name of the `/collab` guest who began a turn, as the feed sends it.
function Contracts.read_guest(value: any): string?
	return if irc_text(value, 64) and string.find(value, "[%c]") == nil then value else nil
end

-- The same origin shape crosses the feed, the turn store and the agent list.
function Contracts.read_start_irc(value: any): IrcStart?
	if type(value) ~= "table" or not irc_text(value.id, 64) or not irc_text(value.from, 64) then return nil end
	local label = value.label
	if label ~= nil and (not irc_text(label, 200) or string.find(label, "[\r\n\v\f]")
		or string.find(label, "\u{85}", 1, true) or string.find(label, "\u{2028}", 1, true) or string.find(label, "\u{2029}", 1, true)) then return nil end
	return value :: IrcStart
end

-- A lineage as the feed writes it, else nil.
function Contracts.read_lineage(v: any): Lineage?
	if type(v) ~= "table" or not session_id(v.parent_session)
		or type(v.parent_pane) ~= "number" or v.parent_pane <= 0 or v.parent_pane % 1 ~= 0
		or (v.reports_to ~= "parent" and v.reports_to ~= "user")
		or type(v.spawn_id) ~= "string" or #v.spawn_id == 0 or #v.spawn_id > 64 or not string.match(v.spawn_id, "^[A-Za-z0-9_%-]+$")
		or type(v.at) ~= "number" or v.at ~= v.at then return nil end
	return { parent_session = v.parent_session, parent_pane = v.parent_pane, reports_to = v.reports_to, spawn_id = v.spawn_id, at = v.at }
end

-- A choice as `report_key` holds it, else nil.
function Contracts.read_report(row: any): Report?
	if type(row) ~= "table" or (row.reports_to ~= "parent" and row.reports_to ~= "user") or type(row.at) ~= "number" then return nil end
	local cancelled: { string }? = nil
	if type(row.cancelled) == "table" then
		local keys: { string } = {}
		-- No limit: the list grows only with your leaves of this one session,
		-- and a dropped key would make its message wait again.
		for i = 1, #row.cancelled do
			local key = row.cancelled[i]
			if type(key) == "string" and #key <= 80 then table.insert(keys, key) end
		end
		cancelled = if #keys > 0 then keys else nil
	end
	return { reports_to = row.reports_to, at = row.at, cancelled = cancelled }
end

-- When omp session `id` began, in seconds: a UUIDv7 starts with that time.
local function began(id: string): number?
	local high, low = string.match(id, "^(%x%x%x%x%x%x%x%x)%-(%x%x%x%x)%-7%x%x%x%-")
	return if high ~= nil then (tonumber((high :: string) .. (low :: string), 16) :: number) / 1000 else nil
end

-- The choice that holds for `session`: its own key, else that of the nearest
-- session in `forked_from` that has one you made before the next session of
-- that chain began, so an edit of your prompt, a rewind or a fork keeps it and
-- a later tap on the original does not move a fork. `get` is `tern.kv.get`; a
-- read that fails gives none.
function Contracts.choice(get: (string) -> any, session: string, forked_from: { string }?): Report?
	local id: string?, child: string?, i = session, nil, 0
	while id ~= nil do
		local ok, raw = pcall(get, Contracts.report_key(id))
		if not ok then return nil end
		local choice = Contracts.read_report(raw)
		if choice ~= nil then
			if child == nil then return choice end
			-- `at` is the tap's second rounded up (crew_choice).
			local start = began(child)
			if start ~= nil and choice.at - 1 <= start then return choice end
		end
		i += 1
		child, id = id, if forked_from ~= nil then forked_from[i] else nil
	end
	return nil
end

-- Whom an agent reports to now, and the lead's messages your leave
-- cancelled: your choice when it is newer than the lineage, else the
-- lineage. The cancelled messages stay with a newer lineage that reports to
-- you (a leave by your prompt, omp/FEED.md), so none comes back; a new
-- spawn's lineage drops them. Nil, nil when nothing spawned it (it reports
-- to you).
function Contracts.reports_to(lineage: Lineage?, choice: Report?): (ReportsTo?, { string }?)
	if lineage == nil then return nil, nil end
	if choice == nil then return lineage.reports_to, nil end
	if choice.at < lineage.at then return lineage.reports_to, if lineage.reports_to == "user" then choice.cancelled else nil end
	return choice.reports_to, choice.cancelled
end

-- The omp sessions a session continues, nearest first, as the feed writes
-- them (omp/FEED.md `forked_from`), else nil. omp's Edit & resend, Rewind to
-- here, /branch, /fork and a handoff go on in a new session that names the
-- old one; /new names none.
Contracts.FORKED_MAX = 16
function Contracts.read_forked_from(v: any): { string }?
	if type(v) ~= "table" then return nil end
	local out: { string } = {}
	for i = 1, math.min(#v, Contracts.FORKED_MAX) do
		if not session_id(v[i]) then return nil end
		table.insert(out, v[i])
	end
	return if #out > 0 then out else nil
end

function Contracts.read_remote(v: any): Remote?
	if type(v) ~= "table" or type(v.host) ~= "string" or type(v.state) ~= "string" then return nil end
	return { host = v.host, state = v.state, history = if v.history == true then true else nil }
end

-- The agent that stands for omp session `session` among those `ok` takes:
-- the one that runs it, else the one that continues it most closely
-- (`forked_from`; on a tie the lower pane), else nil. A lead's edit of its
-- own prompt moves it to a new session, and its workers still report to it.
-- Never one on another host: a copy of the lead's session there leads nobody here.
function Contracts.stands_for(agents: { [any]: Agent }, session: string, ok: (Agent) -> boolean): Agent?
	local best: Agent?, depth = nil, math.huge
	for _, a in agents do
		if a.remote ~= nil or not ok(a) then continue end
		if a.omp_session == session then return a end
		local at = if a.forked_from ~= nil then table.find(a.forked_from, session) else nil
		if at ~= nil and (at < depth or (at == depth and best ~= nil and a.pane < best.pane)) then best, depth = a, at end
	end
	return best
end

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") or ""
end

local function clip(text: string, max: number): string
	if (utf8.len(text) or #text) <= max then
		return text
	end
	local stop = utf8.offset(text, max + 1)
	return if stop ~= nil then string.sub(text, 1, stop - 1) else text
end

-- The quick actions by default (0.91.0). Several prompts follow Anthropic's
-- "Prompting Claude Fable 5.2" (approvals say what they agree to, finish the
-- whole task, keep users informed, reports for a low-context reader). Their
-- button text is lowercase (kit C9 exception; user, 2026-11-16: "revert all
-- the buttons to lower case").
-- Revision 3 (0.320.0; user, 2026-12-02): specific actions lead and the
-- fallback (go) goes last, so ⌃1 is the likely send; explain only for a
-- long reply; for a report, the steps after it in order (review, show, ship,
-- next?; ship also
-- when the agent offers more; the user gave their text). Button text is short,
-- one word where one word is clear (the user: "i prefer shorter or one word
-- quick actions").
-- Trimmed by the send counts (0.476.0): agree takes decide's place, hand off
-- is left to the card's compaction sheet, test and recap are gone, unblock
-- shows only for a blocker.
Contracts.ACTIONS = {
	{ label = "yes", prompt = "yes", when = { "asks" } },
	{ label = "no", prompt = "No, do not do that. Tell me in two sentences what you would do instead.", when = { "asks" } },
	{ label = "agree", prompt = "All per your recommendations. Where you gave none, choose, go ahead, and tell me what you chose.", when = { "open", "offers" } },
	{ label = "advise", prompt = "Which option do you recommend, and why? Answer in a few sentences, then wait for my choice.", when = { "choice" } },
	{ label = "retry", prompt = "/retry", when = { "failed" } },
	{ label = "unblock", prompt = "This is not a hard blocker. Diagnose it first, then work through it with the access you have: wait and retry, fix the request, or use another tool or source. Stop only for a blocker someone set on purpose.", when = { "blocked" } },
	{ label = "review", prompt = "Have a task subagent review the change against the base. Fix real findings, then re-review. Report when it is clean.", when = { "done" } },
	{ label = "show", prompt = "Show me the change where I can see it: a sandbox, a preview, or screenshots in this chat. Tell me what to check.", when = { "done" } },
	{ label = "ship", prompt = "Ship it: commit this work and release it the way this project does.", when = { "offers", "done" } },
	{ label = "next?", prompt = "What else would you improve, and what should we do next? List the best options by value, with your recommendation and brief rationale.", when = { "done" } },
	{ label = "explain", prompt = "/btw explain your last response for an intelligent but low-context reader. The person reading has not seen your tool calls, your reasoning or the files you opened. Write mostly in the style of ASD-STE100 Simplified Technical English.", when = { "long" } },
	{ label = "status", prompt = "/btw say in a few words what you are doing now and what is left.", when = { "working" } },
	{ label = "wrap up", prompt = "Wrap up: finish the step you are on, then stop. Close with a short recap that stands on its own: what you found, what you did, and what is next.", when = { "working" } },
	{ label = "go", prompt = ".", when = { "undone" } },
} :: { QuickAction }

-- The states in the order the settings show them: key, short name, and what
-- it means. The short names are classifier states: lowercase (kit C9).
Contracts.WHEN = {
	{ key = "asks", short = "asks", long = "the agent asks you for something" },
	{ key = "choice", short = "choice", long = "the agent asks you to pick one option" },
	{ key = "open", short = "open ask", long = "the agent asks an open question or several things" },
	{ key = "offers", short = "offers", long = "the agent offers more or stops early" },
	{ key = "done", short = "done", long = "the agent reports and asks nothing" },
	{ key = "failed", short = "failed", long = "the turn fails" },
	{ key = "blocked", short = "stuck", long = "the agent says it is stuck" },
	{ key = "long", short = "long reply", long = "the reply is long" },
	{ key = "context", short = "context 60%+", long = "context is at least 60% full" },
	{ key = "working", short = "working", long = "the agent is working" },
	{ key = "turn", short = "any turn", long = "a turn ends" },
	{ key = "undone", short = "not done", long = "a turn ends without a report" },
} :: { { key: When, short: string, long: string } }

local KNOWN_WHEN: { [string]: boolean } = {}
for _, w in Contracts.WHEN do
	KNOWN_WHEN[w.key] = true
end

-- One action from what was typed: trimmed and cut to the limits, its states
-- known and in the settings' order. A label alone sends itself, a prompt
-- alone is its own label; neither gives nil (no action).
function Contracts.action(label: string, prompt: string, when: { any }?, mode: any?): QuickAction?
	local l, p = trim(label), trim(prompt)
	if l == "" then
		l = p
	end
	if p == "" then
		p = l
	end
	if l == "" then
		return nil
	end
	local set: { [string]: boolean } = {}
	for _, w in when or {} do
		if type(w) == "string" and KNOWN_WHEN[w] then
			set[w] = true
		end
	end
	local states: { When } = {}
	for _, w in Contracts.WHEN do
		if set[w.key] then
			table.insert(states, w.key)
		end
	end
	return {
		label = trim(clip(l, Contracts.LIMIT.action_label)),
		prompt = trim(clip(p, Contracts.LIMIT.action_prompt)),
		when = states,
		mode = if mode == "after" then "after" else nil,
	}
end

function Contracts.copy_actions(list: { QuickAction }): { QuickAction }
	local out: { QuickAction } = {}
	for _, a in list do
		table.insert(out, { label = a.label, prompt = a.prompt, when = table.clone(a.when), mode = a.mode })
	end
	return out
end

-- A short name for the value of a whole-list setting (`actions`, `pins`,
-- `primary`, each as read from the settings): a save carries the one of the
-- list it was built on, and the window refuses it over another.
function Contracts.built_on(name: string, value: any): string
	local parts: { string } = {}
	if name == "actions" then
		for _, a in value do
			table.insert(parts, a.label .. "\0" .. a.prompt .. "\0" .. table.concat(a.when, ",") .. "\0" .. (a.mode or ""))
		end
	else
		for project, mark in value do
			table.insert(parts, project .. "\0" .. tostring(mark))
		end
		table.sort(parts)
	end
	local text = table.concat(parts, "\1")
	local a, b = 5381, 52711
	for i = 1, #text do
		local byte = string.byte(text, i)
		a = (a * 33 + byte) % 2147483647
		b = (b * 31 + byte) % 2147483629
	end
	return string.format("%d.%08x%08x", #text, a, b)
end

-- Only the writer needs the raw positions: a newer version can leave rows
-- this reader skips, including rows beyond its limit.
local function read_actions(raw: any, slots: { number }?): { QuickAction }
	if type(raw) ~= "table" or type(raw.actions) ~= "table" then
		return Contracts.copy_actions(Contracts.ACTIONS)
	end
	local out: { QuickAction } = {}
	for i, item in raw.actions do
		if #out >= Contracts.LIMIT.actions then break end
		if type(item) == "table" and type(item.label) == "string" and type(item.prompt) == "string" then
			local a = Contracts.action(item.label, item.prompt, if type(item.when) == "table" then item.when else nil, item.mode)
			if a ~= nil then
				table.insert(out, a)
				if slots then table.insert(slots, i) end
			end
		end
	end
	return out
end

-- Read the saved actions in order; only an absent list uses the defaults.
function Contracts.read_actions(raw: any): { QuickAction }
	return read_actions(raw, nil)
end

-- A copy of the default actions, for "defaults" in the settings.
function Contracts.default_actions(): { QuickAction }
	return Contracts.copy_actions(Contracts.ACTIONS)
end

local function same_action(x: QuickAction, y: QuickAction): boolean
	return x.label == y.label and x.prompt == y.prompt and x.mode == y.mode and table.concat(x.when, ",") == table.concat(y.when, ",")
end

-- Whether two action lists hold the same actions in the same order.
function Contracts.same_actions(a: { QuickAction }, b: { QuickAction }): boolean
	if #a ~= #b then return false end
	for i, x in a do
		if not same_action(x, b[i]) then return false end
	end
	return true
end

local function patch_action(raw: any, before: QuickAction, after: QuickAction): any
	local out = table.clone(raw)
	-- An empty text takes its value from the other text on read.
	if before.label ~= after.label or (before.prompt ~= after.prompt and trim(raw.label) == "") then out.label = after.label end
	if before.prompt ~= after.prompt or (before.label ~= after.label and trim(raw.prompt) == "") then out.prompt = after.prompt end
	if before.mode ~= after.mode then out.mode = after.mode end
	if table.concat(before.when, ",") ~= table.concat(after.when, ",") then
		out.when = after.when
		if type(raw.when) == "table" then
			for _, state in raw.when do
				if not KNOWN_WHEN[state] then table.insert(out.when, state) end
			end
		end
	end
	return out
end

-- The one row a save removed or put back, by its place in the list. The list
-- alone cannot tell two actions apart that look the same but hold different
-- unread data. `row`: what the settings held for an action that Undo puts back.
-- A reset replaces the entire stored list, including rows this version skips.
-- Both directions carry that snapshot, or true when the visible list suffices.
export type ActionChange = { remove: number?, insert: number?, row: any?, reset: any?, restore: any? }

-- What `saved` holds for action `n` of `list`; nil when it holds another list.
function Contracts.action_row(saved: any, list: { QuickAction }, n: number): any?
	local slots: { number } = {}
	if not Contracts.same_actions(read_actions(saved, slots), list) then return nil end
	local slot = slots[n]
	return if slot then saved.actions[slot] else nil
end

-- The roster sends a whole list for one edit, move, insertion, deletion or
-- reset. `change` names a removed or restored row, when it explains the whole
-- difference. Without it, match intact rows first, once each. Only a single remaining pair
-- identifies an edit; a replacement list must not inherit metadata by index.
local function patch_actions(raw: any, slots: { number }, before: { QuickAction }, list: { QuickAction }, change: any?): { any }
	if type(change) == "table" then
		local expected, out = table.clone(before), table.clone(raw)
		local remove, insert = change.remove, change.insert
		if type(remove) == "number" and before[remove] then
			table.remove(expected, remove)
			table.remove(out, slots[remove])
		elseif type(insert) == "number" and list[insert] and insert <= #before + 1 then
			local a = list[insert]
			local read = read_actions({ actions = { change.row } })[1]
			table.insert(expected, insert, a)
			table.insert(out, slots[insert] or #out + 1, if read and same_action(read, a) then change.row else a)
		end
		if #expected ~= #before and Contracts.same_actions(expected, list) then return out end
	end
	-- Reserve unchanged positions before looking for moves: an edit can
	-- make its row identical to a later one with different metadata.
	local destination: { number } = {}
	for i, a in list do
		if before[i] and same_action(a, before[i]) then
			destination[i] = i
			list[i] = raw[slots[i]]
		end
	end
	local unmatched, changed = 0, 0
	for i, a in list do
		if destination[i] == i then continue end
		local match: number? = nil
		for j, b in before do
			if not destination[j] and same_action(a, b) then match = j; break end
		end
		if match then
			destination[match] = i
			list[i] = raw[slots[match]]
		else
			unmatched += 1
			changed = i
		end
	end
	if unmatched == 1 and #before == #list then
		for i, b in before do
			if not destination[i] then
				list[changed] = patch_action(raw[slots[i]], b, list[changed])
				break
			end
		end
	end
	if #slots == #raw then return list end
	local out, visible = {}, 1
	for i, row in raw do
		if i == slots[visible] then
			if list[visible] then table.insert(out, list[visible]) end
			visible += 1
		else
			table.insert(out, row)
		end
	end
	for i = visible, #list do table.insert(out, list[i]) end
	return out
end

-- Whether `list` is the built-in list ("Restore defaults" has nothing to do).
function Contracts.is_default_actions(list: { QuickAction }): boolean
	return Contracts.same_actions(list, Contracts.ACTIONS)
end

local function project_key(name: any): boolean
	return type(name) == "string" and name ~= "" and #name <= Contracts.LIMIT.project_key
		and not string.find(name, "%c") and utf8.len(name) ~= nil
end

-- Project settings maps keep valid entries, up to the limit in name order.
local function read_marks(raw: any, keep: (value: any) -> any?, limit: number?): { [string]: any }
	local out: { [string]: any } = {}
	if type(raw) ~= "table" then
		return out
	end
	local count = 0
	for name, value in raw do
		if project_key(name) then
			local kept = keep(value)
			if kept ~= nil then
				out[name] = kept
				count += 1
			end
		end
	end
	local max = limit or Contracts.LIMIT.marks
	if count > max then
		local names = table.create(count)
		for name in out do table.insert(names, name) end
		table.sort(names)
		for i = max + 1, #names do
			out[names[i]] = nil
		end
	end
	return out
end

-- Keep the user's spelling (including ~/ and relative paths). The page reads
-- the file to check its contents; neither a suffix nor an absolute path is required.
function Contracts.logo_path(value: any): string?
	if type(value) ~= "string" or string.find(value, "%c") then return nil end
	local path = trim(value)
	return if path ~= "" and #path <= Contracts.LIMIT.logo_path and utf8.len(path) ~= nil then path else nil
end

function Contracts.read_logos(raw: any): { [string]: string }
	return read_marks(raw, Contracts.logo_path, Contracts.LIMIT.logos)
end

function Contracts.display_name(value: any): string?
	if type(value) ~= "string" then return nil end
	local label = string.match(value, "^%s*(.-)%s*$")
	if not label or label == "" or string.find(label, "%c") then return nil end
	local length = utf8.len(label)
	return if length and length <= Contracts.LIMIT.display_name then label else nil
end

function Contracts.read_display_names(raw: any): { [string]: string }
	return read_marks(raw, Contracts.display_name)
end

function Contracts.project_label(settings: Settings?, name: string): string
	return if settings and settings.display_names then settings.display_names[name] or name else name
end

-- Colours: a whole number 1..Mark.COLOURS.
local function color(value: any): number?
	return if type(value) == "number" and value >= 1 and value <= Mark.COLOURS and value == math.floor(value) then value else nil
end

function Contracts.read_colors(raw: any): { [string]: number }
	return read_marks(raw, color)
end

-- Pins: true.
function Contracts.read_pins(raw: any): { [string]: boolean }
	return read_marks(raw, function(value: any): any?
		return if value == true then true else nil
	end)
end

-- Primary folders: an absolute path of at most LIMIT.logo_path bytes.
function Contracts.read_primary(raw: any): { [string]: string }
	return read_marks(raw, function(value: any): any?
		return if type(value) == "string" and string.sub(value, 1, 1) == "/" and #value <= Contracts.LIMIT.logo_path then value else nil
	end)
end

-- Compare the roster's view before merging anything it cannot read. Older
-- blocks send no base. `value` is the writer's freshly validated list, and
-- `change` the quick action a save removed or put back (ActionChange).
function Contracts.apply_list(saved: any, name: string, value: any, base: string?, change: any?): boolean
	local raw = saved[name]
	local slots = if name == "actions" then {} else nil
	local before = if slots then read_actions(saved, slots) else (Contracts :: any)["read_" .. name](raw)
	if base ~= nil then
		local stored = Contracts.built_on(name, before)
		if stored ~= base then
			-- Equal results do not identify which twin another window removed.
			-- A replacement also needs its own snapshot for Undo.
			local exact = slots and type(change) == "table" and (change.remove or change.reset or change.restore)
			if not exact and stored == Contracts.built_on(name, value) then return false end
			error("the list changed in another window", 0)
		end
	end
	if slots and type(change) == "table" then
		local equal = require("./kv").equal
		if change.reset then
			local expected = if change.reset == true then before else change.reset
			if not Contracts.is_default_actions(value) or not equal(raw, expected) then
				error("the list changed in another window", 0)
			end
			saved.actions = value
			return true
		elseif change.restore then
			local snapshot = if change.restore == true then value else change.restore
			if not equal(raw, Contracts.ACTIONS) or type(snapshot) ~= "table"
				or not Contracts.same_actions(read_actions({ actions = snapshot }, nil), value) then
				error("the list changed in another window", 0)
			end
			saved.actions = snapshot
			return true
		elseif change.remove and change.row ~= nil and not equal(if raw then raw[slots[change.remove]] else nil, change.row) then
			error("the list changed in another window", 0)
		end
	end
	if type(raw) == "table" then
		if slots then
			value = patch_actions(raw, slots, before, value, change)
		else
			-- Only a visible pin or primary folder can have been removed.
			for project, mark in raw do
				if before[project] == nil and value[project] == nil then value[project] = mark end
			end
		end
	end
	saved[name] = value
	return true
end

-- Only fields the person changed travel with the project key.
-- `keep_path` (with kind "file" and no path): the File mark comes back on the
-- image path stored now, which the patch never replaces (the appearance menu's
-- Undo of a kind it changed, lib/page_appearance.luau); there must be one.
export type Appearance = { project: string, label: string?, kind: string?, icon: string?, path: string?, color: number?, keep_path: boolean? }

local function mark_kind(value: any): string?
	return if Mark.valid_kind(value) then value else nil
end

local function mark_icon(value: any): string?
	return if Mark.valid_icon(value) then value else nil
end

-- The wire fields and their backing maps. An empty label or path removes
-- that entry. An explicit kind distinguishes a remembered path from an active logo.
local APPEARANCE_FIELDS: { { field: string, map: string, title: string, read: (any) -> any, limit: number? } } = {
	{ field = "label", map = "display_names", title = "display names", read = Contracts.read_display_names },
	{ field = "kind", map = "mark_kinds", title = "mark choices", read = function(raw: any) return read_marks(raw, mark_kind) end },
	{ field = "icon", map = "mark_icons", title = "icons", read = function(raw: any) return read_marks(raw, mark_icon) end },
	{ field = "path", map = "logos", title = "image paths", read = Contracts.read_logos, limit = Contracts.LIMIT.logos },
	{ field = "color", map = "colors", title = "tile colours", read = Contracts.read_colors },
}

function Contracts.read_appearance_maps(into: any, raw: any, patch: any?)
	for _, f in APPEARANCE_FIELDS do
		-- Clearing the path also depends on the latest explicit kind. No
		-- unrelated legacy map needs validation or a write.
		if patch == nil or (type(patch) == "table" and (patch[f.field] ~= nil or (f.field == "kind" and patch.path == "")
			or (f.field == "path" and patch.keep_path == true))) then
			into[f.map] = f.read(if type(raw) == "table" then raw[f.map] else nil)
		end
	end
end

-- Both the editor and the writer validate. Only the writer has the latest
-- shared maps, so a second roster cannot take the last free entry twice.
function Contracts.appearance(settings: any, value: any): (Appearance?, string?)
	if type(value) ~= "table" or not project_key(value.project) then return nil, "Invalid project name" end
	local change: Appearance = { project = value.project }
	if value.label ~= nil then
		local label = Contracts.display_name(value.label)
		if not label and value.label ~= "" then
			return nil, "Use one line of up to " .. Contracts.LIMIT.display_name .. " characters for the display name"
		end
		change.label = if label and label ~= change.project then label else ""
	end
	if value.kind ~= nil then
		change.kind = mark_kind(value.kind)
		if not change.kind then return nil, "Choose Auto, Sphere, Initial, Icon or File" end
	end
	if value.icon ~= nil then
		change.icon = mark_icon(value.icon)
		if not change.icon then return nil, "Choose a project icon" end
	end
	if value.color ~= nil then
		change.color = color(value.color)
		if not change.color then return nil, "Choose a tile colour from 1 to 8" end
	end
	if value.path ~= nil then
		local path = Contracts.logo_path(value.path)
		if not path and value.path ~= "" then
			return nil, "Use an image path of up to " .. Contracts.LIMIT.logo_path .. " bytes"
		end
		change.path = path or ""
	end
	if change.kind == "file" and change.path == nil and value.keep_path == true then
		-- The stored path, whichever window wrote it, stays as it is.
		local stored = if settings.logos then settings.logos[change.project] else nil
		if type(stored) ~= "string" or stored == "" then return nil, "Choose an image file" end
		change.keep_path = true
	elseif change.kind == "file" and (not change.path or change.path == "") then
		-- The path must be the one the editor actually opened. Using a later
		-- stored path here could select a different file than the preview.
		return nil, "Choose an image file"
	elseif change.path == "" and (change.kind or (settings.mark_kinds and settings.mark_kinds[change.project])) == "file" then
		return nil, "Choose another mark before clearing its image path"
	end
	for _, f in APPEARANCE_FIELDS do
		local map = settings[f.map]
		local field = (change :: any)[f.field]
		if field ~= nil and field ~= "" and map and map[change.project] == nil then
			local count = 0
			for _ in map do count += 1 end
			local max = f.limit or Contracts.LIMIT.marks
			if count >= max then return nil, "Simul can save " .. f.title .. " for at most " .. max .. " projects" end
		end
	end
	return change, nil
end

-- The writer compares with the validated maps but patches the raw ones.
-- The roster applies a patch to its own mutable read.
function Contracts.apply_appearance(settings: any, change: Appearance, maps: any?)
	for _, f in APPEARANCE_FIELDS do
		local value = (change :: any)[f.field]
		if value ~= nil then
			local map = settings[f.map]
			local wanted = if value == "" then nil else value
			if maps then
				if maps[f.map][change.project] == wanted then continue end
				map = if type(map) == "table" then table.clone(map) else {}
				settings[f.map] = map
			end
			map[change.project] = wanted
		end
	end
end

function Contracts.has_appearance(settings: any, change: Appearance): boolean
	for _, f in APPEARANCE_FIELDS do
		local value = (change :: any)[f.field]
		if value ~= nil and (settings[f.map] and settings[f.map][change.project]) ~= (if value == "" then nil else value) then return false end
	end
	return true
end

-- One complete reply of a turn: its text (cut to its end, `cut`), when omp
-- wrote it (`at`, epoch s; nil from a feed writer before 0.367.3) and, for a
-- reply after the turn's first, the kinds of hidden message that came before
-- it (Contracts.AFTER; empty when none was seen).
export type Reply = { text: string, cut: boolean?, after: { string }?, at: number? }

-- One post an asking card's text is made of (lib/transcript.luau
-- `Transcript.ask_posts`): a message's text or an `out://` write, when omp
-- wrote it (epoch s; nil when unknown), `said` for a message, and `own` for
-- the message that holds the ask call. `message`: the assistant entry id;
-- `id`: the tool call id of an `out://` write.
-- `blocks` keeps a multi-block message's original boundaries for the stream.
export type AskPost = { text: string, at: number?, said: boolean?, own: boolean?, message: string?, id: string?, blocks: { string }? }

-- What the open card shows beyond the list (the block fills it for `ui.open`):
-- the whole final message (cut at LIMIT.full_text: `cut`), the whole to-do list
-- and the last tool calls. `unavailable`: the text could not be read.
-- `earlier`: the turn's complete replies before that message, oldest first;
-- `after`: what made omp write that message when it is a later reply.
-- `posts`: an asking card's text as its posts (`text` joins them), and
-- `form_context` whether the open ask's form holds prose of its own
-- (Form.has_context), so the card folds all of them (lib/v_ask_posts.luau).
export type Detail = {
	pane: number,
	earlier: { Reply }?,
	after: { string }?,
	text: string?,
	posts: { AskPost }?,
	form_context: boolean?,
	cut: boolean,
	unavailable: boolean,
	pending: boolean, -- a full-text request is on its way to the home window
	tasks: { Task }?,
	tools: { Tool }?, -- oldest first
	say: string?, -- omp's newest text of the current turn (working only)
	subagents: { Subagent }?,
	subs_cut: SubCut?,
	work: Work?, -- the turn's calls counted (the stream's line for the items it left out)
	stream: Stream?, -- the turn as a stream (working cards)
	jobs: { Job }?, -- omp's background jobs, running first, then recent ones
	cancelled: CancelledAsk?, -- the ask you cancelled, when it ended the turn (idle only)
}

-- The current turn's calls, folded as Tern folds them ("Read ×2 · Bash ×3 ·
-- 2 thoughts"): each tool's count in the order it first ran (omp's tool
-- names, `todo` and `ask` left out), all the calls, the failed ones, the
-- thinking blocks (nil: not counted), when the turn began and when it ended
-- (epoch s; `ended` nil while it works). `whole` is false when only part of
-- the turn was seen (a read that began mid-file, a feed without the count):
-- the counts are then a floor.
export type Tally = { name: string, n: number }
export type Work = {
	kinds: { Tally },
	calls: number,
	failed: number,
	thoughts: number?,
	started: number?,
	ended: number?,
	whole: boolean,
}

-- Layers: what the projects view's layer chips add (lib/layers.luau holds
-- them; tools/layers.sh reads git, forge and repos, the layer providers the
-- rest: docs/reference/layer-providers.md). `git` and `forge` are by folder.
-- LayerGit: `b` the branch (a short commit id when detached), `def` whether
-- it is the repo's default branch, `d` changed paths (untracked too), `a`
-- commits not yet pushed to the upstream (0 without one), `t` the last
-- commit's epoch second (0 with no commit). No behind count: the collector
-- never fetches, so one would be as old as the last fetch.
-- LayerForge: open PRs `pr` and issues `is` of the folder's origin, from
-- GitHub (gh), a Forgejo token, or a provider that fills forge; `u` its
-- repository (`host[:port]/owner/repo`; the port of an https origin only),
-- from Simul's own read only.
-- LayerRepo: a Git repository found near a discovery root or by an omp
-- session. It has a name `n`, folder `c`, last commit time `t`, and latest
-- omp session activity time `session_at`. The feed can also give the
-- session count `s` and newest start day `l` (YYYY-MM-DD, UTC). `f`: a
-- sphere's `discover: "folders"` admitted it (any age; Git or not).
-- LayerProvider: one provider's chip (`id` its file name before the first
-- dot; `label`, `icon`, `title`), its run interval `every` in seconds,
-- whether it can fill forge counts, and its facts by folder: ordered
-- `bits`, each with an optional tone (bad, warn, accent, strong), a
-- hover `title`, and `quiet` when the facts need no look now. `providers` is sorted by id.
-- `have.forge`: whether this machine can fill the forge chip (gh, a Forgejo
-- token or a provider); without it the chip is not shown.
-- Git details: last subject, changed paths in status order, and commits to
-- push (newest first). Forge details: only Simul's read, most recently
-- updated first. Each list has at most eight entries.
export type LayerGit = {
	b: string, def: boolean, d: number, a: number, t: number,
	s: string?, f: { { x: string, p: string, cut: boolean? } }?, c: { { h: string, s: string } }?,
}
export type LayerForge = {
	pr: number, is: number, u: string?,
	prs: { { n: number, t: string, u: string } }?, iss: { { n: number, t: string, u: string } }?,
}
export type LayerRepo = { n: string, c: string, t: number, session_at: number?, included_by: string?, s: number?, l: string?, f: boolean? }
-- LayerLanes: the agents of one folder by lane, as a roster counts them;
-- `done`: of `needs`, `waits`: of `working` (U.dot_state).
export type LayerLanes = { needs: number, working: number, idle: number, done: number?, waits: number? }
-- LayerBit: one fact's text, tone and look; `act` what a tap on it alone
-- does (a built-in's only: the forge counts link to their pages); `solo`:
-- a header pair never takes it (a name, a long label; a branch is solo by
-- its kind).
export type LayerBit = { text: string, tone: string?, kind: string?, act: string?, solo: boolean? }
-- What a layer can give besides its bits (docs/reference/layer-providers.md,
-- "Values and views"), for the
-- shapes its card can take. LayerCol: a value per folder in `vals`, `kind`
-- num (default), money (dollars), meter (0–1), trend (numbers, oldest
-- first), percent (8%), delta (+43%), tokens (1.2B) or age (epoch seconds,
-- `4m ago`); `unit` follows a num or tokens as a word (`14 sessions`),
-- `unit_one` when the value is 1 (`1 session`). LayerTotal: a figure over
-- all folders. LayerView: the card the layer suggests: `shape` list, table
-- or bars, `bar` the column the bars draw (when the row's facts hold no
-- number), `place` where project cards show it (`line`: its facts in the
-- header and no row; `row`; `off`), `facts` the cols whose values are its
-- row's facts and `head` its header's (you can pick others in its sheet).
-- LayerFacts:
-- `tones` a tone per col for the facts drawn from values.
-- LayerOption: a choice the provider offers (`window`: 24h, 7d, 30d); the
-- sheet shows it and the request carries what you chose.
-- Providers support stacks, marks, items and actions since `simul_layer: 2`.
-- Built-ins support them since 0.198.0. A column's `stack` names the columns
-- whose values add up to it. Simul draws them as one stacked bar. `view.mark`
-- draws a line across each stacked bar at `value` (the start budget) and
-- names it `label` in the legend. Folders have `items` and `actions`.
-- The layer card can also give its header `actions` (LayerProvider.actions).
-- LayerAction: a button or a line's tap (lib/layer_act.luau): `draft` opens the new-agent
-- sheet in `cwd` (else the folder's) with `prompt` and never sends; `open`
-- opens the file `path`; `link` opens `url` through Tern's link route;
-- `refresh` runs the source now (Source.refresh) for
-- `cwd`, the folder, or every folder of the card when on its header.
-- `label` may be empty (an icon button); `title` is its tooltip. `key`:
-- found by it, not its place, when the act comes back (a leftover
-- worktree's path).
-- LayerItem: a line under a folder: its text, an optional second line, a
-- tone and its own actions. `key` is stable while the item stands (the act
-- names it). `lead` (a built-in's): a short code before the text in the
-- mono face, muted unless the lead's `tone` colours it (Git's status
-- letter, a commit's hash, a PR's number; lib/v_layer_shapes.luau label).
export type LayerAction = { kind: string, label: string, icon: string?, title: string?, prompt: string?, prompt_from: string?, cwd: string?, path: string?, url: string?, key: string? }
export type LayerItem = { key: string, list: string?, text: string, lead: LayerBit?, sub: string?, tone: string?, mark: string?, tap: LayerAction?, actions: { LayerAction }? }
-- `row` (a built-in's): the id this fact takes in the row slot, where it
-- has another form (Agents' Last session: its age in the header, its line
-- in the row); one line in the sheet stands for both.
-- `lane` (Agents'): a lane whose header form is dots under the name and
-- whose row form is the lines of its agents.
-- `lines`: this col's row form is a list, given per folder in LayerFacts.lines.
-- `solo`: its fact stands alone in the header, never in a pair.
-- `card` (a built-in's): the facts it shows on an own-rows layer's card in
-- cards by layer (Agents' Last session: its age, title and older count);
-- default the col alone (LayerViews.card_facts).
export type LayerCol = { id: string, label: string, kind: string?, unit: string?, unit_one: string?, stack: { string }?, row: string?, lane: boolean?, lines: boolean?, solo: boolean?, card: { string }? }
export type LayerTotal = { label: string, value: string, sub: string?, tone: string? }
-- `row`: a built-in's suggested row slot (Agents: its agent lines and its
-- last-session line); a provider cannot set it (lib/layers.luau view_of).
-- `start`: the facts it suggests for the new-agent form's start page.
export type LayerView = { shape: string?, bar: string?, place: string?, facts: { string }?, head: { string }?, row: { string }?, start: { string }?, mark: { value: number, label: string }? }
-- `lines` holds lists by col id, only for cols with `lines = true`.
export type LayerFacts = { bits: { LayerBit }, title: string?, quiet: boolean?, weight: number?, vals: { [string]: any }?, tones: { [string]: string }?, items: { LayerItem }?, tap: LayerAction?, actions: { LayerAction }?, lines: { [string]: { LayerItem } }? }
export type LayerOption = { id: string, label: string, values: { string }, default: string }
export type LayerProvider = {
	id: string,
	label: string,
	icon: string,
	title: string,
	every: number,
	forge: boolean,
	dirs: { [string]: LayerFacts },
	cols: { LayerCol }?,
	totals: { LayerTotal }?,
	view: LayerView?,
	-- The context it asks for in its describe answer (Layers.CONTEXT),
	-- sorted; nil for none.
	wants: { string }?,
	-- The choices it offers, in id order (describe answer `options`).
	options: { LayerOption }?,
	-- The buttons on its card's header (a run's answer `actions`).
	actions: { LayerAction }?,
	-- It came from a file in the pushed layers folder (Simul runs nothing
	-- for it, so it has no refresh).
	pushed: boolean?,
}
export type LayersHave = { forge: boolean }
export type Layers = {
	git: { [string]: LayerGit },
	forge: { [string]: LayerForge },
	repos: { LayerRepo },
	repos_partial: boolean?,
	providers: { LayerProvider },
	have: LayersHave,
}
-- The chips that are on, by name: built-ins and provider ids.
export type LayersOn = { [string]: boolean }
-- What one tools/layers.sh run was asked for, and the card folders it read.
export type LayersAsk = { git: boolean, forge: boolean, repos: boolean, dirs: { string }? }

-- The carousel's part of a render (lib/carousel.luau `Carousel.decorate`);
-- never saved. `seen` takes each line's signed distance from the open card
-- as it is drawn (key `a<pane>`, a projects view's last line `p1`); `roll`
-- is the step that plays (where each line was, `prev`, the alternating
-- tag, its speed (0 the first, Carousel.SPEEDS) and how long its classes
-- stay, `ms`); `lane` and `at` the agents view's lane with the open card and
-- its place there.
export type CarouselRoll = { at: number, tag: string, prev: { [string]: number }, speed: number, ms: number }
export type CarouselView = {
	seen: { [string]: number },
	roll: CarouselRoll?,
	lane: Lane?,
	at: number?,
}

-- The context every view module receives.
-- `logos`: the projects' logos as image blob ids by project name, made by
-- the roster (BlockCx:blob) from Settings.logos for the projects view, and
-- for a project without a mark of its own the logo found in its folder
-- (`found_logos`: its path by project name), else its sphere's.
-- `sphere_logos`: the spheres' logos that load, as blob ids by sphere
-- name. `sphere_marks`: the logo each project's sphere has, whatever mark the
-- project shows (lib/sphere_logos.luau).
-- `past`: the past sessions by project directory, newest first, without the
-- ones being resumed (lib/past.luau `Past.view`).
-- `summaries`: what the session explorer says of the past sessions it lists,
-- by file (lib/past.luau `Past.summaries`): false when the file gave none,
-- missing while it is read.
-- `images`: image blob ids (and a PNG's size) by file path, for the images
-- the text fields hold (lib/images.luau), made by the roster (BlockCx:blob).
-- `layers`: the layer chips' facts (lib/layers.luau `Layers.view`).
export type ProjectSpheres = { reg: any, agents: { [number]: { string } }, folders: { [string]: { string } } }

export type SphereMark = { sphere: string, path: string }

export type ViewCtx = {
	modal: boolean?, -- a modal layer with no `ui.sheet` covers the view (lib/modal.luau)
	list: List?,
	raw_list: List?, -- correctness work and spheres file editing never use the focus projection
	visible: List?, -- one derived list for filtered lanes and their counts
	focus_folders: { [string]: { string } }?,
	focus_spheres_file: any?, -- the roster's cached spheres Reg; avoids a contracts/spheres cycle
	project_spheres: ProjectSpheres?,
	update: any?, -- lib/update.luau View: the update check's state
	focus_view: RosterFocus?, -- resolved before projection; never written onto the raw list
	focus_ended: { override: any, mode: string? }?, -- a Focus change ended All or Choose (lib/focus_view.luau)
	focus_others: { Other }?, -- roster-only totals; All leaves list identity intact
	focus_counts: any?, -- lib/focus_counts.State; no contracts/model cycle
	matched_projects: { [string]: { Agent } }?, -- nil means no search filter
	-- Value versions for a roster's project projection and probe snapshot.
	-- Contexts that supply their own data can leave these out.
	projects_projection_rev: number?,
	projects_probes_rev: number?,
	projects_filtered_history: boolean?,
	projects_full_layers: boolean?,
	ui: Ui,
	settings: Settings,
	now: number,
	-- tern.now() (ms) when the roster built this context: for motion
	-- timing finer than `now`'s seconds (lib/v_lanes.luau). Test contexts
	-- may leave it out.
	now_ms: number?,
	detail: Detail?,
	logos: { [string]: string }?,
	found_logos: { [string]: string }?,
	closed_logos: { [string]: string }?, -- the logos found in closed sessions' folders, blob ids by folder
	sphere_logos: { [string]: string }?,
	logo_image: ((path: string) -> string?)?, -- reads an image file, gives its blob id (roster.luau `logo_ids`)
	picture: ((path: string, ask: string?) -> { blob: string, size: string? }?)?, -- reads a picture of question `ask` of omp's record (lib/images.luau `Images.load`)
	sphere_marks: { [string]: SphereMark }?,
	-- Apple's Focus symbols as image blob ids by SF Symbol name, made by the
	-- roster (lib/focus_symbols.luau) for the looks the focus file names.
	focus_symbols: { [string]: string }?,
	-- SIMUL_ROOTS as the roster reads it (the settings row's hint).
	roots_env: string?,
	-- The host's probes by folder (kv `probes_v1`, lib/probe.luau), read by the
	-- roster while a project's page is open (lib/v_page.luau).
	probes: { [string]: any }?,
	model_roles: { [string]: string }?, -- omp roles (kv `model_roles`), snapshotted when the new-agent form opens
	model_cycle: { string }?, -- omp's Ctrl+P role order (kv `model_cycle`, lib/model_role.luau `ModelRole.order`)
	omp_keys: any?, -- omp's model and thinking chords (lib/omp_keys.luau), read with the roles
	past: { [string]: { PastSession } }?,
	-- Find's closed sessions (lib/search.luau Closed); nil with no search.
	closed: { all: { ClosedSession }, on: boolean, auto: boolean, orphans: { ClosedSession } }?,
	summaries: { [string]: PastSummary | false }?,
	images: { [string]: { blob: string, size: string?, fresh: boolean? } }?, -- fresh: pasted a moment ago (its tile scales in)
	pasting: { [any]: number }?, -- field buffer -> clipboard images still being saved for it (a spinning tile each); nil when none
	-- What changed a moment ago, for an animation that plays once as its node
	-- appears (user, 2026-11-04, "all of them"): the cards that came into the
	-- needs-you lane, the lanes whose count went up, the cards being dismissed.
	-- The roster notes them from one list to the next, never on a reload.
	arrived: { [number]: boolean }?,
	bumped: { [string]: boolean }?,
	leaving: { [number]: boolean }?,
	-- The live fold marks for input, including before the next render.
	leaving_at: { [number]: number }?,
	-- Stops on their way (a stop's tap or `i`, until the window's answer):
	-- the stop control breathes and takes no tap (lib/v_card.luau).
	stopping: { [number]: boolean }?,
	-- Closes waiting for their undo time (lib/close_undo.luau), by pane: the
	-- lanes leave these cards out. `undo`: the newest, for the row's Undo
	-- (lib/v_row.luau); `gen` keys its draining parts, `count` the closes.
	held: { [number]: { title: string, gen: number } }?,
	undo: { pane: number, title: string, gen: number, count: number, age: number, dial: { place: string?, age: number } }?,
	-- The idle lane's closed sessions (lib/recent_closed.luau, newest first),
	-- whether one came after the last open fold, whether their fold line is
	-- open and whether it shows them all (lib/v_recent_closed.luau).
	recent_closed: { rows: { any }, new: boolean, open: boolean, all: boolean }?,
	-- Rows a copy came from a moment ago (a check pops on each) and the agents
	-- the new-agent form started a moment ago (their card drops in), by node
	-- key stem: "a<pane>", "g<pane>", "p<box>", "s<box>"; panes.
	copied: { [string]: number }?, -- row key stem -> the copy's stamp (ms)
	started: { [number]: boolean }?,
	-- The started cards whose drop-in still plays (Fx.DROP_MS): the lanes'
	-- layout transition waits for them (lib/v_lanes.luau `hand_motion`).
	dropping: { [number]: boolean }?,
	-- The cards that came into the needs-you lane a moment ago and their
	-- banners (lib/arrival.luau `Arrival.view`), once per render.
	arrival: any?,
	layers: Layers?,
	-- The classifier's last failure (kv `classifier_v1`), read by the roster
	-- while the settings sheet is open.
	classifier: ClassifierFailure?,
	-- The classifier's last calls (kv `classifier_stats_v1`), read likewise.
	classify_stats: ClassifyStats?,
	-- Tern's own alert settings (lib/tern_prefs.luau, kv `tern_prefs_v1`, the
	-- window writes them); read only while the settings sheet is open.
	tern_prefs: { [string]: boolean }?,
	-- Chosen repository projects in view. Their names already distinguish
	-- them from other projects, including projects outside the current focus.
	repo_projects: { LayerRepo }?,
	-- The open card's side question (lib/btw.luau), read by the roster.
	btw: { pane: number, record: any }?,
	-- (Tern 0.9.27: it fades a dropped keyed node itself; no ghost needed.)
	-- The carousel's distances, roll and place (lib/carousel.luau).
	carousel: CarouselView?,
	new_project_path: string?, -- the project card to reveal with this draw (lib/v_new.luau)
	-- The card's own answers to forms by pane (roster.forms,
	-- lib/form_answers.luau), for the ✓ on the tabs of omp's drawer in the
	-- open card (lib/v_drawer.luau).
	forms: { [number]: any }?,
	-- A card's node path as the roster finds it (roster.luau `card_path`), for
	-- the paths of the drawer's rows and fields.
	card_path: ((agent: Agent) -> string)?,
	-- The open card's conversation (lib/history.luau `Source`), which its text
	-- draws (lib/v_history.luau), and that card's path where it is known before
	-- the draw.
	history: any?,
	open_path: string?,
	-- The roster's own `ui`: a crew member's view draws with a copy of it
	-- (lib/v_crew.luau), and the drawer keeps its state by the roster's
	-- (lib/v_drawer.luau).
	ui_root: Ui?,
}

-- Node paths ------------------------------------------------------------------

-- `cx:frame({ { "reveal", path, "nearest" | "start" } })` needs DOT paths of
-- keyed nodes; slash paths do nothing and still return success (wave 0). Tern
-- applies one reveal per frame (the roster sends them one per tick). The keys:
-- main > app (class ar-app) > note | row (the one row) | body > lanes > a | b >
-- <lane> > body > inner > a<pane>; the projects view: main > app > body >
-- projects > inner > c<k> (a column) > p<i> > new (the plus's hidden editor) | r<n> (a session being
-- resumed) | a<pane> | past (the last past session, with its `N older`
-- button) (a card open in place has the key of its line, `a<pane>`, in the
-- same parent).
local STACK: { [string]: string } = { needs = "a", working = "a", idle = "b" }

-- Whether the keys are on the idle lane's line of closed sessions: no card is
-- open or selected then.
function Contracts.on_closed(ui: Ui): boolean
	return ui.closed_cursor == true and ui.view == "agents" and ui.lane == "idle" and ui.open == nil
end

Contracts.PATH_CLOSED = "main.app.body.lanes." .. STACK.idle .. ".idle.body.inner.rc-fold"

function Contracts.path_card(lane: Lane, pane: number): string
	return string.format("main.app.body.lanes.%s.%s.body.inner.a%d", STACK[lane], lane, pane)
end

function Contracts.path_editor(lane: Lane, pane: number): string
	return Contracts.path_card(lane, pane) .. ".reply.editor"
end

function Contracts.path_project_agent(col: number, index: number, pane: number): string
	return string.format("main.app.body.projects.inner.c%d.p%d.a%d", col, index, pane)
end

-- A project card's last line: its newest past session and the `N older` button.
function Contracts.path_past(col: number, index: number): string
	return string.format("main.app.body.projects.inner.c%d.p%d.past", col, index)
end

-- The pane whose card is open in the view on screen: the agents view shows
-- `ui.open`; the projects view only a card opened in it (`ui.open_in_projects`),
-- in place, so a card the agents view opened does not show there.
function Contracts.open_pane(ui: Ui): number?
	if ui.view == "projects" and ui.open_in_projects ~= true then
		return nil
	end
	if ui.view == "agents" and ui.open ~= nil and ui.crew_active ~= nil then return ui.crew_active end
	return ui.open
end

--- The full-text request made in `agent`'s current spell: an answer from an
--- earlier one is of an older turn, and nothing clears it once its card
--- closed. Every reader of `ui.full` by pane goes through this.
function Contracts.full_of(ui: Ui, agent: { pane: number, since: number })
	local full = ui.full
	return if full ~= nil and full.pane == agent.pane and full.since == agent.since then full else nil
end

--- The whole last message held for idle `agent`. Its start can move while the
--- message stays (a resumed session, a turn with no reply), and no open card
--- asks again then: the same text in the list is the same message.
function Contracts.full_message(ui: Ui, agent: { pane: number, since: number, text: string? }): string?
	local full = ui.full
	if full == nil or full.pane ~= agent.pane or (full.since ~= agent.since and (full.head == nil or full.head ~= agent.text)) then
		return nil
	end
	return full.text
end

-- The key of the scroller with the open card's question, for its fields' paths
-- (`…a<pane>.scroll.inner.ask`): a step to an old turn draws the text, and the
-- question at its end, in a new one (lib/v_history.luau `other_key`).
function Contracts.ask_box(ui: Ui, pane: number): string
	local all: any = (ui :: any).history
	local st: any = if all ~= nil and all.shown == pane then all.cards[pane] else nil
	return if st ~= nil and st.base == "scroll" and st.box ~= nil then st.box else "scroll"
end

-- The key of a question's node in that scroller. A crew card shows one member
-- after the other at the same path, so a worker's question names its pane: a tap
-- on its field never opens the field of the member that the card shows next.
function Contracts.ask_key(agent: Agent): string
	return if agent.crew ~= nil and agent.crew ~= agent.pane then "ask-" .. tostring(agent.pane) else "ask"
end

-- Whether `pane`'s open card is what the view on screen draws: its open
-- card, with no project page, no Kit and no sheet (the new-agent form hides
-- the roster; the others cover it) over it. A line on that card (a send's
-- outcome, omp's errors on a form) needs no notice to repeat it.
function Contracts.card_on_screen(ui: Ui, pane: number): boolean
	return ui.page == nil and ui.sheet == nil and not (ui.view == "projects" and (ui :: any).arena_kit == true) and Contracts.open_pane(ui) == pane
end

-- A sheet row's node path. `group` is the key of a list the row sits in
-- inside the settings body (`qa` the quick actions, `bx` the spheres: their
-- `drag` containers, lib/v_sheets.luau `row_path`).
function Contracts.path_sheet_row(n: number, kind: SheetKind, group: string?): string
	return (if kind == "settings" then "layer.scrim.sheet.content.body.inner." .. (if group ~= nil then group .. "." else "") .. "row-" else "layer.scrim.sheet.body.row-") .. tostring(n)
end

-- Root classes on `ar-app` (CSS decides the layout; the phone shares the state):
-- `is-view-agents` | `is-view-projects`, `is-lane-<lane>`, `is-all-clear`,
-- `is-replying` (an agent's reply or dialog field takes the keys).
function Contracts.root_class(ui: Ui, list: List?): string
	local parts = { "ar-app", "is-view-" .. ui.view, "is-lane-" .. ui.lane }
	if list ~= nil and list.facts.counts.needs == 0 then
		table.insert(parts, "is-all-clear")
	end
	if ui.editing ~= nil then
		table.insert(parts, "is-replying")
	end
	-- A field in the one row (find's, or the new-agent form's search) keeps
	-- the row shown at any size: `Contracts.narrow` reads the pane's
	-- rows too, where the CSS reads the window's height (`max-height`).
	local sheet: any = ui.sheet
	if ui.search_open == true or (sheet ~= nil and sheet.kind == "new" and sheet.row == true and (sheet.step or 1) == 1) then
		table.insert(parts, "has-row-field")
	end
	return table.concat(parts, " ")
end


-- An `el` has no inline style, so a number (0 to 100) reaches CSS as two
-- classes, its tens and its ones (base.css): a rule multiplies their sum.
function Contracts.digits(n: number): string
	return " ar-t" .. tostring(n // 10) .. " ar-u" .. tostring(n % 10)
end

-- The pane's width classes, on the root of each region (`ar-app`, the dock's
-- bar, the layer's scrim): `pw-1100` and `pw-900` while the pane is at most
-- about that many px wide. The CSS copies its 1100 and 900 px `@media` blocks
-- under them (tools/pane_css.py), so a roster beside a shell in a 1728 px
-- window (835 px) gets the two stacks, not the four columns `@media` gives
-- for the window. They only add those blocks: the window's `@media` still
-- applies, and the phone's layouts (640 and 520 px, 500 px high) are
-- `@media` alone, because the host learns the pane's size late when the
-- iPhone takes the pane (0.101.0 drew every width from these classes, and a
-- phone showed the wide layout for about 10 s at each open; 2026-11-13).
-- Callers pass the Mac's size (Contracts.desk), not the phone's.
-- Cells are 7.8 x 16.1 px at Tern's default font (sandbox, 2026-11-12: a
-- full tab 1100 px wide is 136 columns, 900 px 111).
local PANE_STEPS: { { number } } = { { 1100, 136 }, { 900, 111 } }
function Contracts.pane_class(cols: number?): string
	local c = cols or 999
	local out = ""
	for _, step in PANE_STEPS do
		if c <= step[2] then
			out ..= " pw-" .. tostring(step[1])
		end
	end
	return out
end

-- One view serves every client of the roster's pane, and Tern gives the
-- pane the size of the client that holds it: while the iPhone holds it,
-- `cx.cols` is the phone's. Pane classes from that size gave the Mac the two
-- stacks and a half-height open card until a Mac key took the pane back
-- (user, 2026-11-18: "when i use simul on mobile, I see the active card on
-- the Mac resize to half it's height"). So the Mac's layout (the pane
-- classes, the lanes' columns and their reading hold, lib/v_lanes.luau)
-- follows the last size that does not look like a phone's (the Return key's
-- guess, lib/return_key.luau: under 65 columns or 25 rows), and what the
-- client in hand needs (the Return key, the narrow row, the menus, the
-- drawers) keeps the current size. The phone loses nothing: its window is
-- its pane, so its `@media` blocks hold the same rules. The Return key alone
-- also asks whether a phone left that size behind (lib/return_key.luau
-- `key_touch`): `touch_since` dates a phone's size by `now` (tern.now() ms);
-- without it a phone's size always counts as touch.
function Contracts.note_size(ui: Ui, cols: number, rows: number, now: number?)
	local ReturnKey = require("./return_key")
	local touch = ReturnKey.touch(cols, rows)
	if not touch then
		ui.touch_since = nil
	elseif ui.touch_since == nil or cols ~= ui.settings_cols or rows ~= ui.settings_rows then
		-- A new size is a client using the pane now.
		ui.touch_since = now
	end
	ReturnKey.clients.small[ui] = if touch then true else nil
	ui.settings_cols, ui.settings_rows, ui.return_touch = cols, rows, touch
	if not touch then
		ui.desk_cols, ui.desk_rows = cols, rows
	end
end

-- A key or a tap: what the client in hand needs follows the size it came
-- with, and at a phone's size the host looks again for a phone
-- (lib/return_key.luau `check`).
function Contracts.note_input(ui: Ui, cols: number, rows: number, now: number)
	Contracts.note_size(ui, cols, rows, now)
	if ui.return_touch then
		require("./return_key").check(now)
	end
end

-- The Mac's size (Contracts.note_size); the current size until the pane
-- first had one that is not a phone's, in this run or a saved one.
function Contracts.desk(ui: Ui): (number?, number?)
	if ui.desk_cols ~= nil then
		return ui.desk_cols, ui.desk_rows
	end
	return ui.settings_cols, ui.settings_rows
end

-- The Mac's size goes into the block's saved value (roster.luau `dump`,
-- `restore`). A plugin reload starts the block again at the pane's current
-- size, which is the phone's while the iPhone holds the pane. Unsaved, the
-- Mac's layout took the phone's 45 columns and drew the two stacks
-- (`pw-1100 pw-900`) until the Mac reported its size again: a key, a click,
-- a resize or the phone leaving does; a scroll does not (user, 2026-12-03:
-- "sometimes when i use simul on ios, on my mac it shifts the working lane
-- under the needs you lane"; reproduced in a fixture sandbox on Tern 0.9.42
-- with the web client at 390 x 844 holding the pane through a reload).
function Contracts.save_desk(ui: Ui): { cols: number, rows: number }?
	if ui.desk_cols == nil or ui.desk_rows == nil then
		return nil
	end
	return { cols = ui.desk_cols, rows = ui.desk_rows }
end

function Contracts.load_desk(ui: Ui, saved: any)
	if type(saved) == "table" and type(saved.cols) == "number" and type(saved.rows) == "number"
		and not require("./return_key").touch(saved.cols, saved.rows) then
		ui.desk_cols, ui.desk_rows = saved.cols, saved.rows
	end
end

-- Whether a pane of this size is narrow: the narrow (640 px) and short (500
-- px) layouts of the CSS, in cells (about 8.3 px a column and 19 px a row in
-- Tern's phone client). The new-agent form's search goes in the row then,
-- and the menus leave out the entries that act in the Mac window.
function Contracts.narrow(cols: number?, rows: number?): boolean
	return (cols or 999) <= 77 or (rows or 999) <= 26
end

-- The command words of omp's test for a shell prompt pasted after `$ `
-- (omp 18.20.3 `SHELL_PROMPT_COMMAND_RE`; `python3` and the like by pattern).
local SHELL_WORDS: { [string]: boolean } = {
	cd = true, sudo = true, git = true, bun = true, npm = true, pnpm = true, yarn = true,
	node = true, cargo = true, go = true, make = true, docker = true, kubectl = true,
}
local SHELL_OPERATORS: { [string]: boolean } = {
	["&&"] = true, ["||"] = true, ["|"] = true, ["2>&1"] = true,
	["<"] = true, [">"] = true, ["<<"] = true, [">>"] = true, ["<>"] = true, ["><"] = true,
}

-- Whether code after a single `$ ` looks like a shell prompt pasted with its
-- `$`, which omp then sends as a message (its `looksLikePastedShellPrompt`):
-- the first line starts with a path or one of SHELL_WORDS, or holds a shell
-- operator as a word of its own; or a line is omp's own status line.
local function pasted_prompt(code: string): boolean
	local first = string.match(string.match(code, "^[^\n]*") or "", "^%s*(.*)$") or ""
	if string.match(first, "^%.?%.?/") ~= nil or string.sub(first, 1, 2) == "~/" then
		return true
	end
	local word = string.match(first, "^(%S+)")
	if word ~= nil and (SHELL_WORDS[word] or string.match(word, "^python%d*$") ~= nil) then
		return true
	end
	for token in string.gmatch(first, "%S+") do
		if SHELL_OPERATORS[token] then
			return true
		end
	end
	return string.match(code, "^%s*in:%s+%d+%s+out:%s+%d+") ~= nil or string.find(code, "\n%s*in:%s+%d+%s+out:%s+%d+") ~= nil
end

-- What omp runs a text as instead of sending it to the model, mirroring its
-- composer (omp 18.20.3 `input-controller.ts`, on the trimmed text): "shell"
-- for `!command` or `!!command` (bash in the agent's pane), "python" for
-- `$ code` or `$$ code` (a sigil then whitespace; `$HOME` is prose, and so is
-- a shell prompt pasted after a single `$`), nil otherwise.
function Contracts.runs_code(text: string): ("shell" | "python")?
	local trimmed = string.match(text, "^%s*(.-)%s*$") or ""
	local bang = string.match(trimmed, "^!!?(.*)$")
	if bang ~= nil and string.find(bang, "%S") ~= nil then
		return "shell"
	end
	local sigil, code = string.match(trimmed, "^(%$%$?)%s(.*)$")
	if code ~= nil and string.find(code, "%S") ~= nil and not (sigil == "$" and pasted_prompt(string.match(code, "^%s*(.-)%s*$") or code)) then
		return "python"
	end
	return nil
end

local function composer_space(c: number): boolean
	-- ECMAScript trim() also strips Unicode spaces and the byte order mark.
	return (c >= 9 and c <= 13) or c == 32 or c == 0xA0 or c == 0x1680 or (c >= 0x2000 and c <= 0x200A)
		or c == 0x2028 or c == 0x2029 or c == 0x202F or c == 0x205F or c == 0x3000 or c == 0xFEFF
end

-- Skip the same separators that omp accepts between a command, mode and focus.
function Contracts.skip_composer_space(text: string, at: number): number
	while at <= #text do
		local c = string.byte(text, at)
		local next_at = at + 1
		if c >= 128 then
			next_at = utf8.offset(text, 2, at) or (#text + 1)
			-- Dispatch receipts keep only a prefix of the original text.
			if utf8.len(text, at, next_at - 1) ~= 1 then break end
			c = utf8.codepoint(text, at)
		end
		if not composer_space(c) then break end
		at = next_at
	end
	return at
end

-- omp trims the argument, but keeps whitespace inside it.
function Contracts.composer_body(text: string, at: number): string
	local first = Contracts.skip_composer_space(text, at)
	local last = #text
	while last >= first do
		local start = if string.byte(text, last) < 128 then last else utf8.offset(text, -1, last + 1)
		if not start or utf8.len(text, start, last) ~= 1 or not composer_space(utf8.codepoint(text, start)) then break end
		last = start - 1
	end
	return string.sub(text, first, last)
end

-- omp's composer expands `?question` at submit. A bare `?` stays ordinary text.
function Contracts.reply_text(program: string?, text: string): string
	if program ~= "omp" then return text end
	local start = Contracts.skip_composer_space(text, 1)
	if string.byte(text, start) ~= 63 then return text end
	local question = Contracts.composer_body(text, start + 1)
	return if question ~= "" then "/btw " .. question else text
end

-- The slash and last byte of the command name, before the arguments. omp
-- splits a command at its first space or `:` (omp's `parseSlashCommand`):
-- when a builtin whose colon form Simul handles runs into other text past a
-- colon (`/switch:x/y`, `/btw:why?`), the name ends before that colon. omp
-- looks names up as typed, so only these lower-case names count; any other
-- text (`/path:12. Please inspect`) is not a command.
local COLON_BUILTINS: { [string]: boolean } = { switch = true, compact = true, handoff = true, btw = true, shake = true }

function Contracts.slash_bounds(text: string): (number?, number?)
	local at = Contracts.skip_composer_space(text, 1)
	local first, last = string.find(text, "^/[%w][%w%-_:]*", at)
	if first and last and (last == #text or Contracts.skip_composer_space(text, last + 1) > last + 1) then
		return first, last
	end
	local colon_first, colon = string.find(text, "^/[%w][%w%-_]*:", at)
	if colon_first and colon and COLON_BUILTINS[string.sub(text, colon_first + 1, colon - 1)] then
		return colon_first, colon - 1
	end
	return nil, nil
end

-- Whether a text is an omp slash command: `/name`, then a space or the end
-- (`/btw` answers beside the turn, `/model` opens its picker in the pane).
function Contracts.is_slash(text: string): boolean
	return Contracts.slash_bounds(text) ~= nil
end

-- Whether omp takes a text as its continue shortcut: `.` or `c` alone (the
-- trimmed text; omp 18.20.3 `input-controller.ts`, outside a /guided-goal
-- interview). omp then resumes the agent with a hidden directive of its own
-- and shows no message of yours.
function Contracts.continues(text: string): boolean
	local trimmed = string.match(text, "^%s*(.-)%s*$") or ""
	return trimmed == "." or trimmed == "c"
end

-- Whether omp runs a text the moment its composer submits it, also while
-- the agent works, and never shows it as a message: a slash command
-- (`is_slash`), code (`runs_code`) or the continue shortcut (`continues`).
-- Tern's `ask` must never carry code to omp: omp starts no turn for it, so
-- Tern holds the prompt as pending, lists the agent as working, and refuses
-- every later `ask` ("agent already has a pending prompt"; probed with
-- `!echo` in a Tern 0.9.22 sandbox, 2026-11-16).
function Contracts.is_command(text: string): boolean
	return Contracts.is_slash(text) or Contracts.runs_code(text) ~= nil or Contracts.continues(text)
end

return Contracts
