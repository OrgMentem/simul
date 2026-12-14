--!strict
-- An image in the inbox (lib/inbox.luau) is OFFERED in the field being
-- typed: one chip inside the field with the newest image and, for several,
-- their count. A tap attaches every waiting image, oldest first, the way a
-- paste does (roster.luau `attach_token`, so the sent text names each with
-- the same `@path` mention). Simul never attaches one by itself.
--
-- - A real delivery (the send's ack `sent` or `done`, a new agent's start
--   `done`) moves the inbox files the text names to the Trash. A queued,
--   recalled, failed or kept text moves nothing.
-- - An image taken out of the field again is offered again at once: the
--   offer is every inbox image no field, held send or new-agent message
--   names.
-- - An image whose file is older than Inbox.MAX_AGE (its modification
--   time) leaves the offer and goes to the Trash, unless a field names it.
--
-- The chip is a keep-typing tap (lib/view_ui.luau `U.keep_tap`): a tap
-- while typing keeps the phone's keyboard up (skill phone.md).

local Images = require("./images")
local Inbox = require("./inbox")
local U = require("./view_ui")

local O = {}

-- How often the inbox is listed (the roster's tick is 250 ms).
local LIST_MS = 1000

local state = {
	listed = {} :: { string },
	listed_at = -LIST_MS,
	-- Modification time of each listed name; -1 when it cannot be read.
	mtime = {} :: { [string]: number },
	-- Names whose time is being read.
	asking = {} :: { [string]: boolean },
	-- Names sent or expired: moved to the Trash, never offered again while
	-- they are still listed.
	gone = {} :: { [string]: boolean },
}

-- Per roster ui: what its field is offered (full paths, newest first) and
-- that list's signature. Weak keys: a closed roster's ui goes.
local offers: { [any]: { waiting: { string }, sig: string } } = setmetatable({}, { __mode = "k" }) :: any

-- The field that gets the offer: the new-agent message while its form is
-- at the message, else the reply being typed, else the open card's reply.
function O.target(ui: any): string?
	local sheet = ui.sheet
	if sheet ~= nil then
		local extra = require("./route").extra(sheet)
		return if sheet.kind == "new" and extra.step == 2 and extra.form ~= nil then "f" else nil
	end
	local pane = ui.editing or ui.open
	return if pane ~= nil then "r" .. tostring(pane) else nil
end

-- Paths a field, a held send or the new-agent message names.
local function in_use(ui: any): { [string]: boolean }
	local used: { [string]: boolean } = {}
	local function add(text: string?, images: { string }?)
		if text == nil or text == "" then
			return
		end
		for _, path in Images.mentioned(Images.expand(text, images)) do
			used[path] = true
		end
	end
	for _, draft in ui.drafts do
		add(draft.buf.text, draft.buf.images)
		add(draft.sent_text, draft.buf.images)
		for _, flight in draft.flights or {} do
			add(flight.text, flight.images)
		end
	end
	local sheet = ui.sheet
	if sheet ~= nil and sheet.kind == "new" then
		local form = require("./route").extra(sheet).form
		if form ~= nil then
			add(form.prompt.text, form.prompt.images)
		end
	end
	return used
end

local function expired(name: string, now_s: number): boolean
	local t = state.mtime[name]
	return t ~= nil and t >= 0 and now_s - t > Inbox.MAX_AGE
end

-- Lists the inbox (at most once a second), asks the times of new names,
-- and moves an expired image that no field names to the Trash.
local function look(ui: any, now_ms: number, now_s: number): boolean
	if now_ms - state.listed_at < LIST_MS then
		return false
	end
	state.listed_at = now_ms
	state.listed = Inbox.list()
	local here: { [string]: boolean } = {}
	local unknown: { string } = {}
	for _, name in state.listed do
		here[name] = true
		if state.mtime[name] == nil and not state.asking[name] then
			state.asking[name] = true
			table.insert(unknown, name)
		end
	end
	for _, map in { state.mtime, state.gone, state.asking } :: { { [string]: any } } do
		for name in map do
			if not here[name] then
				map[name] = nil
			end
		end
	end
	if #unknown > 0 then
		Inbox.ages(unknown, function(times: { [string]: number })
			for _, name in unknown do
				if state.asking[name] then
					state.asking[name] = nil
					state.mtime[name] = times[name] or -1
				end
			end
		end)
	end
	local dir = Inbox.dir()
	local used: { [string]: boolean }? = nil
	for _, name in state.listed do
		if not state.gone[name] and expired(name, now_s) then
			used = used or in_use(ui)
			local path = (dir or "") .. "/" .. name
			if dir ~= nil and not (used :: { [string]: boolean })[path] then
				state.gone[name] = true
				Inbox.trash(path)
			end
		end
	end
	return true
end

-- One look for a roster's ui: whether its offer changed. `now_ms` and
-- `now_s` default to tern.now() and os.time().
function O.poll(ui: any, now_ms: number?, now_s: number?): boolean
	local ms = now_ms or tern.now() :: number
	local secs = now_s or os.time()
	look(ui, ms, secs)
	local dir = Inbox.dir()
	local names: { string } = {}
	if dir ~= nil then
		for _, name in state.listed do
			local t = state.mtime[name]
			if t ~= nil and t >= 0 and not state.gone[name] and not expired(name, secs) then
				table.insert(names, name)
			end
		end
	end
	if #names > 0 then
		local used = in_use(ui)
		local kept: { string } = {}
		for _, name in names do
			if not used[(dir :: string) .. "/" .. name] then
				table.insert(kept, name)
			end
		end
		names = kept
	end
	table.sort(names, function(a: string, b: string): boolean
		local ta, tb = state.mtime[a], state.mtime[b]
		if ta ~= tb then
			return ta > tb
		end
		return a > b
	end)
	local waiting: { string } = {}
	for _, name in names do
		table.insert(waiting, (dir :: string) .. "/" .. name)
	end
	local sig = table.concat(waiting, "\n")
	local offer = offers[ui]
	if offer == nil then
		offer = { waiting = {}, sig = "" }
		offers[ui] = offer
	end
	offer.waiting = waiting
	if sig == offer.sig then
		return false
	end
	offer.sig = sig
	return true
end

-- What `ui`'s field is offered now, newest first.
function O.waiting(ui: any): { string }
	local offer = offers[ui]
	return if offer ~= nil then offer.waiting else {}
end

-- The image whose thumbnail the chip shows (the roster reads its blob).
function O.paths(ui: any): { string }
	local waiting = O.waiting(ui)
	return if #waiting > 0 then { waiting[1] } else {}
end

-- The card whose reply shows the offer, while it shows one (the roster
-- brings that reply into view when the offer changes).
function O.reveal_pane(ui: any): number?
	if #O.waiting(ui) == 0 then
		return nil
	end
	return tonumber(string.match(O.target(ui) or "", "^r(%d+)$"))
end

-- The chip for `field` ("f" the new-agent message, "r<pane>" a reply), or nil.
function O.chip(ctx: any, field: string): any?
	local waiting = O.waiting(ctx.ui)
	local n = #waiting
	if n == 0 or O.target(ctx.ui) ~= field then
		return nil
	end
	local shown = if ctx.images ~= nil then ctx.images[waiting[1]] else nil
	if shown == nil then
		return nil
	end
	local label = if n == 1 then "Attach the image from the inbox" else "Attach " .. n .. " images from the inbox"
	local kids: { any } = { U.node("image", { key = "img", blob = shown.blob, aria = label }) }
	if n > 1 then
		table.insert(kids, U.text("ar-inbox-n", tostring(n), "n"))
	end
	return U.keep_tap(U.el("div", { key = "inbox", class = "ar-inbox-chip" .. (if n > 1 then " has-n" else ""), title = label,
		attrs = { ["aria-label"] = label } }, kids), "inbox-add=" .. field)
end

-- `inbox-add=<field>` attaches every waiting image, oldest first.
-- `hooks.attach(buf, draft, path)` is roster.luau `attach_token`,
-- `hooks.agent(pane)` finds a card, `hooks.open_field(agent)` opens its
-- reply, `hooks.reveal(agent)` brings it into view. Whether the act was ours.
function O.perform(ui: any, act: string, value: string?, hooks: any): boolean
	if act ~= "inbox-add" then
		return false
	end
	local field = value or ""
	local buf: any, draft: any, agent: any = nil, nil, nil
	if field == "f" then
		local sheet = ui.sheet
		local form = if sheet ~= nil and sheet.kind == "new" then require("./route").extra(sheet).form else nil
		buf = if form ~= nil then form.prompt else nil
	else
		agent = hooks.agent(tonumber(string.match(field, "^r(%d+)$")))
		if agent ~= nil then
			draft = require("./reply").draft(ui, agent, os.time())
			buf = draft.buf
		end
	end
	if buf == nil then
		return true
	end
	local waiting = O.waiting(ui)
	for i = #waiting, 1, -1 do
		hooks.attach(buf, draft, waiting[i])
	end
	if agent ~= nil then
		if ui.editing ~= agent.pane then
			hooks.open_field(agent)
		end
		hooks.reveal(agent)
	end
	O.poll(ui)
	return true
end

-- Moves to the Trash every inbox file a delivered text names.
function O.delivered(text: string?, images: { string }?)
	if text == nil then
		return
	end
	local dir = Inbox.dir()
	if dir == nil then
		return
	end
	for _, path in Images.mentioned(Images.expand(text, images)) do
		if Inbox.owns(path) then
			state.gone[string.sub(path, #dir + 2)] = true
			Inbox.trash(path)
		end
	end
end

-- Before an ack reaches its draft (roster.luau `absorb`): a send that
-- arrived (sent, done) moves what it named; queued, recalled or dropped
-- sends move nothing.
function O.before_ack(draft: any, ack: any)
	if (ack.status ~= "sent" and ack.status ~= "done") or ack.detail == "recalled" then
		return
	end
	local key = if ack.dispatch then ack.dispatch.draft else draft.id
	if key == nil then
		return
	end
	for _, flight in draft.flights or {} do
		if flight.id == key then
			O.delivered(flight.text, flight.images)
			return
		end
	end
	if draft.id == key then
		O.delivered(draft.sent_text, draft.buf.images)
	end
end

-- Tests: forget every listing, time and offer.
function O.reset()
	state.listed, state.listed_at = {}, -LIST_MS
	state.mtime, state.asking, state.gone = {}, {}, {}
	for ui in offers do
		offers[ui] = nil
	end
end

return O
