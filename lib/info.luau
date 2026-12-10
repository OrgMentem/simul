--!strict
-- One ⓘ for all of Simul (prototype/view-menu round 2, 2026-11-24; the user: "the
-- focus info appears as text under the header, but if the user is already
-- scrolled down they won't see it. consider all such info icons and how
-- their text appears: let's get this right once and use throughout Simul").
--
-- A tap on ⓘ opens its text in a callout beside the ⓘ. A tap on the
-- callout or on the ⓘ closes it, and so does any other tap that acts
-- (roster.luau `perform`). One is open at a time (`ui.info`, its id).
-- A title alone never holds the text: a phone has no hover.
--
-- `align`: which edge of the ⓘ the callout lines up with, "end" (the ⓘ
-- ends its row; the callout runs left from it) or "start". `keep`: the ⓘ
-- keeps the phone's keyboard up (a field beside it is being typed in).
-- `below`: a Settings row too close to the start of its tab for a tip above.
-- `action`: a button at the foot of the callout (its own act; a tap on it
-- closes the callout as any other act does).
local U = require("./view_ui")

local Info = {}

-- `extra`: nodes after the text, such as a legend's rows.
export type Opts = { align: string?, keep: boolean?, class: string?, below: boolean?, act: string?, action: { label: string, act: string }?, extra: { any }? }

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

-- The tip shares the trigger's parent. Outside Settings there is no sheet
-- body to reveal; a tap on the tip itself closes it instead.
function Info.settings_path(trigger: string?): string?
	local mark = trigger and string.match(trigger, "^(layer%.scrim%.sheet%.content%.body%..+%.info%-[^.]+)%.i$")
	return if mark then mark .. ".pop" else nil
end

-- The ⓘ and, while open, its callout. `text`: one string per paragraph.
-- `label`: what the ⓘ is about ("About shown spheres").
function Info.mark(ui: any, id: string, label: string, text: { string }, opts: Opts?): any
	local o: Opts = opts or {}
	local open = Info.open(ui, id)
	local act = o.act or "info=" .. id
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
		if o.extra then for _, node in o.extra do table.insert(paras, node) end end
		if o.action then table.insert(paras, U.button("act", o.action.label, o.action.act, { class = "ar-info-act" })) end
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
	local class = "ar-info" .. (if open then " is-open" else "") .. (if o.below then " is-below" else "")
	return U.el("span", { key = "info-" .. string.gsub(id, "[^%w%-_]", "-"), class = class .. (if o.class then " " .. o.class else "") }, kids)
end

return Info
