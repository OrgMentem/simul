--!strict
-- The images in the inbox (lib/inbox.luau) are OFFERED in the field being
-- typed: one chip inside the field with the newest image and, for several,
-- their count. A tap TAKES them all: tools/inbox.sh moves each file into
-- Simul's private paste folder, and the field attaches each new path, oldest
-- first, the way a paste does (roster.luau `attach_token`). From then on the
-- image lives as a pasted clipboard image does. Its tile's × in the field
-- puts a copy back in the inbox, which offers it again (roster.luau
-- `give_back_inbox`, `O.returned`). Simul never takes an image by itself.
--
-- The inbox is listed at most once a second; the offer is worked out again
-- (tools/inbox.sh scan, which also moves expired files to the Trash) only
-- when the listing changes, and once a minute while files wait, for the
-- 30-minute expiry. Every roster shares one listing and one offer.
--
-- The chip is a keep-typing tap (lib/view_ui.luau `U.keep_tap`): a tap
-- while typing keeps the phone's keyboard up (skill phone.md).

local Inbox = require("./inbox")
local U = require("./view_ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local O = {}

local LIST_MS = 1000
local SCAN_MS = 60 * 1000

local state = {
	listed_at = -LIST_MS,
	-- The last listing, joined: a change starts a scan.
	listing = "" :: string?,
	scanned_at = -SCAN_MS,
	scanning = false,
	-- A scan is due again once the running one ends.
	again = false,
	-- Names offered, newest first, and the offer's number.
	names = {} :: { string },
	rev = 0,
	-- Names a tap is taking: never offered again.
	taken = {} :: { [string]: boolean },
}

-- The offer each roster ui last drew (weak keys).
local drawn: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any

local function set_names(names: { string })
	local kept: { string } = {}
	for _, name in names do
		if not state.taken[name] then
			table.insert(kept, name)
		end
	end
	if table.concat(kept, "\n") ~= table.concat(state.names, "\n") then
		state.names = kept
		state.rev += 1
	end
end

local function scan(now_ms: number)
	if state.scanning then
		state.again = true
		return
	end
	state.scanning, state.again, state.scanned_at = true, false, now_ms
	Inbox.scan(function(names: { string })
		state.scanning = false
		if state.again then
			state.listing = nil -- revisit even if the next listing is empty
		elseif state.listing ~= nil and state.listing ~= "" then
			-- A newer empty listing already cleared the offer.
			set_names(names)
		end
	end)
end

-- One look for a roster's ui: whether its offer changed since it drew it.
function O.poll(ui: any, now_ms: number?): boolean
	local now = now_ms or tern.now() :: number
	if now - state.listed_at >= LIST_MS then
		state.listed_at = now
		local names = Inbox.list()
		local listing = if names ~= nil then table.concat(names, "\n") else ""
		if listing ~= state.listing then
			state.listing = listing
			local here: { [string]: boolean } = {}
			for _, name in names or {} do
				here[name] = true
			end
			for name in state.taken do
				if not here[name] then
					state.taken[name] = nil
				end
			end
			if listing == "" then
				set_names({})
			else
				scan(now)
			end
		elseif listing ~= "" and now - state.scanned_at >= SCAN_MS then
			scan(now)
		end
	end
	if drawn[ui] == state.rev then
		return false
	end
	drawn[ui] = state.rev
	return true
end

-- The field that gets the offer: the new-agent message while its form is
-- at the message, else the reply being typed, else the open card's reply.
function O.target(ui: any): string?
	local sheet = ui.sheet
	if sheet ~= nil then
		local extra = require("./route").extra(sheet)
		return if sheet.kind == "new" and extra.step == 2 and extra.form ~= nil and extra.pending == nil then "f" else nil
	end
	local pane = ui.editing or ui.open
	return if pane ~= nil then "r" .. tostring(pane) else nil
end

-- What is offered now, newest first (full paths).
function O.waiting(): { string }
	local dir = Inbox.dir()
	local out: { string } = {}
	if dir ~= nil then
		for _, name in state.names do
			table.insert(out, dir .. "/" .. name)
		end
	end
	return out
end

-- The image whose thumbnail the chip shows (the roster reads its blob).
function O.paths(): { string }
	local dir = Inbox.dir()
	return if dir ~= nil and #state.names > 0 then { dir .. "/" .. state.names[1] } else {}
end

-- The card whose reply shows the offer, while it shows one (the roster
-- brings that reply into view when the offer changes).
function O.reveal_pane(ui: any): number?
	if #state.names == 0 then
		return nil
	end
	return tonumber(string.match(O.target(ui) or "", "^r(%d+)$"))
end

-- The chip for `field` ("f" the new-agent message, "r<pane>" a reply), or nil.
function O.chip(ctx: any, field: string): any?
	local n = #state.names
	if n == 0 or O.target(ctx.ui) ~= field then
		return nil
	end
	local first = O.paths()[1]
	local shown = if ctx.images ~= nil and first ~= nil then ctx.images[first] else nil
	if shown == nil then
		return nil
	end
	local label = if n == 1 then "Attach the image from the inbox" else "Attach " .. n .. " images from the inbox"
	local kids: { any } = { U.node("image", { key = "img", blob = shown.blob, aria = label }) }
	if n > 1 then
		table.insert(kids, U.text("ar-inbox-n", tostring(n), "n"))
	end
	return U.keep_tap(U.el("div", { key = "inbox", class = "ar-inbox-chip", title = label,
		attrs = { ["aria-label"] = label } }, kids), "inbox-add=" .. field .. "|" .. state.rev)
end

-- Whether a reply's text takes three lines or more in a phone's field, where
-- the chip then stands over send (inbox.css `is-tall`). An estimate from the
-- text alone: the Mac and the phone draw the same tree, so no width is known.
local PHONE_LINE = 40
function O.tall(text: string): boolean
	local lines = 0
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		lines += math.max(1, math.ceil((utf8.len(line) or #line) / PHONE_LINE))
		if lines >= 3 then
			return true
		end
	end
	return false
end

-- The field `field` names now: its buffer, and for a card's its draft and
-- agent. Nil when the form is closed or the card is gone.
local function field_of(ui: any, field: string, hooks: any): (any, any, any)
	if field == "f" then
		local sheet = ui.sheet
		local form = if sheet ~= nil and sheet.kind == "new" then require("./route").extra(sheet).form else nil
		return if form ~= nil then form.prompt else nil
	end
	local agent = hooks.agent(tonumber(string.match(field, "^r(%d+)$")))
	if agent == nil then return nil end
	local draft = require("./field").of(ui, agent, os.time())
	return draft.buf, draft, agent
end

-- `inbox-add=<field>|<rev>` takes every offered image, oldest first, and
-- attaches the new paths. A tap on an offer that changed since it was drawn
-- does nothing. Hooks: `agent(pane)` finds a card; `attach(buf, draft,
-- path)` is roster.luau `attach_token`; `open_field(agent)` opens its reply;
-- `reveal(agent)` brings it into view; `hold(buf)` makes sends wait, until
-- its result is called (Images.hold); `notice(text)`; `render()` draws once
-- the files moved.
function O.perform(ui: any, value: string?, hooks: any)
	local field, rev = string.match(value or "", "^(.-)|(%d+)$")
	if field == nil or tonumber(rev) ~= state.rev or #state.names == 0 then
		return
	end
	local names: { string } = {}
	for i = #state.names, 1, -1 do
		local name = state.names[i]
		state.taken[name] = true
		table.insert(names, name)
	end
	set_names({})
	-- Names the take did not move are offered again: the next look lists
	-- and scans at once.
	local function release(kept: { string })
		for _, name in kept do
			state.taken[name] = nil
		end
		if #kept > 0 then
			state.listing, state.listed_at = nil, -LIST_MS
		end
	end
	-- A send from the field meanwhile would go without the image.
	local to, tapped = field_of(ui, field :: string, hooks)
	local came = if to ~= nil then hooks.hold(to) else nil
	Inbox.take(names, function(moved: { Inbox.Taken }, failed: string?)
		if came ~= nil then came() end
		local said: string? = nil
		if failed ~= nil then
			local why = string.match(failed, "^%s*(%S[^\n]*)")
			said = "Could not take the image from the inbox" .. (if why ~= nil then ": " .. string.sub(why, 1, 200) else "")
		end
		local was: { [string]: boolean } = {}
		for _, file in moved do
			was[file.name] = true
		end
		local kept: { string } = {}
		for _, name in names do
			if not was[name] then
				table.insert(kept, name)
			end
		end
		release(kept)
		if #moved == 0 then
			if said ~= nil then hooks.notice(said) end
			hooks.render()
			return
		end
		-- The field you tapped, though the card may show another one now.
		local buf, draft, agent = field_of(ui, field :: string, hooks)
		local shows = draft == tapped
		if tapped ~= nil and not shows then
			buf, draft = if hooks.agent(tapped.pane) ~= nil and require("./field").alive(ui, tapped) then tapped.buf else nil, tapped
		end
		if buf == nil then
			-- The form closed or the agent went while the files moved: they go
			-- back to the inbox and are offered again.
			Inbox.give_back(moved)
			local back: { string } = {}
			for _, file in moved do
				table.insert(back, file.name)
			end
			release(back)
			if said ~= nil then hooks.notice(said) end
			hooks.render()
			return
		end
		for _, file in moved do
			hooks.attach(buf, draft, file.path, file.name)
		end
		if agent ~= nil then
			-- A field opens only over nothing, on the card that is still open:
			-- never away from the one you type in.
			if shows and ui.editing == nil and not ui.search_open and require("./contracts").card_on_screen(ui, agent.pane) then
				hooks.open_field(agent)
			end
			if shows and ui.editing == agent.pane then
				hooks.reveal(agent)
			else
				hooks.notice("The inbox image" .. (if #moved > 1 then "s went" else " went") .. " to " .. require("./simul").short_title(agent.title) .. "’s reply")
			end
		end
		if said ~= nil then hooks.notice(said) end
		hooks.render()
	end)
end

-- An image given back to the inbox (its tile's × in the field, roster.luau
-- `unattach`): the next look lists it and offers it again.
function O.returned(name: string)
	state.taken[name] = nil
	state.listing, state.listed_at = nil, -LIST_MS
end

-- Tests: forget every listing and offer.
function O.reset()
	state.listed_at, state.listing, state.scanned_at = -LIST_MS, "", -SCAN_MS
	state.scanning, state.again = false, false
	state.names, state.rev, state.taken = {}, 0, {}
	for ui in drawn do
		drawn[ui] = nil
	end
end

return O
