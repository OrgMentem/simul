--!strict
-- The sessions whose omp closed lately, for the idle lane's fold line of
-- closed sessions (lib/v_recent_closed.luau). A tap on one resumes it
-- (roster.luau `resume_session`, as Find's History rows do).
--
-- 0.354.0 kept the rows in the roster's memory for 30 minutes, from its own
-- window's list; the user, 2026-12-07: "the sessions don't show long enough".
-- Every reload of Simul (a release, a revive) forgot them, a close during a
-- reload was never seen, and a window without a Simul pane reported nothing.
-- Since 0.359.0 the primary host VM keeps them (host.luau `look_closed`), from
-- `tern inspect` of every open window and the background look's agents of the
-- closed windows:
--   * `live`: each omp pane's session file that runs, with its pane, title
--     and folder. A file that left it closed when two settled looks miss its
--     pane, or when its pane stayed with no running omp on that file for
--     EXIT_S (an exit in place; a restart resumes within that). A pane that
--     runs another file closed nothing (a handoff, a rewind).
--   * The kv value (Contracts.RECENT_CLOSED_KEY) holds the rows, `live` and
--     `seq`, so the first looks after a reload or a Tern restart find what
--     closed in between, with that look's time.
--   * A row goes when its session runs again anywhere (a resume), after
--     KEEP_S, past MAX, or when you clear the rows.
-- Each row has an `id` from `seq`. The rosters read the value (`rows`); what
-- you did with the line in any Simul pane is in shared keys: the rows an open
-- fold drew are seen (another one is new, and the line is louder), and the rows
-- Clear took are cleared. A line lists the shown spheres alone, so each is a
-- high water mark (Contracts.RECENT_CLOSED_SEEN_KEY, _CLEARED_KEY: every row
-- up to it) and the ids above it (_SEEN_IDS_KEY, _CLEARED_IDS_KEY): the mark
-- stays under a row that no line has listed (`mark_rows`).
--
-- No `tern` call: the host and the rosters pass values in; `mark` writes a
-- mark through the api it gets.

local C = require("./contracts")
local Kv = require("./kv")

local RecentClosed = {}

RecentClosed.KEEP_S = 24 * 60 * 60 -- how long a row stays
RecentClosed.MAX = 20 -- the most rows kept (the newest)
RecentClosed.SHOWN = 5 -- rows the open fold shows before "N more"
RecentClosed.EXIT_S = 30 -- a pane with no running omp on its file this long closed it
RecentClosed.WINDOWS_MAX = 40 -- the most window keys `windows` names
RecentClosed.LIVE_MAX = 400 -- the most live sessions kept: a guard on the value's size
local TITLE_MAX = 160

-- `landing` and `pane`: a row this roster draws for its own close before the
-- host's rows have it (RecentClosed.merge; id 0, so no mark counts it).
export type Row = { id: number, file: string, title: string, cwd: string, at: number, landing: LandingState?, pane: number? }
-- A close this roster made, from the close to the host's row (RecentClosed.land).
export type LandingState = "held" | "sent" | "closed"
export type Landing = { file: string, title: string, cwd: string, pane: number, at: number, state: LandingState, cleared: boolean?, hosted: boolean?, row: boolean? }
-- `window`: the window whose look saw it last, open or closed (nil: a value
-- from before this was kept).
export type Live = { pane: number, title: string, cwd: string, idle_at: number?, window: string? }
-- `key` changes when any of the four stored values does.
export type Marks = { seen: number, cleared: number, seen_ids: { [number]: boolean }, cleared_ids: { [number]: boolean }, key: string }
-- One pane of an inspect answer (Tern's `omp_session_file`, `exited`, `title`
-- and `cwd`), or of the background look (a running omp of a closed window).
-- `window`: the key of the window that answered with it; `background`: from the
-- background look of that window, which had closed.
export type Pane = { pane: number, file: string?, exited: boolean, title: string, cwd: string, background: boolean?, window: string? }
-- The background looks: `gen` counts the ones that finished well; `answered`
-- the window keys the last one got an answer for (sessions, or "no window").
-- `inspected`: the open windows this look inspected (a pane last seen in a
-- closed window that opened again counts its misses per look then).
export type Background = { gen: number, answered: { [string]: boolean }, inspected: { [string]: boolean } }

-- The host's model: nil until `restore` (a VM that is not primary has none).
-- `rev` grows with each value written (the rosters draw again when it moves);
-- `dirty` holds a change the last write did not store; `gone` counts the
-- settled looks that missed a live file's pane (not kept in kv).
-- `ask`: a closed window's pane missed once, so a background look is due now.
type Model = { rows: { Row }, live: { [string]: Live }, seq: number, rev: number, dirty: boolean, gone: { [string]: { n: number, gen: number } }, ask: boolean }
local model: Model? = nil
-- When a script closed the pane a file ran in (RecentClosed.shut), by file.
-- Outside `model`: a restore keeps it. The value holds it in the file's `live`
-- entry (`shut`), for a VM that reloads before EXIT_S ends.
local shut: { [string]: number } = {}

local function str(v: any, max: number?): string?
	if type(v) ~= "string" then
		return nil
	end
	return if max ~= nil and #v > max then string.sub(v, 1, max) else v
end

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v > -math.huge and v < math.huge
end

-- The valid rows of a stored value younger than KEEP_S at `now`, newest first.
local function read_rows(raw: any, now: number): { Row }
	local out: { Row } = {}
	if type(raw) ~= "table" or raw.schema ~= C.SCHEMA or type(raw.rows) ~= "table" then
		return out
	end
	for _, r in raw.rows do
		if type(r) == "table" then
			local file, title, cwd = str(r.file), str(r.title, TITLE_MAX), str(r.cwd)
			if file ~= nil and file ~= "" and title ~= nil and cwd ~= nil and finite(r.at) and finite(r.id)
				and now - r.at <= RecentClosed.KEEP_S then
				table.insert(out, { id = r.id, file = file, title = title, cwd = cwd, at = r.at, pane = if finite(r.pane) then r.pane else nil })
			end
		end
	end
	table.sort(out, function(a: Row, b: Row): boolean
		return a.id > b.id
	end)
	return out
end

-- A stored list of ids as a set, added to `into` (not a list: nothing).
local function id_set(raw: any, into: { [number]: boolean }): { [number]: boolean }
	if type(raw) == "table" then
		for _, id in raw do
			if finite(id) then
				into[id] = true
			end
		end
	end
	return into
end

local function sorted_ids(set: { [number]: boolean }): { number }
	local out: { number } = {}
	for id in set do
		table.insert(out, id)
	end
	table.sort(out)
	return out
end

-- The marks from the stored values of their keys (none: zero, no ids).
function RecentClosed.marks(seen: any, cleared: any, seen_ids: any, cleared_ids: any): Marks
	local s: number = if finite(seen) then seen else 0
	local c: number = if finite(cleared) then cleared else 0
	local sids, cids = id_set(seen_ids, {}), id_set(cleared_ids, {})
	return { seen = s, cleared = c, seen_ids = sids, cleared_ids = cids,
		key = s .. ":" .. c .. ":" .. table.concat(sorted_ids(sids), ",") .. ":" .. table.concat(sorted_ids(cids), ",") }
end

function RecentClosed.seen(marks: Marks, id: number): boolean
	return id <= marks.seen or marks.seen_ids[id] == true
end

local function is_cleared(marks: Marks, id: number): boolean
	return id <= marks.cleared or marks.cleared_ids[id] == true
end

-- The host ----------------------------------------------------------------------

-- Whether this VM holds the model (it is the primary and restored it).
function RecentClosed.restored(): boolean
	return model ~= nil
end

-- Starts the model from the kv value at `now` (nil or invalid: empty).
function RecentClosed.restore(raw: any, now: number)
	local live: { [string]: Live } = {}
	local valid = type(raw) == "table" and raw.schema == C.SCHEMA
	if valid and type(raw.live) == "table" then
		for _, k in raw.live do
			if type(k) == "table" then
				local file, title, cwd = str(k.file), str(k.title, TITLE_MAX), str(k.cwd)
				if file ~= nil and file ~= "" and title ~= nil and cwd ~= nil and finite(k.pane) then
					live[file] = { pane = k.pane, title = title, cwd = cwd, idle_at = if finite(k.idle_at) then k.idle_at else nil, window = str(k.window) }
					if finite(k.shut) then
						shut[file] = shut[file] or k.shut
					end
				end
			end
		end
	end
	local rows = read_rows(raw, now)
	local seq = if valid and finite(raw.seq) then raw.seq else 0
	for _, r in rows do
		seq = math.max(seq, r.id)
	end
	model = { rows = rows, live = live, seq = seq, rev = if valid and finite(raw.rev) then raw.rev else 0, dirty = false, gone = {}, ask = false }
end

-- The VM is no longer primary: the next tenure restores from kv.
function RecentClosed.unload()
	model = nil
end

-- The next kv value (the rows, every live session, `seq`, the next rev).
function RecentClosed.value(): any
	local m = model
	if m == nil then
		return nil
	end
	local rows = {}
	for _, r in m.rows do
		table.insert(rows, { id = r.id, file = r.file, title = r.title, cwd = r.cwd, at = r.at, pane = r.pane })
	end
	local live = {}
	for file, k in m.live do
		table.insert(live, { file = file, pane = k.pane, title = k.title, cwd = k.cwd, idle_at = k.idle_at, window = k.window, shut = shut[file] })
	end
	table.sort(live, function(a: any, b: any): boolean
		return a.file < b.file
	end)
	while #live > RecentClosed.LIVE_MAX do
		table.remove(live)
	end
	m.rev += 1
	return { schema = C.SCHEMA, rev = m.rev, seq = m.seq, rows = rows, live = live }
end

-- A script closed the pane this file ran in at `closed_at`, which the host
-- knows before its window answers: a look that lists no such pane EXIT_S later
-- closes it (a bring starts the session again in that time).
function RecentClosed.shut(file: string, closed_at: number)
	local m = model
	if m ~= nil and m.live[file] ~= nil and shut[file] ~= closed_at then
		m.dirty = true
	end
	shut[file] = closed_at
end

-- The window keys the live sessions name, sorted, at most WINDOWS_MAX.
function RecentClosed.windows(): { string }
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, k in (if model ~= nil then model.live else {}) do
		if k.window ~= nil and not seen[k.window] then
			seen[k.window] = true
			table.insert(out, k.window)
		end
	end
	table.sort(out)
	while #out > RecentClosed.WINDOWS_MAX do
		table.remove(out)
	end
	return out
end

-- Whether a closed window's pane missed once since the last call: the host
-- then runs the background look at once.
function RecentClosed.take_ask(): boolean
	local m = model
	if m == nil or not m.ask then
		return false
	end
	m.ask = false
	return true
end

-- The host stored the value (`ok`), or the write failed and the next look
-- writes again.
function RecentClosed.stored(ok: boolean)
	local m = model
	if m ~= nil then
		m.dirty = not ok
	end
end

-- One host look at `now`: every pane Tern has (`panes`, all windows) and the
-- rosters' marks. A pane Tern does not list closed its file when two looks in
-- a row miss it, each with new evidence: a look is new evidence for a pane of
-- an open window (each look inspects them again), but for a closed window's
-- pane only a background look that answered for its window is (`bg`; a probe
-- of one window can fail inside a look that succeeds). `settled` false (the
-- open windows changed, and no background look has started since) counts no
-- miss. Whether the kv value must be written.
function RecentClosed.note(panes: { Pane }, marks: Marks, now: number, settled: boolean, bg: Background): boolean
	local m = model
	if m == nil then
		return false
	end
	local changed = m.dirty
	local running: { [string]: Pane } = {}
	local by_pane: { [number]: Pane } = {}
	for _, p in panes do
		by_pane[p.pane] = p
		if p.file ~= nil and p.file ~= "" and not p.exited then
			running[p.file] = p
		end
	end
	local function close(file: string, k: Live)
		for _, r in m.rows do
			if r.file == file then
				return
			end
		end
		m.seq += 1
		table.insert(m.rows, 1, { id = m.seq, file = file, title = k.title, cwd = k.cwd, at = now, pane = k.pane })
	end
	local live: { [string]: Live } = {}
	local gone: { [string]: { n: number, gen: number } } = {}
	for file, k in m.live do
		if running[file] == nil then
			local p = by_pane[k.pane]
			if p == nil then
				-- Tern lists the pane no more: in two settled looks with new
				-- evidence, it closed.
				local was = m.gone[file]
				local n = if was ~= nil then was.n else 0
				if settled and (k.window == nil or bg.inspected[k.window]
					or (bg.answered[k.window] and (was == nil or was.gen ~= bg.gen))) then
					n += 1
				end
				if n >= 2 or (shut[file] ~= nil and now - shut[file] >= RecentClosed.EXIT_S) then
					close(file, k)
					changed = true
				else
					live[file] = k
					gone[file] = { n = n, gen = bg.gen }
					-- A closed window's pane missed once: the next background look
					-- confirms it (RecentClosed.take_ask), not the five-minute one.
					if k.window ~= nil and not bg.inspected[k.window] and n == 1 and (was == nil or was.n == 0) then
						m.ask = true
					end
				end
			elseif p.file ~= nil and p.file ~= "" and p.file ~= file and not p.exited then
				-- The pane runs another file: a handoff or a rewind closed nothing.
				changed = true
			elseif k.idle_at ~= nil and now - k.idle_at >= RecentClosed.EXIT_S then
				-- No omp ran this file in its pane for EXIT_S: an exit in place.
				close(file, k)
				changed = true
			else
				live[file] = { pane = k.pane, title = k.title, cwd = k.cwd, idle_at = k.idle_at or now, window = k.window }
				changed = changed or k.idle_at == nil
			end
		end
	end
	m.gone = gone
	for file, p in running do
		local title = string.sub(p.title, 1, TITLE_MAX)
		local window = p.window
		-- A stored background row is no sign that it runs again.
		if not p.background and shut[file] ~= nil then
			shut[file] = nil
			changed = true
		end
		local was = m.live[file]
		if was == nil or was.pane ~= p.pane or was.title ~= title or was.cwd ~= p.cwd or was.idle_at ~= nil or was.window ~= window then
			changed = true
		end
		live[file] = { pane = p.pane, title = title, cwd = p.cwd, window = window }
	end
	m.live = live
	-- A row goes when its session runs again, when Clear took it, after KEEP_S,
	-- and past MAX.
	for i = #m.rows, 1, -1 do
		local r = m.rows[i]
		if running[r.file] ~= nil or is_cleared(marks, r.id) or now - r.at > RecentClosed.KEEP_S or i > RecentClosed.MAX then
			table.remove(m.rows, i)
			changed = true
		end
	end
	return changed
end

-- The rosters -------------------------------------------------------------------

-- Raises a mark (`key`: Contracts.RECENT_CLOSED_SEEN_KEY or _CLEARED_KEY) to
-- `id`: a high water mark, so a write never lowers it, and a mark that cannot
-- be read is not written. Whether the mark holds `id` now.
function RecentClosed.mark(api: any, key: string, id: number): boolean
	local ok, raw = pcall(api.kv.get, key)
	if not ok then
		return false
	end
	if finite(raw) and raw >= id then
		return true
	end
	return (pcall(Kv.shared, api, key, id))
end

-- Marks the rows `ids` (those one line listed) seen or cleared. The mark
-- (`key`) rises to the highest of them under every row that is not one, so a
-- row of a hidden sphere stays as it was; the ids above it go in `ids_key`,
-- less those of rows that are gone. Whether kv took it.
function RecentClosed.mark_rows(api: any, key: string, ids_key: string, ids: { number }, now: number): boolean
	if #ids == 0 then
		return true
	end
	local ok_rows, raw = pcall(api.kv.get, C.RECENT_CLOSED_KEY)
	local ok_high, high = pcall(api.kv.get, key)
	if not (ok_rows and ok_high) then
		return false
	end
	local mark: number = if finite(high) then high else 0
	local rows = read_rows(raw, now)
	local top = mark
	-- The list of another window's Clear a moment ago stays (Kv.change).
	local stored = Kv.change(api, ids_key, function(list: any): any
		local had = id_set(list, {})
		local set = id_set(ids, table.clone(had))
		local floor = math.huge
		for _, r in rows do
			if r.id > mark and not set[r.id] then
				floor = math.min(floor, r.id)
			end
		end
		for id in set do
			if id < floor then
				top = math.max(top, id)
			end
		end
		local above: { [number]: boolean } = {}
		for _, r in rows do
			if r.id > top and set[r.id] then
				above[r.id] = true
			end
		end
		local keep = sorted_ids(above)
		return if table.concat(keep, ",") == table.concat(sorted_ids(had), ",") then Kv.KEEP else keep
	end)
	return stored and (top == mark or RecentClosed.mark(api, key, top))
end

-- The marks as stored (a key that cannot be read: zero, no ids).
function RecentClosed.read_marks(api: any): Marks
	local function get(key: string): any
		local ok, value = pcall(api.kv.get, key)
		return if ok then value else nil
	end
	return RecentClosed.marks(get(C.RECENT_CLOSED_SEEN_KEY), get(C.RECENT_CLOSED_CLEARED_KEY),
		get(C.RECENT_CLOSED_SEEN_IDS_KEY), get(C.RECENT_CLOSED_CLEARED_IDS_KEY))
end

-- The rows a roster shows at `now`: the stored rows Clear did not take,
-- newest first.
function RecentClosed.rows(raw: any, marks: Marks, now: number): { Row }
	local out: { Row } = {}
	for _, r in read_rows(raw, now) do
		if not is_cleared(marks, r.id) then
			table.insert(out, r)
		end
	end
	return out
end

-- The highest id of the first `n` rows (0: none).
function RecentClosed.top(rows: { Row }, n: number): number
	local top = 0
	for i = 1, math.min(n, #rows) do
		top = math.max(top, rows[i].id)
	end
	return top
end

-- The folders of the stored rows and of the landings (the spheres need them).
function RecentClosed.folders(api: any, lands: { [string]: any }?, now: number): { string }
	local ok, raw = false, nil
	-- A test of lib/search.luau alone has no `tern`.
	if api ~= nil then
		ok, raw = pcall(api.kv.get, C.RECENT_CLOSED_KEY)
	end
	local out: { string } = {}
	for _, r in read_rows(if ok then raw else nil, now) do
		if r.cwd ~= "" then
			table.insert(out, r.cwd)
		end
	end
	for _, l in lands or {} do
		if l.cwd ~= "" then
			table.insert(out, l.cwd)
		end
	end
	return out
end

-- The rows of `rows` whose close Clear took here while it was a landing: the
-- host has them now, so their ids can be marked cleared (`mark_rows`). A row of
-- the session in another pane is a later close: the landing goes, and the row
-- shows.
function RecentClosed.cleared_landings(lands: { [string]: Landing }, rows: { Row }): { number }
	local ids: { number } = {}
	for _, r in rows do
		local l = lands[r.file]
		if l ~= nil and l.cleared then
			if r.pane ~= nil and r.pane ~= l.pane then
				lands[r.file] = nil
			else
				l.hosted = true
				table.insert(ids, r.id)
			end
		end
	end
	return ids
end

-- A row's session (roster.luau past_session, for its resume).
function RecentClosed.lookup(raw: any, file: string, now: number): Row?
	for _, r in read_rows(raw, now) do
		if r.file == file then
			return r
		end
	end
	return nil
end

-- Landings --------------------------------------------------------------------
-- The host finds a close only when two settled looks miss its pane, 10 to
-- 30 s after the window closed it, and a close with an undo goes only when its
-- undo time ends (lib/close_undo.luau). The user, 2026-12-09: "When I close a
-- card it takes a while before the line appears under the closed section of
-- the idle line. It would be nice if it appeared immediately with an
-- animation". So the roster draws its own close as a row (a landing) from
-- the moment of the close (roster.luau `sheet_confirm`), until the host's
-- rows have its file:
--   * `held`: the close waits for its undo time; a tap on the row undoes it.
--   * `sent`: the close went to the window; the row waits with a spinner.
--   * `closed`: the window closed it; a tap resumes it (roster.luau
--     `resume_session` finds the landing).
-- A landing goes when the close comes back (an undo, a refusal: `landed`),
-- when the host's rows have its file, when its session runs again in another
-- pane (a resume), or LAND_S after the close when the host's rows never have
-- it. Clear takes the landings that are no longer held: each then hides its
-- host row in this roster (`cleared`) while the host keeps it.
-- The window answers a close of a closed window's row when its script starts,
-- and `tern close` can still fail or refuse. Such a landing is `sent` while the
-- row is listed, and goes if the row still is LISTED_S after the send (longer
-- than the script's limit). A row also leaves the list when no look answers or
-- its window opens again, so after that it stays `sent` until the window says
-- that its script closed the pane (Contracts.BACKGROUND_CLOSED_KEY) or the
-- host's row takes its place.
RecentClosed.LAND_S = 120
RecentClosed.LISTED_S = 30

-- A landing for the close of `pane` (`state`): its file from the agent's feed
-- (`agent.session_file`), else the host's live session of that pane in `raw`
-- (a background agent); its title and folder as the host's row will have them
-- when the host knows the file. A close the roster lands already only moves
-- on to `state`. Whether a landing came (false: an update, or no file known).
function RecentClosed.land(lands: { [string]: Landing }, raw: any, pane: number, agent: any?, state: LandingState, now: number): boolean
	for _, l in lands do
		if l.pane == pane and not l.cleared then
			-- A held close waits for a clock that later closes start again.
			if l.state == "held" and state == "sent" then
				l.at = now
			end
			l.state = state
			return false
		end
	end
	local file = if agent ~= nil then str(agent.session_file) else nil
	local live = if type(raw) == "table" and raw.schema == C.SCHEMA and type(raw.live) == "table" then raw.live else {}
	local found: any = nil
	for _, k in live do
		if type(k) == "table" and str(k.file) ~= nil and (if file ~= nil then k.file == file else k.pane == pane) then
			found = k
			break
		end
	end
	local path = file or (if found ~= nil then str(found.file) else nil)
	if path == nil or path == "" then
		return false
	end
	local title = str(found and found.title, TITLE_MAX) or str(agent and agent.title, TITLE_MAX) or ""
	local cwd = str(found and found.cwd) or str(agent and agent.cwd) or ""
	lands[path] = { file = path, title = title, cwd = cwd, pane = pane, at = now, state = state }
	return true
end

-- The close of `pane` moved on to `state`, or came back (nil: its landing goes).
function RecentClosed.landed(lands: { [string]: Landing }, pane: number, state: LandingState?)
	for file, l in lands do
		if l.pane == pane and not l.cleared then
			if state == nil then
				lands[file] = nil
			else
				l.state = state
			end
		end
	end
end

-- Clear: the landings the line listed (`panes`) that are no longer held hide
-- from now on.
function RecentClosed.clear(lands: { [string]: Landing }, panes: { [number]: boolean })
	for _, l in lands do
		if l.state ~= "held" and panes[l.pane] then
			l.cleared = true
		end
	end
end

-- A landing's closed session, for its resume (nil: none).
function RecentClosed.landing(lands: { [string]: Landing }, file: string): Landing?
	local l = lands[file]
	return if l ~= nil and l.state == "closed" and not l.cleared then l else nil
end

-- The rows the line draws at `now`: the landings, newest first, then the
-- host's `rows` (newest first) less the files a landing has. `runs`: the
-- listed agents' session files, each with its pane; `listed`: the panes of the
-- listed rows of closed windows; `closed`: when a script closed each such
-- pane, by its id as text. Prunes `lands` as the
-- comment above says.
function RecentClosed.merge(lands: { [string]: Landing }, rows: { Row }, now: number, runs: { [string]: number }, listed: { [number]: boolean }?, closed: { [string]: any }?): { Row }
	local hosted: { [string]: boolean } = {}
	for _, r in rows do
		hosted[r.file] = true
	end
	local out: { Row } = {}
	for file, l in lands do
		if l.state ~= "held" and listed ~= nil then
			if listed[l.pane] then
				l.state, l.row = "sent", true
				if now - l.at > RecentClosed.LISTED_S then
					lands[file] = nil
					continue
				end
			elseif l.row then
				local at = if closed ~= nil then closed[tostring(l.pane)] else nil
				l.state = if type(at) == "number" and at >= l.at then "closed" else "sent"
			end
		end
		if l.state ~= "held" and hosted[file] and not l.cleared then
			lands[file] = nil
		elseif l.state ~= "held" and not hosted[file] and (l.hosted or now - l.at > RecentClosed.LAND_S or (runs[file] ~= nil and runs[file] ~= l.pane)) then
			lands[file] = nil
		else
			l.hosted = l.hosted or hosted[file]
			if not l.cleared then
				table.insert(out, { id = 0, file = file, title = l.title, cwd = l.cwd, at = l.at, landing = l.state, pane = l.pane })
			end
		end
	end
	table.sort(out, function(a: Row, b: Row): boolean
		return if a.at ~= b.at then a.at > b.at else a.file < b.file
	end)
	for _, r in rows do
		if lands[r.file] == nil then
			table.insert(out, r)
		end
	end
	return out
end

return RecentClosed
