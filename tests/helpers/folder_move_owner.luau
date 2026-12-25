-- Drive the real owner hook. Tern inspection, pane creation, timers, and the
-- host pane store run in memory; the window chooses when to launch or settle.
local sha256 = require("./fake_sha256")
local Restart = require("../../lib/restart")
local INVENTORY, LEADER = "folder_move_inventory_v1", "folder_move_leader_v1"
local serial = 0
local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for key, item in value do out[key] = copy(item) end
	return out
end

return function(pkg: any, seed: number, case: string, note: (string) -> (), transport: any?)
	local Move, Window = pkg.move, pkg.window
	serial += 1
	local window = "new"
	local left = if case == "timeout" or case == "already-open" or case == "remote-panes" or case == "no-hosts" then window else "original"
	-- Whether the window shows another host, and the panes that host lists.
	local away, local_panes, remote_panes = case == "away", {}, {}
	local from, to, inode = "/fixture/from", "/fixture/to", "1:41"
	local profile, session = "/fixture/profile", "session-41"
	local file = profile .. "/sessions/2026_" .. session .. ".jsonl"
	local entry = { pane = 41, owner = left, cwd = from, cwd_id = inode, profile = profile, session = session,
		file = file, pid = 147, started = 5, argv = { "omp" }, kind = "direct", stop = "stopped", resume = "checking" }
	local record = { id = "move-41", from = from, to = to, phase = "resuming", revision = 1, controller = pkg.name,
		agents = { entry }, disk = { outcome = "success", resume = { state = "allowed" } } }
	local original = if case == "deleted" then nil else { pane = entry.pane, exited = 0, cwd = from }
	note(if case == "deleted" then "delete stopped original pane" elseif case == "unavailable" then "original window snapshot unavailable"
		elseif case == "retained" then "close original window with its stopped pane retained" else "leave owner window open")
	local rows, kv, wire, tasks = {}, { tern = "/fixture/tern" }, {}, {}
	if case == "already-open" then
		record.resume_request = { token = "phone-check", pane = entry.pane }
		rows[29] = { pane = 29, cwd = "/fixture/another-folder", omp_session_file = file }
		note("session already open in another folder")
	end
	local now, messages, splits, launches = serial * 100000, 0, 0, 0
	local function timer(ms, fn) table.insert(tasks, { at = now + ms, fn = fn }) end
	local function encode(v)
		messages += 1
		local key = "fixture-" .. messages
		wire[key] = v
		return key
	end
	local function inspect(owner)
		local panes = {}
		if owner == left and original then table.insert(panes, original) end
		if owner == window then for _, row in rows do table.insert(panes, row) end end
		return { panes = panes, clients = {{ kind = "window", window = window }} }
	end
	local function find_pane(_, id)
		if id == entry.pane and left == window then return original end
		return rows[id]
	end
	local function split(opts)
		local token = entry.resume_token
		assert(token and opts.command:find("start-resume " .. record.id .. " " .. token, 1, true), "fixture: pane has no launch gate")
		splits += 1
		local first = splits == 1
		local id = 50 + splits
		local row = { pane = id, args = { opts.command }, cwd = opts.cwd }
		rows[id] = row
		note("open replacement " .. id)
		timer(40, function()
			assert(entry.resume == "intent" and entry.resume_token == token, "fixture: starter has a stale claim")
			entry.resume, entry.replacement, entry.resume_window = "consumed", id, window
			entry.resume_starter = { pid = id + 1000, started = tostring(now) }
			record.revision += 1
			note("consume claim " .. id)
			if case == "timeout" and first then
				timer(60 + seed % 7 * 50, function() row.exited = 0; note("replacement exits before omp") end)
			else
				row.omp_session_file = file
				launches += 1
				note("start omp " .. id)
			end
		end)
		return id
	end
	local cx = { window_key = function() return window end,
		session = { pane = find_pane, panes = function() return inspect(window).panes end },
		agents = { list = function() return {} end },
		hosts = { list = function()
			if case == "no-hosts" then error("no host list", 0) end
			return { { kind = "local", current = not away, panes = local_panes }, { kind = "remote", current = away, panes = remote_panes } }
		end },
		layout = { split = function(_, _, _, opts) return split(opts) end, new_tab = function(_, opts) return split(opts) end,
			close = function(_, id) if id == entry.pane then original = nil end end } }
	cx.procs = { list = function() return { next = function(_, done) done({ more = 0, ["local"] = true, processes = {} }, nil, cx) end } end }
	local function host(request)
		local proof = request.record or {}
		local answer = { token = request.token, ok = true }
		if request.op ~= "discover" then
			assert(request.id == record.id and proof.owner == entry.owner and proof.pane == entry.pane and proof.pid == entry.pid
				and proof.started == entry.started and proof.session == entry.session and proof.file == entry.file,
				"fixture: pane proof names a different agent")
		end
		if request.op == "claim-resume" then
			local previous = entry.replacement and rows[entry.replacement]
			local reclaim = proof.reclaim
			assert(request.revision == record.revision, "fixture: claim revision changed")
			if entry.resume == "consumed" then
				assert(reclaim and reclaim.pane == entry.replacement and reclaim.token == entry.resume_token and previous.exited ~= nil,
					"replacement reclaimed without proof of exit")
			end
			entry.resume, entry.resume_token, entry.replacement, entry.resume_starter = "intent", proof.resume_token, nil, nil
			record.revision += 1
			if case == "away-late" then away = true end
			answer.record = { gate = { "pane-fixture", "start-resume", record.id, proof.resume_token } }
			note(if reclaim then "reclaim exited starter" else "save pane claim")
		elseif request.op == "verified-resume" then
			local paired = entry.resume == "consumed" and proof.resume_token == entry.resume_token
				and request.revision == record.revision - 1
			assert(proof.pane == entry.pane and (request.revision == record.revision or paired), "fixture: resume proof changed")
			entry.resume, entry.resume_why = proof.resume, proof.why
			record.revision += 1
			note("save pane " .. proof.resume .. (if proof.why then ": " .. proof.why else ""))
		elseif request.op == "discover" then
			answer.record = copy(record)
		else error("unsupported fixture host call: " .. request.op, 0) end
		answer.revision = record.revision
		return answer
	end
	local api = {
		runtime = { os = "macos" }, on = function() end, getenv = function() return nil end,
		now = function() return now end, timer = timer, sha256 = sha256,
		plugin = { dir = "/fixture/plugin" }, fs = { exists = function() return true end },
		json = { decode = function(key) return assert(wire[key], key) end },
		kv = { get = function(key) return copy(kv[key]) end, set = function(key, value)
			kv[key] = copy(value)
			if not transport and (key == Move.STOP_REQUEST or key == Move.PANES_REQUEST) then
				kv[if key == Move.PANES_REQUEST then Move.PANES_REPLY else Move.STOP_REPLY] = host(value)
			end
		end },
		process = { run = function(argv, _, done)
			local script = argv[3]
			local out
			if argv[2] == "inspect" then out = encode(inspect(window))
			elseif script:find("printf 'I", 1, true) then
				if case == "unavailable" and argv[6] == left then return done({ status = 1, stdout = "" }, cx) end
				out = "I\t" .. encode(inspect(argv[6])) .. "\n"
			elseif script:find("profile=$1; id=$2", 1, true) then
				out = "@@ " .. file .. "\n" .. encode({ type = "session", id = session, cwd = to }) .. "\n"
			elseif script:find("%d:%i", 1, true) then out = to .. "\t" .. to .. "\t" .. inode .. "\n"
			else error("unsupported fixture process: " .. tostring(script), 0) end
			return done({ status = 0, stdout = out }, cx)
		end },
	}
	if transport then transport(cx, api, host) end
	getfenv(Window.tick).tern = api
	getfenv(Move.state).tern = api
	getfenv(Restart.record_move).tern = api
	if pkg.name == "Spheres" then Window.install(); table.clear(tasks) end
	Move.host_fence(record, nil, api, pkg.name)
	local new = Move.new
	local resume
	Move.new = function(io) resume = io.resume_agent; return { tick = function() end } end
	kv[INVENTORY], kv[LEADER] = { incumbent = { at = now } }, "incumbent"
	local ok, why = pcall(Window.tick, cx)
	kv[INVENTORY], kv[LEADER] = { [window] = { at = now } }, window
	if ok then ok, why = pcall(Window.tick, cx) end
	Move.new = new
	if not ok then error(why, 0) end

	local function issue()
		-- Route the coordinator's real command. A scoped check is not a
		-- folder fence, but the owner still verifies its active revision.
		kv[Move.KEY] = { active = copy(record), records = {} }
		local reply
		resume(copy(record), copy(entry), true, entry.resume == "consumed", function(value, why)
			reply = { value = value, why = why }
		end)
		for _ = 1, 240 do
			now += 100
			Window.tick(cx)
			local at = 1
			while at <= #tasks do
				local task = tasks[at]
				if task.at <= now then table.remove(tasks, at); task.fn(cx) else at += 1 end
			end
			if reply then
				note("owner replies " .. tostring(reply.value) .. (if reply.why then ": " .. reply.why else ""))
				return reply
			end
		end
		error("fixture owner command did not reply", 0)
	end
	if case == "remote-panes" or case == "no-hosts" then
		cx.agents.list = function()
			return { { pane = 61, model = "m", cwd = from, state = "idle" }, { pane = 62, model = "m", cwd = from, state = "idle" } }
		end
		rows[61] = { pane = 61, cwd = from }
		rows[62] = { pane = 62, cwd = from }
		-- Pane numbers can repeat across hosts.
		local_panes, remote_panes = { 61 }, { 61, 62 }
		now += 6000
		Window.tick(cx)
		local listed = {}
		for _, row in kv[INVENTORY][window].agents do table.insert(listed, row.pane) end
		return table.concat(listed, ",")
	end
	local reply = issue()
	if case == "already-open" then
		assert(splits == 0, "the owner launched a session that was already open")
		return reply.value, reply.why
	elseif case == "away" then
		assert(reply.value == "blocked" and string.find(reply.why, "another host", 1, true) and splits == 0 and entry.resume == "checking"
			and original ~= nil, "a window that shows another host launched or claimed: " .. tostring(reply.value))
		away = false
		reply = issue()
		assert(reply.value == true and launches == 1 and entry.resume == "done", "the agent was not resumable afterwards")
	elseif case == "away-late" then
		assert(reply.value == false and string.find(reply.why, "Resume its session yourself: " .. file, 1, true) and splits == 0 and original ~= nil,
			"a host switch during the claim opened a tab")
	elseif case == "deleted" then
		assert(reply.value == false and entry.resume == "failed" and entry.resume_why == "The original pane is gone" and splits == 0,
			"deleted original pane did not reach a terminal failure")
	elseif case == "unavailable" then
		assert(reply.value == "blocked" and entry.resume == "checking" and splits == 0,
			"owner treated an unavailable inventory as a deleted pane")
	else
		if case == "timeout" and reply.value ~= true then
			assert(reply.value ~= false and entry.resume ~= "failed", "owner timeout turned a reclaimable claim into terminal failure")
			reply = issue()
		end
		assert(reply.value == true and launches == 1 and entry.resume == "done", "owner did not verify exactly one omp launch")
		assert(splits == (if case == "timeout" then 2 else 1), "owner claimed the wrong number of replacement panes")
	end
end
