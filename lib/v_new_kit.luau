--!nonstrict
-- The Kit of a new project, drawn (facts: lib/new_kit.luau; CSS in new-agent.css). One line over the
-- message: what the sphere gives, then a chip per bundle, on or offered, then Use bundle…, which opens
-- the list of all of them over the line. Under it, what the agents start with and one reason. The chips
-- keep the list's order, so a tapped one stays in its place.
local U = require("./ui")
local require = require("./once")(function(path) return (require(path)) end)

local V = {}

local function control(node, act, inert)
	return if inert then node else U.keep_tap(node, act)
end

local function verb(offer, on)
	return (if on then "Stop using " else "Use ") .. offer.name
end

local function chip(facts, offer, inert)
	local on = facts.on[offer.path]
	return control(U.el("button", {
		key = "u" .. offer.at, class = "ar-naf-opt " .. (if on then "is-on" else "ar-nk-off"), title = offer.counts,
		attrs = { ["aria-pressed"] = tostring(on), ["aria-label"] = verb(offer, on) },
	}, { U.icon(if on then "check" else "plus"), U.text("ar-naf-opt-l", offer.name, "t") }), "new-bundle=" .. offer.path, inert)
end

local function row(facts, offer, cursor)
	local on, why = facts.on[offer.path], facts.why[offer.path]
	local offered = offer == facts.suggest or (offer.guess ~= nil and not on)
	local words = { verb(offer, on), offer.counts, offer.cost or "", why or "" }
	for i = #words, 1, -1 do if words[i] == "" then table.remove(words, i) end end
	return U.keep_tap(U.el("button", {
		key = "b" .. offer.at, class = "ar-naf-line ar-nk-row" .. (if on or offered then " is-draft" else "") .. (if offer.at == cursor then " is-now" else ""),
		attrs = { ["aria-pressed"] = tostring(on), ["aria-label"] = table.concat(words, " · ") },
	}, {
		U.icon(if on then "check" elseif offered then "plus" else "box"),
		U.text("ar-naf-line-title", offer.name, "name"),
		U.text("ar-naf-line-state", offer.counts, "counts"),
		if offer.cost then U.text("ar-naf-age", offer.cost, "cost") else nil,
		if why then U.text("ar-nk-why", why, "why") else nil,
	}), "new-bundle=" .. offer.path)
end

local function list(facts, cursor)
	local rows, others = {}, false
	for _, offer in facts.offers do
		if offer.from and not others then
			others = true
			table.insert(rows, U.text("ar-naf-section-name", "From other spheres", "others"))
		end
		table.insert(rows, row(facts, offer, cursor))
	end
	return U.div("ar-nk-anchor", { U.div("ar-vm-sortpop ar-nk-pop", { U.keep_scroll("ar-vm-sortlist ar-nk-list", rows, "list", true) }, "pop") }, "anchor")
end

-- The block over the message, or nil, and whether its list is open. `inert`: the form slides away.
function V.line(ctx, sheet, inert, chord)
	local NewKit = require("./new_kit")
	local facts = NewKit.facts(ctx, sheet)
	if not inert then NewKit.drawn(sheet, facts) end
	if not facts then return nil, false end
	local narrow = sheet.row == true
	local open = if inert or sheet.pending ~= nil then nil else sheet.kit_list
	-- A tap on the words keeps the typing in the message.
	local function stay() return if inert then nil else U.tap_field("ar-naf-tap", "keep-stay") end
	local kit = if facts.kit then facts.kit .. "’s kit" elseif narrow then "The global kit" else "the global kit"
	local line = { stay(), U.icon("box"), U.text("", (if narrow then "" else "Agents here get ") .. kit, "lead") }
	for _, offer in facts.shown do table.insert(line, chip(facts, offer, inert)) end
	table.insert(line, control(U.el("button", {
		key = "open", class = "ar-naf-opt ar-nk-open", title = "Use bundle… · " .. chord(),
		attrs = { ["aria-label"] = "Use bundle…", ["aria-expanded"] = tostring(open ~= nil) },
	}, { if narrow then U.icon("plus") else U.text("ar-naf-opt-l", "Use bundle…", "t") }), "new-bundles", inert))
	local kids = { if open then list(facts, open.cursor) else nil, U.div("ar-nk-line", line, "line") }
	if facts.detail or facts.reason then
		-- The open list gives each row its reason; the line keeps the room, so nothing moves.
		table.insert(kids, U.div("ar-nk-note", {
			stay(),
			if facts.over then U.icon("warn") else nil,
			if facts.detail then U.text("", facts.detail, "detail") else nil,
			if facts.reason then U.text("ar-nk-reason", if open then "" else facts.reason, "why") else nil,
		}, "note"))
	end
	return U.div("ar-nk" .. (if open then " is-open" else ""), kids, "kit"), open ~= nil
end

return V
