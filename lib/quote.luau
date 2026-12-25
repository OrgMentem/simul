--!strict
-- A quote into a reply field, in two halves. The window reads the selection
-- before Show Simul changes panes (`register`); the roster puts it in the
-- agent's field (`take`, `consume`, after `wire`). Only the roster's host
-- needs the selected text; never put it in a URL or a shared kv key.
local Model = require("./model")
local Notes = require("./notes")
local simul = require("./simul")
local Quote = {}

Quote.CHORD, Quote.ACT = "ctrl+cmd+alt+q", "quote-selection"
Quote.STALE_S = 15 -- how long a quote waits for the roster's list

local WAIT_MS, WAIT_LIMIT_MS = 100, 10000 -- for a roster that has just opened

function Quote.markdown(text: string?): string?
	if type(text) ~= "string" or string.find(text, "%S") == nil then return nil end
	local lines: { string } = {}
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		if string.sub(line, -1) == "\r" then line = string.sub(line, 1, -2) end
		table.insert(lines, line)
	end
	if string.sub(text, -1) == "\n" and lines[#lines] == "" then table.remove(lines) end
	local out: { string } = {}
	for _, line in lines do table.insert(out, "> " .. line) end
	return table.concat(out, "\n") .. "\n\n"
end

-- The roster's block hears an event once it has drawn.
local function drawn(cx: any, roster: number): boolean
	local ok, tree = pcall(function()
		return cx.session:surface(roster, { root = "main.app", nodes = 1, depth = 0 })
	end)
	return ok and tree ~= nil
end

-- `picked` quotes a review's picked lines (or its cursor's line) and says
-- whether it did: a review in front wins over an old selection in some chat.
-- Returns `open`, which shows Simul and puts `text` into the reply of the omp
-- agent in `pane`.
function Quote.register(api: any, list: (any) -> { any }, show: (any) -> number?, picked: ((any) -> boolean)?)
	local latest = 0 -- the newest quote: an older one that still waits is dropped

	-- A direct action event to the block carries the text only while the call
	-- runs (nothing is stored). The roster is on the host that holds the agent.
	local function deliver(cx: any, roster: number, act: string, value: string)
		if act ~= "quote-status" then latest += 1 end
		local mine, waited, delay = latest, 0, WAIT_MS
		local function try(now_cx: any)
			if mine ~= latest then return end
			if drawn(now_cx, roster) then
				pcall(function()
					now_cx.session:event(roster, { ev = "action", id = "main.app", act = act, value = value })
				end)
			elseif waited < WAIT_LIMIT_MS then
				local step = math.min(delay, WAIT_LIMIT_MS - waited)
				waited += step
				delay *= 2
				api.timer(step, try)
			elseif act == "quote-insert" then
				now_cx:toast("warning", "Simul did not open in time", "Nothing was quoted.")
			end
		end
		try(cx)
	end

	local function open(cx: any, pane: number?, text: string?)
		local agent = if pane then Model.by_pane(list(cx), pane) else nil
		local roster = show(cx)
		if not roster then return end
		local quoted = Quote.markdown(text)
		if not agent or agent.program ~= "omp" or (text ~= nil and quoted == nil) then
			deliver(cx, roster, "quote-status", "Select text in an omp chat first")
		elseif quoted ~= nil then
			local ok, value = pcall(api.json.encode, { pane = agent.pane, text = quoted })
			if ok then deliver(cx, roster, "quote-insert", value) end
		else
			-- A click on the waiting badge: no selection is to quote,
			-- the roster just opens that card's reply field.
			deliver(cx, roster, "quote-open", tostring(agent.pane))
		end
	end
	local function run(cx: any)
		if picked and picked(cx) then return end
		local ok, s = pcall(function() return cx.session:selection(nil, { max_chars = 4000 }) end)
		if ok and s and s.source and s.source.chat and string.find(s.text, "%S") then
			open(cx, s.pane, s.text)
		else
			open(cx, nil, nil)
		end
	end
	api.command({
		id = Quote.ACT,
		title = "Quote into reply",
		description = "Insert a review’s lines, or an omp chat’s selected text, into that agent’s reply field in Simul.",
		icon = "selection",
		keys = if api.runtime.os == "macos" then { Quote.CHORD } else {},
		run = run,
	})
	api.route.link(function(link: any, cx: any)
		if link.url ~= "tern-simul://quote-selection" then return nil end
		if type(cx.session) ~= "table" then return nil end
		run(cx)
		return { handled = true }
	end)
	pcall(function()
		api.on("annotation", function(ev: any, cx: any)
			if not Notes.clicked(ev) then return nil end
			open(cx, ev.pane, nil)
			return true
		end)
	end)
	return open
end

-- The roster half ---------------------------------------------------------------

-- What roster.luau gives this half: its rosters by pane, how it puts `text`
-- into an agent's reply field (`insert`; with `stay`, into the draft only: the
-- card and the focus stay; false when the field's text is about to go by
-- itself) or only opens the field (`reply`), how the agent's card comes on
-- screen first (`card`; false when something you have open stays over it), its
-- `notice`, and the render and save after a timer's work (`show`).
export type Wiring = {
	rosters: { [number]: any },
	insert: (roster: any, agent: any, text: string, stay: boolean) -> boolean,
	reply: (roster: any, pane: number) -> (),
	card: (roster: any, pane: number) -> boolean,
	notice: (roster: any, text: string) -> (),
	show: (roster: any) -> (),
	now: () -> number,
}

local wired: Wiring? = nil

function Quote.wire(w: Wiring)
	wired = w
end

-- Acts on the quote a roster holds, unless its list does not have the agent
-- yet: a roster that has just opened has no list. Without `text`, only the
-- reply field opens. True when it acted.
local function arrive(w: Wiring, roster: any): boolean
	local quote = roster.quote
	if quote == nil then return false end
	local agent: any = nil
	if w.now() - quote.at <= Quote.STALE_S then
		agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, quote.pane)
		if agent == nil then return false end
	end
	roster.quote = nil
	-- Input since the quote came: it must not take the focus from that.
	local stay = (roster.input_rev or 0) ~= quote.rev
	if quote.text == nil then
		if stay or agent == nil or not Model.can_send(agent) or not w.card(roster, agent.pane) then return false end
		w.reply(roster, agent.pane)
	elseif agent == nil then
		w.notice(roster, "Select text in an omp chat first")
	elseif Model.can_send(agent) then
		-- With no card on screen, its field would take your next keys unseen.
		stay = stay or not w.card(roster, agent.pane)
		if not w.insert(roster, agent, quote.text, stay) then
			w.notice(roster, "Not quoted: the text in this reply is waiting to be sent")
		elseif stay then
			w.notice(roster, "Quoted into " .. simul.short_title(agent.title) .. "’s reply")
		end
	elseif agent.state == "waiting_input" and agent.undrawn ~= true then
		w.notice(roster, "Answer its question first")
	else
		w.notice(roster, "This agent cannot take a reply now")
	end
	return true
end

-- A quote as it reaches a roster: the newest one only, and in memory only.
function Quote.take(roster: any, pane: number, text: string?)
	local w = wired
	if w == nil then return end
	roster.quote = { pane = pane, text = text, at = w.now(), rev = roster.input_rev or 0 }
	arrive(w, roster)
end

-- From the roster's tick: a quote that waited for its agent.
function Quote.consume()
	local w = wired
	if w == nil then return end
	for _, roster in w.rosters do
		if arrive(w, roster) then w.show(roster) end
	end
end

return Quote
