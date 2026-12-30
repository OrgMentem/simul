--!strict
-- When an agent in a closed window, or a parked pane Tern does not list,
-- needs you (0.133.0; user, 2026-11-16: a parked agent or one in a closed
-- window that needs you counts in needs you). Tern's `tern inspect` gives such
-- a pane only `working` and `quiet_ms`, with no waiting or alert state (probed
-- on the live Tern, 2026-11-16), and the host half looks at closed windows
-- every five minutes, too seldom to see each turn begin. So the rule uses the
-- quiet time: the agent needs you when it is quiet and went quiet after
-- `seen`, the moment the host half first saw it (its window had just closed)
-- or you marked it done. Output after `seen` means a turn ran and ended with
-- nobody looking. One quiet when first seen stays idle, as a live agent never
-- seen working does (simul.finished).
--
-- The host half notes each look and stores `seen` in what it publishes (kv
-- `background` for closed windows, kv `parked` for unlisted parked panes), so
-- it survives a reload and a change of the primary host: every look merges
-- the stored times first, the later one winning (`seen` only moves forward).
-- A roster's "done" writes kv `background_done` (pane -> when); the host half
-- moves `seen` forward from it on its next tick (`apply_done`) and stores the
-- look again, so the card leaves needs you.
--
-- A snooze of an unlisted parked card is in the same value, beside the
-- numbers, under "<pane>:snooze", and a read of its card under "<pane>:read".
-- Only the window half reads them, not the host half: `seen` does not move, so the card needs you again
-- when it wakes, and a read card stays in needs you.
--
-- Pure: no `tern` call.

local Background = {}

-- The kv key the rosters' "done" writes (Kv.shared: every window may).
Background.DONE_KEY = "background_done"

-- The scope of an unlisted parked pane's entry (closed windows use their key).
Background.PARKED = "parked"

-- Seconds of slack in "went quiet after seen": `quiet_ms` and the look's
-- clock are read at different instants, so the same quiet spell can read a
-- second later on the next look.
local SLACK_S = 2

-- By pane: epoch s it was first seen or marked done, and the scope it was
-- seen in (a closed window's key, or Background.PARKED).
local seen: { [number]: { at: number, scope: string } } = {}

-- Merges the `seen` times a look stored (`panes`: by pane key, each with
-- `seen` and, for a closed window, `window`); `scope` names the others.
function Background.merge(panes: any, scope: string?)
	if type(panes) ~= "table" then
		return
	end
	for key, entry in panes do
		local pane = tonumber(key)
		if pane ~= nil and type(entry) == "table" and type(entry.seen) == "number" then
			local at = seen[pane]
			local where = if type(entry.window) == "string" then entry.window else scope
			if where ~= nil and (at == nil or entry.seen > at.at) then
				seen[pane] = { at = entry.seen, scope = where }
			end
		end
	end
end

-- Whether a pane that went quiet at `quiet_since` did so after `at`.
function Background.after(quiet_since: number, at: number): boolean
	return quiet_since > at + SLACK_S
end

-- One pane of a look: its `seen` time and whether it needs you. `quiet_since`
-- is when it went quiet (now while it works); `scope` is where it was seen.
function Background.note(pane: number, now: number, working: boolean, quiet_since: number, scope: string): (number, boolean)
	local entry = seen[pane]
	if entry == nil then
		entry = { at = now, scope = scope }
		seen[pane] = entry
	end
	entry.scope = scope
	return entry.at, not working and Background.after(quiet_since, entry.at)
end

-- After a look of the scopes in `looked`: drops their panes it did not find
-- (`panes`), and the panes of a scope in `open` (a window open again: its
-- agents are live ones). Other scopes keep theirs until a look reaches them.
function Background.keep(panes: { [number]: boolean }, looked: { [string]: boolean }, open: { [string]: boolean }?)
	for pane, entry in seen do
		if (looked[entry.scope] and not panes[pane]) or (open ~= nil and open[entry.scope]) then
			seen[pane] = nil
		end
	end
end

-- The last look as the host half stores it (`found`: kv `background` panes by
-- pane key; `closed`: the closed windows' keys), for `refresh` after `done`.
Background.last = nil :: { found: { [string]: any }, closed: { string }, gone: { string } }?

-- `seen` and `needs` again for each row of `found`, after a `done`.
function Background.refresh(found: { [string]: any }, now: number)
	for key, entry in found do
		local pane = tonumber(key)
		if pane ~= nil and type(entry) == "table" then
			local at = if seen[pane] ~= nil then seen[pane].at else now
			entry.seen = at
			entry.needs = entry.working ~= true and type(entry.since) == "number" and Background.after(entry.since, at)
		end
	end
end

-- The panes rosters marked done (kv `background_done`, pane key -> epoch s;
-- a roster may run in another VM than the host half that looks): each moves
-- `seen` forward. True when one did.
function Background.apply_done(raw: any): boolean
	if type(raw) ~= "table" then
		return false
	end
	local changed = false
	for key, at in raw do
		local pane = tonumber(key)
		local entry = if pane ~= nil then seen[pane] else nil
		if entry ~= nil and type(at) == "number" and at > entry.at then
			entry.at = at
			changed = true
		end
	end
	return changed
end

-- A snoozed card's own mark: when it was snoozed, its wake time (`alert`),
-- the `snooze_alert` setting then, and its crew's snooze group.
export type Snooze = { at: number, alert: string?, setting: string?, group: string?, panes: { number }? }

local function snooze_key(pane: number): string
	return tostring(pane) .. ":snooze"
end

-- A read has no other record, so it stays as long as its card can.
local READ_KEEP_S = 30 * 86400

-- kv `background_done` without its malformed entries, its day-old marks (the
-- host half has applied them; a snooze ends with the cache) and old reads.
local function kept(raw: any, now: number): { [string]: any }
	local done: { [string]: any } = {}
	if type(raw) == "table" then
		for key, value in raw do
			local at = if type(value) == "table" then value.at else value
			if type(key) == "string" and type(at) == "number"
				and now - at < (if string.find(key, ":read", 1, true) then READ_KEEP_S else 86400) then
				done[key] = value
			end
		end
	end
	return done
end

-- kv `background_done` with `pane` marked done at `now`, in place of a snooze.
function Background.mark_done(raw: any, pane: number, now: number): { [string]: any }
	local done = kept(raw, now)
	done[tostring(pane)] = now
	done[snooze_key(pane)] = nil
	return done
end

-- kv `background_done` with `pane` snoozed, or its snooze changed.
function Background.mark_snooze(raw: any, pane: number, snooze: Snooze, now: number): { [string]: any }
	local done = kept(raw, now)
	done[tostring(pane)] = nil
	done[snooze_key(pane)] = snooze
	return done
end

-- The pane's snooze in `done` (kv `background_done`), or nil.
function Background.snooze_of(done: any, pane: number): Snooze?
	local snooze = if type(done) == "table" then done[snooze_key(pane)] else nil
	return if type(snooze) == "table" and type(snooze.at) == "number" then snooze else nil
end

-- The snooze that still holds for the parked `entry` the host half stored: not
-- once the pane works again or a turn ended after it.
function Background.snoozed(done: any, pane: number, entry: any): Snooze?
	local snooze = Background.snooze_of(done, pane)
	if snooze == nil or entry.working == true or (type(entry.since) == "number" and Background.after(entry.since, snooze.at)) then
		return nil
	end
	return snooze
end

-- Only the file Tern named for the pane identifies a parked session.
local function session_id(file: any): string?
	return if type(file) == "string" then require("./move_panes").session_id(file) else nil
end

-- kv `background_done` with the card of `pane` read: `turn` is when the turn
-- it showed ended.
function Background.mark_read(raw: any, pane: number, turn: number, now: number, file: string?): { [string]: any }
	local done = kept(raw, now)
	done[tostring(pane) .. ":read"] = { at = now, turn = turn, session = session_id(file) }
	return done
end

-- The parked list can lag a window that already ruled this read out.
function Background.was_read(done: any, pane: number, entry: any, spell: any?): boolean
	local read = if type(done) == "table" then done[tostring(pane) .. ":read"] else nil
	if type(read) ~= "table" or type(read.turn) ~= "number" or entry.working == true
		or (type(entry.since) == "number" and Background.after(entry.since, read.turn)) then
		return false
	end
	if type(read.session) == "string" then
		local session = session_id(entry.file)
		if session ~= nil and session ~= read.session then return false end
	end
	return not (spell ~= nil and not spell.read and spell.parked_read_session == read.session
		and spell.parked_read_turn ~= nil and read.turn <= spell.parked_read_turn)
end

-- The marks above are made while Tern does not list a parked pane. Once it is
-- listed and idle again, its `since` spell takes each one made for the turn it
-- shows: not before that turn's work (`from_at`), nor before a turn that ended
-- at `turn_at`. `rows` are the states `simul.track` read. Returns the new map,
-- whether it changed, and by pane the time of each dismissal or snooze mark
-- the spell took or a newer reply ruled out. The caller removes those
-- (`unmark_done`), so a Return or a later poll without the transcript cannot
-- revive them. A read stays on the parked card. Keep its turn on the
-- spell too, so late facts can retire it without a later guess reviving it.
function Background.take_marks(since: any, rows: { any }, done: any): (any, boolean, { [number]: number })
	local out, changed = since, false
	local taken: { [number]: number } = {}
	if type(done) ~= "table" or next(done) == nil then
		return out, changed, taken
	end
	for _, row in rows do
		local key = tostring(row.pane)
		local entry = since[key]
		if row.remote or row.state ~= "idle" or entry == nil or entry.state ~= "idle" then
			continue
		end
		local began = entry.from_at or entry.at
		local turn_at = if row.guessed then nil else row.turn_at
		local snooze = Background.snooze_of(done, row.pane)
		local at: number? = if snooze ~= nil then snooze.at else Background.done_at(done, row.pane, nil)
		local read = done[key .. ":read"]
		local marked: any = nil
		if at ~= nil and at >= began then
			taken[row.pane] = at
			if at > (entry.dismissed_at or 0) and not (turn_at ~= nil and Background.after(turn_at, at)) then
				marked = table.clone(entry)
				marked.dismissed, marked.dismissed_at, marked.auto = true, at, nil
				marked.dismissed_alert = if snooze ~= nil then snooze.setting else nil
				marked.snoozed = if snooze ~= nil then true else nil
				marked.snoozed_at = if snooze ~= nil then at else nil
				marked.snooze_alert = if snooze ~= nil then snooze.alert else nil
				marked.snooze_group = if snooze ~= nil then snooze.group else nil
				marked.snooze_panes = if snooze ~= nil then snooze.panes else nil
			end
		end
		if type(read) == "table" and type(read.turn) == "number" and type(read.at) == "number" then
			-- Two sessions can share a quiet time. Compare against the read
			-- we judged, even when the spell already belonged to its successor.
			local prior = entry.parked_read_turn
			local same_session = entry.parked_read_session == read.session
			local session = if type(read.session) == "string" then session_id(row.omp_session_file)
				or (if row.guessed then nil else row.omp_session) else nil
			local other = (entry.program ~= nil and entry.program ~= "omp") or (session ~= nil and session ~= read.session)
			-- With no earlier spell, `at` only dates the first listing. An
			-- exact session and matching turn can still identify the card.
			local first = entry.from == nil and not entry.returned and session ~= nil and session == read.session
				and (row.omp_session == nil or row.omp_session == session)
				and turn_at ~= nil and math.abs(turn_at - read.turn) <= SLACK_S
			local fresh = (read.at >= began or first) and (if prior ~= nil then not same_session or read.turn > prior else not entry.read)
			-- The identity, like the turn time, can arrive after the read.
			if (fresh and (not other or not entry.read)) or (other and same_session and prior == read.turn and entry.read) then
				marked = marked or table.clone(entry)
				marked.parked_read_turn, marked.parked_read_session = read.turn, read.session
				marked.read = if not other and not (turn_at ~= nil and Background.after(turn_at, read.turn)) then true else nil
			end
		end
		if marked ~= nil then
			if not changed then
				out, changed = table.clone(since), true
			end
			out[key] = marked
		end
	end
	return out, changed, taken
end

-- kv `background_done` without `pane`'s mark: `snooze_return` at `back`, or
-- a wake, returned its card (window `dismiss_pane`). A mark the host half
-- has not applied yet then never moves `seen`, so the card keeps needing
-- you; left in place, the next poll read it done again and the roster woke
-- it again 30 s later, while its cache was inside the alert time. With
-- `at`, the dismissal the wake judged, a newer mark stays. A snooze goes by
-- the same rule.
function Background.unmark_done(raw: any, pane: number, now: number, at: number?): { [string]: any }
	local done = kept(raw, now)
	local key = tostring(pane)
	if at == nil or (done[key] ~= nil and done[key] <= at) then
		done[key] = nil
	end
	local snooze = Background.snooze_of(done, pane)
	if snooze ~= nil and (at == nil or snooze.at <= at) then
		done[snooze_key(pane)] = nil
	end
	return done
end

-- When a pane marked done after `seen_at` (`done`: kv `background_done`) was
-- marked, or nil when it is not done for now: a roster drops it from needs
-- you before the host half's next look stores it. The host might already
-- have seen a later quiet turn without applying the mark to `seen` yet.
function Background.done_at(done: any, pane: number, seen_at: number?, quiet_since: number?): number?
	if type(done) ~= "table" then
		return nil
	end
	local at = done[tostring(pane)]
	if type(at) ~= "number" or (seen_at ~= nil and at <= seen_at)
		or (type(quiet_since) == "number" and Background.after(quiet_since, at)) then return nil end
	return at
end

-- A host half that stops being the primary starts clean when it is again:
-- its next look merges what the other one stored. Tests start clean too.
function Background.reset()
	seen = {}
	Background.last = nil
end

return Background
