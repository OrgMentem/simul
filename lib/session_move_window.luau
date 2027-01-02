--!strict
-- The window half of a move to another project (lib/session_move.luau), one
-- step after the other:
--   1 omp's /move takes the session, its file and its artifacts to the folder;
--   2 omp restarts there: Spheres gives a session its bundles and lists only
--     at omp's start;
--   3 omp's /reload: until then omp sends the system prompt the session file
--     holds, with the instructions of the project it left, as long as the
--     prompt cache is warm, and a restart does not change that (omp 19.9.2
--     with a real model, 2027-01-02);
--   4 its tab goes to the project's Tern session.
-- A step that fails ends the move there, and says what was done. No step goes
-- back: the session is whole after each one. After a reload of the window half
-- nothing goes on with the move: a step done twice could stop a new turn.
local Mover = {}

-- How long each step may take (ms), and the time between two looks. Past
-- TOTAL_MS no step starts: the roster gives the move up just after
-- (lib/actions.luau MOVE_WAIT_S), and a Mac that slept wakes past it.
Mover.TOTAL_MS = 105000
Mover.LOOK_MS = 250
Mover.LAUNCH_MS = 15000
Mover.MOVE_MS = 15000
Mover.START_MS = 45000

-- What omp says of itself in its feed (omp/FEED.md), and what Tern lists.
export type Feed = { cwd: string, file: string, pid: number, state: string? }
export type Row = { cwd: string, file: string?, state: string }

export type Io = {
	timer: (ms: number, fn: (cx: any) -> ()) -> any,
	now: () -> number, -- ms
	-- The agent as the window's last poll has it (simul.Agent).
	agent: (pane: number) -> any?,
	-- Whether omp can stop now: "idle", or why not (lib/restart.luau `check`).
	check: (cx: any, agent: any) -> string,
	-- Why omp could not restart after the move; nil when it can.
	blocker: (agent: any) -> string?,
	-- Asks the host for a new look at the omps' processes.
	look: () -> (),
	row: (cx: any, pane: number) -> Row?,
	feed: (session: string, pane: number) -> Feed?,
	ask: (cx: any, pane: number, text: string) -> (boolean, string?),
	restart: (cx: any, agent: any, done: (ok: boolean, why: string?, cx: any?, panes: { number }?) -> ()) -> (),
	-- Whether omp's composer shows in the pane.
	ready: (cx: any, pane: number) -> boolean,
	place: (cx: any, pane: number, cwd: string, done: (ok: boolean, why: string?) -> ()) -> (),
}

-- omp's command; nil for a folder that cannot be typed into its composer.
function Mover.command(to: string): string?
	if string.sub(to, 1, 1) ~= "/" or string.find(to, "%c") ~= nil then return nil end
	return '/move "' .. to .. '"'
end

-- Looks until `check` gives a value, then goes on with it; `late` at `till`.
local function await(io: Io, cx: any, till: number, check: (cx: any) -> any?, go: (cx: any, value: any) -> (), late: (cx: any) -> ())
	local function look(now_cx: any)
		if io.now() >= till then return late(now_cx) end
		-- No window in this callback: the next one has it.
		local value = if now_cx ~= nil then check(now_cx) else nil
		if value ~= nil then return go(now_cx, value) end
		io.timer(Mover.LOOK_MS, look)
	end
	look(cx)
end

-- Moves the idle omp of `pane`, on `session`, to the folder `to`. `done` gets
-- the end, and the pane it runs in now.
function Mover.run(cx: any, pane: number, session: string, to: string, io: Io, done: (ok: boolean, why: string?, cx: any?, panes: { number }?) -> ())
	local command = Mover.command(to)
	if command == nil then return done(false, "its new folder has a name that omp's command cannot take", cx) end
	local total = io.now() + Mover.TOTAL_MS
	local function within(ms: number): number return math.min(io.now() + ms, total) end
	io.look()
	-- The host's look at the process can be older than the omp: after a wake
	-- it still names the one Tern stopped.
	await(io, cx, within(Mover.LAUNCH_MS), function(now_cx): any?
		local agent, feed = io.agent(pane), io.feed(session, pane)
		if agent == nil or feed == nil or agent.launch == nil or agent.launch.pid ~= feed.pid then return nil end
		-- omp's /move stops a running turn: one can have started since the pick.
		if feed.state ~= "idle" then return { refused = "it started working" } end
		local awake = table.clone(agent)
		awake.sleep = nil
		local blocked = io.blocker(awake)
		if blocked ~= nil then return { refused = blocked } end
		-- A woken omp is busy until it is ready.
		return if io.check(now_cx, awake) == "idle" then { agent = agent, feed = feed } else nil
	end, function(at_cx, was)
		if was.refused ~= nil then return done(false, was.refused, at_cx) end
		local sent, refused = io.ask(at_cx, pane, command)
		if not sent then return done(false, refused or "omp did not take /move", at_cx) end
		await(io, at_cx, within(Mover.MOVE_MS), function(now_cx): any?
			local feed, row = io.feed(session, pane), io.row(now_cx, pane)
			if feed == nil or row == nil or feed.pid ~= was.feed.pid or feed.file == was.feed.file
				or feed.cwd ~= to or row.file ~= feed.file or row.cwd ~= feed.cwd then return nil end
			-- The list and the host still name the folder it left.
			local agent = table.clone(io.agent(pane) or was.agent)
			agent.cwd, agent.omp_session_file, agent.state, agent.sleep = feed.cwd, feed.file, "idle", nil
			agent.launch = table.clone(was.agent.launch)
			agent.launch.cwd, agent.launch.file = feed.cwd, feed.file
			-- omp holds the command for about a second after the folder changed.
			return if io.check(now_cx, agent) == "idle" then agent else nil
		end, function(now_cx, agent)
			io.restart(now_cx, agent, function(ok, why, end_cx, panes)
				if not ok then return done(false, "it moved, but did not restart: " .. (why or "restart it from its menu"), end_cx) end
				local new = if panes ~= nil and panes[1] ~= nil then panes[1] else pane
				await(io, end_cx, within(Mover.START_MS), function(up_cx): any?
					local fresh = io.feed(session, new)
					return if fresh ~= nil and fresh.pid ~= was.feed.pid and io.ready(up_cx, new) then fresh else nil
				end, function(up_cx, fresh)
					if fresh.file ~= agent.omp_session_file or fresh.cwd ~= agent.cwd then
						return done(false, "it moved and restarted, then went to another folder", up_cx, { new })
					end
					-- omp runs /reload only after a turn that is already on.
					local first = fresh.state ~= "idle"
					local told, untold = io.ask(up_cx, new, "/reload")
					io.place(up_cx, new, agent.cwd, function(placed, unplaced)
						done(told and placed and not first, if not told
							then "it moved, but keeps the old project's instructions: type /reload in its pane (" .. (untold or "omp did not take it") .. ")"
							elseif not placed then "it moved, but its tab did not: " .. (unplaced or "Tern did not move it")
							elseif first then "it moved, but a message came first: that turn follows the old project's instructions"
							else nil, up_cx, { new })
					end)
				end, function(late_cx)
					done(false, "it moved, but omp did not come back in time: open its pane, then type /reload", late_cx, { new })
				end)
			end)
		end, function(late_cx)
			local feed = io.feed(session, pane)
			done(false, if feed ~= nil and feed.file ~= was.feed.file then "it moved, but did not restart: restart it, then type /reload in its pane"
				else "omp did not move it: open its pane", late_cx)
		end)
	end, function(late_cx)
		done(false, "Simul does not see its omp at rest: nothing moved", late_cx)
	end)
end

return Mover
