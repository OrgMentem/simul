--!strict
-- The roster's foot row. Each host supplies only the controls it can act on.
local U = require("./view_ui")
local Nav = {}

function Nav.field(text: string, cursor: number, placeholder: string, closed: boolean): any
	return U.div("ar-row-field" .. (if closed then " is-closed" else ""), {
		U.node("input", { key = "editor", text = text, cursor = cursor, placeholder = placeholder }),
	}, "field")
end

-- `icon`: the page's own mark for what it shows; the layers mark is Projects'.
function Nav.display(key: string, title: string, act: string, open: boolean, class: string?, icon: string?): any
	return U.el("button", {
		key = key, class = "ar-fc-scope ar-vm-eye is-layers" .. (if open then " is-on" else "") .. (if class then " " .. class else ""),
		title = title, attrs = { ["aria-label"] = title, ["aria-expanded"] = tostring(open), ["aria-haspopup"] = "dialog" },
		actions = { click = act },
	}, { U.div("ar-fc-eye", { U.icon(icon or "layers") }, "badge"), U.icon(if open then "chev-up" else "chev") })
end

type Find = {
	key: string?, class: string?, text: string, cursor: number, open: boolean, active: boolean,
	cap: any?, first: any?, scope: any?, mark: any?, chip: any?, clear: any?, panel: any?, field: any?,
}
function Nav.find(spec: Find): any
	local children = {}
	if spec.first then table.insert(children, spec.first) end
	if spec.scope then table.insert(children, spec.scope) end
	if not spec.open then
		local look = { U.icon(if spec.active then "funnel" else "search") }
		if spec.mark then table.insert(look, spec.mark) end
		table.insert(look, U.text("ar-row-ph" .. (if spec.active then " is-q" else ""), if spec.active then spec.text else "Find", "t"))
		table.insert(children, U.div("ar-row-look", look, "look"))
		if not spec.active and spec.cap then table.insert(children, U.div("ar-row-wk", { U.keycap(spec.cap) }, "wk")) end
	end
	table.insert(children, spec.field or Nav.field(spec.text, spec.cursor, if spec.open then "Find" else "", not spec.open))
	if spec.chip then table.insert(children, spec.chip) end
	if spec.clear then table.insert(children, spec.clear) end
	if spec.panel then table.insert(children, spec.panel) end
	return U.div("ar-row-find" .. (if spec.open then " is-open" else "") .. (if spec.active then " is-active" else "")
		.. (if spec.first or spec.scope then " has-focus" else "") .. (if spec.class then " " .. spec.class else ""), children, spec.key or "find")
end

function Nav.arena(current: string, lit: boolean, half: string, pill: string): ({ any }, string)
	local kids = {}
	for _, page in { { id = "projects", label = "Projects", icon = "folder" }, { id = "kit", label = "Kit", icon = "box" } } do
		local on = lit and current == page.id
		local words = { U.text("ar-row-l ar-arena-label", page.label, "l"), U.div("ar-arena-icon", { U.icon(page.icon) }, "icon") }
		if current == page.id then table.insert(words, 1, U.pill(pill, not lit)) end
		table.insert(kids, U.div(half .. " ar-arena-half" .. (if on then " is-on" else ""), words, page.id))
	end
	return kids, if not lit then current elseif current == "kit" then "projects" else "kit"
end

function Nav.arena_button(current: string, lit: boolean, phone: boolean, action: (string) -> string, hold: any?, dot: boolean?): any
	local key = if phone then "views" else "Pivot"
	local kids, target = Nav.arena(current, lit, if phone then "ar-row-half is-pivot" else "ar-row-half ar-row-tab", if phone then key else "arena")
	local title = if target == "kit" then "Kit" else "Projects"
	return U.el("button", U.slide({
		key = key, class = "ar-row-lane ar-arena-toggle " .. (if phone then "ar-row-lt ar-row-pt" else "ar-row-tabs ar-row-pivot")
			.. (if not lit then " is-off" else "") .. (if dot then " has-dot" else ""),
		title = title .. (if hold then " · Touch and hold for Settings, control placement, and the tour" else ""),
		attrs = { ["aria-label"] = title }, actions = { click = action(target), hold = hold },
	}), kids)
end

function Nav.back(act: string): any
	return U.el("button", {
		key = "back", class = "ar-row-btn ar-row-back", title = "Done: close the keyboard, keep the text in Find (⏎)",
		attrs = { ["aria-label"] = "Done" }, actions = { click = act },
	}, { U.icon("arrow-left") })
end

function Nav.render(open: boolean, active: boolean, children: { any }): any
	return U.div("ar-row" .. (if open then " is-open" else if not active then " is-find-idle" else ""), children, "row")
end

return Nav
