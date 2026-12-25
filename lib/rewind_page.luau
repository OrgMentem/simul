--!strict
-- The rewind page (0.414.0; user, 2026-12-15, of a page that found "no
-- message of yours" in a compacted session: "why is it a popup and not
-- tern's native approach?"): omp's own rewind page, shown on the card.
--
-- omp's `/rewind` page (role `omp.rewind`) is built from the session's whole
-- branch, not from the pane, so it holds the messages before a compaction or
-- a resume too (omp 19.6.1 `showUserMessageSelector`). The window opens it in
-- the agent's pane through the hold action `rewind-turn` of the newest row
-- that offers it (an answer offers it too: a pane that starts after a
-- compaction may hold no message of yours), reads it as the pane's top
-- surface (`cx.session:surface`) and stores it under Contracts.rewind_key;
-- the block copies each node (RewindPage.copy) into a takeover in the body's
-- place, so Tern's own omp styles draw it.
--
-- omp keeps the pick: a tap goes to omp as the node's own act (its
-- `rewind-pick`, a fork's note), ↑ ↓ and ← → go to omp as keys (`cx:run`),
-- and the page shows omp's own marks (`pick` on the outlined item, `drop` on
-- what the rewind takes out) from the read after each one. Rewind here sends
-- omp's own `rewind` once omp's pick is still the one shown; the page waits
-- for the feed to tell the branch moved (lib/rewound.luau), and the prompt
-- omp gives back fills the card's field as for a rewind made in the pane.
-- Cancel, Esc and every other way the page goes close omp's page too
-- (RewindPage.sync on the block; RewindPage.reap on the window for a block
-- that reloaded).
--
-- Probes (Tern 0.9.56, omp 19.6.1, 2026-12-15): a 240-step session's page
-- read whole in 46 ms (295 rows, 1,293 nodes); `cx:run(pane, "\27[A")` moved
-- omp's pick a step up, "\27[D" a message up.

local C = require("./contracts")
local U = require("./ui")
local Steps = require("./steps")
local require = require("./once")(function(path: string): any return (require(path)) end)

local RewindPage = {}

-- Messages of yours a first read copies, and how many more "Earlier
-- messages" adds; the rest of omp's page stays in omp until asked for.
RewindPage.FIRST = 4
RewindPage.MORE = 4
-- The nodes a read copies at most for FIRST messages (the newest message
-- always comes); each Earlier messages adds as many again.
RewindPage.NODES = 4000
-- The most rows a read copies, and the seconds it may take (os.clock):
-- it runs in a timer call of its own, where omp's surface reads (most of
-- this time) do not count against Tern's 50 ms, the Lua around them does.
RewindPage.ROWS = 120
RewindPage.READ_S = 0.025
-- Seconds the page waits for omp: its page to open, a rewind to show in the
-- feed. Past it the outcome is unknown (C11: still, with words).
RewindPage.WAIT_S = 20
-- Milliseconds a tap or a key waits for omp to move its pick before the page
-- reads omp's page anyway (omp moved nothing, or drew it late).
RewindPage.SETTLE_MS = 1500
-- Milliseconds after Rewind here past which omp's page still (or again)
-- open means omp did not rewind (it can ask for a summary first and, when
-- that is cancelled, show its page again).
RewindPage.REOPEN_MS = 3000

RewindPage.OPENING = "omp's rewind page is not open yet"
RewindPage.MOVED = "omp's pick moved: check it, then rewind"
RewindPage.CLOSED = "omp's rewind page closed"
RewindPage.UNKNOWN = "No answer from omp yet: check its pane before you rewind again"

-- What the window stores: omp's page from the first row it copied to the
-- end. `earlier`: messages of yours above the first row copied; `truncated`:
-- omp holds older turns it has not drawn yet (its `a` loads them); `pick`:
-- the node omp outlines; `counter`: omp's own place count (`3/240`).
export type Read = {
	schema: number, at: number, pane: number, req: string, sf: string,
	rows: { any }, users: number, earlier: number, truncated: boolean,
	pick: string?, counter: string?,
	-- Rows after the last one the read copied (a long turn after the pick),
	-- and your messages among them.
	later: number?,
	later_users: number?,
}

-- A move the page asks of omp (act `rewind-do`): a node's own act, or a key.
export type Op = { kind: "act", id: string, act: string } | { kind: "key", key: string }

-- What a pending ack waits for (lib/actions.luau `check_rewinds`): omp's
-- page to open (`open`), omp to move its pick after a move (`do`, `before`
-- the pick then), or the branch to move after Rewind here (`go`). `ms` is
-- tern.now() when it went; `at` epoch s.
-- `read`: a read of omp's page that was already open (no page of its own).
export type Check = { kind: "open" | "read" | "do" | "go", pane: number, at: number, ms: number, key: string, req: string, want: number, gen: string, before: string?, op: string?, sf: string? }

-- Window side --------------------------------------------------------------------------

local function each(node: any, fn: (any) -> boolean?)
	local stack = { node }
	while #stack > 0 do
		local n = table.remove(stack)
		if type(n) == "table" then
			if fn(n) == true then return end
			if type(n.c) == "table" then
				for i = #n.c, 1, -1 do
					table.insert(stack, n.c[i])
				end
			end
		end
	end
end

local function count(node: any): number
	local n = 0
	each(node, function() n += 1; return nil end)
	return n
end

local function role_of(node: any): string?
	return if type(node) == "table" and type(node.p) == "table" and type(node.p.role) == "string" then node.p.role else nil
end

local function top_of(surface: (opts: any) -> any, depth: number): any?
	local ok, t = pcall(surface, { as = "table", root = "main", depth = depth, nodes = 5000 })
	return if ok and type(t) == "table" and type(t.surface) == "table" then t else nil
end

-- omp's own rewind page's id while it is the pane's top surface.
function RewindPage.overlay(surface: (opts: any) -> any): string?
	local t = top_of(surface, 0)
	return if t ~= nil and t.surface.role == "omp.rewind" and type(t.surface.id) == "string" then t.surface.id else nil
end

local function offers_rewind(row: any): boolean
	local a = if type(row) == "table" and type(row.p) == "table" then row.p.actions else nil
	if type(a) ~= "table" or type(a.hold) ~= "table" then return false end
	for _, h in a.hold do
		if h == "rewind-turn" or (type(h) == "table" and h.id == "rewind-turn") then return true end
	end
	return false
end

-- Opens omp's own rewind page through the newest row that offers it (your
-- newest message, else omp's newest answer). `send` takes the event.
function RewindPage.open_overlay(surface: (opts: any) -> any, send: (ev: any) -> ()): (boolean, string?)
	if RewindPage.overlay(surface) ~= nil then return true, nil end
	local t = top_of(surface, 1)
	if t == nil or type(t.main) ~= "table" then
		return false, "its pane cannot be read"
	end
	local rows = if type(t.main.c) == "table" then t.main.c else {}
	local found: any = nil
	for i = #rows, 1, -1 do
		local row = rows[i]
		if offers_rewind(row) and (found == nil or role_of(row) == "omp.user") then
			found = row
			if role_of(row) == "omp.user" then break end
		end
	end
	if found == nil then return false, "omp offers no rewind in its pane" end
	send({ ev = "action", id = found.id, act = "rewind-turn", sf = t.surface.id })
	return true, nil
end

-- The node omp outlines on its page (`mark = "pick"`), within `depth`.
function RewindPage.pick_of(surface: (opts: any) -> any, depth: number?): string?
	local t = top_of(surface, depth or 4)
	if t == nil or t.surface.role ~= "omp.rewind" then return nil end
	local found: string? = nil
	each(t.main, function(n: any): boolean?
		if type(n.p) == "table" and n.p.mark == "pick" and type(n.id) == "string" then
			found = n.id
			return true
		end
		return nil
	end)
	return found
end

-- Whether node `id` of omp's page carries omp's pick.
function RewindPage.picked(surface: (opts: any) -> any, id: string): boolean
	local ok, t = pcall(surface, { as = "table", root = id, depth = 0, nodes = 1 })
	return ok and type(t) == "table" and type(t.main) == "table" and type(t.main.p) == "table" and t.main.p.mark == "pick"
end

-- omp's place count in its bar (`3/240`, `-/2`, `no matches`).
local function counter_of(surface: (opts: any) -> any): string?
	local ok, t = pcall(surface, { as = "table", root = "dock", depth = 64, nodes = 400 })
	if not ok or type(t) ~= "table" then return nil end
	local found: string? = nil
	each(t.dock or t.main, function(n: any): boolean?
		local spans = if n.k == "text" and type(n.p) == "table" then n.p.spans else nil
		if type(spans) == "table" and #spans == 1 and type(spans[1]) == "table" and type(spans[1].t) == "string" then
			local text = spans[1].t
			if string.match(text, "^[%d%-]+/%d+$") or text == "no matches" then
				found = text
				return true
			end
		end
		return nil
	end)
	return found
end

-- omp's page as the block shows it: from the `want`-th newest message of
-- yours (or omp's pick, when it is higher up) to the end, each row whole
-- until the node budget is spent. Nil and why when omp's page is not the
-- pane's top surface or cannot be read.
function RewindPage.read(surface: (opts: any) -> any, want: number): ({ sf: string, rows: { any }, users: number, earlier: number, truncated: boolean, pick: string?, counter: string?, layout: string, later: number, later_users: number }?, string?)
	local t = top_of(surface, 1)
	if t == nil or type(t.main) ~= "table" then
		return nil, "omp's pane cannot be read"
	end
	if t.surface.role ~= "omp.rewind" then
		return nil, RewindPage.OPENING
	end
	local rows = if type(t.main.c) == "table" then t.main.c else {}
	local users: { number } = {}
	local truncated = false
	for i, row in rows do
		local role = role_of(row)
		if role == "omp.user" then
			table.insert(users, i)
		elseif role == "omp.rewind.earlier" then
			truncated = true
		end
	end
	-- The row of omp's pick: its own mark, or a part's in it.
	-- (deep enough for a part in a fork's column, which may lie far from
	-- your newest message: the read centres on its row).
	local pick = RewindPage.pick_of(surface)
	if pick == nil then
		-- A long page cut before its end: omp's fork strips, newest first,
		-- each read on its own.
		for i = #rows, 1, -1 do
			if role_of(rows[i]) == "omp.rewind.strip" and type(rows[i].id) == "string" then
				local ok, got = pcall(surface, { as = "table", root = rows[i].id, depth = 4, nodes = 5000 })
				if ok and type(got) == "table" and type(got.main) == "table" then
					each(got.main, function(n: any): boolean?
						if type(n.p) == "table" and n.p.mark == "pick" and type(n.id) == "string" then
							pick = n.id
							return true
						end
						return nil
					end)
				end
				if pick ~= nil then break end
			end
		end
	end
	local pick_row: number? = nil
	if pick ~= nil then
		for i, row in rows do
			if row.id == pick or string.sub(pick, 1, #tostring(row.id) + 1) == tostring(row.id) .. "/" then
				pick_row = i
				break
			end
		end
	end
	local first = 1
	if #users > want then
		first = users[#users - want + 1]
	end
	if pick_row ~= nil and pick_row < first then
		first = pick_row
		for u = #users, 1, -1 do
			if users[u] <= pick_row then
				first = users[u]
				break
			end
		end
	end
	-- From omp's pick (else your newest message) both ways, a row at a time,
	-- until the node budget, the row cap or the time cap is spent: a long
	-- turn after the pick no longer reads whole (a 50 ms window hook does
	-- this read between Simul's own work; Tern pauses a hook that runs over).
	local anchor = math.max(first, math.min(pick_row or users[#users] or #rows, #rows))
	-- Half the budget goes after the anchor, half (and each Earlier
	-- messages' share) before it, so Earlier messages reaches further back
	-- however long the turn after the pick.
	local scale = math.max(1, want / RewindPage.FIRST)
	local nodes = { RewindPage.NODES / 2, RewindPage.NODES / 2 * scale }
	local cap = { RewindPage.ROWS // 2, math.floor(RewindPage.ROWS / 2 * scale) }
	local got: { [number]: any } = {}
	local lo, hi = anchor, anchor - 1
	local taken, began = 0, os.clock()
	local function take(i: number, way: number): boolean
		if cap[way] <= 0 then return false end
		local id = rows[i].id
		if type(id) ~= "string" then return true end
		local ok, read = pcall(surface, { as = "table", root = id, depth = 64, nodes = 5000 })
		local node = if ok and type(read) == "table" then read.main else nil
		if type(node) ~= "table" then return true end
		local spent = count(node)
		if spent > nodes[way] and taken > 0 then return false end
		nodes[way] -= spent
		cap[way] -= 1
		taken += 1
		got[i] = node
		return true
	end
	local forward, backward = anchor <= #rows, anchor - 1 >= first
	-- The time grows with Earlier messages as the caps do, so the caps stop
	-- the read (under Tern's 500 ms of wall time for one call).
	local time_cap = math.min(RewindPage.READ_S * scale, 0.2)
	while (forward or backward) and os.clock() - began < time_cap do
		if forward then
			if take(hi + 1, 1) then
				hi += 1
				forward = hi + 1 <= #rows
				-- The newest row came: what is left of its share goes back.
				if not forward then
					nodes[2] += math.max(0, nodes[1])
					cap[2] += math.max(0, cap[1])
				end
			else
				forward = false
			end
		end
		if backward then
			if take(lo - 1, 2) then
				lo -= 1
				backward = lo - 1 >= first
			else
				backward = false
			end
		end
	end
	local out: { any } = {}
	local from = #rows + 1
	for i = lo, hi do
		if got[i] ~= nil then
			table.insert(out, got[i])
			if i < from then from = i end
		end
	end
	local later, later_users = #rows - hi, 0
	for _, u in users do
		if u > hi then later_users += 1 end
	end
	local earlier = 0
	for _, u in users do
		if u < from then earlier += 1 end
	end
	-- A pick deeper than the scan above (a part in a fork's column) shows in
	-- the copied rows, which are whole.
	for _, row in out do
		each(row, function(n: any): boolean?
			if type(n.p) == "table" and n.p.mark == "pick" and type(n.id) == "string" then
				pick = n.id
				return true
			end
			return nil
		end)
	end
	local ids: { string } = {}
	for _, row in rows do table.insert(ids, tostring(row.id)) end
	return {
		sf = t.surface.id, rows = out, users = #users, earlier = earlier, truncated = truncated,
		pick = pick, counter = counter_of(surface), layout = table.concat(ids, ","), later = later, later_users = later_users,
	}, nil
end

-- The ids of omp's page's rows, as one string (a fork's strip or a load of
-- older turns changes it).
local function layout_of(surface: (opts: any) -> any): string?
	local t = top_of(surface, 1)
	if t == nil or type(t.main) ~= "table" then return nil end
	local ids: { string } = {}
	for _, row in (if type(t.main.c) == "table" then t.main.c else {}) do table.insert(ids, tostring(row.id)) end
	return table.concat(ids, ",")
end

-- The page each roster's store key (Contracts.rewind_key) stands for, on
-- the window: the block generation that opened it, the agent's pane and
-- omp's page id (nil until the first read); false once it closed. A window
-- that started since looks at the store once (RewindPage.reap).
-- `rows`: the ids of the rows the last read copied, so a move that only
-- moved omp's pick among them needs no new copy (RewindPage.poll).
type Owner = { gen: string, pane: number, sf: string?, rows: { [string]: boolean }?, layout: string? }
local owners: { [string]: Owner | false } = {}

-- A block opens omp's page for `key`.
function RewindPage.own(key: string, gen: string, pane: number)
	owners[key] = { gen = gen, pane = pane }
end

-- Whether the page `key` stands for is still wanted (not closed by its block).
function RewindPage.owns(key: string): boolean
	return owners[key] ~= false
end

-- Reads omp's page and stores it under `key` for request `req`.
function RewindPage.save(surface: (opts: any) -> any, key: string, pane: number, want: number, req: string, gen: string,
	set: (key: string, value: any) -> ()): (boolean, string?)
	if owners[key] == false then return false, RewindPage.CLOSED end
	local read, why = RewindPage.read(surface, want)
	if read == nil then return false, why end
	local value: any = read
	value.schema, value.at, value.pane, value.req, value.gen = C.SCHEMA, os.time(), pane, req, gen
	local stored, err = pcall(set, key, value)
	if not stored then
		return false, "Simul could not keep omp's page: " .. tostring(err)
	end
	local ids: { [string]: boolean } = {}
	for _, row in read.rows do ids[tostring(row.id)] = true end
	owners[key] = { gen = gen, pane = pane, sf = read.sf, rows = ids, layout = read.layout }
	return true, nil
end

-- Whether a pending check still belongs to the page `key` stands for: the
-- same agent's pane (a window that started since knows no owner yet).
function RewindPage.current(key: string, pane: number): boolean
	local o = owners[key]
	return o ~= false and (o == nil or o.pane == pane)
end

-- Whether omp's pick `pick` lies in a row the last read under `key` copied,
-- on the same page `sf` (a move then needs only the pick).
function RewindPage.holds(key: string, sf: string?, pick: string?, layout: string?): boolean
	local o = owners[key]
	if not o or o.rows == nil or sf == nil or o.sf ~= sf or pick == nil or layout == nil or o.layout ~= layout then return false end
	local row = string.match(pick, "^(main/[^/]+)")
	return row ~= nil and (o.rows :: { [string]: boolean })[row] == true
end

-- Closes the page `key` stands for: omp's Cancel when omp's page is open and
-- is the one this roster opened (or one it is still opening; `pane` when
-- the window does not know it), and the stored read goes.
-- Panes whose page closed while a rewind was on its way (omp may ask about
-- a summary first, and shows its page again when that is cancelled): until
-- this epoch s, omp's page that shows again there closes too.
local closing: { [number]: { ends: number, at: number, move: string? } } = {}
RewindPage.LINGER_S = 120

function RewindPage.close(key: string, pane: number?, surface_of: (pane: number) -> ((opts: any) -> any),
	send: (pane: number, ev: any) -> (), set: (key: string, value: any) -> (), linger: boolean?)
	local o = owners[key]
	owners[key] = false
	local at = if o then o.pane else pane
	if at ~= nil then
		local sf = RewindPage.overlay(surface_of(at))
		if sf ~= nil and (not o or o.sf == nil or o.sf == sf) then
			send(at, { ev = "action", id = "dock/0/actions/cancel", act = "cancel", sf = sf })
		end
		if linger then
			local Rewound = require("./rewound")
			closing[at] = { ends = os.time() + RewindPage.LINGER_S, at = os.time(), move = Rewound.move_key(at) }
		end
	end
	set(key, nil)
end

-- Closes omp's page where it shows again after a page closed mid-rewind
-- (RewindPage.close `linger`), unless a roster opened it since.
function RewindPage.linger(surface_of: (pane: number) -> ((opts: any) -> any), send: (pane: number, ev: any) -> (), now: number)
	if next(closing) == nil then return end
	local Rewound = require("./rewound")
	for pane, watch in table.clone(closing) do
		local owned = false
		for _, o in owners do
			if o and o.pane == pane then owned = true end
		end
		-- The rewind went through after all (its branch moved): omp's next
		-- page is the user's own.
		if now > watch.ends or owned or Rewound.moved_after(pane, watch.at, watch.move) then
			closing[pane] = nil
		else
			local sf = RewindPage.overlay(surface_of(pane))
			if sf ~= nil then
				send(pane, { ev = "action", id = "dock/0/actions/cancel", act = "cancel", sf = sf })
				closing[pane] = nil
			end
		end
	end
end

-- A rewind that was on its way when its page closed finished: omp's page
-- that shows next there is the user's own.
function RewindPage.settled(pane: number)
	closing[pane] = nil
end

-- Whether the page `key` stands for is omp's page `sf` (a receipt of an
-- earlier page must not close a newer one).
function RewindPage.is(key: string, sf: string?): boolean
	local o = owners[key]
	return o ~= nil and o ~= false and sf ~= nil and o.sf == sf
end

-- A page whose block is gone (a reload, a newer generation of the block):
-- `gen` is the block's generation now (its outbox), `load` reads the store
-- once after the window started, `close` closes the page.
function RewindPage.reap(key: string, gen: string?, load: () -> any, close: (pane: number) -> ())
	local o = owners[key]
	if o == nil then
		local v = load()
		o = if type(v) == "table" and type(v.gen) == "string" and type(v.pane) == "number"
			then { gen = v.gen, pane = v.pane, sf = if type(v.sf) == "string" then v.sf else nil } else false
		owners[key] = o
	end
	if o and gen ~= nil and o.gen ~= gen then
		close(o.pane)
	end
end

-- Reads that run in a timer call of their own (RewindPage.deferred): the
-- request ids whose read is on its way, and the outcome of each that ended.
local running: { [string]: boolean } = {}
local results: { [string]: { ok: boolean, why: string? } } = {}
-- The omp page each read began on.
local began_on: { [string]: string } = {}

-- The outcome of the read for request `req` once it ended; nil while it
-- runs, after `start` began it (`start` calls `done` with the outcome).
function RewindPage.deferred(req: string, start: (done: (boolean, string?) -> ()) -> (), sf: string?): (boolean?, string?)
	local result = results[req]
	if result ~= nil then
		results[req] = nil
		return result.ok, result.why
	end
	if running[req] then return nil, nil end
	running[req], began_on[req] = true, sf
	start(function(ok: boolean, why: string?)
		running[req] = nil
		results[req] = { ok = ok, why = why }
	end)
	return nil, nil
end

-- Whether request `req` started a read (on its way or ended).
function RewindPage.reading(req: string): boolean
	return running[req] ~= nil or results[req] ~= nil
end

-- Whether the read for `req` is still wanted (its check has not ended).
function RewindPage.wanted(req: string): boolean
	return running[req] == true
end

-- Whether the read for `req` ended and its outcome waits.
function RewindPage.ended(req: string): boolean
	return results[req] ~= nil
end

-- The omp page the read for `req` began on.
function RewindPage.read_on(req: string): string?
	return began_on[req]
end

-- Drops what is known of request `req`'s read: a late one writes nothing.
function RewindPage.forget(req: string)
	running[req], results[req], began_on[req] = nil, nil, nil
end

-- The keys a move sends to omp's page (pty input, as omp reads them).
RewindPage.KEYS = { up = "\27[A", down = "\27[B", left = "\27[D", right = "\27[C", a = "a" } :: { [string]: string }

-- Whether a pending check (Check) is over: "done" or "failed" with why, or
-- nil while it waits; a move that needs no new copy is done with omp's pick
-- and count as the third value. `read` reads and stores omp's page for the check's
-- request (true, or false and why); `moved` says whether the feed told a
-- branch move since epoch s `at`.
-- A read still on its way: wait, but not past WAIT_S (a read that never
-- ended, such as one Tern stopped, fails the check).
local function late(check: Check, now_s: number): boolean
	-- A read that ended in time counts, however late the poll comes.
	-- Only a read that began: a poll that comes late starts one instead.
	return now_s - check.at > RewindPage.WAIT_S and RewindPage.reading(check.req) and not RewindPage.ended(check.req)
end
local READ_LATE = "Simul could not read omp's page in time"

function RewindPage.poll(surface: (opts: any) -> any, check: Check, now_s: number, now_ms: number,
	read: () -> (boolean?, string?), moved: (at: number) -> boolean): (string?, string?, { pick: string?, counter: string? }?)
	local waited = now_ms - check.ms
	if check.kind == "open" or check.kind == "read" then
		if RewindPage.overlay(surface) == nil then
			-- A page that was open (or that this check saw open: its read
			-- began) closed meanwhile.
			if check.kind == "read" or RewindPage.reading(check.req) then return "failed", RewindPage.CLOSED end
			if now_s - check.at > RewindPage.WAIT_S then return "failed", "omp's rewind page did not open" end
			return nil, nil
		end
		if late(check, now_s) then return "failed", READ_LATE end
		local ok, why = read()
		if ok == nil then return nil, nil end
		return if ok then "done" else "failed", why
	elseif check.kind == "do" then
		local sf = RewindPage.overlay(surface)
		if sf == nil then return "failed", RewindPage.CLOSED end
		-- omp's pick before the move still has its mark: nothing moved yet
		-- (one node read, not the page).
		if waited < RewindPage.SETTLE_MS and check.before ~= nil and RewindPage.picked(surface, check.before :: string) then
			return nil, nil
		end
		if late(check, now_s) then return "failed", READ_LATE end
		-- omp only moved its pick among the rows the page holds: the page
		-- marks them itself (RewindPage.marked), with no new copy. A read
		-- this move started decides (its save changed the rows held).
		if check.op ~= "a" and not RewindPage.reading(check.req) then
			local pick = RewindPage.pick_of(surface)
			if RewindPage.holds(check.key, sf, pick, layout_of(surface)) then
				return "done", nil, { pick = pick, counter = counter_of(surface) }
			end
		end
		local ok, why = read()
		if ok == nil then return nil, nil end
		return if ok then "done" else "failed", why
	end
	if moved(check.at) then return "done", nil end
	if waited > RewindPage.REOPEN_MS and RewindPage.overlay(surface) ~= nil then
		return "failed", "omp did not rewind"
	end
	if now_s - check.at > RewindPage.WAIT_S then
		-- omp may still be asking (a summary of the branch): the outcome is
		-- unknown, and the page says so instead of a failure.
		return "failed", RewindPage.UNKNOWN
	end
	return nil, nil
end

-- Block side ---------------------------------------------------------------------------

-- omp's hold and right-click menus mean nothing in the copy; a click goes
-- back to omp as the node's own act (`rwp-act=<omp id>|<act>`).
local STRIP: { [string]: boolean } = { actions = true, hold = true, menu = true }

-- One node of omp's page as a node of the block: omp's id becomes its key
-- (a `.` would split Tern's dot path). A prop that names one of the node's
-- children by id (`section.head`, `card.head` and `end`, `message.avatar`)
-- gets the child itself, which Tern's builder adds and names: the copy's ids
-- are not omp's (probe: the raw id showed as text).
function RewindPage.copy(node: any): any
	local p: { [string]: any } = {}
	if type(node.p) == "table" then
		for k, v in node.p do
			if not STRIP[k] then p[k] = v end
		end
		local actions = node.p.actions
		if type(actions) == "table" and type(actions.click) == "string" and type(node.id) == "string" then
			p.actions = { click = "rwp-act=" .. node.id .. "|" .. actions.click }
		end
	end
	p.key = "o" .. (string.gsub(tostring(node.id), "%.", "_"))
	local named: { [string]: string } = {}
	for k, v in p do
		if type(v) == "string" and k ~= "key" and string.find(v, "/", 1, true) ~= nil then named[v] = k end
	end
	local kids: { any }? = nil
	local moved = false
	if type(node.c) == "table" then
		local list: { any } = {}
		for _, child in node.c do
			if type(child) == "table" then
				local prop = if type(child.id) == "string" then named[child.id] else nil
				if prop ~= nil then
					p[prop] = RewindPage.copy(child)
					moved = true
				else
					table.insert(list, RewindPage.copy(child))
				end
			end
		end
		kids = list
	end
	if moved then
		return U.builders().node(tostring(node.k), p, kids)
	end
	return U.node(tostring(node.k), p, kids)
end

-- What a rewind to omp's pick takes out, by omp's own marks: your messages,
-- omp's steps, the file edits among them; and whether the pick is a message
-- of yours (omp gives it back to its composer). `unsure`: an edit among
-- them still runs, or failed and may have landed all the same.
export type Takes = { messages: number, steps: number, edits: number, unsure: boolean, user: boolean }

-- A tool node's target: a string, or styled spans.
local function target_of(target: any): string?
	if type(target) == "string" then return target end
	if type(target) ~= "table" then return nil end
	local parts: { string } = {}
	for _, span in target do
		if type(span) == "table" and type(span.t) == "string" then table.insert(parts, span.t) end
	end
	return table.concat(parts)
end

function RewindPage.takes(rows: { any }): Takes
	local t: Takes = { messages = 0, steps = 0, edits = 0, unsure = false, user = false }
	for _, row in rows do
		each(row, function(n: any): boolean?
			local p = n.p
			local mark = if type(p) == "table" then p.mark else nil
			if mark ~= "pick" and mark ~= "drop" then return nil end
			if p.role == "omp.user" then
				t.messages += 1
				if mark == "pick" then t.user = true end
			elseif n.k == "tool" and mark == "drop" then
				-- omp keeps the step it goes on from.
				t.steps += 1
				local name = if type(p.name) == "string" then p.name else ""
				if not Steps.edit_call({ name = name, target = target_of(p.target) }) then return nil end
				if p.status == "error" or p.status == "running" or p.status == "pending" then
					t.unsure = true
				else
					t.edits += 1
				end
			end
			return nil
		end)
	end
	return t
end

-- What the block keeps of an open page beside its sheet (never saved: the
-- sheet is not, and a reload leaves the page closed; lib/view_state.luau).
export type Page = {
	data: Read?,
	-- The copies of each row, made once per read.
	copies: { any }?,
	takes: Takes?,
}

local pages: { [any]: Page } = setmetatable({}, { __mode = "k" }) :: any

function RewindPage.page(sheet: C.Sheet): Page
	local page = pages[sheet]
	if page == nil then
		page = {}
		pages[sheet] = page
	end
	return page
end

-- The small fields the sheet itself holds (Route.extra).
type Extra = {
	want: number?,
	-- The read or move in flight (its record id), and when it went.
	req: string?,
	req_at: number?,
	-- Rewind here in flight.
	going: string?,
	going_at: number?,
	-- Why the read failed (the body says it, with Try again), and why the
	-- last move or rewind failed (the bar says it, at its buttons: C17). A
	-- shake plays for each while it is new (`_at`).
	error: string?,
	error_at: number?,
	cause: string?,
	cause_at: number?,
	identity: C.Identity?,
	title: string?,
	-- Every step: ↑ ↓ step through omp's items; else they jump between your
	-- messages (omp's ← →).
	steps: boolean?,
}

local function extra(sheet: C.Sheet): Extra
	return sheet :: any
end

local PENDING: { [string]: boolean } = { sending = true, queued = true, confirming = true }

-- Whether the agent's card offers the rewind: an omp of this window at its
-- prompt or working, with no send of the card's on its way or in omp's
-- queue (omp drops its queue when it rewinds), as the prompt's pen
-- (lib/v_prompt.luau). A pane Tern hibernated offers it too: the rewind's
-- read wakes it (lib/rewind_card.luau `poll_wake`).
function RewindPage.can(agent: C.Agent?, draft: C.Draft?): boolean
	-- (The files that a rewind goes through are on the omp's own host.)
	if agent == nil or agent.window ~= nil or agent.remote ~= nil or (agent.program ~= nil and agent.program ~= "omp") or agent.parked
		or (agent.state ~= "idle" and agent.state ~= "working") then
		return false
	end
	return draft == nil or not (PENDING[draft.state] or require("./reply").newest_held(draft) ~= nil or draft.stopping or draft.after_turn
		or (draft.resend ~= nil and draft.resend.going ~= nil))
end

-- Whether the record begun at `at` waits past WAIT_S.
local function stalled(at: number?, now: number): boolean
	return at ~= nil and now - at > RewindPage.WAIT_S
end

local function open_sheet(ui: any): (C.Sheet?, Extra?)
	local sheet = ui.sheet
	if sheet == nil or sheet.kind ~= "rewind" then return nil, nil end
	return sheet, extra(sheet)
end

-- The body's path of the page's rows (for a reveal).
local LIST = "main.app.body.rwt.scroll.list"

local function note(bad: boolean, text: string, at: number?, now: number, key: string): any
	if bad then
		return U.div("ar-rw-note is-bad", { U.fail_glyph(at ~= nil and now - at < 2, at), U.text("", U.sentence(text), "t") }, key)
	end
	return U.div("ar-rw-note", { U.text("", U.sentence(text), "t") }, key)
end

-- The page in the body's place (C15 takeover) while the sheet `rewind` is
-- open; nil otherwise. Its bar follows Tern's own bar for omp's page on the
-- phone: ↑ ↓, omp's count, Prompts or Every step, Cancel at the bottom left
-- (the takeover's way back), Rewind here.
function RewindPage.takeover(ctx: C.ViewCtx): any?
	local sheet, x = open_sheet(ctx.ui)
	if sheet == nil or x == nil then return nil end
	-- The rewind on the card (lib/rewind_card.luau) draws on the card.
	if require("./rewind_card").is(sheet) then return nil end
	local page = RewindPage.page(sheet)
	local agent = if sheet.pane ~= nil then require("./model").by_pane(if ctx.list ~= nil then ctx.list.agents else nil, sheet.pane) else nil
	local title = if agent ~= nil then agent.title else (x.title or "Agent")
	local data, copies = page.data, page.copies
	local list: { any } = {}
	if data == nil or copies == nil then
		local why = x.error or (if x.req ~= nil and stalled(x.req_at, ctx.now) then "no answer from omp yet" else nil)
		if why ~= nil then
			table.insert(list, note(true, why, x.error_at, ctx.now, "error"))
			table.insert(list, U.button("retry", "Try again", "rwp-retry", { class = "ar-rw-more" }))
		else
			table.insert(list, U.div("ar-rw-note", { U.wait_spinner("Opening omp's rewind page"), U.text("", "Opening omp's rewind page", "t") }, "wait"))
		end
	else
		if data.earlier > 0 or data.truncated then
			local label = if data.earlier > 0 then "Earlier messages (" .. data.earlier .. ")" else "Earlier messages"
			table.insert(list, U.button("more", label, if x.req ~= nil then nil else "rwp-more", { class = "ar-rw-more" .. (if x.req ~= nil then " is-off" else "") }))
		end
		for _, copy in copies do
			table.insert(list, copy)
		end
		-- A long turn after omp's pick shows in part: moving the pick down
		-- reads on from there.
		local later = data.later or 0
		if later > 0 then
			table.insert(list, U.div("ar-rw-note ar-rw-later", { U.icon("chev"), U.text("", U.plural(later, "later step", "later steps") .. " not shown: move the pick down to read on", "t") }, "later"))
		end
	end
	local takes = page.takes
	local late = x.going ~= nil and stalled(x.going_at, ctx.now)
	local going = x.going ~= nil and not late
	local ready = data ~= nil and data.pick ~= nil and x.req == nil
	-- What the rewind takes out, the turn it stops, the cause of a failure.
	local band: { any } = {}
	if x.cause ~= nil then
		table.insert(band, note(true, x.cause, x.cause_at, ctx.now, "error"))
	elseif late then
		table.insert(band, note(false, "No answer yet: check omp's pane before you try again", nil, ctx.now, "late"))
	elseif takes ~= nil and data ~= nil and data.pick ~= nil then
		-- Your messages past the copy go too, unseen.
		local messages = takes.messages + (data.later_users or 0)
		local words = if messages == 0 then "Keeps every message of yours"
			elseif messages == 1 then "Takes out 1 message of yours"
			else "Takes out " .. messages .. " messages of yours"
		if takes.steps > 0 then words ..= " and " .. U.plural(takes.steps, "step", "steps") end
		if (data.later or 0) > 0 then words ..= ", and the steps after them" end
		local parts = { U.div("ar-rw-take", { U.icon("history"), U.text("", words .. "; omp keeps a copy", "t") }, "takes") }
		if agent ~= nil and agent.state == "working" then
			table.insert(parts, U.div("ar-rw-take is-warn", { U.icon("stop"), U.text("", "Stops the current turn", "t") }, "stops"))
		end
		local stay = Steps.edits_stay(takes.edits, takes.unsure or (data.later or 0) > 0)
		if stay ~= nil then
			table.insert(parts, U.div("ar-rw-take", { U.icon("file"), U.text("", stay, "t") }, "edits"))
		end
		table.insert(band, U.div("ar-rwt-takes", parts, "band"))
	end
	local moving = x.req ~= nil and data ~= nil
	local pad = U.div("ar-rwt-pad", {
		U.div("ar-rwt-steps", {
			U.ibutton("up", "chev-up", if x.steps then "Step up" else "Earlier message", if data ~= nil then "rwp-move=-1" else nil, "ar-rwt-step"),
			U.ibutton("down", "chev", if x.steps then "Step down" else "Later message", if data ~= nil then "rwp-move=1" else nil, "ar-rwt-step"),
		}, "steps"),
		U.el("span", { key = "at", class = "ar-rwt-at" .. (if moving then " is-moving" else "") }, {
			U.text("", if data ~= nil and data.counter ~= nil then (if x.steps then "step " else "turn ") .. data.counter else "", "t"),
		}),
		U.div("ar-rwt-seg", {
			U.el("button", { key = "p", class = "ar-rwt-opt" .. (if x.steps then "" else " is-on"), actions = { click = "rwp-mode=prompts" } }, { U.text("", "Prompts", "l") }),
			U.el("button", { key = "s", class = "ar-rwt-opt" .. (if x.steps then " is-on" else ""), actions = { click = "rwp-mode=steps" } }, { U.text("", "Every step", "l") }),
		}, "seg"),
	}, "pad")
	local acts = U.div("ar-rwt-acts", {
		U.button("cancel", "Cancel", "rwp-cancel", { class = "ar-rwt-cancel" }),
		U.div("ar-rwt-fill", {}, "fill"),
		U.el("button", {
			key = "go",
			class = "ar-btn is-primary ar-rwt-go" .. (if going then " is-flying" elseif not ready then " is-off" else ""),
			title = if going then "Rewinding" elseif not ready then "Pick a point first" else "Rewind to here",
			actions = if ready and not going then { click = "rwp-go" } else nil,
		}, { U.icon("rewind"), U.text("ar-btn-l", "Rewind here", "l"), U.keycap({ keys = { "⏎" } }) }),
	}, "acts")
	local bar: { any } = {}
	for _, node in band do table.insert(bar, node) end
	table.insert(bar, pad)
	table.insert(bar, acts)
	return U.div("ar-rwt", {
		U.div("ar-rwt-head", { U.icon("rewind"), U.text("ar-rwt-title", "Rewind", "t"), U.text("ar-rwt-sub", title, "s") }, "head"),
		U.div("ar-rwt-scroll", { U.div("ar-rwt-list" .. (if moving then " is-moving" else ""), list, "list") }, "scroll"),
		U.div("ar-rwt-bar", bar, "bar"),
	}, "rwt")
end

-- Acts --------------------------------------------------------------------------------

-- What the roster hands in (roster.luau is at Luau's local limit).
export type Hooks = {
	agent: (pane: number?) -> C.Agent?,
	draft: (pane: number) -> C.Draft?,
	identity: (agent: C.Agent) -> C.Identity,
	-- Asks the window (make_action): the record, or nil when it could not go.
	action: (act: C.ActKind, pane: number, identity: C.Identity?, payload: { [string]: any }) -> C.Action?,
	close: () -> (),
	reveal: (path: string, align: string?) -> (),
	-- The card's field takes the focus (the message omp gave back goes there).
	field: (agent: C.Agent) -> (),
	store: (key: string) -> any,
	roster_pane: number,
	note: ((url: string) -> ())?,
	render_later: (ms: number) -> (),
	now: () -> number,
	-- The rewind on the card (lib/rewind_card.luau): a closed card put in its
	-- place on screen as it opens, what the card's text does with it
	-- (lib/v_history.luau: `move`, `shown`, `again`, `went`, `undone`), the card's field taking the
	-- message omp gave back (Reply.fill_rewound; `linked`: omp's composer holds
	-- it too; `attached`: the message held images), and an Undo taking that
	-- untouched copy out again (Reply.unfill_rewound).
	place: (pane: number) -> (),
	text: (what: string, pane: number, step: number?) -> boolean?,
	fill: (agent: C.Agent, text: string, linked: boolean, attached: boolean?) -> boolean,
	unfill: (pane: number, text: string) -> (),
}

local STALE = "Simul is not updating; try again"

-- The pane whose omp page this roster opened, while its sheet is up
-- (RewindPage.sync closes omp's page when the sheet goes any other way).
local owned: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any
-- Rosters whose Rewind here is on its way (RewindPage.sync passes it on).
local going_of: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any

-- Publish the displayed pick, never an in-flight move. A card moves
-- locally; Every step moves only when omp answers. A redraw must not
-- restore a note the window cleared at the start of a new turn.
local noted: { [any]: { pane: number, req: string, pick: string | number } } = setmetatable({}, { __mode = "k" }) :: any

local function sync_note(ui: any, h: Hooks)
	local send = h.note
	if send == nil then return end
	local old = noted[h]
	local sheet = ui.sheet
	if sheet ~= nil and sheet.kind == "rewind" and sheet.pane ~= nil then
		local RC = require("./rewind_card")
		local card = RC.is(sheet)
		local data: any = if card then RC.data(sheet) else RewindPage.page(sheet).data
		local pick = if card then RC.pick(sheet) elseif data then data.pick else nil
		if data and pick ~= nil and (not card or data.rows[pick] ~= nil) then
			if old and old.pane == sheet.pane and old.req == data.req and old.pick == pick then return end
			noted[h] = { pane = sheet.pane, req = data.req, pick = pick }
			send("tern-simul://rewind-note/" .. h.roster_pane .. "/" .. sheet.pane .. "/" .. data.req .. "/" .. tostring(pick))
			return
		end
	end
	if old then
		noted[h] = nil
		send("tern-simul://rewind-note-clear/" .. h.roster_pane .. "/" .. old.pane)
	end
end

-- `going`: a rewind is on its way, and omp may show its page again after a
-- question of its own (the window closes it then: RewindPage.linger).
local function cancel(pane: number, h: Hooks, going: boolean?)
	h.action("rewind-to", pane, nil, { cancel = true, going = if going then true else nil })
end

-- The reveal path of omp's node `id` in the copy: through each node above it.
local function path_to(rows: { any }, id: string): string?
	local function walk(node: any, trail: { string }): { string }?
		local here = table.clone(trail)
		table.insert(here, "o" .. (string.gsub(tostring(node.id), "%.", "_")))
		if node.id == id then return here end
		if type(node.c) == "table" then
			for _, child in node.c do
				if type(child) == "table" then
					local found = walk(child, here)
					if found ~= nil then return found end
				end
			end
		end
		return nil
	end
	for _, row in rows do
		local found = walk(row, {})
		if found ~= nil then return LIST .. "." .. table.concat(found, ".") end
	end
	return nil
end

-- Your message before (`n` < 0) or after omp's pick on the page, among the
-- rows it holds (omp's ← → would slide between a fork's branches instead).
-- From a step, before is its own turn's message.
local function message_beside(data: Read, n: number): string?
	local users: { string } = {}
	local k: number? = nil -- your messages up to and with the pick
	local on_user = false
	for _, row in data.rows do
		each(row, function(node: any): boolean?
			if role_of(node) == "omp.user" then table.insert(users, node.id) end
			if node.id == data.pick then
				k, on_user = #users, role_of(node) == "omp.user"
			end
			return nil
		end)
	end
	if k == nil then return nil end
	if n < 0 then
		return users[if on_user then (k :: number) - 1 else k :: number]
	end
	return users[(k :: number) + 1]
end

local function request(sheet: C.Sheet, x: Extra, kind: C.ActKind, payload: { [string]: any }, h: Hooks)
	local pane = sheet.pane
	if pane == nil then return end
	payload.turns = x.want or RewindPage.FIRST
	local record = h.action(kind, pane, x.identity, payload)
	if record ~= nil then
		x.req, x.req_at, x.error, x.error_at = record.id, h.now(), nil, nil
		h.render_later(RewindPage.WAIT_S * 1000 + 200)
	elseif RewindPage.page(sheet).data ~= nil then
		x.cause, x.cause_at = STALE, h.now()
		h.render_later(2100)
	else
		x.error, x.error_at = STALE, h.now()
		h.render_later(2100)
	end
end

-- Closes omp's page when this roster's page went some other way than its
-- own acts (another sheet, Settings, a view, the card's agent gone); the
-- roster calls it at each render once the page has run (its hooks exist).
function RewindPage.sync(ui: any, h: Hooks?)
	if h == nil then return end
	-- A rewind on a card that closed (its header, another card) closes too.
	local open = ui.sheet
	if require("./rewind_card").is(open) and C.open_pane(ui) ~= open.pane then
		ui.sheet = nil
	end
	sync_note(ui, h)
	local pane = owned[h]
	if pane == nil then return end
	local sheet = ui.sheet
	if sheet ~= nil and sheet.kind == "rewind" and sheet.pane == pane then return end
	owned[h] = nil
	cancel(pane, h, going_of[h])
	going_of[h] = nil
end

-- omp's own rewind page in the body's place, for `agent`.
local function open_page(ui: any, agent: C.Agent, h: Hooks)
	require("./pop").close_all(ui, true)
	local sheet: C.Sheet = { kind = "rewind", pane = agent.pane, sel = 1, cancel = false }
	local x = extra(sheet)
	x.identity, x.title = h.identity(agent), agent.title
	ui.sheet = sheet
	owned[h] = agent.pane
	request(sheet, x, "rewind-read", { open = true }, h)
end

-- The page's acts (`rwp-…`). Returns whether it handled `act`.
-- `rwp-open` opens the rewind on the card (lib/rewind_card.luau);
-- `rwp-full` there (or `p`, `rwp-mode`) opens omp's own page instead.
function RewindPage.act(ui: any, act: string, value: string?, n: number?, h: Hooks): boolean
	if string.sub(act, 1, 4) ~= "rwp-" then return false end
	if act == "rwp-open" then
		local pane = tonumber(value) or C.open_pane(ui)
		local agent = h.agent(pane)
		local History = require("./v_history")
		if agent == nil or not RewindPage.can(agent, h.draft(agent.pane)) or not History.can(agent) or History.late(ui, agent.pane) then return true end
		require("./rewind_card").open(ui, agent, h)
		return true
	end
	if act == "rwp-undo" or act == "rwp-undo-drop" then
		require("./rewind_card").undo_act(act, value, h)
		return true
	end
	local sheet, x = open_sheet(ui)
	if sheet == nil or x == nil or sheet.pane == nil then return true end
	if require("./rewind_card").is(sheet) then
		if act == "rwp-full" or act == "rwp-mode" then
			local agent = h.agent(sheet.pane)
			if agent ~= nil and agent.sleep ~= "asleep" and RewindPage.can(agent, h.draft(agent.pane)) then
				open_page(ui, agent, h)
			elseif agent == nil or agent.sleep ~= "asleep" then
				x.cause, x.cause_at = "omp's page cannot open now", h.now()
			end
		else
			require("./rewind_card").act(sheet, act, value, n, h)
		end
		return true
	end
	local data = RewindPage.page(sheet).data
	local busy = (x.going ~= nil and not stalled(x.going_at, h.now())) or x.req ~= nil
	if act == "rwp-cancel" then
		owned[h] = nil
		cancel(sheet.pane :: number, h, x.going ~= nil or going_of[h])
		going_of[h] = nil
		h.close()
	elseif act == "rwp-mode" then
		-- `p` (no value) switches.
		x.steps = if value == nil then not x.steps else value == "steps"
	elseif act == "rwp-act" then
		-- omp's own act on its node (`<omp id>|<act>`): its pick, a fork's note.
		local id, omp_act = string.match(value or "", "^(.+)|([%w%-]+)$")
		if id ~= nil and omp_act ~= nil and data ~= nil and not busy then
			x.cause, x.cause_at = nil, nil
			request(sheet, x, "rewind-do", { op = { kind = "act", id = id, act = omp_act } }, h)
		end
	elseif act == "rwp-move" then
		local step = n or tonumber(value) or 1
		if data ~= nil and not busy then
			x.cause, x.cause_at = nil, nil
			local target = if x.steps then nil else message_beside(data, step)
			if target ~= nil then
				request(sheet, x, "rewind-do", { op = { kind = "act", id = target, act = "rewind-pick" } }, h)
			else
				local key = if x.steps then (if step < 0 then "up" else "down") else (if step < 0 then "left" else "right")
				request(sheet, x, "rewind-do", { op = { kind = "key", key = key } }, h)
			end
		end
	elseif act == "rwp-more" then
		if data ~= nil and not busy then
			if data.earlier > 0 then
				x.want = (x.want or RewindPage.FIRST) + RewindPage.MORE
				request(sheet, x, "rewind-read", {}, h)
			elseif data.truncated then
				-- omp holds older turns it has not drawn: its `a` draws them.
				x.want = (x.want or RewindPage.FIRST) + RewindPage.MORE
				request(sheet, x, "rewind-do", { op = { kind = "key", key = "a" } }, h)
			end
		end
	elseif act == "rwp-retry" then
		-- A read that failed opens omp's page again when it went.
		if not busy then request(sheet, x, "rewind-read", { open = true }, h) end
	elseif act == "rwp-go" then
		local agent = h.agent(sheet.pane)
		if data == nil or data.pick == nil or busy then return true end
		if agent == nil or not RewindPage.can(agent, h.draft(agent.pane)) then
			x.cause, x.cause_at = "the agent cannot rewind now", h.now()
			h.render_later(2100)
			return true
		end
		local record = h.action("rewind-to", sheet.pane, h.identity(agent), { pick = data.pick, sf = data.sf })
		if record ~= nil then
			x.going, x.going_at, x.cause, x.cause_at = record.id, h.now(), nil, nil
			going_of[h] = true
			h.render_later(RewindPage.WAIT_S * 1000 + 200)
		else
			x.cause, x.cause_at = STALE, h.now()
			h.render_later(2100)
		end
	end
	return true
end

-- omp's marks for its pick `pick` on the rows: `pick` on that item, `drop`
-- on every item after it (the items are the nodes that click
-- `rewind-pick`, a reply's parts each on its own), as omp's page draws them.
function RewindPage.marked(rows: { any }, pick: string?)
	local after = false
	for _, row in rows do
		each(row, function(n: any): boolean?
			local p = n.p
			-- A block with a click of its own keeps it, but omp marks it too.
			if type(p) == "table" and ((type(p.actions) == "table" and p.actions.click == "rewind-pick") or p.mark ~= nil) then
				if n.id == pick then
					p.mark, after = "pick", true
				else
					p.mark = if after then "drop" else nil
				end
			end
			return nil
		end)
	end
end

local function copies_of(page: Page, data: Read)
	local copies = {}
	for i, row in data.rows do copies[i] = RewindPage.copy(row) end
	page.copies, page.takes = copies, RewindPage.takes(data.rows)
end

-- Takes a read the window stored for request `id`: the copies, omp's marks,
-- what a rewind takes out. False when the store holds no such read.
local function take(sheet: C.Sheet, id: string, h: Hooks): boolean
	local data = h.store(C.rewind_key(h.roster_pane))
	if type(data) ~= "table" or data.req ~= id or type(data.rows) ~= "table" then return false end
	local page = RewindPage.page(sheet)
	local before = page.data
	page.data = data
	copies_of(page, data)
	-- omp's pick in sight: the newest at the first read, after a move where
	-- omp put it; Earlier messages keeps the rows that were there.
	local path = if data.pick ~= nil then path_to(data.rows, data.pick) else nil
	if path ~= nil and (before == nil or before.pick ~= data.pick) then
		h.reveal(path, if before == nil then "end" else "start")
	end
	return true
end

-- An ack of the page's own records. Returns whether it was one (the roster
-- then drops the record once it is final).
function RewindPage.absorb(ui: any, record: C.Action, ack: any, final: boolean, h: Hooks): boolean
	if record.act ~= "rewind-read" and record.act ~= "rewind-to" and record.act ~= "rewind-do" then return false end
	local sheet, x = open_sheet(ui)
	-- The rewind on the card's Rewind here and Undo outlive its sheet.
	if record.act == "rewind-to" and record.payload ~= nil and record.payload.card == true then
		local RC = require("./rewind_card")
		if record.payload.undo == true then
			RC.absorb_undo(record, ack, final, h)
		else
			RC.absorb_go(if RC.is(sheet) and sheet ~= nil and sheet.pane == record.pane then sheet else nil, record, ack, final, h)
		end
		return true
	end
	if sheet == nil or x == nil or sheet.pane ~= record.pane then return true end
	if require("./rewind_card").is(sheet) then
		require("./rewind_card").absorb(sheet, record, ack, final, h)
		return true
	end
	local detail = if type(ack.detail) == "string" then ack.detail else nil
	if record.act == "rewind-to" then
		if x.going ~= record.id or not final then return true end
		x.going, x.going_at = nil, nil
		going_of[h] = nil
		if ack.status == "done" then
			-- A message of yours comes back to omp's composer, so the field
			-- takes the focus; a rewind to a step gives nothing back.
			local takes = RewindPage.page(sheet).takes
			local agent = h.agent(sheet.pane)
			owned[h] = nil
			h.close()
			if agent ~= nil and takes ~= nil and takes.user then h.field(agent) end
		elseif detail == RewindPage.UNKNOWN then
			-- omp may still rewind (it can ask about a summary first): still,
			-- with words; a Cancel now still closes omp's page if it shows again.
			x.cause, x.cause_at = detail, h.now()
			going_of[h] = true
			h.render_later(2100)
		else
			x.cause, x.cause_at = "Not rewound: " .. (detail or ack.status), h.now()
			h.render_later(2100)
			-- omp's page may show something else now: read it again.
			request(sheet, x, "rewind-read", {}, h)
		end
		return true
	end
	if x.req ~= record.id or not final then return true end
	x.req = nil
	local page = RewindPage.page(sheet)
	local moved = if type(ack.rewind) == "table" then ack.rewind else nil
	if ack.status == "done" and moved ~= nil and page.data ~= nil then
		-- omp moved its pick among the rows the page holds.
		local data = page.data :: Read
		local before = data.pick
		data.pick, data.counter = moved.pick, moved.counter or data.counter
		RewindPage.marked(data.rows, data.pick)
		copies_of(page, data)
		local path = if data.pick ~= nil then path_to(data.rows, data.pick :: string) else nil
		if path ~= nil and data.pick ~= before then
			h.reveal(path, "start")
		end
		x.error, x.error_at = nil, nil
	elseif ack.status == "done" and take(sheet, record.id, h) then
		x.error, x.error_at = nil, nil
	else
		local why = detail or "omp's page gave nothing back"
		if why == RewindPage.CLOSED then
			-- omp's page closed under it (Esc in omp's pane): Try again opens it.
			page.data, page.copies, page.takes = nil, nil, nil
		end
		if page.data ~= nil then
			x.cause, x.cause_at = why, h.now()
		else
			x.error, x.error_at = why, h.now()
		end
		h.render_later(2100)
	end
	sync_note(ui, h)
	return true
end

return RewindPage
