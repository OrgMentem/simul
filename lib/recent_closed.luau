--!strict
-- The sessions whose agents left the list a moment ago (0.354.0), for the
-- idle lane's fold line of closed sessions (lib/v_recent_closed.luau). A tap
-- on one resumes it (roster.luau `resume_session`, as Find's History rows do).
--
-- What counts as closed: an agent of the roster's last list that the next
-- list no longer holds (live or in a closed window's sessions), with a session
-- file. That covers a close Simul sent after its undo time
-- (lib/close_undo.luau), a pane you closed in Tern and an omp that exited.
-- An agent that comes back with the same session file (a resume) leaves the
-- rows. The rows live in the host VM's memory: a reload forgets them.

local C = require("./contracts")

local RecentClosed = {}

-- How long a closed session stays in the idle lane.
RecentClosed.TTL_S = 30 * 60

-- `from`: the lane its card left; `resumed`: a resume went out for it (the
-- row shows a spinner while the roster's `ui.resumes` holds it, then goes).
export type Entry = { file: string, title: string, cwd: string, from: C.Lane?, at: number, resumed: boolean? }

local entries: { Entry } = {} -- newest first

local function drop(file: string)
	for i = #entries, 1, -1 do
		if entries[i].file == file then
			table.remove(entries, i)
		end
	end
end

function RecentClosed.add(entry: Entry)
	drop(entry.file)
	table.insert(entries, entry)
	table.sort(entries, function(a: Entry, b: Entry): boolean
		return a.at > b.at
	end)
end

-- roster.luau adopt: the agents of `before` that `after` no longer lists
-- closed at `now`. `file_of` names a session file the agent does not carry
-- (the fixture's stand-in files).
function RecentClosed.note(before: C.List?, after: C.List, now: number, file_of: ((number) -> string)?)
	local live: { [number]: boolean } = {}
	local files: { [string]: boolean } = {}
	for _, agent in after.agents do
		live[agent.pane] = true
		if agent.session_file ~= nil then
			files[agent.session_file] = true
		end
	end
	for _, row in after.background or {} do
		live[row.pane] = true
	end
	if before ~= nil then
		for _, agent in before.agents do
			if not live[agent.pane] and agent.state ~= "exited" then
				local file = agent.session_file or (if file_of ~= nil then file_of(agent.pane) else nil)
				if file ~= nil and file ~= "" and not files[file] then
					RecentClosed.add({ file = file, title = agent.title, cwd = agent.cwd, from = agent.lane, at = now })
				end
			end
		end
	end
	for i = #entries, 1, -1 do
		if files[entries[i].file] then
			table.remove(entries, i)
		end
	end
end

-- roster.luau resume_session: the row waits with a spinner, then goes.
function RecentClosed.resumed(file: string)
	for _, entry in entries do
		if entry.file == file then
			entry.resumed = true
		end
	end
end

-- The closed sessions younger than TTL_S, newest first; a resumed one only
-- while `resuming[file]` holds it.
function RecentClosed.view(now: number, resuming: { [string]: any }?): { Entry }
	local out: { Entry } = {}
	for _, entry in entries do
		if now - entry.at <= RecentClosed.TTL_S
			and (not entry.resumed or (resuming ~= nil and resuming[entry.file] ~= nil)) then
			table.insert(out, entry)
		end
	end
	return out
end

-- roster.luau past_session: a row's session, for its resume.
function RecentClosed.lookup(file: string): Entry?
	for _, entry in entries do
		if entry.file == file then
			return entry
		end
	end
	return nil
end

return RecentClosed
