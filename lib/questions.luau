--!strict
-- omp's open questions, from the record that omp's extension writes for each
-- omp process (`<feed folder>/questions/<pid>.json`, omp/FEED.md), and the way
-- back: an answer goes as ONE bracketed paste into the agent's pane, which the
-- extension takes before omp's editor sees it. Host half only: the window half
-- has no `tern.pane.write`.
--
-- One reader serves every roster of the VM. It has no clock of its own while a
-- question waits: the rosters' looks (`changed`) make it read, so a closed
-- roster costs nothing. Only an answer that is out runs a timer.
local C = require("./contracts")
local Feed = require("./feed")
local QuestionView = require("./question_view")
local DeckAnswers = require("./deck_answers")

local Questions = {}

local BYTES = QuestionView.MAX_BYTES -- the largest record that is read, and the largest answer that omp takes
local LOOK_MS = 200 -- the records are read at most this often for the looks of all rosters
local LISTED_MS = 5000 -- a roster that did not look for this long no longer makes the reader read
local LIVE_MS = 60000 -- how long `ps`'s word on a process counts for showing its question
local RETRY_MS = 2000 -- the next try after a `ps` that gave no answer
local FIRST_TRIES = 3 -- so many such tries before the drawn dialog shows for a process that `ps` never judged
local FAST_MS, FAST_FOR_MS, SLOW_MS = 50, 2000, 250 -- how often a result is looked for: fast at first
local DEATH_MS = 2000 -- how often a process that owes a result is looked at
local RESULT_MS = 20000 -- no result by then: nobody knows what omp did with the answer

-- What `ps` says of each process it was asked for: "front" when it may read its
-- terminal, "back" when something else has it. One that is not there is dead.
-- Nil: `ps` gave no answer, which proves nothing.
export type Processes = { [number]: "front" | "back" }

export type Api = {
	fs: any, -- tern.fs: list, read
	json: any, -- tern.json: encode
	now: () -> number, -- monotonic ms
	time: () -> number, -- epoch s
	timer: (ms: number, fn: () -> ()) -> any,
	write: (pane: number, text: string) -> (),
	ps: (pids: { number }, cb: (Processes?) -> ()) -> (),
	dir: string,
	fenced: (agent: any) -> boolean,
}

-- The last read of one omp's record. `raw`: the bytes `record` came from, so a
-- file that did not change is not parsed again. `live`: nil until `ps` spoke.
-- `new`: its first `ps` can still answer; `tries` counts those that did not.
type File = { raw: string?, record: QuestionView.Record?, session: string?, live: boolean?, new: boolean, tries: number, check_at: number }

-- The verdicts on one deck. `saved`: what a reload kept, until the question is
-- read again and can say whether they fit.
type Deck = { pid: number, state: DeckAnswers.State?, saved: any }

-- An answer without a result yet. `wrote_at`: nil until it went to the pane.
type Out = { pid: number, id: string, wrote_at: number?, check_at: number }

type Listed = { list: C.List, seen: number }

local function waits(agent: C.Agent): boolean
	return agent.state == "waiting_input" and agent.remote == nil
end

local function of_session(file: File, agent: C.Agent): boolean
	return file.session ~= nil and (file.session == agent.exact_session or file.session == agent.omp_session)
end

local function find(record: QuestionView.Record, id: string): QuestionView.Question?
	for _, q in record.questions do
		if q.id == id then return q end
	end
	return nil
end

-- Why the question `id` takes no answer any more.
local function gone(record: QuestionView.Record, id: string): string
	for _, ended in record.ended do
		if ended.id == id and ended.by == "pane" then return "its pane answered it first" end
	end
	return "the question is gone"
end

-- What the pane's own changes did to an answer that omp took.
local function taken(ended: QuestionView.Ended): string?
	if ended.fault ~= nil then return "Sent the card's answer only: " .. ended.fault end
	local parts: { string } = {}
	if #ended.pane > 0 then
		table.insert(parts, "Sent with the pane's answer to: " .. table.concat(ended.pane, ", "))
	end
	if #ended.replaced > 0 then
		table.insert(parts, "Replaced the pane's answer to: " .. table.concat(ended.replaced, ", "))
	end
	return if #parts > 0 then table.concat(parts, ". ") else nil
end

-- omp drew this dialog for a question that the record would hold while it is
-- open. A form counts only when the extension stands in the way of omp's form
-- method; a selector and a console are never the record's.
local function recorded(dialog: C.Dialog, record: QuestionView.Record): boolean
	local live = dialog.live
	if live == nil then return false end
	if live.key ~= nil then return true end
	return (live.form == true or live.deck ~= nil) and record.seam.showFormDialog == true
end

function Questions.new(api: Api)
	local reader = {}
	local folder = api.dir .. "/questions"
	local files: { [number]: File } = {} -- by pid
	local lists: { [number]: Listed } = {} -- by roster pane
	local shown: { [number]: QuestionView.Question } = {} -- by agent pane
	local marks: { [number]: string } = {} -- by agent pane: what `changed` compares
	local decks: { [string]: Deck } = {} -- by question id
	local outs: { [string]: Out } = {} -- by msg
	local acks: { [string]: C.Ack } = {} -- by msg
	local sent: { [string]: boolean } = {} -- every msg that ever started: none starts twice
	local count = 0
	local read_at = -math.huge
	local armed = false

	-- The agents that wait for you, by pane, from the newest list that names
	-- each. `looking`: only from rosters that still look.
	local function waiting(looking: boolean): { [number]: C.Agent }
		local now = api.now()
		local agents: { [number]: C.Agent } = {}
		local at: { [number]: number } = {}
		for _, listed in lists do
			if looking and now - listed.seen > LISTED_MS then continue end
			for _, agent in listed.list.agents do
				if at[agent.pane] == nil or listed.list.at > at[agent.pane] then
					at[agent.pane] = listed.list.at
					agents[agent.pane] = if waits(agent) then agent else nil
				end
			end
		end
		return agents
	end

	-- Asks `ps` about `pids`. `done` gets its answer, nil when it gave none.
	local function check(pids: { number }, done: ((Processes?) -> ())?)
		api.ps(pids, function(found)
			for _, pid in pids do
				local file = files[pid]
				if file == nil then continue end
				if found ~= nil then
					file.new, file.live = false, found[pid] ~= nil
				else
					file.tries += 1
					file.new = file.new and file.tries < FIRST_TRIES
					file.check_at = api.now() + RETRY_MS
				end
			end
			if done ~= nil then done(found) end
		end)
	end

	-- Reads the records. `all`: every file; else only the new ones and those
	-- that a waiting agent or an answer needs, as a look does this for hours.
	local function scan(all: boolean)
		local now = api.now()
		read_at = now
		local agents = waiting(true)
		local owed: { [number]: boolean } = {}
		for _, out in outs do owed[out.pid] = true end
		local function needed(file: File): boolean
			for pane, agent in agents do
				if of_session(file, agent) or (file.record ~= nil and file.record.pane == pane) then return true end
			end
			return false
		end

		local ok, names = pcall(api.fs.list, folder)
		if not ok then
			-- The known records are read by name: a question whose record is still
			-- there keeps its card, and with it the draft.
			names = {}
			for pid in files do table.insert(names, pid .. ".json") end
		end
		local found: { [number]: File } = {}
		local due: { number } = {}
		for _, name in names do
			local digits = string.match(name, "^(%d+)%.json$")
			local pid = if digits ~= nil then tonumber(digits) else nil
			if pid == nil then continue end
			local file: File = files[pid] or { new = true, tries = 0, check_at = 0 }
			found[pid] = file
			if all or file.record == nil or owed[pid] or needed(file) then
				-- The writer renames whole files into place, so a read gets the old
				-- record or the new one. It fails when the file went or is too large.
				local read, raw = pcall(api.fs.read, folder .. "/" .. name, BYTES)
				if not read then
					file.raw, file.record, file.session = nil, nil, nil
				elseif raw ~= file.raw then
					local record = QuestionView.read(raw)
					if record ~= nil and record.pid ~= pid then record = nil end
					file.raw, file.record = raw, record
					file.session = if record ~= nil and record.session ~= nil then Feed.session_id(record.session) else nil
				end
			end
			if file.record ~= nil and now >= file.check_at and needed(file) then
				file.check_at = now + LIVE_MS
				table.insert(due, pid)
			end
		end
		files = found
		if #due > 0 then check(due) end

		-- Verdicts go with their question, not with one read that failed.
		if ok then
			for id, deck in decks do
				local file = files[deck.pid]
				if file == nil or file.live == false or (file.record ~= nil and find(file.record, id) == nil) then decks[id] = nil end
			end
		end
	end

	-- The record of `agent`: its pane's, else the only one of its session. A
	-- resumed pane can carry an old pane number in its environment, but with two
	-- omps on one session a guess could answer the other one's question.
	-- `early`: takes a process as alive until its first `ps` answers.
	local function owner(agent: C.Agent, early: boolean?): (QuestionView.Record?, number?)
		if agent.remote ~= nil then return nil, nil end
		local own: QuestionView.Record?, owns = nil, 0
		local lone: QuestionView.Record?, others, file_of = nil, 0, nil :: File?
		for _, file in files do
			local record = file.record
			if record == nil or file.live == false or not of_session(file, agent) then continue end
			local lives = file.live == true or (early == true and file.new)
			if record.pane == agent.pane then
				if lives then own, owns = record, owns + 1 end
			else
				-- One that `ps` has not judged yet counts: it can be the second.
				others += 1
				if lives then lone, file_of = record, file end
			end
		end
		if own ~= nil then
			if owns ~= 1 then return nil, nil end
			return own, own.pid
		end
		if lone == nil or file_of == nil or others ~= 1 or agent.guessed then return nil, nil end
		-- The number in the record is no old one when a listed agent of the same
		-- session has that pane.
		local now = api.now()
		for _, listed in lists do
			if now - listed.seen > LISTED_MS then continue end
			for _, other in listed.list.agents do
				if other.pane == lone.pane and other.remote == nil and of_session(file_of, other) then return nil, nil end
			end
		end
		return lone, lone.pid
	end

	-- Counts what a card must show anew: which questions are open for each
	-- waiting agent, and whether they take an answer. The first look at an agent
	-- only notes it, as its roster is reading that list now.
	local function compare()
		local agents = waiting(false)
		for pane, agent in agents do
			local record = owner(agent)
			local parts: { string } = {}
			if record ~= nil then
				table.insert(parts, record.pid .. ":" .. tostring(record.listening))
				for _, q in record.questions do
					-- omp's extension can take `rest` out later, for its length alone.
					table.insert(parts, q.id .. ":" .. (q.pane_only or "") .. ":" .. tostring(q.rest_chars))
				end
			elseif owner(agent, true) ~= nil then
				-- Any word of `ps` changes this, so the card is filled again.
				parts[1] = "?"
			end
			local mark = table.concat(parts, " ")
			if marks[pane] ~= nil and marks[pane] ~= mark then count += 1 end
			marks[pane] = mark
		end
		for pane in marks do
			if agents[pane] == nil then marks[pane], shown[pane] = nil, nil end
		end
	end

	local function acknowledge(msg: string, status: C.Status, detail: string?, fields: { [number]: string }?)
		acks[msg] = { status = status, gen = "", at = api.time(), detail = detail, fields = fields }
	end

	local function finish(msg: string, status: C.Status, detail: string?, fields: { [number]: string }?)
		outs[msg] = nil
		acknowledge(msg, status, detail, fields)
		count += 1
	end

	-- omp names every answer it got once, in `ended` or in `refused`.
	local function settle()
		for msg, out in table.clone(outs) do
			local file = files[out.pid]
			local record = if file ~= nil then file.record else nil
			if out.wrote_at == nil or record == nil then continue end
			for _, ended in record.ended do
				if ended.msg ~= msg then continue end
				if ended.how == "failed" then
					finish(msg, "failed", "omp did not take the answer. Look at its pane")
				else
					finish(msg, "done", taken(ended))
				end
				break
			end
			for _, refused in record.refused do
				if refused.msg ~= msg or outs[msg] == nil then continue end
				if refused.why == "check" then
					finish(msg, "refused", "omp found an error in the fields", refused.fields)
				else
					finish(msg, "refused", if refused.why == "gone" then gone(record, out.id)
						elseif refused.why == "pane only" then "omp takes this answer only in its pane"
						else refused.why)
				end
			end
		end
	end

	local function refresh(all: boolean)
		scan(all)
		compare()
		settle()
	end

	-- Looks for the results until none is owed.
	local poll: () -> ()
	local function arm()
		if armed then return end
		local wait: number? = nil
		for _, out in outs do
			if out.wrote_at == nil then continue end
			wait = math.min(wait or SLOW_MS, if api.now() - out.wrote_at < FAST_FOR_MS then FAST_MS else SLOW_MS)
		end
		if wait == nil then return end
		armed = true
		api.timer(wait, poll)
	end
	function poll()
		armed = false
		refresh(false)
		local now = api.now()
		for msg, out in table.clone(outs) do
			if out.wrote_at == nil or outs[msg] ~= out then continue end
			if now - out.wrote_at >= RESULT_MS then
				finish(msg, "unconfirmed", "omp did not confirm the answer. Look at its pane")
			elseif now >= out.check_at then
				out.check_at = now + DEATH_MS
				check({ out.pid }, function(found)
					if found == nil or found[out.pid] ~= nil or outs[msg] ~= out then return end
					-- It can have taken the answer just before it ended.
					refresh(false)
					if outs[msg] == out then finish(msg, "failed", "This omp ended") end
				end)
			end
		end
		arm()
	end

	-- Puts the recorded questions on the cards of `list`, which roster
	-- `roster_pane` just read: sets or removes `agent.dialog`.
	function reader:fill(list: C.List, roster_pane: number, saved: { any }?, fields: { [string]: C.Draft }?)
		lists[roster_pane] = { list = list, seen = api.now() }
		if next(waiting(true)) == nil then
			compare()
			return
		end
		refresh(true)
		for _, agent in list.agents do
			if not waits(agent) then continue end
			local pane = agent.pane
			local before = shown[pane]
			local previous = if before ~= nil then before.id else nil
			-- Simul can restart while omp reloads. A saved draft also identifies
			-- the question we showed, even before this reader's first look.
			if previous == nil and saved ~= nil then
				for _, draft in saved do
					if draft.pane == pane and draft.recorded then
						previous = draft.ask
						break
					end
				end
			end
			-- Text still in the editor has no entry in the form's answers yet.
			if previous == nil and fields ~= nil then
				for _, draft in fields do
					if draft.pane == pane and not draft.ended and draft.asked_by ~= nil then
						previous = draft.asked_by.card
						if previous ~= nil then break end
					end
				end
			end
			shown[pane] = nil
			local record = owner(agent)
			if record == nil then
				-- The drawn dialog has another id: shown for the moment until `ps`
				-- answers, it would end the draft that a reload just brought back.
				local early = owner(agent, true)
				if early ~= nil then
					local first = early.questions[1]
					if first ~= nil and (early.listening or previous == first.id) and QuestionView.supported(first) then agent.dialog = nil end
				end
				continue
			end
			-- omp shows its dialogs one after the other.
			local q = record.questions[1]
			-- A question outlives a reload of omp's extension, which does not listen
			-- for a moment: the drawn dialog's other id would end the draft. `taker`
			-- refuses an answer until it listens again.
			if not record.listening and (q == nil or previous ~= q.id) then continue end
			if q == nil then
				-- The window's list is up to one poll older than the record.
				if agent.dialog ~= nil and recorded(agent.dialog, record) then agent.dialog = nil end
				continue
			end
			if not QuestionView.supported(q) then continue end
			local state: DeckAnswers.State? = nil
			if q.kind == "form" and #q.cards > 0 then
				local deck: Deck = decks[q.id] or { pid = record.pid }
				state = deck.state or DeckAnswers.restore(deck.saved, q) or DeckAnswers.new(q)
				deck.state, deck.saved = state, nil
				decks[q.id] = deck
			end
			local dialog = QuestionView.dialog(q, state)
			if dialog ~= nil then
				agent.dialog = dialog
				shown[pane] = q
			end
		end
	end

	-- A number that grows when a card must be filled again. Roster `roster_pane`
	-- calls this at each look.
	function reader:changed(roster_pane: number): number
		local now = api.now()
		local listed = lists[roster_pane]
		if listed ~= nil then listed.seen = now end
		if now - read_at >= LOOK_MS and next(waiting(true)) ~= nil then refresh(false) end
		return count
	end

	-- The question that `fill` put on the card of `pane`.
	function reader:question(pane: number): QuestionView.Question?
		return shown[pane]
	end

	-- Its form; nil without one, or when `ask` names another question.
	function reader:source(pane: number, ask: string?): any
		local q = shown[pane]
		if q == nil or (ask ~= nil and ask ~= q.id) then return nil end
		return QuestionView.spec(q)
	end

	function reader:deck(pane: number): DeckAnswers.State?
		local q = shown[pane]
		local deck = if q ~= nil then decks[q.id] else nil
		return if deck ~= nil then deck.state else nil
	end

	-- The verdicts on the deck `id`, when the card of `pane` still shows it.
	local function deck_of(pane: number, id: string): DeckAnswers.State?
		local q = shown[pane]
		return if q ~= nil and q.id == id then reader:deck(pane) else nil
	end

	function reader:decide(pane: number, id: string, verdict: "yes" | "no" | "skip"): boolean
		local state = deck_of(pane, id)
		if state == nil or not DeckAnswers.decide(state, verdict) then return false end
		count += 1
		return true
	end

	function reader:undo(pane: number, id: string): boolean
		local state = deck_of(pane, id)
		if state == nil or not DeckAnswers.undo(state) then return false end
		count += 1
		return true
	end

	function reader:restart(pane: number, id: string): boolean
		local state = deck_of(pane, id)
		if state == nil then return false end
		DeckAnswers.restart(state)
		count += 1
		return true
	end

	-- Reads the record again and returns the pid that takes an answer to `id` in
	-- the agent's pane now, or nil and why none does.
	local function taker(agent: C.Agent, id: string): (number?, string?)
		if agent.remote ~= nil then return nil, "it runs on another host" end
		if api.fenced(agent) then return nil, "This folder is moving" end
		scan(true)
		local record, pid = owner(agent)
		if record == nil then return nil, "the question is gone" end
		if not record.listening then return nil, "omp takes answers only in its pane now" end
		local q = find(record, id)
		if q == nil then return nil, gone(record, id) end
		if q.pane_only ~= nil then return nil, "omp takes this answer only in its pane" end
		return pid, nil
	end

	-- Starts the answer `answer` to the question `id`, under the sender's own id
	-- `msg`. False and why when it cannot start; else the rest is in `acks`. A
	-- `msg` starts once: a second call with it does nothing.
	function reader:send(agent: C.Agent, msg: string, id: string, answer: any): (boolean, string?)
		if sent[msg] then return true, nil end
		if #msg > 64 or string.match(msg, "^[%w_%.%-]+$") == nil then return false, "the answer has a bad id" end
		if #id ~= 16 or string.match(id, "^%x+$") == nil then return false, "the question has a bad id" end
		for _, out in outs do
			if out.id == id then return false, "an answer is on its way" end
		end
		local pid, why = taker(agent, id)
		if pid == nil then return false, why end
		local function encode(): (boolean, any)
			return pcall(api.json.encode, { msg = msg, id = id, at = api.time(), answer = answer })
		end
		-- Text that JSON cannot hold, or too much of it, fails now, not after `ps`.
		local encoded, json = encode()
		if not encoded then return false, "the answer has text that cannot be sent" end
		if #json > BYTES then return false, "the answer is too long" end

		local out: Out = { pid = pid, id = id, check_at = 0 }
		sent[msg], outs[msg] = true, out
		acknowledge(msg, "confirming")
		check({ pid }, function(found)
			if outs[msg] ~= out then return end
			if found == nil then return finish(msg, "failed", "Simul could not look at this omp") end
			if found[pid] == nil then return finish(msg, "failed", "This omp ended") end
			-- After Ctrl-Z the shell would get the text.
			if found[pid] ~= "front" then return finish(msg, "failed", "omp is not in front in its pane") end
			local now_pid, now_why = taker(agent, id)
			if now_pid ~= pid then return finish(msg, "refused", now_why or "the question is gone") end
			local _, text = encode()
			-- A raw control character could end the paste early and type the rest.
			if string.find(text, "[\0-\31]") ~= nil or #text > BYTES then
				return finish(msg, "failed", "the answer has text that cannot be sent")
			end
			-- Noted before the write: whatever the write does, no second one follows.
			local now = api.now()
			out.wrote_at, out.check_at = now, now + DEATH_MS
			if not pcall(api.write, agent.pane, "\27[200~simul-answer:" .. text .. "\27[201~") then
				return finish(msg, "failed", "the pane took no text")
			end
			arm()
			return
		end)
		return true, nil
	end

	-- What became of each answer, by msg.
	function reader:acks(): { [string]: C.Ack }
		return acks
	end

	-- The sender took the result in (or no longer waits for one).
	function reader:forget(msg: string)
		acks[msg], outs[msg] = nil, nil
	end

	-- The verdicts on open decks, for a reload; nil without any.
	function reader:dump(): any
		local saved: { [string]: any } = {}
		for id, deck in decks do
			local verdicts = if deck.state == nil then deck.saved
				elseif #deck.state.to > 0 then DeckAnswers.dump(deck.state)
				else nil
			if verdicts ~= nil then saved[id] = { pid = deck.pid, verdicts = verdicts } end
		end
		return if next(saved) ~= nil then saved else nil
	end

	-- Takes back what `dump` gave. Every roster saves and restores all of it, so
	-- a deck that the reader holds already is newer.
	function reader:restore(saved: any)
		if type(saved) ~= "table" then return end
		for id, entry in saved do
			if type(id) == "string" and type(entry) == "table" and type(entry.pid) == "number" and decks[id] == nil then
				decks[id] = { pid = entry.pid, saved = entry.verdicts }
			end
		end
	end

	return reader
end

-- What `/bin/ps -o pid=,stat=` printed for `pids`; nil when it proves nothing.
function Questions.processes(result: any, pids: { number }): Processes?
	-- ps exits 1 when no requested process exists. Other failures prove nothing.
	if type(result) ~= "table" or result.timed_out == true or type(result.stdout) ~= "string"
		or (result.status ~= 0 and result.status ~= 1) then return nil end
	local found: Processes = {}
	for line in string.gmatch(result.stdout, "[^\n]+") do
		local digits, stat = string.match(line, "^%s*(%d+)%s+(%S+)%s*$")
		local pid = if digits ~= nil then tonumber(digits) else nil
		if pid == nil or stat == nil or table.find(pids, pid) == nil then return nil end
		-- A zombie has ended; only its parent did not look yet.
		if string.find(stat, "Z", 1, true) ~= nil then continue end
		found[pid] = if string.find(stat, "+", 1, true) ~= nil and string.find(stat, "T", 1, true) == nil then "front" else "back"
	end
	if result.status == 1 and (next(found) ~= nil or result.stderr ~= "") then return nil end
	return found
end

export type Reader = typeof(Questions.new(nil :: any))

local shared: Reader? = nil

-- The reader of this VM.
function Questions.shared(): Reader
	if shared == nil then
		-- `tern.pane` is not there in every VM that draws a roster, so each call
		-- looks its function up.
		shared = Questions.new({
			fs = tern.fs,
			json = tern.json,
			now = function() return tern.now() end,
			time = os.time,
			timer = function(ms, fn) return tern.timer(ms, function() fn() end) end,
			write = function(pane, text) tern.pane.write(pane, text) end,
			ps = function(pids, cb)
				local list: { string } = {}
				for _, pid in pids do table.insert(list, tostring(pid)) end
				local started = pcall(tern.process.run, { "/bin/ps", "-p", table.concat(list, ","), "-o", "pid=,stat=" }, { timeout_ms = 2000 }, function(result)
					cb(Questions.processes(result, pids))
				end)
				if not started then cb(nil) end
			end,
			dir = Feed.dir(tern),
			fenced = function(agent) return require("./folder_move").fenced(agent.cwd, agent.pane) end,
		})
	end
	return shared :: Reader
end

return Questions
