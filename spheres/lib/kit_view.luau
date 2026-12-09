--!nonstrict
local Kit = require("./kit_state")
local Model = require("./kit_model")
local Keys = require("./kit_keys")
local Edit = require("./textedit")
local Nav = require("./navrow")
local U = require("./view_ui")
local Write = require("./kit_write")
local Writes = require("./kit_write_view")
local V = {}
local INFO = "Kit shows what new omp sessions can use in each sphere's projects folder. Unknown means Kit cannot check that reach."
local ICONS = { skill = "puzzle", rule = "shield", mcp = "plug", agent = "user", command = "terminal", extension = "code" }
local GROUP_ICONS = { sphere = "box", external = "box", global = "laptop", learned = "brain", shelf = "archive", review = "brain", rest = "rows" }
local KIND_ICONS = { Skills = ICONS.skill, Rules = ICONS.rule, ["MCP servers"] = ICONS.mcp, Subagents = ICONS.agent, Commands = ICONS.command, Providers = ICONS.extension }
local STATE_ICONS = { restricted = "lock", deny = "slash-circle", lost = "slash-circle", off = "slash-circle" }
local item_detail

local function nodes(...)
	local result = {}
	for i = 1, select("#", ...) do
		local node = select(i, ...)
		if node ~= nil then table.insert(result, node) end
	end
	return result
end

local function button(key, label, act, class, icon, pressed)
	return U.el("button", { key = key, class = "kit-btn " .. (class or ""), title = label,
		attrs = { ["aria-label"] = label, ["aria-pressed"] = if pressed ~= nil then tostring(pressed) else nil,
			["aria-disabled"] = if not act then "true" else nil },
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

function V.display(st, phone)
	local model = st.model
	local function folder(key, label, icon, act)
		return U.el("button", { key = key, class = "kit-shelf kit-folder-action", title = label, actions = { click = act } }, {
			U.div("kit-checkmark", {}, "check"), U.icon(icon), tag(label, "", "label"),
		})
	end
	return U.div("kit-pop kit-display-panel" .. (if phone then " is-phone" else ""), nodes(
		U.div("kit-display-group", {
			tag("Group by:", "kit-muted", "group"),
			U.el("button", U.slide({ key = "group-toggle", class = "kit-choice", actions = { click = "kit-group" },
				title = if st.by_kind then "Group by bundle" else "Group by kind" }), {
				U.div(if st.by_kind then "" else "is-on", nodes(if not st.by_kind then U.pill("group") else nil, tag("Bundle", "", "text")), "bundle"),
				U.div(if st.by_kind then "is-on" else "", nodes(if st.by_kind then U.pill("group") else nil, tag("Kind", "", "text")), "kind"),
			}),
		}, "group-row"),
		U.el("button", { key = "shelf", class = "kit-shelf", attrs = { ["aria-pressed"] = tostring(not st.hide_shelf) },
			actions = { click = "kit-shelf" } }, {
			U.div("kit-checkmark", { if not st.hide_shelf then U.icon("check") else nil }, "check"),
			U.icon("box"), tag("Show the Shelf", "", "label"),
		}),
		if model and model.kit_folder then folder("kit-folder", "Kit folder", "folder", "kit-w-opens-folder")
			elseif model and model.default_kit_folder then folder("set-up", "Set up Kit folder", "folder", "kit-w-setup-folder") else nil,
		if model and model.kit_folder then folder("give", "Give to Simul", "box", "kit-w-adopt-folder") else nil,
		if model and model.default_kit_folder then folder("existing", "Use existing Kit folder", "link", "kit-w-init-existing") else nil
	), if phone then "display-phone" else "display-panel")
end

function V.find(st, cap)
	local clear
	if st.query.text ~= "" then
		clear = U.ibutton("x", "x", "Clear Find", "kit-find-clear", "ar-row-x")
		if st.find then clear = U.keep_tap(clear, "kit-find-clear") end
	end
	return Nav.find({
		key = "kit-find", class = "kit-find", text = st.query.text, cursor = Edit.cursor16(st.query),
		open = st.find == true, active = st.query.text ~= "", cap = cap or { keys = { "/" } }, clear = clear,
		first = Nav.display("display", "Kit display", "kit-display", st.display == true, "kit-display"),
		panel = if st.display then V.display(st, false) else nil,
	})
end
function V.hints(st, mode)
	if mode == "off" or st.find or st.project_focus or st.download or (st.selected and not st.wide) then return nil end
	return U.div("ar-hints kit-hints", Keys.hints(), "hints")
end


local function tokens(total)
	return if total >= 1000 then "≈" .. (string.format("%.1f", total / 1000):gsub("%.0$", "")) .. "k" else "≈" .. tostring(total)
end

local function count(col)
	if not col.checked then return "Unknown" end
	return (if col.estimated then "Estimate · " else "") .. U.plural(col.count, "item", "items") .. " · " .. tokens(col.tokens) .. (if col.mcp > 0 then " + ?" else "")
end

local function review(st, short)
	if st.review_count == 0 and not st.review then return nil end
	local label = if short or st.new == 0 then tostring(st.review_count) .. " to review"
		else tostring(st.new) .. " learned to file" .. (if st.faults > 0 then " · " .. U.plural(st.faults, "fault", "faults") else "")
	return U.el("button", { key = "review", class = "kit-review" .. (if st.review then " is-on" else ""),
		title = if st.review then "Show all items" else "Show items to review", attrs = { ["aria-pressed"] = tostring(st.review) },
		actions = { click = "kit-review" } }, { U.icon("brain"), tag(label, "", "label") })
end

local function pop_tip(st, phone)
	local open = st.tip ~= nil
	local display = if phone then "kit-phone" else "kit-desktop"
	local controls = { button("info", "What Kit shows", "kit-info", "kit-info", "info", st.tip == "kit-info") }
	if open then
		local lines = {}
		if st.tip == "kit-info" then
			table.insert(lines, tag(INFO, "", "info"))
			table.insert(lines, tag("An open dot means Also use or an extra bundle. An empty cell means the bundle does not supply the item.", "", "dots"))
			table.insert(lines, tag("A question mark in a context count means Kit has no cached tools for an MCP server.", "", "tokens"))
			if #st.model.notices > 0 then
				table.insert(lines, button("notices", "Scan notices", "kit-notices"))
			end
		else
			for i, notice in st.model.notices do
				if i > 30 then table.insert(lines, tag("See the CLI scan for more notices.", "", "more")); break end
				table.insert(lines, tag(U.sentence(notice.message) .. (if notice.path then ": " .. Model.short(notice.path, st.model.home) else ""), "", "n" .. i))
			end
		end
		table.insert(controls, U.el("div", { class = "kit-pop kit-tip", key = "tip", actions = { click = "kit-outside" } }, lines))
	end
	return U.div("kit-info-group " .. display, controls, "info-group")
end

local function based_on(st, col)
	local link = col and col.basedOn
	if not link then return nil end
	local parent = Write.returned_template(st, col)
	local state = if link.state == "linked" then "Based on " .. link.sphere
		elseif parent then "Previous template: " .. parent
		elseif link.state == "missing" then "Template missing: " .. link.sphere
		else "Template cycle: " .. link.sphere
	local ready = not st.write.request and not st.write.form and not st.write_busy and not st.recover_id
	return U.div("kit-write-tools kit-based-on", nodes(
		tag(state, "kit-muted", "template"),
		if parent then button("relink", "Use " .. parent, if ready then "kit-w-relink=" .. col.name .. ":" .. parent else nil) else nil,
		button("break", "Break link", if ready then "kit-w-break-link=" .. col.name else nil)
	), "based-on")
end

local function pager(key, count, prev, next, label)
	return U.div("kit-pages", {
		button("back", "Previous " .. label, prev, nil, "chev-r"),
		tag(count, "kit-muted", "count"),
		button("next", "Next " .. label, next, nil, "chev-r"),
	}, key)
end

local function tools(st)
	local col = st.model.columns[st.column]
	local scope = {}
	if col then
		table.insert(scope, button("prev", "Previous sphere", if st.column > 1 then "kit-column-step=-1" else nil, "kit-prev-col", "chev-r"))
		table.insert(scope, tag(col.name, "kit-sphere-name", "sphere"))
		table.insert(scope, button("next", "Next sphere", if st.column < #st.model.columns then "kit-column-step=1" else nil, "kit-next-col", "chev-r"))
		local draft = Writes.project(st, col)
		table.insert(scope, U.el("span", { key = "counts", text = draft or count(col), title = col.reason,
			class = "kit-sphere-text kit-muted" .. (if draft then " is-draft" else "") }))
	end
	table.insert(scope, pop_tip(st, true))
	return U.div("kit-tools kit-phone", nodes(
		if st.page_count > 1 then pager("pages", st.page .. " / " .. st.page_count,
			if st.page > 1 then "kit-prev" else nil, if st.page < st.page_count then "kit-next" else nil, "rows") else nil,
		if st.review_count > 0 or st.review then U.div("kit-review-bar", { review(st, true) }, "review") else nil,
		U.div("kit-scope", scope, "scope")
	), "tools")
end

local function headings(st, cols)
	local col = st.model.columns[st.column]
	local children = { U.div("kit-item-name", nodes(
		U.div("kit-review-wide", { review(st, false) }, "wide-review"),
		U.div("kit-review-narrow", { review(st, true) }, "narrow-review"),
		if st.only and col then tag(Writes.project(st, col) or count(col), "kit-scope-total kit-muted", "total") else nil,
		pop_tip(st, false)
	), "item") }
	for _, c in cols do
		local on = st.only and c.index == st.column
		local label = c.name .. " · " .. count(c)
		table.insert(children, U.el("button", { key = "c" .. c.index, class = "kit-col-head" .. (if on then " is-on" else ""),
			title = c.reason or label, attrs = { ["aria-pressed"] = tostring(on), ["aria-label"] = label }, actions = { click = "kit-column=" .. c.index },
		}, { tag(c.name, "kit-strong", "name"), tag(if not c.checked then "Unknown" elseif not c.own then "No own bundle" else tostring(c.count), "kit-muted", "count") }))
	end
	return U.div("kit-headings" .. (if st.only then " has-sphere" else ""), children, "headings")
end

local function cell_node(st, item, col)
	local cell = Model.cell(item, col)
	local current = col.index == st.column
	local label = if cell.tone == "open" then "On" elseif cell.tone == "absent" then "Off"
		elseif cell.label == "Varies by project" then "Varies" else cell.label
	local action = if Write.can_deny(item) then "kit-w-cell-row=" .. st.stamp .. ":" .. item.index .. ":" .. col.index else nil
	local staged = Writes.deny_mark(st, item, col)
	return U.el(if action then "button" else "span", { key = "c" .. col.index,
		class = "kit-cell is-" .. cell.tone .. (if current then " is-current" else "") .. (if st.only and current then " is-on" else "")
			.. (if staged then " is-draft" else ""),
		title = col.name .. ": " .. (cell.reason or cell.label), attrs = { ["aria-label"] = col.name .. ": " .. cell.label },
		actions = if action then { click = action } else nil,
	}, nodes(if STATE_ICONS[cell.tone] then U.icon(STATE_ICONS[cell.tone]) else nil,
		tag(if staged == "open" then "On after Apply" elseif staged == "deny" then "Denied after Apply" else label, "kit-state-label", "state")))
end

local function row(st, item, cols)
	local value = st.stamp .. ":" .. item.index
	local kids = nodes(Writes.pick(st, item), U.el("button", { class = "kit-item-name", key = "name", title = item.name,
		actions = { click = "kit-row=" .. value } }, nodes(
			U.icon(ICONS[item.kind] or "file"), tag(item.name, "kit-name", "name"),
			if st.by_kind or st.review then tag(item.group.label, "kit-bundle-name kit-muted", "bundle") else nil,
			if item.disabled and not st.review then tag("Off in file", "kit-badge kit-file-badge", "off") else nil,
			if not st.review and Model.is_new(st, item) then U.div("kit-badge kit-new", { U.icon("flame"), tag("New", "", "label") }, "new") else nil,
			if item.notice then U.el("span", { class = "kit-fault", key = "warning", title = item.notice }, { U.icon("warn") }) else nil,
			Writes.mark(st, item)
		)))
	for _, col in cols do table.insert(kids, cell_node(st, item, col)) end
	return U.el("div", { key = "r" .. item.index, class = "kit-row" .. (if st.cursor_key == item.key then " is-cursor" else "")
		.. (if st.selected == item.key then " is-selected" else ""),
	}, kids)
end

local function group_head(st, group, index, cols)
	local source, model = group.source, st.model
	local kind = source.kind
	local folded = Kit.folded(st, source)
	local col = model.columns[st.column]
	local summary = col and col.summary[source]
	local path = kind and kind ~= "rest" and kind ~= "outside" and kind ~= "review" and Model.short(source.path, model.home)
	local label = if kind == "global" or kind == "learned" then "Global source" elseif kind == "shelf" then "Off for all"
		elseif col and col.own == source then "Own bundle" elseif col and path and col.bundles_by_path[path] then "Also use" else nil
	local head = nodes(U.icon(if folded then "chev-r" else "chev"), U.icon(GROUP_ICONS[kind] or KIND_ICONS[source.label] or "box"),
		tag(source.label, "kit-strong", "name"),
		if path then tag(path, "kit-path" .. (if kind == "learned" then " is-keep" else ""), "path") else nil,
		if label then tag(label, "kit-group-label kit-muted", "reach") else nil,
		if not kind or kind == "rest" then tag(tostring(#group.rows), "kit-muted", "count")
			elseif summary then tag(tokens(summary.tokens), "kit-group-total kit-muted", "count") else nil,
		if source.exists == false then tag("No bundle", "kit-muted", "empty") else nil
	)
	local kids = { U.div("kit-item-name", head, "name") }
	local cells = {}
	local banner = kind == "global" or kind == "learned" or kind == "shelf"
	for _, c in cols do
		local assigned = c.own == source or (path and c.bundles_by_path[path])
		table.insert(cells, U.div("kit-cell kit-group-cell" .. (if st.only and st.column == c.index then " is-on" else ""), {
			if assigned and not banner then U.el("span", { class = if c.own == source then "kit-bundle-dot" else "kit-bundle-dot is-also" }) else nil,
		}, "c" .. c.index))
	end
	if #cols > 0 then
		if banner then table.insert(cells, tag(label, "kit-group-band kit-desktop", "band")) end
		table.insert(kids, U.div("kit-group-cells kit-desktop", cells, "cells"))
	end
	return U.el("button", { key = "group-" .. index, class = "kit-group" .. (if banner then " has-band" else ""),
		attrs = { ["aria-expanded"] = tostring(not folded) }, actions = { click = "kit-fold-group=" .. index } }, kids)
end

local function sphere_inspector(st)
	local col = st.only and st.model.columns[st.column]
	local body = {}
	if col then
		table.insert(body, tag(Writes.project(st, col) or count(col), "kit-muted", "total"))
		for i, b in st.model.bundles do
			local sum = col.summary[b]
			local path = Model.short(b.path, st.model.home)
			if sum or b == col.own or col.bundles_by_path[path] then
				table.insert(body, U.div("kit-summary", { U.icon(GROUP_ICONS[b.kind] or "box"),
					tag(if b == col.own then "Own bundle" else b.label, "", "name"), tag(path, "kit-path", "path"),
					tag(tostring(if sum then sum.count else 0), "kit-muted", "count") }, "b" .. i))
			end
		end
		local lists = {}
		for list in col.deny_lists do table.insert(lists, list) end
		table.sort(lists)
		for i, list in lists do
			table.insert(body, U.div("kit-summary", { U.icon("slash-circle"), tag(list, "kit-muted", "list") }, "list" .. i))
		end
	else
		for _, c in st.model.columns do
			table.insert(body, U.el("button", { key = "c" .. c.index, class = "kit-summary",
				actions = { click = "kit-column=" .. c.index } }, { U.icon("globe"), tag(c.name, "", "name"),
				tag(if not c.own then "No own bundle" else "", "kit-path", "own"), tag(Writes.project(st, c) or count(c), "kit-muted", "count") }))
		end
	end
	return U.div("kit-inspector", {
		U.div("kit-inspect-head", nodes(if col then U.icon("globe") else nil, tag(if col then col.name else "Spheres", "kit-inspect-title", "title"),
			if col then button("all", "Show all spheres", "kit-column-all", "kit-all", "x") else nil), "head"),
		U.div("kit-inspect-body", body, "body"),
	}, "inspector")
end

function V.body(st, status, cx)
	st.wide = cx ~= nil and cx.cols > 136 and cx.rows > 25
	local phone = cx ~= nil and (cx.cols <= 80 or cx.rows <= 25)
	if phone ~= st.phone then
		st.phone, st.dirty, st.page = phone, true, 1
	end
	local children = {}
	if status and status ~= "ready" then
		table.insert(children, U.div("kit-empty", { tag(status, "kit-strong", "state"),
			if status == "Install Spheres" or status == "Update Spheres" then button("help", "Installation help", "kit-help") else nil,
		}, "empty"))
	elseif not st.model then
		table.insert(children, U.div("kit-empty", {
			tag(st.error or "Reading Kit…", "kit-strong", "state"),
			if st.error then button("retry", "Try again", "kit-refresh") else nil,
		}, "empty"))
	else
		Kit.progress(st)
		local model, cols = st.model, {}
		local sdk = model.sdk
		if sdk.status ~= "ready" or st.error then
			local ver = sdk.installedVersion
			local label = if st.error then "Check failed" elseif ver then "Check unavailable" else "omp unavailable"
			local reason = st.error or (if ver then "Kit has no check for omp " .. ver .. " on this host." else "Kit cannot find omp on this host.")
			table.insert(children, U.div("kit-status", nodes(
				U.el("span", { class = "kit-muted", title = reason, text = label }),
				if ver and sdk.status ~= "ready" then button("download", "Get omp check", if st.installing or st.pending then nil else "kit-download")
					elseif st.error then button("retry", "Try again", "kit-refresh") else nil,
				if st.installing or st.pending then U.wait_spinner("Get the omp check") else nil
			), "sdk"))
		end
		if model.reach_stale then
			table.insert(children, U.div("kit-status", {
				tag("Reach may have changed", "kit-muted", "label"), button("refresh", "Check reach", if not st.pending then "kit-refresh" else nil),
			}, "reach-status"))
		end
		local pages = {}
		local start = math.floor((st.column - 1) / Kit.COLUMNS) * Kit.COLUMNS + 1
		for i = start, math.min(#model.columns, start + Kit.COLUMNS - 1) do table.insert(cols, model.columns[i]) end
		if #model.columns > Kit.COLUMNS then
			table.insert(pages, pager("columns", start .. "–" .. (start + #cols - 1),
				if start > 1 then "kit-column-step=" .. (start - st.column - 1) else nil,
				if start + #cols <= #model.columns then "kit-column-step=" .. (start + #cols - st.column) else nil, "spheres"))
		end
		if st.page_count > 1 then table.insert(pages, pager("rows", st.page .. " / " .. st.page_count,
			if st.page > 1 then "kit-prev" else nil, if st.page < st.page_count then "kit-next" else nil, "rows")) end
		table.insert(children, headings(st, cols))
		local grid = { U.div("kit-grid-top", {}, "top") }
		local prev
		for _, entry in st.rows do
			local group = st.groups[entry.group]
			if prev ~= entry.group then
				if prev and st.groups[prev].source.other then
					table.insert(grid, button("other-" .. prev, "Other files", "kit-other=" .. st.groups[prev].source.path, "kit-other"))
				end
				prev = entry.group
				table.insert(grid, group_head(st, group, entry.group, cols))
			end
			local item = entry.item
			if item then
				table.insert(grid, row(st, item, cols))
				if st.review then
					local reason = if Model.is_new(st, item) then "New" elseif item.notice then "Scan notice"
						elseif item.disabled then "Off in file" else item.fault_label
					local actions = { tag(reason or "Review", "kit-muted", "reason"), button("details", "Details", "kit-row=" .. st.stamp .. ":" .. item.index) }
					if Model.is_new(st, item) then table.insert(actions, button("seen", "Leave as it is", "kit-seen=" .. st.stamp .. ":" .. item.index)) end
					for _, verb in Writes.verbs(st, item, button, true, true) do table.insert(actions, verb) end
					table.insert(grid, U.div("kit-review-item", actions, "review-" .. item.index))
				end
			elseif entry.more then
				local label = if entry.full then "Show fewer" else "… " .. tostring(entry.more) .. " more"
				table.insert(grid, button("fold-" .. entry.group, label, "kit-fold=" .. entry.group, "kit-fold"))
			end
		end
		if prev and st.groups[prev].source.other then
			table.insert(grid, button("other-" .. prev, "Other files", "kit-other=" .. st.groups[prev].source.path, "kit-other"))
		end
		if #grid == 1 then
			table.insert(grid, tag(if st.query.text ~= "" then "No matches" elseif st.review then "Nothing to review" else "Kit is empty", "kit-empty", "empty"))
		end
		table.insert(children, U.div("kit-grid", grid, "grid"))
		if #pages > 0 then table.insert(children, U.div("kit-desktop kit-page-row", pages, "pages")) end
		local bar = Writes.bar(st, button, false)
		if bar then table.insert(children, bar)
		else
			table.insert(children, U.div("kit-write-tools", { button("new-bundle", "New bundle…", "kit-w-new-bundle") }, "write-tools"))
		end
		local link = not st.review and based_on(st, st.model.columns[st.column])
		if link then table.insert(children, link) end
		table.insert(children, tools(st))
	end
	local panel = if st.model and st.wide then (if st.selected then item_detail(st, true) else sphere_inspector(st)) else nil
	local box = U.div("kit-root" .. (if st.by_kind then " is-by-kind" else " is-by-bundle") .. (if st.review then " is-review" else "")
		.. (if st.write.form then " is-editing" else ""),
		nodes(U.div("kit-matrix", children, "matrix"), panel), "kit")
	if st.display or st.tip then box.p.actions = { click = "kit-outside" } end
	return box
end

local function note(label, body, key)
	return U.div("kit-note", { tag(label, "kit-strong", "label"), tag(body, "kit-note-text", "text") }, key)
end

local function overlay(cx, key, title, icon, close, children, foot, compact)
	local bottom = cx.cols <= 80 or cx.rows <= 25
	table.insert(children, U.div("kit-sheet-foot", foot, "foot"))
	return U.node("col", nil, { U.node("overlay", {
		key = key, role = "kit-sheet", side = if bottom then "bottom" else nil, anchor = if bottom then nil else "center",
		size = if bottom then 0.85 elseif compact then "sm" else "md", head = title, icon = icon, modal = true,
		actions = { outside = close }, foot = "layer." .. key .. ".foot",
	}, children) })
end

item_detail = function(st, wide, cx)
	local model = st.model
	local item = model.items[model.by_key[st.selected]]
	if not item then return nil end
	local value = st.stamp .. ":" .. item.index
	local close = "kit-close"
	local col = model.columns[st.column]
	local cell = col and Model.cell(item, col)
	local context = if cell and cell.tokens then tokens(cell.tokens) .. (if item.kind == "mcp" then " · Cached tools" else "")
		elseif item.kind == "mcp" then "Unknown · No cached tools" else "Unknown"
	local children = {
		U.div("kit-meta", {
			tag(item.group.label, "kit-muted", "source"), tag(Model.short(item.path, model.home), "kit-path", "path"),
		}, "source"),
		U.div("kit-meta", { tag("Context", "kit-muted", "label"), tag(context, "", "amount") }, "context"),
		tag("Who gets it", "kit-muted", "reach"),
	}
	local chips, details = {}, {}
	for _, sphere in model.columns do
		local reach = Model.cell(item, sphere)
		local simple = reach.tone == "open" or reach.tone == "absent"
		local action = if Write.can_deny(item) then "kit-w-cell=" .. sphere.index else nil
		table.insert(chips, U.el(if action then "button" else "span", { key = "c" .. sphere.index, class = "kit-reach-chip is-" .. reach.tone,
			title = sphere.name .. ": " .. (reach.reason or reach.label), actions = if action then { click = action } else nil }, nodes(
			if reach.tone == "open" then U.icon("check") else nil, tag(sphere.name, "", "name"),
			if not simple then tag(reach.label, "kit-muted", "state") else nil
		)))
		if not simple then
			table.insert(details, note(sphere.name .. " · " .. reach.label, Model.reach(item, sphere) or "Kit could not check this item", "why-" .. sphere.index))
		end
	end
	table.insert(children, U.div("kit-reach-chips", chips, "chips"))
	local editing = st.write.form and st.write.form.kind == "edit" and st.write.form.item == item.key
	local form, edits
	if editing then
		form, edits = Writes.sheet(st, cx, button, overlay, textfield, true)
		table.insert(children, form)
	elseif item.description then table.insert(children, note("Description", item.description, "description")) end
	local owner = Model.owner(item.owner or item.group.owner)
	if owner then table.insert(children, note("Source owner", owner, "owner")) end
	if item.owner_stale then table.insert(children, note("Source changed", "Check the source owner again.", "owner-stale")) end
	if item.notice then table.insert(children, note("Scan notice", item.notice, "notice")) end
	for _, detail in details do table.insert(children, detail) end
	if col and model.sdk.status == "ready" and item.group.kind ~= "shelf" and item.kind ~= "extension" then
		table.insert(children, tag("Project folder · " .. col.name, "kit-muted", "project-label"))
		table.insert(children, textfield(st.project, "project", "/path/to/project"))
		table.insert(children, U.div("kit-check-actions", nodes(button("check", "Check with omp", if st.project_pending then nil else "kit-check"),
			if st.project_pending then U.wait_spinner("Check with omp") else nil), "check"))
	end
	if st.project_error then table.insert(children, tag(st.project_error, "kit-note-text", "check-error")) end
	local checked = st.project_result
	if checked then
		table.insert(children, note("Project check · " .. checked.cell.label,
			Model.short(checked.path, model.home) .. ": " .. (checked.cell.reason or "No reason from omp"), "check-result"))
	end
	local foot = edits or Writes.verbs(st, item, button, false)
	local draft = if not wide then Writes.bar(st, button, true) else nil
	if draft then table.insert(children, draft) end
	if not editing and item.path:sub(1, 1) == "/" then
		if item.owner_stale then
			table.insert(foot, button("check-source", "Check source", "kit-refresh"))
		elseif (item.owner and item.owner.source) or item.group.kind == "package" then
			table.insert(foot, button("open-source", "Open source", "kit-source=" .. value))
		else table.insert(foot, button("open-editor", "Open in editor", "kit-open=" .. value)) end
		if not item.owner_stale and item.owner and item.owner.kind == "chezmoi" then
			table.insert(foot, button("copy", "Copy chezmoi command", "kit-copy-command=" .. value))
		end
		if item.kind ~= "extension" then
			table.insert(foot, button("ask", if st.callbacks.ask then "Ask an agent" else "Copy agent brief", "kit-ask=" .. value))
		end
	end
	if st.review and Model.is_new(st, item) then table.insert(foot, button("seen", "Leave as it is", "kit-seen=" .. value)) end
	if not wide then
		if not editing then table.insert(foot, button("close", "Close", close)) end
		return overlay(cx, "kit-item", item.name, ICONS[item.kind], if editing then "kit-w-close" else close, children, foot)
	end
	return U.div("kit-inspector kit-item-panel", {
		U.div("kit-inspect-head", { U.icon(ICONS[item.kind] or "file"), tag(item.name, "kit-inspect-title", "title"),
			button("close", "Close", close, "kit-close", "x") }, "head"),
		U.div("kit-inspect-body", children, "body"),
		U.div("kit-sheet-foot", foot, "foot"),
	}, "kit-item")
end

function V.sheet(st, cx)
	if not st.model then return nil end
	if (st.write.plan and st.write.plan.kitFolder and not st.recover_id)
		or (st.write.form and not (st.write.form.kind == "edit" and st.selected == st.write.form.item)) then
		return Writes.sheet(st, cx, button, overlay, textfield)
	end
	if st.download then
		return overlay(cx, "kit-download", "Get the omp " .. st.download .. " check", "arrow-down", "kit-download-cancel", {
			tag("Kit will download about " .. st.model.sdk.downloadMB .. " MB to this host. The check does not start MCP servers or executable providers.", "kit-note-text", "download"),
		}, { button("cancel", "Cancel", "kit-download-cancel"), button("download", "Get the check", "kit-download-ok", "is-primary") })
	end
	if st.selected and not st.wide then return item_detail(st, false, cx) end
	return nil
end

return V
