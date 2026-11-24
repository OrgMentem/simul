--!strict
-- One ⓘ for all of Simul (prototype/view-menu round 2, 2026-11-24; the user: "the
-- focus info appears as text under the header, but if the user is already
-- scrolled down they won't see it. consider all such info icons and how
-- their text appears: let's get this right once and use throughout Simul").
--
-- A tap on ⓘ opens its text in a callout that hangs from the ⓘ itself and
-- covers what lies under it: it shows where the ⓘ is, however far its list
-- is scrolled, and moves nothing. A tap on the callout or on the ⓘ closes
-- it, and so does any other tap that acts (roster.luau `perform`). One is
-- open at a time (`ui.info`, the open one's id). A title alone never holds
-- the text: a phone has no hover.
--
-- `align`: which edge of the ⓘ the callout lines up with, "end" (the ⓘ
-- ends its row; the callout runs left from it) or "start". `keep`: the ⓘ
-- keeps the phone's keyboard up (a field beside it is being typed in).
local U = require("./ui")

local Info = {}

export type Opts = { align: string?, keep: boolean?, class: string? }

function Info.open(ui: any, id: string): boolean
	return ui.info == id
end

-- `info=<id>` opens or closes that one; any other act closes the open one.
-- True when the act was this module's.
function Info.act(ui: any, act: string, value: string?): boolean
	if act == "info" then
		ui.info = if value ~= nil and value ~= "" and ui.info ~= value then value else nil
		return true
	end
	ui.info = nil
	return false
end

-- The ⓘ and, while open, its callout. `text`: one string per paragraph.
-- `label`: what the ⓘ is about ("About shown areas").
function Info.mark(ui: any, id: string, label: string, text: { string }, opts: Opts?): any
	local o: Opts = opts or {}
	local open = Info.open(ui, id)
	local act = "info=" .. id
	local button = U.el("button", {
		key = "i",
		class = "ar-info-b" .. (if open then " is-on" else ""),
		title = label,
		attrs = { ["aria-label"] = label, ["aria-expanded"] = tostring(open) },
		actions = if o.keep then nil else { click = act },
	}, { U.icon("info") })
	if o.keep then button = U.keep_tap(button, act) end
	local kids: { any } = { button }
	if open then
		local paras: { any } = {}
		for i, p in text do table.insert(paras, U.text("ar-info-p", p, "p" .. i)) end
		local pop = U.el("button", {
			key = "pop",
			class = "ar-info-pop is-" .. (o.align or "end"),
			title = "Close",
			attrs = { role = "note", ["aria-label"] = label },
			actions = if o.keep then nil else { click = act },
		}, paras)
		if o.keep then pop = U.keep_tap(pop, act) end
		table.insert(kids, pop)
	end
	return U.el("span", { key = "info-" .. string.gsub(id, "[^%w%-_]", "-"), class = "ar-info" .. (if open then " is-open" else "") .. (if o.class then " " .. o.class else "") }, kids)
end

return Info
