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
local function after(quiet_since: number, at: number): boolean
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
	return entry.at, not working and after(quiet_since, entry.at)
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
			entry.needs = entry.working ~= true and type(entry.since) == "number" and after(entry.since, at)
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

-- kv `background_done` without its day-old and malformed entries (the host
-- half has applied them).
local function kept(raw: any, now: number): { [string]: number }
	local done: { [string]: number } = {}
	if type(raw) == "table" then
		for key, at in raw do
			if type(key) == "string" and type(at) == "number" and now - at < 86400 then
				done[key] = at
			end
		end
	end
	return done
end

-- kv `background_done` with `pane` marked done at `now`.
function Background.mark_done(raw: any, pane: number, now: number): { [string]: number }
	local done = kept(raw, now)
	done[tostring(pane)] = now
	return done
end

-- kv `background_done` without `pane`'s mark: `snooze_return` at `back`, or
-- a wake, returned its card (window `dismiss_pane`). A mark the host half
-- has not applied yet then never moves `seen`, so the card keeps needing
-- you; left in place, the next poll read it done again and the roster woke
-- it again 30 s later, while its cache was inside the alert time. With
-- `at`, the dismissal the wake judged, a newer mark stays.
function Background.unmark_done(raw: any, pane: number, now: number, at: number?): { [string]: number }
	local done = kept(raw, now)
	local key = tostring(pane)
	if at == nil or (done[key] ~= nil and done[key] <= at) then
		done[key] = nil
	end
	return done
end

-- When a pane marked done after `seen_at` (`done`: kv `background_done`) was
-- marked, or nil when it is not done for now: a roster drops it from needs
-- you before the host half's next look stores it.
function Background.done_at(done: any, pane: number, seen_at: number?): number?
	if type(done) ~= "table" then
		return nil
	end
	local at = done[tostring(pane)]
	return if type(at) == "number" and (seen_at == nil or at > seen_at) then at else nil
end

-- A host half that stops being the primary starts clean when it is again:
-- its next look merges what the other one stored. Tests start clean too.
function Background.reset()
	seen = {}
	Background.last = nil
end

return Background
