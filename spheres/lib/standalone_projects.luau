--!nonstrict
local Editor = require("./v_spheres_edit")
local Spheres = require("./spheres")
local U = require("./view_ui")
local Mode = Editor.mode
local Move = require("./v_move")
local Projects = {}

local function chip(key, label, act, on, title)
	local button = U.button(key, label, act, { class = if on then "is-on" else nil, title = title or label })
	button.p.attrs = { ["aria-pressed"] = tostring(on == true) }
	return button
end
local function path_label(path, home)
	local short = Spheres.short(path, home)
	if #short <= 34 then return short end
	return "…/" .. (string.match(short, "([^/]+/[^/]+)$") or short)
end


function Projects.nav(ctx)
	return {
		chip("nav-projects", "Projects", "sph:page=projects", ctx.page == "projects"),
		chip("nav-kit", "Kit", "sph:page=kit", ctx.page == "kit"),
		chip("nav-edit", "Edit spheres", "sph:page=edit", ctx.page == "edit"),
	}
end

function Projects.tools(st, ctx)
	local period = ctx.settings.discovery
	local discovery = { U.text("sph-tools-label", "Discovery", "label") }
	for _, pair in { { "off", "Off" }, { "7", "7 d" }, { "30", "30 d" } } do
		table.insert(discovery, chip("discovery-" .. pair[1], pair[2], "sph:period=" .. pair[1], period == pair[1], "Discovery: " .. pair[2]))
	end
	local controls = { U.div("sph-tools-group", discovery, "discovery") }
	if #st.snap.reg.spheres > 0 then
		table.insert(controls, chip("scope", "Choose", "sph:scope", ctx.scope_open, "Choose which spheres to show"))
	end
	local children = { U.div("sph-tools", controls, "controls") }
	if ctx.scope_open then
		local scope = { chip("scope-all", "All", "sph:scope-all", not ctx.scope, "Show all spheres") }
		for _, sphere in st.snap.reg.spheres do
			local name = sphere.name
			table.insert(scope, chip("scope-" .. Mode.segment(name), name, "sph:scope-choice=" .. name, ctx.scope and ctx.scope[name]))
		end
		table.insert(children, U.div("sph-tools sph-scope", scope, "spheres"))
	end
	return U.div("sph-page-tools", children, "tools")
end

local function project_card(st, ctx, card)
	local active = ctx.active == card.id
	local name = card.project.name
	local path = path_label(card.path, st.home)
	local label = name .. (if card.inventory.disambiguate then " · " .. card.inventory.disambiguate else "")
	local head = U.el("button", { key = "project", class = "ar-phead sph-project-head", title = label, actions = { click = "sph:project=" .. card.id }, attrs = { ["aria-expanded"] = tostring(active) } }, {
		st.source.tile(ctx, name),
		U.div("sph-project-copy", { U.text("ar-pname", name, "name"), U.text("sph-project-path", path, "path") }, "text"),
		U.text("sph-project-source", card.inventory.source, "source"),
		U.icon(if active then "chev" else "chev-r"),
	})
	local kids = { head }
	if active then
		table.insert(kids, Editor.checkouts(st, card))
		local panes = {}
		for _, pane in card.inventory.panes do
			if pane.checkout ~= card.path or pane.state == "exited" then continue end
			local label = (pane.session or pane.program) .. " · " .. (if pane.parked then "Parked" elseif pane.state == "working" then "Working" else "Open pane")
			table.insert(panes, U.button("pane-" .. pane.pane, label, "sph:pane=" .. pane.pane,
				{ title = "Open pane " .. pane.pane .. " in its Tern window" }))
		end
		if #panes > 0 then table.insert(kids, U.div("sph-tools", panes, "panes")) end
		local moving = ctx.move.active
		local offer = Move.eligible(st.snap.reg, card.root)
		if offer and not moving then
			table.insert(kids, U.div("sph-tools", {
				U.button("folder-move", "Move folder", if ctx.move_check or ctx.move_pending then nil else "sph:move", {
					title = "Move this checkout to " .. Move.short(offer.to, st.home),
				}),
			}, "move"))
		end
		local checks = Move.checks(st.snap.reg, card.root, card.project)
		for _, check in checks do
			if check.id == "folder" and not moving then continue end
			local controls = {
				U.text("sph-kit-label", check.text, "name"),
				if check.sub then U.text("ar-mv-command", check.sub, "detail") else nil,
			}
			for i, fix in check.fixes do
				if fix.kind == "cancel" then
					table.insert(controls, U.button("fix-" .. i, fix.label, fix.action))
				elseif fix.kind ~= "open" and check.id ~= "folder" then
					local value = fix.action and fix.action:match("^page%-mv%-fix=(.+)$")
					if value then
						table.insert(controls, U.button("fix-" .. i,
							if fix.kind == "move-agent" then "Copy repair steps" else fix.label, "sph:move-fix=" .. value))
					end
				end
			end
			table.insert(kids, U.div("sph-tools sph-move-check", controls, check.id))
		end
		for _, r in ctx.move.records do
			if r.phase == "finished" and r.disk and r.disk.outcome == "success" and Spheres.place_key(r.to) == Spheres.place_key(card.root) then
				table.insert(kids, U.div("sph-tools sph-move-check", {
					U.text("sph-kit-label", "Folder moved", "label"),
					U.text("ar-mv-command", Move.short(r.from, st.home) .. " → " .. Move.short(r.to, st.home), "paths"),
					if r.shells and #r.shells > 0 and not moving then U.button("move-shell", "Open shell here", "sph:move-shell=" .. r.id) else nil,
				}, "moved-path"))
				break
			end
		end
		if ctx.pane_error then table.insert(kids, U.text("sph-project-path", ctx.pane_error, "pane-error")) end
	end
	return U.div("ar-pbox sph-project", kids, card.id)
end

function Projects.board(st, ctx)
	local by = {}
	for _, card in st.snap.cards do
		local name = card.group
		if name ~= Mode.OTHER and ctx.scope and not ctx.scope[name] and ctx.active ~= card.id then continue end
		if not by[name] then by[name] = {} end
		table.insert(by[name], project_card(st, ctx, card))
	end
	local kids = {
		U.el("h1", { key = "heading", class = "sph-page-title", text = "Projects" }),
		Projects.tools(st, ctx), Editor.inventory(st, true),
	}
	local function group(name)
		local cards = by[name]
		if not cards then return end
		table.insert(kids, U.div("sph-project-group", { U.text("ar-pgname", Mode.label(name), "name"),
			U.div("sph-project-grid", cards, "cards") }, "group-" .. Mode.segment(name)))
	end
	for _, sphere in st.snap.reg.spheres do group(sphere.name) end
	group(Mode.OTHER)
	if next(by) == nil and not st.inventory.pending then
		table.insert(kids, U.text("sph-empty", "No projects to show. Open a project in Tern or set a projects folder in Edit spheres.", "empty"))
	end
	table.insert(kids, U.button("history", "Past folders", "sph:page=history"))
	return U.div("sph-page", kids, "project-page")
end

function Projects.history(st)
	local records, children = {}, {
		U.el("h1", { key = "heading", class = "sph-page-title", text = "Past folders" }), Editor.inventory(st, true),
	}
	for _, row in st.inventory.history do table.insert(records, row) end
	table.sort(records, function(a, b) return if a.at == b.at then a.path < b.path else a.at > b.at end)
	for _, row in records do
		table.insert(children, U.div("sph-past-row", {
			U.text("sph-project-path", Spheres.short(row.path, st.home), "path"),
			U.text("sph-project-source", if row.missing then "Missing" else os.date("!%Y-%m-%d", row.at), "age"),
		}, "past-" .. Mode.segment(row.path)))
	end
	if #records == 0 and not st.inventory.pending then table.insert(children, U.text("sph-empty", "No past folders on this host.", "empty")) end
	return U.div("sph-page", children, "history-page")
end

function Projects.kit(st, ctx)
	local selected = ctx.active and st.snap.by_id[ctx.active]
	local holding
	if selected then
		holding = {}
		for _, name in selected.which.spheres do holding[name] = true end
	end
	local children = {
		U.el("h1", { key = "heading", class = "sph-page-title", text = "Kit" }),
		U.text("sph-project-path", if selected then Spheres.short(selected.path, st.home) else "Bundles and Lists by sphere", "scope"),
	}
	local function item(rows, key, label, value)
		table.insert(rows, U.div("sph-past-row", { U.text("sph-kit-label", label, "label"), U.text("sph-project-path", value, "value") }, key))
	end
	for _, sphere in st.snap.reg.spheres do
		if holding and not holding[sphere.name] then continue end
		local rows = { U.text("ar-pgname", sphere.name, "name") }
		local dir = Spheres.projects_folder(sphere, st.home)
		if dir then item(rows, "own", "Bundle", Spheres.short(dir .. "/.agents", st.home)) end
		for i, bundle in sphere.bundles do item(rows, "bundle-" .. i, "Bundle", Spheres.short(bundle, st.home)) end
		for i, other in sphere.also_use do item(rows, "also-" .. i, "Also use", other) end
		for _, kind in { "allow", "deny" } do
			for i, list in sphere[kind] do item(rows, kind .. i, if kind == "allow" then "Allow" else "Deny", list) end
		end
		if #rows == 1 then item(rows, "empty", "Bundle", "None") end
		table.insert(children, U.div("sph-project-group", rows, "kit-" .. Mode.segment(sphere.name)))
	end
	if #children == 2 then table.insert(children, U.text("sph-empty", "No matching spheres. Use Edit spheres to set up a bundle.", "empty")) end
	return U.div("sph-page", children, "kit-page")
end

return Projects
