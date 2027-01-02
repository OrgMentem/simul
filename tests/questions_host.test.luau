-- Run with: luau tests/questions_host.test.luau
-- The reader of omp's question records and the sender of an answer, over a fake
-- folder, clock, `ps` and pane: no file, process or Tern is used.
local Questions = require("../lib/questions")
local C = require("../lib/contracts")
local json = require("./helpers/json")

local T = require("./helpers/check")
local check = T.check

local ROSTER, PANE, PID = 1, 7, 4711
local A, B, D = "aaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbb", "dddddddddddddddd"
local LOOK = 250

-- JSON as omp's extension writes it -------------------------------------------

local function form(id: string): string
	return '{"id":"' .. id .. '","at":100,"kind":"form","title":"Which name?","declinable":false,'
		.. '"sections":[{"title":[],"blocks":[{"kind":"field","field":0}]}],"fields":[{"kind":"text","name":"name",'
		.. '"label":[{"text":"Which name?"}],"question":"Which name?","required":false,"type":"text","multiline":false,'
		.. '"value":"","placeholder":""}],"cards":[]}'
end

local function deck(id: string): string
	local function card(name: string): string
		return '{"name":"' .. name .. '","question":"Keep ' .. name .. '?","yes":"Keep","no":"Drop",'
			.. '"blocks":[{"kind":"text","spans":[{"text":"Keep ' .. name .. '?"}],"heading":false}]}'
	end
	return '{"id":"' .. id .. '","at":100,"kind":"form","title":"Keep one?","declinable":false,"sections":[],"fields":[],"cards":['
		.. card("one") .. "," .. card("two") .. "]}"
end

local function approval(id: string): string
	return '{"id":"' .. id .. '","at":100,"kind":"approval","title":"bash","tool":"bash","text":"Allow tool: bash\\nls"}'
end

local function select(id: string): string
	return '{"id":"' .. id .. '","at":100,"kind":"select","title":"Which?","options":[{"label":"One"}]}'
end

type Parts = { pid: number?, pane: any, session: string?, listening: boolean?, seam: string?, questions: { string }?, ended: { string }?, refused: { string }? }

local function record(parts: Parts): string
	local function list(items: { string }?): string
		return "[" .. table.concat(items or {}, ",") .. "]"
	end
	return '{"v":1,"pid":' .. (parts.pid or PID) .. ',"pane":' .. tostring(parts.pane or PANE)
		.. ',"session":"/sessions/2026_' .. (parts.session or "alpha") .. '.jsonl","seam":[' .. (parts.seam or '"showFormDialog"')
		.. '],"listening":' .. tostring(parts.listening ~= false) .. ',"note":"","questions":' .. list(parts.questions)
		.. ',"ended":' .. list(parts.ended) .. ',"refused":' .. list(parts.refused) .. "}"
end

local function ended(id: string, by: string, more: string?): string
	return '{"id":"' .. id .. '","by":"' .. by .. '","how":"answered","at":101' .. (more or "") .. "}"
end

-- The world --------------------------------------------------------------------

local function world()
	local w: any = {
		now = 100000, epoch = 500, reads = 0, moving = false,
		files = {} :: { [string]: string },
		writes = {} :: { any }, timers = {} :: { any },
		ps = { [PID] = "front" } :: { [number]: string },
		held = nil :: { () -> () }?, -- a list: `ps` answers at `release`
		silent = false, -- `ps` gives no answer
		unlisted = false, -- the folder cannot be listed
	}
	w.reader = Questions.new({
		fs = {
			list = function(path: string)
				w.reads += 1
				if w.unlisted or path ~= "/feed/questions" then error("no such folder") end
				local names = {}
				for name in w.files do table.insert(names, name) end
				table.sort(names)
				return names
			end,
			read = function(path: string, limit: number)
				w.reads += 1
				local text = w.files[string.match(path, "([^/]+)$")]
				if text == nil or #text > limit then error("cannot read") end
				return text
			end,
		},
		json = { encode = function(value) return (w.encode or json.encode)(value) end },
		now = function() return w.now end,
		time = function() return w.epoch end,
		timer = function(ms, fn) table.insert(w.timers, { at = w.now + ms, fn = fn }) end,
		write = function(pane, text)
			table.insert(w.writes, { pane = pane, text = text })
			if w.broken then error("no such pane") end
		end,
		ps = function(pids, cb)
			local function answer()
				if w.silent then return cb(nil) end
				local found = {}
				for _, pid in pids do found[pid] = w.ps[pid] end
				return cb(found)
			end
			if w.held ~= nil then table.insert(w.held, answer) else answer() end
		end,
		dir = "/feed",
		fenced = function() return w.moving end,
	} :: any)
	function w.release()
		local held = w.held
		w.held = nil
		for _, answer in held do answer() end
	end
	function w.put(parts: Parts)
		w.files[(parts.pid or PID) .. ".json"] = record(parts)
	end
	-- Runs the timers that are due in the next `ms`.
	function w.advance(ms: number)
		local till = w.now + ms
		while true do
			local due: number?, at = nil, till
			for i, timer in w.timers do
				if timer.at <= at then due, at = i, timer.at end
			end
			if due == nil then break end
			local timer = table.remove(w.timers, due)
			w.now = math.max(w.now, timer.at)
			timer.fn()
		end
		w.now = till
	end
	-- One look of the roster, a poll later.
	function w.look(): number
		w.advance(LOOK)
		return w.reader:changed(ROSTER)
	end
	return w
end

local function drawn(live: any): any
	return { question = "drawn", options = {}, live = live }
end

local function agent(extra: any?): any
	local out: any = { pane = PANE, state = "waiting_input", exact_session = "alpha", cwd = "/work", dialog = drawn({ form = true }) }
	for key, value in extra or {} do out[key] = value end
	return out
end

-- Fills a new list with `agents` and returns the first.
local function fill(w: any, ...: any): any
	local agents = { ... }
	w.reader:fill({ at = w.now, agents = agents } :: any, ROSTER)
	return agents[1]
end

local function shown(w: any, a: any): string?
	local q = w.reader:question(a.pane)
	local live = if a.dialog ~= nil then a.dialog.live else nil
	-- An approval has no tree: its call's key names it.
	local id = C.ask_id(a.dialog) or (if live ~= nil then live.key else nil)
	return if q ~= nil and q.id == id then id else nil
end

local function untouched(w: any, a: any): boolean
	return a.dialog ~= nil and a.dialog.question == "drawn" and w.reader:question(a.pane) == nil
end

-- What a card shows ------------------------------------------------------------

do
	local w = world()
	w.put({ questions = { form(A), form(B) } })
	local a = fill(w, agent())
	check("the first of two open questions shows", shown(w, a) == A)
	check("its form is the source, also with no id", w.reader:source(PANE, A) ~= nil and w.reader:source(PANE, nil) == w.reader:source(PANE, A))
	check("another id has no form", w.reader:source(PANE, B) == nil and w.reader:source(8, nil) == nil)

	w.put({ questions = { approval(A) } })
	a = fill(w, agent({ dialog = nil }))
	check("an approval shows", shown(w, a) == A and w.reader:source(PANE, nil) == nil)
	w.put({ questions = { select(A) } })
	check("a selector keeps the drawn dialog", untouched(w, fill(w, agent({ dialog = drawn({ bare = true }) }))))
	w.put({ questions = { '{"id":"' .. A .. '","at":1,"kind":"form","title":"","pane_only":"password"}' } })
	check("a question for the pane alone keeps the drawn dialog", untouched(w, fill(w, agent())))
	w.put({ listening = false, questions = { form(A) } })
	check("an omp that does not listen keeps the drawn dialog", untouched(w, fill(w, agent())))
end

do
	local w = world()
	w.put({ ended = { ended(A, "pane") } })
	for name, live in { form = { form = true }, deck = { deck = { at = 1, of = 2, done = false } }, approval = { key = "k" } } :: { [string]: any } do
		check("nothing open: a drawn " .. name .. " goes", fill(w, agent({ dialog = drawn(live) })).dialog == nil)
	end
	for name, live in { selector = { bare = true }, console = { step = "console", screen = "$" } } :: { [string]: any } do
		check("nothing open: a " .. name .. " stays", untouched(w, fill(w, agent({ dialog = drawn(live) }))))
	end
	w.put({ seam = "" })
	check("a form that the extension cannot see stays", untouched(w, fill(w, agent())))
end

do
	local w = world()
	check("no record: the drawn dialog stays", untouched(w, fill(w, agent())))
	w.files[PID .. ".json"] = '{"v":1,'
	check("a record that does not read: the drawn dialog stays", untouched(w, fill(w, agent())))
	w.files[PID .. ".json"] = string.rep(" ", 1048577)
	check("a record that is too large: the drawn dialog stays", untouched(w, fill(w, agent())))
	w.files[PID .. ".json"] = record({ pid = 9, questions = { form(A) } })
	check("a record under another pid's name does not count", untouched(w, fill(w, agent())))
	w.put({ session = "beta", questions = { form(A) } })
	check("a record of another session does not count", untouched(w, fill(w, agent())))
end

do
	local w = world()
	w.ps = {}
	w.put({ questions = { form(A) } })
	check("a dead omp's record does not count", untouched(w, fill(w, agent())))
	w = world()
	w.ps[PID] = "back"
	w.put({ questions = { form(A) } })
	check("an omp behind the shell still shows its question", shown(w, fill(w, agent())) == A)
end

do
	local w = world()
	w.ps = { [1] = "front", [2] = "front" }
	w.put({ pid = 1, pane = 7, questions = { form(A) } })
	w.put({ pid = 2, pane = 8, questions = { form(B) } })
	local a, b = agent(), agent({ pane = 8 })
	fill(w, a, b)
	check("two omps on one session: the pane decides", shown(w, a) == A and shown(w, b) == B)

	w.put({ pid = 1, pane = 98, questions = { form(A) } })
	w.put({ pid = 2, pane = 99, questions = { form(B) } })
	check("two records with an old pane: none is taken", untouched(w, fill(w, agent())))
end

do
	local w = world()
	w.put({ pane = 99, questions = { form(A) } })
	check("one record with an old pane is the agent's", shown(w, fill(w, agent())) == A)
	check("so is one with no pane", (function()
		w.put({ pane = "null", questions = { form(A) } })
		return shown(w, fill(w, agent())) == A
	end)())
	w.put({ pane = 99, questions = { form(A) } })
	check("a session guessed from the folder is not enough", untouched(w, fill(w, agent({ exact_session = "beta", omp_session = "alpha", guessed = true }))))
	check("the pane in the record is another agent's: not taken", untouched(w, fill(w, agent(), agent({ pane = 99, state = "idle" }))))
	w.ps[5] = "front"
	w.put({ pid = 5, pane = 98 })
	w.ps[PID] = nil
	w.now += 60000
	check("a dead second record is no second one", fill(w, agent()).dialog == nil)
end

do
	local w = world()
	w.put({ questions = { form(A) } })
	local a = fill(w, agent({ remote = { host = "server", state = "ready" } }))
	check("an agent on another host keeps its dialog", untouched(w, a) and w.reads == 0)
	check("and takes no answer here", w.reader:send(a, "m", A, "cancel") == false and #w.writes == 0)
end

-- The first `ps` ---------------------------------------------------------------

do
	local w = world()
	w.held = {}
	w.put({ questions = { form(A) } })
	local a = fill(w, agent())
	check("until ps answers, neither dialog shows", a.dialog == nil and w.reader:question(PANE) == nil)
	local before = w.look()
	w.release()
	check("its answer calls for a new fill", w.look() > before)
	check("which shows the question", shown(w, fill(w, agent())) == A)

	for name, case in { dead = { tries = 1, stop = function(v) v.ps = {} end }, ["no answer"] = { tries = 3, stop = function(v) v.silent = true end } } :: { [string]: any } do
		w = world()
		w.held = {}
		w.put({ questions = { form(A) } })
		fill(w, agent())
		before = w.look()
		case.stop(w)
		w.release()
		for try = 2, case.tries do
			check("ps: " .. name .. ": neither dialog shows before try " .. try, w.look() == before and fill(w, agent()).dialog == nil)
			w.advance(2000)
		end
		check("ps: " .. name .. ": a new fill too", w.look() > before)
		check("ps: " .. name .. ": the drawn dialog is back", untouched(w, fill(w, agent())))
		before = w.reader:changed(ROSTER)
		w.advance(2000)
		w.held = {}
		check("ps: " .. name .. ": a later try does not hide it", w.look() == before and untouched(w, fill(w, agent())))
	end

	w = world()
	w.silent = true
	w.put({ questions = { form(A) } })
	fill(w, agent())
	before = w.look()
	w.silent = false
	w.advance(2000)
	check("ps: the second try answers: the question shows", w.look() > before and shown(w, fill(w, agent())) == A)
end

-- A record that is out of reach for a moment --------------------------------------

do
	local w = world()
	w.put({ questions = { form(A) } })
	fill(w, agent())
	w.put({ listening = false, questions = { form(A) } })
	w.look()
	local a = fill(w, agent())
	check("omp's extension reloads: its question stays on the card", shown(w, a) == A)
	check("and takes no answer meanwhile", w.reader:send(a, "m", A, "cancel") == false and #w.writes == 0)
	w.put({ listening = false, questions = { form(B) } })
	check("another question does not come on it", untouched(w, fill(w, agent())))

	w = world()
	w.put({ questions = { form(A) } })
	fill(w, agent())
	w.unlisted = true
	w.look()
	check("the folder cannot be listed: the question stays", shown(w, fill(w, agent())) == A)
	w.put({ questions = { form(B) } })
	check("and its record is still read", shown(w, fill(w, agent())) == B)
	w.files = {}
	check("a record that went with its folder does not count", untouched(w, fill(w, agent())))
end

-- `changed` --------------------------------------------------------------------

do
	local w = world()
	w.put({ questions = { form(A) } })
	fill(w, agent())
	local before = w.reader:changed(ROSTER)
	check("nothing new: no growth", w.look() == before and w.look() == before)
	fill(w, agent())
	check("a second fill of the same is nothing new", w.look() == before)
	w.ps[2] = "front"
	w.put({ pid = 2, pane = 8, session = "beta", questions = { form(B) } })
	check("another agent's record is nothing new", w.look() == before)
	w.put({ questions = { form(A), form(D) } })
	local after = w.look()
	check("a new question grows it", after > before)
	w.put({ questions = { form(D) }, ended = { ended(A, "pane") } })
	local last = w.look()
	check("an end grows it", last > after and w.look() == last)
	check("then the next question shows", shown(w, fill(w, agent())) == D)

	local cut = string.gsub(approval(A), "}$", ',"rest":"force: true"}')
	w.put({ questions = { cut } })
	w.look()
	fill(w, agent())
	before = w.look()
	w.put({ questions = { (string.gsub(cut, '"rest":"force: true"', '"rest_chars":90000')) } })
	check("a call whose rest went grows it", w.look() > before)
end

do
	local w = world()
	w.put({ questions = { form(A) } })
	fill(w, agent({ state = "working" }))
	w.look()
	check("no agent waits: no file is read", w.reads == 0)
	fill(w, agent())
	check("an agent waits: it reads", w.reads > 0)
	fill(w, agent({ state = "working" }))
	local reads = w.reads
	w.look()
	check("the wait ended: it reads no more", w.reads == reads)
	check("and the question is off the card", w.reader:question(PANE) == nil)

	fill(w, agent())
	w.reader:fill({ at = w.now, agents = {} } :: any, 2)
	w.advance(6000)
	reads = w.reads
	w.reader:changed(2)
	check("a closed roster's list makes nobody read", w.reads == reads)
end

-- A deck's verdicts ------------------------------------------------------------

do
	local w = world()
	w.put({ questions = { deck(D) } })
	local a = fill(w, agent())
	local before = w.look()
	check("a deck shows with its store", shown(w, a) == D and #w.reader:deck(PANE).to == 0 and w.reader:source(PANE, nil) == nil)
	check("a verdict on another question does nothing", not w.reader:decide(PANE, A, "yes") and w.reader:changed(ROSTER) == before)
	check("a verdict grows changed", w.reader:decide(PANE, D, "yes") and w.reader:changed(ROSTER) > before)
	check("the next fill shows the card after it", fill(w, agent()).dialog.live.deck.at == 2)
	w.reader:decide(PANE, D, "skip")
	check("no verdict after the last card", not w.reader:decide(PANE, D, "no"))
	check("undo takes one back", w.reader:undo(PANE, D) and #w.reader:deck(PANE).to == 1)

	local saved = json.decode(json.encode(w.reader:dump()))
	local after = world()
	after.put({ questions = { deck(D) } })
	after.reader:restore(saved)
	fill(after, agent())
	check("the verdicts come back after a reload", after.reader:deck(PANE).to[1] == true and #after.reader:deck(PANE).to == 1)
	after.reader:decide(PANE, D, "no")
	after.reader:restore(saved)
	check("a second roster's restore leaves newer verdicts", #after.reader:deck(PANE).to == 2)

	check("start over", w.reader:restart(PANE, D) and #w.reader:deck(PANE).to == 0 and w.reader:dump() == nil)
	w.reader:decide(PANE, D, "yes")
	w.put({ ended = { ended(D, "pane") } })
	fill(w, agent())
	check("the verdicts go with their question", w.reader:deck(PANE) == nil and w.reader:dump() == nil)
end

-- Sending ----------------------------------------------------------------------

local MSG = "1.gen.4"

-- A world whose card shows the form A.
local function asked(): (any, any)
	local w = world()
	w.put({ questions = { form(A) } })
	return w, fill(w, agent())
end

do
	local w, a = asked()
	w.held = {}
	local went = w.reader:send(a, MSG, A, { fields = { { name = "name", text = "a\nb\27[201~" } } })
	check("nothing is written before ps answers", went and #w.writes == 0 and w.reader:acks()[MSG].status == "confirming")
	w.epoch = 503
	w.release()
	local text = if w.writes[1] then w.writes[1].text else ""
	local body = string.match(text, "^\27%[200~simul%-answer:(.*)\27%[201~$")
	check("one bracketed paste goes to the agent's pane", #w.writes == 1 and w.writes[1].pane == PANE and body ~= nil)
	check("with no control character inside", body ~= nil and string.find(body, "%c") == nil)
	local value = json.decode(body or "{}")
	check("it names msg, id, the time of the write and the answer", value.msg == MSG and value.id == A and value.at == 503
		and value.answer.fields[1].text == "a\nb\27[201~")

	check("the same msg again writes nothing", w.reader:send(a, MSG, A, "cancel") and #w.writes == 1)
	check("nor does another answer while one is out", w.reader:send(a, "other", A, "cancel") == false and #w.writes == 1)
	local before = w.reader:changed(ROSTER)
	w.put({ ended = { ended(A, "card", ',"msg":"' .. MSG .. '"') } })
	w.advance(50)
	local ack = w.reader:acks()[MSG]
	check("the record's end is the result", ack.status == "done" and ack.detail == nil and ack.at == 503)
	check("a result grows changed", w.reader:changed(ROSTER) > before)
	w.reader:forget(MSG)
	check("a forgotten msg is not sent again", w.reader:acks()[MSG] == nil and w.reader:send(a, MSG, A, "cancel") and #w.writes == 1)
	w.advance(30000)
	check("no timer stays", #w.timers == 0)
end

do
	local w = world()
	w.put({ pane = 99, questions = { form(A) } })
	w.reader:send(fill(w, agent()), MSG, A, "cancel")
	check("with an old pane in the record, the write goes to the listed pane", #w.writes == 1 and w.writes[1].pane == PANE)
end

-- Each check right before the write stops it.
for name, case in {
	["the omp died"] = { function(w) w.ps = {} end, "failed", "This omp ended" },
	["omp is in the background"] = { function(w) w.ps[PID] = "back" end, "failed", "omp is not in front in its pane" },
	["ps gave no answer"] = { function(w) w.silent = true end, "failed" },
	["the question ended"] = { function(w) w.put({ questions = { form(B) }, ended = { ended(A, "omp") } }) end, "refused", "the question is gone" },
	["the pane was first"] = { function(w) w.put({ ended = { ended(A, "pane") } }) end, "refused", "its pane answered it first" },
	["the session changed"] = { function(w) w.put({ session = "beta", questions = { form(A) } }) end, "refused" },
	["omp stopped listening"] = { function(w) w.put({ listening = false, questions = { form(A) } }) end, "refused" },
	["the record went"] = { function(w) w.files = {} end, "refused" },
	["the folder moves"] = { function(w) w.moving = true end, "refused", "This folder is moving" },
} :: { [string]: { any } } do
	local w, a = asked()
	w.held = {}
	local went = w.reader:send(a, MSG, A, "cancel")
	case[1](w)
	w.release()
	local ack = w.reader:acks()[MSG]
	check("stopped before the write: " .. name, went and #w.writes == 0 and ack.status == case[2] and (case[3] == nil or ack.detail == case[3]), ack.detail)
end

do
	local w, a = asked()
	w.held = {}
	w.reader:send(a, MSG, A, "cancel")
	w.reader:forget(MSG)
	w.release()
	check("an answer that nobody waits for any more is not written", #w.writes == 0)
end

for name, case in {
	["another question's id"] = { A = B },
	["an id that is no id"] = { A = "aaaaaaaaaaaaaaa'" },
	["a msg with a space"] = { msg = "a b" },
	["a msg that is too long"] = { msg = string.rep("a", 65) },
	["too much text"] = { encode = function() return string.rep("x", 1048577) end },
	["text that JSON cannot hold"] = { encode = function() error("not UTF-8") end },
	["a folder that moves"] = { moving = true },
} :: { [string]: any } do
	local w, a = asked()
	w.encode, w.moving = case.encode, case.moving == true
	local went, why = w.reader:send(a, case.msg or MSG, case.A or A, "cancel")
	check("does not start: " .. name, went == false and type(why) == "string" and #w.writes == 0 and next(w.reader:acks()) == nil)
end

do
	local w, a = asked()
	w.encode = function() return '"\27[201~rm"' end
	w.reader:send(a, MSG, A, "cancel")
	check("JSON with a raw ESC is not written", #w.writes == 0 and w.reader:acks()[MSG].status == "failed")
	w, a = asked()
	w.broken = true
	w.reader:send(a, MSG, A, "cancel")
	w.advance(30000)
	check("a write that raises fails once and is not tried again", #w.writes == 1 and w.reader:acks()[MSG].status == "failed")
end

-- Results ----------------------------------------------------------------------

-- The ack once the record holds `parts`.
local function result(parts: Parts): any
	local w, a = asked()
	w.reader:send(a, MSG, A, "cancel")
	w.put(parts)
	w.advance(50)
	return w.reader:acks()[MSG]
end

do
	local own = ',"msg":"' .. MSG .. '"'
	local ack = result({ ended = { ended(A, "card", own .. ',"pane":["Size?","Color?"],"replaced":["Name?"]') } })
	check("done says what the pane's part was", ack.status == "done"
		and ack.detail == "Sent with the pane's answer to: Size?, Color?. Replaced the pane's answer to: Name?", ack.detail)
	ack = result({ ended = { ended(A, "card", own .. ',"fault":"the pane\\u0027s part is lost"') } })
	check("a failed merge reports that only the card went", ack.status == "done"
		and ack.detail == "Sent the card's answer only: the pane's part is lost", ack.detail)
	ack = result({ questions = { form(A) }, refused = { '{"msg":"' .. MSG .. '","id":"' .. A .. '","why":"check","fields":{"0":"Enter a number"},"at":101}' } })
	check("a failed check names its fields", ack.status == "refused" and ack.fields ~= nil and ack.fields[1] == "Enter a number")
	local refused = { '{"msg":"' .. MSG .. '","id":"' .. A .. '","why":"gone","at":101}' }
	ack = result({ ended = { ended(A, "omp") }, refused = refused })
	check("gone", ack.status == "refused" and ack.detail == "the question is gone" and ack.fields == nil)
	ack = result({ ended = { ended(A, "pane") }, refused = refused })
	check("the pane answered it first", ack.status == "refused" and ack.detail == "its pane answered it first")
	ack = result({ questions = { form(A) }, refused = { '{"msg":"' .. MSG .. '","id":"' .. A .. '","why":"late","at":101}' } })
	check("any other reason shows as it is", ack.status == "refused" and ack.detail == "late")
	ack = result({ questions = { form(A) }, ended = { ended(B, "card", ',"msg":"other"') } })
	check("another answer's result is not this one's", ack.status == "confirming")
end

for name, files in { ["its record stays"] = false, ["its record went"] = true } do
	local w, a = asked()
	w.reader:send(a, MSG, A, "cancel")
	w.ps = {}
	if files then w.files = {} end
	w.advance(2500)
	local ack = w.reader:acks()[MSG]
	check("omp died with the answer, " .. name, ack.status == "failed" and ack.detail == "This omp ended")
end

do
	local w, a = asked()
	w.reader:send(a, MSG, A, "cancel")
	-- The agent works on: the answer alone keeps the reader looking.
	fill(w, agent({ state = "working" }))
	w.advance(5000)
	check("no result yet", w.reader:acks()[MSG].status == "confirming")
	w.put({ ended = { ended(A, "card", ',"msg":"' .. MSG .. '"') } })
	w.advance(250)
	check("a slow result is found too", w.reader:acks()[MSG].status == "done")

	w, a = asked()
	w.reader:send(a, MSG, A, "cancel")
	w.advance(19000)
	check("19 s: still waiting", w.reader:acks()[MSG].status == "confirming")
	w.advance(1500)
	local ack = w.reader:acks()[MSG]
	check("20 s: unconfirmed", ack.status == "unconfirmed" and ack.detail == "omp did not confirm the answer. Look at its pane")
	check("and it was written once", #w.writes == 1 and #w.timers == 0)
	check("a new try may start", w.reader:send(a, "next", A, "cancel") and #w.writes == 2)
end

-- What `ps` prints ---------------------------------------------------------------

do
	local function read(stdout: string, status: number, more: any?): any
		local out: any = { stdout = stdout, stderr = "", status = status }
		for key, value in more or {} do out[key] = value end
		return Questions.processes(out, { 11, 12, 13, 14, 15 })
	end
	local found = read("   11 S+\n   12 Ss\n   13 T+\n   14 Z+\n", 0)
	check("ps: in front, behind, stopped, zombie, missing", found[11] == "front" and found[12] == "back" and found[13] == "back"
		and found[14] == nil and found[15] == nil)
	check("ps: exit 1 with no line means that none lives", next(read("", 1)) == nil)
	check("ps: a time limit, an error or another pid proves nothing", read("", 0, { timed_out = true }) == nil
		and read("", 1, { stderr = "ps: bad" }) == nil and read("", 2) == nil and read("99 S+\n", 0) == nil)
end

T.done()
