--!nonstrict
-- Two copies of one roster block write one outbox key: Tern's app can run its
-- own copy of every host half and block beside the daemon's, with the same
-- kv.json (the user's Tern, 2026-11-24: an update left an outdated daemon, and
-- both processes served roster 2409734351093763). Each copy writes the whole
-- outbox with its own records, so a record of the other copy goes before the
-- window reads it.
local H = require("./focus_runtime")
local C = require("../../lib/contracts")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok roster copies: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function stored()
	return H.values[C.out_key(H.cx.pane)]
end

-- The window's part (lib/actions.luau `handle`): it answers the records of the
-- stored outbox only, and its ack map keeps no final ack of a record the
-- outbox no longer holds.
local function serve()
	local acks = {}
	for _, record in stored().records do
		if record.act == "text" then
			acks[record.id] = { status = "done", gen = "window", at = os.time(), text = "The message of " .. record.pane }
		end
	end
	H.values[C.ack_key(H.cx.pane)] = { schema = C.SCHEMA, gen = "window", acks = acks }
end

-- Looks at one copy across Kv.GUARD_S: each look sees the same stored outbox
-- (the copy's own `lost_seen` clock is moved back, as os.time() cannot be).
local function settle(R, roster)
	R.look(roster)
	if roster.lost_seen ~= nil then
		roster.lost_seen.at -= 11
	end
	R.look(roster)
end

local function open(R, roster, pane)
	roster.ui.view, roster.ui.open = "agents", pane
	R.full(roster)
end

function Cases.run(R)
	-- One clock tick apart, as two processes are: each copy has its own gen.
	H.clock += 1
	local a = R.init(H.cx, nil)
	H.clock += 1
	local b = R.init(H.cx, nil)
	check("the two copies have their own generations", a.ui.gen ~= b.ui.gen)
	for _, roster in { a, b } do
		local list = copy(sample.list)
		list.at = os.time()
		R.adopt(roster, list, os.time())
	end

	-- Both copies restored the same open card and ask for its message; the
	-- later write holds only its own record.
	open(R, a, 101)
	local lost = a.outbox[1]
	open(R, b, 101)
	check("the later copy's outbox replaced the earlier one's", stored().gen == b.ui.gen and #stored().records == 1)
	check("both copies wait for the message", R.detail(a).pending and R.detail(b).pending)

	-- A record the stored outbox still holds is only waiting for the window,
	-- and a new write would drop it.
	R.look(b)
	check("a copy whose record is still stored does not ask again", #b.outbox == 1 and stored().records[1].id == b.outbox[1].id)
	settle(R, a)
	check("a copy does not write over a record of the other copy that waits for the window", stored().gen == b.ui.gen and R.detail(a).pending)

	-- The window answered, but the other copy has not read its ack yet (a
	-- paused hook): a new write would make the window drop that ack.
	serve()
	settle(R, a)
	check("a copy does not write over a record whose ack the other copy has not read", stored().gen == b.ui.gen and R.detail(a).pending)
	R.look(b)
	check("the window answers the stored record", R.detail(b).text == "The message of 101" and not R.detail(b).pending)

	-- The earlier copy's record is in no outbox, so no window can answer it.
	-- While that copy also holds an action the window may have run before the
	-- other copy's write, a new write would run it again: the card waits.
	table.insert(a.outbox, { id = "other", gen = a.ui.gen, act = "dismiss", pane = 103, at = os.time() })
	settle(R, a)
	check("a copy that holds another action does not write its outbox again", stored().gen == b.ui.gen and R.detail(a).pending)
	table.remove(a.outbox)

	-- An empty outbox may be the other copy's send that the other process's
	-- file write undid: that copy's Kv.check puts it back within its guard,
	-- so the empty outbox must hold through it, at every look.
	R.look(a)
	check("an empty outbox seen a moment ago is not enough", stored().gen == b.ui.gen and R.detail(a).pending)
	local empty = stored()
	a.lost_seen.at -= 11
	H.values[C.out_key(H.cx.pane)] = { schema = C.SCHEMA, block = H.cx.pane, gen = b.ui.gen,
		records = { { id = "send", gen = b.ui.gen, act = "send", pane = 101, at = os.time() } } }
	R.look(a)
	H.values[C.out_key(H.cx.pane)] = empty
	R.look(a)
	check("a send put back meanwhile starts the wait again", stored().gen == b.ui.gen and R.detail(a).pending)
	a.lost_seen.at -= 11
	R.look(a)
	check("a copy whose text record another copy wrote over asks again",
		stored().gen == a.ui.gen and #stored().records == 1 and stored().records[1].id ~= lost.id and stored().records[1].act == "text")
	serve()
	R.look(a)
	check("its card then shows the message", R.detail(a).text == "The message of 101" and not R.detail(a).pending)

	-- The lost record no longer holds back the next card's message.
	open(R, a, 103)
	serve()
	R.look(a)
	check("the next card's message loads too", R.detail(a).text == "The message of 103" and not R.detail(a).pending)
end

return Cases
