--!strict
-- The conversation of an omp on another host, for lib/history.luau (omp/FEED.md
-- §10). The script runs there and its files stay there: this machine gets the
-- index, and of the pages those that a card draws and their neighbours.
--
-- Only a window can call another host, and the card is the host half's. So a
-- request waits here (`ask`), a window takes it (`take`, through
-- lib/remote_feed.luau `message`) and brings the answer (`finish`).
--
-- What a host sends is not trusted: every index and page is made anew from the
-- fields that a card reads, each of its type (`index`, `units`, `whole`).
local Feed = require("./feed")
local Run = require("./history_run")
local Service = require("./remote_service")

local Far = {
	-- A request that no window took, or brought back, by then failed.
	JOB_MS = 30000,
	-- The bytes of pages that come beside the ones asked for, on each side.
	AHEAD_BYTES = 131072,
	-- The host says how large a page is: so many at most on each side.
	AHEAD_PAGES = 16,
	-- What one read takes in all, in how many answers, and what pages that no
	-- card has drawn yet may weigh.
	HELD_BYTES = 16 * 1024 * 1024,
	ANSWERS = 64,
	INDEX_BYTES = 4 * 1024 * 1024,
	PAGE_BYTES = 8 * 1024 * 1024,
	-- The steps of one run (omp/history.ts writes 200), and the parts of a page:
	-- its units (256), what these list, and the answers in that; then the parts
	-- that a card holds in all. Small ones cost the host half more than their
	-- bytes, and it draws every card.
	STEPS = 1000,
	PARTS = 2000,
	HELD_PARTS = 100000,
	-- `skip` becomes that many places in a table.
	TURNS = 1000000,
	-- The first and the last time that a card writes as a date: in every zone
	-- after 1 January 1970, and in the year 5138.
	TIME = { 172800, 1e11 },
	NAME = "^[A-Za-z0-9_.%-]+$",
	-- By remote pane, the stamp of its omp's last compaction (lib/remote_feed.luau
	-- `read`): it can come after a turn's end, and changes the conversation. A
	-- remote agent has no `compaction`, whose undo runs this machine's omp.
	compacted = {} :: { [number]: string },
}

-- A rescue pass can revise the projected size on the same entry.
function Far.compaction_stamp(last: any): string?
	if last == nil then return nil end
	return if type(last.after) == "number" then last.id .. ":" .. tostring(last.after) else last.id
end

-- What this machine holds of one conversation. `raw`: pages as they came, until
-- a card draws them; `asked`: on their way; `bad`: did not come, until the next
-- run; `up`: the host sent its feed at the last look; `parts`: of each drawn page;
-- `used`: the pages that the text asked about since the last fetch.
export type Store = { pane: number, session: string, raw: { [string]: string }, asked: { [string]: boolean }, bad: { [string]: boolean }, up: boolean, parts: { [string]: number }, used: { [string]: boolean } }
type Job = { token: string, store: Store, body: any, window: string?, deadline: number, done: (answer: any) -> () }

local jobs: { Job } = {}
local tokens = 0

function Far.new(pane: number, session: string): Store
	return { pane = pane, session = session, raw = {}, asked = {}, bad = {}, up = true, parts = {}, used = {} }
end

-- What came -------------------------------------------------------------------------------

type Shape = { [string]: string }
local TURN: Shape = {
	n = "count", id = "string", at = "time", who = "who", from = "string", to = "to", msg = "string", head = "string", said = "string",
	steps = "count", edits = "count", unsure = "boolean", ended = "string", answers = "count", compactions = "count", joined = "count", page = "string",
}
local UNIT: Shape = {
	k = "string", n = "count", id = "string", at = "time", who = "who", from = "string", to = "to", text = "string", images = "count",
	more = "count", full = "flag", steps = "count", edits = "count", timed_out = "flag", cancelled = "flag", calls = "count",
	thoughts = "count", failed = "count", took = "number", revision = "string", title = "string", tokens = "count", after = "count", method = "method",
}

local function count(value: any): boolean
	return type(value) == "number" and value % 1 == 0 and value >= 0 and value < 2 ^ 53
end
local function is(value: any, kind: string): boolean
	if kind == "count" then return count(value) end
	if kind == "method" then return type(value) == "string" and #value <= 32 and string.match(value, "^[a-z]+$") ~= nil end
	if kind == "time" then return type(value) == "number" and value >= Far.TIME[1] and value < Far.TIME[2] end
	if kind == "number" then return type(value) == "number" and value >= 0 and value < 1e15 end
	if kind == "who" then return value == "you" or value == "agent" or value == "guest" end
	if kind == "to" then return value == false or type(value) == "string" end
	if kind == "flag" then return type(value) == "boolean" or value == 1 end
	return type(value) == kind
end

-- The fields of `value` that have their type; nil when one of `need` has not.
local function row(value: any, shape: Shape, need: { string }): any?
	if type(value) ~= "table" then return nil end
	local out: any = {}
	for name, kind in shape do
		if is(value[name], kind) then out[name] = value[name] end
	end
	for _, name in need do
		if out[name] == nil then return nil end
	end
	return out
end

local function decode(api: any, raw: string?): any?
	if raw == nil then return nil end
	local ok, value = pcall(api.json.decode, raw)
	return if ok and type(value) == "table" then value else nil
end

function Far.index(api: any, session: string, raw: string?): any?
	local value = decode(api, raw)
	if value == nil or value.session ~= session or type(value.schema) ~= "number" or type(value.turns) ~= "table" or type(value.pages) ~= "table" then return nil end
	local skip = if value.skip == nil then 0 else value.skip
	if not count(skip) or skip > Far.TURNS then return nil end
	local out: any = {
		schema = value.schema, session = session, last = if type(value.last) == "string" then value.last else "", turns = {}, pages = {},
		leaf = if type(value.leaf) == "string" then value.leaf else nil, skip = if skip > 0 then skip else nil,
	}
	for i, turn in ipairs(value.turns) do
		local clean = row(turn, TURN, { "n", "who", "head", "steps", "edits", "page" })
		-- A turn is found by its number, and a page by its place.
		if clean == nil or clean.n ~= skip + i then return nil end
		out.turns[i] = clean
	end
	if #out.turns == 0 and skip > 0 then return nil end
	-- One turn can lie on two pages; each page is of turns that are here.
	local last = skip + 1
	for i, given in ipairs(value.pages) do
		local page: any = if type(given) == "table" then given else {}
		if type(page.id) ~= "string" or #page.id > 200 or string.match(page.id, Far.NAME) == nil
			or not count(page.first) or not count(page.last) or not count(page.bytes) then return nil end
		-- (The first one can begin with turns that the index leaves out.)
		local first = if i == 1 then math.max(page.first, last) else page.first
		if first < last or page.last < first or page.last > skip + #out.turns then return nil end
		last = page.last
		out.pages[i] = { id = page.id, first = first, last = page.last, bytes = page.bytes }
	end
	return out
end

local function strings(list: any): { string }?
	if type(list) ~= "table" then return nil end
	local out: { string } = {}
	for i, item in ipairs(list) do
		if type(item) ~= "string" then return nil end
		out[i] = item
	end
	return out
end

local function unit(value: any): any?
	local out = row(value, UNIT, { "k", "n", "id" })
	if out == nil then return nil end
	if out.k == "answers" then
		out.items = {}
		for _, given in ipairs(if type(value.items) == "table" then value.items else {}) do
			local item: any = if type(given) == "table" then given else {}
			local words = strings(item.a)
			if words ~= nil and type(item.q) == "string" then table.insert(out.items, { q = item.q, a = words }) end
		end
	end
	-- What made omp go on, or how many calls of each kind.
	if out.k == "after" then
		out.kinds = strings(value.kinds) or {}
	elseif out.k == "work" then
		out.kinds = {}
		for _, given in ipairs(if type(value.kinds) == "table" then value.kinds else {}) do
			local kind: any = if type(given) == "table" then given else {}
			if type(kind[1]) == "string" and count(kind[2]) then table.insert(out.kinds, { kind[1], kind[2] }) end
		end
	end
	return out
end

-- The parts of a page as it came, no more than one over PARTS.
local function parts_of(list: { any }): number
	local n = #list
	for _, item in list do
		if n > Far.PARTS then break end
		if type(item) ~= "table" then continue end
		if type(item.kinds) == "table" then n += #item.kinds end
		if type(item.items) ~= "table" then continue end
		n += #item.items
		for _, inner in item.items do
			if n > Far.PARTS then break end
			if type(inner) == "table" and type(inner.a) == "table" then n += #inner.a end
		end
	end
	return n
end

-- A page's units and how many parts it has; nil when it is none, or has more
-- than PARTS.
function Far.units(api: any, raw: string?): ({ any }?, number)
	local value = decode(api, raw)
	local parts = if value ~= nil then parts_of(value) else 0
	if value == nil or parts > Far.PARTS then return nil, 0 end
	local out: { any } = {}
	for _, item in ipairs(value) do
		local clean = unit(item)
		if clean == nil then return nil, 0 end
		table.insert(out, clean)
	end
	return out, parts
end

-- Makes room in `have` for page `id` of `parts` parts: the pages furthest from
-- it go, but none that the text uses. False: there is no room.
function Far.room(store: Store, pages: { any }, have: { [string]: any }, id: string, parts: number): boolean
	local held, at = parts, 0
	for i, page in pages do
		if page.id == id then at = i end
		if have[page.id] ~= nil then held += store.parts[page.id] or 0 end
	end
	while held > Far.HELD_PARTS do
		local far: string?, away = nil, -1
		for i, page in pages do
			if have[page.id] ~= nil and not store.used[page.id] and math.abs(i - at) > away then far, away = page.id, math.abs(i - at) end
		end
		if far == nil then return false end
		held -= store.parts[far] or 0
		have[far], store.parts[far] = nil, nil
	end
	store.parts[id] = parts
	return true
end

-- The whole of one unit: a prompt's text, or the steps of a run.
function Far.whole(api: any, raw: string?): any?
	local value = decode(api, raw)
	if value == nil then return nil end
	if type(value.text) == "string" then return { text = value.text } end
	if type(value.items) ~= "table" or #value.items > Far.STEPS then return nil end
	if value.revision ~= nil and type(value.revision) ~= "string" then return nil end
	local items: { any } = {}
	for _, item in ipairs(value.items) do
		if not Feed.stream_item(item) then return nil end
		table.insert(items, item)
	end
	return { items = items, omitted = if count(value.omitted) then value.omitted else nil, revision = value.revision }
end

-- What goes -------------------------------------------------------------------------------

local function ask(api: any, store: Store, body: any, done: (any) -> ())
	tokens += 1
	-- A window can still bring an answer to a request from before a reload.
	table.insert(jobs, { token = string.format("%d.%d", os.time(), tokens), store = store, body = body, deadline = api.now() + Far.JOB_MS, done = done })
end

-- Asks for files of the conversation's folder there, in as many requests as
-- they need. `body.run` or `body.unit`: run the script first. `done` gets
-- what came whole, or nil and why.
local function get(api: any, wake: (() -> ())?, store: Store, body: any, names: { string }, limit: number, done: ({ [string]: string }?, string?) -> ())
	local files: { [string]: string } = {}
	local parts: { [string]: { string } } = {}
	local sizes: { [string]: number } = {}
	-- (An older host names none: there the size alone tells.)
	local revisions: { [string]: any } = {}
	local again, answers, bytes = 0, 0, 0
	local wanted: { [string]: number } = {}
	for _, name in names do wanted[name] = 0 end
	local function more(first: any)
		first.files = wanted
		ask(api, store, first, function(answer: any)
			if type(answer) ~= "table" or answer.v ~= Service.VERSION or type(answer.files) ~= "table" then
				return done(nil, "no answer from the host")
			end
			if answer.status ~= 0 then
				return done(nil, if type(answer.error) == "string" then string.sub(answer.error, 1, 200) else "the host could not read it")
			end
			local moved = false
			for name, from in table.clone(wanted) do
				local part = answer.files[name]
				if part == nil then continue end -- No room in this answer.
				local anew = from > 0 and type(part) == "table" and (part.size ~= sizes[name] or part.revision ~= revisions[name])
				-- No room for its next character.
				if not anew and type(part) == "table" and part.text == "" and part.from == from and count(part.size) and part.size > from then continue end
				moved = true
				wanted[name] = nil
				if type(part) ~= "table" or type(part.text) ~= "string" or part.from ~= from or not count(part.size) or part.size > limit then continue end
				-- Written anew since its first part: from the start, some times.
				if anew then
					again += 1
					parts[name] = nil
					if again <= 3 then wanted[name] = 0 end
					continue
				end
				bytes += #part.text
				if bytes > Far.HELD_BYTES then return done(files, nil) end
				sizes[name], revisions[name] = part.size, part.revision
				local list = parts[name] or {}
				parts[name] = list
				table.insert(list, part.text)
				local to = from + #part.text
				if to == part.size then
					files[name] = table.concat(list)
				elseif to < part.size and to > from then
					wanted[name] = to
				end
			end
			answers += 1
			if next(wanted) == nil or not moved or answers >= Far.ANSWERS then return done(files, nil) end
			more({})
		end)
		if wake ~= nil then wake() end
	end
	more(body)
end

-- Runs the script there. `done` gets a process's result with the new `index`.
function Far.run(store: Store, h: any, done: (any) -> ())
	get(h.api, h.wake, store, { run = true }, { "index.json" }, Far.INDEX_BYTES, function(files: { [string]: string }?, why: string?)
		if files == nil then return done({ status = 1, stderr = why }) end
		done({ status = 0, index = Far.index(h.api, store.session, files["index.json"]) })
	end)
end

-- The pages of an index that came: the others go.
function Far.keep(store: Store, pages: { any })
	local raw: { [string]: string }, parts: { [string]: number } = {}, {}
	for _, page in pages do raw[page.id], parts[page.id] = store.raw[page.id], store.parts[page.id] end
	store.raw, store.parts, store.bad = raw, parts, {}
end

-- The pages of the new index that take the place of ones that a card has
-- drawn (`have`), or go on from the last of them, and did not come yet.
function Far.renewed(store: Store, have: { [string]: any }, old: { any }, new: { any }): { string }
	local stays: { [string]: boolean } = {}
	for _, page in new do stays[page.id] = true end
	local first, last = math.huge, 0
	for i, page in old do
		if have[page.id] == nil then continue end
		if not stays[page.id] then
			first, last = math.min(first, page.first), math.max(last, page.last)
		elseif i == #old then
			first, last = math.min(first, page.last), math.max(last, page.last)
		end
	end
	local out: { string } = {}
	for _, page in new do
		if have[page.id] == nil and store.raw[page.id] == nil and page.last >= first and page.first <= last then table.insert(out, page.id) end
	end
	return out
end

-- Asks for pages, and for their neighbours, which you read next, less those
-- in `have`. `done` gets whether each of `ids` came.
function Far.pages(store: Store, h: any, pages: { any }, have: { [string]: any }, ids: { string }, done: (boolean) -> ())
	local want: { [string]: boolean } = {}
	for _, id in ids do want[id] = true end
	local first, last = #pages, 1
	for i, page in pages do
		if want[page.id] then first, last = math.min(first, i), math.max(last, i) end
	end
	local asked = table.clone(want)
	local function beside(from: number, step: number)
		local bytes = 0
		local i = from + step
		while pages[i] ~= nil and math.abs(i - from) <= Far.AHEAD_PAGES do
			local page = pages[i]
			bytes += page.bytes
			if bytes > Far.AHEAD_BYTES then break end
			if have[page.id] == nil and store.raw[page.id] == nil and not store.asked[page.id] and not store.bad[page.id] then want[page.id] = true end
			i += step
		end
	end
	beside(first, -1)
	beside(last, 1)
	local names: { string } = {}
	for id in want do
		store.asked[id] = true
		table.insert(names, "p-" .. id .. ".json")
	end
	get(h.api, h.wake, store, {}, names, Far.PAGE_BYTES, function(files: { [string]: string }?)
		local held = 0
		for _, raw in store.raw do held += #raw end
		for id in want do
			store.asked[id] = nil
			local raw = if files ~= nil then files["p-" .. id .. ".json"] else nil
			if raw == nil then
				-- Only a requested miss tells the card to refresh the index.
				-- Let it ask for a missing neighbour when it reaches that page.
				if asked[id] then store.bad[id] = true end
			elseif asked[id] or held + #raw <= Far.HELD_BYTES then
				store.raw[id] = raw
				held += #raw
			end
		end
		local whole = true
		for _, id in ids do whole = whole and store.raw[id] ~= nil end
		done(whole)
	end)
end

function Far.unit(store: Store, h: any, id: string, done: (any?) -> ())
	local name = Run.unit_file(id)
	get(h.api, h.wake, store, { unit = id }, { name }, Far.PAGE_BYTES, function(files: { [string]: string }?)
		done(Far.whole(h.api, if files ~= nil then files[name] else nil))
	end)
end

-- The queue -------------------------------------------------------------------------------

-- Ends the jobs that `which` names, without an answer. (A job that ends can
-- ask again.)
local function drop(which: (Job) -> boolean)
	local ended: { Job } = {}
	for i = #jobs, 1, -1 do
		if which(jobs[i]) then table.insert(ended, 1, table.remove(jobs, i) :: Job) end
	end
	for _, job in ended do job.done(nil) end
end

-- The card closed.
function Far.leave(store: Store)
	drop(function(job: Job): boolean return job.store == store end)
end

function Far.expire(now: number)
	drop(function(job: Job): boolean return now >= job.deadline end)
end

-- The next job that `window` can bring to the host it relays: `owns` says
-- whether it shows that session in that pane there. A window that asks again
-- has lost the one it took.
local function next_job(window: string, owns: (number, string) -> boolean): Job?
	for _, job in jobs do
		if (job.window == nil or job.window == window) and owns(job.store.pane, job.store.session) then return job end
	end
	return nil
end

function Far.waits(window: string, owns: (number, string) -> boolean): boolean
	return next_job(window, owns) ~= nil
end

function Far.take(window: string, owns: (number, string) -> boolean, now: number): any?
	local job = next_job(window, owns)
	if job == nil then return nil end
	job.window = window
	-- Its time starts now, and so does that of the card's jobs behind it.
	for _, other in jobs do
		if other == job or (other.store == job.store and other.window == nil) then other.deadline = now + Far.JOB_MS end
	end
	local body = table.clone(job.body)
	body.token, body.session = job.token, job.store.session
	return body
end

-- `window` does not reach the host, or shows it no more.
function Far.refuse(window: string, owns: ((number, string) -> boolean)?)
	drop(function(job: Job): boolean
		return job.window == window and (owns == nil or owns(job.store.pane, job.store.session))
	end)
end

function Far.finish(window: string, token: any, answer: any)
	for i, job in jobs do
		if job.token == token and job.window == window then
			table.remove(jobs, i)
			return job.done(answer)
		end
	end
end

return Far
