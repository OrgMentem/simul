--!nonstrict
local Kit = require("./kit_state")
local Model = require("./kit_model")
local Edit = require("./textedit")
local U = require("./view_ui")
local V = {}
local INFO = "The cells show what a new omp session gets in a sphere's projects folder. Other projects, tools and running sessions can differ."
local ICONS = { skill = "sparkle", rule = "list-checks", mcp = "server", agent = "users", command = "terminal", extension = "code" }
local STATE_ICONS = { namespace = "tag", restricted = "lock", deny = "slash-circle", lost = "layers", unknown = "question" }

local function button(key, label, act, class, icon, pressed)
	return U.el("button", { key = key, class = "kit-btn " .. (class or ""), title = label,
		attrs = { ["aria-label"] = label, ["aria-pressed"] = if pressed ~= nil then tostring(pressed) else nil },
		actions = if act then { click = act } else nil,
	}, { if icon then U.icon(icon) else U.text("kit-btn-text", label, "word") })
end

local function tag(value, class, key)
	return U.text(class or "kit-muted", value, key)
end

local function textfield(buf, key, placeholder)
	return U.node("editor", { key = key, text = buf.text, cursor = Edit.cursor16(buf), anchor = Edit.anchor16(buf),
		placeholder = placeholder, maxLines = 1 })
end

function V.find(st, cap)
	local query = st.query.text
	local children = {
		button("display", "Kit display", "kit-display", "kit-display", "layers", st.display == true),
		U.div("kit-find-inner", {
			U.div("kit-look", { U.icon(if query == "" then "search" else "funnel"), tag(if query == "" then "Find" else query, "kit-look-word", "label"),
				if query == "" and cap then U.keycap(cap) else nil }, "look"),
		}, "inner"),
		U.div("kit-field", { textfield(st.query, "editor", if st.find then "Find in Kit" else "") }, "field"),
	}
	if query ~= "" then table.insert(children, button("clear", "Clear Find", "kit-find-clear", nil, "x")) end
	if st.find then table.insert(children, button("back", "Close Find", "kit-find-close", "kit-find-back", "arrow-left")) end
	if st.display then
		table.insert(children, U.div("kit-pop kit-display-panel", {
			tag("Group by", "kit-muted", "group"),
			U.el("button", { key = "group-toggle", class = "kit-choice", actions = { click = "kit-group" },
				title = if st.by_kind then "Group by bundle" else "Group by kind" }, {
				tag("Bundle", if st.by_kind then "" else "is-on", "bundle"), tag("Kind", if st.by_kind then "is-on" else "", "kind"),
			}),
			button("shelf", if st.hide_shelf then "Show the Shelf" else "Hide the Shelf", "kit-shelf", nil, nil, not st.hide_shelf),
		}, "display-panel"))
	end
	return U.div("kit-find" .. (if st.find then " is-open" else "") .. (if query ~= "" then " is-filtered" else ""), children, "kit-find")
end

local function count(col)
	if not col.checked then return "Not checked" end
	return U.plural(col.count, "item", "items") .. " · ≈" .. tostring(col.tokens) .. " tokens" .. (if col.mcp > 0 then " + unknown MCP" else "")
end

local function tools(st)
	local col = st.model.columns[st.column]
	local rows = {}
	if st.review_count > 0 or st.review then
		local label = if st.new > 0 then U.plural(st.new, "learned skill", "learned skills") .. (if st.faults > 0 then " · " .. U.plural(st.faults, "fault", "faults") else "")
			else U.plural(st.faults, "fault", "faults") .. " to review"
		table.insert(rows, U.div("kit-review-bar", { button("review", if st.review then "Show all items" else label, "kit-review", "kit-review" .. (if st.review then " is-on" else ""), nil, st.review) }, "review"))
	end
	local scope = {
		if col and st.column > 1 then button("prev", "Previous sphere", "kit-column-step=-1", "kit-prev-col", "arrow-left") else nil,
	}
	if col then
		table.insert(scope, U.div("kit-sphere-text", { tag(col.name, "kit-strong", "name"), tag(count(col), "kit-muted", "counts") }, "name"))
		if st.column < #st.model.columns then table.insert(scope, button("next", "Next sphere", "kit-column-step=1", "kit-next-col", "arrow-right")) end
	end
	if st.only then table.insert(scope, button("all", "Show all items", "kit-column-all", "kit-all", "x")) end
	if st.page_count > 1 then
		table.insert(scope, U.div("kit-pages", {
			button("back", "Previous rows", if st.page > 1 then "kit-prev" else nil, nil, "arrow-left"),
			tag(st.page .. " / " .. st.page_count, "kit-muted", "count"),
			button("next", "Next rows", if st.page < st.page_count then "kit-next" else nil, nil, "arrow-right"),
		}, "pages"))
	end
	if #st.model.notices > 0 then table.insert(scope, button("notices", "Scan notices", "kit-notices", "kit-info", "warn")) end
	table.insert(scope, button("info", "What Kit shows", "kit-info", "kit-info", "info"))
	if st.tip then
		local lines = {}
		if st.tip == "kit-info" then
			table.insert(lines, tag(INFO, "", "tip"))
		else
			for i, notice in st.model.notices do
				if i > 30 then table.insert(lines, tag("There are more notices in the CLI scan.", "", "more")); break end
				table.insert(lines, tag(U.sentence(notice.message) .. (if notice.path then ": " .. Model.short(notice.path, st.model.home) else ""), "", "n" .. i))
			end
		end
		table.insert(scope, U.div("kit-pop kit-tip", lines, "tip"))
	end
	table.insert(rows, U.div("kit-scope", scope, "scope"))
	return U.div("kit-tools", rows, "tools")
end

local function headings(st, cols)
	local children = { U.div("kit-item-name", { tag("Item", "kit-muted", "item") }, "item") }
	for _, col in cols do
		local on = st.only and col.index == st.column
		local label = col.name .. " · " .. count(col)
		table.insert(children, U.el("button", { key = "c" .. col.index, class = "kit-col-head" .. (if on then " is-on" else ""),
			title = label, attrs = { ["aria-pressed"] = tostring(on), ["aria-label"] = label }, actions = { click = "kit-column=" .. col.index },
		}, { tag(col.name, "kit-strong", "name"), tag(if col.checked then tostring(col.count) .. " · ≈" .. tostring(col.tokens) else "Not checked", "kit-muted", "count") }))
	end
	return U.div("kit-headings", children, "headings")
end

local function row(st, item, cols)
	local value = st.stamp .. ":" .. item.index
	local kids = {
		U.div("kit-item-name", {
			U.icon(ICONS[item.kind] or "file"), tag(item.name, "kit-name", "name"),
			if st.review and item.fault then tag(item.fault, "kit-bundle-name kit-muted", "fault")
				elseif st.by_kind and not st.review then tag(item.group.label, "kit-bundle-name kit-muted", "bundle") else nil,
		}, "name"),
	}
	for _, col in cols do
		local cell = Model.cell(item, col)
		local active = col.index == st.column
		local label = cell.label
		table.insert(kids, U.el("span", { key = "c" .. col.index,
			class = "kit-cell is-" .. cell.tone .. (if active then " is-current" else "") .. (if st.only and active then " is-on" else ""),
			title = col.name .. ": " .. (cell.reason or label), attrs = { ["aria-label"] = col.name .. ": " .. label },
		}, { tag(label, "kit-state-label", "state"), if STATE_ICONS[cell.tone] then U.icon(STATE_ICONS[cell.tone]) else nil }))
	end
	return U.el("button", { key = "r" .. item.index, class = "kit-row" .. (if st.cursor_key == item.key then " is-cursor" else ""),
		title = item.name, actions = { click = "kit-row=" .. value },
	}, kids)
end

local function group_head(group, home)
	local source = group.source
	local owner = Model.owner(source.owner)
	local head = { tag(source.label, "kit-strong", "name"), tag(tostring(#group.rows), "kit-muted", "count") }
	if source.kind and source.kind ~= "rest" and source.kind ~= "outside" then
		table.insert(head, tag(Model.short(source.path, home), "kit-path", "path"))
		if source.exists == false then table.insert(head, tag("No bundle", "kit-muted", "empty")) end
	end
	if owner then table.insert(head, tag("Managed elsewhere · " .. owner, "kit-owner", "owner")) end
	if source.other then table.insert(head, button("other", "Other files", "kit-other=" .. source.path, "kit-other")) end
	return U.div("kit-group", head, "group-" .. group.index)
end

function V.body(st, status)
	local children = {}
	if status and status ~= "ready" then
		table.insert(children, U.div("kit-empty", { tag(status, "kit-strong", "state"),
			if status == "Install Spheres" or status == "Update Spheres" then button("help", "Installation help", "kit-help") else nil,
		}, "empty"))
	elseif not st.model then
		table.insert(children, U.div("kit-empty", {
			tag(st.error or "Reading Kit on this host…", "kit-strong", "state"),
			if st.error then button("retry", "Try again", "kit-refresh") else nil,
		}, "empty"))
	else
		Kit.progress(st)
		local model = st.model
		local sdk = model.sdk
		if sdk.status ~= "ready" then
			local ver = sdk.installedVersion
			local action = if type(ver) == "string" then "Get the omp " .. ver .. " check (≈" .. sdk.downloadMB .. " MB)" else nil
			table.insert(children, U.div("kit-status", {
				tag(if st.error then st.error elseif action then "Kit has no check for the omp version on this host." else "Kit cannot find omp on this host.", "kit-muted", "reason"),
				if action then button("download", action, if st.installing or st.pending then nil else "kit-download") else nil,
				if st.installing or st.pending then U.wait_spinner("Get the omp check") else nil,
			}, "sdk"))
		elseif st.error then table.insert(children, U.div("kit-status", { tag(st.error, "kit-muted", "error"), button("retry", "Try again", "kit-refresh") }, "sdk")) end
		local start = math.floor((st.column - 1) / Kit.COLUMNS) * Kit.COLUMNS + 1
		local cols = {}
		for i = start, math.min(#model.columns, start + Kit.COLUMNS - 1) do table.insert(cols, model.columns[i]) end
		table.insert(children, headings(st, cols))
		local grid = { U.div("kit-grid-top", {}, "top") }
		if st.review and #model.notices > 0 and st.page == 1 and st.query.text == "" then
			table.insert(grid, button("notices", U.plural(#model.notices, "scan notice", "scan notices"), "kit-notices", "kit-fold"))
		end
		local prev
		for _, entry in st.rows do
			if prev ~= entry.group then
				prev = entry.group
				local group = st.groups[entry.group]
				group.index = entry.group
				table.insert(grid, group_head(group, model.home))
			end
			if entry.item then
				table.insert(grid, row(st, entry.item, cols))
			elseif entry.more then
				local label = if entry.full then "Show fewer" else tostring(entry.more) .. " more"
				table.insert(grid, button("fold-" .. entry.group, label, "kit-fold=" .. entry.group, "kit-fold"))
			end
		end
		if #grid == 1 then
			table.insert(grid, tag(if st.review then "No items to review here" elseif st.query.text ~= "" then "No items match Find" else "No items in Kit on this host",
				"kit-empty", "empty"))
		end
		table.insert(children, U.div("kit-grid", grid, "grid"))
		table.insert(children, tools(st))
	end
	local box = U.div("kit-root" .. (if st.by_kind then " is-by-kind" else " is-by-bundle") .. (if st.review then " is-review" else ""), children, "kit")
	if st.display or st.tip then box.p.actions = { click = "kit-outside" } end
	return box
end

local function note(label, body, key)
	return U.div("kit-note", { tag(label, "kit-strong", "label"), tag(body, "kit-note-text", "text") }, key)
end

function V.sheet(st, cx)
	if not st.model then return nil end
	local bottom = cx.cols <= 60 or cx.rows <= 22
	local model = st.model
	local children, foot = {}, {}
	local title, icon, close, key
	if st.download then
		title, icon, close, key = "Get the omp " .. st.download .. " check", "arrow-down", "kit-download-cancel", "kit-download"
		children = { tag("Kit will download about " .. model.sdk.downloadMB .. " MB to this host. The check does not start MCP servers or executable providers.", "kit-note-text", "download") }
		foot = { button("cancel", "Cancel", close), button("download", "Get the check", "kit-download-ok", "is-primary") }
	elseif st.selected then
		local item = model.items[model.by_key[st.selected]]
		if not item then return nil end
		local value = st.stamp .. ":" .. item.index
		title, icon, close, key = item.name, ICONS[item.kind], "kit-close", "kit-item"
		table.insert(children, note(item.group.label, Model.short(item.path, model.home), "source"))
		if item.description then table.insert(children, tag(item.description, "kit-note-text", "description")) end
		local owner = Model.owner(item.owner or item.group.owner)
		if owner then table.insert(children, note("Managed elsewhere", owner, "owner")) end
		local col = model.columns[st.column]
		local cell = col and Model.cell(item, col)
		local amount = if cell and cell.tokens and item.kind == "mcp" then "≈" .. cell.tokens .. " tokens, from cached tools"
			elseif cell and cell.tokens then "≈" .. cell.tokens .. " tokens in " .. col.name
			elseif item.kind == "mcp" then "Unknown; no matching cached tools" else "No estimate for this sphere"
		table.insert(children, note("Startup context", amount .. (if item.bytes then " · " .. item.bytes .. " bytes in the source file" else ""), "size"))
		local available, absent, details = {}, {}, {}
		for _, sphere in model.columns do
			local reach = Model.cell(item, sphere)
			if reach.tone == "open" then table.insert(available, sphere.name)
			elseif reach.tone == "absent" then table.insert(absent, sphere.name)
			else table.insert(details, note(sphere.name .. " · " .. reach.label, Model.reach(item, sphere) or "Kit could not check this item", "c" .. sphere.index)) end
		end
		if #available > 0 then table.insert(children, note("Available", table.concat(available, ", "), "available")) end
		if #absent > 0 then table.insert(children, note("Not attached", table.concat(absent, ", "), "absent")) end
		for _, detail in details do table.insert(children, detail) end
		if col and model.sdk.status == "ready" and item.group.kind ~= "shelf" and item.kind ~= "extension" then
			table.insert(children, tag("Project folder on this host · " .. col.name, "kit-strong", "project-label"))
			table.insert(children, textfield(st.project, "project", "/path/to/project"))
			table.insert(children, button("check", "Check with omp", if st.project_pending then nil else "kit-check"))
			if st.project_pending then table.insert(children, U.wait_spinner("Check with omp")) end
		end
		if st.project_error then table.insert(children, tag(st.project_error, "kit-note-text", "check-error")) end
		local checked = st.project_result
		if checked then table.insert(children, note("Project check · " .. checked.cell.label,
			Model.short(checked.path, model.home) .. ": " .. (checked.cell.reason or "No reason from omp"), "check-result")) end
		if item.path:sub(1, 1) == "/" then
			if (item.owner and item.owner.source) or item.group.kind == "package" then
				table.insert(foot, button("open-source", "Open source", "kit-source=" .. value))
			else table.insert(foot, button("open-editor", "Open in editor", "kit-open=" .. value)) end
			if item.owner and item.owner.kind == "chezmoi" then table.insert(foot, button("copy", "Copy chezmoi command", "kit-copy-command=" .. value)) end
			if item.kind ~= "extension" then
				table.insert(foot, button("ask", if st.callbacks.ask then "Ask an agent" else "Copy agent brief", "kit-ask=" .. value))
			end
		end
		if st.review and item.group.kind == "learned" and item.mtime and st.seen[item.path] ~= item.mtime then
			table.insert(foot, button("seen", "Leave as it is", "kit-seen=" .. value))
		end
		table.insert(foot, 1, button("close", "Close", close))
	else return nil end
	table.insert(children, U.div("kit-sheet-foot", foot, "foot"))
	return U.node("col", nil, { U.node("overlay", {
		key = key, role = "kit-sheet", side = if bottom then "bottom" else nil, anchor = if bottom then nil else "center",
		size = "md", head = title, icon = icon, modal = true, actions = { outside = close }, foot = "layer." .. key .. ".foot",
	}, children) })
end

return V
