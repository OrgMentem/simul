--!strict
-- The conversation of the open card's agent, turn by turn.
--
-- omp/history.ts reads the agent's session file, which can hold hundreds of
-- megabytes, and leaves an index and pages in a folder beside the feed; this
-- module starts it and reads them. One conversation at a time, the open
-- card's: a run starts when a card opens and when the agent's turns change,
-- takes about 30 ms, and no render waits for it. A run that fails keeps what
-- the last one left: the script keeps the pages of the index before. A draw
-- reads no file: it asks for a page, and `fetch` reads it outside the draw.
--
-- The conversation of an omp on another host is read there: `src.far`
-- (lib/remote_history.luau) stands for the folder, and what is asked of it
-- comes later. So `fetch` finds a page then only once it came.
--
-- `api` is the `tern` global of the VM that calls it (tests pass a fake).
local Far = require("./remote_history")
local Run = require("./history_run")

local History = {}

History.SCHEMA = 2
-- A failed run is tried again with the agent's next turn, or after this; a run
-- that fails again waits twice as long, up to five minutes.
History.RETRY_S = 10
-- Upper bounds for what the script writes: 400 turns of index are about 120 KB,
-- and a page is one long reply at most.
History.INDEX_BYTES = 4 * 1024 * 1024
History.PAGE_BYTES = 8 * 1024 * 1024
-- The feed dates a turn when omp takes its prompt, the session file when omp
-- writes it; a replayed start can differ by a second.
History.SAME_TURN_S = 2

-- As omp/history.ts writes them (its header names every field). `from` names
-- the agent or the `/collab` guest who wrote a prompt that is not yours. `to`:
-- where a rewind to the item goes; nil: the item itself, false: nowhere. `msg`:
-- the id of the omp message that opened the turn. `last`: the newest user-role
-- message of the conversation ("" for none).
export type Turn = {
	n: number, id: string?, at: number?, who: "you" | "agent" | "guest", from: string?, to: (string | boolean)?, msg: string?,
	head: string, said: string?, steps: number, edits: number, unsure: boolean?, ended: string?,
	answers: number?, compactions: number?, joined: number?, page: string,
}
export type Page = { id: string, first: number, last: number, bytes: number }
-- `skip`: how many of the oldest turns of a very long conversation are not in it.
export type Index = { schema: number, session: string, leaf: string?, last: string, skip: number?, turns: { Turn }, pages: { Page } }
-- `k`: prompt, answers, text, work, compaction or after. `kinds` of a work unit
-- are `{ name, count }` in the order of the first call; those of an `after`
-- are the names of what made omp go on.
export type Unit = {
	k: string, n: number, id: string, at: number?, who: ("you" | "agent" | "guest")?, from: string?, to: (string | boolean)?,
	text: string?, images: number?, more: number?, full: boolean?, steps: number?, edits: number?,
	items: { { q: string, a: { string } } }?, timed_out: boolean?, cancelled: boolean?,
	calls: number?, thoughts: number?, failed: number?, kinds: { any }?, took: number?, revision: string?,
	title: string?, method: string?, tokens: number?, after: number?, -- before and estimated after
}

-- What the module needs of an agent (Contracts.Agent has all of it).
export type Who = {
	omp_session: string?, session_file: string?, turn_started: number?, state: string?, remote: any?,
	compaction: any?, -- the last one (`id`, `after`); of an agent on another host: `Far.compacted`
	tree: { from: string, to: string?, at: number, raw_at: number? }?, -- last move within this session
	pane: number?, -- needed of an agent on another host
	opened_by_agent: boolean?,
}
export type Hands = {
	api: any,
	bin: () -> string?, -- omp's path
	now: () -> number, -- epoch s
	changed: () -> (), -- there is another index, or pages came from another host
	wake: (() -> ())?, -- has a window look for requests to other hosts at once
}

export type Source = {
	session: string?,
	file: string?,
	far: Far.Store?, -- its omp is on another host
	stamp: string?, -- the agent's turns when the last run started
	move: string?, -- last observed tree move, even while the feed is absent
	index: Index?,
	pages: { [string]: { Unit } }, -- decoded, those of the index only
	wanted: { [string]: boolean }, -- pages a draw asked for and did not get
	ran: boolean, -- a run since the turns last changed ended well: the index has all of them
	running: boolean,
	due: boolean, -- the turns changed while a run was on its way
	failed_at: number?, fails: number, -- when the last run failed, and how many did since one ended well
	lost_at: number?, -- when a page was gone or did not read
	epoch: number, -- a run of an earlier conversation counts for nothing
}

-- The conversation `follow` runs: `warm` leaves it alone.
local following: string? = nil
-- `warm`: each session's turn when its last warm run started, whether one is on
-- its way, and the agents of the last call, for the one after it.
local warmed: { [string]: number } = {}
local warming = false
local warm_agents: { Who } = {}

function History.new(): Source
	return { session = nil, file = nil, stamp = nil, index = nil, pages = {}, wanted = {}, ran = false, running = false, due = false, failed_at = nil, fails = 0, epoch = 0 }
end

-- A session id is a folder's name here, so nothing else passes.
local function plain(session: any): boolean
	return type(session) == "string" and string.match(session, "^[A-Za-z0-9][A-Za-z0-9._%-]*$") ~= nil
end

local function read_json(api: any, path: string, limit: number): any
	local ok, raw = pcall(api.fs.read, path, limit)
	if not ok or type(raw) ~= "string" then return nil end
	local decoded, value = pcall(api.json.decode, raw)
	return if decoded and type(value) == "table" then value else nil
end

-- The folders of sessions that have no feed any more: their omp ended, and a
-- card that opens on one of them again reads its session file again.
local function prune(api: any, keep: string)
	local root = Run.feed_dir(api) .. "/history"
	local ok, names = pcall(api.fs.list, root)
	if not ok or type(names) ~= "table" then return end
	for _, name in names do
		if name ~= keep and plain(name) then
			local known, live = pcall(api.fs.exists, Run.feed_dir(api) .. "/" .. name .. ".json")
			if known and live == false then pcall(api.fs.remove, root .. "/" .. name) end
		end
	end
end

local function why_of(result: any): string
	return if result.timed_out then "timed out" else string.sub(result.stderr or "", 1, 200)
end

local start: (src: Source, h: Hands) -> ()

local function failed(src: Source, h: Hands, why: string)
	src.failed_at, src.fails = h.now(), src.fails + 1
	h.api.log.warn("simul: cannot read the conversation", why)
end

-- What stands for a turn that the index leaves out, so that each turn is at its number.
local GONE: Turn = { n = 0, who = "you", head = "", steps = 0, edits = 0, page = "" }

-- The index on disk, or the one that came (`given`), and only its pages from
-- the ones already read.
local function adopt(src: Source, h: Hands, given: any?): boolean
	local index = if src.far ~= nil then given else read_json(h.api, Run.folder(h.api, src.session :: string) .. "/index.json", History.INDEX_BYTES)
	if index == nil or index.session ~= src.session or index.schema ~= History.SCHEMA or type(index.turns) ~= "table" or type(index.pages) ~= "table" then return false end
	if src.far ~= nil then Far.keep(src.far, index.pages) end
	local pages: { [string]: { Unit } } = {}
	local wanted: { [string]: boolean } = {}
	for _, page in index.pages do
		pages[page.id] = src.pages[page.id]
		wanted[page.id] = src.wanted[page.id]
	end
	local skip = index.skip or 0
	if skip > 0 then index.turns = table.move(index.turns, 1, #index.turns, skip + 1, table.create(skip, GONE)) end
	src.index, src.pages, src.wanted = index, pages, wanted
	return true
end

function start(src: Source, h: Hands)
	local bin = if src.far == nil then h.bin() else nil
	src.due = false
	if bin == nil and src.far == nil then return failed(src, h, "omp was not found") end
	local epoch = src.epoch
	src.running = true
	local function ended(result: any)
		if src.epoch ~= epoch then return end
		src.running = false
		if result.status ~= 0 then
			failed(src, h, why_of(result))
		elseif adopt(src, h, result.index) then
			src.failed_at, src.fails, src.ran = nil, 0, not src.due
			h.changed()
		else
			failed(src, h, "no index")
		end
		if src.due then start(src, h) end
	end
	local far = src.far
	if far ~= nil then
		return Far.run(far, h, function(result: any)
			-- The turns on the screen keep their old pages until the new ones are here.
			local index, old = result.index, src.index
			local need = if src.epoch == epoch and index ~= nil and old ~= nil then Far.renewed(far, src.pages, old.pages, index.pages) else {}
			if #need == 0 then return ended(result) end
			Far.pages(far, h, (index :: any).pages, src.pages, need, function() ended(result) end)
		end)
	end
	local started, err = Run.start(h.api, bin :: string, src.session :: string, src.file :: string, nil, ended)
	if not started then
		src.running = false
		failed(src, h, err)
	end
end

-- The open card's agent, on every new list (nil: no card is open). Starts a
-- run when it is another conversation or its turns changed since the last one.
function History.follow(src: Source, agent: Who?, h: Hands)
	local session = if agent ~= nil then agent.omp_session else nil
	if agent == nil or not plain(session) or (agent.remote ~= nil and agent.pane == nil) then
		if src.session ~= nil then History.leave(src) end
		return
	end
	-- Two hosts, or this one and another, can have copies of one session.
	local pane = if agent.remote ~= nil then agent.pane else nil
	if session ~= src.session or pane ~= (if src.far ~= nil then src.far.pane else nil) then
		History.leave(src)
		src.session = session
		if pane ~= nil then
			src.far = Far.new(pane, session :: string)
		else
			following = session
			prune(h.api, session :: string)
			-- What an earlier run left shows at once; the run below brings it up to date.
			if adopt(src, h) then h.changed() end
		end
	end
	-- A pane Tern hibernated has no feed that names the file: the script finds
	-- it by the session's id.
	-- A feed can supply the exact file after a lookup by id, or after a move.
	if pane == nil and agent.session_file ~= nil and agent.session_file ~= src.file then src.stamp = nil end
	src.file = agent.session_file or src.file or session
	local compacted = if pane ~= nil then Far.compacted[pane] else Far.compaction_stamp(agent.compaction)
	local tree = agent.tree
	if tree ~= nil then src.move = tree.from .. ">" .. (tree.to or "") .. "@" .. tostring(tree.raw_at or tree.at) end
	local stamp = tostring(agent.turn_started) .. "|" .. tostring(agent.state) .. "|" .. tostring(compacted or "") .. "|" .. (src.move or "")
	local again = src.failed_at ~= nil and h.now() - (src.failed_at :: number) >= History.RETRY_S * 2 ^ math.min(src.fails - 1, 5)
	-- What failed while the host was away does not wait on when it is back.
	local far = src.far
	if far ~= nil then
		local up = type(agent.remote) == "table" and agent.remote.state == "ready"
		again = again or (src.failed_at ~= nil and up and not far.up)
		far.up = up
	end
	if stamp == src.stamp and not again then return end
	src.stamp, src.failed_at, src.ran = stamp, nil, false
	if src.running then
		src.due = true
	else
		start(src, h)
	end
end

function History.leave(src: Source)
	if following == src.session then following = nil end
	local far = src.far
	src.session, src.file, src.far, src.stamp, src.index, src.failed_at, src.lost_at = nil, nil, nil, nil, nil, nil, nil
	src.pages, src.wanted, src.ran, src.running, src.due, src.fails = {}, {}, false, false, false, 0
	src.move = nil
	src.epoch += 1
	if far ~= nil then Far.leave(far) end
end

-- The newest turn that waits for a warm run, when none is on its way.
local function warm_next(api: any, h: Hands)
	if warming then return end
	local best: Who? = nil
	for _, agent in warm_agents do
		local session = agent.omp_session
		if agent.opened_by_agent and agent.remote == nil and agent.turn_started ~= nil and plain(session) and session ~= following
			and warmed[session :: string] ~= agent.turn_started and (best == nil or agent.turn_started > (best.turn_started :: number)) then
			best = agent
		end
	end
	if best == nil then return end
	local bin = h.bin()
	if bin == nil then return end
	local session = best.omp_session :: string
	warmed[session] = best.turn_started :: number
	warming = true
	local started, err = Run.start(api, bin, session, best.session_file or session, nil, function(result: any)
		warming = false
		if result.status ~= 0 then api.log.warn("simul: cannot read a conversation ahead", why_of(result)) end
		warm_next(api, h)
	end)
	if not started then
		warming = false
		api.log.warn("simul: cannot read a conversation ahead", err)
	end
end

-- Keeps the index ready for cards you have not opened: one run for each agent
-- on this host whose turn another agent opened, when that turn is new; one at a
-- time, the newest turn first. Nothing is read into memory.
function History.warm(api: any, agents: { Who }, h: Hands)
	warm_agents = agents
	warm_next(api, h)
end

-- Whether what began at `at` (`msg`: by that omp message) is what began at `at2`.
-- The feed and the file can date one turn a second apart.
function History.same(at: number?, msg: string?, at2: number?, msg2: string?, id: string?, id2: string?): boolean
	if id ~= nil and id2 ~= nil then return id == id2 end
	if msg ~= nil or msg2 ~= nil then return msg == msg2 end
	return at == at2 or (at ~= nil and at2 ~= nil and math.abs(at - at2) <= History.SAME_TURN_S)
end

-- The feed can shorten the visible prompt again under size pressure. A
-- matching prefix does not identify a prompt, but a mismatch rules it out.
function History.agrees(prompt: string?, text: string?): boolean
	if prompt == nil or prompt == text then return true end
	return text ~= nil and string.sub(prompt, -3) == "…" and string.sub(text, 1, #prompt - 3) == string.sub(prompt, 1, -4)
end

-- How many turns come before the one the card draws from the feed, which
-- started at `started`. The session file holds that turn as its last one once
-- omp wrote its prompt; before that its last turn is an old one, and after a
-- newer prompt that the feed has not told yet it is one too many. `msg`: the omp
-- message that opened it. The file dates such a turn when the message came, and
-- omp can keep the message for long before it takes it.
-- The second result marks a position suitable only for display. Never use
-- proximity to choose a rewind between two prompts or across a branch change.
function History.old(index: Index, started: number?, msg: string?, id: string?): (number, boolean)
	local count, first = #index.turns, (index.skip or 0) + 1
	if id ~= nil or msg ~= nil then
		for n = count, first, -1 do
			local turn = index.turns[n]
			if (id ~= nil and turn.id == id) or (id == nil and turn.msg == msg) then return n - 1, false end
		end
	end
	if started == nil then return math.max(count - 1, 0), count > 0 end
	local match: number? = nil
	local ambiguous = false
	for n = count, first, -1 do
		local turn = index.turns[n]
		if turn.at == nil or turn.at > started + History.SAME_TURN_S then continue end
		if turn.at < started - History.SAME_TURN_S then
			if match == nil then return n, n < count end
			break
		end
		if id ~= nil or msg ~= nil or turn.msg ~= nil then
			if match ~= nil then continue end
			if turn.at > started then return n - 1, true end
			return n, n < count
		end
		if match == nil then
			match = n
		else
			ambiguous = true
			if math.abs(turn.at - started) < math.abs((index.turns[match].at :: number) - started) then match = n end
		end
	end
	if match ~= nil then return match - 1, ambiguous end
	return 0, count > 0
end

-- Whether what the index says about the turns before the card's own (`started`,
-- `msg`) is complete: a run read them since they changed, or an earlier run left
-- an index that holds the card's own turn or a later one.
function History.fresh(src: Source, started: number?, msg: string?, id: string?): boolean
	local index = src.index
	if index == nil then return false end
	if src.ran then return true end
	if started == nil and id == nil and msg == nil then return false end
	for n = #index.turns, (index.skip or 0) + 1, -1 do
		local turn = index.turns[n]
		if id ~= nil and turn.id == id then return true end
		if id == nil and msg ~= nil and turn.msg == msg then return true end
		if started ~= nil and turn.at ~= nil and turn.at - started >= (if msg ~= nil or id ~= nil then History.SAME_TURN_S else -History.SAME_TURN_S) then return true end
	end
	return false
end

-- The units of a page. Nil means not here yet, never empty: `fetch` reads it.
function History.page(src: Source, id: string): { Unit }?
	local have = src.pages[id]
	if src.far ~= nil then src.far.used[id] = true end
	if have == nil and src.session ~= nil then src.wanted[id] = true end
	return have
end

-- The first page that can hold turn `n`: pages lie in turn order, and a card
-- draws many turns at once.
local function first_page(pages: { Page }, n: number): number
	local low, high = 1, #pages + 1
	while low < high do
		local mid = (low + high) // 2
		if pages[mid].last < n then low = mid + 1 else high = mid end
	end
	return low
end

-- The ids of the pages that hold turn `n`: they change when the turn does, so
-- a drawn turn is kept under them.
function History.pages(index: Index, n: number): string
	local ids: { string } = {}
	for i = first_page(index.pages, n), #index.pages do
		if index.pages[i].first > n then break end
		table.insert(ids, index.pages[i].id)
	end
	return table.concat(ids, ",")
end

-- The units of turn `n`, oldest first: one turn can lie on several pages. Nil
-- until all of them are here.
function History.turn(src: Source, n: number): { Unit }?
	local index = src.index
	if index == nil or index.turns[n] == nil then return nil end
	local out: { Unit } = {}
	local whole = true
	for i = first_page(index.pages, n), #index.pages do
		local page = index.pages[i]
		if page.first > n then break end
		local units = History.page(src, page.id)
		if units == nil then
			whole = false
		else
			for _, unit in units do
				if unit.n == n then table.insert(out, unit) end
			end
		end
	end
	return if whole then out else nil
end

-- Whether the units of turn `n`, which are not here, are still on their way
-- from another host. (A page on this one is here at once, or it did not read.)
function History.comes(src: Source, n: number): boolean
	local far, index = src.far, src.index
	if far == nil or index == nil then return false end
	for i = first_page(index.pages, n), #index.pages do
		local page = index.pages[i]
		if page.first > n then break end
		if far.bad[page.id] then return false end
	end
	return true
end

-- As `fetch`, for a conversation on another host: true for what came before.
local function fetch_far(src: Source, h: Hands, far: Far.Store): boolean
	local came = false
	local ask: { string } = {}
	local wanted = src.wanted
	src.wanted = {}
	for id in wanted do
		if far.bad[id] or far.asked[id] then continue end
		if far.raw[id] == nil then
			table.insert(ask, id)
			continue
		end
		local units, parts = Far.units(h.api, far.raw[id])
		far.raw[id] = nil
		if units ~= nil and src.index ~= nil and Far.room(far, src.index.pages, src.pages, id, parts) then src.pages[id] = units else far.bad[id] = true end
		came = true
	end
	table.clear(far.used)
	if #ask > 0 and src.index ~= nil then
		local epoch = src.epoch
		Far.pages(far, h, src.index.pages, src.pages, ask, function(whole: boolean)
			if src.epoch ~= epoch then return end
			if not whole and (src.lost_at == nil or h.now() - src.lost_at >= History.RETRY_S) then
				src.lost_at, src.stamp = h.now(), nil
			end
			h.changed()
		end)
	end
	return came
end

-- Reads the pages that draws asked for, outside a draw; true when one came. A
-- page that is gone (another window's run replaced it) or does not read makes the
-- next list read the session again, but not each one: the page can stay bad.
function History.fetch(src: Source, h: Hands): boolean
	local session = src.session
	if session == nil or next(src.wanted) == nil then
		if src.far ~= nil then table.clear(src.far.used) end
		return false
	end
	if src.far ~= nil then return fetch_far(src, h, src.far) end
	local came = false
	local lost: { string } = {}
	local wanted = src.wanted
	src.wanted = {}
	for id in wanted do
		local path = Run.folder(h.api, session) .. "/p-" .. id .. ".json"
		local units = read_json(h.api, path, History.PAGE_BYTES)
		if units == nil then
			table.insert(lost, path)
		else
			src.pages[id] = units
			came = true
		end
	end
	if #lost > 0 and (src.lost_at == nil or h.now() - src.lost_at >= History.RETRY_S) then
		-- (The script writes only the pages that are not there.)
		for _, path in lost do pcall(h.api.fs.remove, path) end
		src.lost_at, src.stamp = h.now(), nil
	end
	return came
end

-- The whole of one unit (a cut prompt's text, a work line's items), or nil.
-- `left`: the card closed meanwhile.
function History.unit(src: Source, id: string, h: Hands, done: (value: any, left: boolean?) -> ())
	local epoch = src.epoch
	if src.far ~= nil then
		return Far.unit(src.far, h, id, function(value: any)
			if src.epoch ~= epoch then return done(nil, true) end
			done(value)
		end)
	end
	local bin, session, file = h.bin(), src.session, src.file
	if bin == nil or session == nil or file == nil then return done(nil) end
	local path = Run.folder(h.api, session) .. "/" .. Run.unit_file(id)
	local started = Run.start(h.api, bin, session, file, id, function(result: any)
		if src.epoch ~= epoch then return done(nil, true) end
		done(if result.status == 0 then read_json(h.api, path, History.PAGE_BYTES) else nil)
	end)
	if not started then done(nil) end
end

return History
