--!nonstrict
-- Run with: luau tests/actions.test.luau
local Ask = require("../lib/ask")
local C = require("../lib/contracts")
local Actions = require("../lib/actions")
Actions.sha256 = require("./helpers/fake_sha256")
local json = require("./helpers/json")
local selectors = require("./samples/selectors")
local Commands = require("../lib/commands")
local command_samples = require("./samples/commands")

local T = require("./helpers/check")
local check = T.check

local function show(value): string
	if type(value) == "table" then
		local parts = {}
		for k, v in value do
			table.insert(parts, tostring(k) .. "=" .. show(v))
		end
		table.sort(parts)
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return tostring(value)
end

local NOW = 100000
local CWD = "/work/ledger-app"

-- What the kv store does to a value: a fresh copy, so no table is shared.
local function roundtrip(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in value do
		out[k] = roundtrip(v)
	end
	return out
end

local function user(text: string)
	return { role = "user", text = text }
end

local function assistant(text: string)
	return { role = "assistant", text = text }
end

-- A fake world: transcripts by pane, the ask dialogs open in panes (as
-- lib/ask.luau reads them), omp's receipts by pane (FEED.md §4.11), and
-- every verb call recorded.
local function new_world()
	return {
		calls = {},
		messages = {},
		sends = {}, -- omp's receipts by pane, oldest first
		compactions = {}, -- omp's compaction runs by pane, oldest first (FEED.md §4.12)
		side_runs = {}, -- omp's side-question runs by pane, oldest first (FEED.md §4.13)
		feed = true, -- false: no fresh feed, so no receipts
		feed_compactions = true, -- false: the feed's writer keeps no compaction runs
		feed_side_runs = true, -- false: the feed's writer keeps no side-question runs
		-- true: the compaction runs come from a 0.391.0 writer, which keeps
		-- only handoffs (`Feed.compactions`' third value)
		compactions_legacy = nil,
		-- What omp does with a `/btw <question>` it gets: the state of the run
		-- the writer records for it ("started", "not_started"), or nil for no
		-- run yet.
		side_state = "started",
		-- The feed's live facts by pane (`{ model, effort, run_started, turn_started }`, lib/feed.luau
		-- `Feed.live_facts`); a pane without an entry has none (an older writer).
		live_facts = {},
		unreceipted = false, -- true: omp writes no receipt for what it gets
		fail_reads = 0, -- transcript reads that fail
		fail_surface = 0, -- surface reads that fail
		ask_error = nil,
		delivery_error = nil,
		fresh = {},
		agent_error = nil,
		rows = {},
		start_pane = 7001,
		open_error = nil,
		dialogs = {},
		event_error = nil,
		event_fail_at = nil, -- the event number that fails
	}
end

local function count(world, verb: string, pane: number?): number
	local n = 0
	for _, call in world.calls do
		if call.verb == verb and (pane == nil or call.pane == pane) then
			n += 1
		end
	end
	return n
end

local function last_call(world, verb: string)
	for i = #world.calls, 1, -1 do
		if world.calls[i].verb == verb then
			return world.calls[i]
		end
	end
	return nil
end

-- The reads of omp's receipts, and the pane of the newest one.
local function receipt_reads(world): number
	return count(world, "receipts")
end

local function last_receipt_pane(world): number?
	local call = last_call(world, "receipts")
	return if call ~= nil then call.pane else nil
end

-- omp gets a text through `ask`, its steer or its follow-up: Simul's
-- extension writes a `held` receipt for it, as omp/simul-feed.ts does, at
-- a time in milliseconds that never repeats. omp's composer trims the text
-- first, Unicode spaces too (JavaScript trim()), and the receipt names the
-- trimmed text.
local function got(world, pane: number, text: string)
	local body = C.composer_body(text, 1)
	if world.unreceipted or body == "" then
		return
	end
	world.ms = (world.ms or 0) + 1
	world.sends[pane] = world.sends[pane] or {}
	table.insert(world.sends[pane], { fp = Actions.fingerprint(body), at = (if world.ctx ~= nil then world.ctx.now else NOW) + world.ms / 1000, state = "held" })
end

-- omp takes (`taken`) or gives back (`back`) the oldest text it holds (with
-- `text`, the oldest of that text); `via` says how (FEED.md §4.11:
-- "message", "free", "composer").
local function settle(world, pane: number, state: string, via: string?, text: string?)
	local fp = if text ~= nil then Actions.fingerprint(text) else nil
	for _, receipt in world.sends[pane] or {} do
		if receipt.state == "held" and (fp == nil or receipt.fp == fp) then
			receipt.state, receipt.via = state, via
			return
		end
	end
end

-- The runs of a feed's list for session "s<pane>", as the window's verbs
-- give them: nil, nil without a fresh feed; nil and the feed's time when
-- its writer keeps no such runs (`keeps` false).
local function runs_of(world, runs, keeps: boolean, session: string)
	local pane = tonumber(string.match(session, "^s(%d+)$"))
	local written = world.feed_written or NOW + 2
	if not world.feed then
		return nil, nil, pane
	elseif not keeps then
		return nil, written, pane
	end
	local out = {}
	for _, run in runs[pane] or {} do
		table.insert(out, table.clone(run))
	end
	return out, written, pane
end

local function make_verbs(world)
	local function log(verb: string, pane, extra)
		local entry = extra or {}
		entry.verb, entry.pane = verb, pane
		table.insert(world.calls, entry)
	end
	return {
		-- `world.unsure`: the pane may sleep though the list has it awake.
		unsure = function() return world.unsure == true end,
		remote = function(_cx, pane) return world.remote == pane end,
		-- `world.wake`: nil while the pane wakes, "ready", or { "failed", why }.
		wake = function(_cx, pane, state)
			log("wake", pane, { first = next(state) == nil })
			state.seen = true
			if type(world.wake) == "table" then return world.wake[1], world.wake[2] end
			return world.wake, nil
		end,
		-- `world.holds`: Tern keeps the prompt for a pane that is not ready
		-- (`try_ask`'s "queued").
		ask = function(_cx, pane, text, literal, rewound, resend)
			log("ask", pane, { text = text, literal = literal, rewound = rewound, resend = resend })
			if world.ask_error ~= nil then
				return false, world.ask_error
			end
			got(world, pane, text)
			return true, nil, world.holds
		end,
		-- What Tern's listing says of a held prompt: `world.held`, nil when
		-- it cannot be read; "pending" until the test sets it.
		held_prompt = function(_cx, pane)
			log("held_prompt", pane)
			if world.held == false then
				return nil, nil
			end
			return world.held or "pending", world.held_error
		end,
		steer = function(_cx, pane, text)
			log("steer", pane, { text = text })
			got(world, pane, text)
			-- omp's side question: the writer records its run.
			if string.match(text, "^/btw .") and world.side_state ~= nil then
				world.side_runs[pane] = world.side_runs[pane] or {}
				table.insert(world.side_runs[pane], { fp = Actions.fingerprint(text), at = world.ctx.now + (world.ms or 0) / 1000, state = world.side_state })
			end
			return true, nil
		end,
		follow_up = function(_cx, pane, text)
			log("follow_up", pane, { text = text })
			got(world, pane, text)
			return true, nil
		end,
		recall = function(_cx, pane, text)
			log("recall", pane, { text = text })
			if world.recall_fails then
				return false, "it is not omp's newest queued message"
			end
			return true, nil
		end,
		edit_turn = function(_cx, pane, text)
			log("edit_turn", pane, { text = text })
			if world.edit_error ~= nil then
				return false, world.edit_error
			end
			return true, nil
		end,
		rewind_read = function(_cx, pane, want, key, req, gen, open)
			log("rewind_read", pane, { want = want, key = key, req = req, gen = gen, open = open })
			if open and not world.rewind_open then
				world.rewind_open = true
				return true, nil, true
			end
			-- omp's page shows: the read waits for the receipt poll.
			if world.rewind_open then return true, nil, "read" end
			return true, nil
		end,
		rewind_do = function(_cx, pane, op)
			log("rewind_do", pane, { op = op })
			return true, nil, "main/8"
		end,
		rewind_to = function(_cx, pane, key, pick, sf, cancel)
			log("rewind_to", pane, { key = key, pick = pick, sf = sf, cancel = cancel })
			return true, nil
		end,
		card_read = function(_cx, pane)
			log("card_read", pane)
			return true, nil
		end,
		card_wake = function(_cx, pane)
			log("card_wake", pane)
			return true, nil
		end,
		rewind_poll = function(_cx, check, now_s, now_ms)
			log("rewind_poll", check.pane, { check = check })
			return world.rewind_poll, nil
		end,
		fill = function(_cx, pane, text)
			log("fill", pane, { text = text })
			if world.fill_ready == false then
				return false, "its pane shows no omp composer"
			end
			return true, nil
		end,
		undo_rewind = function(_cx, pane, rewound, resend)
			log("undo_rewind", pane, { rewound = rewound, resend = resend })
			return true, nil
		end,
		transcript = function(_cx, pane, last)
			log("transcript", pane, { last = last })
			if world.fail_reads > 0 then
				world.fail_reads -= 1
				return nil
			end
			local all = world.messages[pane]
			if all == nil then
				return nil
			end
			local out = {}
			for i = math.max(1, #all - last + 1), #all do
				table.insert(out, all[i])
			end
			return out
		end,
		interrupt = function(_cx, pane)
			log("interrupt", pane)
			return true, nil
		end,
		stop = function(_cx, pane)
			log("stop", pane)
			return true, nil
		end,
		seen = function(_cx, pane)
			log("seen", pane)
		end,
		close_parked = function(_cx, pane, file, idle, review, done)
			log("close_parked", pane, { file = file, idle = idle, review = review })
			if world.close_error ~= nil then
				return false, world.close_error
			end
			if world.hold_close then world.close_done = done else done(true) end
			return true, nil
		end,
		bring = function(_cx, pane, window, cwd, file, idle, review, done)
			log("bring", pane, { window = window, cwd = cwd, file = file, idle = idle, review = review })
			if world.bring_error ~= nil then
				return false, world.bring_error
			end
			if world.hold_close then world.close_done = done else done(true) end
			return true, nil
		end,
		close_background = function(_cx, pane, window, file, idle, review, done)
			log("close_background", pane, { window = window, file = file, idle = idle, review = review })
			if world.hold_close then world.close_done = done else done(true) end
			return true, nil
		end,
		open = function(_cx, cwd, file, options)
			log("open", nil, { cwd = cwd, file = file, options = options })
			if world.open_error ~= nil then
				return nil, world.open_error
			end
			return world.start_pane, nil
		end,
		make_folder = function(_cx, cwd)
			log("make", nil, { cwd = cwd })
			if world.make_error ~= nil then
				return false, world.make_error
			end
			return true, nil
		end,
		-- `git init` ends later: the test calls `world.init_done` when it should.
		init_repo = function(_cx, cwd, done)
			log("init", nil, { cwd = cwd })
			if world.init_error ~= nil then
				return false, world.init_error
			end
			world.init_done = done
			return true, nil
		end,
		-- Kit's write of a new project's bundles ends later too (`world.kit_done`).
		use_bundles = function(_cx, cwd, bundles, done)
			log("kit", nil, { cwd = cwd, bundles = bundles })
			world.kit_done = done
			return true, nil
		end,
		-- The check whether omp can make a worktree ends later too (`world.tree_done`).
		can_worktree = function(_cx, cwd, done)
			log("tree", nil, { cwd = cwd })
			world.tree_done = done
			return true, nil
		end,
		-- A temp start's folder is made by a process: the test calls `world.temp_done`.
		make_temp = function(_cx, stamp, done)
			log("temp", nil, { stamp = stamp })
			world.temp_done = done
			return true, nil
		end,
		-- A sandbox's check of the real place, ended by the test (`world.guard_done`).
		guard_folder = if world.guarded then function(_cx, cwd, done)
			log("guard", nil, { cwd = cwd })
			world.guard_done = done
			return true, nil
		end else nil,
		current_session = function(_cx)
			return world.session
		end,
		shell = function(_cx, cwd)
			log("shell", nil, { cwd = cwd })
			return world.start_pane, nil
		end,
		git = function(_cx, cwd, beside)
			log("git", beside, { cwd = cwd })
			if world.git_error ~= nil then
				return false, world.git_error
			end
			return true, nil
	end,
	files = function(_cx, pane)
		log("files", pane)
		if world.files_error ~= nil then
			return false, world.files_error
		end
		return true, nil
	end,
		move_to_new_tab = function(_cx, pane, session)
			log("move", pane, { session = session })
			return true, nil
		end,
		to_project = function(_cx, pane, cwd, done)
			log("project", pane, { cwd = cwd })
			if world.hold_place then world.placed = done elseif done then done(true) end
			return true, nil
		end,
		agent = function(_cx, pane)
			log("agent", pane)
			local override = world.fresh[pane]
			if override == false then
				return nil, world.agent_error or "the read failed"
			end
			local source = override
			if source == nil then
				for _, candidate in world.rows do
					if candidate.pane == pane then
						source = candidate
					end
				end
			end
			if source == nil then
				return nil, "no such agent"
			end
			return { state = source.state, cwd = source.cwd, session = source.session, omp_session_file = source.omp_session_file, pid = source.pid }, nil
		end,
		delivery_error = function(_cx, pane)
			log("delivery_error", pane)
			return world.delivery_error
		end,
		compactions = function(_cx, session)
			local out, written, pane = runs_of(world, world.compactions, world.feed_compactions, session)
			log("compactions", pane)
			return out, written, if out ~= nil then world.compactions_legacy else nil
		end,
		side_runs = function(_cx, session)
			local out, written, pane = runs_of(world, world.side_runs, world.feed_side_runs, session)
			log("side_runs", pane)
			return out, written
		end,
		live_facts = function(_cx, session, pane)
			log("live_facts", pane)
			if not world.feed or session ~= "s" .. pane then
				return nil
			end
			local facts = world.live_facts[pane]
			return if facts ~= nil then table.clone(facts) else nil
		end,
		receipts = function(_cx, session)
			local pane = tonumber(string.match(session, "^s(%d+)$"))
			log("receipts", pane)
			if not world.feed then
				return nil
			end
			local out = {}
			for _, receipt in world.sends[pane] or {} do
				table.insert(out, table.clone(receipt))
			end
			return out
		end,
		dialog = function(_cx, pane)
			log("dialog", pane)
			return world.dialogs[pane]
		end,
		event = function(_cx, pane, ev)
			log("event", pane, { ev = ev })
			if world.event_fail_at ~= nil and count(world, "event") == world.event_fail_at then
				return false, world.event_error or "the event failed"
			end
			return true, nil
		end,
		keys = function(_cx, pane, text)
			log("keys", pane, { text = text })
			return true, nil
		end,
		-- A pane's surface: `world.surface(pane, opts)` when the test gives
		-- one, else omp's transcript region drawn from `world.messages`, as
		-- omp 18.20.3 draws it: one top-level node per message (id `m.id`,
		-- else its place), a user message a card with role `omp.user` whose
		-- `md` child holds the text.
		surface = function(_cx, pane, opts)
			log("surface", pane, { root = opts.root })
			if world.surface ~= nil then
				return world.surface(pane, opts)
			end
			local all = world.messages[pane]
			if all == nil then
				return nil
			end
			if world.fail_surface > 0 then
				world.fail_surface -= 1
				return nil
			end
			-- A message with role "error" or "warning" is omp's notice (its
			-- text in a `text` node), "bash" its run of a shell command;
			-- `world.dock[pane]`, omp's working label in its dock.
			local function node(i: number, whole: boolean)
				local m = all[i]
				local id = m.id or tostring(i)
				if m.role == "toast" then
					return { id = id, k = "text", p = { role = "omp.toast.status", text = m.text } }
				end
				if m.role == "error" or m.role == "warning" or m.role == "bash" then
					local role = if m.role == "bash" then "omp.bash" else "omp.notice." .. m.role
					return { id = id, k = "row", p = { role = role }, c = if whole then { { id = id .. ".1", k = "text", p = { text = m.text } } } else nil }
				end
				local user = m.role == "user"
				return {
					id = id,
					k = if user then "card" else "col",
					p = { role = if user then "omp.user" else "omp.assistant" },
					c = if whole then { { id = id .. ".tools", k = "row", p = { role = "omp.user.tools" } }, { id = id .. ".1", k = "md", p = { text = m.text } } } else nil,
				}
			end
			if opts.root == "main" then
				local rows = {}
				for i in all do
					table.insert(rows, node(i, false))
				end
				return { main = { id = "main", k = "col", c = rows } }
			elseif opts.root == "layer" then
				-- `world.layer[pane]`: what is open over omp's composer.
				local layer = if world.layer ~= nil then world.layer[pane] else nil
				return if layer ~= nil then { main = layer } else nil
			elseif opts.root == "dock" then
				-- `world.composer[pane]`: omp's composer text; `world.queue[pane]`:
				-- the texts in omp's queue (as omp shows them), oldest first.
				local label = if world.dock ~= nil then world.dock[pane] else nil
				local typed = if world.composer ~= nil then world.composer[pane] else nil
				local queued = if world.queue ~= nil then world.queue[pane] else nil
				if label == nil and typed == nil and queued == nil then
					return nil
				end
				local kids = {}
				if label ~= nil then
					table.insert(kids, { id = "w", k = "text", p = { role = "omp.working.label", text = label } })
				end
				for i, text in queued or {} do
					table.insert(kids, { id = "q" .. i, k = "row", p = { role = "omp.queue.item", title = "Steering" }, c = { { id = "q" .. i .. ".t", k = "text", p = { text = text } } } })
				end
				if typed ~= nil then
					table.insert(kids, { id = "j", k = "col", p = { role = "omp.editor" }, c = { { id = "j.line", k = "row", p = { role = "omp.composer.line" }, c = { { id = "j.line/input", k = "editor", p = { text = typed } } } } } })
				end
				return { main = { id = "dock", k = "col", c = kids } }
			end
			for i, m in all do
				if (m.id or tostring(i)) == opts.root then
					return { main = node(i, true) }
				end
			end
			return nil
		end,
	}
end

-- An agent row as the window lists it. Only an omp has an omp session (the
-- host half finds it by omp's session file): a row with another program
-- has none unless `extra` gives one.
local function row(pane: number, state: string?, since: number?, extra)
	local agent = { pane = pane, state = state or "idle", since = since or 100, cwd = CWD, session = pane * 10 }
	if state == "parked" then agent.omp_session_file = "/s/parked.jsonl" end
	for k, v in extra or {} do
		agent[k] = v
	end
	if agent.omp_session == nil and (agent.program == nil or agent.program == "omp") then
		agent.omp_session = "s" .. pane
	end
	return agent
end

local function identity(pane: number, state: string?, since: number?)
	return { pane = pane, cwd = CWD, session = pane * 10, state = state or "idle", since = since or 100,
		parked_file = if state == "parked" then "/s/parked.jsonl" else nil }
end

local function make_ctx(world, agents, gen: string?)
	local ctx = {
		window = "main",
		gen = gen or "g1",
		now = NOW,
		roster_pane = 900,
		agents = agents or { row(5), row(6) },
		verbs = make_verbs(world),
		raise = nil,
		unpark_ok = true,
	}
	world.rows, world.ctx = ctx.agents, ctx
	local function log(verb: string, pane, extra)
		local entry = extra or {}
		entry.verb, entry.pane = verb, pane
		table.insert(world.calls, entry)
	end
	ctx.dismiss = function(_cx, pane, mode, alert, group, at, card)
		log("dismiss", pane, { mode = mode, alert = alert, group = group, at = at, card = card })
	end
	ctx.mark_read = function(_cx, pane, at, state, request)
		log("read", pane, { at = at, state = state, request = request })
		return pane ~= 7
	end
	ctx.restart = function(_cx, targets, reason, idle, done)
		log("restart", nil, { targets = targets, reason = reason, idle = idle })
		if world.hold_close then world.close_done = done else done(true, nil, nil, { targets[1].pane }) end
	end
	ctx.unpark = function(_cx, pane)
		log("unpark", pane)
		return ctx.unpark_ok
	end
	ctx.settings = function(_cx, name, value, base, change)
		log("settings", nil, { name = name, value = value, base = base, change = change })
		if ctx.raise ~= nil then
			error(ctx.raise)
		end
	end
	return ctx
end

local function rec(id: string, act: string, fields)
	local record = { id = id, gen = "b1", act = act, at = NOW }
	for k, v in fields or {} do
		record[k] = v
	end
	return record
end

local function send_rec(id: string, pane: number, text: string, ident)
	return rec(id, "send", { pane = pane, identity = ident or identity(pane), payload = { text = text, draft = id } })
end

local function box(records, gen: string?, schema: number?)
	return { schema = schema or C.SCHEMA, block = 900, gen = gen or "b1", records = records }
end

-- One window turn: handle, write (the round trip), dispatch, write.
local function cycle(outbox, acks, ctx)
	local a, _, ids = Actions.handle(nil, roundtrip(outbox), roundtrip(acks), ctx)
	a = roundtrip(a)
	a = Actions.dispatch(nil, a, ctx, ids)
	return roundtrip(a)
end

local function tick(acks, ctx)
	return roundtrip((Actions.tick(nil, roundtrip(acks), ctx)))
end

local function ack_of(acks, id: string)
	return acks.acks[id]
end

local function final_count(acks): number
	local n = 0
	for _ in acks.acks do
		n += 1
	end
	return n
end

-- A send goes only to the omp session the block's list showed, by the
-- session file Tern names. The feed's id can be older than that file.
do
	local function send(seen: string?, file: string?, extra: { [string]: any }?, at_dispatch: string?, at_read: string?)
		Actions.reset()
		local world = new_world()
		local ctx = make_ctx(world, { row(5, "idle", 100, { omp_session = "a", omp_session_file = file }) })
		local record = send_rec("900.s.1", 5, "hello")
		record.payload.omp_session = seen
		for k, v in extra or {} do record.payload[k] = v end
		local acks, _, ids = Actions.handle(nil, roundtrip(box({ record })), nil, ctx)
		if at_dispatch ~= nil then ctx.agents[1].omp_session_file = at_dispatch end
		if at_read ~= nil then world.fresh[5] = { state = "idle", cwd = ctx.agents[1].cwd, session = ctx.agents[1].session, omp_session_file = at_read } end
		acks = roundtrip((Actions.dispatch(nil, roundtrip(acks), ctx, ids)))
		return ack_of(acks, "900.s.1"), count(world, "ask")
	end
	-- An image is a path of this machine: omp on another host would drop it
	-- without a word.
	local function to(remote: number?, images: boolean?)
		Actions.reset()
		local world = new_world()
		world.remote = remote
		local ctx = make_ctx(world, { row(5, "idle", 100) })
		local record = send_rec("900.s.1", 5, "look @/tmp/a.png")
		record.payload.images = images
		return ack_of(cycle(box({ record }), nil, ctx), "900.s.1"), count(world, "ask")
	end
	local far, went = to(5, true)
	check("a send with an image does not go to another host", far.status == "not_sent" and went == 0 and string.find(far.detail, "another host", 1, true) ~= nil, show(far))
	far, went = to(5, nil)
	check("its text alone does", went == 1, show(far))
	far, went = to(nil, true)
	check("an image goes to an agent on this machine", went == 1, show(far))
	-- Nor does its stop or its rewind act for a text that cannot go after it.
	for act, verb in { interrupt = "interrupt", ["edit-turn"] = "edit_turn" } do
		for _, images in { true, false } do
			Actions.reset()
			local world = new_world()
			world.remote = 5
			local ctx = make_ctx(world, { row(5, if act == "interrupt" then "working" else "idle", 100) })
			local record = send_rec("900.s.1", 5, "look")
			record.act, record.payload = act, { text = "look", images = if images then true else nil }
			record.identity.state = ctx.agents[1].state
			local ack = ack_of(cycle(box({ record }), nil, ctx), "900.s.1")
			check(act .. (if images then " waits for no image" else " without an image acts"), count(world, verb) == if images then 0 else 1, show(ack))
		end
	end
	local got, sent = send("a", "/x/1_b.jsonl")
	check("a send for another omp session does not go", got.status == "not_sent" and got.detail == "its session changed" and sent == 0, show(got))
	got, sent = send("a", "/x/1_a.jsonl", nil, "/x/1_b.jsonl")
	check("nor one whose session changes before the call", got.status == "not_sent" and got.detail == "its session changed" and sent == 0, show(got))
	got, sent = send("a", "/x/1_a.jsonl", nil, nil, "/x/1_b.jsonl")
	check("nor one whose new session only the read before the call names", got.status == "not_sent" and got.detail == "its session changed" and sent == 0, show(got))
	local function goes(name: string, ...)
		local ack, n = send(...)
		check(name, ack.status ~= "not_sent" and n == 1, show(ack))
	end
	goes("the session the card showed takes it, also resumed from the same file", "a", "/x/1_a.jsonl")
	goes("a card that knew no session file sends", nil, "/x/1_b.jsonl")
	goes("a pane Tern names no file for refuses nothing", "b", nil)
	goes("a resend keeps its own guard", "a", "/x/1_b.jsonl", { rewound = "key", resend = true })
end

-- /new can beat both Tern's file and the window list. A fresh writer
-- for that very process is evidence even when both still agree.
for _, case in { { "send", "ask", "hello" }, { "send", "steer", "." }, { "send", "steer", "/compact" },
	{ "interrupt", "interrupt" }, { "recall", "recall", "same words" } } do
	Actions.reset()
	local world = new_world()
	local state = if case[1] == "send" then "idle" else "working"
	local ctx = make_ctx(world, { row(5, state, 100, { omp_session_file = "/x/1_s5.jsonl", pid = 42 }) })
	ctx.verbs.session_now = function(_, _, pid) return if pid == 42 then "s50" else nil end
	local record = send_rec("900.b1.1", 5, case[3], identity(5, state))
	record.act, record.identity.omp_session, record.payload.omp_session = case[1], "s5", "s5"
	local result = ack_of(cycle(box({ record }), nil, ctx), record.id)
	check("the live writer moved to s50 before " .. case[1] .. " " .. tostring(case[3]),
		result.detail == "its session changed" and count(world, case[2]) == 0 and count(world, "seen") == 0, show(result))
end

-- A picked command still waits for room when Tern catches up with the
-- feed, then goes back to the previous file. The feed still shows s5.
do
	local AfterDialog = require("../lib/after_dialog")
	local ui, said = { drafts = {} }, {}
	local agent = row(5, "waiting_input", 100, { exact_session = "s50" })
	local function due(room)
		return AfterDialog.due(ui, { agent }, function() return room end, function() return false end, said)
	end
	AfterDialog.put(ui, agent, "cmd", "5:compact", NOW)
	due(false)
	check("the original file may still lag during a dialog", AfterDialog.of(ui, 5) ~= nil and #said == 0)
	agent.exact_session = "s5"
	due(false)
	agent.exact_session = "s50"
	due(false)
	agent.state, agent.exact_session = "idle", "s5"
	check("a deferred command never runs after a switch away and back", due(true) == nil and #said == 1
		and string.find(said[1], "its session changed", 1, true) ~= nil, show(said))
	agent.state, agent.exact_session = "waiting_input", "s50"
	AfterDialog.put(ui, agent, "cmd", "5:compact", NOW)
	agent.state, agent.exact_session = "idle", "s5"
	local ready = due(true)
	check("catching up alone still runs the command in s5", ready ~= nil and ready.session == "s5", show(ready))
end

-- The dialog in s5 ended. Only the fresh read sees a subsequent /resume;
-- neither idle nor the enclosing Tern session changed.
do
	for _, chord in { "shift+tab", "ctrl+p" } do
		for _, case in {
			{ "unchanged", "s5", nil, 1 },
			{ "another file", "s6", nil, 0 },
			{ "another file before the feed changes", "s6", "s5", 0 },
			{ "feed ahead of Tern", "s4", "s5", 1, "s4" },
			{ "another live session", "s5", "s6", 0 },
		} do
			Actions.reset()
			local world = new_world()
			local ctx = make_ctx(world, { row(5, "idle", 100, { omp_session_file = "/x/1_" .. (case[5] or "s5") .. ".jsonl" }) })
			world.fresh[5] = row(5, "idle", 100, { omp_session_file = "/x/1_" .. case[2] .. ".jsonl", pid = 42 })
			ctx.verbs.session_now = function(_, _, pid) return if pid == 42 then case[3] else nil end
			local id = identity(5)
			id.omp_session = "s5"
			local record = rec("900.b1.1", "model-cycle", { pane = 5, identity = id, payload = { chord = chord } })
			local got = ack_of(cycle(box({ record }), nil, ctx), record.id)
			check("deferred " .. chord .. ", " .. case[1], count(world, "keys") == case[4]
				and (if case[4] == 1 then got.status == "done" else got.status == "refused" and got.detail == "its session changed"), show(got))
		end
	end
end

-- A reply to a pane Tern hibernated goes by `ask`: Tern keeps it, wakes the
-- pane and sends it once omp is ready. A slash command needs the live pane:
-- it waits, unacked, while Simul wakes it, and the pane's later records too.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(81, "idle", 100, { sleep = "asleep" }) })
	local function send(id, text)
		local acks = cycle(box({ send_rec(id, 81, text) }), nil, ctx)
		return ack_of(acks, id)
	end
	local reply = send("900.b1.1", "hello")
	check("a reply to a sleeping pane goes to Tern, which wakes it", count(world, "ask") == 1)
	check("the reply waits for omp's receipt while Tern wakes the pane", reply.status == "queued")
	local held = box({ send_rec("900.b1.2", 81, "/compact"), rec("900.b1.3", "interrupt", { pane = 81, identity = identity(81) }) })
	local acks = cycle(held, nil, ctx)
	acks = cycle(held, acks, ctx)
	check("a slash command to a sleeping pane waits while it wakes, and so does the act after it", ack_of(acks, "900.b1.2") == nil
		and ack_of(acks, "900.b1.3") == nil and count(world, "wake", 81) == 2 and count(world, "steer") == 0 and count(world, "ask") == 1)
	-- omp is back: its idle state can start anew.
	world.wake = "ready"
	ctx.agents[1].since = 250
	acks = cycle(held, acks, ctx)
	check("the command goes once, through omp's composer, when omp is back", count(world, "steer", 81) == 1 and last_call(world, "steer").text == "/compact"
		and ack_of(acks, "900.b1.2").dispatch ~= nil and ack_of(acks, "900.b1.3") ~= nil, show(acks))
	acks = cycle(held, acks, ctx)
	check("the awake pane is not woken again, nor the command sent again", count(world, "wake", 81) == 3 and count(world, "steer", 81) == 1)
end

-- A wake that fails, an agent that changed and a pane that changed while it
-- woke end the act with its reason; nothing reaches the pane.
do
	Actions.reset()
	local world = new_world()
	local function fresh(since: number?)
		return make_ctx(world, { row(81, "idle", since or 100, { sleep = "asleep", program = "omp" }) })
	end
	world.wake = { "failed", "the agent did not wake: no session file" }
	local acks = cycle(box({ send_rec("900.w1.1", 81, "/compact"), rec("900.w1.2", "edit-turn", { pane = 81, identity = identity(81), payload = { text = "Go", wake = true } }) }), nil, fresh())
	check("a failed wake keeps the command unsent, with why", ack_of(acks, "900.w1.1").status == "not_sent" and ack_of(acks, "900.w1.1").detail == "the agent did not wake: no session file", show(acks))
	check("a failed wake refuses an edit, with why", ack_of(acks, "900.w1.2").status == "refused" and count(world, "edit_turn") == 0 and count(world, "steer") == 0, show(acks))
	local wakes = count(world, "wake")
	acks = cycle(box({ send_rec("900.w1.3", 81, "/compact") }), nil, fresh(300))
	check("an agent that is not the one you saw is not woken", ack_of(acks, "900.w1.3").status == "not_sent" and count(world, "wake") == wakes, show(acks))
	world.wake = nil
	local ctx = fresh()
	local edit = box({ rec("900.w1.4", "edit-turn", { pane = 81, identity = identity(81), payload = { text = "Go", wake = true } }) })
	acks = cycle(edit, nil, ctx)
	check("an edit waits for the wake", ack_of(acks, "900.w1.4") == nil and count(world, "edit_turn") == 0)
	world.wake = "ready"
	ctx.agents[1].state = "working"
	acks = cycle(edit, acks, ctx)
	check("an agent that began to work meanwhile is not rewound", ack_of(acks, "900.w1.4").status == "refused" and count(world, "edit_turn") == 0, show(acks))
	ctx = fresh()
	acks = cycle(box({ rec("900.w1.5", "edit-turn", { pane = 81, identity = identity(81), payload = { text = "Go", wake = true } }) }), nil, ctx)
	check("an edit goes once omp is back", ack_of(acks, "900.w1.5").status == "done" and count(world, "edit_turn", 81) == 1, show(acks))
	-- An edit whose block did not know of the wake would rewind after the block
	-- gave it up.
	world.wake = nil
	local edits = count(world, "edit_turn")
	acks = cycle(box({ rec("900.w1.6", "edit-turn", { pane = 81, identity = identity(81), payload = { text = "Go" } }) }), nil, fresh())
	check("an edit whose card saw the pane awake is refused at once", ack_of(acks, "900.w1.6").status == "refused" and count(world, "edit_turn") == edits, show(acks))
	-- A pane can sleep before the list shows it: a command to one that may
	-- looks first; a plain reply goes to Tern at once.
	do
		local again = new_world()
		again.unsure = true
		local live = make_ctx(again, { row(81, "idle", 100, { program = "omp" }) })
		local second = box({ send_rec("900.w2.1", 81, "/compact") })
		local got = cycle(second, nil, live)
		check("a command soon after a wake looks at the pane first", ack_of(got, "900.w2.1") == nil and count(again, "wake", 81) == 1 and count(again, "steer") == 0, show(got))
		again.wake = "ready"
		got = cycle(second, got, live)
		check("and goes once the pane is known to be awake", count(again, "steer", 81) == 1)
		cycle(box({ send_rec("900.w2.2", 81, "hello") }), nil, live)
		check("a plain reply does not wait for the look", count(again, "ask", 81) == 1 and count(again, "wake", 81) == 2)
		again.wake = nil
		local edit_soon = box({ rec("900.w2.3", "edit-turn", { pane = 81, identity = identity(81), payload = { text = "Go" } }) })
		got = cycle(edit_soon, nil, live)
		live.now += 9
		got = cycle(edit_soon, got, live)
		check("an edit whose pane sleeps again ends before its card gives up", ack_of(got, "900.w2.3").status == "refused" and count(again, "edit_turn") == 0, show(got))
	end
	-- Another session opened in the pane while it woke.
	ctx = fresh()
	ctx.agents[1].omp_session = "a"
	local late = box({ send_rec("900.w1.7", 81, "/compact") })
	acks = cycle(late, nil, ctx)
	ctx.agents[1].omp_session, world.wake = "b", "ready"
	acks = cycle(late, acks, ctx)
	check("a command never goes to another session", ack_of(acks, "900.w1.7").detail == "its session changed" and count(world, "steer") == 0, show(acks))
	-- A block gives up on another window's record after TIME.list_stale_s.
	world.wake = nil
	ctx = fresh()
	local far = send_rec("900.w1.8", 81, "/compact")
	far.window = "w2"
	acks = cycle(box({ far }), nil, ctx)
	ctx.now += C.TIME.list_stale_s - 4
	acks = cycle(box({ far }), acks, ctx)
	-- The wake alone, for a role switch: done once omp is back, at once on a
	-- live one, never on another agent.
	do
		local bare = new_world()
		local there = make_ctx(bare, { row(81, "idle", 100, { sleep = "asleep", program = "omp" }), row(82, "idle", 100, { program = "omp" }) })
		local records = box({ rec("900.w3.1", "wake-omp", { pane = 81, identity = identity(81) }), rec("900.w3.2", "wake-omp", { pane = 82, identity = identity(82) }) })
		local got = cycle(records, nil, there)
		check("wake-omp waits for the pane, and a live one is done at once", ack_of(got, "900.w3.1") == nil and ack_of(got, "900.w3.2").status == "done" and count(bare, "wake", 82) == 0, show(got))
		bare.wake = "ready"
		got = cycle(records, got, there)
		check("wake-omp is done once omp is back", ack_of(got, "900.w3.1").status == "done", show(got))
		check("and says which pane slept", ack_of(got, "900.w3.1").detail == "woke" and ack_of(got, "900.w3.2").detail == nil, show(got))
		local other = make_ctx(bare, { row(81, "idle", 300, { sleep = "asleep", program = "omp" }) })
		got = cycle(box({ rec("900.w3.3", "wake-omp", { pane = 81, identity = identity(81) }) }), nil, other)
		local old = rec("900.w3.4", "wake-omp", { pane = 81, identity = identity(81) })
		old.at -= 61
		local wakes = count(bare, "wake")
		local late = cycle(box({ old }), nil, make_ctx(bare, { row(81, "idle", 100, { sleep = "asleep", program = "omp" }) }))
		check("wake-omp wakes nothing once its switch gave up", ack_of(late, "900.w3.4").status == "refused" and count(bare, "wake") == wakes, show(late))
		check("wake-omp refuses an agent that changed", ack_of(got, "900.w3.3").status == "refused", show(got))
	end
	-- An edit has its own block's limit there too: that block saw the pane
	-- awake and waits 15 s, not TIME.list_stale_s.
	do
		local other = new_world()
		other.unsure = true
		local there = make_ctx(other, { row(81, "idle", 100, { program = "omp" }) })
		local edit_far = rec("900.w1.9", "edit-turn", { pane = 81, identity = identity(81), payload = { text = "Go" } })
		edit_far.window = "w2"
		local got = cycle(box({ edit_far }), nil, there)
		there.now += 20
		other.wake = "ready"
		got = cycle(box({ edit_far }), got, there)
		check("an edit from another window never rewinds after its card gave up", ack_of(got, "900.w1.9").status == "refused" and count(other, "edit_turn") == 0, show(got))
	end
	check("a wake for another window's roster ends before that roster gives up", ack_of(acks, "900.w1.8").status == "not_sent" and count(world, "steer") == 0, show(acks))
end

-- A send too long for the outbox waits in a file (lib/spill.luau): the window
-- reads it back and sends the whole text; a file that is gone or was changed
-- fails the send, and a file outside the folder is never read.
do
	Actions.reset()
	local Spill = require("../lib/spill")
	local files = {}
	local fs = {
		read = function(path, max) local t = files[path]; if t == nil or #t > max then error("no file") end; return t end,
		write = function(path, text) files[path] = text end,
		list = function() return {} end,
		mkdir = function() end,
		remove = function(path) files[path] = nil end,
		exists = function(path) return files[path] ~= nil end,
	}
	local long = string.rep("line of a long pasted prompt\n", 400)
	local world = new_world()
	world.messages[5] = { user("start") }
	local ctx = make_ctx(world, { row(5, "idle") })
	ctx.data = "/data"
	ctx.read = function(path, max)
		local ok, text = pcall(fs.read, path, max)
		return if ok then text else nil
	end
	local record = send_rec("900.b1.1", 5, long)
	check("spill: a long text goes to a file", Spill.out(record, fs, "/data", NOW) and record.payload.text == nil and files[record.payload.spill.path] == long, show(record.payload))
	check("spill: the record is small", #show(box({ record })) < C.LIMIT.out_bytes)
	local acks = cycle(box({ record }), nil, ctx)
	local asked = nil
	for _, call in world.calls do
		if call.verb == "ask" then asked = call.text end
	end
	check("spill: the window sends the whole text", asked == long and ack_of(acks, "900.b1.1").status ~= "failed", show(ack_of(acks, "900.b1.1")))

	Actions.reset()
	local gone = send_rec("900.b1.2", 5, long)
	Spill.out(gone, fs, "/data", NOW)
	files[gone.payload.spill.path] = "changed"
	local gone_ctx = make_ctx(new_world(), { row(5, "idle") })
	gone_ctx.data, gone_ctx.read = "/data", ctx.read
	local gone_acks = cycle(box({ gone }), nil, gone_ctx)
	check("spill: a changed file fails the send", ack_of(gone_acks, "900.b1.2").status == "failed", show(ack_of(gone_acks, "900.b1.2")))
	local copy = table.clone(gone)
	copy.payload = { draft = "900.b1.2", spill = { field = "text", path = "/etc/passwd", bytes = 4 } }
	files["/etc/passwd"] = "root"
	check("spill: a file outside its folder is never read", Spill.load(copy, ctx.read, "/data") == nil)
	local path = record.payload.spill.path
	Spill.drop(record, fs, "/data")
	check("spill: the file goes with its record", files[path] == nil)
	-- The app's copy of this roster may spill a record of the same id in the
	-- same second: each gets its own file, and each removes only its own.
	local a, b = send_rec("900.b1.9", 5, long), send_rec("900.b1.9", 5, long .. "b")
	Spill.out(a, fs, "/data", NOW)
	Spill.out(b, fs, "/data", NOW)
	check("spill: two copies' records get their own files", a.payload.spill.path ~= b.payload.spill.path and files[a.payload.spill.path] == long)
	Spill.drop(b, fs, "/data")
	check("spill: removing one keeps the other", files[a.payload.spill.path] == long)
end

-- A side question starts beside the turn: omp's run of it in the feed
-- (FEED.md §4.13) is the receipt. A recall takes the newest queued send out
-- of omp and stops its receipt.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("start") }
	local ctx = make_ctx(world, { row(5, "working") })
	local function mode_rec(id: string, text: string)
		return rec(id, "send", { pane = 5, identity = identity(5, "working"), payload = { text = text, draft = id, mode = "steer" } })
	end
	local acks = cycle(box({ mode_rec("900.b1.1", "/btw what are you doing"), mode_rec("900.b1.2", "use the cache") }), nil, ctx)
	check("slash: a command is sent once omp takes it, and says where its answer is", ack_of(acks, "900.b1.1").status == "sent" and ack_of(acks, "900.b1.1").detail == nil, show(ack_of(acks, "900.b1.1")))
	-- An idle agent's command goes through omp's composer too, never as a prompt.
	local idle_world = new_world()
	idle_world.messages[6] = { user("start") }
	local idle_ctx = make_ctx(idle_world, { row(6, "idle") })
	local idle_acks = cycle(box({ rec("900.b1.7", "send", { pane = 6, identity = identity(6, "idle"), payload = { text = "/btw why", draft = "900.b1.7" } }) }), nil, idle_ctx)
	check("slash: an idle agent's command goes through its composer", count(idle_world, "steer", 6) == 1 and count(idle_world, "ask") == 0 and ack_of(idle_acks, "900.b1.7").status == "sent", show(ack_of(idle_acks, "900.b1.7")))
	local model_acks = cycle(box({ rec("900.b1.8", "send", { pane = 6, identity = identity(6, "idle"), payload = { text = "/model", draft = "900.b1.8" } }) }), nil, idle_ctx)
	check("slash: another command waits for omp's receipt", ack_of(model_acks, "900.b1.8").status == "confirming" and ack_of(model_acks, "900.b1.8").dispatch.command.name == "model", show(ack_of(model_acks, "900.b1.8")))
	check("slash: a receipt omp still holds waits", tick(model_acks, idle_ctx).acks["900.b1.8"].status == "confirming")
	settle(idle_world, 6, "taken", "free", "/model")
	local settled = tick(model_acks, idle_ctx).acks["900.b1.8"]
	check("slash: omp ran it (its receipt), with no words", settled.status == "sent" and settled.detail == nil, show(settled))
	check("slash: plain text waits in omp's queue", ack_of(acks, "900.b1.2").status == "queued")
	check("slash: only a word after the slash is a command", Actions.command("/btw x") and Actions.command("  /compact") and not Actions.command("/tmp/a.png is broken") and not Actions.command("see /btw"))
	local recall = rec("900.b1.3", "recall", { pane = 5, identity = identity(5, "working"), payload = { draft = "900.b1.2", text = "use the cache" } })
	acks = cycle(box({ mode_rec("900.b1.1", "/btw what are you doing"), mode_rec("900.b1.2", "use the cache"), recall }), acks, ctx)
	check("recall: omp's Edit gets the text as sent", count(world, "recall", 5) == 1 and last_call(world, "recall").text == "use the cache" and ack_of(acks, "900.b1.3").status == "done", show(ack_of(acks, "900.b1.3")))
	local held = ack_of(acks, "900.b1.2")
	check("recall: the recalled send's receipt stops", held.status == "done" and held.detail == "recalled" and held.dispatch.state == "done", show(held))
	local reads = receipt_reads(world)
	acks = tick(acks, ctx)
	check("recall: a recalled send is never read again", receipt_reads(world) == reads)
	local previous = identity(5, "working")
	previous.session += 1
	local stale = cycle(box({ rec("900.b1.5", "recall", { pane = 5, identity = previous, payload = { draft = "900.b1.9", text = "use the cache" } }) }), acks, ctx)
	check("recall leaves identical text in a different session alone", ack_of(stale, "900.b1.5").status == "refused" and count(world, "recall", 5) == 1)
	world.recall_fails = true
	local refused = cycle(box({ rec("900.b1.4", "recall", { pane = 5, identity = identity(5, "working"), payload = { draft = "900.b1.9", text = "x" } }) }), acks, ctx)
	check("recall: omp's refusal fails the recall", ack_of(refused, "900.b1.4").status == "failed" and ack_of(refused, "900.b1.4").detail == "it is not omp's newest queued message", show(ack_of(refused, "900.b1.4")))
end

do
	-- A recall uses the original dispatch, even after the draft follows
	-- a new session. The same message can be newest in both queues.
	for _, reload in { false, true } do
		Actions.reset()
		local world = new_world()
		local ctx = make_ctx(world, { row(5, "working") })
		local first = send_rec("900.b1.1", 5, "same words", identity(5, "working"))
		first.payload.mode = "follow_up"
		local acks = cycle(box({ first }), nil, ctx)
		if reload then Actions.reset(); ctx.gen = "g2" end
		ctx.agents[1].omp_session = "s50"
		local recall = rec("900.b1.2", "recall", { pane = 5, identity = identity(5, "working"), payload = { draft = first.id, text = "same words" } })
		acks = cycle(box({ first, recall }), acks, ctx)
		check("a recall never pulls equal text from s50, reload " .. tostring(reload),
			ack_of(acks, recall.id).status == "refused" and ack_of(acks, first.id).status == "queued" and count(world, "recall") == 0, show(acks))
	end
end

do
	-- `cold-skip`: omp's own compaction before the next send is cancelled
	-- by a click on its composer chip (omp 19.5.1), to the surface it was read from.
	local chip = { id = "dock.mode", k = "chip", p = { role = "omp.composer.mode", actions = { click = "compaction.cancel" } } }
	local function dock(with_chip: boolean)
		return function(_pane, opts)
			if opts.root ~= "dock" then return nil end
			return { surface = { id = "s:4" }, main = { id = "dock", k = "col", c = { { id = "dock.composer", k = "row", c = if with_chip then { chip } else {} } } } }
		end
	end
	Actions.reset()
	local world = new_world()
	world.surface = dock(true)
	local ctx = make_ctx(world, { row(6, "idle") })
	local acks = cycle(box({ rec("900.b1.1", "cold-skip", { pane = 6, identity = identity(6, "idle") }) }), nil, ctx)
	local clicked = last_call(world, "event")
	check("cold-skip: the chip's cancel goes to omp as its click, stamped with the surface", ack_of(acks, "900.b1.1").status == "done" and clicked ~= nil
		and clicked.ev.ev == "action" and clicked.ev.id == "dock.mode" and clicked.ev.act == "compaction.cancel" and clicked.ev.sf == "s:4", show(ack_of(acks, "900.b1.1")))
	world = new_world()
	world.surface = dock(false)
	ctx = make_ctx(world, { row(6, "idle") })
	acks = cycle(box({ rec("900.b1.2", "cold-skip", { pane = 6, identity = identity(6, "idle") }) }), nil, ctx)
	check("cold-skip: no chip, nothing to cancel", ack_of(acks, "900.b1.2").status == "done" and count(world, "event") == 0)
	world = new_world()
	world.surface = dock(true)
	ctx = make_ctx(world, { row(6, "working") })
	acks = cycle(box({ rec("900.b1.3", "cold-skip", { pane = 6, identity = identity(6, "idle") }) }), nil, ctx)
	check("cold-skip: an agent that is no longer the one picked for is refused, nothing clicked", ack_of(acks, "900.b1.3").status == "refused" and count(world, "event") == 0)
end

-- A handoff's outcome comes from omp's events through the feed (FEED.md
-- §4.12), never from omp's screen: its run, claimed by the fingerprint of
-- the text omp got and its place after the runs omp had before the send.
-- Background handoff has no user turn to watch. Silence at its deadline is not success.
for _, pair in { { "/handoff", "/handoff" }, { "/compact handoff", "/handoff" },
	{ "/compact handoff\u{A0}focus on tests", "/handoff focus on tests" },
	{ "/compact" .. string.rep(" ", 601) .. "handoff late mode", "/handoff late mode" } } do
	local text, wire = pair[1], pair[2]
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("start") }
	local ctx = make_ctx(world, { row(5, "working", nil, { program = "omp" }) })
	local record = send_rec("900.b1.1", 5, text, identity(5, "working"))
	record.payload.mode = "steer"
	local acks = cycle(box({ record }), nil, ctx)
	local ack = ack_of(acks, record.id)
	check(wire .. " uses the draft-safe command and keeps the original card text in the receipt",
		ack.status == "confirming" and last_call(world, "steer").text == wire
			and ack.dispatch.command.name == "handoff" and ack.dispatch.command.text == string.sub(text, 1, 600)
			and ack.dispatch.command.feed == true and ack.dispatch.command.asked == "handoff"
			and ack.dispatch.text_fp == Actions.fingerprint(wire), show(ack))
	ctx.now = ack.dispatch.deadline
	local expired = ack_of(tick(acks, ctx), record.id)
	check(wire .. " stays unconfirmed without evidence", expired.status == "unconfirmed" and expired.detail == "omp did not confirm the handoff", show(expired))
end

-- `/handoff --local` saves a brief and compacts nothing: no compaction run
-- to wait for; it goes by its receipt.
for _, text in { "/handoff --local", "/handoff: --local" } do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("start") }
	local ctx = make_ctx(world, { row(5, "idle", nil, { program = "omp" }) })
	local acks = cycle(box({ send_rec("900.b1.1", 5, text) }), nil, ctx)
	local ack = ack_of(acks, "900.b1.1")
	check(text .. " is no compaction", ack.status == "confirming" and ack.dispatch.command.feed == nil
		and ack.dispatch.command.asked == nil and ack.dispatch.command.name ~= "handoff", show(ack))
	settle(world, 5, "taken", "free")
	check(text .. " is sent on its receipt", ack_of(tick(acks, ctx), "900.b1.1").status == "sent")
end

do
	local fp = Actions.fingerprint("/handoff")
	local function setup(state: string?)
		Actions.reset()
		local world = new_world()
		world.messages[6] = { user("start") }
		-- An earlier handoff omp already ended: never this send's.
		world.compactions[6] = { { fp = fp, asked = "handoff", at = NOW - 50, state = "done", started_at = NOW - 50, done_at = NOW - 40 } }
		local ctx = make_ctx(world, { row(6, state or "idle") })
		local record = send_rec("900.b1.9", 6, "/handoff", identity(6, state or "idle"))
		if state == "working" then
			record.payload.mode = "steer"
		end
		local acks = cycle(box({ record }), nil, ctx)
		return world, ctx, acks, record.id
	end
	local world, ctx, acks, id = setup()
	local waiting = ack_of(acks, id)
	check("handoff: waits, saying what omp does", waiting.status == "confirming" and waiting.detail == "omp is handing off the context"
		and waiting.dispatch.command.floor == NOW - 50, show(waiting))
	check("handoff: an earlier run of the same text is not this send's", ack_of(tick(acks, ctx), id).status == "confirming")
	table.insert(world.compactions[6], { fp = fp, asked = "handoff", at = NOW + 0.2, state = "running", started_at = NOW + 0.2 })
	local changed, visible
	acks, changed, visible = Actions.tick(nil, acks, ctx, { [id] = true })
	local running = ack_of(acks, id)
	check("handoff: the roster sees new progress in the same second", changed and visible and waiting.at == running.at
		and C.ack_stamp(waiting) ~= C.ack_stamp(running), show(running))
	check("handoff: omp's start moves the card (lib/handoffs.luau)", running.status == "confirming" and running.detail == Commands.HANDOFF_PROGRESS
		and running.dispatch.command.run == NOW + 0.2, show(running))
	world.compactions[6][2].state, world.compactions[6][2].done_at = "done", NOW + 20
	local done = ack_of(tick(acks, ctx), id)
	check("handoff: omp's end is the outcome, with no words", done.status == "sent" and done.detail == nil, show(done))

	for _, case in {
		{ state = "cancelled", detail = "Handoff cancelled" },
		{ state = "failed", error = "provider overloaded", detail = "provider overloaded" },
		{ state = "failed", detail = "the handoff did not finish" },
		{ state = "not_started", detail = "omp did not start the handoff" },
	} do
		world, ctx, acks, id = setup()
		table.insert(world.compactions[6], { fp = fp, asked = "handoff", at = NOW + 0.2, state = case.state, done_at = NOW + 1, error = case.error })
		local ended = ack_of(tick(acks, ctx), id)
		check("handoff: " .. case.state .. " is a failure: " .. case.detail, ended.status == "failed" and ended.detail == case.detail, show(ended))
	end

	-- omp refused it: the card shows omp's own words, read from its screen
	-- for display only (a real omp 19.5.1 refusal).
	local refused = json.decode((command_samples :: any).handoff_19_5_refused)
	local shown = { id = "main", k = "col", c = table.move(refused.c, 1, #refused.c - 1, 1, {}) }
	Actions.reset()
	world = new_world()
	world.surface = function(_pane, opts)
		if opts.root == "main" then
			return { main = shown }
		end
		for _, node in shown.c do
			if node.id == opts.root then
				return { main = node }
			end
		end
		return nil
	end
	ctx = make_ctx(world, { row(6, "idle") })
	acks = cycle(box({ send_rec("900.b1.10", 6, "/handoff", identity(6, "idle")) }), nil, ctx)
	shown = refused
	world.compactions[6] = { { fp = fp, asked = "handoff", at = NOW + 0.2, state = "not_started", done_at = NOW + 10 } }
	acks = tick(acks, ctx)
	local words = ack_of(acks, "900.b1.10")
	check("handoff: a refusal shows omp's words", words.status == "failed" and words.detail == "Nothing to compact (session too small)", show(words))
	-- omp's screen changed shape: the state still holds, in Simul's words.
	world.surface = function() return { main = { id = "main", k = "col", c = { { id = "x", k = "card" } } } } end
	acks = cycle(box({ send_rec("900.b1.11", 6, "/handoff", identity(6, "idle")) }), acks, ctx)
	table.insert(world.compactions[6], { fp = fp, asked = "handoff", at = NOW + 0.3, state = "not_started", done_at = NOW + 10 })
	local unseen = ack_of(tick(acks, ctx), "900.b1.11")
	check("handoff: an unknown screen, still the refusal", unseen.status == "failed" and unseen.detail == "omp did not start the handoff", show(unseen))

	-- Tern names an agent's program by the first word of the line its shell
	-- ran: `cd /work && omp` lists as `cd`, `SIMUL_FEED_DIR=/x/feed omp` as
	-- `feed`. With an omp session it is omp all the same: its /handoff goes by
	-- its run, and omp's refusal comes back to the card, never `sent` at once
	-- (sandbox, omp 19.5.1, 2026-12-12: "Already compacted" was lost).
	for _, program in { "cd", "feed" } do
		Actions.reset()
		world = new_world()
		world.messages[6] = { user("start") }
		world.compactions[6] = { { fp = fp, asked = "handoff", at = NOW - 50, state = "done", started_at = NOW - 50, done_at = NOW - 40 } }
		ctx = make_ctx(world, { row(6, "idle", nil, { program = program, omp_session = "s6" }) })
		acks = cycle(box({ send_rec("900.b1.12", 6, "/handoff", identity(6, "idle")) }), nil, ctx)
		local asked = ack_of(acks, "900.b1.12")
		check("handoff: an omp listed as " .. program .. " waits for its run", asked.status == "confirming"
			and asked.dispatch.command.feed == true and last_call(world, "steer").text == "/handoff", show(asked))
		table.insert(world.compactions[6], { fp = fp, asked = "handoff", at = NOW + 0.2, state = "not_started", done_at = NOW + 3 })
		local refused = ack_of(tick(acks, ctx), "900.b1.12")
		check("handoff: an omp listed as " .. program .. " shows the refusal", refused.status == "failed"
			and refused.detail == "omp did not start the handoff", show(refused))
	end

	-- Two sends of the same text take one run each, in order.
	world, ctx, acks, id = setup()
	acks = cycle(box({ send_rec("900.b1.13", 6, "/handoff", identity(6, "idle")) }), acks, ctx)
	table.insert(world.compactions[6], { fp = fp, asked = "handoff", at = NOW + 0.2, state = "running", started_at = NOW + 0.2 })
	table.insert(world.compactions[6], { fp = fp, asked = "handoff", at = NOW + 0.4, state = "not_started", done_at = NOW + 10 })
	for _ = 1, 4 do
		ctx.now += 1
		acks = tick(acks, ctx)
	end
	local first, second = ack_of(acks, id), ack_of(acks, "900.b1.13")
	check("handoff: two sends claim two runs", first.dispatch.command.run ~= second.dispatch.command.run
		and first.status ~= second.status, show({ first, second }))

	-- omp applies a handoff written beside a turn when the turn ends: the
	-- wait goes on while the agent works, and ends once it stops.
	world, ctx, acks, id = setup("working")
	table.insert(world.compactions[6], { fp = fp, asked = "handoff", at = NOW + 0.2, state = "running", started_at = NOW + 0.2 })
	ctx.now = ack_of(acks, id).dispatch.deadline
	acks = tick(acks, ctx)
	check("handoff: a running handoff beside a turn waits past the deadline", ack_of(acks, id).status == "confirming", show(ack_of(acks, id)))
	ctx.agents = { row(6, "idle") }
	ctx.now = ack_of(acks, id).dispatch.deadline
	check("handoff: once the turn ends, silence at the deadline is unconfirmed", ack_of(tick(acks, ctx), id).status == "unconfirmed")

	-- The feed must hold the send's own input before a run is claimed.
	world, ctx, acks, id = setup()
	world.feed_written = NOW + 1
	table.insert(world.compactions[6], { fp = fp, asked = "handoff", at = NOW + 0.2, state = "running", started_at = NOW + 0.2 })
	acks = tick(acks, ctx)
	check("handoff: no claim before the feed holds the send's input", ack_of(acks, id).dispatch.command.run == nil, show(ack_of(acks, id)))
	ctx.now = NOW + 3
	local quiet = ack_of(tick(acks, ctx), id)
	check("handoff: a quiet feed holds every input after a moment", quiet.dispatch.command.run == NOW + 0.2, show(quiet))

	-- Runs match by time, not by text (omp can turn `:)` into an emoji), and a
	-- handoff that omp started beats one it refused: a /handoff typed in the
	-- pane a moment after the send is not the send's, and of one typed a
	-- moment before, the started one is the handoff that ran.
	for _, case in {
		{ name = "typed after", runs = { { at = NOW + 0.2, state = "running" }, { at = NOW + 0.8, state = "waiting" } }, want = NOW + 0.2 },
		{ name = "typed before", runs = { { at = NOW - 0.1, state = "running" }, { at = NOW + 0.3, state = "waiting" } }, want = NOW - 0.1 },
		{ name = "other text", runs = { { at = NOW + 0.2, state = "running", fp = "9:00000000000000ff" } }, want = NOW + 0.2 },
		{ name = "held by an input hook", runs = { { at = NOW + 4, state = "running" } }, want = NOW + 4 },
	} do
		world, ctx, acks, id = setup()
		world.feed_written = NOW + 5
		for _, run in case.runs do
			table.insert(world.compactions[6], { fp = run.fp or fp, asked = "handoff", at = run.at, state = run.state, started_at = if run.state == "running" then run.at else nil })
		end
		local claimed = ack_of(tick(acks, ctx), id)
		check("handoff: a pane's /handoff " .. case.name .. ": the run that stands for the send", claimed.dispatch.command.run == case.want, show(claimed))
	end

	-- No fresh feed at the send (a session switch): the send waits for one.
	Actions.reset()
	world = new_world()
	world.feed = false
	ctx = make_ctx(world, { row(6, "idle") })
	acks = cycle(box({ send_rec("900.b1.14", 6, "/handoff\u{A0}", identity(6, "idle")) }), nil, ctx)
	local blind = ack_of(acks, "900.b1.14")
	check("handoff: no feed yet, the send waits", blind.status == "confirming" and blind.dispatch.command.floor == nil
		and last_call(world, "steer").text == "/handoff" and blind.dispatch.command.feed == true, show(blind))
	world.feed = true
	world.compactions[6] = { { fp = fp, asked = "handoff", at = NOW + 0.2, state = "done", started_at = NOW + 0.2, done_at = NOW + 8 } }
	check("handoff: the feed comes back with its run", ack_of(tick(acks, ctx), "900.b1.14").status == "sent")

	-- A handoff an older Simul sent: no fingerprint, and silence is no success.
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(6, "idle") })
	local legacy = { status = "confirming", gen = ctx.gen, at = NOW, detail = "omp is handing off the context", dispatch = {
		draft = "old", pane = 6, identity = identity(6, "idle"), text_fp = fp, deadline = NOW + 300, gen = ctx.gen, state = "confirming",
		command = { name = "handoff", text = "/handoff", after = "a", at = NOW } } }
	local legacy_acks = { schema = C.SCHEMA, window = ctx.window, gen = ctx.gen, acks = { ["900.b1.15"] = legacy } }
	local unknown = ack_of(tick(legacy_acks, ctx), "900.b1.15")
	check("handoff: an older Simul's handoff ends unconfirmed", unknown.status == "unconfirmed" and unknown.detail == "omp did not confirm the handoff", show(unknown))

	-- A handoff a 0.391.0 Simul sent by the feed has no `asked`: a handoff's
	-- is "handoff", so it still claims its run.
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(6, "idle") })
	world.compactions[6] = { { fp = fp, asked = "handoff", at = NOW + 0.2, state = "done", started_at = NOW + 0.2, done_at = NOW + 5 } }
	local fed = { status = "confirming", gen = ctx.gen, at = NOW, detail = "omp is handing off the context", dispatch = {
		draft = "old2", pane = 6, identity = identity(6, "idle"), text_fp = fp, deadline = NOW + 300, gen = ctx.gen, state = "confirming",
		command = { name = "handoff", text = "/handoff", after = "a", at = NOW, feed = true, floor = 0 } } }
	local claimed_old = ack_of(tick({ schema = C.SCHEMA, window = ctx.window, gen = ctx.gen, acks = { ["900.b1.16"] = fed } }, ctx), "900.b1.16")
	check("handoff: a 0.391.0 Simul's feed handoff still claims its run", claimed_old.status == "sent" and claimed_old.dispatch.command.run == NOW + 0.2, show(claimed_old))

	-- An omp whose extension keeps no handoff runs: Tern taking the text is all there is to know.
	Actions.reset()
	world = new_world()
	world.feed_compactions = false
	ctx = make_ctx(world, { row(6, "idle") })
	local plain = ack_of(cycle(box({ send_rec("900.b1.12", 6, "/handoff", identity(6, "idle")) }), nil, ctx), "900.b1.12")
	check("handoff: without compaction runs, sent once Tern took it", plain.status == "sent" and plain.dispatch.command == nil and count(world, "steer", 6) == 1, show(plain))

	-- A 0.391.0 writer keeps only handoff runs: a handoff to it waits for
	-- its run; another compaction is sent once Tern takes it.
	Actions.reset()
	world = new_world()
	world.compactions_legacy = true
	world.compactions[6] = {}
	ctx = make_ctx(world, { row(6, "idle") })
	acks = cycle(box({ send_rec("900.b1.17", 6, "/handoff", identity(6, "idle")) }), nil, ctx)
	local old_handoff = ack_of(acks, "900.b1.17")
	check("handoff: a 0.391.0 writer's handoff waits for its run", old_handoff.status == "confirming" and old_handoff.dispatch.command.feed == true, show(old_handoff))
	world.compactions[6] = { { fp = fp, asked = "handoff", at = NOW + 0.2, state = "done", started_at = NOW + 0.2, done_at = NOW + 5 } }
	check("handoff: a 0.391.0 writer's run ends it", ack_of(tick(acks, ctx), "900.b1.17").status == "sent")
	for _, text in { "/compact", "/compact soft", "/compact:remote" } do
		Actions.reset()
		world = new_world()
		world.compactions_legacy = true
		world.compactions[6] = {}
		ctx = make_ctx(world, { row(6, "idle") })
		local other = ack_of(cycle(box({ send_rec("900.b1.18", 6, text, identity(6, "idle")) }), nil, ctx), "900.b1.18")
		check("compact: " .. text .. " to a 0.391.0 writer is sent once Tern took it", other.status == "sent" and other.dispatch.command == nil
			and count(world, "steer", 6) == 1, show(other))
	end
	-- A compaction sent while the feed was missing, whose writer turns out
	-- to keep only handoffs: no run can come, so Tern taking it is all.
	Actions.reset()
	world = new_world()
	world.feed = false
	ctx = make_ctx(world, { row(6, "idle") })
	acks = cycle(box({ send_rec("900.b1.19", 6, "/compact soft", identity(6, "idle")) }), nil, ctx)
	check("compact: no feed yet, the send waits", ack_of(acks, "900.b1.19").status == "confirming", show(ack_of(acks, "900.b1.19")))
	world.feed, world.compactions_legacy, world.compactions[6] = true, true, {}
	local late = ack_of(tick(acks, ctx), "900.b1.19")
	check("compact: then a 0.391.0 writer, sent", late.status == "sent", show(late))
end
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "working", nil, { program = "claude" }) })
	local record = send_rec("900.b1.1", 5, "/compact handoff", identity(5, "working"))
	record.payload.mode = "steer"
	cycle(box({ record }), nil, ctx)
	check("a non-omp pane keeps the original command", last_call(world, "steer").text == "/compact handoff")
end

-- The command reached omp, but only the pre-dispatch ack survived. A
-- generic receipt must not overrule the run, or replace missing rules.
for _, legacy in { false, true } do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local id = "900.b1.1"
	local outbox = box({ send_rec(id, 5, "/compact:soft") })
	local saved = roundtrip((Actions.handle(nil, outbox, nil, ctx)))
	Actions.dispatch(nil, roundtrip(saved), ctx)
	settle(world, 5, "taken", "free")
	world.compactions[5] = { { fp = Actions.fingerprint("/compact soft"), at = NOW + 0.1, asked = "soft", state = "not_started" } }
	if legacy then
		saved.acks[id].dispatch.command = nil
		saved.acks[id].dispatch.text_fp = Actions.fingerprint("/compact soft")
	end
	Actions.reset()
	ctx = make_ctx(world, nil, "g2")
	ctx.now = NOW + 5
	local recovered = ack_of(tick(cycle(outbox, saved, ctx), ctx), id)
	check("reload: a free composer is no compaction, legacy " .. tostring(legacy),
		recovered.status == "unconfirmed" and count(world, "steer") == 1 and count(world, "ask") == 0,
		show(recovered))
end

-- The window saved the command but reloaded before it typed it. The same
-- command run directly in omp, or its effect, does not confirm the send.
do
	local id = "900.b1.1"
	local function reloaded(text: string, act: (any, any) -> ())
		Actions.reset()
		local world = new_world()
		world.live_facts[5] = { model = "a/b", run_started = NOW - 20 }
		world.side_runs[5] = {}
		local ctx = make_ctx(world)
		local outbox = box({ send_rec(id, 5, text) })
		local saved = roundtrip((Actions.handle(nil, roundtrip(outbox), nil, ctx)))
		Actions.reset()
		ctx = make_ctx(world, nil, "g2")
		ctx.now = NOW + 5
		act(world, ctx)
		local acks = tick(cycle(outbox, saved, ctx), ctx)
		check("reload before typing: " .. text .. " is never typed", count(world, "steer") == 0 and count(world, "ask") == 0, show(world.calls))
		return world, ctx, acks
	end
	for _, text in { "/compact", "/compact soft", "/handoff" } do
		local _, _, acks = reloaded(text, function(world)
			world.compactions[5] = { { fp = Actions.fingerprint(text), at = NOW + 2, asked = if text == "/handoff" then "handoff" else string.match(text, " (%a+)$"), state = "done", done_at = NOW + 3 } }
		end)
		check("reload before typing: a direct " .. text .. " does not confirm it", ack_of(acks, id).status == "unconfirmed", show(acks))
	end
	local _, _, acks = reloaded("/usage", function(world)
		got(world, 5, "/usage")
		settle(world, 5, "taken", "free")
	end)
	check("reload before typing: a direct /usage does not confirm it", ack_of(acks, id).status == "unconfirmed", show(acks))
	_, _, acks = reloaded("c", function(_, ctx)
		ctx.agents[1].state, ctx.agents[1].turn_started = "working", NOW + 2
	end)
	check("reload before typing: another turn is not the continue", ack_of(acks, id).status == "unconfirmed", show(acks))

	_, _, acks = reloaded("/switch x/y", function(world) world.live_facts[5].model = "x/y" end)
	check("reload: a model change alone does not confirm /switch", ack_of(acks, id).status == "unconfirmed", show(acks))
	_, _, acks = reloaded("/btw why now", function(world)
		table.insert(world.side_runs[5], { fp = "x", at = NOW + 0.2, state = "started" })
	end)
	check("reload: a side question without its words does not confirm /btw", ack_of(acks, id).status == "unconfirmed", show(acks))

	-- Even a matching receipt and effect cannot identify who typed it.
	for _, text in { "/switch x/y", "/btw why now" } do
		local _, ctx, interrupted = reloaded(text, function(world)
			got(world, 5, text)
			settle(world, 5, "taken", "command")
			if text == "/switch x/y" then
				world.live_facts[5].model = "x/y"
			else
				table.insert(world.side_runs[5], { fp = Actions.fingerprint(text), qfp = Actions.fingerprint("why now"), at = world.sends[5][1].at, state = "started" })
			end
		end)
		local draft = { id = id, pane = 5, state = "sending", buf = { text = text }, sent_text = text }
		local Reply = require("../lib/reply")
		Reply.on_ack(draft, ack_of(interrupted, id))
		Reply.on_ack(draft, ack_of(tick(interrupted, ctx), id))
		check("reload before typing: a direct " .. text .. " leaves the draft", draft.state == "unconfirmed" and draft.buf.text == text, show(draft))
	end
end

-- Once the window saved that it typed the command, a reload still finds its run.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local id = "900.b1.1"
	local outbox = box({ send_rec(id, 5, "/compact soft") })
	local acks = cycle(outbox, nil, ctx)
	check("reload after typing: the compaction waits", ack_of(acks, id).status == "confirming", show(acks))
	Actions.reset()
	ctx = make_ctx(world, nil, "g2")
	ctx.now = NOW + 5
	world.compactions[5] = { { fp = Actions.fingerprint("/compact soft"), at = NOW + 0.2, asked = "soft", state = "done", done_at = NOW + 3 } }
	acks = tick(cycle(outbox, acks, ctx), ctx)
	check("reload after typing: its run confirms it", ack_of(acks, id).status == "sent" and count(world, "steer") == 1, show(acks))
end

-- Every other /compact goes as `/compact` and its arguments trimmed as omp's
-- composer trims them, and ends by its run like a handoff (FEED.md §4.12),
-- in the words of a compaction; only a handoff omp started moves the card
-- (lib/handoffs.luau keys on HANDOFF_PROGRESS).
for _, pair in { { "/compact soft", "/compact soft" }, { " /Compact\u{A0}soft keep the plan\u{3000}", "/compact soft keep the plan" }, { "/compact", "/compact" },
	{ "/compact:soft keep", "/compact soft keep" } } do
	Actions.reset()
	local world = new_world()
	world.messages[6] = { user("start") }
	local ctx = make_ctx(world, { row(6, "idle") })
	local acks = cycle(box({ send_rec("900.b1.1", 6, pair[1], identity(6, "idle")) }), nil, ctx)
	local ack = ack_of(acks, "900.b1.1")
	check(pair[1] .. ": goes as " .. pair[2] .. " and waits for its run", last_call(world, "steer").text == pair[2] and ack.status == "confirming"
		and ack.detail == "omp is compacting the context" and ack.dispatch.command.name == "compact" and ack.dispatch.command.feed == true, show(ack))
end
do
	local function setup()
		Actions.reset()
		local world = new_world()
		world.messages[6] = { user("start") }
		local ctx = make_ctx(world, { row(6, "idle") })
		local acks = cycle(box({ send_rec("900.b1.1", 6, "/compact soft", identity(6, "idle")) }), nil, ctx)
		world.compactions[6] = world.compactions[6] or {}
		return world, ctx, acks, "900.b1.1"
	end
	local world, ctx, acks, id = setup()
	table.insert(world.compactions[6], { fp = "x", at = NOW + 0.2, asked = "soft", state = "running", started_at = NOW + 0.2 })
	acks = tick(acks, ctx)
	local running = ack_of(acks, id)
	check("/compact soft: omp's start is no handoff's progress", running.status == "confirming" and running.detail == "omp is compacting the context"
		and running.dispatch.command.run == NOW + 0.2, show(running))
	world.compactions[6][1].state, world.compactions[6][1].method = "done", "soft"
	local done = ack_of(tick(acks, ctx), id)
	check("/compact soft: omp's end is the outcome, with no words", done.status == "sent" and done.detail == nil, show(done))
	for _, case in {
		{ state = "cancelled", detail = "Compaction cancelled" },
		{ state = "failed", error = "provider overloaded", detail = "provider overloaded" },
		{ state = "failed", detail = "the compaction did not finish" },
		{ state = "not_started", detail = "omp did not start the compaction" },
	} do
		world, ctx, acks, id = setup()
		table.insert(world.compactions[6], { fp = "x", at = NOW + 0.2, asked = "soft", state = case.state, done_at = NOW + 1, error = case.error })
		local ended = ack_of(tick(acks, ctx), id)
		check("/compact soft: " .. case.state .. " is a failure: " .. case.detail, ended.status == "failed" and ended.detail == case.detail, show(ended))
	end
	-- omp's refusal words are display only: the run's state decides.
	world, ctx, acks, id = setup()
	table.insert(world.messages[6], { role = "warning", text = "Compaction failed: Nothing to compact (session too small)" })
	ctx.now = NOW + 1
	check("/compact soft: a refusal's words without a run decide nothing", ack_of(tick(acks, ctx), id).status == "confirming")
	table.insert(world.compactions[6], { fp = "x", at = NOW + 0.2, asked = "soft", state = "not_started", done_at = NOW + 3 })
	local refused = ack_of(tick(acks, ctx), id)
	check("/compact soft: a refusal shows omp's words", refused.status == "failed" and refused.detail == "Compaction failed: Nothing to compact (session too small)", show(refused))
	world, ctx, acks, id = setup()
	ctx.now = ack_of(acks, id).dispatch.deadline
	local silent = ack_of(tick(acks, ctx), id)
	check("/compact soft: silence at the deadline is unconfirmed", silent.status == "unconfirmed" and silent.detail == "omp did not confirm the compaction", show(silent))
	-- omp splits /compact at a colon: the colon form asks the same method.
	Actions.reset()
	world = new_world()
	world.messages[6] = { user("start") }
	ctx = make_ctx(world, { row(6, "idle") })
	local colon = ack_of(cycle(box({ send_rec("900.b1.4", 6, "/compact:soft") }), nil, ctx), "900.b1.4")
	check("/compact:soft: a compaction asked soft", colon.dispatch.command.name == "compact" and colon.dispatch.command.asked == "soft"
		and colon.dispatch.text_fp == Actions.fingerprint("/compact soft"), show(colon))

	-- Only a run asked for the send's method is its own (FEED.md §4.12
	-- `asked`): a /compact typed in the pane with another method is not.
	world, ctx, acks, id = setup()
	check("/compact soft: the send keeps the method it asks", ack_of(acks, id).dispatch.command.asked == "soft", show(ack_of(acks, id)))
	table.insert(world.compactions[6], { fp = "x", at = NOW + 0.2, asked = "remote", state = "done", done_at = NOW + 1 })
	table.insert(world.compactions[6], { fp = "x", at = NOW + 0.3, state = "not_started", done_at = NOW + 1 })
	local other = ack_of(tick(acks, ctx), id)
	check("/compact soft: a run asked for another method is not its own", other.status == "confirming" and other.dispatch.command.run == nil, show(other))
	Actions.reset()
	world = new_world()
	world.messages[6] = { user("start") }
	ctx = make_ctx(world, { row(6, "idle") })
	acks = cycle(box({ send_rec("900.b1.3", 6, "/compact") }), nil, ctx)
	world.compactions[6] = { { fp = "x", at = NOW + 0.2, asked = "soft", state = "done", done_at = NOW + 1 }, { fp = "x", at = NOW + 0.3, state = "done", done_at = NOW + 2 } }
	local bare = ack_of(tick(acks, ctx), "900.b1.3")
	check("/compact: a bare /compact claims only a run that asked no method", bare.status == "sent" and bare.dispatch.command.asked == nil
		and bare.dispatch.command.run == NOW + 0.3, show(bare))

	-- A /compact an older Simul sent and read on omp's screen: unknown.
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(6, "idle") })
	local legacy = { status = "confirming", gen = ctx.gen, at = NOW, detail = "omp is compacting the context", dispatch = {
		draft = "old", pane = 6, identity = identity(6, "idle"), text_fp = Actions.fingerprint("/compact"), deadline = NOW + 300, gen = ctx.gen, state = "confirming",
		command = { name = "compact", text = "/compact", after = "a", at = NOW } } }
	local unknown = ack_of(tick({ schema = C.SCHEMA, window = ctx.window, gen = ctx.gen, acks = { ["900.b1.2"] = legacy } }, ctx), "900.b1.2")
	check("/compact: an older Simul's compaction ends unconfirmed", unknown.status == "unconfirmed" and unknown.detail == "omp did not confirm the compaction", show(unknown))
end

-- The `?` shortcut uses omp's submit action, not Tern's ask or omp's follow-up queue.
for _, case in {
	{ "omp", "idle", "?what changed", "steer", "/btw what changed", "sent" },
	{ "omp", "idle", "\u{FEFF}?\u{A0}café\u{2009}now\u{3000}", "steer", "/btw café\u{2009}now", "sent" },
	{ "omp", "working", " \t?  why\nnow? \n", "steer", "/btw why\nnow?", "sent" },
	{ "omp", "idle", " ? \t", "ask", " ? \t", "queued" },
	{ "omp", "working", "why? now", "follow_up", "why? now", "queued" },
	{ "claude", "idle", " ?why ", "ask", " ?why ", "sent" },
	{ "claude", "working", "?why", "follow_up", "?why", "sent" },
} do
	Actions.reset()
	local program, state, input, verb, wire, status = unpack(case)
	local world = new_world()
	world.messages[5] = {}
	local ctx = make_ctx(world, { row(5, state, nil, { program = program }) })
	local record = send_rec("900.b1.1", 5, input, identity(5, state))
	if state == "working" then record.payload.mode = "follow_up" end
	local ack = ack_of(cycle(box({ record }), nil, ctx), record.id)
	local call = last_call(world, verb)
	check(program .. " " .. state .. " delivers " .. input, call ~= nil and call.text == wire
		and count(world, "ask") + count(world, "steer") + count(world, "follow_up") == 1, show(world.calls))
	check("receipt for " .. input, ack.status == status and (ack.dispatch.command ~= nil) == (string.sub(wire, 1, 5) == "/btw "), show(ack))
end

-- A side question ends by its run in the feed (FEED.md §4.13): the submit
-- alone proves nothing, omp's words decide nothing. A refusal keeps the
-- draft, with omp's words when it shows them (beside a turn, only words that
-- name /btw), else Simul's.
for _, outcome in { "refused", "refused unseen", "accepted", "silent" } do
	Actions.reset()
	local world = new_world()
	local refusal = "A /btw question is still running. Open /btw to view it or cancel it first."
	world.messages[5] = { user("start") }
	world.side_state = nil
	world.side_runs[5] = {}
	local ctx = make_ctx(world, { row(5, "working", nil, { program = "omp" }) })
	local record = send_rec("900.b1.1", 5, "?again", identity(5, "working"))
	record.payload.mode = "steer"
	local acks = cycle(box({ record }), nil, ctx)
	local waiting = ack_of(acks, record.id)
	check("submit alone does not confirm a side question", waiting.status == "confirming" and waiting.detail == "Waiting for omp to accept the side question"
		and waiting.dispatch.command.name == "btw" and waiting.dispatch.command.feed == true, show(waiting))
	local draft = { id = record.id, pane = 5, mode = "steer", state = "sending", buf = { text = "?again" }, sent_text = "?again" }
	local Reply = require("../lib/reply")
	Reply.on_ack(draft, waiting)
	check("a pending side question frees the field and stays out of the queue", draft.buf.text == "" and draft.flights == nil)
	-- The turn's own warning beside it is not the side question's.
	table.insert(world.messages[5], { role = "warning", text = "Fallback: the provider is busy, using another model." })
	local expected, detail = "unconfirmed", "omp did not confirm the side question"
	if outcome == "refused" or outcome == "refused unseen" then
		if outcome == "refused" then
			table.insert(world.messages[5], { role = "toast", text = refusal })
		end
		table.insert(world.side_runs[5], { fp = "x", at = NOW + 0.5, state = "not_started" })
		expected, detail = "failed", if outcome == "refused" then refusal else "omp did not start the side question"
	elseif outcome == "accepted" then
		table.insert(world.side_runs[5], { fp = "x", at = NOW + 0.5, state = "started", topic = "15c0ca80a5fb6653", started_at = NOW + 0.6 })
		expected, detail = "sent", nil
	else
		ctx.now = waiting.dispatch.deadline
	end
	local final = ack_of(tick(acks, ctx), record.id)
	Reply.on_ack(draft, final)
	check(outcome .. " side question has the right receipt and draft", final.status == expected and final.detail == detail
		and draft.buf.text == (if outcome == "accepted" then "" else "?again"), show(final))
end

-- A side question's run is claimed once the feed holds the send's input,
-- one run per send; an omp whose writer keeps no side runs, or a bare /btw
-- (omp's history: no question), is sent once Tern takes it; with no fresh
-- feed the send waits for one.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("start") }
	world.feed_written = NOW + 1
	local ctx = make_ctx(world, { row(5, "idle") })
	local acks = cycle(box({ send_rec("900.b1.1", 5, "/btw why") }), nil, ctx)
	check("side: no claim before the feed holds the send's input", ack_of(acks, "900.b1.1").status == "confirming", show(ack_of(acks, "900.b1.1")))
	world.feed_written = NOW + 2
	acks = tick(acks, ctx)
	check("side: then its run", ack_of(acks, "900.b1.1").status == "sent" and ack_of(acks, "900.b1.1").dispatch.command.run ~= nil, show(ack_of(acks, "900.b1.1")))
	local first_run = ack_of(acks, "900.b1.1").dispatch.command.run
	world.side_state = "not_started"
	acks = cycle(box({ send_rec("900.b1.2", 5, "/btw why") }), acks, ctx)
	local second = ack_of(acks, "900.b1.2")
	check("side: a second send takes its own run", second.status == "failed" and second.detail == "omp did not start the side question"
		and second.dispatch.command.run ~= first_run, show(second))

	Actions.reset()
	world = new_world()
	world.messages[5] = { user("start") }
	world.feed_side_runs = false
	ctx = make_ctx(world, { row(5, "idle") })
	local old = ack_of(cycle(box({ send_rec("900.b1.1", 5, "/btw why") }), nil, ctx), "900.b1.1")
	check("side: without side runs, sent once Tern took it", old.status == "sent" and old.dispatch.command == nil, show(old))
	local bare = ack_of(cycle(box({ send_rec("900.b1.2", 5, "/btw") }), nil, ctx), "900.b1.2")
	check("side: a bare /btw is sent once Tern took it", bare.status == "sent" and bare.dispatch.command == nil, show(bare))

	Actions.reset()
	world = new_world()
	world.messages[5] = { user("start") }
	world.feed = false
	ctx = make_ctx(world, { row(5, "idle") })
	acks = cycle(box({ send_rec("900.b1.1", 5, "/btw why") }), nil, ctx)
	local blind = ack_of(acks, "900.b1.1")
	check("side: no feed yet, the send waits", blind.status == "confirming" and blind.dispatch.command.floor == nil, show(blind))
	world.feed = true
	check("side: the feed comes back with its run", ack_of(tick(acks, ctx), "900.b1.1").status == "sent")
end

-- A side question's run names its question (`qfp`, FEED.md §4.13, writers
-- from 0.393.0): the send claims the run of its own question, not one
-- typed in the pane at the same moment. Without `qfp` the time rule stays.
do
	local function setup(text: string)
		Actions.reset()
		local world = new_world()
		world.messages[5] = { user("start") }
		world.side_state = nil
		world.side_runs[5] = {}
		local ctx = make_ctx(world, { row(5, "idle") })
		return world, ctx, cycle(box({ send_rec("900.b1.1", 5, text) }), nil, ctx)
	end
	local qfp = Actions.fingerprint("why now")
	for _, text in { "/btw why now", " /btw\u{A0}why now\u{3000}", "/btw:why now", "/btw:  why now" } do
		local world, ctx, acks = setup(text)
		local sent = ack_of(acks, "900.b1.1")
		check("side: " .. text .. " keeps its question's fingerprint", sent.dispatch.command.qfp == qfp and sent.dispatch.command.name == "btw", show(sent))
		-- The pane's own question, started a moment later, is not the send's.
		table.insert(world.side_runs[5], { fp = "x", qfp = qfp, at = NOW + 0.2, state = "not_started" })
		table.insert(world.side_runs[5], { fp = "y", qfp = Actions.fingerprint("other"), at = NOW + 0.3, state = "started", started_at = NOW + 0.4 })
		local own = ack_of(tick(acks, ctx), "900.b1.1")
		check("side: " .. text .. " claims the run of its own question", own.status == "failed" and own.dispatch.command.run == NOW + 0.2, show(own))
	end
	local world, ctx, acks = setup("/btw:why now")
	check("side: the colon form goes as typed, fingerprinted so", last_call(world, "steer").text == "/btw:why now"
		and ack_of(acks, "900.b1.1").dispatch.text_fp == Actions.fingerprint("/btw:why now"), show(world.calls))
	-- Rows without `qfp` (a writer before 0.393.0): the started run wins.
	world, ctx, acks = setup("/btw why now")
	table.insert(world.side_runs[5], { fp = "x", at = NOW + 0.2, state = "not_started" })
	table.insert(world.side_runs[5], { fp = "y", at = NOW + 0.3, state = "started", started_at = NOW + 0.4 })
	local by_time = ack_of(tick(acks, ctx), "900.b1.1")
	check("side: without qfp, the time rule", by_time.status == "sent" and by_time.dispatch.command.run == NOW + 0.3, show(by_time))
	-- No run of its question yet: it waits, it takes no other question's.
	world, ctx, acks = setup("/btw why now")
	table.insert(world.side_runs[5], { fp = "y", qfp = Actions.fingerprint("other"), at = NOW + 0.3, state = "started", started_at = NOW + 0.4 })
	local none = ack_of(tick(acks, ctx), "900.b1.1")
	check("side: another question's run is not the send's", none.status == "confirming" and none.dispatch.command.run == nil, show(none))

	-- omp sends the emoji for a typed emoticon, so the run's `qfp` is not the
	-- send's: its input's receipt has the send's words. A near question's run
	-- does not, and the exact question of a later send stays that send's.
	local function input(world: any, fp: string, words: string, question: string, at: number)
		world.sends[5] = world.sends[5] or {}
		table.insert(world.sends[5], { fp = fp, loose = Actions.fingerprint(words), at = at, state = "taken", via = "free" })
		table.insert(world.side_runs[5], { fp = fp, qfp = Actions.fingerprint(question), at = at, state = "started", started_at = at + 0.1 })
	end
	world, ctx, acks = setup("/btw is this right :)")
	world.unreceipted = true
	input(world, "20:0000000000000001", "btw that right", "is that right \u{1F642}", NOW + 0.4)
	local near = ack_of(tick(acks, ctx), "900.b1.1")
	check("side: an emoticon takes no near question's run", near.status == "confirming" and near.dispatch.command.run == nil, show(near))
	input(world, "20:0000000000000002", "btw this right", "is this right \u{1F642}", NOW + 0.3)
	local emoji = ack_of(tick(acks, ctx), "900.b1.1")
	check("side: omp's emoji for an emoticon is claimed by its words", emoji.status == "sent" and emoji.dispatch.command.run == NOW + 0.3, show(emoji))

	world, ctx, acks = setup("/btw is this right :)")
	local converted = Actions.fingerprint("/btw is this right \u{1F642}")
	input(world, converted, "btw this right", "is this right \u{1F642}", NOW + 0.3)
	local run = world.side_runs[5][1]
	run.state, run.started_at = "waiting", nil
	acks = tick(acks, ctx)
	world.feed = false
	ctx.now = ack_of(acks, "900.b1.1").dispatch.deadline
	acks = tick(acks, ctx)
	check("side: a lost waiting question times out", ack_of(acks, "900.b1.1").status == "unconfirmed", show(acks))
	world.feed = true
	run.state, run.started_at = "started", ctx.now
	run.fp = Actions.fingerprint("/btw is this right :)")
	acks = tick(acks, ctx)
	check("side: the original text is not the claimed input", ack_of(acks, "900.b1.1").status == "unconfirmed", show(acks))
	run.fp = converted
	acks = tick(acks, ctx)
	check("side: the converted input confirms the late start", ack_of(acks, "900.b1.1").status == "sent", show(acks))

	world, ctx, acks = setup("/btw is this right :)")
	world.unreceipted = true
	local later = send_rec("900.b1.2", 5, "/btw is this right")
	later.payload.draft = "900.b1.2"
	acks = cycle(box({ later }), acks, ctx)
	input(world, "18:0000000000000003", "btw this right", "is this right", NOW + 0.5)
	-- A tick looks at the send that waited longest.
	acks = tick(acks, ctx)
	ctx.now += 1
	acks = tick(tick(acks, ctx), ctx)
	local first, second = ack_of(acks, "900.b1.1"), ack_of(acks, "900.b1.2")
	check("side: the run of an equal question goes to the send that asked it so", first.dispatch.command.run == nil and second.status == "sent", show(first) .. show(second))

	-- Short questions share their words: with a run of each, words name none.
	world, ctx, acks = setup("/btw is it ok :)")
	world.unreceipted = true
	input(world, "20:0000000000000004", "btw", "no \u{1F642}", NOW + 0.3)
	table.insert(world.side_runs[5], { fp = "17:0000000000000005", qfp = Actions.fingerprint("is it ok \u{1F642}"), at = NOW + 0.4, state = "not_started" })
	table.insert(world.sends[5], { fp = "17:0000000000000005", loose = Actions.fingerprint("btw"), at = NOW + 0.4, state = "back" })
	local short = ack_of(tick(acks, ctx), "900.b1.1")
	check("side: words that two questions share claim neither", short.status == "confirming" and short.dispatch.command.run == nil, show(short))
end

-- Every other command (`/model`, `/switch`, an unknown one, code) ends by
-- its text's receipt (FEED.md §4.11), never by
-- omp's words, which give only the card's words.
do
	local function setup(text: string, state: string?, delayed: boolean?)
		Actions.reset()
		local world = new_world()
		world.unreceipted = delayed == true
		world.messages[5] = { user("start") }
		local ctx = make_ctx(world, { row(5, state or "idle") })
		local record = send_rec("900.b1.1", 5, text, identity(5, state or "idle"))
		if state == "working" then
			record.payload.mode = "steer"
		end
		return world, ctx, cycle(box({ record }), nil, ctx), "900.b1.1"
	end
	local world, ctx, acks, id = setup("/frob")
	check("receipt: held, the command waits", ack_of(acks, id).status == "confirming" and ack_of(acks, id).dispatch.command.feed == nil, show(ack_of(acks, id)))
	table.insert(world.messages[5], { role = "warning", text = "Unknown command /frob" })
	check("receipt: omp's words decide nothing while omp holds it", ack_of(tick(acks, ctx), id).status == "confirming")
	settle(world, 5, "back", "composer")
	local back = ack_of(tick(acks, ctx), id)
	check("receipt: back in omp's composer fails it", back.status == "failed" and back.detail == "omp put it back in its composer", show(back))

	-- An omp on another host: its receipts come in this machine's time, and the
	-- clocks' difference can move while a send waits (lib/remote_window.luau).
	world, ctx, acks, id = setup("go on", "working", true)
	world.unreceipted = false
	got(world, 5, "go on")
	local receipt = world.sends[5][1]
	receipt.key, receipt.at = receipt.at - 5, receipt.at
	acks = tick(acks, ctx)
	local waits = ack_of(acks, id)
	check("receipt: a remote one is claimed by its own host's time", waits.status == "queued" and waits.dispatch.receipt == receipt.key, show(waits))
	receipt.at += 1
	settle(world, 5, "taken")
	local took = ack_of(tick(acks, ctx), id)
	check("receipt: and still tells that omp took it after the clocks moved", took.status == "sent", show(took))

	world, ctx, acks, id = setup("/frob two")
	settle(world, 5, "taken", "message")
	local typed = ack_of(tick(acks, ctx), id)
	check("receipt: a message says omp has no such command", typed.status == "sent" and typed.detail == "omp has no /frob command: it sent the text to the model", show(typed))
	for _, text in { "!echo hi" } do
		world, ctx, acks, id = setup(text)
		settle(world, 5, "taken", "message")
		local message = ack_of(tick(acks, ctx), id)
		check("receipt: " .. text .. " as a message went to the model", message.status == "sent" and message.detail == "omp sent it to the model as a message", show(message))
	end

	-- omp queues a skill sent during a turn, and `/new` drops the queue. Its
	-- receipt goes to the new session's feed and is then taken by a free omp,
	-- as one that ran before the switch is.
	for _, case in {
		{ "/skill:review the plan", "working", true, "unconfirmed" },
		{ "/skill:review the plan", "working", false, "sent" },
		{ "/skill:review the plan", "working", true, "sent", "command" },
		{ "/skill:review the plan", "idle", true, "sent" },
		{ "/new", "working", true, "sent" },
		{ "/resume", "working", true, "sent" },
	} do
		for _, how in { "Tern names it", "Tern is behind" } do
			Actions.reset()
			world = new_world()
			world.messages[5] = { user("start") }
			ctx = make_ctx(world, { row(5, case[2], 100, { omp_session = "s5", omp_session_file = "/x/1_s5.jsonl" }) })
			local record = send_rec("900.b1.1", 5, case[1], identity(5, case[2]))
			record.payload.mode = if case[2] == "working" then "steer" else nil
			record.payload.omp_session = "s5"
			acks = cycle(box({ record }), nil, ctx)
			check("skill: waits for omp", ack_of(acks, "900.b1.1").status == "confirming", show(ack_of(acks, "900.b1.1")))
			if case[3] then
				world.sends[15] = world.sends[5]
				ctx.agents[1].omp_session = "s15"
				if how == "Tern names it" then ctx.agents[1].omp_session_file = "/x/2_s15.jsonl"
				else ctx.verbs.session_now = function() return "s15" end end
				acks = tick(acks, ctx)
				check("skill: held over the switch, it still waits", ack_of(acks, "900.b1.1").status == "confirming", show(ack_of(acks, "900.b1.1")))
			end
			settle(world, 5, "taken", case[5] or "free")
			local got = ack_of(tick(acks, ctx), "900.b1.1")
			check((if case[5] ~= nil then "omp ran " else "") .. case[1] .. " to an agent that is " .. case[2] .. ", " .. (if case[3] then "then a new session, " .. how else "no new session") .. ": " .. case[4], got.status == case[4], show(got))
		end
	end

	-- What omp showed for the card: its new notice, or what it opened. A
	-- feed without live facts (an older writer) leaves /switch to its receipt.
	world, ctx, acks, id = setup("/switch nope")
	check("receipt: without live facts, /switch goes by its receipt", ack_of(acks, id).dispatch.command.live == nil, show(ack_of(acks, id)))
	table.insert(world.messages[5], { role = "error", text = "Model nope not found" })
	settle(world, 5, "taken", "free")
	local said = ack_of(tick(acks, ctx), id)
	check("receipt: taken, with omp's notice as words", said.status == "sent" and said.detail == "Model nope not found", show(said))
	world, ctx, acks, id = setup("/model")
	world.layer = { [5] = { id = "layer", k = "col", c = { { id = "p", k = "picker", p = { title = "Models" } } } } }
	settle(world, 5, "taken", "free")
	local picked = ack_of(tick(acks, ctx), id)
	check("receipt: taken, with what omp opened", picked.status == "sent" and picked.detail == "omp opened Models in its pane", show(picked))
	world, ctx, acks, id = setup("/skill:review the plan")
	world.layer = { [5] = { id = "layer", k = "col", c = { { id = "p", k = "picker", p = { title = "Commands" } } } } }
	settle(world, 5, "taken", "command")
	local ran = ack_of(tick(acks, ctx), id)
	check("receipt: a skill that omp ran opened no menu that is open in the pane", ran.status == "sent" and ran.detail == nil, show(ran))
	world, ctx, acks, id = setup("/switch x/y", "working")
	table.insert(world.messages[5], { role = "warning", text = "Fallback: the provider is busy, using another model." })
	settle(world, 5, "taken", "free")
	local aside = ack_of(tick(acks, ctx), id)
	check("receipt: beside a turn, the turn's notice is not the command's", aside.status == "sent" and aside.detail == nil, show(aside))

	-- The deadline: a receipt omp still holds is no outcome. The wait goes
	-- on while the agent works (omp holds a command while a tool runs), up
	-- to the cap of a compaction's wait; then it is unconfirmed. None is unknown.
	world, ctx, acks, id = setup("/usage")
	ctx.now = ack_of(acks, id).dispatch.deadline
	local held = ack_of(tick(acks, ctx), id)
	check("receipt: still held at the deadline is unconfirmed, never sent", held.status == "unconfirmed" and held.detail == "omp still holds it", show(held))
	world, ctx, acks, id = setup("/usage", "working")
	ctx.now = ack_of(acks, id).dispatch.deadline
	acks = tick(acks, ctx)
	local busy = ack_of(acks, id)
	check("receipt: held while the agent works, the wait goes on", busy.status == "confirming" and busy.dispatch.deadline > ctx.now, show(busy))
	settle(world, 5, "taken", "free")
	check("receipt: taken after the first deadline, sent", ack_of(tick(acks, ctx), id).status == "sent")
	world, ctx, acks, id = setup("/usage", "working")
	ctx.now = NOW + 1800
	local capped = ack_of(tick(acks, ctx), id)
	check("receipt: held at the cap while working is unconfirmed", capped.status == "unconfirmed" and capped.detail == "omp still holds it", show(capped))
	world, ctx, acks, id = setup("/usage", "working")
	ctx.now = ack_of(acks, id).dispatch.deadline
	acks = tick(acks, ctx)
	ctx.agents = { row(5, "idle") }
	ctx.now = ack_of(acks, id).dispatch.deadline
	local stopped = ack_of(tick(acks, ctx), id)
	check("receipt: held once the turn ended, unconfirmed at the deadline", stopped.status == "unconfirmed" and stopped.detail == "omp still holds it", show(stopped))

	-- A late skill needs the receipt from the skill itself. A free
	-- composer after the deadline cannot prove that omp ran it.
	world, ctx, acks, id = setup("/skill:review the plan")
	ctx.now = ack_of(acks, id).dispatch.deadline
	acks = cycle(box({}), tick(acks, ctx), ctx)
	settle(world, 5, "taken", "free")
	ctx.now += 1
	acks = tick(acks, ctx)
	check("late skill: free does not confirm execution", ack_of(acks, id).status == "unconfirmed", show(acks))
	world.sends[5][1].via = "command"
	local proved = ack_of(tick(acks, ctx), id)
	check("late skill: the claimed command receipt confirms it without replay", proved.status == "sent" and count(world, "steer") == 1, show(proved))

	-- A slash command goes as typed, trimmed only at both ends as omp's
	-- composer trims it: its newlines and indentation stay. omp trims Unicode
	-- spaces (a trailing NBSP) before it fingerprints the text, so the send's
	-- fingerprint is that of the text as sent.
	world, ctx, acks, id = setup(" /Frob\u{A0}two  words\u{A0}")
	local canon = ack_of(acks, id)
	check("canonical: the command goes trimmed, fingerprinted as sent", last_call(world, "steer").text == "/Frob\u{A0}two  words"
		and canon.dispatch.text_fp == Actions.fingerprint("/Frob\u{A0}two  words") and canon.dispatch.command.text == " /Frob\u{A0}two  words\u{A0}", show(canon))
	settle(world, 5, "taken", "free")
	check("canonical: its receipt matches", ack_of(tick(acks, ctx), id).status == "sent")
	world, ctx, acks, id = setup("\n/frob first line\n  indented\n\tlast \n")
	check("canonical: newlines and indentation inside stay", last_call(world, "steer").text == "/frob first line\n  indented\n\tlast"
		and ack_of(acks, id).dispatch.text_fp == Actions.fingerprint("/frob first line\n  indented\n\tlast"), show(world.calls))
	settle(world, 5, "taken", "free")
	check("canonical: a multi-line command's receipt matches", ack_of(tick(acks, ctx), id).status == "sent")
	world, ctx, acks, id = setup("/usage\u{A0}")
	check("canonical: a trailing NBSP goes", last_call(world, "steer").text == "/usage" and ack_of(acks, id).dispatch.text_fp == Actions.fingerprint("/usage"))
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("start") }
	world.unreceipted = true
	ctx = make_ctx(world, { row(5, "idle") })
	acks = cycle(box({ send_rec("900.b1.1", 5, "/usage") }), nil, ctx)
	ctx.now = ack_of(acks, "900.b1.1").dispatch.deadline - 1
	check("receipt: none yet, the command waits", ack_of(tick(acks, ctx), "900.b1.1").status == "confirming")
	ctx.now += 1
	local none = ack_of(tick(acks, ctx), "900.b1.1")
	check("receipt: none in the wait is unconfirmed", none.status == "unconfirmed" and none.detail == "omp did not confirm the command", show(none))

	-- An omp whose feed keeps no receipts: sent once Tern takes it.
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("start") }
	world.feed = false
	ctx = make_ctx(world, { row(5, "idle") })
	local blind = ack_of(cycle(box({ send_rec("900.b1.1", 5, "/model") }), nil, ctx), "900.b1.1")
	check("receipt: without receipts, sent once Tern took it", blind.status == "sent" and blind.dispatch.command == nil, show(blind))
end

-- A /switch goes by the feed's model (lib/feed.luau `Feed.live_facts`), not
-- by its receipt: omp takes a /switch it refuses as freely as one it runs.
-- Sent once the model changed after the send; failed when omp settled the
-- receipt and the model stayed for 3 s, with omp's words when it shows them.
do
	local function setup(state: string?)
		Actions.reset()
		local world = new_world()
		world.messages[5] = { user("start") }
		world.live_facts[5] = { model = "anthropic/claude-haiku-4-5" }
		local ctx = make_ctx(world, { row(5, state or "idle") })
		local record = send_rec("900.b1.1", 5, "/switch x/y", identity(5, state or "idle"))
		if state == "working" then
			record.payload.mode = "steer"
		end
		return world, ctx, cycle(box({ record }), nil, ctx), "900.b1.1"
	end
	local world, ctx, acks, id = setup()
	local waiting = ack_of(acks, id)
	check("switch: the feed's model at the send is kept", waiting.status == "confirming" and waiting.dispatch.command.live == true
		and waiting.dispatch.command.model == "anthropic/claude-haiku-4-5", show(waiting))
	settle(world, 5, "taken", "free")
	world.live_facts[5].model = "x/y"
	local switched = ack_of(tick(acks, ctx), id)
	check("switch: sent once the feed's model changed", switched.status == "sent" and switched.detail == nil, show(switched))

	world, ctx, acks, id = setup("working")
	world.live_facts[5].model = "x/y"
	check("switch: a model change before the receipt settles also counts", ack_of(tick(acks, ctx), id).status == "sent")

	-- A switch sent during a turn may be dropped by /new. Neither a
	-- different session's model nor a free composer proves execution.
	world, ctx, acks, id = setup("working")
	settle(world, 5, "taken", "free")
	world.sends[15] = world.sends[5]
	ctx.agents[1].omp_session, ctx.agents[1].omp_session_file = "s15", "/x/2_s15.jsonl"
	ctx.verbs.live_facts = function() return { model = "x/y" } end
	local moved = ack_of(tick(acks, ctx), id)
	check("switch: another session's model cannot confirm the command", moved.status == "unconfirmed" and moved.detail == "its session changed", show(moved))

	-- omp refused it: the receipt is taken (free) as for a switch it ran.
	world, ctx, acks, id = setup()
	table.insert(world.messages[5], { role = "error", text = "Model x/y not found" })
	settle(world, 5, "taken", "free")
	world.sends[5][1].done_at = NOW + 0.5
	ctx.now = NOW + 3
	acks = tick(acks, ctx)
	check("switch: a free receipt alone is no outcome", ack_of(acks, id).status == "confirming" and ack_of(acks, id).dispatch.command.settled == NOW + 0.5, show(ack_of(acks, id)))
	ctx.now = NOW + 4
	local refused = ack_of(tick(acks, ctx), id)
	check("switch: the model stayed 3 s after omp settled it: failed, with omp's words", refused.status == "failed" and refused.detail == "Model x/y not found", show(refused))

	world, ctx, acks, id = setup()
	settle(world, 5, "back", "composer")
	acks = tick(acks, ctx)
	check("switch: given back, it waits for the model too", ack_of(acks, id).status == "confirming", show(ack_of(acks, id)))
	ctx.now = NOW + 3
	local unchanged = ack_of(tick(acks, ctx), id)
	check("switch: no words, Simul's", unchanged.status == "failed" and unchanged.detail == "omp did not change the model or its thinking level", show(unchanged))

	-- omp sent it to the model as a message: the receipt says so.
	world, ctx, acks, id = setup()
	settle(world, 5, "taken", "message")
	local message = ack_of(tick(acks, ctx), id)
	check("switch: taken as a message, sent with the receipt's words", message.status == "sent" and message.detail == "omp has no /switch command: it sent the text to the model", show(message))

	-- A switch to the model the agent runs (`/switch A:high` on model A, a
	-- level or speed change, or nothing to change) goes by its receipt: the
	-- 3 s rule would fail a switch omp ran.
	local function setup_level(text: string, effort: string?)
		Actions.reset()
		local w = new_world()
		w.messages[5] = { user("start") }
		w.live_facts[5] = { model = "anthropic/claude-haiku-4-5", effort = effort }
		local c = make_ctx(w, { row(5, "idle") })
		return w, c, cycle(box({ send_rec("900.b1.1", 5, text) }), nil, c), "900.b1.1"
	end
	for _, text in { "/switch anthropic/claude-haiku-4-5:high", "/switch Claude-Haiku-4-5", "/switch:claude-haiku-4-5:low --fast" } do
		world, ctx, acks, id = setup_level(text, "low")
		check("switch: the current model goes by its receipt: " .. text, ack_of(acks, id).dispatch.command.live == nil, show(ack_of(acks, id)))
		settle(world, 5, "taken", "free")
		world.sends[5][1].done_at = NOW + 0.5
		ctx.now = NOW + 4
		local same = ack_of(tick(acks, ctx), id)
		check("switch: the current model, taken and unchanged, is sent: " .. text, same.status == "sent", show(same))
	end
	-- Another model whose level is unknown at the send: a level that shows
	-- later is no change, and the model stayed.
	world, ctx, acks, id = setup_level("/switch x/y:high", nil)
	settle(world, 5, "taken", "free")
	world.sends[5][1].done_at = NOW + 0.5
	world.live_facts[5].effort = "high"
	ctx.now = NOW + 4
	local unknown = ack_of(tick(acks, ctx), id)
	check("switch: a level unknown at the send decides nothing", unknown.status == "failed", show(unknown))

	for _, missing in { "model", "effort" } do
		world, ctx, acks, id = setup_level("/switch x/y", "low")
		settle(world, 5, "taken", "free")
		world.live_facts[5][missing] = nil
		acks = tick(acks, ctx)
		check("switch: losing the " .. missing .. " is no model change", ack_of(acks, id).status == "confirming", show(acks))
		ctx.now = ack_of(acks, id).dispatch.deadline
		check("switch: a missing " .. missing .. " leaves the outcome unknown", ack_of(tick(acks, ctx), id).status == "unconfirmed", show(acks))
	end

	-- omp splits /switch at a colon: `/switch:x/y` is a switch to x/y.
	world, ctx, acks, id = setup_level("/switch:x/y", "low")
	check("switch: the colon form goes by the feed's model", ack_of(acks, id).dispatch.command.live == true
		and ack_of(acks, id).dispatch.command.name == "switch" and last_call(world, "steer").text == "/switch:x/y", show(ack_of(acks, id)))
	world.live_facts[5].model = "x/y"
	check("switch: the colon form's model change is sent", ack_of(tick(acks, ctx), id).status == "sent")

	-- A bare /switch opens omp's picker: it goes by its receipt, and the
	-- 3 s rule does not apply.
	world, ctx, acks, id = setup_level("/switch", "low")
	check("switch: a bare /switch goes by its receipt", ack_of(acks, id).dispatch.command.live == nil and count(world, "live_facts", 5) == 0, show(ack_of(acks, id)))
	world.layer = { [5] = { id = "layer", k = "col", c = { { id = "p", k = "picker", p = { title = "Models" } } } } }
	settle(world, 5, "taken", "free")
	world.sends[5][1].done_at = NOW + 0.5
	ctx.now = NOW + 4
	local picker = ack_of(tick(acks, ctx), id)
	check("switch: a bare /switch taken is sent, with what omp opened", picker.status == "sent" and picker.detail == "omp opened Models in its pane", show(picker))
end

for _, text in {"?help", "/compact", "!ls"} do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, {row(5, "idle", nil, {program="omp"})})
	local record = send_rec("900.b1.1", 5, text)
	record.payload.literal = true
	local ack = ack_of(cycle(box({record}), nil, ctx), record.id)
	local call = last_call(world, "ask")
	check("a literal choice reaches only the plain prompt path: " .. text, call and call.literal == true and call.text == text
		and count(world, "steer") == 0 and ack.status == "queued" and ack.dispatch.command == nil, show(ack))
end

-- A send to a working agent goes the way the block picked (omp's steer or
-- follow-up, never `ask`: Tern's pending prompt would refuse every later one),
-- and its receipt waits while the agent works.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("start") }
	local ctx = make_ctx(world, { row(5, "working"), row(6, "working") })
	local function mode_rec(id: string, pane: number, mode: string?)
		return rec(id, "send", { pane = pane, identity = identity(pane, "working"), payload = { text = "use the cache", draft = id, mode = mode } })
	end
	local acks = cycle(box({ mode_rec("900.b1.1", 5, "follow_up"), mode_rec("900.b1.2", 6, "steer") }), nil, ctx)
	check("working send: a follow-up goes through omp's follow-up", count(world, "follow_up", 5) == 1 and last_call(world, "follow_up").text == "use the cache" and ack_of(acks, "900.b1.1").status == "queued")
	check("working send: a steer goes through omp's steer", count(world, "steer", 6) == 1 and ack_of(acks, "900.b1.2").status == "queued")
	check("working send: a working agent is never asked", count(world, "ask") == 0)
	check("working send: the dispatch keeps its mode", ack_of(acks, "900.b1.1").dispatch.mode == "follow_up")

	-- omp holds both (a follow-up until the turn ends): its receipt says so,
	-- also long after the deadline.
	ctx.now = NOW + C.TIME.receipt_timeout_s * 5
	acks = tick(acks, ctx)
	acks = tick(acks, ctx)
	check("working send: a held receipt keeps it queued past the deadline", ack_of(acks, "900.b1.1").status == "queued" and ack_of(acks, "900.b1.2").status == "queued", show(ack_of(acks, "900.b1.1")))
	settle(world, 5, "taken")
	acks = tick(acks, ctx)
	acks = tick(acks, ctx)
	check("working send: once omp takes it, it is sent", ack_of(acks, "900.b1.1").status == "sent" and ack_of(acks, "900.b1.2").status == "queued", show(ack_of(acks, "900.b1.1")))

	-- Before Tern types, omp hears which session the text is for (FEED.md
	-- §4.17); a text it refused for that is not sent, a command too.
	for name, case in {
		["a reply"] = { text = "hello", said = true },
		["a steer"] = { text = "hello", mode = "steer", said = true },
		["a command"] = { text = "/model", said = true },
		["a side question"] = { text = "/btw why now", said = true },
		["a handoff"] = { text = "/handoff", said = true },
		["omp's continue shortcut"] = { text = "." },
		["a bare /btw"] = { text = "/btw" },
		["a sleeping pane"] = { text = "hello", sleep = "asleep" },
		["a list with no session"] = { text = "hello", unseen = true },
		["a text Tern did not type"] = { text = "hello", said = true, fails = true },
	} do
		Actions.reset()
		local told_world = new_world()
		told_world.messages[5] = { user("start") }
		told_world.side_runs[5], told_world.compactions[5] = {}, {}
		told_world.unreceipted, told_world.side_state = true, nil
		local state = if case.mode ~= nil then "working" else "idle"
		local told_ctx = make_ctx(told_world, { row(5, state, 100, { omp_session = "s5", omp_session_file = "/x/1_s5.jsonl", sleep = case.sleep }) })
		local wants, taken_back, typed = {}, 0, nil
		told_ctx.verbs = table.clone(told_ctx.verbs)
		told_ctx.verbs.expect = function(_cx, session, pane, want)
			typed = count(told_world, "ask") + count(told_world, "steer")
			table.insert(wants, { session = session, pane = pane, want = want })
			return function() taken_back += 1 end
		end
		if case.fails then
			told_ctx.verbs.ask = function() return false, "Tern said no" end
		end
		local record = send_rec("900.g.1", 5, case.text, identity(5, state))
		record.payload.mode = case.mode
		record.payload.omp_session = if case.unseen then nil else "s5"
		local left = cycle(box({ record }), nil, told_ctx)
		local first = ack_of(left, "900.g.1")
		if not case.said then
			check("the guard is not for " .. name, #wants == 0, show(wants))
			continue
		end
		check("the guard hears of " .. name .. " before it is typed", #wants == 1 and typed == 0 and wants[1].session == "s5" and wants[1].pane == 5
			and wants[1].want.session == "s5" and wants[1].want.fp == first.dispatch.text_fp, show(wants))
		check("and takes it back only when Tern did not type: " .. name, taken_back == (if case.fails then 1 else 0), taken_back)
		if case.fails then continue end
		told_world.sends[15] = { { fp = first.dispatch.text_fp, at = NOW + 0.5, state = "refused", via = "session", done_at = NOW + 0.5 } }
		told_world.side_runs[15], told_world.compactions[15] = {}, {}
		told_ctx.agents[1].omp_session, told_ctx.agents[1].omp_session_file = "s15", "/x/2_s15.jsonl"
		local got = ack_of(tick(left, told_ctx), "900.g.1")
		check("a refused text was not sent: " .. name, got.status == "not_sent" and got.detail == "its session changed", show(got))
	end

	-- The old session's feed file goes while Tern types: a text that omp heard
	-- of waits for its receipt, and is never sent without one.
	for _, text in { "hello", "/model", "/todo", "!git status", "/compact", "/btw why now" } do
		Actions.reset()
		local gone_world = new_world()
		gone_world.unreceipted, gone_world.side_state = true, nil
		local gone_ctx = make_ctx(gone_world, { row(5, "idle", 100, { omp_session = "s5", omp_session_file = "/x/1_s5.jsonl" }) })
		gone_ctx.verbs = table.clone(gone_ctx.verbs)
		gone_ctx.verbs.expect = function()
			gone_world.feed = false
			return function() end, "s15"
		end
		local record = send_rec("900.g.2", 5, text)
		record.payload.omp_session = "s5"
		local left = cycle(box({ record }), nil, gone_ctx)
		local first = ack_of(left, "900.g.2")
		check("a guarded text with no feed left waits: " .. text, first.status == (if text == "hello" then "queued" else "confirming"), show(first))
		-- Tern still names the old session, whose feed never comes back.
		gone_world.feed = true
		local receipts = gone_ctx.verbs.receipts
		gone_ctx.verbs.receipts = function(cx, session, pane) return if session == "s5" then nil else receipts(cx, session, pane) end
		gone_world.sends[15] = { { fp = first.dispatch.text_fp, at = NOW + 0.5, state = "refused", via = "session", done_at = NOW + 0.5 } }
		local got = ack_of(tick(left, gone_ctx), "900.g.2")
		check("and hears of its refusal from the new session's feed: " .. text, got.status == "not_sent" and got.detail == "its session changed", show(got))
	end

	-- /new drops omp's queue, and the new session's feed carries the receipts
	-- over: one a free omp counted as taken did not arrive.
	for _, case in {
		{ "taken for a free omp", "taken", "free", "not_sent" },
		{ "still held", "held", nil, "queued" },
		{ "put back in the composer", "back", "composer", "refused", "omp put it back in its composer" },
		{ "taken just before /new", "taken", "message", "sent" },
	} do
		-- Tern names the new session too, or (its file last) only omp's feed does.
		for _, how in { "follow_up", "steer", "follow_up, Tern behind", "steer, Tern behind", "plain, Tern behind" } do
			local mode = if string.find(how, "^plain") then nil else string.match(how, "^[%a_]+")
			local behind = string.find(how, "behind") ~= nil
			Actions.reset()
			local moved_world = new_world()
			moved_world.messages[5] = { user("start") }
			local moved_ctx = make_ctx(moved_world, { row(5, if mode == nil then "idle" else "working", 100, { omp_session = "s5", omp_session_file = "/x/1_s5.jsonl" }) })
			local record = if mode == nil then send_rec("900.n.1", 5, "Carry on") else mode_rec("900.n.1", 5, mode)
			record.payload.omp_session = "s5"
			local left = cycle(box({ record }), nil, moved_ctx)
			check("new session, " .. case[1] .. ", " .. how .. ": queued first", ack_of(left, "900.n.1").status == "queued")
			local receipt = moved_world.sends[5][1]
			receipt.state, receipt.via = case[2], case[3]
			moved_world.sends[15] = moved_world.sends[5]
			local agent = moved_ctx.agents[1]
			agent.omp_session = "s15"
			if behind then moved_ctx.verbs.session_now = function() return "s15" end else agent.omp_session_file = "/x/2_s15.jsonl" end
			local got = ack_of(tick(left, moved_ctx), "900.n.1")
			check("new session, " .. case[1] .. ", " .. how, got.status == case[4] and got.detail == (case[5] or (if case[4] == "not_sent" then "its session changed" else nil)), show(got))
		end
	end

	-- After the card's /new, a send follows the pane, without a guard.
	-- A second /new can drop that input before omp takes it.
	for _, text in { "Check the plan", "/skill:review the plan" } do
		for _, how in { "file first", "feed first", "no second switch", "file first, unclaimed", "feed first, unclaimed" } do
			Actions.reset()
			local sent = new_world()
			local current = row(5, "working", 100, { omp_session_file = "/x/1_s5.jsonl", pid = 42 })
			local live = make_ctx(sent, { current })
			local guarded = false
			live.verbs.expect = function() guarded = true end
			local record = send_rec("900.b1.9", 5, text, identity(5, "working"))
			record.payload.mode = "steer"
			local first, _, ids = Actions.handle(nil, box({ record }), nil, live)
			-- The pane has switched to s15 since the dispatch was prepared.
			if string.find(how, "^file first") then
				sent.fresh[5] = row(5, "working", 100, { omp_session_file = "/x/2_s15.jsonl", pid = 42 })
			else
				live.verbs.session_now = function(_, _, pid) return if pid == 42 then "s15" else nil end
			end
			local receipts = live.verbs.receipts
			live.verbs.receipts = function(cx, session, pane)
				if session == "s5" then return nil end
				return receipts(cx, session, pane)
			end
			local pending = roundtrip((Actions.dispatch(nil, roundtrip(first), live, ids)))
			local queued = ack_of(pending, record.id)
			check(text .. ", " .. how .. ": no guard, but a receipt for s15", not guarded and queued.dispatch.omp_session == "s15"
				and queued.status == (if text == "Check the plan" then "queued" else "confirming"), show(queued))
			if how == "no second switch" then
				sent.sends[15] = sent.sends[5]
				settle(sent, 5, "taken", "free")
				local got = ack_of(tick(pending, live), record.id)
				check(text .. ": Tern still names s5 but the receipt came from s15", got.status == "sent", show(got))
			else
				local unclaimed = string.find(how, "unclaimed") ~= nil
				if not unclaimed then
					sent.sends[15] = sent.sends[5]
					pending = tick(pending, live)
					check(text .. ", " .. how .. ": s15 held the input before /new",
						ack_of(pending, record.id).dispatch.receipt == sent.sends[15][1].at, show(pending))
				end
				current.omp_session, current.omp_session_file = "s25", "/x/3_s25.jsonl"
				sent.sends[25] = sent.sends[5]
				settle(sent, 5, "taken", "free")
				local got = ack_of(tick(pending, live), record.id)
				if unclaimed then
					check(text .. ", " .. how .. ": the free composer alone cannot prove a drop",
						got.status == "unconfirmed" and got.dispatch.receipt == nil and count(sent, "steer") == 1, show(got))
					continue
				end
				check(text .. ", " .. how .. ": a second /new is no delivery", got.status == (if text == "Check the plan" then "not_sent" else "unconfirmed")
					and got.detail == "its session changed", show(got))
			end
		end
	end

	-- The writer has switched before Tern's list. Its old runs cannot
	-- confirm the send, and neither can the previous session's next run.
	for _, caught_up in { false, true } do
		Actions.reset()
		local world = new_world()
		world.side_state, world.unreceipted = nil, true
		local agent = row(5, "idle", 100, { omp_session_file = "/x/1_s5.jsonl", pid = 42 })
		local ctx = make_ctx(world, { agent })
		ctx.verbs.session_now = function(_, _, pid) return if pid == 42 then "s15" else nil end
		local record = send_rec("900.b1.1", 5, "/btw why")
		local fp, qfp = Actions.fingerprint("/btw why"), Actions.fingerprint("why")
		world.side_runs[15] = { { fp = fp, qfp = qfp, at = NOW - 0.1, state = "started" } }
		local acks = cycle(box({ record }), nil, ctx)
		local first = ack_of(acks, record.id)
		check("side: a new writer ahead of the list waits for its own run", first.status == "confirming"
			and first.dispatch.omp_session == "s15" and first.dispatch.command.run == nil, show(first))
		world.side_runs[5] = { { fp = fp, qfp = qfp, at = NOW + 0.1, state = "started" } }
		acks = tick(acks, ctx)
		check("side: the lagging list cannot supply the run", ack_of(acks, record.id).status == "confirming", show(acks))
		if caught_up then agent.omp_session, agent.omp_session_file = "s15", "/x/2_s15.jsonl" end
		table.insert(world.side_runs[15], { fp = fp, qfp = qfp, at = NOW + 0.2, state = "started" })
		local got = ack_of(tick(acks, ctx), record.id)
		check("side: the dispatch session proves the run, list caught up " .. tostring(caught_up),
			got.status == "sent" and got.dispatch.command.run == NOW + 0.2 and count(world, "steer") == 1, show(got))
	end

	-- The card already shows the session omp is in, and Tern still names the old
	-- one: the message goes. With no word of omp it stays back.
	for _, case in { { "s6", "queued" }, { "s7", "not_sent" }, { nil, "not_sent" }, { "s6", "not_sent", "s5" } } do
		Actions.reset()
		local ahead = new_world()
		local ahead_ctx = make_ctx(ahead, { row(5, "idle", 100, { omp_session = case[3] or "s6", omp_session_file = "/x/1_s5.jsonl", program = "omp", pid = 42 }) })
		ahead_ctx.verbs.session_now = function(_, _, pid) return if pid == 42 then case[1] else nil end
		local record = send_rec("900.b1.8", 5, "Carry on")
		record.payload.omp_session = "s6"
		local got = ack_of(cycle(box({ record }), nil, ahead_ctx), "900.b1.8")
		check("omp is in " .. tostring(case[1]) .. " and the list names " .. (case[3] or "s6") .. ": " .. case[2], got.status == case[2], show(got))
	end

	-- The card and a dead process still say s5. Tern's fresh row names the
	-- replacement, a new omp without the extension. Only a matching writer
	-- can explain a disagreement as Tern lag, for the interrupt too.
	for _, pid in { 41, 42 } do
		for _, act in { "send", "interrupt" } do
			Actions.reset()
			local replaced = new_world()
			local state = if act == "send" then "idle" else "working"
			local live = make_ctx(replaced, { row(5, state, 100, { omp_session_file = "/x/1_s5.jsonl" }) })
			replaced.fresh[5] = row(5, state, 100, { omp_session_file = "/x/2_s15.jsonl", pid = pid })
			live.verbs.session_now = function(_, _, current) return if current == nil or current == 41 then "s5" else nil end
			local record = send_rec("900.b1.6", 5, "Carry on", identity(5, state))
			record.act, record.identity.omp_session, record.payload.omp_session = act, "s5", "s5"
			local got = ack_of(cycle(box({ record }), nil, live), record.id)
			check(act .. ": only the current writer can overrule Tern, pid " .. pid,
				count(replaced, if act == "send" then "ask" else "interrupt") == (if pid == 41 then 1 else 0)
					and (pid == 41 or got.detail == "its session changed"), show(got))
		end
	end

	-- omp writes the receipt of `/new` in the new session's feed, which Tern
	-- names only seconds later. A message waits for Tern's word.
	for _, case in { { "/new", true }, { "Carry on", false } } do
		Actions.reset()
		local new_world_ = new_world()
		new_world_.messages[5] = { user("start") }
		local new_ctx = make_ctx(new_world_, { row(5, "idle", 100, { omp_session = "s5", omp_session_file = "/x/1_s5.jsonl", program = "omp" }) })
		local left = cycle(box({ send_rec("900.b1.7", 5, case[1]) }), nil, new_ctx)
		local receipt = table.clone(new_world_.sends[5][1])
		receipt.state, receipt.via, receipt.done_at = "taken", "free", NOW + 0.6
		new_world_.sends[5] = {}
		new_ctx.verbs.newest_receipts = function() return { receipt } end
		local got = ack_of(tick(left, new_ctx), "900.b1.7")
		check("receipt in the feed of a session Tern does not name yet: " .. case[1], (got.status == "sent") == case[2], show(got))
	end

	-- No mode, or a mode the window does not take: refused, nothing sent.
	Actions.reset()
	local plain_world = new_world()
	local plain_ctx = make_ctx(plain_world, { row(5, "working") })
	local refused = cycle(box({ mode_rec("900.b1.3", 5, nil) }), nil, plain_ctx)
	check("working send: without a mode it is not sent", ack_of(refused, "900.b1.3").status == "not_sent" and count(plain_world, "ask") + count(plain_world, "steer") + count(plain_world, "follow_up") == 0)
	Actions.reset()
	local odd = cycle(box({ mode_rec("900.b1.4", 5, "interrupt") }), nil, plain_ctx)
	check("working send: interrupt is the block's two steps, never a send mode", ack_of(odd, "900.b1.4").status == "not_sent")

	-- The agent stopped working before the window got to it: a plain prompt.
	Actions.reset()
	local idle_world = new_world()
	local idle_ctx = make_ctx(idle_world, { row(5, "working") })
	local handled = roundtrip((Actions.handle(nil, roundtrip(box({ mode_rec("900.b1.5", 5, "steer") })), nil, idle_ctx)))
	idle_world.fresh[5] = row(5, "idle")
	local done = roundtrip((Actions.dispatch(nil, handled, idle_ctx)))
	check("working send: an agent idle at the send gets a plain prompt", count(idle_world, "ask", 5) == 1 and count(idle_world, "steer") == 0 and ack_of(done, "900.b1.5").status == "queued")
end

-- Tern lists an agent as working for a prompt omp refused before a turn
-- began; the card shows it idle (Feed.settle). Its plain reply goes through
-- omp's composer, not `ask`; without that reading it is still refused.
do
	local Feed = require("../lib/feed")
	local function idle_feed(updated: number)
		return { state = "idle", state_since = 50, updated_at = updated, compacting = false, retrying = false }
	end
	Feed.settle(5, idle_feed(NOW), "working", NOW)
	check("unstarted: the card reads idle", Feed.settle(5, idle_feed(NOW + 30), "working", NOW + 30) == "idle" and Feed.unstarted(5))
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "idle") })
	world.fresh[5] = row(5, "working")
	local acks = cycle(box({ send_rec("900.b1.1", 5, "try again") }), nil, ctx)
	check("unstarted: a plain reply goes through omp's composer", count(world, "steer", 5) == 1 and count(world, "ask") == 0
		and last_call(world, "steer").text == "try again" and ack_of(acks, "900.b1.1").status == "queued", show(ack_of(acks, "900.b1.1")))

	Feed.settle(5, nil, "idle", NOW + 40)
	Actions.reset()
	local plain = new_world()
	local plain_ctx = make_ctx(plain, { row(5, "idle") })
	plain.fresh[5] = row(5, "working")
	local refused = cycle(box({ send_rec("900.b1.2", 5, "try again") }), nil, plain_ctx)
	check("unstarted: an agent Tern really lists as working still refuses a plain reply", ack_of(refused, "900.b1.2").status == "not_sent"
		and count(plain, "steer") + count(plain, "ask") == 0)
end

-- A window half that just loaded has no agent list yet: a send waits for
-- it rather than being refused as "the agent changed" (user, 2026-11-26).
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	ctx.listed = false
	local outbox = box({ send_rec("900.b1.1", 5, "hello there") })
	local early = Actions.handle(nil, roundtrip(outbox), nil, ctx)
	check("unlisted: a send before the first list gets no ack and reads nothing", ack_of(early, "900.b1.1") == nil and count(world, "transcript") == 0)
	ctx.listed = true
	local later = Actions.handle(nil, roundtrip(outbox), roundtrip(early), ctx)
	check("unlisted: the same send goes once the list exists", ack_of(later, "900.b1.1") ~= nil and ack_of(later, "900.b1.1").status == "sending", show(ack_of(later, "900.b1.1")))
	-- A read (0.388.0) waits for the list too, and holds back nothing else
	-- of its pane.
	ctx.listed = false
	local reads = box({ rec("900.b1.2", "read", { pane = 5, payload = { at = 100, state = "idle" } }), rec("900.b1.3", "dismiss", { pane = 5 }) })
	local held = Actions.handle(nil, roundtrip(reads), nil, ctx)
	check("unlisted: a read waits and the pane's next record still goes", ack_of(held, "900.b1.2") == nil and ack_of(held, "900.b1.3") ~= nil)
end

-- A send: sending, queued, sent. `handle` never asks or reads; `ask` runs
-- once; omp's receipt (FEED.md §4.11) says when omp took the text.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local outbox = box({ send_rec("900.b1.1", 5, "hello there") })

	local acks = Actions.handle(nil, roundtrip(outbox), nil, ctx)
	local ack = ack_of(acks, "900.b1.1")
	check("send: handle acks sending", ack ~= nil and ack.status == "sending", show(ack))
	local d = ack and ack.dispatch
	check("send: dispatch record is complete", d ~= nil
		and d.draft == "900.b1.1" and d.pane == 5 and d.state == "sending" and d.gen == "g1"
		and d.identity.pane == 5 and d.identity.since == 100
		and d.text_fp == Actions.fingerprint("hello there")
		and d.deadline == NOW + C.TIME.receipt_timeout_s and d.floor == 0, show(d))
	check("send: handle reads only omp's receipts and never calls ask", count(world, "ask") == 0 and receipt_reads(world) == 1 and #world.calls == 1, show(world.calls))
	check("send: acks carry the schema, window and gen", acks.schema == C.SCHEMA and acks.window == "main" and acks.gen == "g1")

	-- Before its own ask a dispatch is not receipt-checked.
	acks = tick(roundtrip(acks), ctx)
	check("send: a dispatch waiting for its ask is not checked", receipt_reads(world) == 1 and ack_of(acks, "900.b1.1").status == "sending")

	acks = roundtrip(acks)
	acks = roundtrip((Actions.dispatch(nil, acks, ctx)))
	ack = ack_of(acks, "900.b1.1")
	check("send: dispatch asks once and queues", count(world, "ask") == 1 and ack.status == "queued" and ack.dispatch.state == "queued", show(ack))
	check("send: ask gets the pane and the text", last_call(world, "ask").pane == 5 and last_call(world, "ask").text == "hello there")

	-- Asking again from the same acks does not ask again.
	local again = Actions.dispatch(nil, roundtrip(acks), ctx)
	check("send: a second dispatch call never asks again", count(world, "ask") == 1, tostring(count(world, "ask")))
	check("send: that call leaves the acks as they were", ack_of(again, "900.b1.1").status == "queued")

	ctx.now = NOW + 1
	acks = tick(acks, ctx)
	ack = ack_of(acks, "900.b1.1")
	check("send: omp's held receipt keeps it queued, claimed", ack.status == "queued" and ack.dispatch.receipt == world.sends[5][1].at, show(ack))

	settle(world, 5, "taken")
	ctx.now = NOW + 2
	acks = tick(acks, ctx)
	ack = ack_of(acks, "900.b1.1")
	check("send: omp's taken receipt gives sent", ack.status == "sent" and ack.dispatch.state == "sent", show(ack))

	local reads = receipt_reads(world)
	ctx.now = NOW + 3
	acks = tick(acks, ctx)
	acks = cycle(outbox, acks, ctx)
	check("send: a sent dispatch is never read, asked or handled again", receipt_reads(world) == reads and count(world, "ask") == 1 and ack_of(acks, "900.b1.1").status == "sent")
end

-- A send that read no feed never takes an older receipt of the same text.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	world.sends[5] = { { fp = Actions.fingerprint("continue"), at = NOW - 300, state = "taken" } }
	local receipts = ctx.verbs.receipts
	ctx.verbs.receipts = function() return nil end
	local acks = roundtrip(Actions.handle(nil, roundtrip(box({ send_rec("900.b1.1", 5, "continue") })), nil, ctx))
	ctx.verbs.receipts = receipts
	world.unreceipted = true
	acks = roundtrip((Actions.dispatch(nil, acks, ctx)))
	ctx.now = NOW + 1
	acks = tick(acks, ctx)
	check("send: with no feed at the send, a receipt from before is not its own", ack_of(acks, "900.b1.1").status ~= "sent", show(ack_of(acks, "900.b1.1")))
end

-- The same for an omp on another host, whose clock differs: `key` is its time.
for _, case in { { name = "2 s behind", key = NOW - 1, at = NOW + 1, sent = true }, { name = "20 s ahead", key = NOW + 10, at = NOW - 10, sent = false } } do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local receipts = ctx.verbs.receipts
	ctx.verbs.receipts = function() return nil end
	local acks = roundtrip(Actions.handle(nil, roundtrip(box({ send_rec("900.b1.1", 5, "continue") })), nil, ctx))
	ctx.verbs.receipts = receipts
	world.unreceipted = true
	acks = roundtrip((Actions.dispatch(nil, acks, ctx)))
	world.sends[5] = { { fp = Actions.fingerprint("continue"), key = case.key, at = case.at, state = "taken", via = "message" } }
	ctx.now = NOW + 2
	acks = tick(acks, ctx)
	check("send: with no feed at the send, a host " .. case.name .. " is judged by this machine's time", (ack_of(acks, "900.b1.1").status == "sent") == case.sent, show(ack_of(acks, "900.b1.1")))
end

-- An agent that is not omp (Claude Code) has no transcript in Tern: a send
-- it takes is sent at once, and no receipt waits for it.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "idle", 100, { program = "claude" }), row(6, "idle", 100, { program = "omp" }) })
	local acks = cycle(box({ send_rec("900.b1.1", 5, "hello there"), send_rec("900.b1.2", 6, "hello there") }), nil, ctx)
	check("not omp: sent once Tern takes it", ack_of(acks, "900.b1.1").status == "sent" and count(world, "ask", 5) == 1, show(ack_of(acks, "900.b1.1")))
	check("not omp: an omp still waits for its receipt", ack_of(acks, "900.b1.2").status == "queued", show(ack_of(acks, "900.b1.2")))
	world.ask_error = "no prompt"
	local failed = cycle(box({ send_rec("900.b1.3", 5, "again") }), nil, ctx)
	check("not omp: a refused ask still fails", ack_of(failed, "900.b1.3").status == "failed", show(ack_of(failed, "900.b1.3")))
end

-- An identity change gives not_sent before any ask or read.
do
	local cases = {
		{ "state start changed", { row(5, "idle", 101) }, "its state changed" },
		{ "directory changed", { row(5, "idle", 100, { cwd = "/work/other" }) }, "its directory changed" },
		{ "session changed", { row(5, "idle", 100, { session = 99 }) }, "its session changed" },
		{ "pane gone", { row(6) }, "the agent is gone" },
	}
	for _, case in cases do
		Actions.reset()
		local world = new_world()
		world.messages[5] = { user("a") }
		local ctx = make_ctx(world, case[2])
		local acks = cycle(box({ send_rec("900.b1.1", 5, "hello") }), nil, ctx)
		local ack = ack_of(acks, "900.b1.1")
		check("identity: " .. case[1] .. " gives not_sent", ack.status == "not_sent" and ack.detail == case[3] and ack.dispatch == nil, show(ack))
		check("identity: " .. case[1] .. " calls nothing", #world.calls == 0, show(world.calls))
		acks = tick(acks, ctx)
		check("identity: " .. case[1] .. " stays final", ack_of(acks, "900.b1.1").status == "not_sent" and #world.calls == 0)
	end
end

-- Only an idle agent gets a send, whatever the block saw.
do
	local cases = {
		{ "waiting_input", "answer in its pane" },
		{ "working", "the agent is working" },
		{ "exited", "the agent has exited" },
		{ "parked", "the agent is parked" },
	}
	for _, case in cases do
		Actions.reset()
		local world = new_world()
		world.messages[5] = { user("a") }
		local ctx = make_ctx(world, { row(5, case[1], 100) })
		local acks = cycle(box({ send_rec("900.b1.1", 5, "hello", identity(5, case[1], 100)) }), nil, ctx)
		local ack = ack_of(acks, "900.b1.1")
		check("refused: " .. case[1] .. " is not_sent", ack.status == "not_sent" and ack.detail == case[2], show(ack))
		check("refused: " .. case[1] .. " never reads or asks", #world.calls == 0, show(world.calls))
	end
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "idle", 100) })
	local acks = cycle(box({ send_rec("900.b1.1", 5, "hello", identity(5, "working", 90)) }), nil, ctx)
	check("refused: an agent that was working when the block saw it is not_sent", ack_of(acks, "900.b1.1").status == "not_sent" and #world.calls == 0)
	local blank = cycle(box({ send_rec("900.b1.2", 5, "   \n") }), nil, ctx)
	check("refused: a blank text is not sent", ack_of(blank, "900.b1.2").status == "failed" and #world.calls == 0)
end

-- A failing ask gives failed with its error, and nothing is read after it.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("a") }
	world.ask_error = "omp needs updating"
	local ctx = make_ctx(world)
	local acks = cycle(box({ send_rec("900.b1.1", 5, "hello") }), nil, ctx)
	local ack = ack_of(acks, "900.b1.1")
	check("ask failure: failed with the error", ack.status == "failed" and ack.detail == "omp needs updating" and ack.dispatch.state == "failed", show(ack))
	local reads = receipt_reads(world)
	acks = tick(acks, ctx)
	acks = cycle(box({ send_rec("900.b1.1", 5, "hello") }), acks, ctx)
	check("ask failure: no read and no second ask", receipt_reads(world) == reads and count(world, "ask") == 1)
end

-- Tern's own alert (its inbox entry) is cleared for the agent a send or an
-- interrupt reached, after the call; never for one that failed, was refused
-- or closed.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("a") }
	local ctx = make_ctx(world)
	cycle(box({ send_rec("900.b1.1", 5, "hello") }), nil, ctx)
	local order = {}
	for _, call in world.calls do
		if call.verb == "ask" or call.verb == "seen" then
			table.insert(order, call.verb .. " " .. tostring(call.pane))
		end
	end
	check("seen: a delivered send clears the alert of its agent once, after the ask", table.concat(order, ",") == "ask 5,seen 5", table.concat(order, ","))

	Actions.reset()
	world = new_world()
	world.messages[5] = { user("a") }
	world.ask_error = "omp needs updating"
	ctx = make_ctx(world)
	cycle(box({ send_rec("900.b1.1", 5, "hello") }), nil, ctx)
	check("seen: a failed send leaves the alert", count(world, "seen") == 0)

	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5, "working", 100), row(6) })
	cycle(box({
		rec("900.b1.1", "interrupt", { pane = 5, identity = identity(5, "working", 100) }),
		rec("900.b1.2", "close", { pane = 6, identity = identity(6) }),
		rec("900.b1.3", "interrupt", { pane = 6, identity = identity(6, "working", 100) }),
	}), nil, ctx)
	check("seen: an interrupt clears its agent's alert; a close and a refused interrupt do not", count(world, "seen", 5) == 1 and count(world, "seen") == 1, show(world.calls))

	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5, "working", 100) })
	ctx.verbs.interrupt = function()
		return false, "pane is gone"
	end
	cycle(box({ rec("900.b1.1", "interrupt", { pane = 5, identity = identity(5, "working", 100) }) }), nil, ctx)
	check("seen: a failed interrupt leaves the alert", count(world, "seen") == 0)
end

-- A reload: a new generation adopts the dispatch, never asks, and confirms
-- from omp's receipt (a sent dispatch whose `queued` ack was lost comes back
-- as `sending`).
do
	for _, stage in { "sending", "queued" } do
		Actions.reset()
		local world = new_world()
		local ctx1 = make_ctx(world, nil, "g1")
		local outbox = box({ send_rec("900.b1.1", 5, "hello there") })
		local acks = Actions.handle(nil, roundtrip(outbox), nil, ctx1)
		if stage == "queued" then
			acks = roundtrip((Actions.dispatch(nil, roundtrip(acks), ctx1)))
		else
			-- The old half's ask went; its `queued` ack was lost.
			got(world, 5, "hello there")
		end
		local asks = count(world, "ask")
		check("reload " .. stage .. ": the old half asked " .. (if stage == "queued" then "once" else "never"), asks == (if stage == "queued" then 1 else 0))

		-- The reload: new OWNER token, fresh module memory.
		Actions.reset()
		local ctx2 = make_ctx(world, nil, "g2")
		ctx2.now = NOW + 5
		acks = Actions.handle(nil, roundtrip(outbox), roundtrip(acks), ctx2)
		check("reload " .. stage .. ": the record is not handled again", count(world, "ask") == asks and ack_of(acks, "900.b1.1").status == stage and acks.gen == "g2", show(acks))
		acks = roundtrip((Actions.dispatch(nil, roundtrip(acks), ctx2)))
		check("reload " .. stage .. ": dispatch never asks an adopted record", count(world, "ask") == asks and ack_of(acks, "900.b1.1").status == stage)

		acks = tick(acks, ctx2)
		check("reload " .. stage .. ": the receipt check resumes", ack_of(acks, "900.b1.1").status == "queued" and count(world, "ask") == asks, show(ack_of(acks, "900.b1.1")))
		settle(world, 5, "taken")
		ctx2.now = NOW + 6
		acks = tick(acks, ctx2)
		check("reload " .. stage .. ": the adopted dispatch ends sent", ack_of(acks, "900.b1.1").status == "sent" and count(world, "ask") == asks, show(ack_of(acks, "900.b1.1")))
	end
end

-- Two roster keys share a destination. Both sends precede the first feed
-- write; consuming the first roster's ack does not release its evidence.
for _, text in { "same message", "/handoff" } do
	Actions.reset()
	local world = new_world()
	world.unreceipted = true
	local home, away = make_ctx(world), make_ctx(world)
	away.roster_pane = 901
	local first, second = send_rec("900.b1.1", 5, text), send_rec("901.b1.1", 5, text)
	second.window = away.window
	local a = cycle(box({ first }), nil, home)
	local out = box({ second })
	out.block = away.roster_pane
	local b = cycle(out, nil, away)
	local function publish(at)
		local fp = Actions.fingerprint(text)
		world.sends[5] = world.sends[5] or {}
		table.insert(world.sends[5], { fp = fp, at = at, state = "taken", via = "message" })
		if text == "/handoff" then
			world.compactions[5] = world.compactions[5] or {}
			table.insert(world.compactions[5], { fp = fp, at = at, asked = "handoff", state = "done", done_at = at + 1 })
		end
	end
	publish(NOW + 0.2)
	home.now, away.now = NOW + 2, NOW + 2
	a = tick(a, home)
	check(text .. ": the first roster confirms delivery", ack_of(a, first.id).status == "sent", show(a))
	b = tick(b, away)
	check(text .. ": the other roster cannot share the evidence", ack_of(b, second.id).status == "confirming", show(b))
	a = cycle(box({}), a, home)
	b = tick(b, away)
	check(text .. ": the claim outlives the first ack", ack_of(a, first.id) == nil and ack_of(b, second.id).status == "confirming", show(b))
	Actions.forget(home.roster_pane)
	b = tick(b, away)
	check(text .. ": closing the first roster does not free the claim", ack_of(b, second.id).status == "confirming", show(b))
	publish(NOW + 0.4)
	b = tick(b, away)
	check(text .. ": a second submission confirms the other roster", ack_of(b, second.id).status == "sent", show(b))
end

-- The same text sent again: a receipt omp wrote before the send's record
-- never stands for it (an earlier send, or the same words typed in omp's
-- pane), and two sends of the same text claim one receipt each, in order.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	world.sends[5] = { { fp = Actions.fingerprint("hello there"), at = NOW - 0.5, state = "taken" } }
	local acks = cycle(box({ send_rec("900.b1.1", 5, "hello there") }), nil, ctx)
	ctx.now = NOW + 1
	acks = tick(acks, ctx)
	check("repeat: an earlier receipt never stands for the new send", ack_of(acks, "900.b1.1").status == "queued" and ack_of(acks, "900.b1.1").dispatch.receipt == world.sends[5][2].at, show(ack_of(acks, "900.b1.1")))
	acks = cycle(box({ send_rec("900.b1.1", 5, "hello there"), send_rec("900.b1.2", 5, "hello there") }), acks, ctx)
	ctx.now = NOW + 2
	acks = tick(acks, ctx)
	acks = tick(acks, ctx)
	check("repeat: the second send claims the next receipt", ack_of(acks, "900.b1.2").status == "queued" and ack_of(acks, "900.b1.2").dispatch.receipt == world.sends[5][3].at, show(ack_of(acks, "900.b1.2")))
	settle(world, 5, "taken")
	ctx.now = NOW + 3
	acks = tick(acks, ctx)
	acks = tick(acks, ctx)
	check("repeat: omp taking the first sends only the first", ack_of(acks, "900.b1.1").status == "sent" and ack_of(acks, "900.b1.2").status == "queued", show(acks.acks))
end

-- One outbox batch crosses a decimal counter boundary. The first receipt
-- belongs to the first verb omp received, not the first id alphabetically.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "working") })
	local steer = send_rec("900.b1.9", 5, "keep going", identity(5, "working"))
	local follow = send_rec("900.b1.10", 5, "keep going", identity(5, "working"))
	steer.payload.mode, follow.payload.mode = "steer", "follow_up"
	local acks = cycle(box({ steer, follow }), nil, ctx)
	local sent = {}
	for _, call in world.calls do
		if call.verb == "steer" or call.verb == "follow_up" then table.insert(sent, call.verb) end
	end
	settle(world, 5, "taken", "message")
	acks = Actions.tick(nil, acks, ctx, { [follow.id] = true })
	acks = tick(acks, ctx)
	check("batch: the steer goes before the follow-up and owns the first receipt", table.concat(sent, ",") == "steer,follow_up"
		and ack_of(acks, steer.id).status == "sent" and ack_of(acks, follow.id).status == "queued"
		and ack_of(acks, follow.id).dispatch.receipt == world.sends[5][2].at, show(acks))
end

-- No other roster send needs to exist. A command or prompt typed in
-- the new session cannot give an old send its first proof.
for _, text in { "keep going", "/model", "/skill:review", "/handoff", "/btw why" } do
	Actions.reset()
	local world = new_world()
	world.unreceipted, world.side_state = true, nil
	local ctx = make_ctx(world, { row(5, "idle", 100, { omp_session_file = "/x/1_s5.jsonl" }) })
	local record = send_rec("900.b1.1", 5, text)
	record.payload.omp_session = "s5"
	local acks = cycle(box({ record }), nil, ctx)
	ctx.agents[1].omp_session, ctx.agents[1].omp_session_file = "s50", "/x/2_s50.jsonl"
	local fp = Actions.fingerprint(text)
	world.sends[50] = { { fp = fp, at = NOW + 0.2, state = "taken", via = if text == "/model" then "free" else "message" } }
	world.compactions[50] = { { fp = fp, at = NOW + 0.2, asked = "handoff", state = "done" } }
	world.side_runs[50] = { { fp = fp, at = NOW + 0.2, qfp = Actions.fingerprint("why"), state = "started" } }
	ctx.now = ack_of(acks, record.id).dispatch.deadline
	local result = ack_of(tick(acks, ctx), record.id)
	check("an equal input in s50 does not confirm " .. text .. " sent to s5",
		result.status == "unconfirmed" and result.dispatch.receipt == nil, show(result))
end

-- Ambiguous inputs can arrive in the same write or collide with a
-- previous claim. The order in the feed does not identify a success.
for _, claimed in { false, true } do
	Actions.reset()
	local world = new_world()
	world.unreceipted = true
	local ctx = make_ctx(world)
	local record = send_rec("900.b1.1", 5, "keep going")
	local acks = cycle(box({ record }), nil, ctx)
	local r = { fp = Actions.fingerprint("keep going"), at = NOW + 0.1, state = "held" }
	world.sends[5] = { r }
	if claimed then acks = tick(acks, ctx) end
	r.state, r.via = "taken", "message"
	world.sends[5][2] = { fp = r.fp, at = r.at, state = "back", via = "composer" }
	acks = tick(acks, ctx)
	ctx.now += C.TIME.receipt_timeout_s
	check("a colliding receipt proves neither result, claimed " .. tostring(claimed),
		ack_of(tick(acks, ctx), record.id).status == "unconfirmed", show(acks))
end

-- A refusal and a completion of the same command in one millisecond
-- have no distinct run key. Neither order proves that our command ran.
for _, reverse in { false, true } do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local record = send_rec("900.b1.1", 5, "/handoff")
	local acks = cycle(box({ record }), nil, ctx)
	local run = { fp = Actions.fingerprint("/handoff"), asked = "handoff", at = NOW + 0.1, state = "done" }
	local refused = table.clone(run)
	refused.state = "not_started"
	world.compactions[5] = if reverse then { refused, run } else { run, refused }
	ctx.now = ack_of(acks, record.id).dispatch.deadline
	local result = ack_of(tick(acks, ctx), record.id)
	check("equal run keys never prove a handoff, reverse " .. tostring(reverse),
		result.status == "unconfirmed" and result.dispatch.command.run == nil, show(result))
end

-- Both sends went before either roster saw a receipt. The next session
-- carries one delivery and one dropped queue entry for the same text.
for _, away_first in { false, true } do
	Actions.reset()
	local world = new_world()
	world.unreceipted = true
	local agent = row(5, "working", 100, { omp_session_file = "/x/1_s5.jsonl" })
	local home, away = make_ctx(world, { agent }), make_ctx(world, { agent })
	away.roster_pane = 901
	local function submit(ctx)
		local record = send_rec(tostring(ctx.roster_pane) .. ".b1.1", 5, "keep going", identity(5, "working"))
		record.payload.mode, record.payload.omp_session = "follow_up", "s5"
		local out = box({ record })
		out.block = ctx.roster_pane
		return cycle(out, nil, ctx)
	end
	local a, b = submit(home), submit(away)
	local fp = Actions.fingerprint("keep going")
	agent.omp_session, agent.omp_session_file = "s15", "/x/2_s15.jsonl"
	world.sends[15] = {
		{ fp = fp, at = NOW + 0.1, state = "taken", via = "message" },
		{ fp = fp, at = NOW + 0.2, state = "taken", via = "free" },
	}
	if away_first then b = tick(b, away) end
	a = tick(a, home)
	b = tick(b, away)
	home.now, away.now = NOW + C.TIME.receipt_timeout_s, NOW + C.TIME.receipt_timeout_s
	local first = ack_of(tick(a, home), "900.b1.1")
	local second = ack_of(tick(b, away), "901.b1.1")
	check("two rosters cannot assign the same drop after /new, away first " .. tostring(away_first),
		first.status == "unconfirmed" and second.status == "unconfirmed"
		and first.dispatch.receipt == nil and second.dispatch.receipt == nil
		and count(world, "follow_up") == 2, show(first) .. show(second))
end

-- The same pane now has a new session. Its one receipt proves the new
-- send, even when the previous session still has a send without proof.
for _, old_first in { false, true } do
	Actions.reset()
	local world = new_world()
	world.unreceipted = true
	local ctx = make_ctx(world)
	local old = send_rec("900.b1.1", 5, "keep going")
	local current = send_rec("900.b1.2", 5, "keep going")
	local acks = cycle(box({ old }), nil, ctx)
	ctx.agents[1].omp_session = "s15"
	acks = cycle(box({ old, current }), acks, ctx)
	world.sends[15] = { { fp = Actions.fingerprint("keep going"), at = NOW + 0.2, state = "taken", via = "message" } }
	local first = if old_first then old.id else current.id
	acks = Actions.tick(nil, acks, ctx, { [first] = true })
	acks = tick(acks, ctx)
	check("repeat: the new session owns its receipt, old first " .. tostring(old_first),
		ack_of(acks, current.id).status == "sent" and ack_of(acks, old.id).status == "confirming"
		and ack_of(acks, old.id).dispatch.receipt == nil, show(acks))
end

-- A quick follow-up can get the next look before a steer of the same text.
-- Both went before the feed writer published the steer's receipt.
for _, both in { false, true } do
	Actions.reset()
	local world = new_world()
	world.unreceipted = true
	local ctx = make_ctx(world, { row(5, "working") })
	local steer = send_rec("900.b1.9", 5, "keep going", identity(5, "working"))
	local follow = send_rec("900.b1.10", 5, "keep going", identity(5, "working"))
	steer.payload.mode, follow.payload.mode = "steer", "follow_up"
	local acks = tick(cycle(box({ steer }), nil, ctx), ctx)
	acks = cycle(box({ steer, follow }), acks, ctx)
	local fp = Actions.fingerprint("keep going")
	world.sends[5] = { { fp = fp, at = NOW + 0.1, state = "taken", via = "message" } }
	if both then table.insert(world.sends[5], { fp = fp, at = NOW + 0.2, state = "held" }) end
	acks = Actions.tick(nil, acks, ctx, { [steer.id] = true, [follow.id] = true })
	local second = ack_of(acks, follow.id)
	check("repeat: the follow-up cannot take the steer's receipt", second.status == (if both then "queued" else "confirming")
		and second.dispatch.receipt == (if both then NOW + 0.2 else nil), show(second))
	acks = tick(acks, ctx)
	check("repeat: only the steer was taken", ack_of(acks, steer.id).status == "sent" and ack_of(acks, steer.id).dispatch.receipt == NOW + 0.1
		and count(world, "steer") == 1 and count(world, "follow_up") == 1, show(acks))
end

-- The evidence goes (omp quits and its feed with it, an extension reload
-- drops the claimed receipt): nothing says sent; the send stays as it was,
-- and is unconfirmed once the receipts stay missing for the receipt wait.
do
	for _, case in { "feed", "receipt" } do
		Actions.reset()
		local world = new_world()
		local ctx = make_ctx(world, { row(5, "working") })
		local acks = cycle(box({ rec("900.b1.1", "send", { pane = 5, identity = identity(5, "working"), payload = { text = "use the cache", draft = "900.b1.1", mode = "follow_up" } }) }), nil, ctx)
		ctx.now = NOW + 1
		acks = tick(acks, ctx)
		if case == "feed" then world.feed = false else world.sends[5] = {} end
		ctx.now = NOW + 2
		acks = tick(acks, ctx)
		check("lost " .. case .. ": not sent, still held", ack_of(acks, "900.b1.1").status == "queued", show(ack_of(acks, "900.b1.1")))
		ctx.now = NOW + 2 + C.TIME.receipt_timeout_s
		acks = tick(acks, ctx)
		check("lost " .. case .. ": unconfirmed after the wait", ack_of(acks, "900.b1.1").status == "unconfirmed", show(ack_of(acks, "900.b1.1")))
	end
end

-- omp gives a text back (its Alt+Up or Esc on a queued steer, or a prompt it
-- refused: no key for its model): its receipt says `back`, and the send is
-- not sent, with why.
do
	for _, case in { { "idle", nil }, { "working", "steer" } } do
		Actions.reset()
		local world = new_world()
		local ctx = make_ctx(world, { row(5, case[1]) })
		local record = rec("900.b1.1", "send", { pane = 5, identity = identity(5, case[1]), payload = { text = "use the cache", draft = "900.b1.1", mode = case[2] } })
		local acks = cycle(box({ record }), nil, ctx)
		settle(world, 5, "back")
		ctx.now = NOW + 1
		acks = tick(acks, ctx)
		local ack = ack_of(acks, "900.b1.1")
		check("back (" .. case[1] .. "): not sent, omp put it back", ack.status == "refused" and ack.detail == "omp put it back in its composer", show(ack))
	end
end

-- Code (`!…`, `$ …`) goes to omp through its composer, never `ask` (Tern
-- would hold it as a pending prompt), and is sent once omp's receipt says it
-- took it; omp's refusal while another runs gives only the card's words.
-- Another agent gets it through `ask` as a plain text.
do
	check("runs_code: shell and python", C.runs_code("!ls -la") == "shell" and C.runs_code("  !!git status ") == "shell" and C.runs_code("$ print(1)") == "python" and C.runs_code("$$\tx = 1") == "python" and C.runs_code("$$ git status") == "python")
	check("runs_code: prose", C.runs_code("!") == nil and C.runs_code("!! ") == nil and C.runs_code("$HOME is set") == nil and C.runs_code("$5 each") == nil and C.runs_code("$ ") == nil and C.runs_code("see !this") == nil)
	check("runs_code: a pasted shell prompt is prose", C.runs_code("$ git status") == nil and C.runs_code("$ ./build.sh") == nil and C.runs_code("$ ls | head") == nil and C.runs_code("$ python3 x.py") == nil and C.runs_code("$ ~/bin/x") == nil and C.runs_code("$ gitx()") == "python")
	check("runs_code: code is a command", C.is_command("!ls") and C.is_command("$ x") and not C.is_command("$HOME"))
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("first") }
	local ctx = make_ctx(world)
	local acks = cycle(box({ send_rec("900.b1.1", 5, "!echo hi") }), nil, ctx)
	local ack = ack_of(acks, "900.b1.1")
	check("code: through omp's composer, never ask", count(world, "ask") == 0 and count(world, "steer", 5) == 1, show(world.calls))
	check("code: waits for omp's receipt", ack.status == "confirming" and ack.dispatch.command.name == "shell", show(ack))
	table.insert(world.messages[5], { role = "bash", text = "echo hi" })
	ctx.now = NOW + 1
	acks = tick(acks, ctx)
	check("code: omp's run on its screen decides nothing", ack_of(acks, "900.b1.1").status == "confirming", show(ack_of(acks, "900.b1.1")))
	settle(world, 5, "taken", "free")
	acks = tick(acks, ctx)
	check("code: omp took it (its receipt), with no words", ack_of(acks, "900.b1.1").status == "sent" and ack_of(acks, "900.b1.1").detail == nil, show(ack_of(acks, "900.b1.1")))

	Actions.reset()
	world = new_world()
	world.messages[5] = { user("first") }
	ctx = make_ctx(world)
	acks = cycle(box({ send_rec("900.b1.1", 5, "!sleep 5") }), nil, ctx)
	table.insert(world.messages[5], { role = "warning", text = "A bash command is already running. Press Esc to cancel it first." })
	ctx.now = NOW + 1
	settle(world, 5, "taken", "free")
	acks = tick(acks, ctx)
	check("code: omp's refusal is the card's words", ack_of(acks, "900.b1.1").status == "sent" and string.find(ack_of(acks, "900.b1.1").detail or "", "already running", 1, true) ~= nil, show(ack_of(acks, "900.b1.1")))

	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5, "idle", 100, { program = "claude" }) })
	acks = cycle(box({ send_rec("900.b1.1", 5, "!echo hi") }), nil, ctx)
	check("code: another agent gets it through ask, sent", count(world, "ask", 5) == 1 and count(world, "steer") == 0 and ack_of(acks, "900.b1.1").status == "sent", show(ack_of(acks, "900.b1.1")))

	Actions.reset()
	world = new_world()
	world.messages[5] = { user("first") }
	ctx = make_ctx(world)
	acks = cycle(box({ send_rec("900.b1.1", 5, "$ git status") }), nil, ctx)
	check("code: a pasted shell prompt is a plain prompt", count(world, "ask", 5) == 1 and ack_of(acks, "900.b1.1").status == "queued", show(ack_of(acks, "900.b1.1")))
end

-- Continue can interrupt a working turn. Even a run that began in the
-- send's second is old if the window already saw it before submitting.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "working", nil, { turn_started = NOW }) })
	world.live_facts[5] = { run_started = NOW + 0.1 }
	local id = "900.b1.1"
	local record = send_rec(id, 5, ".", identity(5, "working"))
	record.payload.mode = "steer"
	local acks = cycle(box({ record }), nil, ctx)
	check("continue: the running turn does not confirm its own interruption", ack_of(acks, id).status == "confirming", show(acks))
	ctx.now += 1
	acks = tick(acks, ctx)
	check("continue: seeing the same run again is no proof", ack_of(acks, id).status == "confirming", show(acks))
	world.live_facts[5].run_started = NOW + 0.8
	acks = tick(acks, ctx)
	check("continue: a new feed run confirms it without a new user turn", ack_of(acks, id).status == "sent" and count(world, "steer") == 1, show(acks))
end

-- omp's continue shortcut (`c` or `.` alone) goes through its composer. omp
-- fires no input for it (no receipt): it is sent once the agent's turn
-- started after the send, unconfirmed when none did in the wait. Another
-- agent gets it through `ask`.
do
	check("continues: a lone c or dot", C.continues("c") and C.continues(" . ") and not C.continues("cc") and not C.continues("c.") and not C.continues("C") and C.is_command("c"))
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("first"), assistant("done") }
	local ctx = make_ctx(world)
	local acks = cycle(box({ send_rec("900.b1.1", 5, "c") }), nil, ctx)
	check("continue: through omp's composer, waiting for omp's turn", count(world, "ask") == 0 and count(world, "steer", 5) == 1 and ack_of(acks, "900.b1.1").status == "confirming" and ack_of(acks, "900.b1.1").dispatch.command.name == "continue", show(ack_of(acks, "900.b1.1")))
	-- A receipt decides nothing: only the agent's turn does.
	settle(world, 5, "taken", "free")
	ctx.now = NOW + 1
	acks = tick(acks, ctx)
	check("continue: a receipt alone does not send it", ack_of(acks, "900.b1.1").status == "confirming", show(ack_of(acks, "900.b1.1")))
	ctx.agents[1].state = "working"
	acks = tick(acks, ctx)
	check("continue: sent once Tern shows the agent working", ack_of(acks, "900.b1.1").status == "sent" and ack_of(acks, "900.b1.1").detail == nil, show(ack_of(acks, "900.b1.1")))

	-- A turn that started and ended between two looks: its start time.
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("first"), assistant("done") }
	ctx = make_ctx(world)
	acks = cycle(box({ send_rec("900.b1.1", 5, "c") }), nil, ctx)
	ctx.agents[1].turn_started = ack_of(acks, "900.b1.1").dispatch.command.at - 1
	ctx.now = NOW + 1
	acks = tick(acks, ctx)
	check("continue: a turn before the send is not its own", ack_of(acks, "900.b1.1").status == "confirming", show(ack_of(acks, "900.b1.1")))
	ctx.agents[1].turn_started = ack_of(acks, "900.b1.1").dispatch.command.at
	acks = tick(acks, ctx)
	check("continue: sent once a turn started in the send's second", ack_of(acks, "900.b1.1").status == "sent", show(ack_of(acks, "900.b1.1")))

	-- omp's continue starts a run with a hidden developer message: Tern's
	-- turn start stays where it was, the feed's run start moves.
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("first"), assistant("done") }
	world.live_facts[5] = { model = "anthropic/claude-haiku-4-5", run_started = NOW - 20 }
	ctx = make_ctx(world)
	acks = cycle(box({ send_rec("900.b1.1", 5, "c") }), nil, ctx)
	ctx.now = NOW + 1
	acks = tick(acks, ctx)
	check("continue: a feed run before the send is not its own", ack_of(acks, "900.b1.1").status == "confirming", show(ack_of(acks, "900.b1.1")))
	world.live_facts[5].run_started = NOW + 0.4
	acks = tick(acks, ctx)
	check("continue: sent once the feed's run started in the send's second", ack_of(acks, "900.b1.1").status == "sent", show(ack_of(acks, "900.b1.1")))

	-- No turn in the wait: unknown, even with omp's receipt held.
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("first"), assistant("done") }
	ctx = make_ctx(world)
	acks = cycle(box({ send_rec("900.b1.1", 5, "c") }), nil, ctx)
	ctx.now = ack_of(acks, "900.b1.1").dispatch.deadline - 1
	check("continue: no turn yet, it waits", ack_of(tick(acks, ctx), "900.b1.1").status == "confirming")
	ctx.now += 1
	local none = ack_of(tick(acks, ctx), "900.b1.1")
	check("continue: no turn in the wait is unconfirmed", none.status == "unconfirmed" and none.detail == "omp did not start a turn", show(none))

	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5, "idle", 100, { program = "claude" }) })
	acks = cycle(box({ send_rec("900.b1.1", 5, "c") }), nil, ctx)
	check("continue: another agent gets it through ask", count(world, "ask", 5) == 1 and count(world, "steer") == 0 and ack_of(acks, "900.b1.1").status == "sent", show(ack_of(acks, "900.b1.1")))

	-- A lone `c` picked to go after the turn waits in omp's queue as before
	-- (omp takes the shortcut only at its submit, where it stops the turn).
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("start") }
	ctx = make_ctx(world, { row(5, "working") })
	acks = cycle(box({ rec("900.b1.1", "send", { pane = 5, identity = identity(5, "working"), payload = { text = "c", draft = "900.b1.1", mode = "follow_up" } }) }), nil, ctx)
	check("continue: after the turn it is a follow-up", count(world, "follow_up", 5) == 1 and count(world, "steer") == 0 and ack_of(acks, "900.b1.1").status == "queued" and ack_of(acks, "900.b1.1").dispatch.command == nil, show(ack_of(acks, "900.b1.1")))
end

-- An omp with no fresh feed (one started before Simul's extension, or
-- without it) keeps no receipts: a send this window hands it is sent once
-- Tern takes it. A send a reload adopted before its ask went proves nothing
-- that way: it is unconfirmed after the wait.
do
	Actions.reset()
	local world = new_world()
	world.feed = false
	local ctx = make_ctx(world)
	local acks = cycle(box({ send_rec("900.b1.1", 5, "hello there") }), nil, ctx)
	check("no feed: sent once Tern takes it", ack_of(acks, "900.b1.1").status == "sent" and count(world, "ask", 5) == 1, show(ack_of(acks, "900.b1.1")))

	Actions.reset()
	world = new_world()
	world.feed = false
	ctx = make_ctx(world, nil, "g1")
	local outbox = box({ send_rec("900.b1.1", 5, "hello there") })
	acks = Actions.handle(nil, roundtrip(outbox), nil, ctx)
	Actions.reset()
	local ctx2 = make_ctx(world, nil, "g2")
	acks = roundtrip((Actions.handle(nil, roundtrip(outbox), roundtrip(acks), ctx2)))
	ctx2.now = NOW + 1
	acks = tick(acks, ctx2)
	check("no feed: an adopted send is not taken for sent", ack_of(acks, "900.b1.1").status == "confirming" and count(world, "ask") == 0, show(ack_of(acks, "900.b1.1")))
	ctx2.now = NOW + 1 + C.TIME.receipt_timeout_s
	acks = tick(acks, ctx2)
	check("no feed: and unconfirmed after the wait", ack_of(acks, "900.b1.1").status == "unconfirmed", show(ack_of(acks, "900.b1.1")))
end

-- The feed exists when the window accepts the send but disappears
-- while Tern types. This is not a pane that never kept receipts.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local record = send_rec("900.b1.1", 5, "keep going")
	local acks = Actions.handle(nil, box({ record }), nil, ctx)
	world.feed = false
	acks = Actions.dispatch(nil, acks, ctx)
	check("losing the feed at dispatch is not delivery", ack_of(acks, record.id).status == "queued", show(acks))
	world.feed = true
	settle(world, 5, "back", "composer")
	local result = ack_of(tick(acks, ctx), record.id)
	check("the returned receipt can still report a refusal", result.status == "refused" and count(world, "ask") == 1, show(result))
end

-- An explicit delivery_error gives not_delivered with the reason.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("first") }
	local ctx = make_ctx(world)
	local acks = cycle(box({ send_rec("900.b1.1", 5, "hello there") }), nil, ctx)
	world.delivery_error = "omp needs updating"
	ctx.now = NOW + 1
	acks = tick(acks, ctx)
	local ack = ack_of(acks, "900.b1.1")
	check("delivery_error: not_delivered with the reason", ack.status == "not_delivered" and ack.detail == "omp needs updating" and ack.dispatch.state == "not_delivered", show(ack))
	local asks, reads = count(world, "ask"), receipt_reads(world)
	acks = tick(acks, ctx)
	check("delivery_error: nothing retries", count(world, "ask") == asks and receipt_reads(world) == reads)
end

-- A prompt Tern holds for a pane that is not ready (`try_ask`'s "queued") can
-- still fail there: for an agent without receipts its send is sent only once
-- Tern typed it.
for _, agent in { { name = "Claude Code", row = { program = "claude" } }, { name = "an omp without a feed", row = { program = "omp" }, feed = false },
	{ name = "an omp whose feed goes before the send", row = { program = "omp" }, goes = true } } do
	local function held()
		Actions.reset()
		local world = new_world()
		world.holds, world.unreceipted = true, true
		world.feed = agent.feed ~= false
		world.messages[5] = { user("first") }
		local ctx = make_ctx(world, { row(5, "idle", 100, agent.row) })
		if agent.goes then got(world, 5, "earlier"); world.sends[5] = { { fp = Actions.fingerprint("earlier"), at = NOW - 60, state = "taken" } } end
		local acks = roundtrip(Actions.handle(nil, roundtrip(box({ send_rec("900.b1.1", 5, "hello there") })), nil, ctx))
		if agent.goes then world.feed = false end
		acks = roundtrip((Actions.dispatch(nil, acks, ctx)))
		local function look(after: number?)
			ctx.now = NOW + (after or 1)
			acks = tick(acks, ctx)
			return ack_of(acks, "900.b1.1")
		end
		return world, ack_of(acks, "900.b1.1"), look
	end
	local name = "held by Tern, " .. agent.name
	local world, first, look = held()
	check(name .. ": queued, not sent", first.status == "queued" and count(world, "ask") == 1, show(first))
	local waiting = look()
	check(name .. ": queued while Tern holds it", waiting.status == "queued", show(waiting))
	world.held = false
	check(name .. ": and while its list cannot be read", look().status == "queued")
	world.held = "typed"
	local typed = look()
	check(name .. ": sent once Tern typed it", typed.status == "sent" and count(world, "ask") == 1, show(typed))

	world, first, look = held()
	world.held, world.held_error = "failed", "omp needs updating"
	local failed = look()
	check(name .. ": Tern's delivery error is its own words", failed.status == "not_delivered" and failed.detail == "omp needs updating", show(failed))

	world, first, look = held()
	world.held = "gone"
	local gone = look()
	check(name .. ": an agent that exits takes it with it", gone.status == "failed" and gone.detail == "the agent has exited", show(gone))

	world, first, look = held()
	world.held = "lost"
	local lost = look()
	world.held = "typed"
	local back = look(2)
	check(name .. ": a window that lost the pane cannot confirm it, also once it is back", lost.status == "unconfirmed" and back.status == "unconfirmed" and count(world, "ask") == 1, show(back))

	world, first, look = held()
	local late = look(C.TIME.receipt_timeout_s)
	check(name .. ": after the wait it is not confirmed, and never asked again", late.status == "unconfirmed" and look(C.TIME.receipt_timeout_s + 1).status == "unconfirmed" and count(world, "ask") == 1, show(late))
end

-- No receipt by the deadline (omp got nothing) gives unconfirmed, once, and
-- never a retry.
do
	Actions.reset()
	local world = new_world()
	world.unreceipted = true
	local ctx = make_ctx(world)
	local acks = cycle(box({ send_rec("900.b1.1", 5, "hello there") }), nil, ctx)
	ctx.now = NOW + C.TIME.receipt_timeout_s - 1
	acks = tick(acks, ctx)
	check("deadline: confirming just before it", ack_of(acks, "900.b1.1").status == "confirming")
	ctx.now = NOW + C.TIME.receipt_timeout_s
	acks = tick(acks, ctx)
	check("deadline: unconfirmed at it", ack_of(acks, "900.b1.1").status == "unconfirmed" and ack_of(acks, "900.b1.1").dispatch.state == "unconfirmed")
	local reads = receipt_reads(world)
	ctx.now = NOW + 500
	acks = tick(acks, ctx)
	acks = cycle(box({ send_rec("900.b1.1", 5, "hello there") }), acks, ctx)
	check("deadline: no retry, no more reads", count(world, "ask") == 1 and receipt_reads(world) == reads and ack_of(acks, "900.b1.1").status == "unconfirmed")

	-- A receipt that is there when the deadline passes still counts.
	Actions.reset()
	world = new_world()
	world.unreceipted = true
	ctx = make_ctx(world)
	acks = cycle(box({ send_rec("900.b1.1", 5, "hello there") }), nil, ctx)
	world.sends[5] = { { fp = Actions.fingerprint("hello there"), at = NOW, state = "taken" } }
	ctx.now = NOW + C.TIME.receipt_timeout_s + 5
	acks = tick(acks, ctx)
	check("deadline: a receipt seen at the deadline is sent", ack_of(acks, "900.b1.1").status == "sent")
end

-- The replacement happens before the first ack. Text equality cannot
-- tell the sent message from a new edit of the field.
for _, mode in { "plain", "steer" } do
	Actions.reset()
	local Reply = require("../lib/reply")
	local world = new_world()
	local ctx = make_ctx(world, { row(5, if mode == "plain" then "idle" else "working") })
	local draft = Reply.blank(ctx.agents[1], NOW)
	Reply.insert(draft, "keep going")
	local record = Reply.action({ gen = "b1", counter = 1 }, draft, 900, NOW, nil, nil, if mode == "steer" then "steer" else nil)
	local acks = cycle(box({ record }), nil, ctx)
	Reply.replace(draft, "")
	Reply.insert(draft, "keep going")
	Reply.on_ack(draft, ack_of(acks, record.id))
	settle(world, 5, "taken", "message")
	Reply.on_ack(draft, ack_of(tick(acks, ctx), record.id))
	check(mode .. ": the new edit with the same words stays after delivery", draft.buf.text == "keep going" and draft.flights == nil, show(draft))
end

-- A command's field is already free. Re-entering the same command there
-- creates a second draft, not part of the earlier, unconfirmed submission.
do
	Actions.reset()
	local Reply = require("../lib/reply")
	local world = new_world()
	local ctx = make_ctx(world)
	local draft = Reply.blank(ctx.agents[1], NOW)
	Reply.insert(draft, "/model")
	local record = Reply.action({ gen = "b1", counter = 1 }, draft, 900, NOW)
	local acks = cycle(box({ record }), nil, ctx)
	Reply.on_ack(draft, ack_of(acks, record.id))
	Reply.insert(draft, "/model")
	ctx.now = ack_of(acks, record.id).dispatch.deadline
	Reply.on_ack(draft, ack_of(tick(acks, ctx), record.id))
	local flight = (draft.flights or {})[1]
	check("the warning stays with the first command, not the new draft", draft.buf.text == "/model" and draft.state == "draft"
		and flight ~= nil and flight.id == record.id and flight.state == "unconfirmed", show(draft))
end

-- A vanished receipt can return after the block has removed the send.
-- Only the original session, fingerprint and claimed timestamp count.
do
	local Reply = require("../lib/reply")
	local function timeout()
		Actions.reset()
		local world = new_world()
		local ctx = make_ctx(world)
		local draft = Reply.blank(ctx.agents[1], NOW)
		Reply.insert(draft, "Keep going")
		local record = Reply.action({ gen = "b1", counter = 1 }, draft, 900, NOW)
		record.payload.omp_session = "s5"
		local acks = tick(cycle(box({ record }), nil, ctx), ctx)
		Reply.on_ack(draft, ack_of(acks, record.id))
		world.feed = false
		ctx.now += 1
		acks = tick(acks, ctx)
		ctx.now += C.TIME.receipt_timeout_s
		acks = tick(acks, ctx)
		Reply.on_ack(draft, ack_of(acks, record.id))
		check("late: the missing receipt leaves the text and warning", draft.state == "unconfirmed" and draft.buf.text == "Keep going", show(draft))
		world.feed = true
		ctx.now += 1
		return world, ctx, draft, record.id, cycle(box({}), acks, ctx)
	end
	for _, edit in { "none", "new draft", "same words" } do
		local world, ctx, draft, id, acks = timeout()
		if edit ~= "none" then Reply.replace(draft, "New words") end
		if edit == "same words" then Reply.replace(draft, "Keep going") end
		settle(world, 5, "taken", "message")
		local late = ack_of(tick(acks, ctx), id)
		check("late: only the original send went to omp", late ~= nil and late.status == "sent" and count(world, "ask") == 1, show(late))
		Reply.on_ack(draft, late)
		local want = if edit == "none" then "" elseif edit == "new draft" then "New words" else "Keep going"
		check("late: confirmation preserves edits, " .. edit, draft.buf.text == want and draft.state == (if edit == "none" then "sent" else "draft"), show(draft))
	end
	for _, cause in { "new session", "same words again", "ambiguous timestamp", "different words" } do
		local world, ctx, draft, id, acks = timeout()
		local receipt = world.sends[5][1]
		settle(world, 5, "taken", "message")
		if cause == "new session" then
			ctx.agents[1].omp_session = "s15"
			world.sends[15] = world.sends[5]
		elseif cause == "same words again" then
			receipt.at = ctx.now
		elseif cause == "ambiguous timestamp" then
			table.insert(world.sends[5], table.clone(receipt))
		else
			receipt.fp = Actions.fingerprint("Other text")
		end
		local checked, changed = Actions.tick(nil, acks, ctx)
		check("late: no new ack for " .. cause, not changed and ack_of(checked, id).status == "unconfirmed" and draft.buf.text == "Keep going", show(checked))
		ctx.now += C.TIME.action_expiry_s
		local reads = receipt_reads(world)
		local expired = tick(cycle(box({}), checked, ctx), ctx)
		check("late: the watch expires without a send", ack_of(expired, id) == nil and count(world, "ask") == 1 and receipt_reads(world) == reads, show(expired))
	end
end

-- omp may change the text (an emoticon). The late look accepts the receipt
-- the send claimed by its words, but not a free composer: /new can drop a
-- held prompt, and /resume brings the session back before the next look.
do
	Actions.reset()
	local world = new_world()
	world.unreceipted = true
	local ctx = make_ctx(world)
	local id = "900.b1.1"
	local record = send_rec(id, 5, "ship it :)")
	record.payload.omp_session = "s5"
	local acks = cycle(box({ record }), nil, ctx)
	world.sends[5] = { { fp = "11:0000000000000000", loose = Actions.fingerprint("ship"), at = NOW + 0.5, state = "held" } }
	acks = tick(acks, ctx)
	check("late words: the held receipt is claimed", ack_of(acks, id).status == "queued" and ack_of(acks, id).dispatch.receipt == NOW + 0.5, show(acks))
	world.feed = false
	ctx.now += 1
	acks = tick(acks, ctx)
	ctx.now += C.TIME.receipt_timeout_s
	acks = tick(acks, ctx)
	check("late words: unconfirmed without the feed", ack_of(acks, id).status == "unconfirmed", show(acks))
	world.feed = true
	ctx.now += 1
	acks = cycle(box({}), acks, ctx)
	settle(world, 5, "taken", "free")
	acks = tick(acks, ctx)
	check("late words: a free composer does not confirm a prompt", ack_of(acks, id).status == "unconfirmed", show(acks))
	world.sends[5][1].via = "message"
	acks = tick(acks, ctx)
	check("late words: its delivered message does, without a second send", ack_of(acks, id).status == "sent" and count(world, "ask") == 1, show(acks))
end

-- A loose match identifies the actual input once. A different input
-- with the same words and timestamp is not the receipt we saw.
do
	Actions.reset()
	local world = new_world()
	world.unreceipted = true
	local ctx = make_ctx(world)
	local record = send_rec("900.b1.1", 5, "ship it :)")
	local acks = cycle(box({ record }), nil, ctx)
	local receipt = { fp = "11:0000000000000001", loose = Actions.fingerprint("ship"), at = NOW + 0.1, state = "held" }
	world.sends[5] = { receipt }
	acks = tick(acks, ctx)
	receipt.fp, receipt.state, receipt.via = "11:0000000000000002", "taken", "message"
	acks = tick(acks, ctx)
	ctx.now += C.TIME.receipt_timeout_s
	acks = tick(acks, ctx)
	check("the same loose words never replace a claimed receipt", ack_of(acks, record.id).status == "unconfirmed", show(acks))
	receipt.fp = "11:0000000000000001"
	check("the original receipt can still prove delivery", ack_of(tick(acks, ctx), record.id).status == "sent", show(acks))
end

-- The feed can hold two sends through several looks in one clock second.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local one, two = "900.b1.1", "900.b1.2"
	world.unreceipted = true
	local acks = cycle(box({ send_rec(one, 5, "one"), send_rec(two, 6, "two") }), nil, ctx)
	world.unreceipted = false
	got(world, 5, "one")
	got(world, 6, "two")
	local early = { [one] = true, [two] = true }
	local changed, visible
	acks, changed, visible = Actions.tick(nil, acks, ctx)
	check("early: store a held claim without waking", changed and not visible and ack_of(acks, one).dispatch.receipt ~= nil)
	acks, changed, visible = Actions.tick(nil, acks, ctx, early)
	check("early: the second send gets the next look", changed and not visible and ack_of(acks, two).dispatch.receipt ~= nil)
	acks, changed, visible = Actions.tick(nil, acks, ctx)
	check("early: unchanged proof needs no write", not changed and not visible and last_receipt_pane(world) == 5)
	settle(world, 6, "taken", "message")
	acks, changed, visible = Actions.tick(nil, acks, ctx)
	check("early: proof wakes without replay", changed and visible and ack_of(acks, two).status == "sent" and count(world, "ask") == 2)
end

-- At most one receipt check per tick, the longest-waiting first.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("a") }
	world.messages[6] = { user("b") }
	local ctx = make_ctx(world)
	local outbox = box({ send_rec("900.b1.1", 5, "one"), send_rec("900.b1.2", 6, "two") })
	local acks = cycle(outbox, nil, ctx)
	check("one check: both dispatches queued", ack_of(acks, "900.b1.1").status == "queued" and ack_of(acks, "900.b1.2").status == "queued")
	local order = {}
	for i = 1, 4 do
		local before = receipt_reads(world)
		ctx.now = NOW + i
		acks = tick(acks, ctx)
		check("one check: tick " .. i .. " reads once", receipt_reads(world) - before == 1, tostring(receipt_reads(world) - before))
		table.insert(order, last_receipt_pane(world))
	end
	check("one check: the panes take turns", order[1] == 5 and order[2] == 6 and order[3] == 5 and order[4] == 6, show(order))
	local before = receipt_reads(world)
	local idle = tick(roundtrip(cycle(box({}), nil, ctx)), ctx)
	check("one check: nothing pending reads nothing", receipt_reads(world) == before and final_count(idle) == 0)
end

-- Close and interrupt: identity first, then exactly one call per record.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local outbox = box({
		rec("900.b1.1", "interrupt", { pane = 5, identity = identity(5) }),
		rec("900.b1.2", "close", { pane = 6, identity = identity(6) }),
	})
	local acks = cycle(outbox, nil, ctx)
	check("close and interrupt: done", ack_of(acks, "900.b1.1").status == "done" and ack_of(acks, "900.b1.2").status == "done", show(acks))
	check("close and interrupt: one call each", count(world, "interrupt", 5) == 1 and count(world, "stop", 6) == 1 and count(world, "stop") == 1 and count(world, "interrupt") == 1)
	acks = cycle(outbox, acks, ctx)
	acks = cycle(outbox, acks, ctx)
	check("close and interrupt: a handled record is not run again", count(world, "interrupt") == 1 and count(world, "stop") == 1)
	-- The ack write was lost: the same ack comes back, the call does not.
	local lost = cycle(outbox, nil, ctx)
	check("close and interrupt: a lost ack write does not repeat the call", count(world, "interrupt") == 1 and count(world, "stop") == 1 and ack_of(lost, "900.b1.1").status == "done")

	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5, "working", 200), row(6) })
	acks = cycle(box({
		rec("900.b1.1", "interrupt", { pane = 5, identity = identity(5, "idle", 100) }),
		rec("900.b1.2", "close", { pane = 9, identity = identity(9) }),
		rec("900.b1.3", "close", { pane = 6 }),
	}), nil, ctx)
	check("close and interrupt: a changed agent is refused", ack_of(acks, "900.b1.1").status == "refused" and ack_of(acks, "900.b1.1").detail == "its state changed", show(ack_of(acks, "900.b1.1")))
	check("close and interrupt: a gone agent is refused", ack_of(acks, "900.b1.2").status == "refused")
	check("close and interrupt: no identity is refused", ack_of(acks, "900.b1.3").status == "refused")
	check("close and interrupt: a refusal calls nothing", #world.calls == 0, show(world.calls))

	-- A verb that fails gives failed with its error.
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world)
	ctx.verbs.stop = function()
		return false, "pane is gone"
	end
	acks = cycle(box({ rec("900.b1.1", "close", { pane = 6, identity = identity(6) }) }), nil, ctx)
	check("close: a failing stop gives failed", ack_of(acks, "900.b1.1").status == "failed" and ack_of(acks, "900.b1.1").detail == "pane is gone")

	-- A parked agent: no fresh read (the window may not reach the pane), the
	-- list must still show it parked in the same directory, and the close goes
	-- through `tern close`, never `cx.agents:stop`.
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5), row(9, "parked", 300) })
	acks = cycle(box({ rec("900.b1.1", "close", { pane = 9, identity = identity(9, "parked", 100) }) }), nil, ctx)
	check("close parked: done through tern close", ack_of(acks, "900.b1.1").status == "done" and count(world, "close_parked", 9) == 1, show(acks))
	local parked = last_call(world, "close_parked")
	check("close parked: only the script can check the idle pane and its file", count(world, "agent") == 0 and count(world, "stop") == 0
		and parked.idle and parked.file == "/s/parked.jsonl", show(world.calls))
	acks = cycle(box({ rec("900.b1.1", "close", { pane = 9, identity = identity(9, "parked", 100) }) }), acks, ctx)
	check("close parked: a handled record is not run again", count(world, "close_parked") == 1)

	-- `tern close` that has not ended is no close: `making` until its end, then
	-- its word, and no second close goes beside it.
	for _, case in { { true, "done" }, { false, "failed" }, { "reload", "failed" }, { "late", "failed" } } do
		Actions.reset()
		world = new_world()
		world.hold_close = true
		ctx = make_ctx(world, { row(9, "parked", 100) })
		local one = rec("900.b1.1", "close", { pane = 9, identity = identity(9, "parked", 100) })
		local two = rec("900.b1.2", "close", { pane = 9, identity = identity(9, "parked", 100) })
		acks = cycle(box({ one }), nil, ctx)
		check("close parked: no `done` while tern close runs (" .. case[2] .. ")", ack_of(acks, "900.b1.1").status == "making", show(acks))
		acks = cycle(box({ one, two }), acks, ctx)
		check("close parked: no second close beside it", count(world, "close_parked") == 1 and ack_of(acks, "900.b1.2").status == "refused", show(acks))
		if case[1] == "reload" then
			Actions.reset()
		elseif case[1] == "late" then
			ctx.now += 120
		else
			world.close_done(case[1], if case[1] then nil else "no such pane")
		end
		acks = cycle(box({ one }), acks, ctx)
		check("close parked: then its end says " .. case[2] .. " (" .. tostring(case[1]) .. ")", ack_of(acks, "900.b1.1").status == case[2], show(acks))
	end

	-- So with a bring and a restart, which has no pane of its own.
	for _, case in {
		{ "bring", { pane = 4294967298, payload = { window = "2", file = "/s1.jsonl" } }, "refused" },
		{ "restart", { payload = { targets = { { pane = 5, identity = identity(5) } } } }, "making" },
	} do
		for _, ended in { { true, "done" }, { false, "failed" }, { "reload", "failed" } } do
			Actions.reset()
			world = new_world()
			world.hold_close = true
			ctx = make_ctx(world, { row(5) })
			ctx.background = { { pane = 4294967298, window = "2", title = "PILOT", project = "", cwd = "/work/pilot", file = "/s1.jsonl", working = false, since = 1 } }
			local one, two = rec("900.b1.1", case[1], case[2]), rec("900.b1.2", case[1], case[2])
			acks = cycle(box({ one }), nil, ctx)
			check(case[1] .. ": no `done` while its process runs", ack_of(acks, "900.b1.1").status == "making", show(acks))
			acks = cycle(box({ one, two }), acks, ctx)
			check(case[1] .. ": a second one beside it", ack_of(acks, "900.b1.2").status == case[3], show(acks))
			acks = cycle(box({ one }), acks, ctx)
			world.close_done(true) -- the second restart's, whose record is gone
			acks = cycle(box({ one }), nil, ctx)
			check(case[1] .. ": another record's end is not its own", ack_of(acks, "900.b1.1").status == (if case[1] == "bring" then "done" else "making"), show(acks))
			Actions.reset()
			acks = cycle(box({ one }), nil, ctx)
			if ended[1] == "reload" then Actions.reset() else world.close_done(ended[1], if ended[1] then nil else "why", nil, { 7 }) end
			acks = cycle(box({ one }), acks, ctx)
			local ack = ack_of(acks, "900.b1.1")
			check(case[1] .. ": its end says " .. ended[2] .. " (" .. tostring(ended[1]) .. ")", ack.status == ended[2]
				and (ended[1] == "reload" or ack.panes[1] == 7) and (ended[1] ~= false or ack.detail == "why"), show(ack))
		end
	end

	-- An end that comes before the act's own answer runs nothing again.
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5) })
	local once = rec("900.b1.1", "restart", { payload = { targets = { { pane = 5, identity = identity(5) } } } })
	local woken = 0
	ctx.wake = function() woken += 1; if woken < 5 then cycle(box({ once }), nil, ctx) end end
	ctx.restart = function(_cx, _targets, _reason, _idle, done)
		done(false, "already restarting", {}, {})
	end
	acks = cycle(box({ once }), nil, ctx)
	check("restart: one that ends at once is asked once", woken == 0 and ack_of(acks, "900.b1.1").detail == "already restarting", tostring(woken))

	-- A parked agent the block saw at work closes: you confirmed it.
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(9, "parked", 100, { parked_state = "working" }) })
	local seen = identity(9, "parked", 100)
	seen.parked_working, seen.review = true, { pid = 42, turn = 95 }
	ctx.close_review = function() return { pid = 42, turn = 95 } end
	acks = cycle(box({ rec("900.b1.1", "close", { pane = 9, identity = seen }) }), nil, ctx)
	local acted = last_call(world, "close_parked")
	check("close parked: the reviewed working turn goes to the script", acted and not acted.idle and acted.review.turn == 95, show(acks))
	ctx.close_review = function() return { pid = 42, turn = 99 } end
	acks = cycle(box({ rec("900.b1.2", "close", { pane = 9, identity = seen }) }), acks, ctx)
	check("close parked: no second close for a new turn with unchanged since", ack_of(acks, "900.b1.2").status == "refused" and count(world, "close_parked") == 1, show(acks))

	-- A crew sheet must freeze each parked member at review, not when
	-- the preceding member finally closes.
	do
		local Route = require("../lib/route")
		local worker = row(9, "parked", 100, { parked_state = "working", parked_file = "/s/parked.jsonl", session_file = "/s/live.jsonl" })
		local list = { agents = { row(5), worker, row(6) }, crews = { { root = 5, members = { 5, 9, 6 }, needs = {} } } }
		local turn = 95
		local function review(file, member)
			assert(file == worker.omp_session_file and member == 9)
			return { pid = 42, turn = turn }
		end
		local crew = Route.close_crew({}, list, 5, review)
		check("crew close: the other member goes first", Route.outcome(crew).pane == 6)
		turn = 96
		assert(Route.close_next(crew, "done"))
		local outcome = Route.outcome(crew)
		check("crew close: the parked member keeps its original turn", outcome.pane == 9 and outcome.identity.review.turn == 95)
		Actions.reset()
		local crew_world = new_world()
		local crew_ctx = make_ctx(crew_world, list.agents)
		crew_ctx.close_review = review
		local result = cycle(box({ rec("900.b1.1", "close", outcome) }), nil, crew_ctx)
		local status = ack_of(result, "900.b1.1").status
		check("crew close: the next turn keeps both the worker and its lead", status == "refused" and not Route.close_next(crew, status) and #crew_world.calls == 0)
	end

	local cases = {
		{ "brought back meanwhile", { row(9, "idle", 300) }, "its state changed" },
		{ "at work since the block saw it", { row(9, "parked", 300, { parked_state = "working" }) }, "its state changed" },
		{ "gone", { row(5) }, "the agent is gone" },
		{ "moved directory", { row(9, "parked", 300, { cwd = "/work/other" }) }, "its directory changed" },
		{ "new file in the same pane", { row(9, "parked", 100, { omp_session_file = "/s/new.jsonl" }) }, "its session changed" },
		{ "working with unchanged since", { row(9, "parked", 100, { parked_state = "working" }) }, "its state changed" },
	}
	for _, case in cases do
		Actions.reset()
		world = new_world()
		ctx = make_ctx(world, case[2])
		acks = cycle(box({ rec("900.b1.1", "close", { pane = 9, identity = identity(9, "parked", 100) }) }), nil, ctx)
		check("close parked: " .. case[1] .. " is refused", ack_of(acks, "900.b1.1").status == "refused" and ack_of(acks, "900.b1.1").detail == case[3], show(ack_of(acks, "900.b1.1")))
		check("close parked: " .. case[1] .. " calls nothing", #world.calls == 0, show(world.calls))
	end

	Actions.reset()
	world = new_world()
	world.close_error = "the host half has not found the Tern CLI"
	ctx = make_ctx(world, { row(9, "parked", 300) })
	acks = cycle(box({ rec("900.b1.1", "close", { pane = 9, identity = identity(9, "parked", 100) }) }), nil, ctx)
	check("close parked: a close that cannot start gives failed with why", ack_of(acks, "900.b1.1").status == "failed" and ack_of(acks, "900.b1.1").detail == world.close_error)
end

-- A background agent (in a session of a closed window): bring and close go
-- to the window's own verbs with the row as this window last read it, only
-- while it is listed in the window and with the session file the block saw.
-- There is no fresh read (no window call reaches it) and nothing to stop.
do
	local function behind()
		return { { pane = 4294967298, window = "2", title = "PILOT", project = "pilot", cwd = "/work/pilot", file = "/s1.jsonl", working = true, since = 100 } }
	end
	local payload = { window = "2", file = "/s1.jsonl" }
	local reviewed = { window = "2", file = "/s1.jsonl", review = { pid = 42, turn = 95 } }
	local function same_turn() return { pid = 42, turn = 95 } end
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	ctx.background, ctx.close_review = behind(), same_turn
	local acks = cycle(box({ rec("900.b1.1", "bring", { pane = 4294967298, payload = reviewed }) }), nil, ctx)
	local call = last_call(world, "bring")
	check("bring: done through the bring verb", ack_of(acks, "900.b1.1").status == "done" and call ~= nil and call.window == "2" and call.cwd == "/work/pilot" and call.file == "/s1.jsonl", show(world.calls))
	check("bring: no fresh read and no stop", count(world, "agent") == 0 and count(world, "stop") == 0 and count(world, "close_background") == 0)
	check("bring: the verb receives the reviewed turn", call.review.turn == 95 and not call.idle)
	local confirmed = { window = "2", file = "/s1.jsonl", idle = false, review = reviewed.review }
	acks = cycle(box({ rec("900.b1.2", "close", { pane = 4294967298, payload = confirmed }) }), acks, ctx)
	check("close: a background agent's close goes to its window, not to stop", ack_of(acks, "900.b1.2").status == "done" and count(world, "close_background", 4294967298) == 1 and count(world, "stop") == 0, show(world.calls))
	local closed = last_call(world, "close_background")
	check("close: the verb receives the reviewed file and turn", closed.file == "/s1.jsonl" and closed.review.turn == 95)

	-- Confirm after the next prompt starts, without a background poll.
	local Route = require("../lib/route")
	for _, kind in { "close", "bring" } do
		for _, change in { "same turn", "new turn", "no live turn", "replacement omp", "no reviewed turn" } do
			Actions.reset()
			world = new_world()
			ctx = make_ctx(world)
			ctx.background = behind()
			local row = ctx.background[1]
			row.file = "/s/start_s1.jsonl"
			local live = { schema = 1, writer = "tern-radar-feed", session_file = row.file, session_id = "s1", pane = row.pane,
				pid = 42, updated_at = NOW, state = "working", turn = { working = true, started_at = 95 }, subagents = {} }
			local api = { getenv = function() return "/feeds" end, fs = { read = function() return "feed" end },
				json = { decode = function() return live end } }
			local sheet = Route.sheet(kind, row.pane)
			local extra = Route.extra(sheet)
			extra.background = row
			if change ~= "no reviewed turn" then extra.review = Actions.close_review(api, row.file, row.pane, NOW) end
			if change == "new turn" then live.turn.started_at = 96
			elseif change == "no live turn" then live.turn.started_at = nil
			elseif change == "replacement omp" then live.pid = 43 end
			ctx.close_review = function(file, pane) return Actions.close_review(api, file, pane, NOW) end
			local outcome = Route.outcome(sheet)
			acks = cycle(box({ rec("900.b1.1", kind, outcome) }), nil, ctx)
			local ack = ack_of(acks, "900.b1.1")
			if change == "same turn" then
				local acted = last_call(world, if kind == "bring" then "bring" else "close_background")
				check(kind .. " carries the original prompt to the script", ack.status == "done" and acted.review.turn == 95, show(acks))
			else
				check(kind .. " refuses " .. change .. " in the same background pane", ack.status == "refused"
					and string.find(ack.detail, "Reopen", 1, true) ~= nil and #world.calls == 0, show(acks))
			end
		end
	end

	local cases = {
		{ "gone", {}, payload, "the agent is gone" },
		{ "in another window now", { { pane = 4294967298, window = "3", title = "PILOT", project = "", cwd = "/work/pilot", file = "/s1.jsonl", working = false, since = 1 } }, payload, "the agent changed" },
		{ "on another session", behind(), { window = "2", file = "/s9.jsonl" }, "the agent changed" },
		{ "named without its window", behind(), { file = "/s1.jsonl" }, "needs a background agent" },
	}
	for _, case in cases do
		Actions.reset()
		world = new_world()
		ctx = make_ctx(world)
		ctx.background = case[2]
		acks = cycle(box({ rec("900.b1.1", "bring", { pane = 4294967298, payload = case[3] }) }), nil, ctx)
		check("bring: " .. case[1] .. " is refused", ack_of(acks, "900.b1.1").status == "refused" and ack_of(acks, "900.b1.1").detail == case[4], show(ack_of(acks, "900.b1.1")))
		check("bring: " .. case[1] .. " calls nothing", #world.calls == 0, show(world.calls))
	end

	Actions.reset()
	world = new_world()
	world.bring_error = "no such directory: /work/pilot"
	ctx = make_ctx(world)
	ctx.background, ctx.close_review = behind(), same_turn
	acks = cycle(box({ rec("900.b1.1", "bring", { pane = 4294967298, payload = reviewed }) }), nil, ctx)
	check("bring: one that cannot start gives failed with why", ack_of(acks, "900.b1.1").status == "failed" and ack_of(acks, "900.b1.1").detail == world.bring_error)

	-- One tap's bring (`idle`): a row this window reads as working is refused
	-- before any close; an idle one goes with the condition to its verb.
	local idle_payload = { window = "2", file = "/s1.jsonl", idle = true }
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world)
	ctx.background = behind()
	acks = cycle(box({ rec("900.b1.1", "bring", { pane = 4294967298, payload = idle_payload }) }), nil, ctx)
	check("bring idle: a row that works is refused and nothing closes", ack_of(acks, "900.b1.1").status == "refused"
		and ack_of(acks, "900.b1.1").detail == "it started working" and #world.calls == 0, show(world.calls))
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world)
	ctx.background = behind()
	ctx.background[1].working = false
	acks = cycle(box({ rec("900.b1.1", "bring", { pane = 4294967298, payload = idle_payload }) }), nil, ctx)
	call = last_call(world, "bring")
	check("bring idle: an idle row goes to the verb with the condition", ack_of(acks, "900.b1.1").status == "done" and call ~= nil and call.idle == true, show(world.calls))

	-- A close: only a confirmed one (`idle` false) stops a turn.
	for _, case in {
		{ "seen idle, works now", idle_payload, true },
		{ "without the flag, works now", payload, true },
		{ "seen idle, still idle", idle_payload, false },
		{ "without the flag, idle", payload, false },
		{ "confirmed while working", confirmed, true },
	} do
		Actions.reset()
		world = new_world()
		ctx = make_ctx(world)
		ctx.background = behind()
		ctx.background[1].working = case[3]
		ctx.close_review = same_turn
		acks = cycle(box({ rec("900.b1.1", "close", { pane = 4294967298, payload = case[2] }) }), nil, ctx)
		call = last_call(world, "close_background")
		if case[2] ~= confirmed and case[3] then
			check("close " .. case[1] .. ": refused, nothing closes", ack_of(acks, "900.b1.1").status == "refused"
				and ack_of(acks, "900.b1.1").detail == "it started working" and #world.calls == 0, show(world.calls))
		else
			check("close " .. case[1] .. ": goes to the verb", ack_of(acks, "900.b1.1").status == "done" and call ~= nil and call.idle == (case[2] ~= confirmed), show(world.calls))
		end
	end
end

-- Answer: the dialog open in the agent's pane, as the card showed it. The
-- agent is checked first (the list, then a fresh read), then a fresh read of
-- the dialog; its events go in order, and nothing goes when any check fails.
do
	local function read(name: string)
		return Ask.read(json.decode(selectors[name]))
	end
	local QUESTION = Ask.dialog(read("card")).question
	local function answer_rec(id: string, pane: number, payload, ident)
		return rec(id, "answer", { pane = pane, identity = ident or identity(pane, "waiting_input"), payload = payload })
	end
	local function events(world): string
		local out = {}
		for _, call in world.calls do
			if call.verb == "event" then
				local ev = call.ev
				table.insert(out, ev.ev .. " " .. tostring(ev.item or ev.act))
			end
		end
		return table.concat(out, " | ")
	end

	Actions.reset()
	local world = new_world()
	world.dialogs[5] = read("card")
	local ctx = make_ctx(world, { row(5, "waiting_input"), row(6) })
	local acks = cycle(box({ answer_rec("900.b1.1", 5, { question = QUESTION, step = "question", pick = 2, label = "Allow once" }) }), nil, ctx)
	check("answer: a pick goes as one select and waits to see the selector change", ack_of(acks, "900.b1.1").status == "confirming" and ack_of(acks, "900.b1.1").check ~= nil and ack_of(acks, "900.b1.1").check.pane == 5 and events(world) == "select dock/composer/0/list/1", events(world))
	local order = {}
	for _, call in world.calls do
		table.insert(order, call.verb)
	end
	check("answer: the agent and the dialog are read before the event, and Tern's alert is cleared after it", table.concat(order, ",") == "agent,dialog,event,seen", table.concat(order, ","))

	Actions.reset()
	world = new_world()
	world.dialogs[5] = read("card")
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = "An older question?", step = "question", pick = 1, label = "Always for this session" }) }), nil, ctx)
	check("answer: another question in the pane refuses, with no event", ack_of(acks, "900.b1.1").status == "refused" and ack_of(acks, "900.b1.1").detail == "the question changed" and count(world, "event") == 0)

	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = QUESTION, step = "question", pick = 1, label = "Always for this session" }) }), nil, ctx)
	check("answer: no dialog in the pane refuses", ack_of(acks, "900.b1.1").status == "refused" and ack_of(acks, "900.b1.1").detail == "the question is gone" and count(world, "event") == 0)

	for _, cause in { "fresh file", "current writer", "next turn", "field target" } do
		Actions.reset()
		world = new_world()
		world.dialogs[5] = read("card")
		ctx = make_ctx(world, { row(5, "waiting_input", 100, { omp_session_file = "/x/1_s5.jsonl", pid = 42 }) })
		local record = answer_rec("900.b1.1", 5, { question = QUESTION, step = "question", pick = 2, label = "Allow once" })
		if cause == "field target" then
			record.payload.omp_session = "s50"
		else
			record.identity.omp_session = "s5"
			if cause == "fresh file" then
				world.fresh[5] = row(5, "waiting_input", 100, { omp_session_file = "/x/2_s50.jsonl" })
			elseif cause == "current writer" then
				ctx.verbs.session_now = function(_, _, pid) return if pid == 42 then "s50" else nil end
			else
				record.identity.turn_started = NOW - 2
				world.live_facts[5] = { turn_started = NOW - 1 }
			end
		end
		local result = ack_of(cycle(box({ record }), nil, ctx), record.id)
		check("an identical question cannot redirect an answer: " .. cause,
			result.status == "refused" and count(world, "event") == 0 and count(world, "seen") == 0, show(result))
	end

	-- omp's approval of a tool call: an answer goes only to the call it names.
	local approvals = require("./samples/approvals")
	local call = Ask.read_dock(json.decode(approvals.bash)) :: Ask.Read
	for _, case in { { key = call.key, status = "confirming", sent = 1 }, { key = "another", status = "refused", sent = 0 } } do
		Actions.reset()
		world = new_world()
		world.dialogs[5] = call
		ctx = make_ctx(world, { row(5, "waiting_input") })
		acks = cycle(box({ answer_rec("900.b1.1", 5, { question = "Allow bash?", step = "question", pick = 1, label = "Approve", key = case.key }) }), nil, ctx)
		check("approval: an answer that names " .. (if case.sent == 1 then "the call goes" else "another call refuses"),
			ack_of(acks, "900.b1.1").status == case.status and count(world, "event") == case.sent, events(world))
	end

	-- The same call again: a new wait is another call, so the first answer went;
	-- with no wait between them, the card says that omp still asks.
	for _, again in { true, false } do
		Actions.reset()
		world = new_world()
		world.dialogs[5] = call
		local asked_row = row(5, "waiting_input")
		ctx = make_ctx(world, { asked_row })
		acks = cycle(box({ answer_rec("900.b1.1", 5, { question = "Allow bash?", step = "question", pick = 1, label = "Approve", key = call.key }) }), nil, ctx)
		if again then asked_row.since += 3 end
		ctx.now = NOW + Actions.ANSWER_CHECK_S
		acks = tick(acks, ctx)
		local ack = ack_of(acks, "900.b1.1")
		check(if again then "approval: a later, equal call leaves the first answer done" else "approval: an equal call at once does not say that omp took nothing",
			if again then ack.status == "done" else ack.status == "failed" and string.find(ack.detail or "", "second, equal call", 1, true) ~= nil, tostring(ack.status) .. " " .. tostring(ack.detail))
	end

	-- A confirm can immediately replace another with identical text and ids.
	-- A new wait proves delivery. The same wait proves neither outcome.
	for _, name in { "confirm", "confirm_198" } do
		for _, again in { true, false } do
			Actions.reset()
			world = new_world()
			local question = read(name)
			world.dialogs[5] = question
			local waiting = row(5, "waiting_input")
			ctx = make_ctx(world, { waiting })
			local answer = answer_rec("900.b1.1", 5, { question = Ask.dialog(question).question, step = "question", pick = 1, label = "Yes" })
			acks = cycle(box({ answer }), nil, ctx)
			world.dialogs[5] = read(name)
			if again then waiting.since += 1 end
			ctx.now = NOW + Actions.ANSWER_CHECK_S
			acks = tick(acks, ctx)
			local ack = ack_of(acks, answer.id)
			check(name .. (if again then ": a new wait confirms the first answer" else ": the same wait leaves a second confirmation possible"),
				count(world, "event") == 1 and (if again then ack.status == "done"
					else ack.status == "failed" and string.find(ack.detail or "", "second confirmation", 1, true) ~= nil), show(ack))
		end
	end

	-- omp's console: no keys ever go to the pane. Text goes as one action on
	-- the console the card named, only when omp takes it there (`ref`), and
	-- Show goes only to the minimized console the card named.
	local consoles = require("./samples/consoles")
	local shown = Ask.read(json.decode(consoles.shown)) :: Ask.Read
	local taking = Ask.read(json.decode((string.gsub(consoles.shown, '"id":"layer/0/0","k":"col","p":{', '"id":"layer/0/0","k":"col","p":{"ref":"console-3",')))) :: Ask.Read
	local hidden = Ask.read_minimized(json.decode(consoles.minimized)) :: Ask.Read
	local CONSOLE = Ask.dialog(shown).question
	local HIDDEN = Ask.dialog(hidden).question

	Actions.reset()
	world = new_world()
	world.dialogs[5] = shown
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = CONSOLE, step = "console", text = "overwrite" }) }), nil, ctx)
	check("console: text for an omp that takes none refuses, and no key goes to the pane", ack_of(acks, "900.b1.1").status == "refused" and count(world, "keys") == 0 and count(world, "event") == 0)

	Actions.reset()
	world = new_world()
	world.dialogs[5] = taking
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = CONSOLE, step = "console", text = "over\nwrite", input = "console-3" }) }), nil, ctx)
	local sent_ev = nil
	for _, call in world.calls do
		if call.verb == "event" then
			sent_ev = call.ev
		end
	end
	check("console: text goes as one input action on the console's node, each line ended by Return",
		ack_of(acks, "900.b1.1").status == "done" and count(world, "keys") == 0 and count(world, "event") == 1 and sent_ev ~= nil
			and sent_ev.id == "layer/0/0" and sent_ev.act == "input=console-3" and sent_ev.value == "over\rwrite\r", events(world))

	Actions.reset()
	world = new_world()
	world.dialogs[5] = taking
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.4", 5, { question = CONSOLE, step = "console", text = "y\n\r\n  \t", input = "console-3" }) }), nil, ctx)
	sent_ev = nil
	for _, call in world.calls do
		if call.verb == "event" then
			sent_ev = call.ev
		end
	end
	check("console: a newline at the text's end does not send a second Return",
		ack_of(acks, "900.b1.4").status == "done" and sent_ev ~= nil and sent_ev.value == "y\r", events(world))

	Actions.reset()
	world = new_world()
	world.dialogs[5] = taking
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = CONSOLE, step = "console", text = "overwrite", input = "console-2" }) }), nil, ctx)
	check("console: text for another console refuses", ack_of(acks, "900.b1.1").status == "refused" and count(world, "event") == 0 and count(world, "keys") == 0)

	Actions.reset()
	world = new_world()
	world.dialogs[5] = read("card")
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = CONSOLE, step = "console", text = "1", input = "console-3" }) }), nil, ctx)
	check("console: text that meets another dialog refuses", ack_of(acks, "900.b1.1").status == "refused" and count(world, "event") == 0 and count(world, "keys") == 0)

	Actions.reset()
	world = new_world()
	world.dialogs[5] = hidden
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = HIDDEN, step = "console", show = true, job = "console-3" }) }), nil, ctx)
	check("console: Show is the job row's own act", ack_of(acks, "900.b1.1").status == "done" and events(world) == "action console.show=console-3", events(world))
	check("console: Show answers nothing, so Tern's alert stays", count(world, "seen") == 0)

	Actions.reset()
	world = new_world()
	world.dialogs[5] = hidden
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = HIDDEN, step = "console", show = true, job = "console-2" }) }), nil, ctx)
	check("console: Show for another console refuses", ack_of(acks, "900.b1.1").status == "refused" and count(world, "event") == 0)

	-- A Show drawn for a console that a selector replaced does not answer it.
	Actions.reset()
	world = new_world()
	world.dialogs[5] = read("card")
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = HIDDEN, step = "console", show = true, job = "console-3" }) }), nil, ctx)
	check("console: a Show that meets another dialog refuses", ack_of(acks, "900.b1.1").status == "refused" and count(world, "event") == 0)

	Actions.reset()
	world = new_world()
	world.dialogs[5] = read("card")
	ctx = make_ctx(world, { row(5, "working") })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = QUESTION, step = "question", pick = 1, label = "Always for this session" }) }), nil, ctx)
	check("answer: an agent that moved on refuses before the dialog is read", ack_of(acks, "900.b1.1").status == "refused" and count(world, "dialog") == 0 and count(world, "event") == 0)

	Actions.reset()
	world = new_world()
	world.dialogs[5] = read("card")
	ctx = make_ctx(world, { row(5) })
	acks = cycle(box({ answer_rec("900.b1.1", 5, { question = QUESTION, step = "question", pick = 1, label = "Always for this session" }, identity(5)) }), nil, ctx)
	check("answer: an agent that waits on nothing refuses", ack_of(acks, "900.b1.1").status == "refused" and ack_of(acks, "900.b1.1").detail == "the agent asks nothing" and count(world, "event") == 0)

	-- omp gives an answer no receipt: the dialog that changed or closed is
	-- one; one that stays as it was for ANSWER_CHECK_S did not take it.
	for _, case in {
		{ "closed", function(w) w.dialogs[5] = nil end, NOW + 1, "done", nil },
		{ "moved on", function(w) w.dialogs[5] = read("confirm") end, NOW + 1, "done", nil },
		{ "the same, not yet", function(_w) end, NOW + Actions.ANSWER_CHECK_S - 1, "confirming", nil },
		{ "the same", function(_w) end, NOW + Actions.ANSWER_CHECK_S, "failed", "omp did not take the answer" },
	} do
		Actions.reset()
		world = new_world()
		world.dialogs[5] = read("card")
		ctx = make_ctx(world, { row(5, "waiting_input") })
		acks = cycle(box({ answer_rec("900.b1.1", 5, { question = QUESTION, step = "question", pick = 2, label = "Allow once" }) }), nil, ctx)
		case[2](world)
		ctx.now = case[3]
		acks = tick(acks, ctx)
		local got = ack_of(acks, "900.b1.1")
		check("answer check: " .. case[1] .. " is " .. case[4], got.status == case[4] and got.detail == case[5] and count(world, "event") == 1, show(got))
	end

	-- A later answer proves the earlier one if the pane still shows the same selector.
	Actions.reset()
	world = new_world()
	world.dialogs[5] = read("card")
	ctx = make_ctx(world, { row(5, "waiting_input") })
	local first = { question = QUESTION, step = "question", pick = 2, label = "Allow once" }
	local second = { question = QUESTION, step = "question", pick = 3, label = "Deny" }
	acks = cycle(box({ answer_rec("900.b1.1", 5, first) }), nil, ctx)
	ctx.now = NOW + 1
	acks = cycle(box({ answer_rec("900.b1.1", 5, first), answer_rec("900.b1.2", 5, second) }), acks, ctx)
	ctx.now = NOW + 1 + Actions.ANSWER_CHECK_S
	acks = tick(acks, ctx)
	check("answer check: a later answer to the pane settles the earlier one", ack_of(acks, "900.b1.1").status == "done" and ack_of(acks, "900.b1.2").status == "failed", show(acks))

	-- In the same second the counter orders them, as a number (`.10` after `.9`).
	Actions.reset()
	world = new_world()
	world.dialogs[5] = read("card")
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ answer_rec("900.b1.9", 5, first) }), nil, ctx)
	acks = cycle(box({ answer_rec("900.b1.9", 5, first), answer_rec("900.b1.10", 5, second) }), acks, ctx)
	ctx.now = NOW + Actions.ANSWER_CHECK_S
	acks = tick(acks, ctx)
	check("answer check: .10 is later than .9 in the same second", ack_of(acks, "900.b1.9").status == "done" and ack_of(acks, "900.b1.10").status == "failed", show(acks))
end

-- A form's answers in one go (`payload.form`, lib/form_answers.luau
-- `target`): each cycle reads the pane and sends one step (Ask.converge);
-- the record has no ack, and the pane's later records wait, until omp took
-- Submit (the dialog goes: done), refused it (its errors), or FORM_S passed.
do
	local cards = require("./samples/cards")
	local function tree(name: string): any
		return json.decode(cards[name])
	end
	local function form(name: string): Ask.Read
		return assert(Ask.read(tree(name)))
	end
	local function answer_rec(id: string, payload, state: string?)
		return rec(id, "answer", { pane = 5, identity = identity(5, state or "waiting_input"), payload = payload })
	end
	local function events(world): string
		local out = {}
		for _, call in world.calls do
			if call.verb == "event" then
				table.insert(out, call.ev.ev .. " " .. tostring(call.ev.item or call.ev.act))
			end
		end
		return table.concat(out, " | ")
	end
	-- Equal replacements keep the wording, options and card number. Only
	-- the root tells them apart, even when the list omits a large tree.
	do
		local Model = require("../lib/model")
		local decks = require("./samples/decks")
		for _, large in { false, true } do
			for _, deck in { false, true } do
				local read = if deck then assert(Ask.read(json.decode(decks.start))) else form("start")
				if large then
					for i = 1, 500 do
						table.insert(read.root.c, { id = "extra" .. i, k = "text", p = {} })
					end
				end
				local raw = roundtrip(require("./samples/model").list)
				raw.agents[1].dialog = Ask.dialog(read)
				local dialog = assert(Model.read(raw)).agents[1].dialog
				local ask = C.ask_id(dialog)
				local what = (if deck then "keyboard verdict" else "form Cancel") .. (if large then " without a tree" else "")
				check(what .. ": the list keeps the root", ask == read.root.id and (dialog.tree == nil) == large)
				local payload = { question = dialog.question, step = dialog.live.step, ask = ask }
				if deck then
					payload.at, payload.verdict = dialog.live.deck.at, "yes"
				else
					payload.cancel = true
				end
				local id = "900.b1.1"
				Actions.reset()
				local world = new_world()
				local ctx = make_ctx(world, { row(5, "waiting_input") })
				local replacement = table.clone(read)
				replacement.root = table.clone(read.root)
				replacement.root.id ..= "-next"
				world.dialogs[5] = replacement
				local acks = cycle(box({ answer_rec(id, payload) }), nil, ctx)
				check(what .. ": the replacement gets no event", ack_of(acks, id).status == "refused" and events(world) == "", events(world))

				Actions.reset()
				world.dialogs[5] = read
				acks = cycle(box({ answer_rec(id, payload) }), nil, ctx)
				check(what .. ": the original gets its event", ack_of(acks, id).status == "confirming"
					and events(world) == (if deck then "action yes" else "action cancel"), events(world))
				if not deck then
					read.fields[1].error = "Required"
					ctx.now += 1
					acks = tick(acks, ctx)
					check("Cancel: a change on the same form does not confirm it", ack_of(acks, id).status == "confirming")
					read.fields[1].error = nil
				end
				world.dialogs[5] = replacement
				ctx.now += 1
				acks = tick(acks, ctx)
				check(what .. ": an equal new ask confirms the event", ack_of(acks, id).status == "done" and count(world, "event") == 1)
			end
		end
	end

	local choice = form("start")
	local function target(changes)
		return { form = { ask = "v", tabs = { "" }, changes = changes }, question = "q", step = "question" }
	end
	local beta = { t = 1, j = 1, f = 0, kind = "one", multi = false, picks = { 2 }, off = {}, notes = {}, labels = { "Stable", "Beta" } }

	Actions.reset()
	local world = new_world()
	world.dialogs[5] = choice
	local ctx = make_ctx(world, { row(5, "waiting_input"), row(6) })
	local waited = 0
	ctx.waiting = function(_cx, pane)
		if pane == 5 then
			waited += 1
		end
	end
	local records = { answer_rec("900.b1.1", target({ beta })), rec("900.b1.2", "dismiss", { pane = 5, identity = identity(5, "waiting_input") }) }
	local acks = cycle(box(records), nil, ctx)
	local pick = "select v.body/g0/q0/f0/o1"
	check("form: the first step picks Beta; no ack yet, and the pane's later record waits",
		ack_of(acks, "900.b1.1") == nil and ack_of(acks, "900.b1.2") == nil and events(world) == pick and waited == 1, events(world))
	-- omp drew the changed pick, so the next event submits the card.
	local picked = form("start")
	picked.fields[1].items[1].picked, picked.fields[1].items[2].picked = false, true
	world.dialogs[5] = picked
	acks = cycle(box(records), acks, ctx)
	check("form: with the pick in place, Submit goes", ack_of(acks, "900.b1.1") == nil and events(world) == pick .. " | action submit", events(world))
	world.dialogs[5] = nil
	acks = cycle(box(records), acks, ctx)
	check("form: the form gone after Submit is done, and the pane's later record goes",
		ack_of(acks, "900.b1.1") ~= nil and ack_of(acks, "900.b1.1").status == "done" and ack_of(acks, "900.b1.2") ~= nil, show(ack_of(acks, "900.b1.1")))

	-- omp 19.2 drops a node event that does not name its surface (2026-11-26,
	-- "TSP: ignored malformed or unknown event"): each event names the
	-- surface the dialog was read from.
	Actions.reset()
	world = new_world()
	local surfaced = tree("start")
	surfaced.surface = { id = "s:1" }
	world.dialogs[5] = Ask.read(surfaced)
	ctx = make_ctx(world, { row(5, "waiting_input") })
	cycle(box({ answer_rec("900.b1.5", target({ beta })) }), nil, ctx)
	local named, sent = true, 0
	for _, call in world.calls do
		if call.verb == "event" then
			sent += 1
			named = named and call.ev.sf == "s:1"
		end
	end
	check("form: each event names the surface the dialog was read from", sent > 0 and named, tostring(sent))

	-- A card's folded summary can match an explicit edit without exposing
	-- the full value. Applying that edit needs the same ask on the next read.
	local function folded_text(): Ask.Read
		local sample_card = json.decode(cards.long)
		sample_card.surface = { id = "s:1" }
		return assert(Ask.read(sample_card))
	end
	local function opened_text(text: string): Ask.Read
		local read = folded_text()
		local fields = read.fields :: { Ask.Field }
		fields[2].fold, fields[2].editor = nil, "v.input"
		fields[2].value, fields[2].text = text, text
		fields[3].fold, fields[3].open_act = "v.body/g2", "open:2"
		return read
	end
	local form_text = {
		form = { ask = "v", tabs = { "" }, changes = {
			{ t = 1, j = 2, f = 1, kind = "text", text = "line one line two" },
		} },
	}
	Actions.reset()
	world = new_world()
	world.dialogs[5] = folded_text()
	ctx = make_ctx(world, { row(5, "waiting_input") })
	local applying = { answer_rec("900.b1.6", form_text) }
	acks = cycle(box(applying), nil, ctx)
	check("form: the exact replacement opens its folded field in the original ask", events(world) == "action open:1", events(world))
	local next_ask = opened_text("line one line two")
	next_ask.root.id, next_ask.buttons.submit = "w", "w.actions/submit"
	world.dialogs[5] = next_ask
	acks = cycle(box(applying), acks, ctx)
	local replaced = ack_of(acks, "900.b1.6")
	check("form: after the user cancels ask A, no field step or Submit reaches ask B",
		replaced ~= nil and replaced.status == "refused" and events(world) == "action open:1", events(world))

	Actions.reset()
	world = new_world()
	world.dialogs[5] = next_ask
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box(applying), nil, ctx)
	local stale = ack_of(acks, "900.b1.6")
	check("form: a queued answer for an old ask sends nothing on its first read",
		stale ~= nil and stale.status == "refused" and events(world) == "", events(world))

	Actions.reset()
	world = new_world()
	world.dialogs[5] = folded_text()
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box(applying), nil, ctx)
	world.dialogs[5] = opened_text("line one\nline two")
	acks = cycle(box(applying), acks, ctx)
	world.dialogs[5] = opened_text("line one line two")
	world.event_fail_at = 3
	acks = cycle(box(applying), acks, ctx)
	local refused_submit = ack_of(acks, "900.b1.6")
	check("form: a rejected Submit restores the field that was open before applying the edit",
		refused_submit ~= nil and refused_submit.status == "failed" and events(world) == "action open:1 | edit nil | action submit | action open:2",
		events(world))

	Actions.reset()
	world = new_world()
	world.dialogs[5] = folded_text()
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box(applying), nil, ctx)
	world.dialogs[5] = opened_text("line one\nline two")
	acks = cycle(box(applying), acks, ctx)
	world.dialogs[5] = opened_text("line one line two")
	acks = cycle(box(applying), acks, ctx)
	local invalid = opened_text("line one line two")
	local invalid_fields = invalid.fields :: { Ask.Field }
	invalid_fields[2].error = "Too long"
	world.dialogs[5] = invalid
	acks = cycle(box(applying), acks, ctx)
	local validation = ack_of(acks, "900.b1.6")
	check("form: after Submit reaches omp, its validation field keeps focus",
		validation ~= nil and validation.status == "refused" and validation.inline == true
			and events(world) == "action open:1 | edit nil | action submit", events(world))

	Actions.reset()
	world = new_world()
	world.dialogs[5] = folded_text()
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box(applying), nil, ctx)
	world.dialogs[5] = opened_text("line one\nline two")
	acks = cycle(box(applying), acks, ctx)
	local user_opened = folded_text()
	local user_fields = user_opened.fields :: { Ask.Field }
	user_fields[1].fold = nil
	local folded_choice = user_fields[3]
	folded_choice.fold, folded_choice.open_act = "v.body/g2", "open:2"
	world.dialogs[5] = user_opened
	world.event_fail_at = 3
	acks = cycle(box(applying), acks, ctx)
	check("form: a rejected Submit leaves the user's newer focus alone",
		events(world) == "action open:1 | edit nil | action submit", events(world))

	Actions.reset()
	world = new_world()
	world.dialogs[5] = folded_text()
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box(applying), nil, ctx)
	world.dialogs[5] = opened_text("line one\nline two")
	cycle(box({}), acks, ctx)
	check("form: cancelling the pending action restores its focus on the same ask only",
		events(world) == "action open:1 | action open:2", events(world))

	-- omp's errors after Submit refuse it, with each field's.
	Actions.reset()
	world = new_world()
	world.dialogs[5] = form("more")
	ctx = make_ctx(world, { row(5, "waiting_input") })
	local plain = { answer_rec("900.b1.3", target({})) }
	acks = cycle(box(plain), nil, ctx)
	world.dialogs[5] = form("error")
	acks = cycle(box(plain), acks, ctx)
	check("form: omp's errors after Submit refuse it, marked as shown on the card (no notice repeats them)", ack_of(acks, "900.b1.3") ~= nil and ack_of(acks, "900.b1.3").status == "refused"
		and ack_of(acks, "900.b1.3").detail == "First: Required" and ack_of(acks, "900.b1.3").inline == true, show(ack_of(acks, "900.b1.3")))

	-- The transcript and its last card are separate surface reads. Neither
	-- failure means omp closed the card. The next frame can still refuse it.
	-- A minimized console found after a failed read is no proof either.
	for _, failure in { "main", "minimized console", "missing card", "broken card", "timeout", "closed" } do
		Actions.reset()
		world = new_world()
		world.dialogs[5] = form("more")
		ctx = make_ctx(world, { row(5, "waiting_input") })
		acks = cycle(box(plain), nil, ctx)
		local recovered = false
		ctx.verbs.dialog = function()
			return Ask.read_pane(function(opts)
				if opts.root == "main" then
					if not recovered and (failure == "main" or failure == "minimized console") then error("no frame") end
					if recovered and failure == "closed" then return { main = { id = "main", c = {} } } end
					return { main = { id = "main", c = { { id = "v", p = { role = "omp.ask.card" } } } } }
				elseif opts.root == "v" then
					if recovered then return tree("error") end
					if failure == "broken card" then return { main = { id = "v", k = "col", p = { role = "omp.ask.card" } } } end
				elseif opts.root == "dock" and failure == "minimized console" then
					return { main = { id = "dock", k = "col", c = {
						{ id = "job", k = "row", p = { role = "omp.hud.job", status = "running", actions = { click = "console.show=c1" } }, c = {
							{ id = "job/name", k = "text", p = { role = "omp.hud.job.name", title = "make" } },
						} },
					} } }
				end
				return nil
			end)
		end
		ctx.now = NOW + Actions.FORM_S - 1
		acks = cycle(box(plain), acks, ctx)
		check("form: unreadable " .. failure .. " is no receipt", ack_of(acks, "900.b1.3") == nil
			and count(world, "seen") == 0 and events(world) == "action submit", show(acks))
		recovered = failure ~= "timeout"
		ctx.now = NOW + Actions.FORM_S
		acks = cycle(box(plain), acks, ctx)
		local final = ack_of(acks, "900.b1.3")
		-- The next pass reads the stored ack and lets the form go.
		acks = cycle(box(plain), acks, ctx)
		check("form: " .. failure .. " settles once without a second Submit",
			final ~= nil and not Actions.forming(900) and events(world) == "action submit"
				and (if failure == "closed" then final.status == "done" and count(world, "seen") == 1
					elseif failure == "timeout" then final.status == "refused" and not final.inline and count(world, "seen") == 0
					else final.status == "refused" and final.inline == true and final.detail == "First: Required" and count(world, "seen") == 0),
			show(final))
	end

	-- An active Submit still belongs to the original wait and must not run
	-- after the moved block has stopped looking for its window's answer.
	for _, cause in { "new wait", "new session", "late", "new block" } do
		Actions.reset()
		world = new_world()
		world.dialogs[5] = choice
		local waiting = row(5, "waiting_input")
		ctx = make_ctx(world, { waiting })
		local record = answer_rec("900.b1.7", target({ beta }))
		record.window = ctx.window
		if cause == "late" then record.at = NOW - C.TIME.list_stale_s + 1 end
		local outbox = box({ record })
		acks = cycle(outbox, nil, ctx)
		world.dialogs[5] = picked
		if cause == "new wait" then waiting.since += 1
		elseif cause == "new session" then world.fresh[5] = row(5, "waiting_input", nil, { session = 88 })
		elseif cause == "new block" then outbox.gen = "b2"
		else ctx.now += 1 end
		acks = Actions.handle(nil, outbox, acks, ctx, true)
		local final = ack_of(acks, record.id)
		acks = Actions.handle(nil, outbox, acks, ctx, true)
		check("form: no Submit on " .. cause, events(world) == pick and not Actions.forming(900)
			and (if cause == "new block" then final == nil else final ~= nil and final.status == "refused"), show(acks))
	end

	-- A pane that never moves: refused after FORM_S, with why.
	Actions.reset()
	world = new_world()
	world.dialogs[5] = choice
	ctx = make_ctx(world, { row(5, "waiting_input") })
	local stuck = { answer_rec("900.b1.4", target({ beta })) }
	acks = cycle(box(stuck), nil, ctx)
	ctx.now = NOW + Actions.FORM_S + 1
	acks = cycle(box(stuck), acks, ctx)
	check("form: a pane that never takes the answers refuses them after FORM_S, with the notice to say so", ack_of(acks, "900.b1.4") ~= nil and ack_of(acks, "900.b1.4").status == "refused"
		and ack_of(acks, "900.b1.4").detail == "omp did not take the answers in time" and ack_of(acks, "900.b1.4").inline == nil, show(ack_of(acks, "900.b1.4")))

	-- An agent that no longer asks: nothing goes.
	Actions.reset()
	world = new_world()
	world.dialogs[5] = choice
	ctx = make_ctx(world, { row(5, "working") })
	acks = cycle(box({ answer_rec("900.b1.5", target({ beta }), "working") }), nil, ctx)
	check("form: an agent that asks nothing refuses it, and nothing went", ack_of(acks, "900.b1.5") ~= nil and ack_of(acks, "900.b1.5").status == "refused"
		and count(world, "event") == 0, show(ack_of(acks, "900.b1.5")))

	-- A note's text sent before omp's note step opened (user, 2026-11-13:
	-- "not sent: the agent changed"): it waits, then goes into the note.
	local question = Ask.dialog(choice).question
	local note_rec = answer_rec("900.b1.6", { question = question, step = "note", text = "on arm" })
	Actions.reset()
	world = new_world()
	world.dialogs[5] = choice
	ctx = make_ctx(world, { row(5, "waiting_input") })
	acks = cycle(box({ note_rec }), nil, ctx)
	check("note: its text waits while omp's note has not opened", ack_of(acks, "900.b1.6") == nil and count(world, "event") == 0)
	world.dialogs[5] = form("note")
	acks = cycle(box({ note_rec }), acks, ctx)
	check("note: once omp's note opens, the text goes in and saves", ack_of(acks, "900.b1.6") ~= nil and ack_of(acks, "900.b1.6").status == "confirming"
		and events(world) == "edit nil | action save-note", events(world))

end

-- Start (the new-agent sheet, a project card's line on the send): omp in a
-- new tab of the directory, its first message through `ask` at once, moved
-- into the project's session; never `cx.agents:start`, which shows the new
-- tab. A refused message closes the new pane; a typed `~/…` is under the home
-- folder, and a path that is not full opens nothing.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	ctx.home = "/Users/e"
	local toasts = {}
	ctx.toast = function(_cx, text, detail)
		table.insert(toasts, { text = text, detail = detail })
	end
	local acks = cycle(box({ rec("900.b1.1", "start", { payload = { cwd = CWD, prompt = "build the importer" } }) }), nil, ctx)
	local ack = ack_of(acks, "900.b1.1")
	check("start: done with the new pane", ack.status == "done" and ack.detail == "7001", show(ack))
	check("start: opens omp in the directory, with no session file", count(world, "open") == 1 and last_call(world, "open").cwd == CWD and last_call(world, "open").file == nil)
	check("start: absent options stay absent", last_call(world, "open").options == nil)
	check("start: the first message goes to the new pane at once", count(world, "ask") == 1 and last_call(world, "ask").pane == 7001 and last_call(world, "ask").text == "build the importer")
	check("start: moved into the project's session", count(world, "project") == 1 and last_call(world, "project").pane == 7001 and last_call(world, "project").cwd == CWD and count(world, "move") == 0)
	check("start: no toast and nothing closed when it works", #toasts == 0 and count(world, "stop") == 0)
	acks = cycle(box({ rec("900.b1.1", "start", { payload = { cwd = CWD, prompt = "build the importer" } }) }), acks, ctx)
	check("start: the same record never opens twice", count(world, "open") == 1 and count(world, "ask") == 1)

	-- A typed directory as Tern's own start took it.
	acks = cycle(box({ rec("900.b1.4", "start", { payload = { cwd = "~/x y", prompt = "go" } }) }), acks, ctx)
	check("start: a typed ~/ directory is under the home folder, and goes to its project's session", last_call(world, "open").cwd == "/Users/e/x y" and ack_of(acks, "900.b1.4").status == "done" and count(world, "project") == 2 and last_call(world, "project").cwd == "/Users/e/x y")
	acks = cycle(box({ rec("900.b1.5", "start", { payload = { cwd = "~", prompt = "go" } }) }), acks, ctx)
	check("start: a typed ~ is the home folder", last_call(world, "open").cwd == "/Users/e")
	acks = cycle(box({ rec("900.b1.6", "start", { payload = { cwd = CWD .. "//", prompt = "go" } }) }), acks, ctx)
	check("start: a trailing slash goes, so the project's session still takes it", last_call(world, "open").cwd == CWD and count(world, "project") == 4 and last_call(world, "project").cwd == CWD)

	local opened = count(world, "open")
	for i, payload in {
		{ cwd = CWD },
		{ prompt = "go" },
		{ cwd = CWD, prompt = " \n " },
		{ cwd = "", prompt = "go" },
	} do
		local id = "900.b1." .. tostring(10 + i)
		acks = cycle(box({ rec(id, "start", { payload = payload }) }), acks, ctx)
		check("start: a bad payload (" .. tostring(i) .. ") fails with no call", ack_of(acks, id).status == "failed" and count(world, "open") == opened and #toasts == 0, show(ack_of(acks, id)))
	end
	for i, typed in { "work/x", "./x", "~user/x" } do
		local id = "900.b1." .. tostring(20 + i)
		acks = cycle(box({ rec(id, "start", { payload = { cwd = typed, prompt = "go" } }) }), acks, ctx)
		check(
			"start: a typed directory that is not a full path (" .. typed .. ") opens nothing and the ack says why (no window toast: the roster says it)",
			ack_of(acks, id).status == "failed" and ack_of(acks, id).detail == "not a full path: " .. typed and count(world, "open") == opened and #toasts == 0,
			show(ack_of(acks, id))
		)
	end
	ctx.home = nil
	acks = cycle(box({ rec("900.b1.30", "start", { payload = { cwd = "~/x", prompt = "go" } }) }), acks, ctx)
	check("start: with no home folder, ~/ is not a full path", ack_of(acks, "900.b1.30").status == "failed" and count(world, "open") == opened)
	ctx.home = "/Users/e"
	local before = #toasts

	world.ask_error = "native omp does not support prompt send"
	acks = cycle(box({ rec("900.b1.2", "start", { payload = { cwd = CWD, prompt = "go" } }) }), acks, ctx)
	local refused = ack_of(acks, "900.b1.2")
	check("start: a refused first message closes the new pane, so no agent runs without it", count(world, "stop", 7001) == 1 and count(world, "project") == 4)
	check(
		"start: a refused first message gives failed with the cause, and no window toast",
		refused.status == "failed" and refused.detail == "native omp does not support prompt send" and #toasts == before
	)
	world.ask_error = nil

	local asked = count(world, "ask")
	world.open_error = "no such directory: " .. CWD
	acks = cycle(box({ rec("900.b1.3", "start", { payload = { cwd = CWD, prompt = "go" } }) }), acks, ctx)
	check(
		"start: a failing open gives failed with the cause, no window toast, and asks nothing",
		ack_of(acks, "900.b1.3").status == "failed" and ack_of(acks, "900.b1.3").detail == "no such directory: " .. CWD and #toasts == before and count(world, "ask") == asked
	)
	check("start: a failed open moves nothing", count(world, "project") == 4)
end

-- A first command may never start a model turn. Wait for the new pane's
-- composer, not a pending `ask`, and never replay a lost completion.
for _, text in { "!echo hello", "$ print(1)", "/model" } do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local pane, id = world.start_pane, "900.b1.1"
	world.messages[pane] = {}
	local outbox = box({ rec(id, "start", { payload = { cwd = CWD, prompt = text } }) })
	local pending = cycle(outbox, nil, ctx)
	ctx.now += 1
	pending = cycle(outbox, pending, ctx)
	check("first command waits without ask: " .. text, count(world, "ask") == 0 and count(world, "steer") == 0 and ack_of(pending, id).status == "making", show(pending))
	world.composer = { [pane] = "" }
	local sent = cycle(outbox, pending, ctx)
	local replay = cycle(outbox, pending, ctx)
	check("first command goes once without a turn: " .. text, ack_of(sent, id).status == "done" and ack_of(replay, id).status == "done"
		and count(world, "open") == 1 and count(world, "steer", pane) == 1 and last_call(world, "steer").text == text and count(world, "ask") == 0, show(world.calls))
	Actions.reset()
	local reloaded = cycle(outbox, pending, make_ctx(world, nil, "g2"))
	check("first command: a reload after submission cannot replay " .. text, ack_of(reloaded, id).unknown and count(world, "open") == 1 and count(world, "steer") == 1 and count(world, "ask") == 0, show(reloaded))
end

-- A folder created in stages must also give the command to the composer,
-- never to `ask` or a second tab.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local id = "900.b1.1"
	local outbox = box({ rec(id, "start", { payload = { cwd = CWD, prompt = "!pwd", make = { git = true } } }) })
	local acks = cycle(outbox, nil, ctx)
	world.init_done(true)
	acks = cycle(outbox, acks, ctx)
	world.messages[world.start_pane], world.composer = {}, { [world.start_pane] = "" }
	acks = cycle(outbox, acks, ctx)
	check("first command after git init goes once in the opened tab", ack_of(acks, id).status == "done"
		and count(world, "open") == 1 and count(world, "steer", world.start_pane) == 1 and count(world, "ask") == 0, show(world.calls))
end

-- A new agent's first message, in omp's receipts: `back` (omp refused it,
-- as with no key for its model) gives one toast; `taken` ends the watch
-- quietly. Until the new omp is listed with its session there is nothing to
-- read, and the watch runs out quietly after START_WATCH_S.
do
	local function started(world, ctx)
		ctx.toast = function(_cx, text, detail)
			table.insert(world.toasts, { text = text, detail = detail })
		end
		world.toasts = {}
		cycle(box({ rec("900.b1.1", "start", { payload = { cwd = CWD, prompt = "build the importer" } }) }), nil, ctx)
		check("watch: a start is watched", Actions.watching())
	end

	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5), row(6), row(7001) })
	started(world, ctx)
	ctx.now = NOW + 1
	Actions.watch_starts(nil, ctx)
	check("watch: a held first message waits", #world.toasts == 0 and Actions.watching())
	settle(world, 7001, "back")
	Actions.watch_starts(nil, ctx)
	check("watch: omp's refusal is one toast", #world.toasts == 1 and world.toasts[1].text == "The new agent did not take its first message"
		and world.toasts[1].detail == "The text is back in omp's field." and not Actions.watching(), show(world.toasts))

	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5), row(6), row(7001) })
	started(world, ctx)
	settle(world, 7001, "taken")
	ctx.now = NOW + 1
	Actions.watch_starts(nil, ctx)
	check("watch: the message omp took ends the watch", #world.toasts == 0 and not Actions.watching())

	Actions.reset()
	world = new_world()
	ctx = make_ctx(world)
	started(world, ctx)
	ctx.now = NOW + 3
	Actions.watch_starts(nil, ctx)
	check("watch: an omp not listed yet is waited for", #world.toasts == 0 and Actions.watching())
	ctx.now = NOW + Actions.START_WATCH_S + 1
	Actions.watch_starts(nil, ctx)
	check("watch: it ends after START_WATCH_S", #world.toasts == 0 and not Actions.watching())

	-- Two lost at one look go on the clipboard together, oldest first.
	Actions.reset()
	world = new_world()
	world.unreceipted = true
	ctx = make_ctx(world)
	local joined = {}
	ctx.copy = function(_cx, text) table.insert(joined, text) end
	started(world, ctx)
	world.fill_ready = false
	Actions.restore_fills({ ["7009"] = { text = "for the old session", at = NOW - Actions.START_WATCH_S - 5 } })
	world.held, world.held_error = "failed", "omp needs updating"
	Actions.watch_starts(nil, ctx)
	check("watch: messages lost at one look share the clipboard", #joined == 1 and joined[1] == "for the old session\n\nbuild the importer" and #world.toasts == 2
		and world.toasts[2].detail == "omp needs updating. Your messages are on the clipboard.", show(world.toasts) .. show(joined))

	-- omp's receipt goes before Tern's row.
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5), row(6), row(7001) })
	joined = {}
	ctx.copy = function(_cx, text) table.insert(joined, text) end
	started(world, ctx)
	settle(world, 7001, "taken")
	world.held = "gone"
	ctx.now = NOW + 12
	Actions.watch_starts(nil, ctx)
	check("watch: a message omp took is not lost with its pane", #world.toasts == 0 and #joined == 0 and not Actions.watching(), show(world.toasts))

	-- Tern holds the message until omp is ready: an omp that ends first, or
	-- an undeliverable message, gives the text back.
	for _, case in {
		{ "it ends before it takes the message", { "pending", "gone" }, "It ended first. Your message is on the clipboard." },
		{ "an agent Tern listed ends after 2 s", { "pending", "gone" }, "It ended first. Your message is on the clipboard.", 2 },
		{ "Tern cannot deliver", { "failed" }, "omp needs updating. Your message is on the clipboard." },
		{ "Tern never lists it", { "gone", "gone" }, "It ended first. Your message is on the clipboard." },
		{ "it ends after it took the message", { "pending", "typed", "gone" }, nil },
		{ "Tern lists it late", { "gone", "pending", "typed" }, nil },
	} :: { any } do
		Actions.reset()
		world = new_world()
		world.unreceipted = true
		ctx = make_ctx(world)
		local copied = {}
		ctx.copy = function(_cx, text) table.insert(copied, text) end
		started(world, ctx)
		for i, what in case[2] do
			world.held, world.held_error = what, if what == "failed" then "omp needs updating" else nil
			ctx.now = NOW + (if i == #case[2] then case[4] or 12 else 1)
			Actions.watch_starts(nil, ctx)
		end
		local toast = world.toasts[1]
		if case[3] == nil then
			check("watch: no toast when " .. case[1], toast == nil and #copied == 0, show(world.toasts))
		else
			check("watch: the text comes back when " .. case[1], #world.toasts == 1 and toast.detail == case[3] and #copied == 1 and copied[1] == "build the importer" and not Actions.watching(), show(world.toasts))
		end
	end
end

do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local options = { worktree = true, model = "slow", thinking = "low" }
	local out = box({ rec("900.b1.1", "start", {
		payload = { cwd = CWD, prompt = "use these options", options = options },
	}) })
	local acks = cycle(out, nil, ctx)
	check("worktree: omp does not open before the check answers", ack_of(acks, "900.b1.1").status == "making" and count(world, "open") == 0 and last_call(world, "tree").cwd == CWD)
	acks = cycle(out, acks, ctx)
	check("worktree: an unanswered check asks once and opens nothing", count(world, "tree") == 1 and count(world, "open") == 0)
	world.tree_done(true, nil, nil)
	acks = cycle(out, acks, ctx)
	local opened = last_call(world, "open")
	check("start: forwards worktree, the role, and explicit thinking", show(opened.options) == show(options))
	check("start: options do not become a resume file", opened.file == nil and ack_of(acks, "900.b1.1").status == "done")
	acks = cycle(box({ rec("900.b1.2", "start", {
		payload = { cwd = CWD, prompt = "use omp defaults", options = { worktree = false, thinking = "auto" } },
	}) }), acks, ctx)
	opened = last_call(world, "open")
	-- Tern stops a pass that takes too long, in the call that opens the tab.
	local cut = box({ rec("900.b1.4", "start", { payload = { cwd = CWD, prompt = "go", options = options } }) })
	acks = cycle(cut, acks, ctx)
	world.tree_done(true, nil, nil)
	local real_open = ctx.verbs.open
	ctx.verbs.open = function() error("tern: process exceeded 50 ms") end
	check("cut: the pass is stopped", not pcall(cycle, cut, acks, ctx))
	ctx.verbs.open = real_open
	local opened_before = count(world, "open")
	acks = cycle(cut, acks, ctx)
	check("cut: the next pass does not open a second agent", ack_of(acks, "900.b1.4").status == "making" and count(world, "open") == opened_before)
	ctx.now += 11
	acks = cycle(cut, acks, ctx)
	ctx.now -= 11
	check("cut: the start ends with a cause, so the form takes its message back", ack_of(acks, "900.b1.4").status == "failed" and ack_of(acks, "900.b1.4").unknown == true
		and string.find(ack_of(acks, "900.b1.4").detail, "Look for the agent", 1, true) ~= nil and count(world, "open") == opened_before)
	-- The same stop in an ordinary start and in a resume, after the tab opened.
	for n, case in { { "start", { cwd = CWD, prompt = "go" }, "ask" }, { "resume", { cwd = CWD, file = "/s/a.jsonl" }, "to_project" } } do
		local id = "900.b1." .. (4 + n)
		local one = box({ rec(id, case[1], { payload = case[2] }) })
		local real = ctx.verbs[case[3]]
		ctx.verbs[case[3]] = function() error("tern: poll exceeded 50 ms") end
		opened_before = count(world, "open")
		check("cut " .. case[1] .. ": the pass is stopped", not pcall(cycle, one, acks, ctx))
		check("cut " .. case[1] .. ": its tab had opened", count(world, "open") == opened_before + 1)
		ctx.verbs[case[3]] = real
		acks = cycle(one, acks, ctx)
		check("cut " .. case[1] .. ": the next pass opens no second agent and waits", count(world, "open") == opened_before + 1 and ack_of(acks, id) == nil)
		ctx.now += 11
		acks = cycle(one, acks, ctx)
		check("cut " .. case[1] .. ": then it ends as not known", ack_of(acks, id).status == "failed" and ack_of(acks, id).unknown == true and count(world, "open") == opened_before + 1)
		ctx.now -= 11
		if case[1] == "resume" then
			-- Tern can pause the half for longer than a resume may wait.
			one = box({ rec("900.b1.7", "resume", { payload = case[2] }) })
			ctx.verbs[case[3]] = function() error("tern: poll exceeded 50 ms") end
			pcall(cycle, one, acks, ctx)
			ctx.verbs[case[3]] = real
			ctx.now += 60
			acks = cycle(one, acks, ctx)
			check("cut resume: a long pause does not call it too late", ack_of(acks, "900.b1.7").unknown == true, show(ack_of(acks, "900.b1.7")))
			ctx.now -= 60
		end
	end
	check("start: with no worktree asked nothing is checked", count(world, "tree") == 2)
	local refused = box({ rec("900.b1.3", "start", { payload = { cwd = CWD, prompt = "go", options = options } }) })
	acks = cycle(refused, acks, ctx)
	local before = count(world, "open")
	world.tree_done(false, "omp makes no worktree here: no commit yet", nil)
	acks = cycle(refused, acks, ctx)
	check("worktree: a folder that can have none fails the start with the cause and opens nothing", ack_of(acks, "900.b1.3").status == "failed"
		and ack_of(acks, "900.b1.3").detail == "omp makes no worktree here: no commit yet" and count(world, "open") == before)
	check("start: forwards defaults without inventing a model", opened.options.worktree == false and opened.options.thinking == "auto" and opened.options.model == nil)
end

-- Start in a new folder (a new project, a temp agent): the window makes the
-- folder first, runs git init when asked, and only then opens omp; a failure
-- at any step opens nothing and gives the message back.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	ctx.home = "/Users/e"
	local toasts, woken = {}, 0
	ctx.toast = function(_cx, text, detail)
		table.insert(toasts, { text = text, detail = detail })
	end
	ctx.wake = function(_cx)
		woken += 1
	end
	local function order(): string
		local names = {}
		for _, call in world.calls do
			table.insert(names, call.verb)
		end
		return table.concat(names, ",")
	end
	local DIR = "/Users/e/@dev/demo-app"
	-- No git: the folder is made and omp opens at once.
	local acks = cycle(box({ rec("900.b1.1", "start", { payload = { cwd = "~/@dev/demo-app", prompt = "go", make = { git = false } } }) }), nil, ctx)
	check("make: with no git the start is done in one pass, the folder made first", ack_of(acks, "900.b1.1").status == "done" and order() == "make,open,ask,project", order() .. " " .. show(ack_of(acks, "900.b1.1")))
	check("make: the folder is the expanded path", last_call(world, "make").cwd == DIR and last_call(world, "open").cwd == DIR)
	-- With git: the ack waits for the process.
	world.calls = {}
	acks = cycle(box({ rec("900.b1.2", "start", { payload = { cwd = "~/@dev/demo-app", prompt = "go", make = { git = true } } }) }), acks, ctx)
	check("make: with git the ack is `making`, nothing opened yet", ack_of(acks, "900.b1.2").status == "making" and order() == "make,init", order())
	acks = cycle(box({ rec("900.b1.2", "start", { payload = { cwd = "~/@dev/demo-app", prompt = "go", make = { git = true } } }) }), acks, ctx)
	check("make: another pass before git init ends changes nothing", ack_of(acks, "900.b1.2").status == "making" and order() == "make,init")
	world.init_done(true, nil, "fresh cx")
	check("make: the end of git init wakes the roster's actions", woken == 1)
	acks = cycle(box({ rec("900.b1.2", "start", { payload = { cwd = "~/@dev/demo-app", prompt = "go", make = { git = true } } }) }), acks, ctx)
	check("make: git init first, then omp opens in the folder, gets the message and goes to its project's session", ack_of(acks, "900.b1.2").status == "done" and ack_of(acks, "900.b1.2").detail == "7001" and order() == "make,init,open,ask,project", order() .. " " .. show(ack_of(acks, "900.b1.2")))
	check("make: git ran in the folder and omp opened in it with the options", last_call(world, "init").cwd == DIR and last_call(world, "open").cwd == DIR and last_call(world, "ask").text == "go")
	acks = cycle(box({ rec("900.b1.2", "start", { payload = { cwd = "~/@dev/demo-app", prompt = "go", make = { git = true } } }) }), acks, ctx)
	check("make: the same record never makes or opens twice", count(world, "make") == 1 and count(world, "open") == 1)
	check("make: no toast when it works", #toasts == 0)

	-- git init fails: the reason, nothing opened, no window toast.
	world.calls = {}
	acks = cycle(box({ rec("900.b1.3", "start", { payload = { cwd = DIR .. "3", prompt = "go", make = { git = true } } }) }), acks, ctx)
	world.init_done(false, "git init: fatal: bad", nil)
	check("make: a failed git init does not wake a roster without a cx", woken == 1)
	acks = cycle(box({ rec("900.b1.3", "start", { payload = { cwd = DIR .. "3", prompt = "go", make = { git = true } } }) }), acks, ctx)
	check("make: a failed git init fails the start with its reason and opens nothing", ack_of(acks, "900.b1.3").status == "failed" and ack_of(acks, "900.b1.3").detail == "git init: fatal: bad" and count(world, "open") == 0 and #toasts == 0, show(ack_of(acks, "900.b1.3")))

	-- The folder cannot be made (or exists with something in it): no git, no omp.
	world.calls = {}
	world.make_error = DIR .. "4 already exists and is not empty"
	acks = cycle(box({ rec("900.b1.4", "start", { payload = { cwd = DIR .. "4", prompt = "go", make = { git = true } } }) }), acks, ctx)
	check("make: a folder that cannot be made fails the start before git and omp", ack_of(acks, "900.b1.4").status == "failed" and ack_of(acks, "900.b1.4").detail == world.make_error and order() == "make" and #toasts == 0, order())
	world.make_error = nil

	-- git init does not start.
	world.calls = {}
	world.init_error = "cannot run /bin/sh: no"
	acks = cycle(box({ rec("900.b1.5", "start", { payload = { cwd = DIR .. "5", prompt = "go", make = { git = true } } }) }), acks, ctx)
	check("make: a git init that does not start fails the start", ack_of(acks, "900.b1.5").status == "failed" and ack_of(acks, "900.b1.5").detail == "cannot run /bin/sh: no" and count(world, "open") == 0)
	world.init_error = nil

	-- omp does not open after the folder was made: the start fails and says why.
	world.calls = {}
	world.open_error = "Tern did not open the tab"
	acks = cycle(box({ rec("900.b1.6", "start", { payload = { cwd = DIR .. "6", prompt = "go", make = { git = false } } }) }), acks, ctx)
	check("make: a failing open fails the start after the folder", ack_of(acks, "900.b1.6").status == "failed" and ack_of(acks, "900.b1.6").detail == "Tern did not open the tab" and order() == "make,open", order())
	world.open_error = nil

	-- A new project's own bundles: Kit writes them after git init, and only then
	-- omp opens, which reads them as it starts.
	local function kit_start(id: string, git: boolean, bundles: any): any
		return box({ rec(id, "start", { payload = { cwd = DIR .. id, prompt = "go", make = { git = git, bundles = bundles } } }) })
	end
	local two = { use = { "/kit/one", "/kit/two" }, stop = { "/kit/old" } }
	world.calls = {}
	acks = cycle(kit_start("900.b1.11", true, two), acks, ctx)
	world.init_done(true, nil, nil)
	acks = cycle(kit_start("900.b1.11", true, two), acks, ctx)
	check("kit: omp waits for the bundles", ack_of(acks, "900.b1.11").status == "making" and order() == "make,init,kit", order())
	local wrote = last_call(world, "kit")
	check("kit: all of them go to the project's folder in one write", wrote.cwd == DIR .. "900.b1.11"
		and table.concat(wrote.bundles.use, " ") == "/kit/one /kit/two" and table.concat(wrote.bundles.stop, " ") == "/kit/old")
	world.kit_done(true, nil, nil)
	acks = cycle(kit_start("900.b1.11", true, two), acks, ctx)
	check("kit: then omp opens, once", ack_of(acks, "900.b1.11").status == "done" and order() == "make,init,kit,open,ask,project", order())

	world.calls = {}
	local off = { stop = { "/kit/old" } } -- an empty list does not survive the store
	acks = cycle(kit_start("900.b1.12", false, off), acks, ctx)
	check("kit: without git, one that only takes a bundle off goes too", order() == "make,kit" and #last_call(world, "kit").bundles.use == 0, order())
	world.kit_done(false, "Kit did not add the bundles: This project cannot use this bundle", nil)
	acks = cycle(kit_start("900.b1.12", false, off), acks, ctx)
	check("kit: a refused write fails the start with its reason and opens nothing", ack_of(acks, "900.b1.12").status == "failed"
		and string.find(ack_of(acks, "900.b1.12").detail, "cannot use this bundle", 1, true) ~= nil and count(world, "open") == 0, show(ack_of(acks, "900.b1.12")))
	world.calls = {}
	acks = cycle(kit_start("900.b1.13", false, nil), acks, ctx)
	check("kit: a start without a choice writes nothing", ack_of(acks, "900.b1.13").status == "done" and count(world, "kit") == 0)
	acks = cycle(kit_start("900.b1.14", false, { use = { "kit/one" } }), acks, ctx)
	check("kit: a path that is not full makes nothing", ack_of(acks, "900.b1.14").status == "failed" and count(world, "make") == 1)

	-- A reload while Kit writes: the process goes on, so the message comes back only after it.
	for _, git in { true, false } do
		world.calls = {}
		local id = if git then "900.b1.15" else "900.b1.16"
		acks = cycle(kit_start(id, git, two), acks, ctx)
		if git then
			world.init_done(true, nil, nil)
			acks = cycle(kit_start(id, git, two), acks, ctx)
		end
		Actions.reset()
		local after = make_ctx(world, nil, "g2")
		after.home, after.now = "/Users/e", NOW + Actions.KIT_WAIT_S
		acks = cycle(kit_start(id, git, two), acks, after)
		check("kit: a reload keeps the start waiting while the write can still run", ack_of(acks, id).status == "making", show(ack_of(acks, id)))
		after.now += 1
		acks = cycle(kit_start(id, git, two), acks, after)
		check("kit: then it fails and opened nothing", ack_of(acks, id).status == "failed" and count(world, "kit") == 1 and count(world, "open") == 0, show(ack_of(acks, id)))
	end

	-- A reload while git init ran: the new half knows nothing of it.
	world.calls = {}
	acks = cycle(box({ rec("900.b1.7", "start", { payload = { cwd = DIR .. "7", prompt = "go", make = { git = true } } }) }), acks, ctx)
	check("make: waiting for git init", ack_of(acks, "900.b1.7").status == "making")
	Actions.reset()
	local reloaded = make_ctx(world, nil, "g2")
	reloaded.home = "/Users/e"
	local seen = {}
	reloaded.toast = function(_cx, text, detail)
		table.insert(seen, detail)
	end
	acks = cycle(box({ rec("900.b1.7", "start", { payload = { cwd = DIR .. "7", prompt = "go", make = { git = true } } }) }), acks, reloaded)
	check("make: a start that waited through a reload fails, so the sheet gets its message back", ack_of(acks, "900.b1.7").status == "failed" and string.find(ack_of(acks, "900.b1.7").detail, "reloaded", 1, true) ~= nil and #seen == 0 and count(world, "open") == 0, show(ack_of(acks, "900.b1.7")))

	-- The roster reloads and drops the waiting start: it no longer holds the
	-- record, so this half says it in one toast.
	world.calls = {}
	acks = cycle(box({ rec("900.b1.10", "start", { payload = { cwd = DIR .. "10", prompt = "go", make = { git = true } } }) }), acks, reloaded)
	check("make: waiting for git init again", ack_of(acks, "900.b1.10").status == "making")
	acks = cycle(box({}), acks, reloaded)
	local dropped = ack_of(acks, "900.b1.10")
	check("make: a start the roster dropped fails with one window toast, the roster having no record to say it", dropped ~= nil and dropped.status == "failed" and #seen == 1 and count(world, "open") == 0, show(dropped))

	-- A bad path never reaches the folder.
	world.calls = {}
	acks = cycle(box({ rec("900.b1.8", "start", { payload = { cwd = "relative/x", prompt = "go", make = { git = true } } }) }), acks, ctx)
	check("make: a path that is not full makes nothing", ack_of(acks, "900.b1.8").status == "failed" and #world.calls == 0)
	-- A plain start has no make.
	world.calls = {}
	acks = cycle(box({ rec("900.b1.9", "start", { payload = { cwd = CWD, prompt = "go" } }) }), acks, ctx)
	check("make: a start with no `make` makes nothing", count(world, "make") == 0 and count(world, "init") == 0 and ack_of(acks, "900.b1.9").status == "done")
end

-- A temp start: the window makes a new folder with a process (the payload's
-- cwd is only what the form shows) and omp opens in the folder it names; a
-- sandbox's guard and `make_folder` never run for it.
do
	Actions.reset()
	local world = new_world()
	world.guarded = true
	local ctx = make_ctx(world)
	ctx.home = "/Users/e"
	local toasts = {}
	ctx.toast = function(_cx, text, detail)
		table.insert(toasts, detail)
	end
	ctx.wake = function() end
	local function order(): string
		local names = {}
		for _, call in world.calls do
			table.insert(names, call.verb)
		end
		return table.concat(names, ",")
	end
	local function temp_record(id: string, stamp: any)
		return rec(id, "start", { payload = { cwd = "$TMPDIR/omp-scratch/" .. tostring(stamp), prompt = "go", make = { git = false, temp = stamp } } })
	end
	local MADE = "/var/folders/xy/T/omp-scratch/1109-142507-p7-1.Ab12Cd"
	local acks = cycle(box({ temp_record("900.b1.1", "1109-142507-p7-1") }), nil, ctx)
	check("temp: the window starts the folder's process with the stamp, nothing else yet", ack_of(acks, "900.b1.1").status == "making" and order() == "temp" and last_call(world, "temp").stamp == "1109-142507-p7-1", order())
	world.temp_done(true, nil, nil, MADE)
	acks = cycle(box({ temp_record("900.b1.1", "1109-142507-p7-1") }), acks, ctx)
	check("temp: omp opens in the folder the process made, never the form's", ack_of(acks, "900.b1.1").status == "done" and order() == "temp,open,ask" and last_call(world, "open").cwd == MADE, order() .. " " .. show(ack_of(acks, "900.b1.1")))
	check("temp: no guard and no make_folder", count(world, "guard") == 0 and count(world, "make") == 0)

	-- The process refuses (a folder that is not the user's own): nothing opens.
	world.calls = {}
	acks = cycle(box({ temp_record("900.b1.2", "1109-142508-p7-2") }), acks, ctx)
	world.temp_done(false, "temp folder: /tmp/omp-scratch-501 is not this user's own folder", nil, nil)
	acks = cycle(box({ temp_record("900.b1.2", "1109-142508-p7-2") }), acks, ctx)
	check("temp: a refused folder fails the start with its reason and opens nothing", ack_of(acks, "900.b1.2").status == "failed" and string.find(ack_of(acks, "900.b1.2").detail, "not this user's own", 1, true) ~= nil and count(world, "open") == 0, show(ack_of(acks, "900.b1.2")))
	-- A process that says it worked but names no full path: nothing opens.
	world.calls = {}
	acks = cycle(box({ temp_record("900.b1.3", "1109-142509-p7-3") }), acks, ctx)
	world.temp_done(true, nil, nil, "relative/x")
	acks = cycle(box({ temp_record("900.b1.3", "1109-142509-p7-3") }), acks, ctx)
	check("temp: no full path, no start", ack_of(acks, "900.b1.3").status == "failed" and count(world, "open") == 0)
	-- A stamp that is no plain name never reaches the process.
	world.calls = {}
	acks = cycle(box({ temp_record("900.b1.4", "../../etc") }), acks, ctx)
	check("temp: a stamp with a slash or dots is refused before any process", ack_of(acks, "900.b1.4").status == "failed" and #world.calls == 0, order())
end

-- A start that waits for git init stays tied to its record, its ack and its session.
do
	local function new_ctx(world, gen)
		local ctx = make_ctx(world, nil, gen)
		ctx.home = "/Users/e"
		ctx.toast = function() end
		return ctx
	end
	local DIR = "/Users/e/@dev/wait-app"
	local function start_record(id: string)
		return rec(id, "start", { payload = { cwd = "~/@dev/wait-app", prompt = "go", make = { git = true } } })
	end

	-- A record the block dropped (a roster-only reload: the new block holds
	-- reply records only) never opens omp, even when git init ends later.
	Actions.reset()
	local world = new_world()
	local ctx = new_ctx(world)
	local acks = cycle(box({ start_record("900.b1.1") }), nil, ctx)
	check("wait: making", ack_of(acks, "900.b1.1").status == "making")
	local empty = { schema = C.SCHEMA, block = 1, gen = "b2", records = {} }
	world.init_done(true, nil, nil)
	acks = cycle(empty, acks, ctx)
	check("wait: a start whose record the block dropped fails and never opens omp", ack_of(acks, "900.b1.1").status == "failed" and count(world, "open") == 0 and count(world, "ask") == 0, show(ack_of(acks, "900.b1.1")))
	-- Another block generation's outbox has none of this generation's records.
	Actions.reset()
	world = new_world()
	ctx = new_ctx(world)
	acks = cycle(box({ start_record("900.b1.2") }), nil, ctx)
	local other_gen = box({ rec("900.b2.1", "start", { payload = { cwd = CWD, prompt = "again" } }) })
	other_gen.gen = "b2"
	for _, record in other_gen.records do
		record.gen = "b2"
	end
	world.init_done(true, nil, nil)
	acks = cycle(other_gen, acks, ctx)
	check("wait: the new block generation's own start does not carry the old one", ack_of(acks, "900.b1.2").status == "failed" and count(world, "open") == 1 and last_call(world, "open").cwd == CWD, show(ack_of(acks, "900.b1.2")))

	-- A lost write: the ack the pass made never reached the key; the same
	-- record's next pass replays it, it does not fail a start that runs.
	Actions.reset()
	world = new_world()
	ctx = new_ctx(world)
	local outbox = box({ start_record("900.b1.3") })
	local before = cycle(outbox, nil, ctx)
	world.init_done(true, nil, nil)
	local after = cycle(outbox, before, ctx)
	check("replay: the start opened omp once", ack_of(after, "900.b1.3").status == "done" and count(world, "open") == 1)
	-- `after` is lost: the key still holds `before`.
	local again = cycle(outbox, before, ctx)
	check("replay: a lost write replays the done ack, not a reload failure, and opens nothing twice", ack_of(again, "900.b1.3").status == "done" and ack_of(again, "900.b1.3").detail == "7001" and count(world, "open") == 1 and count(world, "ask") == 1, show(ack_of(again, "900.b1.3")))
	-- A failure replays too.
	Actions.reset()
	world = new_world()
	ctx = new_ctx(world)
	outbox = box({ start_record("900.b1.4") })
	before = cycle(outbox, nil, ctx)
	world.init_done(false, "git init: fatal", nil)
	after = cycle(outbox, before, ctx)
	again = cycle(outbox, before, ctx)
	check("replay: a failed start replays its own reason", ack_of(after, "900.b1.4").status == "failed" and ack_of(again, "900.b1.4").detail == "git init: fatal", show(ack_of(again, "900.b1.4")))
	-- Once the block consumed it (the record left the outbox) nothing is kept.
	local consumed = cycle({ schema = C.SCHEMA, block = 1, gen = "b1", records = {} }, after, ctx)
	check("replay: the ack goes with its record", ack_of(consumed, "900.b1.4") == nil)

	-- Rosters: `making` holds the starts of every roster, `handle` sees one roster's records.
	Actions.reset()
	world = new_world()
	ctx = new_ctx(world)
	local a_box = box({ start_record("900.b1.20") })
	local a_before = cycle(a_box, nil, ctx)
	world.init_done(true, nil, nil)
	local a_done = cycle(a_box, a_before, ctx)
	local waiting_ctx = new_ctx(world)
	local a_wait_box = box({ start_record("900.b1.21") })
	local a_waiting = cycle(a_wait_box, nil, waiting_ctx)
	local b_ctx = new_ctx(world)
	b_ctx.roster_pane = 901
	local b_box = { schema = C.SCHEMA, block = 1, gen = "b1", records = {} }
	local b_acks = cycle(b_box, nil, b_ctx)
	check("rosters: roster B's pass leaves roster A's waiting start alone", ack_of(a_waiting, "900.b1.21").status == "making" and ack_of(b_acks, "900.b1.21") == nil)
	local a_again = cycle(a_wait_box, a_waiting, waiting_ctx)
	check("rosters: and A's waiting start still waits (it is not called dropped)", ack_of(a_again, "900.b1.21").status == "making")
	world.init_done(true, nil, nil)
	local a_end = cycle(a_wait_box, a_again, waiting_ctx)
	check("rosters: A's start opens omp when git ends, after B's passes", ack_of(a_end, "900.b1.21").status == "done" and count(world, "open") == 2, show(ack_of(a_end, "900.b1.21")))
	cycle(b_box, nil, b_ctx)
	local replay = cycle(a_wait_box, a_waiting, waiting_ctx)
	check("rosters: and B's passes leave A's finished ack to replay after a lost write", ack_of(replay, "900.b1.21").status == "done" and count(world, "open") == 2, show(ack_of(replay, "900.b1.21")))
	local own = cycle({ schema = C.SCHEMA, block = 1, gen = "b1", records = {} }, a_end, waiting_ctx)
	check("rosters: A's own pass without the record forgets it", ack_of(own, "900.b1.21") == nil)

	-- The session: a new project's agent goes to its project's session, also
	-- when you switch from session 3 to 5 while git runs.
	Actions.reset()
	world = new_world()
	world.session = 3
	ctx = new_ctx(world)
	outbox = box({ start_record("900.b1.5") })
	acks = cycle(outbox, nil, ctx)
	world.session = 5
	world.init_done(true, nil, nil)
	acks = cycle(outbox, acks, ctx)
	check("session: a new project's agent goes to its project's session", ack_of(acks, "900.b1.5").status == "done" and count(world, "move") == 0 and count(world, "project") == 1 and last_call(world, "project").cwd == DIR, show(ack_of(acks, "900.b1.5")))
	-- A temp agent belongs to no project: it goes back to the session its
	-- start came from when you switched away while its folder was made.
	local TEMP = "/var/folders/xy/T/omp-scratch/1205-101500-p7-1.Ab12Cd"
	local function temp_start(id: string)
		return box({ rec(id, "start", { payload = { cwd = "$TMPDIR/omp-scratch/1205-101500-p7-1", prompt = "go", make = { git = false, temp = "1205-101500-p7-1" } } }) })
	end
	Actions.reset()
	world = new_world()
	world.session = 3
	ctx = new_ctx(world)
	outbox = temp_start("900.b1.6")
	acks = cycle(outbox, nil, ctx)
	world.session = 5
	world.temp_done(true, nil, nil, TEMP)
	acks = cycle(outbox, acks, ctx)
	check("session: a temp agent goes back to the session the start came from", ack_of(acks, "900.b1.6").status == "done" and count(world, "move") == 1 and last_call(world, "move").session == 3 and count(world, "project") == 0, show(ack_of(acks, "900.b1.6")))
	Actions.reset()
	world = new_world()
	world.session = 3
	ctx = new_ctx(world)
	outbox = temp_start("900.b1.7")
	acks = cycle(outbox, nil, ctx)
	world.temp_done(true, nil, nil, TEMP)
	acks = cycle(outbox, acks, ctx)
	check("session: a temp agent still in the session it came from: no move", ack_of(acks, "900.b1.7").status == "done" and count(world, "move") == 0 and count(world, "project") == 0)
	-- A start with no git has nothing to wait for and goes to its project's session at once.
	Actions.reset()
	world = new_world()
	world.session = 3
	ctx = new_ctx(world)
	acks = cycle(box({ rec("900.b1.8", "start", { payload = { cwd = DIR, prompt = "go", make = { git = false } } }) }), nil, ctx)
	check("session: a start with no git goes to its project's session", ack_of(acks, "900.b1.8").status == "done" and count(world, "move") == 0 and count(world, "project") == 1)

	-- A sandbox's guard runs before anything is made.
	Actions.reset()
	world = new_world()
	world.guarded = true
	ctx = new_ctx(world)
	outbox = box({ start_record("900.b1.9") })
	acks = cycle(outbox, nil, ctx)
	check("guard: the check runs first and nothing is made yet", ack_of(acks, "900.b1.9").status == "making" and count(world, "guard") == 1 and count(world, "make") == 0 and count(world, "init") == 0)
	world.guard_done(true, nil, nil)
	acks = cycle(outbox, acks, ctx)
	check("guard: once it passes the folder is made and git init starts", ack_of(acks, "900.b1.9").status == "making" and count(world, "make") == 1 and count(world, "init") == 1 and count(world, "open") == 0)
	world.init_done(true, nil, nil)
	acks = cycle(outbox, acks, ctx)
	check("guard: then omp opens", ack_of(acks, "900.b1.9").status == "done" and count(world, "open") == 1)
	world.calls = {}
	acks = cycle(box({ start_record("900.b1.10") }), acks, ctx)
	world.guard_done(false, "the fixture makes folders under its own roots only: x", nil)
	acks = cycle(box({ start_record("900.b1.10") }), acks, ctx)
	check("guard: a refusal makes nothing, runs no git, opens nothing", ack_of(acks, "900.b1.10").status == "failed" and count(world, "make") == 0 and count(world, "init") == 0 and count(world, "open") == 0, show(ack_of(acks, "900.b1.10")))
end

-- Resume (a project card's past session): omp on that session in a new tab of the
-- project's directory, moved as a started agent is; a failure is one toast.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local toasts = {}
	ctx.toast = function(_cx, text, detail)
		table.insert(toasts, { text = text, detail = detail })
	end
	local FILE = "/s/-work-ledger/2026-10-01T00-00-00-000Z_a b.jsonl"
	local acks = cycle(box({ rec("900.b1.1", "resume", { payload = { cwd = CWD, file = FILE } }) }), nil, ctx)
	local ack = ack_of(acks, "900.b1.1")
	check("resume: done with the new pane", ack.status == "done" and ack.detail == "7001", show(ack))
	check("resume: opens omp on that session file, in the directory", count(world, "open") == 1 and last_call(world, "open").cwd == CWD and last_call(world, "open").file == FILE)
	check("resume: forwards no start options", last_call(world, "open").options == nil)
	check("resume: moved into the project's session", count(world, "project") == 1 and last_call(world, "project").cwd == CWD)
	check("resume: no toast when it works", #toasts == 0)
	acks = cycle(box({ rec("900.b1.1", "resume", { payload = { cwd = CWD, file = FILE } }) }), acks, ctx)
	check("resume: the same record never opens twice", count(world, "open") == 1)

	for i, payload in {
		{ cwd = CWD },
		{ file = FILE },
		{ cwd = CWD, file = "relative.jsonl" },
		{ cwd = CWD, file = "/s/notes.txt" },
		{ cwd = CWD, file = "/s/a\nrm -rf x.jsonl" },
		{ cwd = "", file = FILE },
	} do
		local id = "900.b1." .. tostring(10 + i)
		acks = cycle(box({ rec(id, "resume", { payload = payload }) }), acks, ctx)
		check("resume: a bad payload (" .. tostring(i) .. ") fails with no call", ack_of(acks, id).status == "failed" and count(world, "open") == 1 and #toasts == 0, show(ack_of(acks, id)))
	end

	world.open_error = "no such directory"
	acks = cycle(box({ rec("900.b1.3", "resume", { payload = { cwd = CWD, file = FILE } }) }), acks, ctx)
	check(
		"resume: a failing open gives failed and one error toast with the cause",
		ack_of(acks, "900.b1.3").status == "failed" and ack_of(acks, "900.b1.3").detail == "no such directory" and #toasts == 1 and toasts[1].text == "Simul could not resume a session" and toasts[1].detail == "no such directory"
	)
	check("resume: a failed open moves nothing", count(world, "project") == 1)

	-- The new-agent form's message goes into the resumed omp's composer,
	-- unsent, once omp shows one; a blank message puts nothing there.
	Actions.reset()
	world.open_error, world.calls, world.fill_ready = nil, {}, false
	table.clear(toasts)
	acks = cycle(box({ rec("900.b1.30", "resume", { payload = { cwd = CWD, file = FILE, text = "and now the tests" } }) }), nil, ctx)
	check("resume text: the resume itself is done at once", ack_of(acks, "900.b1.30").status == "done" and Actions.watching(), show(ack_of(acks, "900.b1.30")))
	Actions.watch_starts(nil, ctx)
	check("resume text: waits while omp shows no composer", count(world, "fill") == 1 and Actions.watching() and #toasts == 0)
	world.fill_ready = true
	Actions.watch_starts(nil, ctx)
	check("resume text: goes in once, with the form's words, to the new pane", count(world, "fill") == 2 and last_call(world, "fill").text == "and now the tests" and last_call(world, "fill").pane == 7001 and not Actions.watching())
	check("resume text: is never sent", count(world, "ask") == 0 and count(world, "steer") == 0 and count(world, "follow_up") == 0)
	Actions.watch_starts(nil, ctx)
	check("resume text: goes in only once", count(world, "fill") == 2)
	acks = cycle(box({ rec("900.b1.31", "resume", { payload = { cwd = CWD, file = FILE, text = "  \n " } }) }), acks, ctx)
	check("resume text: a blank message waits for nothing", ack_of(acks, "900.b1.31").status == "done" and not Actions.watching())
	-- A message omp never takes goes on the clipboard whole (a long,
	-- multiline one too), and the toast says so; without a clipboard the
	-- toast shows it.
	local copied = {}
	ctx.copy = function(_cx, text) table.insert(copied, text) end
	local long = "first line\n\n" .. string.rep("lost words ", 60)
	world.fill_ready = false
	acks = cycle(box({ rec("900.b1.32", "resume", { payload = { cwd = CWD, file = FILE, text = long } }) }), acks, ctx)
	local started_at = ctx.now
	ctx.now = started_at + Actions.START_WATCH_S + 1
	Actions.watch_starts(nil, ctx)
	ctx.now = started_at
	check("resume text: an omp that never shows a composer puts the whole message on the clipboard", #copied == 1 and copied[1] == long and not Actions.watching(), show(copied))
	check("resume text: and a toast says where it is", #toasts == 1 and toasts[1].text == "Your message did not reach the resumed session" and toasts[1].detail == "omp showed no message field. Your message is on the clipboard.", show(toasts))
	-- One that waited as long as a record may, over a closed window, goes to
	-- the clipboard once and never into a composer that shows by then.
	table.clear(copied)
	table.clear(toasts)
	world.fill_ready = false
	acks = cycle(box({ rec("900.b1.35", "resume", { payload = { cwd = CWD, file = FILE, text = "days old" } }) }), acks, ctx)
	world.fill_ready = true
	local fills_before = count(world, "fill")
	ctx.now = started_at + C.TIME.action_expiry_s + 1
	Actions.watch_starts(nil, ctx)
	Actions.watch_starts(nil, ctx)
	ctx.now = started_at
	check("resume text: a message that waited too long is not put in the composer", count(world, "fill") == fills_before
		and #copied == 1 and copied[1] == "days old" and #toasts == 1 and toasts[1].detail == "It waited too long. Your message is on the clipboard."
		and not Actions.watching(), show({ copied, toasts }))
	ctx.copy = nil
	table.clear(toasts)
	world.fill_ready = false
	acks = cycle(box({ rec("900.b1.33", "resume", { payload = { cwd = CWD, file = FILE, text = "short words" } }) }), acks, ctx)
	ctx.now = started_at + Actions.START_WATCH_S + 1
	Actions.watch_starts(nil, ctx)
	ctx.now = started_at
	check("resume text: with no clipboard the toast shows the message", #toasts == 1 and toasts[1].detail == "short words", show(toasts))
	ctx.copy = function(_cx, text) table.insert(copied, text) end
	table.clear(toasts)
	world.open_error = "no such directory"
	acks = cycle(box({ rec("900.b1.34", "resume", { payload = { cwd = CWD, file = FILE, text = "keep me" } }) }), acks, ctx)
	check("resume text: a failed open puts the message on the clipboard and waits for nothing", ack_of(acks, "900.b1.34").status == "failed" and copied[2] == "keep me" and not Actions.watching()
		and toasts[1].detail == "no such directory. Your message is on the clipboard.", show(toasts))
	world.open_error, ctx.copy = nil, nil

	-- Two messages that run out in one look go to the clipboard together,
	-- oldest first; neither copy replaces the other.
	Actions.reset()
	copied = {}
	ctx.copy = function(_cx, text) table.insert(copied, text) end
	table.clear(toasts)
	world.fill_ready = false
	world.start_pane = 7001
	acks = cycle(box({ rec("900.b1.40", "resume", { payload = { cwd = CWD, file = FILE, text = "older words" } }) }), nil, ctx)
	world.start_pane = 7002
	ctx.now = started_at + 1
	acks = cycle(box({ rec("900.b1.41", "resume", { payload = { cwd = CWD, file = FILE, text = "newer words" } }) }), acks, ctx)
	ctx.now = started_at + Actions.START_WATCH_S + 5
	Actions.watch_starts(nil, ctx)
	ctx.now = started_at
	check("resume text: messages that run out together share one clipboard copy", #copied == 1 and copied[1] == "older words\n\nnewer words" and #toasts == 1
		and toasts[1].detail == "omp showed no message field. Your messages are on the clipboard.", show({ copied, toasts }))
	world.start_pane = 7001

	-- A reload keeps the waiting messages: `fills_saved` gives each change
	-- until `fills_kept` says it was written (a failed write is tried again),
	-- and `restore_fills` brings them back to wait for omp again.
	Actions.reset()
	check("resume text: nothing to keep at first", Actions.fills_saved() == nil)
	acks = cycle(box({ rec("900.b1.50", "resume", { payload = { cwd = CWD, file = FILE, text = "survive the reload" } }) }), nil, ctx)
	local saved = Actions.fills_saved()
	check("resume text: a waiting message is kept by pane, until it is written", saved ~= nil and saved["7001"] ~= nil and saved["7001"].text == "survive the reload" and Actions.fills_saved() ~= nil, show(saved))
	Actions.fills_kept()
	check("resume text: a written change is not given again", Actions.fills_saved() == nil)
	Actions.reset()
	Actions.restore_fills({ ["7001"] = saved and saved["7001"], bad = { text = "x", at = 1 }, ["7002"] = { text = 3 } })
	check("resume text: a reload brings back only good entries", Actions.watching())
	world.fill_ready, world.calls = true, {}
	Actions.watch_starts(nil, ctx)
	check("resume text: and the message reaches omp after the reload, without a second resume", count(world, "fill") == 1 and last_call(world, "fill").pane == 7001 and last_call(world, "fill").text == "survive the reload" and count(world, "open") == 0 and not Actions.watching())
	local cleared = Actions.fills_saved()
	check("resume text: the delivered message leaves the kept list", cleared ~= nil and next(cleared) == nil)
	ctx.copy = nil
	-- terminal: a shell tab in a folder, no first message, no move.
	local shells = new_world()
	local shell_ctx = make_ctx(shells)
	local shell_toasts = {}
	shell_ctx.toast = function(_cx, text, detail)
		table.insert(shell_toasts, { text = text, detail = detail })
	end
	local sacks = cycle(box({ rec("900.b1.1", "terminal", { payload = { cwd = CWD } }) }), nil, shell_ctx)
	check("terminal: done with the new pane, a shell in that directory", ack_of(sacks, "900.b1.1").status == "done" and count(shells, "shell") == 1 and last_call(shells, "shell").cwd == CWD, show(ack_of(sacks, "900.b1.1")))
	check("terminal: opens no omp and moves nothing", count(shells, "open") == 0 and count(shells, "move") == 0 and count(shells, "project") == 0)
	for i, payload in { {}, { cwd = "" }, { cwd = "relative" }, { cwd = "/a\nb" } } do
		local id = "900.b1." .. tostring(10 + i)
		sacks = cycle(box({ rec(id, "terminal", { payload = payload }) }), sacks, shell_ctx)
		check("terminal: a bad payload (" .. tostring(i) .. ") fails with no call", ack_of(sacks, id).status == "failed" and count(shells, "shell") == 1 and #shell_toasts == 0, show(ack_of(sacks, id)))
	end
	-- git: Tern's git block for a folder, beside the agent's pane when named.
	local gacks = cycle(box({ rec("900.b1.20", "git", { payload = { cwd = CWD } }), rec("900.b1.21", "git", { payload = { cwd = CWD, pane = 7 } }) }), nil, shell_ctx)
	check("git: done, a folder alone opens with nothing beside it", ack_of(gacks, "900.b1.20").status == "done" and count(shells, "git") == 2)
	check("git: an agent's pane goes with its folder", last_call(shells, "git").pane == 7 and last_call(shells, "git").cwd == CWD and ack_of(gacks, "900.b1.21").status == "done")
	for i, payload in { {}, { cwd = "relative" }, { cwd = "/a\nb" } } do
		local id = "900.b1." .. tostring(30 + i)
		gacks = cycle(box({ rec(id, "git", { payload = payload }) }), gacks, shell_ctx)
		check("git: a bad payload (" .. tostring(i) .. ") fails with no call", ack_of(gacks, id).status == "failed" and count(shells, "git") == 2 and #shell_toasts == 0)
	end
	shells.git_error = "this window has no git block"
	gacks = cycle(box({ rec("900.b1.40", "git", { payload = { cwd = CWD } }) }), gacks, shell_ctx)
	check("git: a failing open gives failed and one error toast with the cause", ack_of(gacks, "900.b1.40").status == "failed" and #shell_toasts == 1 and shell_toasts[1].text == "Simul could not open the git block" and shell_toasts[1].detail == "this window has no git block")
	-- files: Tern's Files pane for the agent's pane, which comes forward and
	-- takes the focus first.
	local facks = cycle(box({ rec("900.b1.50", "files", { payload = { pane = 9 } }) }), nil, shell_ctx)
	check("files: done, the agent's pane is focused", ack_of(facks, "900.b1.50").status == "done" and count(shells, "files") == 1 and last_call(shells, "files").pane == 9)
	for i, payload in { {}, { pane = "7" } } do
		local id = "900.b1." .. tostring(53 + i)
		facks = cycle(box({ rec(id, "files", { payload = payload }) }), facks, shell_ctx)
		check("files: a bad payload (" .. tostring(i) .. ") fails with no call", ack_of(facks, id).status == "failed" and count(shells, "files") == 1 and #shell_toasts == 1)
	end
	shells.files_error = "no pane 9 in this window"
	facks = cycle(box({ rec("900.b1.60", "files", { payload = { pane = 9 } }) }), facks, shell_ctx)
	check("files: a failing show gives failed and one error toast with the cause", ack_of(facks, "900.b1.60").status == "failed" and #shell_toasts == 2 and shell_toasts[2].text == "Simul could not show the Files pane" and shell_toasts[2].detail == "no pane 9 in this window")
end

-- Full text: the last assistant message, cut at the limit.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("q"), assistant("first answer"), user("q2"), assistant("the **final** answer"), user("q3") }
	local ctx = make_ctx(world)
	local acks = cycle(box({ rec("900.b1.1", "text", { pane = 5 }) }), nil, ctx)
	local ack = ack_of(acks, "900.b1.1")
	check("text: done with the last assistant message", ack.status == "done" and ack.text == "the **final** answer", show(ack))
	check("text: one transcript read of the receipt window", count(world, "transcript") == 1 and last_call(world, "transcript").last == C.TIME.receipt_last)

	acks = cycle(box({ rec("900.b1.2", "text", { pane = 7 }), rec("900.b1.3", "text", { pane = 8 }) }), nil, ctx)
	check("text: a failed read gives failed unavailable", ack_of(acks, "900.b1.2").status == "failed" and ack_of(acks, "900.b1.2").detail == "unavailable", show(ack_of(acks, "900.b1.2")))
	world.messages[8] = { user("only a question") }
	acks = cycle(box({ rec("900.b1.6", "text", { pane = 8 }) }), acks, ctx)
	check("text: no assistant message gives failed unavailable", ack_of(acks, "900.b1.6").status == "failed" and ack_of(acks, "900.b1.6").detail == "unavailable")

	world.messages[9] = { assistant(string.rep("x", C.LIMIT.full_text + 10)) }
	acks = cycle(box({ rec("900.b1.4", "text", { pane = 9 }) }), nil, ctx)
	ack = ack_of(acks, "900.b1.4")
	check("text: cut at the full-text limit", ack.status == "done" and #ack.text == C.LIMIT.full_text and ack.detail == "cut", tostring(#(ack.text or "")))

	world.messages[9] = { assistant(string.rep("€", 21850)) }
	acks = cycle(box({ rec("900.b1.5", "text", { pane = 9 }) }), nil, ctx)
	ack = ack_of(acks, "900.b1.5")
	check("text: the cut is by bytes and ends on a character boundary", #ack.text <= C.LIMIT.full_text and #ack.text > C.LIMIT.full_text - 3 and utf8.len(ack.text) == #ack.text // 3 and ack.detail == "cut", tostring(#(ack.text or "")))

	world.messages[9] = { assistant(string.rep("é", C.LIMIT.full_text // 2)) }
	acks = cycle(box({ rec("900.b1.7", "text", { pane = 9 }) }), nil, ctx)
	ack = ack_of(acks, "900.b1.7")
	check("text: a text of exactly the limit in bytes is not cut", #ack.text == C.LIMIT.full_text and ack.detail == nil)

	-- omp's resume notice is its own words, written as an empty assistant
	-- message after a session whose process exited; the turn's text stands.
	world.messages[9] = { user("q"), assistant("the real answer"), assistant("Previous OMP process exited before completing the turn.") }
	acks = cycle(box({ rec("900.b1.8", "text", { pane = 9 }) }), nil, ctx)
	ack = ack_of(acks, "900.b1.8")
	check("text: omp's resume notice is not the answer, the message before it is", ack.status == "done" and ack.text == "the real answer", show(ack))

	local usage = "2h4m · 54K tok · $0.64 this turn"
	world.messages[9] = { user("q"), assistant("I'll check."), assistant("**Verified.**\n" .. usage) }
	acks = cycle(box({ rec("900.b1.9", "text", { pane = 9 }) }), nil, ctx)
	ack = ack_of(acks, "900.b1.9")
	check("text: the final reply keeps its Markdown but not omp's usage footer", ack.status == "done" and ack.text == "**Verified.**", show(ack))

	world.messages[9] = { user("q"), assistant("I'll check."), assistant(usage) }
	acks = cycle(box({ rec("900.b1.10", "text", { pane = 9 }) }), nil, ctx)
	ack = ack_of(acks, "900.b1.10")
	check("text: a turn with only a usage footer has no final reply", ack.status == "done" and ack.text == "", show(ack))

	world.messages[9] = { user("q"), assistant("We used 54K tok this turn.\n54K tok this turn") }
	acks = cycle(box({ rec("900.b1.11", "text", { pane = 9 }) }), nil, ctx)
	ack = ack_of(acks, "900.b1.11")
	check("text: a footer can omit time and cost without hiding prose about usage", ack.status == "done" and ack.text == "We used 54K tok this turn.", show(ack))
end

-- Other acts call their callback and ack done or failed.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local acks = cycle(box({
		rec("900.b1.2", "dismiss", { pane = 6 }),
		rec("900.b1.3", "unpark", { pane = 5 }),
		rec("900.b1.4", "restart", { payload = { targets = { { pane = 5, identity = identity(5) }, { pane = 6, identity = identity(6) } } } }),
		rec("900.b1.5", "settings", { payload = { name = "sound", value = false, base = "b", change = { remove = 2 } } }),
	}), nil, ctx)
	local all_done = true
	for id = 2, 5 do
		all_done = all_done and ack_of(acks, "900.b1." .. id).status == "done"
	end
	check("acts: every act acks done", all_done, show(acks))
	check("acts: dismiss and unpark get their pane", last_call(world, "dismiss").pane == 6 and last_call(world, "unpark").pane == 5)
	check("acts: restart gets the frozen targets", #last_call(world, "restart").targets == 2 and last_call(world, "restart").targets[2].pane == 6)
	check("acts: settings get name and a false value", last_call(world, "settings").name == "sound" and last_call(world, "settings").value == false and last_call(world, "settings").base == "b")
	check("acts: settings get the row a save removed", last_call(world, "settings").change.remove == 2)

	ctx.unpark_ok = false
	ctx.raise = "unknown setting"
	acks = cycle(box({
		rec("900.b1.7", "unpark", { pane = 5 }),
		rec("900.b1.8", "settings", { payload = { name = "nope", value = 1 } }),
		rec("900.b1.9", "consumed", { pane = 5 }),
		rec("900.b1.10", "dismiss"),
	}), acks, ctx)
	check("acts: a false unpark gives failed", ack_of(acks, "900.b1.7").status == "failed")
	check("acts: a raising callback gives failed with its message", ack_of(acks, "900.b1.8").status == "failed" and string.find(ack_of(acks, "900.b1.8").detail, "unknown setting", 1, true) ~= nil, show(ack_of(acks, "900.b1.8")))
	check("acts: an act this side does not run is refused", ack_of(acks, "900.b1.9").status == "refused")
	check("acts: a dismiss without a pane fails", ack_of(acks, "900.b1.10").status == "failed")

	-- A crew snooze carries its group; a wake the dismissal it judged.
	acks = cycle(box({
		rec("900.b1.12", "dismiss", { pane = 6, payload = { mode = "crew-snooze", alert = "10", group = "g1", panes = { 6, 7 } } }),
	}), acks, ctx)
	local snoozed = last_call(world, "dismiss")
	check("acts: a crew snooze gives its group and members", snoozed.mode == "crew-snooze" and snoozed.group ~= nil and snoozed.group.id == "g1" and #snoozed.group.panes == 2, show(snoozed))
	acks = cycle(box({
		rec("900.b1.13", "dismiss", { pane = 6, payload = { mode = "wake", group = "", at = 1234 } }),
	}), acks, ctx)
	local woke = last_call(world, "dismiss")
	check("acts: a wake gives the dismissal it judged", woke.mode == "wake" and woke.at == 1234 and woke.group ~= nil and woke.group.id == "", show(woke))

	-- A dismissal or snooze names the spell its card showed; an older roster's
	-- names none.
	acks = cycle(box({
		rec("900.b1.16", "dismiss", { pane = 6, payload = { mode = "snooze", since = 77, state = "idle", request = 80 } }),
	}), acks, ctx)
	local named = last_call(world, "dismiss")
	check("acts: a snooze gives the spell its card showed", named.card ~= nil and named.card.since == 77 and named.card.state == "idle" and named.card.request == 80, show(named))
	acks = cycle(box({ rec("900.b1.17", "dismiss", { pane = 6 }) }), acks, ctx)
	check("acts: a dismissal without one names none", last_call(world, "dismiss").card == nil)

	-- A read (0.388.0) names the card's spell; one without it marks nothing.
	acks = cycle(box({
		rec("900.b1.14", "read", { pane = 6, payload = { at = 4321, state = "idle" } }),
		rec("900.b1.15", "read", { pane = 5 }),
	}), acks, ctx)
	local read = last_call(world, "read")
	check("acts: a read gives its pane and the spell it names", ack_of(acks, "900.b1.14").status == "done" and read.pane == 6 and read.at == 4321 and read.state == "idle", show(read))
	check("acts: a read without a spell fails and marks nothing", ack_of(acks, "900.b1.15").status == "failed" and count(world, "read", 5) == 0)
	acks = cycle(box({ rec("900.b1.16", "read", { pane = 7, payload = { at = 4321, state = "idle" } }) }), acks, ctx)
	check("acts: a read the window has no spell for fails", ack_of(acks, "900.b1.16").status == "failed")
	check("acts: a finished turn's read names no request", read.request == nil)
	acks = cycle(box({ rec("900.b1.17", "read", { pane = 6, payload = { at = 4321, state = "working", request = 4400.25 } }) }), acks, ctx)
	local asked = last_call(world, "read")
	check("acts: a mid-turn card's read names its request", ack_of(acks, "900.b1.17").status == "done" and asked.request == 4400.25, show(asked))
end

-- Only admission expires with the other roster's wait. Accepted work can
-- still get a receipt after that, even if a KV write has to be repaired.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local first, late = send_rec("900.b1.1", 5, "in time"), send_rec("900.b1.2", 5, "too late")
	first.window, late.window = ctx.window, ctx.window
	ctx.now = NOW + C.TIME.list_stale_s
	local acks = tick(cycle(box({ first }), nil, ctx), ctx)
	check("remote: a send at the deadline can still queue", ack_of(acks, first.id).status == "queued" and count(world, "ask") == 1)
	ctx.now += 1
	local close = rec("900.b1.3", "close", { pane = 6, window = ctx.window, identity = identity(6) })
	acks = cycle(box({ first, late, close }), nil, ctx)
	check("remote: a late request never sends or closes", ack_of(acks, late.id).status == "refused" and ack_of(acks, close.id).status == "refused"
		and count(world, "ask") == 1 and count(world, "stop") == 0, show(acks))
	settle(world, 5, "taken", "message")
	acks = tick(acks, ctx)
	check("remote: an accepted send still confirms", ack_of(acks, first.id).status == "sent" and count(world, "ask") == 1, show(acks))
	-- No dispatch followed the failed first write. Repairing it after the
	-- roster's deadline must not type the still-pending text.
	Actions.reset()
	ctx.now = NOW
	Actions.handle(nil, box({ late }), nil, ctx)
	ctx.now += C.TIME.list_stale_s + 1
	acks = cycle(box({ late }), nil, ctx)
	check("remote: a failed admission write cannot cause a late send", ack_of(acks, late.id).status == "refused"
		and count(world, "ask") == 1, show(acks))
end

-- Expiry, other generations and other schemas.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local acks = cycle(box({
		rec("900.b1.1", "interrupt", { pane = 5, identity = identity(5), at = NOW - C.TIME.action_expiry_s - 1 }),
		rec("900.b1.2", "close", { pane = 6, identity = identity(6), at = NOW - C.TIME.action_expiry_s }),
	}), nil, ctx)
	check("expiry: an old record is refused as expired", ack_of(acks, "900.b1.1").status == "refused" and ack_of(acks, "900.b1.1").detail == "expired", show(ack_of(acks, "900.b1.1")))
	check("expiry: an expired record has no effect", count(world, "interrupt", 5) == 0)
	check("expiry: a record at the limit still runs", ack_of(acks, "900.b1.2").status == "done" and count(world, "stop", 6) == 1)

	Actions.reset()
	world = new_world()
	ctx = make_ctx(world)
	acks = cycle(box({
		rec("900.b0.1", "interrupt", { gen = "b0", pane = 5, identity = identity(5) }),
		rec("900.b1.2", "interrupt", { pane = 6, identity = identity(6) }),
	}), nil, ctx)
	check("gen: a record of another block generation is ignored", ack_of(acks, "900.b0.1") == nil and count(world, "interrupt", 5) == 0)
	check("gen: the current generation's record runs", ack_of(acks, "900.b1.2").status == "done")

	Actions.reset()
	world = new_world()
	ctx = make_ctx(world)
	acks = cycle(box({ rec("900.b1.1", "interrupt", { pane = 5, identity = identity(5) }) }, "b1", 1), nil, ctx)
	check("schema: an outbox of another schema is ignored", final_count(acks) == 0 and #world.calls == 0)
	local result, changed = Actions.handle(nil, nil, nil, ctx)
	check("handle: no outbox and no acks gives empty acks, unchanged", final_count(result) == 0 and changed == false)
end

-- A consumed ack goes; a pending dispatch stays whatever the outbox says.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("a") }
	local ctx = make_ctx(world)
	local outbox = box({
		rec("900.b1.1", "dismiss", { pane = 5 }),
		rec("900.b1.2", "settings", { payload = { name = "sound", value = false } }),
		send_rec("900.b1.3", 5, "hello"),
	})
	local acks = cycle(outbox, nil, ctx)
	check("consumed: three acks while the records are in the outbox", final_count(acks) == 3)
	acks = cycle(box({ outbox.records[2], outbox.records[3] }), acks, ctx)
	check("consumed: the final ack leaves with its record", ack_of(acks, "900.b1.1") == nil and ack_of(acks, "900.b1.2") ~= nil)
	acks = cycle(box({}), acks, ctx)
	check("consumed: the final ack of a removed record goes too", ack_of(acks, "900.b1.2") == nil)
	check("consumed: a queued dispatch stays without its record", ack_of(acks, "900.b1.3") ~= nil and ack_of(acks, "900.b1.3").status == "queued")
	settle(world, 5, "taken")
	ctx.now = NOW + 1
	acks = tick(acks, ctx)
	check("consumed: the dispatch still confirms", ack_of(acks, "900.b1.3").status == "sent")
	acks = cycle(box({}), acks, ctx)
	check("consumed: and goes once it is final and its record is gone", ack_of(acks, "900.b1.3") == nil)
	local result, changed = Actions.handle(nil, box({}), roundtrip(acks), ctx)
	check("handle: nothing to do reports unchanged", changed == false and final_count(result) == 0)
end

-- Budgets: a full ack key makes new records wait; a pending dispatch stays.
do
	local function done_ack(id_detail: string?)
		return { status = "done", gen = "g1", at = NOW, detail = id_detail }
	end

	-- Records.
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("a") }
	local ctx = make_ctx(world)
	local acks = cycle(box({ send_rec("900.b1.0", 5, "hello") }), nil, ctx)
	local records = {}
	local held = { schema = C.SCHEMA, window = "main", gen = "g1", acks = roundtrip(acks.acks) }
	for i = 1, C.LIMIT.ack_records - 1 do
		held.acks["900.b1.f" .. i] = done_ack(nil)
		table.insert(records, rec("900.b1.f" .. i, "settings", { payload = { name = "sound", value = false } }))
	end
	table.insert(records, rec("900.b1.new", "interrupt", { pane = 6, identity = identity(6) }))
	local full = cycle(box(records), held, ctx)
	check("budget: a full ack count leaves the new record unhandled", ack_of(full, "900.b1.new") == nil and count(world, "interrupt") == 0)
	check("budget: a full ack count keeps the pending dispatch", ack_of(full, "900.b1.0") ~= nil and ack_of(full, "900.b1.0").status == "queued")
	check("budget: a full ack count keeps every final ack", final_count(full) == C.LIMIT.ack_records)
	table.remove(records, 1)
	local freed = cycle(box(records), full, ctx)
	check("budget: room again, the waiting record is handled", ack_of(freed, "900.b1.new") ~= nil and ack_of(freed, "900.b1.new").status == "done" and count(world, "interrupt") == 1)

	-- Bytes.
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("a") }
	ctx = make_ctx(world)
	acks = cycle(box({ send_rec("900.b1.0", 5, "hello") }), nil, ctx)
	held = { schema = C.SCHEMA, window = "main", gen = "g1", acks = roundtrip(acks.acks) }
	records = {}
	local big = string.rep("x", 7000)
	for i = 1, 5 do
		held.acks["900.b1.f" .. i] = done_ack(big)
		table.insert(records, rec("900.b1.f" .. i, "settings", { payload = { name = "sound", value = false } }))
	end
	table.insert(records, rec("900.b1.new", "interrupt", { pane = 6, identity = identity(6) }))
	full = cycle(box(records), held, ctx)
	check("budget: full ack bytes leave the new record unhandled", ack_of(full, "900.b1.new") == nil and count(world, "interrupt") == 0)
	check("budget: full ack bytes keep the pending dispatch", ack_of(full, "900.b1.0").status == "queued")
	table.remove(records, 1)
	table.remove(records, 1)
	freed = cycle(box(records), full, ctx)
	check("budget: room again, the record is handled", ack_of(freed, "900.b1.new") ~= nil and ack_of(freed, "900.b1.new").status == "done")

	-- One full text on top of the budget, never two.
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("q"), assistant(string.rep("y", C.LIMIT.full_text)) }
	world.messages[6] = { assistant("second text") }
	ctx = make_ctx(world)
	held = { schema = C.SCHEMA, window = "main", gen = "g1", acks = {} }
	for i = 1, 3 do
		held.acks["900.b1.f" .. i] = done_ack(string.rep("z", 6000))
	end
	records = {}
	for i = 1, 3 do
		table.insert(records, rec("900.b1.f" .. i, "settings", { payload = { name = "sound", value = false } }))
	end
	table.insert(records, rec("900.b1.t1", "text", { pane = 5 }))
	table.insert(records, rec("900.b1.t2", "text", { pane = 6 }))
	local texts = cycle(box(records), held, ctx)
	check("budget: one full text fits on top of a nearly full key", ack_of(texts, "900.b1.t1") ~= nil and #ack_of(texts, "900.b1.t1").text == C.LIMIT.full_text)
	check("budget: a second full text waits for the first to be consumed", ack_of(texts, "900.b1.t2") == nil)
	table.remove(records, 4)
	local second = cycle(box(records), texts, ctx)
	check("budget: once the first text is consumed the second is answered", ack_of(second, "900.b1.t1") == nil and ack_of(second, "900.b1.t2") ~= nil and ack_of(second, "900.b1.t2").text == "second text")
end

-- A fresh read of the agent right before ask, interrupt, stop and each restart
-- target; a refusal or a failed read stops the call.
do
	-- The index of the last call of `verb` (a clear of Tern's alert may follow it).
	local function last_index(world, verb: string): number
		for i = #world.calls, 1, -1 do
			if world.calls[i].verb == verb then
				return i
			end
		end
		return 0
	end

	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("a") }
	local ctx = make_ctx(world)
	cycle(box({ send_rec("900.b1.1", 5, "hello") }), nil, ctx)
	local n = last_index(world, "ask")
	check("fresh: the read comes right before the ask", n > 1 and world.calls[n - 1].verb == "agent" and world.calls[n - 1].pane == 5)

	local cases = {
		{ "working now", row(5, "working", 200), "the agent is working" },
		{ "waiting_input now", row(5, "waiting_input", 200), "answer in its pane" },
		{ "exited now", row(5, "exited", 200), "the agent has exited" },
		{ "parked now", row(5, "parked", 200), "the agent is parked" },
		{ "directory changed", row(5, "idle", 100, { cwd = "/work/other" }), "its directory changed" },
		{ "session changed", row(5, "idle", 100, { session = 99 }), "its session changed" },
		{ "read fails", false, "no answer" },
	}
	for _, case in cases do
		Actions.reset()
		world = new_world()
		world.messages[5] = { user("a") }
		ctx = make_ctx(world)
		local outbox = box({ send_rec("900.b1.1", 5, "hello") })
		local acks = roundtrip(Actions.handle(nil, roundtrip(outbox), nil, ctx))
		-- The agent changes between the dispatch record and the ask.
		world.fresh[5] = case[2]
		world.agent_error = "no answer"
		acks = roundtrip((Actions.dispatch(nil, acks, ctx)))
		local ack = ack_of(acks, "900.b1.1")
		check("fresh send: " .. case[1] .. " is not_sent", ack.status == "not_sent" and ack.detail == case[3] and ack.dispatch.state == "not_sent", show(ack))
		check("fresh send: " .. case[1] .. " never asks", count(world, "ask") == 0)
		local reads = #world.calls
		acks = tick(acks, ctx)
		acks = roundtrip((Actions.dispatch(nil, acks, ctx)))
		check("fresh send: " .. case[1] .. " stays final, nothing is called", #world.calls == reads and ack_of(acks, "900.b1.1").status == "not_sent")
	end

	local verbs = { { "interrupt", "interrupt" }, { "close", "stop" } }
	for _, pair in verbs do
		local act, verb = pair[1], pair[2]
		Actions.reset()
		world = new_world()
		ctx = make_ctx(world)
		local acks = cycle(box({ rec("900.b1.1", act, { pane = 5, identity = identity(5) }) }), nil, ctx)
		n = last_index(world, verb)
		check("fresh " .. act .. ": the read comes right before the call", ack_of(acks, "900.b1.1").status == "done" and n > 1 and world.calls[n - 1].verb == "agent" and world.calls[n - 1].pane == 5)
		-- A queued follow-up can start without a change of the working spell.
		-- Neither the spell nor the run has to start at the prompt's time.
		local prompt = NOW - 4.25
		for _, case in {
			{ "new prompt in the fresh feed", prompt, prompt, prompt + 0.5, "refused" },
			{ "new prompt in the list since confirmation", prompt, prompt + 0.5, nil, "refused" },
			{ "the same prompt in another run", prompt, prompt, prompt, "done" },
			{ "no feed on an older writer", prompt, prompt, nil, "done" },
			{ "an older record on the same turn", nil, prompt, prompt, "done" },
			{ "an older record before a follow-up", nil, prompt, prompt + 0.5, "refused" },
		} do
			Actions.reset()
			world = new_world()
			ctx = make_ctx(world, { row(5, "working", 100, { turn_started = case[3] }) })
			local reviewed = identity(5, "working", 100)
			reviewed.turn_started = case[2]
			if case[2] ~= nil then reviewed.omp_session = "s5" end
			if case[4] ~= nil then world.live_facts[5] = { turn_started = case[4], run_started = NOW - 1 } end
			acks = cycle(box({ rec("900.b1.1", act, { pane = 5, identity = reviewed }) }), nil, ctx)
			local calls = if case[5] == "done" then 1 else 0
			check("fresh " .. act .. ": " .. case[1], ack_of(acks, "900.b1.1").status == case[5]
				and count(world, verb) == calls and count(world, "seen") == (if act == "interrupt" then calls else 0))
		end
		Actions.reset()
		world = new_world()
		ctx = make_ctx(world, { row(5, "working", 100, { program = "codex" }) })
		acks = cycle(box({ rec("900.b1.1", act, { pane = 5, identity = identity(5, "working") }) }), nil, ctx)
		check("fresh " .. act .. ": another agent needs no omp feed", ack_of(acks, "900.b1.1").status == "done" and count(world, verb) == 1)
		local refusals = {
			{ "state changed", row(5, "working", 200), "its state changed" },
			{ "directory changed", row(5, "idle", 100, { cwd = "/work/other" }), "its directory changed" },
			{ "session changed", row(5, "idle", 100, { session = 99 }), "its session changed" },
			{ "read fails", false, "no answer" },
		}
		for _, case in refusals do
			Actions.reset()
			world = new_world()
			ctx = make_ctx(world)
			world.fresh[5] = case[2]
			world.agent_error = "no answer"
			acks = cycle(box({ rec("900.b1.1", act, { pane = 5, identity = identity(5) }) }), nil, ctx)
			check("fresh " .. act .. ": " .. case[1] .. " is refused", ack_of(acks, "900.b1.1").status == "refused" and ack_of(acks, "900.b1.1").detail == case[3], show(ack_of(acks, "900.b1.1")))
			check("fresh " .. act .. ": " .. case[1] .. " never calls the verb", count(world, verb) == 0)
		end
	end

	-- The state the identity names is the state the fresh read must show.
	Actions.reset()
	world = new_world()
	ctx = make_ctx(world, { row(5, "working", 100), row(6) })
	local acks = cycle(box({ rec("900.b1.1", "interrupt", { pane = 5, identity = identity(5, "working", 100) }) }), nil, ctx)
	check("fresh interrupt: a working agent that still works is interrupted", ack_of(acks, "900.b1.1").status == "done" and count(world, "interrupt", 5) == 1)
end

-- Restart: each frozen target is checked against the list and a fresh read; the
-- window's callback gets only those that match.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5), row(6), row(7), row(8) })
	world.fresh[6] = row(6, "working", 200)
	local targets = {
		{ pane = 5, identity = identity(5) },
		{ pane = 6, identity = identity(6) },
		{ pane = 7, identity = identity(7, "idle", 99) },
		{ pane = 9, identity = identity(9) },
		{ pane = 8 },
		"x",
	}
	local acks = cycle(box({ rec("900.b1.1", "restart", { payload = { targets = targets } }) }), nil, ctx)
	local ack = ack_of(acks, "900.b1.1")
	local call = last_call(world, "restart")
	check("restart: done, with the panes that restarted", ack.status == "done" and #ack.panes == 1 and ack.panes[1] == 5, show(ack))
	check("restart: the callback gets only the matching target", call ~= nil and #call.targets == 1 and call.targets[1].pane == 5 and call.targets[1].identity.since == 100, show(call))
	check("restart: each listed target is read fresh once", count(world, "agent", 5) == 1 and count(world, "agent", 6) == 1 and count(world, "agent", 7) == 0)

	world.fresh[5] = false
	world.agent_error = "no answer"
	acks = cycle(box({ rec("900.b1.2", "restart", { payload = { targets = { { pane = 5, identity = identity(5) } } } }) }), acks, ctx)
	check("restart: a failed read skips the target, and nothing left is refused", ack_of(acks, "900.b1.2").status == "refused" and count(world, "restart") == 1, show(ack_of(acks, "900.b1.2")))

	acks = cycle(box({ rec("900.b1.3", "restart", { payload = { targets = {} } }), rec("900.b1.4", "restart", { payload = { panes = { 5 } } }) }), acks, ctx)
	check("restart: no targets is failed", ack_of(acks, "900.b1.3").status == "failed" and ack_of(acks, "900.b1.4").status == "failed" and count(world, "restart") == 1)
end

-- One tap's restart (`idle`): the window gets the condition, so it reads the
-- agent once more before omp stops.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5) })
	local acks = cycle(box({ rec("900.b1.1", "restart", { payload = { targets = { { pane = 5, identity = identity(5) } }, idle = true } }) }), nil, ctx)
	local call = last_call(world, "restart")
	check("restart idle: the window gets the idle condition", ack_of(acks, "900.b1.1").status == "done" and call ~= nil and call.idle == true
		and call.reason == nil, show(call))
end

-- A move to another project: the whole session, or only the tab.
do
	local function go(rows, ident, payload, setup, id)
		Actions.reset()
		local world = new_world()
		local ctx = make_ctx(world, rows)
		ctx.session_move = function(_cx, pane, session, to, done)
			table.insert(world.calls, { verb = "session_move", pane = pane, session = session, to = to })
			world.move_done = done
			return true
		end
		if setup then setup(world, ctx) end
		local record = rec(id or "900.b1.1", "session-move", { pane = 5, identity = ident, payload = payload })
		return world, ctx, record, cycle(box({ record }), nil, ctx)
	end
	local to = { to = "/work/atlas", session = "s5" }
	local world, ctx, record, acks = go({ row(5) }, identity(5), to)
	local call = last_call(world, "session_move")
	check("session move: the window gets the session and the folder, and the ack waits for the end",
		call ~= nil and call.session == "s5" and call.to == "/work/atlas" and ack_of(acks, "900.b1.1").status == "making" and count(world, "project") == 0, show(acks))
	ctx.now += 100
	acks = cycle(box({ record }), acks, ctx)
	check("session move: it may take longer than a restart alone", ack_of(acks, "900.b1.1").status == "making", show(ack_of(acks, "900.b1.1")))
	world.move_done(false, "it moved, but did not restart: x", nil)
	acks = cycle(box({ record }), acks, ctx)
	check("session move: its end and reason reach the roster, once", ack_of(acks, "900.b1.1").status == "failed"
		and ack_of(acks, "900.b1.1").detail == "it moved, but did not restart: x" and count(world, "session_move") == 1, show(ack_of(acks, "900.b1.1")))

	for _, case in {
		{ "working", { row(5, "working") }, identity(5, "working") },
		{ "another spell", { row(5, "idle", 300) }, identity(5) },
		{ "another omp session", { row(5, "idle", 100, { omp_session = "s9" }) }, identity(5) },
		{ "background work", { row(5, "idle", 100, { stops = "1 job" }) }, identity(5) },
		{ "a turn that just began", { row(5) }, identity(5), function(w) w.fresh[5] = row(5, "working") end },
	} do
		local w, _, _, got = go(case[2], case[3], to, case[4])
		check("session move, " .. case[1] .. ": refused, and omp is left alone", ack_of(got, "900.b1.1").status == "refused" and count(w, "session_move") == 0, show(ack_of(got, "900.b1.1")))
	end

	world, _, _, acks = go({ row(5, "working") }, identity(5, "working"), nil)
	call = last_call(world, "project")
	check("session move, no folder: only the tab goes to its own project's session, while it works too",
		ack_of(acks, "900.b1.1").status == "done" and call ~= nil and call.cwd == CWD and count(world, "session_move") == 0, show(acks))
	world, ctx, record, acks = go({ row(5) }, identity(5), nil, function(w) w.hold_place = true end)
	check("session move, no folder: a tab that waits for its project is not done yet", ack_of(acks, "900.b1.1").status == "making", show(acks))
	world.placed(false, "you are in it")
	acks = cycle(box({ record }), acks, ctx)
	check("session move, no folder: a late refusal reaches the roster", ack_of(acks, "900.b1.1").status == "failed" and ack_of(acks, "900.b1.1").detail == "you are in it", show(acks))
	world, ctx, record, acks = go({ row(5) }, identity(5), to)
	ctx.gen = "g2"
	acks = cycle(box({ record }), acks, ctx)
	check("session move: after a reload of the window the roster says how to finish it", ack_of(acks, "900.b1.1").status == "failed"
		and string.find(ack_of(acks, "900.b1.1").detail, "type /reload", 1, true) ~= nil and count(world, "session_move") == 1, show(acks))
	world, _, _, acks = go({ row(5, "idle", 100, { sleep = "asleep" }) }, identity(5), nil)
	check("session move, no folder: a hibernated agent sleeps on", ack_of(acks, "900.b1.1").status == "done" and count(world, "wake") == 0 and count(world, "project") == 1, show(acks))
	-- Its own id: a wake under way outlives a reset.
	world, _, _, acks = go({ row(5, "idle", 100, { sleep = "asleep" }) }, identity(5), to, nil, "900.b1.77")
	check("session move: a hibernated agent wakes first", count(world, "wake") == 1 and count(world, "session_move") == 0, show(acks))
end

-- A KV rollback can leave a valid, nonempty outbox that predates a send.
-- Its repair must restore the result, not type a second steer.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "working"), row(6) })
	local older = rec("900.b1.1", "dismiss", { pane = 6 })
	local steer = send_rec("900.b1.2", 5, "steer once", identity(5, "working"))
	steer.payload.mode = "steer"
	local out = box({ older, steer })
	local acks = cycle(out, nil, ctx)
	settle(world, 5, "taken", "message")
	acks = tick(acks, ctx)
	acks = cycle(box({ older }), acks, ctx)
	check("rollback: only the old record still has an ack", ack_of(acks, older.id) ~= nil and ack_of(acks, steer.id) == nil)
	ctx.now += C.TIME.action_expiry_s
	acks = cycle(out, acks, ctx)
	check("rollback: the steer cannot replay even at the admission limit", count(world, "steer") == 1 and ack_of(acks, steer.id).status == "sent", show(acks))
	ctx.now += 1
	acks = cycle(box({ older }), acks, ctx)
	acks = cycle(out, acks, ctx)
	check("rollback: past the replay window the record expires", count(world, "steer") == 1 and ack_of(acks, steer.id).status == "refused", show(acks))
end

-- Never a second dispatch for a draft, whatever the key reads gave.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("a") }
	local ctx = make_ctx(world)
	local outbox = box({ send_rec("900.b1.1", 5, "hello") })
	local acks = cycle(outbox, nil, ctx)
	check("no second dispatch: the first ask", count(world, "ask") == 1 and ack_of(acks, "900.b1.1").status == "queued")

	-- The ack read failed and an empty map reached handle.
	local again = cycle(outbox, nil, ctx)
	check("no second dispatch: an empty ack map brings the same ack back", count(world, "ask") == 1 and ack_of(again, "900.b1.1").status == "queued", show(ack_of(again, "900.b1.1")))
	again = cycle(outbox, { schema = C.SCHEMA, window = "main", gen = "g1", acks = {} }, ctx)
	check("no second dispatch: an empty acks table too", count(world, "ask") == 1 and ack_of(again, "900.b1.1").status == "queued")

	-- The write of `queued` was lost: the key still says sending.
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("a") }
	ctx = make_ctx(world)
	local sending = roundtrip(Actions.handle(nil, roundtrip(outbox), nil, ctx))
	Actions.dispatch(nil, roundtrip(sending), ctx)
	check("no second dispatch: the lost write's ask happened once", count(world, "ask") == 1)
	local stale = Actions.handle(nil, roundtrip(outbox), roundtrip(sending), ctx)
	stale = Actions.dispatch(nil, roundtrip(stale), ctx)
	check("no second dispatch: dispatch on the old sending ack never asks", count(world, "ask") == 1)
	local checked = Actions.tick(nil, roundtrip(stale), ctx)
	check("no second dispatch: that ack goes on to receipt checks", ack_of(checked, "900.b1.1").status == "queued", show(ack_of(checked, "900.b1.1")))

	-- The same lost write, and another roster's pass comes before the next
	-- dispatch (one window serves both): its outbox does not hold this draft,
	-- so it must not drop the draft's ask or text, or the old sending ack
	-- turns into "the text is gone" for a text omp already has.
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("a") }
	ctx = make_ctx(world)
	sending = roundtrip(Actions.handle(nil, roundtrip(outbox), nil, ctx))
	Actions.dispatch(nil, roundtrip(sending), ctx)
	local other = make_ctx(world)
	other.roster_pane = 901
	Actions.handle(nil, { schema = C.SCHEMA, block = 901, gen = "b1", records = {} }, nil, other)
	stale = Actions.handle(nil, roundtrip(outbox), roundtrip(sending), ctx)
	stale = Actions.dispatch(nil, roundtrip(stale), ctx)
	check("no second dispatch: another roster's pass leaves the draft's ask and text", count(world, "ask") == 1 and ack_of(stale, "900.b1.1").status == "queued", show(ack_of(stale, "900.b1.1")))
	checked = Actions.tick(nil, roundtrip(stale), ctx)
	check("no second dispatch: and its receipt still matches", ack_of(checked, "900.b1.1").status == "queued", show(ack_of(checked, "900.b1.1")))

	-- The window stops serving a roster (wind_down): `forget` drops that
	-- roster's entries only, so they do not stay for the life of the half.
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("a") }
	ctx = make_ctx(world)
	sending = roundtrip(Actions.handle(nil, roundtrip(outbox), nil, ctx))
	Actions.dispatch(nil, roundtrip(sending), ctx)
	Actions.forget(901)
	Actions.forget(90)
	stale = Actions.handle(nil, roundtrip(outbox), roundtrip(sending), ctx)
	stale = Actions.dispatch(nil, roundtrip(stale), ctx)
	check("forget: another roster's forget (90 is no prefix of 900) leaves the draft's ask and text", count(world, "ask") == 1 and ack_of(stale, "900.b1.1").status == "queued", show(ack_of(stale, "900.b1.1")))
	Actions.forget(900)
	stale = Actions.handle(nil, roundtrip(outbox), roundtrip(sending), ctx)
	stale = Actions.dispatch(nil, roundtrip(stale), ctx)
	local gone = ack_of(stale, "900.b1.1")
	check("forget: the roster's own forget drops its draft's ask and text", count(world, "ask") == 1 and gone.status == "failed" and gone.detail == "the text is gone", show(gone))

	-- Two records name one draft: only the first builds a dispatch.
	Actions.reset()
	world = new_world()
	world.messages[5] = { user("a") }
	ctx = make_ctx(world)
	local function same_draft(id: string)
		return rec(id, "send", { pane = 5, identity = identity(5), payload = { text = "hello", draft = "d1" } })
	end
	acks = cycle(box({ same_draft("900.b1.1"), same_draft("900.b1.2") }), nil, ctx)
	check("no second dispatch: a second record for the draft builds none", count(world, "ask") == 1 and ack_of(acks, "900.b1.1").status == "queued" and ack_of(acks, "900.b1.2").dispatch == nil and ack_of(acks, "900.b1.2").status == "unconfirmed", show(ack_of(acks, "900.b1.2")))
end

-- The ack budget counts JSON escaping: newlines take two bytes each.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world)
	local held = { schema = C.SCHEMA, window = "main", gen = "g1", acks = {} }
	local records = {}
	for i = 1, 2 do
		held.acks["900.b1.f" .. i] = { status = "done", gen = "g1", at = NOW, detail = string.rep("\n", 10000) }
		table.insert(records, rec("900.b1.f" .. i, "settings", { payload = { name = "sound", value = false } }))
	end
	table.insert(records, rec("900.b1.new", "interrupt", { pane = 6, identity = identity(6) }))
	local full = cycle(box(records), held, ctx)
	check("escaping: two acks of 10000 newlines fill the key", ack_of(full, "900.b1.new") == nil and count(world, "interrupt") == 0)
	table.remove(records, 1)
	local freed = cycle(box(records), full, ctx)
	check("escaping: room again after one is consumed", ack_of(freed, "900.b1.new") ~= nil and ack_of(freed, "900.b1.new").status == "done")
end

-- fingerprint and identity_ok.
do
	local fp = Actions.fingerprint("hello there")
	check("fingerprint: stable, with its length first", fp == Actions.fingerprint("hello there") and string.match(fp, "^11:%x+$") ~= nil, fp)
	check("fingerprint: another text another value", fp ~= Actions.fingerprint("hello therf") and fp ~= Actions.fingerprint("hello there!"))
	check("fingerprint: surrounding whitespace does not count", Actions.fingerprint("  hello there\n") == fp)
	check("loose: the words around an emoticon or its emoji", Actions.loose("ship it :)") == Actions.fingerprint("ship")
		and Actions.loose("XD ok <3 that works") == Actions.fingerprint("that works"))
	check("loose: none without a mark or without a word", Actions.loose("ship it") == nil and Actions.loose("ok :D") == nil)
	check("fingerprint: omp trims Unicode spaces before its receipt", Actions.fingerprint("\u{A0}hello there\u{3000}") == fp)
	check("fingerprint: empty is valid", Actions.fingerprint("") == Actions.fingerprint("  "))
	local long = string.rep("abcdefghij", 1000)
	check("fingerprint: a long text differs at its tail and its head", Actions.fingerprint(long) ~= Actions.fingerprint(long .. "x")
		and Actions.fingerprint(long) ~= Actions.fingerprint("x" .. string.sub(long, 2)))
	local middle = string.sub(long, 1, 5000) .. "X" .. string.sub(long, 5002)
	check("fingerprint: a long text differs in its middle", #middle == #long and Actions.fingerprint(middle) ~= Actions.fingerprint(long))
	check("fingerprint: 16 hex digits of the hash", string.match(fp, "^11:%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil, fp)

	local ok, reason = Actions.identity_ok(row(5), identity(5))
	check("identity_ok: a matching agent", ok == true and reason == nil)
	ok, reason = Actions.identity_ok(nil, identity(5))
	check("identity_ok: no agent", ok == false and reason ~= nil)
	ok, reason = Actions.identity_ok({ pane = 5, state = "idle", since = 100, cwd = CWD }, { pane = 5, cwd = CWD, session = nil, state = "idle", since = 100 })
	check("identity_ok: a nil session matches a nil session", ok == true)
	ok, reason = Actions.identity_ok(row(5, "working", 100), identity(5))
	check("identity_ok: another state", ok == false and reason ~= nil)
	ok, reason = Actions.identity_ok(row(5, "idle", 101), identity(5))
	check("identity_ok: the same state with another start (a reused spell)", ok == false and reason ~= nil)
	ok, reason = Actions.identity_ok(row(5, "idle", 100, { cwd = "/work/x" }), identity(5))
	check("identity_ok: another directory", ok == false and reason ~= nil)
end

-- Two texts omp records in one millisecond take a receipt each.
do
	Actions.reset()
	local world = new_world()
	world.unreceipted = true
	local ctx = make_ctx(world)
	local acks = cycle(box({ send_rec("900.b1.1", 5, "first text"), send_rec("900.b1.2", 5, "second text") }), nil, ctx)
	world.sends[5] = { { fp = Actions.fingerprint("first text"), at = NOW + 1, state = "taken" }, { fp = Actions.fingerprint("second text"), at = NOW + 1, state = "taken" } }
	ctx.now = NOW + C.TIME.receipt_timeout_s + 1
	acks = tick(tick(tick(acks, ctx), ctx), ctx)
	check("receipts of one millisecond are claimed by their own texts", ack_of(acks, "900.b1.1").status == "sent" and ack_of(acks, "900.b1.2").status == "sent",
		ack_of(acks, "900.b1.1").status .. " " .. ack_of(acks, "900.b1.2").status)
end

-- omp sends the emoji for a typed emoticon: the receipt's words claim the send,
-- once each, and an older feed without them leaves it unconfirmed.
do
	local words = Actions.fingerprint("ship")
	for _, older in { false, true } do
		Actions.reset()
		local world = new_world()
		world.unreceipted = true
		local ctx = make_ctx(world)
		local acks = cycle(box({ send_rec("900.b1.1", 5, "ship it :)"), send_rec("900.b1.2", 6, "ship it :)") }), nil, ctx)
		world.sends[5] = { { fp = "11:0000000000000000", loose = if older then nil else words, at = NOW + 1, state = "taken", via = "message" } }
		ctx.now = NOW + C.TIME.receipt_timeout_s + 1
		acks = tick(tick(acks, ctx), ctx)
		check("an emoticon send is claimed by its words", ack_of(acks, "900.b1.1").status == (if older then "unconfirmed" else "sent"), show(ack_of(acks, "900.b1.1")))
		check("another pane's send does not take them", ack_of(acks, "900.b1.2").status == "unconfirmed", show(ack_of(acks, "900.b1.2")))
	end
	Actions.reset()
	local world = new_world()
	world.unreceipted = true
	local ctx = make_ctx(world)
	local acks = cycle(box({ send_rec("900.b1.1", 5, "ship it :)"), send_rec("900.b1.2", 5, "ship it ;)") }), nil, ctx)
	world.sends[5] = { { fp = "11:0000000000000000", loose = words, at = NOW + 1, state = "held" } }
	ctx.now = NOW + C.TIME.receipt_timeout_s + 1
	acks = tick(tick(acks, ctx), ctx)
	local a, b = ack_of(acks, "900.b1.1").status, ack_of(acks, "900.b1.2").status
	check("one receipt claimed by its words stands for one send", (a == "queued") ~= (b == "queued"), a .. " " .. b)
	-- An omp on another host, 5 s behind: `key` is the receipt's own time there.
	for _, came in { false, true } do
		Actions.reset()
		world = new_world()
		world.unreceipted = true
		world.sends[5] = { { fp = "11:0000000000000001", loose = words, key = NOW - 8, at = NOW - 3, state = "taken", via = "message" } }
		ctx = make_ctx(world)
		acks = cycle(box({ send_rec("900.b1.1", 5, "ship it :)"), send_rec("900.b1.2", 5, "ship it ;)") }), nil, ctx)
		if came then table.insert(world.sends[5], { fp = "11:0000000000000000", loose = words, key = NOW - 4, at = NOW + 1, state = "held" }) end
		ctx.now = NOW + C.TIME.receipt_timeout_s + 1
		acks = tick(tick(acks, ctx), ctx)
		a, b = ack_of(acks, "900.b1.1").status, ack_of(acks, "900.b1.2").status
		if came then
			check("a remote receipt claimed by its words stands for one send", (a == "queued") ~= (b == "queued"), a .. " " .. b)
		else
			check("a remote receipt from before the send does not claim it by its words", a == "unconfirmed" and b == "unconfirmed", a .. " " .. b)
		end
	end
end

-- omp's Edit & resend from the card: only an omp the block saw, at its
-- prompt or working; omp's refusal comes back as the reason.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "idle", 100, { program = "omp" }), row(6, "waiting_input", 100, { program = "omp" }), row(7, "idle", 100, { program = "claude" }), row(8, "working", 100, { program = "omp" }) })
	local function edit(id: string, pane: number, state: string?)
		return rec(id, "edit-turn", { pane = pane, identity = identity(pane, state), payload = { text = "Fix the parser" } })
	end
	local acks = cycle(box({ edit("900.b1.1", 5), edit("900.b1.2", 6, "waiting_input"), edit("900.b1.3", 7), edit("900.b1.4", 8, "working") }), nil, ctx)
	check("edit-turn: an idle omp takes it, with the card's text", ack_of(acks, "900.b1.1").status == "done" and count(world, "edit_turn", 5) == 1 and last_call(world, "edit_turn").text ~= nil, show(ack_of(acks, "900.b1.1")))
	check("edit-turn: an omp that waits for input refuses", ack_of(acks, "900.b1.2").status == "refused" and count(world, "edit_turn", 6) == 0, show(ack_of(acks, "900.b1.2")))
	check("edit-turn: another program refuses", ack_of(acks, "900.b1.3").status == "refused" and count(world, "edit_turn", 7) == 0, show(ack_of(acks, "900.b1.3")))
	check("edit-turn: a working omp takes it", ack_of(acks, "900.b1.4").status == "done" and count(world, "edit_turn", 8) == 1, show(ack_of(acks, "900.b1.4")))
	world.edit_error = "that is no longer its newest message"
	acks = cycle(box({ edit("900.b1.5", 5) }), acks, ctx)
	check("edit-turn: omp's refusal fails it with the reason", ack_of(acks, "900.b1.5").status == "failed" and ack_of(acks, "900.b1.5").detail == "that is no longer its newest message", show(ack_of(acks, "900.b1.5")))
end

-- The rewind page: opening omp's page waits for it; a move waits for omp
-- to move its pick; Rewind here waits for the branch to move, and never runs
-- once the page gave up waiting for it; Cancel goes at once.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "idle", 100, { program = "omp" }), row(7, "idle", 100, { program = "claude" }) })
	local function to(id: string, pane: number, at: number?)
		local record = rec(id, "rewind-to", { pane = pane, identity = identity(pane), payload = { pick = "main/8", sf = "s:3" } })
		if at ~= nil then record.at = at end
		return record
	end
	local acks = cycle(box({
		rec("900.r1.1", "rewind-read", { pane = 5, payload = { turns = 4, open = true } }),
		rec("900.r1.2", "rewind-read", { pane = 7, payload = { turns = 4, open = true } }),
		rec("900.r1.3", "rewind-do", { pane = 5, payload = { turns = 4, op = { kind = "key", key = "up" } } }),
		rec("900.r1.4", "rewind-do", { pane = 5, payload = { turns = 4, op = { kind = "key", key = "q" } } }),
		to("900.r1.5", 5), to("900.r1.6", 7), to("900.r1.7", 5, NOW - 25),
		rec("900.r1.8", "rewind-to", { pane = 5, payload = { cancel = true } }),
		rec("900.r1.9", "rewind-read", { pane = 5, payload = { turns = 8 } }),
	}), nil, ctx)
	local again = ack_of(acks, "900.r1.9")
	check("rewind-read: a read of the open page waits as a read of its own", again.status == "confirming" and again.rewind.kind == "read"
		and again.rewind.want == 8, show(again))
	local open = ack_of(acks, "900.r1.1")
	local first_read = nil
	for _, call in world.calls do
		if call.verb == "rewind_read" and first_read == nil then first_read = call end
	end
	check("rewind-read: opening omp's page waits for it", open.status == "confirming" and open.rewind.kind == "open"
		and open.rewind.key == C.rewind_key(900) and open.rewind.req == "900.r1.1" and first_read.open == true, show(open))
	check("rewind-read: another program refuses", ack_of(acks, "900.r1.2").status == "refused" and count(world, "rewind_read", 7) == 0, show(ack_of(acks, "900.r1.2")))
	local move = ack_of(acks, "900.r1.3")
	check("rewind-do: a move waits for omp's pick, which it had before", move.status == "confirming" and move.rewind.kind == "do" and move.rewind.before == "main/8", show(move))
	check("rewind-do: a key omp's page does not take fails", ack_of(acks, "900.r1.4").status == "failed" and count(world, "rewind_do", 5) == 1, show(ack_of(acks, "900.r1.4")))
	local go = ack_of(acks, "900.r1.5")
	local first_to = nil
	for _, call in world.calls do
		if call.verb == "rewind_to" and first_to == nil then first_to = call end
	end
	check("rewind-to: Rewind here goes with omp's pick and page, then waits", go.status == "confirming" and go.rewind.kind == "go"
		and first_to.pick == "main/8" and first_to.sf == "s:3" and not first_to.cancel, show(go))
	check("rewind-to: another program refuses", ack_of(acks, "900.r1.6").status == "refused", show(ack_of(acks, "900.r1.6")))
	check("rewind-to: a rewind the page gave up on never runs", ack_of(acks, "900.r1.7").status == "refused", show(ack_of(acks, "900.r1.7")))
	check("rewind-to: Cancel closes omp's page at once", ack_of(acks, "900.r1.8").status == "done" and last_call(world, "rewind_to").cancel == true, show(ack_of(acks, "900.r1.8")))
	-- The receipt step looks at each waiting ack until its verb says it is over.
	acks = tick(acks, ctx)
	check("a waiting ack waits while omp has not answered", ack_of(acks, "900.r1.1").status == "confirming" and count(world, "rewind_poll", 5) == 4)
	world.rewind_poll = "done"
	acks = tick(acks, ctx)
	check("an ack is done once omp answered", ack_of(acks, "900.r1.1").status == "done" and ack_of(acks, "900.r1.5").status == "done")
end

-- The card's rewind read: a live omp's outline at once; a pane Tern
-- hibernated wakes first, and the read waits for omp.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "idle", 100, { program = "omp" }), row(6, "idle", 100, { program = "omp", sleep = "asleep" }) })
	local acks = cycle(box({
		rec("900.r2.1", "rewind-read", { pane = 5, payload = { card = true } }),
		rec("900.r2.2", "rewind-read", { pane = 6, payload = { card = true } }),
	}), nil, ctx)
	check("card read: a live omp's outline is read at once", ack_of(acks, "900.r2.1").status == "done" and count(world, "card_read", 5) == 1)
	local waking = ack_of(acks, "900.r2.2")
	check("card read: a hibernated pane wakes once and the read waits", waking.status == "confirming" and waking.rewind.kind == "wake"
		and waking.rewind.card == true and count(world, "card_wake", 6) == 1 and count(world, "card_read", 6) == 0, show(waking))
end

-- Undo on the mark of a rewind made in omp's pane: only an omp the block
-- saw; the verb gets the message's key.
do
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(5, "idle", 100, { program = "omp" }), row(7, "idle", 100, { program = "claude" }) })
	local function undo(id: string, pane: number, key: string?)
		return rec(id, "undo-rewind", { pane = pane, identity = identity(pane), payload = { rewound = key } })
	end
	local acks = cycle(box({ undo("900.u1.1", 5, "abc@s2"), undo("900.u1.2", 7, "abc@s2"), undo("900.u1.3", 5, nil) }), nil, ctx)
	check("undo-rewind: an omp takes it, with the message's key", ack_of(acks, "900.u1.1").status == "done" and last_call(world, "undo_rewind").rewound == "abc@s2", show(ack_of(acks, "900.u1.1")))
	check("undo-rewind: another program refuses", ack_of(acks, "900.u1.2").status == "refused" and count(world, "undo_rewind", 7) == 0, show(ack_of(acks, "900.u1.2")))
	check("undo-rewind: no key fails", ack_of(acks, "900.u1.3").status == "failed", show(ack_of(acks, "900.u1.3")))
	-- Undo on a card resend's "edited" mark names no key, and waits for the
	-- turn to end.
	local wctx = make_ctx(world, { row(5, "idle", 100, { program = "omp" }), row(8, "working", 100, { program = "omp" }) })
	local function undo_resend(id: string, pane: number)
		return rec(id, "undo-rewind", { pane = pane, identity = identity(pane, "working"), payload = { resend = true } })
	end
	acks = cycle(box({ rec("900.u2.1", "undo-rewind", { pane = 5, identity = identity(5), payload = { resend = true } }), undo_resend("900.u2.2", 8) }), nil, wctx)
	check("undo-rewind: a resend's Undo reaches the verb as one", ack_of(acks, "900.u2.1").status == "done" and last_call(world, "undo_rewind").resend == true and last_call(world, "undo_rewind").rewound == nil, show(ack_of(acks, "900.u2.1")))
	check("undo-rewind: a resend's Undo refuses while omp works", ack_of(acks, "900.u2.2").status == "refused" and count(world, "undo_rewind", 8) == 0, show(ack_of(acks, "900.u2.2")))
end

-- A send that stands for a rewound prompt says so to the verb, across the
-- dispatch record; any other send does not.
do
	Actions.reset()
	local world = new_world()
	world.messages[5] = { user("start") }
	world.messages[6] = { user("start") }
	world.messages[7] = { user("start") }
	local ctx = make_ctx(world, { row(5, "idle", 100, { program = "omp" }), row(6, "idle", 100, { program = "omp" }), row(7, "idle", 100, { program = "omp" }) })
	local stands = send_rec("900.b1.1", 5, "Fix the parser")
	stands.payload.rewound = "14:0a1b2c3d"
	local resend = send_rec("900.b1.3", 7, "Fix the parser now")
	resend.payload.rewound, resend.payload.resend = "15:0a1b2c3d", true
	cycle(box({ stands, send_rec("900.b1.2", 6, "other words"), resend }), nil, ctx)
	local by_pane = {}
	for _, call in world.calls do
		if call.verb == "ask" then by_pane[call.pane] = call end
	end
	check("rewound: the send that stands for the prompt says so", by_pane[5] ~= nil and by_pane[5].rewound == "14:0a1b2c3d" and by_pane[5].resend == nil, show(by_pane[5]))
	check("rewound: another send does not", by_pane[6] ~= nil and by_pane[6].rewound == nil, show(by_pane[6]))
	check("rewound: a resend's edit tells the verb to check the rewind", by_pane[7] ~= nil and by_pane[7].rewound == "15:0a1b2c3d" and by_pane[7].resend == true, show(by_pane[7]))
end

do
	-- A record its block gave up on does not run late.
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(81, "idle", 100, { program = "omp" }), row(82, "working", 100, { program = "omp" }) })
	local toasts, copied = {}, {}
	ctx.toast = function(_cx, title, detail) table.insert(toasts, title .. ": " .. detail) end
	ctx.copy = function(_cx, text) table.insert(copied, text) end
	local function resume(id, age)
		return rec(id, "resume", { at = NOW - age, payload = { cwd = CWD, file = "/s/a.jsonl", text = "Go on." } })
	end
	local acks = cycle(box({
		rec("900.b1.1", "edit-turn", { pane = 81, identity = identity(81), payload = { text = "Go" }, at = NOW - 20 }),
		resume("900.b1.2", 90),
		resume("900.b1.3", C.TIME.action_expiry_s + 1),
		rec("900.b1.4", "interrupt", { pane = 82, identity = identity(82, "working"), at = NOW - 40 }),
		rec("900.b1.5", "answer", { pane = 81, identity = identity(81, "waiting_input"), payload = { option = 1 }, at = NOW - 90 }),
	}), nil, ctx)
	for i = 1, 5 do
		local ack = ack_of(acks, "900.b1." .. i)
		check("late: record " .. i .. " is refused", ack.status == "refused" and ack.detail == "it waited too long", show(ack))
	end
	check("late: nothing ran", count(world, "edit_turn") == 0 and count(world, "open") == 0 and count(world, "interrupt") == 0 and count(world, "event") == 0)
	check("late: a resume's message goes to the clipboard", #copied == 2 and copied[1] == "Go on." and #toasts == 2 and string.find(toasts[1], "clipboard", 1, true) ~= nil, show(toasts))
	cycle(box({ resume("900.b1.6", 20) }), nil, ctx)
	check("late: a resume in time still opens", count(world, "open") == 1)
end

do
	-- The write of what became of a send is lost: the key keeps `sending`.
	Actions.reset()
	local world = new_world()
	local ctx = make_ctx(world, { row(81, "working", 100, { program = "claude" }) })
	local r = rec("900.b1.1", "send", { pane = 81, identity = identity(81, "working"), payload = { text = "go on", draft = "900.b1.1", mode = "steer" } })
	local stored = roundtrip((Actions.handle(nil, box({ r }), nil, ctx)))
	Actions.dispatch(nil, roundtrip(stored), ctx, { [r.id] = true })
	local acks = cycle(box({ r }), stored, ctx)
	check("lost write: the send keeps its outcome, once", ack_of(acks, r.id).status == "sent" and count(world, "steer") == 1, show(ack_of(acks, r.id)))
end

T.done()
