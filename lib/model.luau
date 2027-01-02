--!strict
-- Block-side presentation model (wave 1, Model slice). Reads the window's list
-- (lib/contracts.luau `List`) and derives what the views draw. Pure: no `tern`
-- calls, so tests/model.test.luau runs it with plain `luau`.

local AskKeys = require("./ask_keys")
local C = require("./contracts")
local Palette = require("./palette")
local Cold = require("./cold")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Model = {}

-- Both the window's agents and the roster's agents carry a pane id.
function Model.by_pane<T>(agents: { T }?, pane: number?): T?
	if agents == nil or pane == nil then return nil end
	for _, agent in agents do
		if (agent :: any).pane == pane then return agent end
	end
	return nil
end

export type Project = {
	name: string, -- "" for the unknown project
	color: number, -- 1..8, stable per name
	cwd: string?, -- the directory `+ new` uses; nil disables `+ new`
	repo: boolean?, -- true only for a chosen repository with no existing project
	agents: { C.Agent },
	needs: number,
	working: number,
	idle: number,
	deadline: number?, -- the earliest cache deadline of its needs-you agents
	outdated: number,
}

-- Reading ----------------------------------------------------------------------

-- A kv value comes from JSON, where null is `tern.json.null`: a truthy value
-- that is not nil. So every reader checks the type and treats any other value
-- as absent.
local function num(v: any): number?
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return nil
end

local function str(v: any): string?
	if type(v) == "string" then
		return v
	end
	return nil
end

-- omp's guesses (Agent.guesses): two to C.LIMIT.guesses strings, or nil.
local function guess_list(v: any): { string }?
	if type(v) ~= "table" then
		return nil
	end
	local out: { string } = {}
	for _, guess in v do
		if type(guess) == "string" and guess ~= "" and #out < C.LIMIT.guesses then
			table.insert(out, guess)
		end
	end
	return if #out >= 2 then out else nil
end

-- A list of pane numbers (a crew snooze's members), or nil.
local function pane_list(v: any): { number }?
	if type(v) ~= "table" then
		return nil
	end
	local out: { number } = {}
	for _, pane in v do
		if num(pane) ~= nil and #out < 32 then
			table.insert(out, pane)
		end
	end
	return if #out > 0 then out else nil
end

local function bool(v: any): boolean?
	if type(v) == "boolean" then
		return v
	end
	return nil
end

local function tbl(v: any): { [any]: any }?
	if type(v) == "table" then
		return v
	end
	return nil
end

local function read_spheres(v: any): { string }?
	if type(v) ~= "table" then return nil end
	local name = v[1]
	return if type(name) == "string" and #name <= 32 and string.match(name, "^[a-z0-9][a-z0-9_%-]*$") then { name } else {}
end

-- omp's compaction method ids (C.Agent.cold_plan), at most 8; others are dropped.
local function read_methods(v: any): { string }?
	if type(v) ~= "table" then return nil end
	local out: { string } = {}
	for _, id in v do
		if type(id) == "string" and #id <= 32 and #out < 8 then table.insert(out, id) end
	end
	return out
end

-- role -> model selector (C.Agent.role_overrides); bad entries are dropped.
local function read_selectors(v: any): { [string]: string }?
	if type(v) ~= "table" then return nil end
	local out: { [string]: string } = {}
	for role, selector in v do
		if type(role) == "string" and type(selector) == "string" and #role <= 64 and #selector <= 200 then
			out[role] = selector
		end
	end
	return out
end

local LANES: { [string]: boolean } = { needs = true, working = true, idle = true }
local STATES: { [string]: boolean } = { working = true, waiting_input = true, idle = true, exited = true, parked = true }
local KINDS: { [string]: boolean } = {
	undrawn = true, cut_off = true, dialog = true, waiting = true, failed = true, blocked = true, asks = true, offers = true,
	done = true, unsure = true, finished = true, awaits = true, not_taken = true, unanswered = true,
	midturn = true,
}
local SOURCES: { [string]: boolean } = { signal = true, classifier = true, rules = true }
local TONES: { [string]: boolean } = { warm = true, expiring = true, cold = true, unknown = true }

-- The classifier's requests (C.Request): each a `quote` (cut at LIMIT.need
-- characters; empty when the classifier's quote was not copied text) and a
-- `kind` of C.REQUEST_KINDS; at most LIMIT.requests; nil when none is sound.
local function read_requests(v: any): { C.Request }?
	local list = tbl(v)
	if list == nil then
		return nil
	end
	local out: { C.Request } = {}
	for i = 1, #list do
		local item = tbl(list[i])
		local quote, kind = if item ~= nil then str(item.quote) else nil, if item ~= nil then str(item.kind) else nil
		if #out >= C.LIMIT.requests then
			break
		end
		if quote ~= nil and kind ~= nil and C.request_group(kind) ~= nil then
			if (utf8.len(quote) or #quote) > C.LIMIT.need then
				local stop = utf8.offset(quote, C.LIMIT.need + 1)
				quote = if stop ~= nil then string.sub(quote, 1, stop - 1) else quote
			end
			local need = if item ~= nil then str(item.need) else nil
			local answer = if item ~= nil then C.request_answer(item.answer) else nil
			local options = if item ~= nil then C.request_options(item.options, answer) else nil
			table.insert(out, {
				quote = quote,
				kind = kind :: C.RequestKind,
				need = if need ~= nil and (utf8.len(need) or #need) <= C.LIMIT.need then need else nil,
				required = if item ~= nil and type(item.required) == "boolean" then item.required else nil,
				only_user = if item ~= nil and type(item.only_user) == "boolean" then item.only_user else nil,
				answer = answer,
				options = options,
				recommended = if item ~= nil then C.request_recommended(item.recommended, options, answer) else nil,
			})
		end
	end
	return if #out > 0 then out else nil
end

-- An earlier turn's requests (C.Earlier): nil unless it has a sound request.
local function read_earlier(v: any): C.Earlier?
	local t = tbl(v)
	local requests = if t ~= nil then read_requests(t.requests) else nil
	if t == nil or requests == nil then
		return nil
	end
	return { at = num(t.at), requests = requests }
end

local function read_reason(v: any): C.Reason?
	local t = tbl(v)
	if t == nil then
		return nil
	end
	local kind, source = str(t.kind), str(t.source)
	if kind == nil or source == nil or not KINDS[kind] or not SOURCES[source] then
		return nil
	end
	return {
		kind = kind :: C.ReasonKind,
		source = source :: C.ReasonSource,
		need = str(t.need),
		confidence = num(t.confidence),
		open_todos = num(t.open_todos),
		requests = read_requests(t.requests),
		earlier = read_earlier(t.earlier),
		at = num(t.at),
	}
end

local STEPS: { [string]: boolean } = { question = true, custom = true, note = true, review = true, hidden = true, console = true }

-- A dialog's live part (C.Live): nil unless its step and flags are sound.
local function read_live(v: any): C.Live?
	local t = tbl(v)
	if t == nil then
		return nil
	end
	local step = str(t.step)
	if step == nil or not STEPS[step] or type(t.multi) ~= "boolean" or type(t.other) ~= "boolean" then
		return nil
	end
	local picked: { boolean } = {}
	local list = tbl(t.picked)
	if list ~= nil then
		for i = 1, #list do
			picked[i] = list[i] == true
		end
	end
	local answers: { { k: string, v: string } }? = nil
	local rows = tbl(t.answers)
	if rows ~= nil then
		local out: { { k: string, v: string } } = {}
		for i = 1, #rows do
			local row = tbl(rows[i])
			local k, val = if row ~= nil then str(row.k) else nil, if row ~= nil then str(row.v) else nil
			if k ~= nil and val ~= nil then
				table.insert(out, { k = k, v = val })
			end
		end
		answers = out
	end
	local note: { n: number, text: string }? = nil
	local held = tbl(t.note)
	if held ~= nil and num(held.n) ~= nil and str(held.text) ~= nil then
		note = { n = num(held.n) :: number, text = str(held.text) :: string }
	end
	local fields: { C.FormField }? = nil
	local raw = tbl(t.fields)
	if raw ~= nil then
		local out: { C.FormField } = {}
		for i = 1, #raw do
			local f = tbl(raw[i])
			local kind = if f ~= nil then str(f.kind) else nil
			if f == nil or str(f.label) == nil or (kind ~= "one" and kind ~= "many" and kind ~= "text") then
				return nil
			end
			local disabled: { boolean }? = nil
			local flags = tbl(f.disabled)
			if flags ~= nil then
				disabled = {}
				for j = 1, math.min(#flags, C.LIMIT.field_options) do
					(disabled :: { boolean })[j] = flags[j] == true
				end
			end
			local options: { string } = {}
			local picks: { boolean } = {}
			local opts, marks = tbl(f.options), tbl(f.picked)
			for j = 1, if opts ~= nil then #opts else 0 do
				table.insert(options, str((opts :: any)[j]) or "")
				table.insert(picks, marks ~= nil and marks[j] == true)
			end
			-- A form option's notes, by option number as a string (C.FormField).
			local notes: { [string]: string }? = nil
			local held_notes = tbl(f.notes)
			for j = 1, #options do
				local text = if held_notes ~= nil then str(held_notes[tostring(j)]) else nil
				if text ~= nil then
					notes = notes or {};
					(notes :: { [string]: string })[tostring(j)] = text
				end
			end
			local beyond: { number }? = nil
			local past = tbl(f.beyond)
			for j = 1, if past ~= nil then #past else 0 do
				local n = num((past :: any)[j])
				if n ~= nil then
					beyond = beyond or {};
					table.insert(beyond :: { number }, n)
				end
			end
			local at: { number }? = nil
			local numbers = tbl(f.at)
			for j = 1, if numbers ~= nil then #numbers else 0 do
				at = at or {};
				(at :: { number })[j] = num((numbers :: any)[j]) or 0
			end
			table.insert(out, {
				label = str(f.label) :: string,
				kind = kind :: "one" | "many" | "text",
				options = options,
				picked = picks,
				disabled = disabled,
				other = f.other == true,
				asks = str(f.asks),
				own = str(f.own),
				other_on = if f.other_on == true then true else nil,
				value = str(f.value),
				open = f.open == true,
				error = str(f.error),
				notes = notes,
				folded = if f.folded == true then true else nil,
				more = num(f.more),
				beyond = beyond,
				at = at,
				partial = if f.partial == true then true else nil,
				unseen = if f.unseen == true then true else nil,
			})
		end
		fields = out
	end
	local deck: C.Deck? = nil
	local steps: { boolean }? = nil
	local held_steps = tbl(t.steps)
	if held_steps ~= nil then
		steps = {}
		for i = 1, #held_steps do
			(steps :: { boolean })[i] = held_steps[i] == true
		end
	end
	local held_deck = tbl(t.deck)
	if held_deck ~= nil and num(held_deck.at) ~= nil and num(held_deck.of) ~= nil then
		deck = { at = num(held_deck.at) :: number, of = num(held_deck.of) :: number, done = held_deck.done == true }
	end
	return {
		step = step :: C.AskStep,
		multi = t.multi,
		picked = picked,
		recommended = num(t.recommended),
		other = t.other,
		own = str(t.own),
		note = note,
		note_for = str(t.note_for),
		at = num(t.at),
		of = num(t.of),
		tab = str(t.tab),
		submit = str(t.submit),
		notice = str(t.notice),
		answers = answers,
		text = str(t.text),
		more = num(t.more),
		form = if t.form == true then true else nil,
		fields = fields,
		all = if t.all == true then true else nil,
		deck = deck,
		bare = if t.bare == true then true else nil,
		screen = str(t.screen),
		job = str(t.job),
		input = str(t.input),
		key = str(t.key),
		steps = steps,
	}
end

local function read_dialog(v: any): C.Dialog?
	local t = tbl(v)
	if t == nil then
		return nil
	end
	local question = str(t.question)
	local list = tbl(t.options)
	if question == nil or list == nil then
		return nil
	end
	local options: { string } = {}
	for i = 1, #list do
		local option = str(list[i])
		if option ~= nil then
			table.insert(options, option)
		end
	end
	-- omp's drawer as the pane drew it (lib/v_drawer.luau draws it again).
	return { question = question, options = options,
		more = num(t.more), live = read_live(t.live), tree = if type(t.tree) == "table" then t.tree else nil, ask = str(t.ask) }
end

local function read_cache(v: any): C.Cache?
	local t = tbl(v)
	if t == nil then
		return nil
	end
	local tone = str(t.tone)
	if tone == nil or not TONES[tone] then
		return nil
	end
	return {
		tone = tone :: C.Tone,
		left_s = num(t.left_s),
		deadline = num(t.deadline),
		ttl = num(t.ttl),
		compacts_at = num(t.compacts_at),
		compacts_with = str(t.compacts_with),
		undo_until = num(t.undo_until),
		compacted_at = num(t.compacted_at),
	}
end

local function read_progress(v: any): C.Progress?
	local t = tbl(v)
	if t == nil then
		return nil
	end
	local done, total = num(t.done), num(t.total)
	if done == nil or total == nil then
		return nil
	end
	local tasks: { C.Task }? = nil
	local raw_tasks = tbl(t.tasks)
	if raw_tasks ~= nil then
		tasks = {}
		for i = 1, #raw_tasks do
			local item = tbl(raw_tasks[i])
			local text = if item ~= nil then str(item.text) else nil
			local status = if item ~= nil then str(item.status) else nil
			if text ~= nil and status ~= nil then
				table.insert(tasks :: { { text: string, status: string } }, { text = text, status = status })
			end
		end
	end
	return {
		phase = str(t.phase),
		phase_i = num(t.phase_i),
		phase_n = num(t.phase_n),
		done = done,
		total = total,
		current = str(t.current),
		tasks = tasks,
		unavailable = bool(t.unavailable),
	}
end

local function read_tool(v: any): C.Tool?
	local t = tbl(v)
	if t == nil then
		return nil
	end
	local name = str(t.name)
	if name == nil then
		return nil
	end
	local more: { string }? = nil
	for _, path in tbl(t.more) or {} do
		if str(path) ~= nil then
			more = more or {}
			table.insert(more :: { string }, path)
		end
	end
	return { name = name, target = str(t.target), more = more }
end

local function read_waits(v: any): C.Waits?
	local t = tbl(v)
	if t == nil then
		return nil
	end
	local out: C.Waits = { subagents = {}, jobs = {}, reply = bool(t.reply),
		more_agents = num(t.more_agents), more_jobs = num(t.more_jobs), agents_plus = bool(t.agents_plus), jobs_plus = bool(t.jobs_plus) }
	for _, sub in (if type(t.subagents) == "table" then t.subagents else {}) :: { any } do
		local s = tbl(sub)
		local name, state = if s then str(s.name) else nil, if s then str(s.state) else nil
		if s ~= nil and name ~= nil and state ~= nil then
			table.insert(out.subagents, { name = name, state = state, doing = str(s.doing) })
		end
	end
	for _, job in (if type(t.jobs) == "table" then t.jobs else {}) :: { any } do
		local j = tbl(job)
		local status = if j then str(j.status) else nil
		if j ~= nil and status ~= nil then
			table.insert(out.jobs, { name = str(j.name), status = status, caption = str(j.caption) })
		end
	end
	for _, pane in (if type(t.from) == "table" then t.from else {}) :: { any } do
		if num(pane) ~= nil then
			out.from = out.from or {}
			table.insert(out.from :: { number }, pane)
		end
	end
	return out
end

local function read_step(v: any): C.Step?
	local t = tbl(v)
	if t == nil then
		return nil
	end
	local tests = str(t.tests)
	return { lead = str(t.lead), since = num(t.since), fails = num(t.fails), files = num(t.files),
		tests = if tests == "pass" or tests == "fail" then tests else nil, waits = read_waits(t.waits) }
end

local function read_hands(v: any): { C.Hand }?
	if type(v) ~= "table" then return nil end
	local out = {}
	for _, hand in v do
		if type(hand) == "table" and num(hand.to) and num(hand.at) then
			table.insert(out, { to = hand.to, at = hand.at, id = str(hand.id),
				expects_reply = bool(hand.expects_reply), reply_to = str(hand.reply_to), recalled = bool(hand.recalled) })
		end
	end
	return out
end

local function read_prompt_env(v: any): C.PromptEnv?
	if type(v) ~= "table" or type(v.id) ~= "string" or type(v.from_title) ~= "string"
		or type(v.expects_reply) ~= "boolean" or num(v.from_pane) == nil
		or v.from_pane <= 0 or v.from_pane % 1 ~= 0
		or #v.id == 0 or #v.id > 64 or not string.match(v.id, "^[A-Za-z0-9_%-]+$")
		or (v.reply_to ~= nil and (type(v.reply_to) ~= "string" or #v.reply_to == 0 or #v.reply_to > 64
			or not string.match(v.reply_to, "^[A-Za-z0-9_%-]+$"))) then return nil end
	return { id = v.id, from_pane = v.from_pane, from_title = v.from_title,
		expects_reply = v.expects_reply, reply_to = v.reply_to }
end

local function read_steers(v: any): { C.PromptEnv }?
	if type(v) ~= "table" then return nil end
	local out = {}
	for _, item in v do
		local env = read_prompt_env(item)
		if env ~= nil then table.insert(out, env) end
	end
	return if #out > 0 then out else nil
end

local function read_omp(v: any): C.Omp?
	local t = tbl(v)
	if t == nil then
		return nil
	end
	local outdated = bool(t.outdated)
	if outdated == nil then
		return nil
	end
	return { version = str(t.version), latest = str(t.latest), outdated = outdated, restartable = bool(t.restartable), stops = str(t.stops),
		pid = num(t.pid), session = str(t.session), bare = if t.bare == true then true else nil,
		unfed = if t.unfed == true then true else nil, no_extension = bool(t.no_extension) }
end

local function read_agent(v: any): C.Agent?
	local t = tbl(v)
	if t == nil then
		return nil
	end
	local pane, lane, state, since = num(t.pane), str(t.lane), str(t.state), num(t.since)
	local title, project, cwd = str(t.title), str(t.project), str(t.cwd)
	if pane == nil or lane == nil or state == nil or since == nil or title == nil or project == nil or cwd == nil then
		return nil
	end
	if not LANES[lane] or not STATES[state] then
		return nil
	end
	return {
		pane = pane,
		lane = lane :: C.Lane,
		state = state :: C.State,
		since = since,
		wait_since = num(t.wait_since),
		title = title,
		project = project,
		home = str(t.home),
		spheres = read_spheres(t.spheres),
		parked_state = if type(t.parked_state) == "string" and STATES[t.parked_state] then t.parked_state :: C.State else nil,
		unlisted = if t.unlisted == true then true else nil,
		sphere_local = if t.sphere_local == true then true else nil,
		sphere_policy = C.read_sphere_policy(t.sphere_policy),
		cwd = cwd,
		session = num(t.session),
		program = str(t.program),
		model = str(t.model),
		text = str(t.text),
		preview = str(t.preview),
		markdown = str(t.markdown),
		reason = read_reason(t.reason),
		dialog = read_dialog(t.dialog),
		cache = read_cache(t.cache),
		context = num(t.context),
		context_total = str(t.context_total),
		context_thresholds = C.read_context_thresholds(t.context_thresholds),
		model_key = str(t.model_key),
		current_model = str(t.current_model),
		model_images = if type(t.model_images) == "boolean" then t.model_images else nil,
		spotlight = if type(t.spotlight) == "boolean" then t.spotlight else nil,
		compact_server = if type(t.compact_server) == "boolean" then t.compact_server else nil,
		cold_plan = read_methods(t.cold_plan),
		model_role = str(t.model_role),
		cycle_role = str(t.cycle_role),
		role_overrides = read_selectors(t.role_overrides),
		effort = str(t.effort),
		effort_configured = str(t.effort_configured),
		picks = if t.picks == true then true else nil,
		omp_keys = if type(t.omp_keys) == "table" then require("./omp_keys").read(t.omp_keys) else nil,
		session_file = str(t.session_file),
		exact_session = str(t.exact_session),
		other_session = str(t.other_session),
		bound_at = num(t.bound_at),
		listed_at = num(t.listed_at),
		tern_file = str(t.tern_file),
		context_tokens = num(t.context_tokens),
		-- The model's context window from the feed (lib/wmodel.luau); lib/cold.luau
		-- `Cold.facts` needs it on the roster's side too.
		context_window = if num(t.context_window) ~= nil and t.context_window > 0 then t.context_window else nil,
		compaction = Cold.compaction(t.compaction),
		restore = Cold.restore(t.restore),
		turn_chars = num(t.turn_chars),
		progress = read_progress(t.progress),
		tool = read_tool(t.tool),
		step = read_step(t.step),
		turn_started = num(t.turn_started),
		hands = read_hands(t.hands),
		prompt_from = str(t.prompt_from),
		prompt_env = read_prompt_env(t.prompt_env),
		start_irc = C.read_start_irc(t.start_irc),
		steers = read_steers(t.steers),
		task = str(t.task),
		re_question = if type(t.re_question) == "boolean" then t.re_question else nil,
		turn_id = str(t.turn_id),
		from_read = if t.from_read == true then true else nil,
		omp_session = if type(t.omp_session) == "string" and string.match(t.omp_session, "^[A-Za-z0-9._%-]+$") then t.omp_session else nil,
		forked_from = C.read_forked_from(t.forked_from),
		guessed = if t.guessed == true then true else nil,
		lineage = C.read_lineage(t.lineage),
		reports_to = if t.reports_to == "parent" or t.reports_to == "user" then t.reports_to else nil,
		cancelled = (C.read_report({ reports_to = "user", at = 0, cancelled = t.cancelled }) :: C.Report).cancelled,
		turn_reason = if type(t.turn_reason) == "string" and KINDS[t.turn_reason] then t.turn_reason :: C.ReasonKind else nil,
		prompt_sender = num(t.prompt_sender),
		user_prompt_at = num(t.user_prompt_at),
		crew = num(t.crew),
		hidden_in_crew = bool(t.hidden_in_crew),
		released = if bool(t.released) == true then true else nil,
		unreported = if bool(t.unreported) == true then true else nil,
		reported = if type(t.reported) == "string" then t.reported else nil,
		reported_to = str(t.reported_to),
		cwd_gone = if bool(t.cwd_gone) == true then true else nil,
		own_lane = if type(t.own_lane) == "string" and LANES[t.own_lane] then t.own_lane else nil,
		omp = read_omp(t.omp),
		queue = num(t.queue),
		seen = bool(t.seen) == true,
		dismissed = bool(t.dismissed) == true,
		dismissed_at = if bool(t.dismissed) == true then num(t.dismissed_at) else nil,
		dismissed_alert = if bool(t.dismissed) == true and C.read_choice("snooze_alert", t.dismissed_alert) == t.dismissed_alert then t.dismissed_alert else nil,
		waits = require("./simul").waits(t.waits),
		waits_at = num(t.waits_at),
		auto_dismissed = if bool(t.dismissed) == true and bool(t.auto_dismissed) == true then true else nil,
		snoozed = if bool(t.dismissed) == true and bool(t.snoozed) == true then true else nil,
		snooze_alert = if bool(t.snoozed) == true then C.read_choice("snooze_alert", t.snooze_alert) else nil,
		snoozed_at = if bool(t.snoozed) == true then num(t.snoozed_at) else nil,
		snooze_group = if bool(t.snoozed) == true then str(t.snooze_group) else nil,
		snooze_panes = if bool(t.snoozed) == true then pane_list(t.snooze_panes) else nil,
		woke_group = str(t.woke_group),
		alert = bool(t.alert) == true,
		prediction = str(t.prediction),
		guesses = guess_list(t.guesses),
		guess_turn = str(t.guess_turn),
		guess_blocked = bool(t.guess_blocked),
		rewound = str(t.rewound),
		rewound_in = str(t.rewound_in),
		rewound_card = if bool(t.rewound_card) == true then true else nil,
		rewound_undo = if bool(t.rewound_undo) == true then true else nil,
		resend_undo = if bool(t.resend_undo) == true then true else nil,
		undrawn = if bool(t.undrawn) == true then true else nil,
		remote = C.read_remote(t.remote),
		sleep = if t.sleep == "asleep" then "asleep" else nil,
		cut_off = C.read_cut_off(t.cut_off),
		interrupted = num(t.interrupted),
		failed = num(t.failed),
		failure = str(t.failure),
		handing_off = num(t.handing_off),
		parked = if bool(t.parked) == true then true else nil,
		window = str(t.window),
	}
end

function Model.read_focus_agents(raw: any): { C.FocusRow }?
	if type(raw) ~= "table" then return nil end
	local out: { C.FocusRow } = {}
	for _, row in raw do
		if type(row) == "table" and LANES[row.lane] then
			table.insert(out, { spheres = read_spheres(row.spheres) or {}, lane = row.lane :: C.Lane, pane = num(row.pane), up = num(row.up) } :: C.FocusRow)
		end
	end
	return out
end

local function read_folder_spheres(raw: any): { [string]: { string } }?
	if type(raw) ~= "table" then return nil end
	local out = {}
	for folder, names in raw do
		if type(folder) == "string" then out[folder] = read_spheres(names) end
	end
	return out
end

local function read_others(v: any): { C.Other }
	local out: { C.Other } = {}
	local list = tbl(v)
	if list == nil then
		return out
	end
	for i = 1, #list do
		local t = tbl(list[i])
		local window = if t ~= nil then str(t.window) else nil
		if t ~= nil and window ~= nil then
			table.insert(out, {
				window = window,
				needs = num(t.needs) or 0,
				working = num(t.working) or 0,
				idle = num(t.idle) or 0,
				bar = bool(t.bar) == true,
				focus_agents = Model.read_focus_agents(t.focus_agents),
			})
		end
	end
	return out
end

-- The slash commands the listed agents' omp sessions know: each entry a string
-- of at most 64 bytes matching the name a slash command can have, at most 200,
-- no repeats. Nil when the list carries none (no feed had the field).
local function read_commands(raw: any): { string }?
	local list = tbl(raw)
	if list == nil then
		return nil
	end
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for i = 1, math.min(#list, 200) do
		local name = list[i]
		if type(name) == "string" and #name >= 1 and #name <= 64
			and string.match(name, "^[%w][%w%-_:%.]*$") ~= nil and not seen[name] then
			seen[name] = true
			table.insert(out, name)
		end
	end
	return out
end

-- The places of a list (lib/places.luau): the named ones with a directory and
-- a session, at most LIMIT.places; nil and anything else is none.
local function read_places(raw: any): { C.Place }
	local out: { C.Place } = {}
	local t = tbl(raw)
	if t == nil then
		return out
	end
	for i = 1, math.min(#t, C.LIMIT.places) do
		local place = tbl(t[i])
		local name = if place ~= nil then str(place.name) else nil
		local cwd = if place ~= nil then str(place.cwd) else nil
		local session = if place ~= nil then num(place.session) else nil
		if name ~= nil and name ~= "" and cwd ~= nil and cwd ~= "" and session ~= nil then
			table.insert(out, { name = name, cwd = cwd, session = session })
		end
	end
	return out
end

local function read_background_more(raw: any): { needs: number, working: number, idle: number }?
	local t = tbl(raw)
	if t == nil then
		return nil
	end
	return { needs = num(t.needs) or 0, working = num(t.working) or 0, idle = num(t.idle) or 0 }
end

-- The background rows of a list (agents in the sessions of closed windows):
-- those with a pane, a window key and a session file, at most
-- LIMIT.background; nil and anything else is none.
local function read_background(raw: any): { C.Background }
	local out: { C.Background } = {}
	local t = tbl(raw)
	if t == nil then
		return out
	end
	for i = 1, math.min(#t, C.LIMIT.background) do
		local row = tbl(t[i])
		local pane = if row ~= nil then num(row.pane) else nil
		local window = if row ~= nil then str(row.window) else nil
		local file = if row ~= nil then str(row.file) else nil
		if row ~= nil and pane ~= nil and window ~= nil and file ~= nil and file ~= "" then
			table.insert(out, {
				pane = pane,
				window = window,
				title = str(row.title) or "omp",
				project = str(row.project) or "",
				cwd = str(row.cwd) or "",
				file = file,
				working = bool(row.working) == true,
				needs = bool(row.needs) == true,
				since = num(row.since) or 0,
				stale = num(row.stale),
			})
		end
	end
	return out
end

local function read_crews(raw: any, agents: { C.Agent }): { C.Crew }
	local out: { C.Crew } = {}
	local by_pane: { [number]: C.Agent } = {}
	for _, a in agents do by_pane[a.pane] = a end
	if type(raw) ~= "table" then return out end
	for _, row in raw do
		if type(row) ~= "table" or not num(row.root) or not by_pane[row.root]
			or type(row.lane) ~= "string" or not LANES[row.lane] or type(row.members) ~= "table" then continue end
		local members, needs, edges, seen = {}, {}, {}, {}
		for _, pane in row.members do
			if num(pane) and by_pane[pane] and not seen[pane] then seen[pane] = true; table.insert(members, pane) end
		end
		if #members < 2 or not seen[row.root] then continue end
		for _, pane in if type(row.needs) == "table" then row.needs else {} do
			if seen[pane] then table.insert(needs, pane) end
		end
		for _, e in if type(row.edges) == "table" then row.edges else {} do
			if type(e) == "table" and seen[e.from] and seen[e.to] and num(e.at) and bool(e.awaits) ~= nil then
				table.insert(edges, { from = e.from, to = e.to, at = e.at, awaits = e.awaits,
					id = if type(e.id) == "string" then e.id else nil })
			end
		end
		table.insert(out, { root = row.root, members = members, needs = needs, edges = edges, lane = row.lane, queue = num(row.queue) })
	end
	return out
end

-- Reads a kv value as a List; nil when absent, malformed or another schema.
-- An agent that fails its required fields is dropped, and the lane counts are
-- counted again from the agents that stay (Contracts.lane_counts).
function Model.read(raw: any): C.List?
	local t = tbl(raw)
	if t == nil or t.schema ~= C.SCHEMA then
		return nil
	end
	local window, gen, rev, at = str(t.window), str(t.gen), num(t.rev), num(t.at)
	local raw_agents, raw_facts = tbl(t.agents), tbl(t.facts)
	if window == nil or gen == nil or rev == nil or at == nil or raw_agents == nil or raw_facts == nil then
		return nil
	end
	local agents: { C.Agent } = {}
	for i = 1, #raw_agents do
		local agent = read_agent(raw_agents[i])
		if agent ~= nil then
			table.insert(agents, agent)
		end
	end
	local f = raw_facts
	local counts = C.lane_counts(agents)
	local crews = read_crews(t.crews, agents)
	return {
		schema = C.SCHEMA,
		window = window,
		gen = gen,
		rev = rev,
		at = at,
		agents = agents,
		crews = crews,
		focus = if t.focus ~= nil then C.read_focus(t.focus) else nil,
		focus_spheres_file = if t.focus ~= nil then str(t.focus_spheres_file) else nil,
		focus_home = if t.focus ~= nil then str(t.focus_home) else nil,
		folder_spheres = if t.focus ~= nil then read_folder_spheres(t.folder_spheres) else nil,
		facts = {
			counts = counts,
			in_crews = C.in_crews(agents),
			next_cold_s = num(f.next_cold_s),
			context_warm = num(f.context_warm) or 0,
			context_hot = num(f.context_hot) or 0,
			oldest_idle_s = num(f.oldest_idle_s),
			outdated = num(f.outdated) or 0,
			restartable = num(f.restartable) or 0,
			has_extension = if f.has_extension == true then true else nil,
			no_extension = if f.no_extension == true then true else nil,
			latest = str(f.latest),
			projects = num(f.projects) or 0,
			others = read_others(f.others),
			commands = read_commands(f.commands),
			idle = require("./idle").read(f.idle),
		},
		places = read_places(t.places),
		background = read_background(t.background),
		background_more = read_background_more(t.background_more),
	}
end

-- Whether a list is too old to act on (Contracts.TIME.list_stale_s). A
-- roster moves `list.at` up to its window's beat first (`Model.beat`).
function Model.stale(list: C.List?, now: number): boolean
	return list == nil or now - list.at > C.TIME.list_stale_s
end

-- The beat of a list from its window's summary (Contracts.Summary, `win_key`):
-- when that summary was stored, if the window half that built `list` (the
-- same gen) stored it, and whether the summary names `list`'s rev for roster
-- `pane` (then the list key holds nothing newer, and needs no read). Nil and
-- false for any other value.
function Model.beat(list: C.List?, raw: any, pane: number): (number?, boolean)
	if list == nil or type(raw) ~= "table" or raw.schema ~= C.SCHEMA or raw.gen ~= list.gen or type(raw.at) ~= "number" then
		return nil, false
	end
	local lists = raw.lists
	local rev = if type(lists) == "table" then lists[tostring(pane)] else nil
	return raw.at, type(rev) == "number" and rev == list.rev
end

-- The last revive from kv (Contracts.REVIVE_KEY), or nil.
function Model.read_revive(raw: any): C.Revive?
	if type(raw) ~= "table" or raw.schema ~= C.SCHEMA or type(raw.at) ~= "number" or type(raw.list_at) ~= "number" then
		return nil
	end
	local tries = if type(raw.tries) == "number" and raw.tries >= 1 then math.floor(raw.tries) else 1
	return { at = raw.at, list_at = raw.list_at, tries = tries }
end

-- A window's paused hooks from kv (Contracts.pause_key), or nil.
function Model.read_pause(raw: any): C.Pause?
	if type(raw) ~= "table" or raw.schema ~= C.SCHEMA or type(raw.hook) ~= "string" or type(raw.paused_until) ~= "number" or type(raw.at) ~= "number" then
		return nil
	end
	return { gen = if type(raw.gen) == "string" then raw.gen else "", hook = raw.hook, paused_until = raw.paused_until, at = raw.at }
end

-- Until when (`os.time()`) the home window's pauses hold off a reload: a
-- paused hook leaves the list stale by design (5 s, doubling up to 5 min) and
-- its polls come back on their own, so no reload runs while it lasts and
-- TIME.pause_grace_s after. A `load` pause (a load that ran past its budget)
-- holds TIME.revive_gap_s from when it was stored: a reload right after one
-- trips the next load too. 0: nothing holds.
function Model.revive_hold(pause: C.Pause?): number
	if pause == nil then
		return 0
	end
	if pause.hook == "load" then
		return math.max(pause.paused_until, pause.at + C.TIME.revive_gap_s)
	end
	return pause.paused_until + C.TIME.pause_grace_s
end

-- The next value for a window's pause key, or nil to keep the old one.
-- Compare the reload times, not the hook times: a short load pause can
-- hold off a reload long after a later timer pause ends.
function Model.pause_after(raw: any, gen: string, hook: string, now: number, ms: number): (C.Pause & { schema: number })?
	local pause = { schema = C.SCHEMA, gen = gen, hook = hook, at = now, paused_until = now + math.ceil(ms / 1000) }
	return if Model.revive_hold(pause) > Model.revive_hold(Model.read_pause(raw)) then pause else nil
end

-- The reload of Simul the roster makes now because the window half that
-- writes `list` stopped, or nil: Tern drops a window half whose load runs past
-- its budget (500 ms of wall time on a busy Mac) and loads it again only at
-- the next reload (2026-11-02, 10:22 to 10:24 in the user's Tern: no list, no
-- sends, no bar). `watched`: when this host run first saw the list stale, if
-- it has seen it stale on every tick since (nil: fresh, or a gap such as a
-- sleep). `last`: the last reload. `hold`: no reload before this time
-- (`Model.revive_hold`). A reload made after the list was written belongs to
-- the same stale spell: the spell gets LIMIT.revive_tries reloads, each after
-- four times the wait of the one before (TIME.revive_gap_s first), so a window
-- half that cannot load is not reloaded in a loop. A new spell waits
-- TIME.revive_gap_s after the last reload.
function Model.revive_next(list: C.List?, watched: number?, last: C.Revive?, now: number, hold: number?): C.Revive?
	if list == nil or watched == nil then
		return nil
	end
	if now - list.at < C.TIME.revive_after_s or now - watched < C.TIME.revive_watch_s then
		return nil
	end
	if hold ~= nil and now < hold then
		return nil
	end
	if last == nil then
		return { at = now, list_at = list.at, tries = 1 }
	end
	if last.at >= list.at then
		if last.tries >= C.LIMIT.revive_tries or now - last.at < C.TIME.revive_gap_s * 4 ^ (last.tries - 1) then
			return nil
		end
		return { at = now, list_at = list.at, tries = last.tries + 1 }
	end
	if now - last.at < C.TIME.revive_gap_s then
		return nil
	end
	return { at = now, list_at = list.at, tries = 1 }
end

-- Lanes ------------------------------------------------------------------------

-- A stable sort: table.sort is not, so ties keep the order of `items`.
local function sort_stable(items: { C.Agent }, before: (C.Agent, C.Agent) -> boolean): { C.Agent }
	local place: { [C.Agent]: number } = {}
	for i, agent in items do
		place[agent] = i
	end
	local out = table.clone(items)
	table.sort(out, function(a: C.Agent, b: C.Agent): boolean
		if before(a, b) then
			return true
		end
		if before(b, a) then
			return false
		end
		return place[a] < place[b]
	end)
	return out
end

local function in_lane(list: C.List, lane: C.Lane): { C.Agent }
	local out: { C.Agent } = {}
	for _, agent in list.agents do
		if agent.lane == lane and not agent.hidden_in_crew then
			table.insert(out, agent)
		end
	end
	return out
end

-- The idle lane's tier (0.79.0; lib/snooze.luau): 0 warm cache (and every
-- snoozed card), 1 cold.
function Model.idle_tier(agent: C.Agent, now: number): number
	local deadline = if agent.cache ~= nil then agent.cache.deadline else nil
	return if agent.snoozed or (deadline ~= nil and deadline > now) then 0 else 1
end

-- The agent that sets an idle card's tier and rail pip: a crew whose
-- members are snoozed by the member with the least cache left (it wakes the
-- crew: lib/snooze.luau), else the card's own agent.
function Model.idle_face(list: C.List?, agent: C.Agent, now: number): C.Agent
	if list == nil or agent.crew ~= agent.pane then
		return agent
	end
	local best: C.Agent?, best_deadline = nil, math.huge
	for _, crew in list.crews or {} do
		if crew.root ~= agent.pane then continue end
		for _, pane in crew.members do
			local member = Model.by_pane(list.agents, pane)
			if member ~= nil and member.snoozed then
				local deadline = if member.cache ~= nil then member.cache.deadline else nil
				local warm = if deadline ~= nil and deadline > now then deadline else math.huge
				if best == nil or warm < best_deadline then
					best, best_deadline = member, warm
				end
			end
		end
	end
	return best or agent
end

-- The agent a lane card stands for: a crew's card stands for its most urgent
-- member (lib/links.luau, the crew's first that needs you), else for its
-- root; any other card for its own agent. Its reason and cache are the
-- card's.
function Model.face(list: C.List?, agent: C.Agent): C.Agent
	if list == nil or agent.crew ~= agent.pane then
		return agent
	end
	for _, crew in list.crews or {} do
		if crew.root == agent.pane then
			return Model.by_pane(list.agents, crew.needs[1]) or agent
		end
	end
	return agent
end

-- Card order: queue order (a crew's card at its crew's place, C.Crew
-- `queue`), longest working; the idle lane in tiers: warm first (a cold
-- snoozed card last of them), then cold, each with the card put down last
-- first: when its state began or you dismissed or snoozed it, for a crew the
-- newest of its members.
function Model.lane(list: C.List, lane: C.Lane, at: number?): { C.Agent }
	local members = in_lane(list, lane)
	if lane == "needs" then
		local queue: { [number]: number } = {}
		for _, agent in members do
			queue[agent.pane] = agent.queue or math.huge
		end
		-- A crew's place is its own, also in Arrival.hold's copy, which keeps
		-- the last row of a member coming in but the crews of the list in hand.
		for _, crew in list.crews or {} do
			if queue[crew.root] ~= nil and crew.queue ~= nil then
				queue[crew.root] = crew.queue
			end
		end
		return sort_stable(members, function(a: C.Agent, b: C.Agent): boolean
			return queue[a.pane] < queue[b.pane]
		end)
	elseif lane == "working" then
		-- A handoff's card works from its send, not from when it went idle.
		return sort_stable(members, function(a: C.Agent, b: C.Agent): boolean
			return (a.handing_off or a.since) < (b.handing_off or b.since)
		end)
	end
	-- A caller that groups this order into tiers uses the same instant.
	local now = at or os.time()
	-- 0 warm, 1 snoozed without a warm cache, 2 cold: the rail's sleeve needs
	-- the warm cards in one run.
	local group: { [number]: number } = {}
	for _, agent in members do
		local face = Model.idle_face(list, agent, now)
		local deadline = if face.cache ~= nil then face.cache.deadline else nil
		group[agent.pane] = if deadline ~= nil and deadline > now then 0 elseif face.snoozed then 1 else 2
	end
	local put_down: { [number]: number } = {}
	for _, agent in list.agents do
		local card = agent.crew or agent.pane
		put_down[card] = math.max(put_down[card] or 0, agent.since, agent.dismissed_at or 0)
	end
	return sort_stable(members, function(a: C.Agent, b: C.Agent): boolean
		local ga, gb = group[a.pane], group[b.pane]
		if ga ~= gb then
			return ga < gb
		end
		return put_down[a.crew or a.pane] > put_down[b.crew or b.pane]
	end)
end

-- A card on its way out (`ctx.leaving`: a dismissal's or a close's fold, a
-- close waiting for its undo time) no longer counts in its lane: the rail,
-- the lane's count and the open card's place drop it at once, not when the
-- next list moves it on (user, 2026-11-12: "drop held cards from the counts
-- too"). A card still open while it folds keeps its place in the count.
local function settling(ctx: C.ViewCtx, pane: number): boolean
	return ctx.leaving ~= nil and ctx.leaving[pane] == true and pane ~= ctx.ui.open
end

-- Model.lane without the cards on their way out.
function Model.settled(ctx: C.ViewCtx, list: C.List, lane: C.Lane): { C.Agent }
	local out: { C.Agent } = {}
	for _, agent in Model.lane(list, lane) do
		if not settling(ctx, agent.pane) then
			table.insert(out, agent)
		end
	end
	return out
end

-- A lane's count (Top.counts: the cards of the lane) without the cards on
-- their way out.
function Model.settled_count(ctx: C.ViewCtx, list: C.List, lane: C.Lane, count: number): number
	if ctx.leaving == nil then
		return count
	end
	for _, agent in list.agents do
		if agent.lane == lane and not agent.hidden_in_crew and settling(ctx, agent.pane) then
			count -= 1
		end
	end
	return math.max(count, 0)
end

-- The open card's place in its lane (Carousel.place) without the cards on
-- their way out before it.
function Model.settled_place(ctx: C.ViewCtx, list: C.List, lane: C.Lane, at: number): number
	if ctx.leaving == nil then
		return at
	end
	local cards = Model.lane(list, lane)
	local place = at
	for i = 1, math.min(at - 1, #cards) do
		if settling(ctx, cards[i].pane) then
			place -= 1
		end
	end
	return math.max(place, 1)
end


-- The note for reports the experimental `auto_dismiss` setting took out of
-- the needs-you lane between two lists: "a report moved to idle by itself".
-- A card you dismiss or snooze yourself gets no note (user, 2026-12-02: the
-- notice displaced the phone's nav row); its glide, the lane's count pop and
-- its own mark show where it went. nil when no report left that way, or with
-- no list before.
function Model.dismissed_note(before: C.List?, after: C.List): string?
	if before == nil then
		return nil
	end
	local queued: { [number]: boolean } = {}
	for _, agent in before.agents do
		if agent.lane == "needs" and not agent.dismissed then
			queued[agent.pane] = true
		end
	end
	local count, mixed = 0, false
	local lane: C.Lane? = nil
	for _, agent in after.agents do
		if queued[agent.pane] and agent.dismissed and agent.auto_dismissed then
			count += 1
			if lane == nil then
				lane = agent.lane
			elseif lane ~= agent.lane then
				mixed = true
			end
		end
	end
	if count == 0 then
		return nil
	elseif mixed then
		return string.format("%d reports left the queue by themselves", count)
	elseif count == 1 then
		return "A report moved to " .. (lane :: C.Lane) .. " by itself"
	end
	return string.format("%d reports moved to %s by themselves", count, lane :: C.Lane)
end

-- Facts and ages ---------------------------------------------------------------

-- A working agent's progress in one wording for the card, the projects view
-- and the new-agent form (user, 2026-11-16: "phase 2 of 3, hide 1 of 1"):
-- "Phase 2 of 3 · 4/9", "4/9", "Phase 2 of 3", or nil when there is nothing
-- to count. A single phase adds nothing, so it never shows. Each caller words
-- `unavailable` and nil itself.
function Model.progress_text(p: C.Progress): string?
	local parts: { string } = {}
	if p.phase_i ~= nil and p.phase_n ~= nil and p.phase_n >= 2 then
		table.insert(parts, string.format("Phase %d of %d", math.floor(p.phase_i), math.floor(p.phase_n)))
	end
	if p.total > 0 then
		table.insert(parts, string.format("%d/%d", math.floor(p.done), math.floor(p.total)))
	end
	return if #parts > 0 then table.concat(parts, " · ") else nil
end

-- "now", "3m", "2h", "3d", "2w", "5mo", "1y": Tern 0.9.14's own age rule
-- (floor division, no plurals, and a time that has not come yet reads "now").
-- `long` says " ago" after it ("12mo ago"); under a minute it stays plain
-- "now", as the roster writes it, not Tern's "now ago".
function Model.age(seconds: number, long: boolean?): string
	local s = math.max(seconds, 0)
	if s < 60 then
		return "now"
	end
	local text: string
	if s < 3600 then
		text = string.format("%dm", s // 60)
	elseif s < 86400 then
		text = string.format("%dh", s // 3600)
	elseif s < 604800 then
		text = string.format("%dd", s // 86400)
	elseif s < 2592000 then
		text = string.format("%dw", s // 604800)
	elseif s < 31536000 then
		text = string.format("%dmo", s // 2592000)
	else
		text = string.format("%dy", s // 31536000)
	end
	return if long then text .. " ago" else text
end

-- A time left: whole minutes rounded up, as the bar shows them, so a cache
-- never reads "0m" while it is still warm.
local function left_label(seconds: number): string
	if seconds < 3600 then
		return string.format("%dm", math.min(59, math.ceil(seconds / 60)))
	end
	return string.format("%dh", math.floor(seconds / 3600))
end

-- A cache lifetime: "1h" for whole hours, else whole minutes rounded up ("5m").
local function lifetime_label(seconds: number): string
	if seconds >= 3600 and seconds % 3600 == 0 then
		return string.format("%dh", seconds // 3600)
	end
	return string.format("%dm", math.ceil(seconds / 60))
end

-- The cache clock ----------------------------------------------------------------

-- The cache clock at `now`: its fill (0..1, rounded to 5 %) and its tone, by
-- the bar's rule (connectors/sketchybar/plugins/simul.sh; tests/samples/tones.json
-- runs through both). The list's `left_s` is a snapshot, so the time left comes
-- from `deadline`. No deadline: cold when the cache said so, else unknown with
-- a full line. A deadline: cold at 0 s or less; red in the last quarter of the
-- lifetime (needs a lifetime); warm otherwise. Without a lifetime the line
-- stays full.
function Model.clock(cache: C.Cache?, now: number): (number, C.Tone)
	local deadline = if cache ~= nil then cache.deadline else nil
	if cache == nil or deadline == nil then
		if cache ~= nil and cache.tone == "cold" then
			return 0, "cold"
		end
		return 1, "unknown"
	end
	local left = deadline - now
	if left <= 0 then
		return 0, "cold"
	end
	local ttl = cache.ttl
	if ttl == nil or ttl <= 0 then
		return 1, "warm"
	end
	local fraction = math.clamp(left / ttl, 0, 1)
	local tone: C.Tone = if left <= ttl / 4 then "expiring" else "warm"
	return math.floor(fraction * 20 + 0.5) / 20, tone
end

-- What a needs-you card's cache line shows at `now` (user, 2026-10-31: the
-- cache time on each card, drawn like the context line): the share of the
-- lifetime left (`value`, 0..1; full without a lifetime), the time left at
-- the end of the fill ("46m", as the bar rounds it), the lifetime at the right
-- ("1h"; nil when unknown) and the tone (`Model.clock`: warm or expiring). Nil
-- while the cache is unknown or cold: there is no clock to show then.
-- `compacts` is where omp's idle compaction falls on the line (the share of the
-- lifetime left at that moment, lib/idle.luau) and `compacts_left` that time
-- left ("6m"); both nil when omp will not compact it before the deadline.
export type CacheLine = { value: number, left: string, lifetime: string?, tone: C.Tone, compacts: number?, compacts_left: string? }
function Model.cache_line(cache: C.Cache?, now: number): CacheLine?
	local _, tone = Model.clock(cache, now)
	if cache == nil or cache.deadline == nil or (tone ~= "warm" and tone ~= "expiring") then
		return nil
	end
	local deadline = cache.deadline :: number
	local left = deadline - now
	local ttl = cache.ttl
	local known = ttl ~= nil and ttl > 0
	local at = cache.compacts_at
	local before = if at ~= nil and known and at < deadline then deadline - at else nil
	return {
		value = if known then math.clamp(left / (ttl :: number), 0, 1) else 1,
		left = left_label(left),
		lifetime = if known then lifetime_label(ttl :: number) else nil,
		tone = tone,
		compacts = if before ~= nil then math.clamp(before / (ttl :: number), 0, 1) else nil,
		compacts_left = if before ~= nil then string.format("%dm", math.floor(before / 60)) else nil,
	}
end

-- The base.css width classes for a fill 0..1, in steps of 5 % (NaN: empty).
function Model.width_class(fill: number): string
	return "ar-w" .. C.digits(if fill > 0 then math.floor(math.min(fill, 1) * 20 + 0.5) else 0)
end

-- Projects ----------------------------------------------------------------------

-- The colours of base.css `--_ga`..`--_gl` a name gets by itself (7 was
-- slate until 0.239.0 and is not handed out, so no default moved); 10 is
-- slate and belongs to the unknown project alone.
local PALETTE = { 1, 2, 3, 4, 5, 6, 8 }
local UNKNOWN_COLOR = 10

-- The colours a project's page set (`settings.colors`, project name -> 1..12;
-- the roster hands them in with each view context): they win over the one a
-- name gives.
Model.colors = {} :: { [string]: number }

-- A stable colour index (PALETTE) for a project name ("" gets 10, slate), or the
-- colour its page set.
function Model.color(project: string): number
	if project == "" then
		return UNKNOWN_COLOR
	end
	local set = Model.colors[project]
	if set ~= nil then
		return set
	end
	local lowered = string.lower(project)
	local hash = 5381
	for i = 1, #project do
		hash = (hash * 33 + (string.byte(lowered, i))) % 4294967296
	end
	return PALETTE[hash % #PALETTE + 1]
end

-- The directory most of a project's agents run in; the first one met wins a
-- tie. An agent in a linked worktree counts as its place in the main checkout
-- (`home`), so the card's plus and past sessions stay there (0.64.0).
local function common_cwd(agents: { C.Agent }): string?
	local counts: { [string]: number } = {}
	local best: string? = nil
	for _, agent in agents do
		local cwd = agent.home or agent.cwd
		if cwd ~= "" then
			local n = (counts[cwd] or 0) + 1
			counts[cwd] = n
			if best == nil or n > counts[best] then
				best = cwd
			end
		end
	end
	return best
end

-- Use the display sphere of the folder that the project card represents.
-- A live remote agent does not inherit the membership of a local folder.
function Model.project_sphere(project: Project, folders: { [string]: { string } }?): string?
	local cwd = project.cwd
	if cwd == nil then return nil end
	for _, agent in project.agents do
		if (agent.home or agent.cwd) == cwd then return if agent.spheres ~= nil then agent.spheres[1] else nil end
	end
	local membership = if folders ~= nil then folders[cwd] else nil
	return if membership ~= nil then membership[1] else nil
end

-- `dir`: the folder of a place or chosen repository with no agent.
local function make_project(name: string, agents: { C.Agent }, dir: string?): Project
	local project: Project = {
		name = name,
		color = Model.color(name),
		cwd = if name == "" then nil else common_cwd(agents) or dir,
		agents = agents,
		needs = 0,
		working = 0,
		idle = 0,
		deadline = nil,
		outdated = 0,
	}
	for _, agent in agents do
		if agent.lane == "needs" then
			project.needs += 1
			local deadline = if agent.cache ~= nil then agent.cache.deadline else nil
			if deadline ~= nil and (project.deadline == nil or deadline < project.deadline) then
				project.deadline = deadline
			end
		elseif agent.lane == "working" then
			project.working += 1
		elseif agent.lane == "idle" then
			project.idle += 1
		end
		local outdated = agent.omp ~= nil and agent.omp.outdated
		if outdated then
			project.outdated += 1
		end
	end
	return project
end

-- Assign project names before focus filters the list or its chosen repositories.
-- Pins, folds, search and project pages all use the resulting name as their key.
function Model.named_repos(list: C.List, repos: { C.LayerRepo }, macos: boolean?): { C.LayerRepo }
	if #repos == 0 then return repos end
	-- Compare the host's aliases without changing the paths that actions use.
	local place_key = if macos then require("./spheres").place_key else nil
	local taken: { [string]: boolean } = {}
	local folders: { [string]: boolean } = {}
	-- Folders that agents and places of each project run in: an agent in a
	-- subfolder of a repository names its project after the repository root.
	local inside: { [string]: { string } } = {}
	local function hold(name: string, cwd: string)
		if place_key then cwd = place_key(cwd) end
		folders[cwd] = true
		local cwds = inside[name]
		if cwds == nil then
			cwds = {}
			inside[name] = cwds
		end
		table.insert(cwds, cwd)
	end
	for _, agent in list.agents do
		taken[agent.project] = true
		-- A remote project reserves its name, not a folder on this host.
		if agent.project ~= "" and agent.remote == nil then
			hold(agent.project, agent.cwd)
			if agent.home then hold(agent.project, agent.home) end
		end
	end
	for _, place in list.places or {} do
		taken[place.name] = true
		hold(place.name, place.cwd)
	end
	-- The repository is that project's own root when one of its folders is in it.
	local function holds(name: string, dir: string): boolean
		local cwds = inside[name]
		if cwds == nil then return false end
		local prefix = dir .. "/"
		for _, cwd in cwds do
			if string.sub(cwd, 1, #prefix) == prefix then return true end
		end
		return false
	end

	-- Folder order, not sphere or discovery order, decides who keeps a shared name.
	local ordered = table.clone(repos)
	table.sort(ordered, function(a: C.LayerRepo, b: C.LayerRepo): boolean
		return if a.c == b.c then a.n < b.n else a.c < b.c
	end)
	local named: { C.LayerRepo } = {}
	local clashes: { C.LayerRepo } = {}
	for _, repo in ordered do
		local dir = if place_key then place_key(repo.c) else repo.c
		if folders[dir] or holds(repo.n, dir) then continue end
		folders[dir] = true
		if taken[repo.n] then
			table.insert(clashes, repo)
		else
			taken[repo.n] = true
			table.insert(named, repo)
		end
	end
	-- Reserve all original names first: a real folder can be named "app (work)".
	for _, repo in clashes do
		local parent = string.match(repo.c, "([^/]+)/[^/]+$") or "/"
		local base = repo.n .. " (" .. parent .. ")"
		local name, i = base, 1
		while taken[name] do
			i += 1
			name = base .. " " .. tostring(i)
		end
		local copy = table.clone(repo)
		copy.n = name
		taken[name] = true
		table.insert(named, copy)
	end
	return named
end

-- View 2's projects: needs-you projects first by their earliest deadline, then
-- by agent count, then by name; the unknown project last. The deadline is the
-- cache's own, so the order does not depend on `now`. A place (the project of a
-- Tern session, lib/places.luau) that no agent's project names is a project
-- with no agent, so it comes after those with agents, by name. `extra` contains
-- the chosen repositories from Model.named_repos, optionally filtered by focus.
function Model.projects(list: C.List, now: number, extra: { C.LayerRepo }?): { Project }
	local groups: { [string]: { C.Agent } } = {}
	local names: { string } = {}
	local dirs: { [string]: string } = {}
	for _, agent in list.agents do
		if agent.own_lane ~= nil then
			agent = table.clone(agent)
			agent.lane = agent.own_lane :: C.Lane
		end
		local group = groups[agent.project]
		if group == nil then
			group = {}
			groups[agent.project] = group
			table.insert(names, agent.project)
		end
		table.insert(group, agent)
	end
	for _, place in list.places or {} do
		if place.name ~= "" and groups[place.name] == nil then
			groups[place.name] = {}
			table.insert(names, place.name)
			dirs[place.name] = place.cwd
		end
	end
	local out: { Project } = {}
	for _, name in names do
		table.insert(out, make_project(name, groups[name], dirs[name]))
	end
	if extra then
		for _, repo in extra do
			local project = make_project(repo.n, {}, repo.c)
			project.repo = true
			table.insert(out, project)
		end
	end
	table.sort(out, function(a: Project, b: Project): boolean
		if (a.name == "") ~= (b.name == "") then
			return b.name == ""
		end
		if (a.needs > 0) ~= (b.needs > 0) then
			return a.needs > 0
		end
		if a.needs > 0 and a.deadline ~= b.deadline then
			if a.deadline == nil or b.deadline == nil then
				return a.deadline ~= nil
			end
			return a.deadline < b.deadline
		end
		if #a.agents ~= #b.agents then
			return #a.agents > #b.agents
		end
		local la, lb = string.lower(a.name), string.lower(b.name)
		if la ~= lb then
			return la < lb
		end
		return a.name < b.name
	end)
	return out
end

-- Cards ---------------------------------------------------------------------------

-- Classifier and reason states stay lowercase (kit C9 exception; user,
-- 2026-11-16: "classifier states were best lowercase").
Model.LABELS = {
	undrawn = "not drawn",
	cut_off = "interrupted",
	dialog = "dialog",
	waiting = "waiting",
	failed = "failed",
	blocked = "blocked",
	asks = "asks",
	offers = "offers",
	done = "done",
	unsure = "unsure",
	finished = "finished",
	awaits = "awaits",
	not_taken = "not started",
	unanswered = "unanswered",
	midturn = "waits for you",
} :: { [string]: string }

-- The reason label, followed by the open to-do count when known.
function Model.reason_label(agent: C.Agent): string?
	local reason = agent.reason
	if reason == nil then
		return nil
	end
	local label = Model.LABELS[reason.kind]
	-- A classified turn says its main request's group: decide, tell, sign in,
	-- do or wait (Palette.group).
	local group = Palette.group(reason)
	if group ~= nil then
		label = (C.GROUP_LABEL :: { [string]: string })[group]
	end
	local open = if reason.open_todos ~= nil then math.floor(reason.open_todos) else 0
	if open <= 0 then
		return label
	end
	local progress = agent.progress
	if progress ~= nil and progress.total >= open then
		return string.format("%s · %d of %d to-dos open", label, open, math.floor(progress.total))
	end
	return string.format("%s · %d to-do%s open", label, open, if open == 1 then "" else "s")
end

-- How many asks (decide, tell, sign in; lib/asks.luau) a classified turn has
-- besides its main request (the pill's quiet `+N`), 0 for any other reason.
-- Steps and waits never count, nor an ask with no words to show: the card's
-- marks and ask button count the same asks (0.186.0).
function Model.more_requests(agent: C.Agent): number
	local reason = agent.reason
	if reason == nil or Palette.group(reason) == nil or reason.requests == nil then
		return 0
	end
	local main = Palette.main(reason)
	local asks = 0
	for _, q in reason.requests do
		local g = C.request_group(q.kind)
		if q ~= main and (g == "decide" or g == "tell" or g == "sign_in") and (q.quote ~= "" or (q.need or "") ~= "") then
			asks += 1
		end
	end
	return asks
end

-- The requests an `asks` reminder points back to (C.Reason.earlier), each with
-- its group word and quote, in the agent's order; empty for any other reason.
function Model.earlier_requests(agent: C.Agent): { { group: string, quote: string } }
	local reason = agent.reason
	local out: { { group: string, quote: string } } = {}
	if reason == nil or reason.kind ~= "asks" or reason.earlier == nil then
		return out
	end
	for _, request in reason.earlier.requests do
		local group = Palette.group_of(request.kind)
		if group ~= nil and request.quote ~= "" and #out < C.LIMIT.requests then
			table.insert(out, { group = group, quote = request.quote })
		end
	end
	return out
end

-- Whether the roster may send text to this agent: an idle one whose card has
-- an editor, or a working one (user, 2026-11-04: "I want to be able to
-- respond to working agents"), which takes it as omp does a message typed
-- while it works (Model.steers: you pick how, C.Mode). A parked or exited
-- agent has no pane to take it, and one that waits for input has a dialog
-- open (its card answers that: Model.answer_field). An undrawn agent needs a restart.
-- A pane Tern hibernated takes a reply too: Tern wakes it and sends the
-- reply once omp is ready (lib/actions.luau `fresh_ok`).
function Model.can_send(agent: C.Agent): boolean
	if agent.undrawn == true then
		return false
	end
	return agent.state == "working" or agent.state == "idle"
end

-- Whether omp's composer can be in the agent's pane: a working agent's steer
-- and follow-up go through it. Another program (Claude Code, Codex) has none;
-- an agent with no program, or with an omp session, is taken for omp.
function Model.has_composer(agent: C.Agent): boolean
	local program = agent.program
	return agent.omp_session ~= nil or type(program) ~= "string" or program == "omp"
end

-- Whether a reply to the agent reaches it mid-turn, so its send asks how omp
-- takes it (C.Mode), and quick replies (answers to a finished turn) stay off.
function Model.steers(agent: C.Agent): boolean
	return agent.state == "working"
end

-- `payload` with the spell the card of `agent` shows: a press that reaches the
-- window after the pane moved on does nothing (`simul.card_late`).
function Model.on_card(agent: C.Agent, payload: { [string]: any }): { [string]: any }
	payload.since, payload.state = agent.since, agent.state
	payload.waits, payload.waits_at = agent.waits, agent.waits_at
	return payload
end

-- The mid-turn request of a working agent in needs you (simul.mid_turn): its
-- `midturn` reason, else nil. Its card is a working card that also shows
-- the need.
function Model.mid_turn(agent: C.Agent): C.Reason?
	local reason = agent.reason
	if agent.lane ~= "needs" or agent.state ~= "working" or reason == nil or reason.kind ~= "midturn" then
		return nil
	end
	return reason
end

-- The words after "Waiting for you · " on a mid-turn request's card: the
-- classifier's short words for the main request, else the need itself (the
-- agent's quote, or the action of its `needs_you` call); nil when it has none.
function Model.waits_for_you(reason: C.Reason): string?
	local main = C.main_request(reason.requests)
	local need = if main ~= nil and main.need ~= nil and main.need ~= "" then main.need else reason.need
	return if need ~= nil and need ~= "" then need else nil
end

-- The dialog of the agent's pane that its card answers (lib/ask.luau), or nil:
-- the agent waits for input and the list read the dialog from its pane.
function Model.live(agent: C.Agent): (C.Dialog?, C.Live?)
	local dialog = agent.dialog
	if agent.state ~= "waiting_input" or dialog == nil or dialog.live == nil then
		return nil, nil
	end
	return dialog, dialog.live
end

-- The answer on its way to the agent's dialog, while it is for the question
-- the card shows (lib/contracts.luau `Answering`).
function Model.answering(ui: C.Ui, agent: C.Agent): C.Answering?
	local answers = ui.answers
	local answer = if answers ~= nil then answers[tostring(agent.pane)] else nil
	local dialog, live = Model.live(agent)
	if answer == nil or dialog == nil or live == nil or answer.question ~= dialog.question or answer.key ~= live.key
		or (answer.ask ~= nil and answer.ask ~= C.ask_id(dialog))
		-- An approval of an equal call, which omp asked for later.
		or (live.key ~= nil and answer.since ~= agent.since) then
		return nil
	end
	return answer
end

-- When the list first showed each question omp waits on (`ui.calls`), after a
-- new list, and whether it took another one's place with no answer of the
-- card's on its way (`answered`, by pane). `ms`: tern.now().
function Model.note_calls(ui: C.Ui, agents: { C.Agent }?, ms: number, answered: { [string]: any }?)
	local before, now = ui.calls or {}, {}
	for _, agent in agents or {} do
		local dialog, live = Model.live(agent)
		if dialog ~= nil and live ~= nil then
			local pane = tostring(agent.pane)
			local id = AskKeys.id(dialog, live)
			local held = before[pane]
			-- An equal call that omp asks for later is a new one.
			if held ~= nil and held.key == id and (live.key == nil or held.since == agent.since) then
				now[pane] = held
			elseif held ~= nil and live.key == nil and held.question == dialog.question then
				-- The same question in another step or with other options.
				now[pane] = { key = id, question = held.question, since = agent.since, at = held.at, replaced = held.replaced }
			else
				now[pane] = { key = id, question = dialog.question, since = agent.since, at = ms,
					replaced = held ~= nil and (answered == nil or answered[pane] == nil) }
			end
		end
	end
	ui.calls = now
end

-- Why the dialog takes no answer now, or nil. `drawn`: what the tapped row or
-- button was drawn for (AskKeys.id), nil for a key press; "" names no
-- question, which an approval refuses.
function Model.call_refusal(ui: C.Ui, agent: C.Agent, live: C.Live, drawn: string?, ms: number): string?
	local dialog = Model.live(agent) :: C.Dialog
	local id = AskKeys.id(dialog, live)
	local held = if ui.calls ~= nil then ui.calls[tostring(agent.pane)] else nil
	local fresh = held == nil or held.key ~= id or ms - held.at < C.LIMIT.approval_arm_ms
	if drawn ~= nil and drawn ~= id and (live.key ~= nil or drawn ~= "") then
		return "Not answered: the agent asks something else now"
	elseif live.key == nil then
		-- A key pressed for the question this one took the place of. A tap
		-- drawn for this question is meant for it.
		return if drawn ~= id and fresh and held ~= nil and held.replaced then "Not answered: this question just appeared. Read it first" else nil
	elseif Model.unread_call(ui, agent, live) then
		return "Open the card to read the whole call first"
	end
	return if fresh then "Not answered: this call just appeared. Read it first" else nil
end

-- Whether a closed card shows only the start of the call omp asks to approve
-- (C.LIMIT.approval_closed): it then takes no answer until the card opens.
function Model.unread_call(ui: C.Ui, agent: C.Agent, live: C.Live): boolean
	if live.key == nil or live.screen == nil or C.open_pane(ui) == agent.pane then
		return false
	end
	local _, breaks = string.gsub(live.screen, "\n", "")
	return breaks >= C.LIMIT.approval_closed or #live.screen > C.LIMIT.question
end

-- Whether `held` (ui.answer_input) is for the dialog the card shows: the same
-- question (a form's, as the card's own answers word it: lib/form_answers.luau)
-- and, for a form's field, the same card (its root id) and form
-- (`FormAnswers.dialog` marks it). A look with no store yet words the question
-- as omp does, so there the card tells a form's field; the form is checked at
-- the commit (roster.luau `form_text`).
function Model.holds(held: { question: string, form: string?, card: string? }, dialog: C.Dialog): boolean
	local card = C.ask_id(dialog)
	local same_card = held.form ~= nil and dialog.form == nil and held.card ~= nil and held.card == card
	return (held.question == dialog.question or same_card)
		and (held.form == nil or dialog.form == nil or held.form == dialog.form)
		and (held.card == nil or card == nil or held.card == card)
end

-- Whether the card's own field of a form is open: a text field's or Other's
-- (`ui.answer_input` key f<n>), or a note on an option (key note<n>, with
-- its field's `group`). Its text stays in the card's answers until Submit.
function Model.form_field_open(ui: C.Ui, agent: C.Agent): boolean
	local dialog, live = Model.live(agent)
	local held = ui.answer_input
	if dialog == nil or live == nil or live.form ~= true or live.step ~= "question" or held == nil or held.pane ~= agent.pane or not Model.holds(held, dialog) then
		return false
	end
	return string.match(held.key, "^f%d+$") ~= nil or (held.group ~= nil and string.match(held.key, "^note%d+$") ~= nil)
end

-- The id of the shown omp console whose field the card offers (C.Live.input),
-- or nil.
function Model.console_input(agent: C.Agent): string?
	local _, live = Model.live(agent)
	return if live ~= nil and live.step == "console" and live.job == nil then live.input else nil
end

-- Whether the card's field takes an answer of your own or a note for the
-- agent's dialog: omp's own field is open, or Other… or a note was just chosen
-- and the list has not shown the field open yet; on a form, the card's own
-- field (`Model.form_field_open`).
function Model.answer_field(ui: C.Ui, agent: C.Agent): boolean
	local dialog, live = Model.live(agent)
	if dialog == nil or live == nil then
		return false
	end
	if live.form then
		return Model.form_field_open(ui, agent)
	end
	if live.step == "custom" or live.step == "note" then
		return true
	end
	-- omp's shown console, when omp takes its answer on the console's node.
	if live.step == "console" then
		return live.input ~= nil
	end
	local answer = Model.answering(ui, agent)
	return live.step == "question" and answer ~= nil and (answer.pick == "other" or answer.pick == "note") and answer.cancel ~= true
end
-- The trigger and its expanded dialog editor use the same keyed node.
function Model.answer_input_key(ui: C.Ui, agent: C.Agent): string
	local held = ui.answer_input
	local dialog, live = Model.live(agent)
	if held ~= nil and held.pane == agent.pane and dialog ~= nil and live ~= nil and Model.holds(held, dialog) then
		return held.key
	end
	return "other"
end

-- The form field group a note's field sits in (`ui.answer_input.group`: a
-- note on a form's option), or nil.
function Model.answer_input_group(ui: C.Ui, agent: C.Agent): number?
	local held = ui.answer_input
	if held == nil or held.group == nil or string.match(Model.answer_input_key(ui, agent), "^note%d+$") == nil then
		return nil
	end
	return held.group
end

-- The path under a card of the wrapper that holds its field's `editor` (and
-- `send`): the reply's, or a dialog's field in the card's scroller (v_card.luau,
-- `scroll` > `ask` > the field's key, a note's under its `target`, a form's
-- under its field's group).
function Model.editor_suffix(ui: C.Ui, agent: C.Agent): string
	if not Model.answer_field(ui, agent) then
		return ".reply"
	end
	local ask = "." .. C.ask_box(ui, agent.pane) .. ".inner." .. C.ask_key(agent) .. "."
	local key = Model.answer_input_key(ui, agent)
	-- A form's field sits in its field's group (v_card.luau `form_nodes`).
	local group = tonumber(string.match(key, "^f(%d+)$")) or Model.answer_input_group(ui, agent)
	if group ~= nil then
		local dialog = agent.dialog :: C.Dialog
		ask ..= "g" .. group .. AskKeys.field_id(agent, dialog, dialog.live :: C.Live) .. "."
	end
	return ask .. key .. (if string.match(key, "^note%d+$") ~= nil then ".target" else "")
end

-- The option label the card's field takes a note for (Model.answer_field),
-- or nil when it takes an answer of your own.
function Model.note_for(ui: C.Ui, agent: C.Agent): string?
	local dialog, live = Model.live(agent)
	if dialog == nil or live == nil then
		return nil
	end
	if live.step == "note" then
		return live.note_for or ""
	end
	-- A form's note on the card: the option of the field it is on.
	local group = Model.answer_input_group(ui, agent)
	local n = tonumber(string.match(Model.answer_input_key(ui, agent), "^note(%d+)$"))
	if live.form and group ~= nil and n ~= nil then
		local field = if live.fields ~= nil then live.fields[group] else nil
		return if field ~= nil then field.options[n] or "" else ""
	end
	local answer = Model.answering(ui, agent)
	if live.step == "question" and answer ~= nil and answer.pick == "note" and answer.note ~= nil then
		return dialog.options[answer.note] or ""
	end
	return nil
end

-- Whether the card's field takes text: a reply to an idle agent, or an answer
-- of your own to its dialog.
function Model.takes_text(ui: C.Ui, agent: C.Agent): boolean
	return Model.can_send(agent) or Model.answer_field(ui, agent)
end

return Model
