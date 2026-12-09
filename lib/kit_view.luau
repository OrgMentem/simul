--!nonstrict
local Kit = require("./kit_state")
local Model = require("./kit_model")
local Keys = require("./kit_keys")
local Edit = require("./textedit")
local Info = require("./info")
local Nav = require("./navrow")
local U = require("./view_ui")
local Write = require("./kit_write")
local Writes = require("./kit_write_view")
local V = {}
local INFO = "Kit shows what new omp sessions can use in each sphere's projects folder. Unknown means Kit cannot check that reach."
local ICONS = { skill = "puzzle", rule = "shield", mcp = "plug", agent = "user", command = "terminal", extension = "code" }
local GROUP_ICONS = { sphere = "box", external = "box", global = "laptop", learned = "brain", shelf = "box", review = "brain" }
local KIND_ICONS = { Skills = ICONS.skill, Rules = ICONS.rule, ["MCP servers"] = ICONS.mcp, Subagents = ICONS.agent, Commands = ICONS.command, Providers = ICONS.extension }
local STATE_ICONS = { restricted = "lock", deny = "slash-circle", lost = "slash-circle", off = "slash-circle" }
local TONES = { open = "on", namespace = "ns", restricted = "locked", deny = "off", off = "file" }
local SPANS = { global = "Every agent", learned = "Every agent", shelf = "No sphere" }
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
	class = (class or "") .. (if not act then " is-off" else "") .. (if pressed then " is-on" else "")
	local node = if icon then U.ibutton(key, icon, label, act, class) else U.button(key, label, act, { class = class, title = label })
	node.p.attrs = { ["aria-label"] = label, ["aria-pressed"] = if pressed ~= nil then tostring(pressed) else nil,
		["aria-disabled"] = if not act then "true" else nil }
	return node
end

local function textfield(buf, key, placeholder, mono)
	return U.node("editor", { key = key, role = if mono then "kit-in-m" else "kit-in", text = buf.text,
		cursor = Edit.cursor16(buf), anchor = Edit.anchor16(buf), placeholder = placeholder, maxLines = 1 })
end

local function display(st, phone)
	local model = st.model
	local function option(key, label, icon, act, checked)
		return U.div("ar-vm-line", { U.el("div", { key = "t", class = "ar-vm-row" .. (if checked then " is-on" else ""),
			title = label, attrs = { role = "button", ["aria-label"] = label, ["aria-pressed"] = if checked ~= nil then tostring(checked) else nil },
			actions = { click = act } }, {
			U.div("ar-fc-check", if checked then { U.icon("check") } else {}, "check"), U.icon(icon), U.text("ar-vm-l", label, "l"),
		}) }, key)
	end
	local halves = {}
	for i, label in { "Bundle", "Kind" } do
		local selected = st.by_kind == (i == 2)
		table.insert(halves, U.div("ar-vm-pv" .. (if selected then " is-on" else ""),
			nodes(if selected then U.pill("kit-by") else nil, U.text("", label, "l")), label))
	end
	local title = if st.by_kind then "Group by bundle" else "Group by kind"
	return U.el("div", { key = if phone then "display-phone" else "vm", class = "ar-vm kit-vm" .. (if phone then " is-phone" else ""),
		attrs = { role = "dialog", ["aria-label"] = "What you see in Kit" }, actions = { click = "kit-display-stay" } }, {
		U.div("ar-vm-sec", {
			U.div("ar-vm-head", { U.text("ar-vm-gl", "Group by:", "gl"),
				U.el("button", U.slide({ key = "by", class = "ar-vm-pivot", title = title,
					attrs = { ["aria-label"] = title }, actions = { click = "kit-group" } }), halves) }, "head"),
			U.div("ar-vm-list", nodes(
				option("shelf", "Show the Shelf", "box", "kit-shelf", not st.hide_shelf),
				if model then option("new", "New bundle…", "plus", "kit-w-new-bundle") else nil,
				if model and model.kit_folder then option("kit-folder", "Kit folder", "folder", "kit-w-opens-folder")
					elseif model and model.default_kit_folder then option("set-up", "Set up Kit folder", "folder", "kit-w-setup-folder") else nil,
				if model and model.kit_folder then option("give", "Give to Simul", "box", "kit-w-adopt-folder") else nil,
				if model and model.default_kit_folder then option("existing", "Use existing Kit folder", "link", "kit-w-init-existing") else nil
			), "list"),
		}, "sec"),
	})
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
		first = Nav.display("display", "Kit display", "kit-display", st.display == true),
		panel = if st.display then display(st, false) else nil,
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
	return U.el("button", { key = "review", class = "kit-tag is-new" .. (if st.review then " is-on" else ""),
		title = if st.review then "Show all items" else "Show items to review", attrs = { ["aria-pressed"] = tostring(st.review) },
		actions = { click = "kit-review" } }, { U.icon(if st.new > 0 then "brain" else "warn"), U.text("", label, "t") })
end

-- On a phone the review is a round button in the sphere row, its count a
-- badge on the corner, so it never takes a row of its own.
local function review_badge(st)
	if st.review_count == 0 and not st.review then return nil end
	local what = if st.new == 0 then U.plural(st.review_count, "item", "items") .. " to review"
		else tostring(st.new) .. " learned to file" .. (if st.faults > 0 then " · " .. U.plural(st.faults, "fault", "faults") else "")
	local label = if st.review then "Show all items" else "Show items to review: " .. what
	return U.el("button", { key = "review", class = "kit-ph-b kit-rv" .. (if st.review then " is-on" else ""),
		title = label, attrs = { ["aria-label"] = label, ["aria-pressed"] = tostring(st.review) },
		actions = { click = "kit-review" } }, nodes(U.icon(if st.new > 0 then "brain" else "warn"),
		if st.review_count > 0 then U.text("kit-rv-n", if st.review_count > 99 then "99+" else tostring(st.review_count), "n") else nil))
end

local function pop_tip(st, phone)
	local lines, action
	if st.tip == "kit-notices" then
		lines = {}
		for i, notice in st.model.notices do
			if i > 30 then table.insert(lines, "See the CLI scan for more notices."); break end
			table.insert(lines, U.sentence(notice.message) .. (if notice.path then ": " .. Model.short(notice.path, st.model.home) else ""))
		end
	else
		lines = { INFO, "An open dot means Also use or an extra bundle. An empty cell means the bundle does not supply the item.",
			"A question mark in a context count means Kit has no cached tools for an MCP server." }
		-- One sphere in view and no inspector: its counts live here, not in a row.
		local col = (phone or (st.only and not st.wide)) and st.model.columns[st.column]
		if col then table.insert(lines, 1, col.name .. ": " .. count(col) .. (if col.own then "" else " · no own bundle")) end
		if #st.model.notices > 0 then action = { label = "Scan notices", act = "kit-notices" } end
	end
	return Info.mark({ info = if st.tip then "kit-info" else nil }, "kit-info", "What Kit shows", lines,
		{ align = if phone then "end" else "start", below = not phone, class = "kit-info", action = action,
			act = st.tip or "kit-info" })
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
	return U.div("kit-row2 kit-based-on", {
		U.text("kit-o", state, "template"),
		U.div("kit-acts", nodes(
			if parent then button("relink", "Use " .. parent, if ready then "kit-w-relink=" .. col.name .. ":" .. parent else nil) else nil,
			button("break", "Break link", if ready then "kit-w-break-link=" .. col.name else nil)
		), "actions"),
	}, "based-on")
end

-- Six sphere columns fit at a time; the step sits at the right end of the
-- headings row, so it never takes a row of its own.
local function column_pager(st, cols)
	local total = #st.model.columns
	if total <= Kit.COLUMNS or #cols == 0 then return nil end
	local start, stop = cols[1].index, cols[#cols].index
	return U.div("kit-pages", {
		button("back", "Previous spheres", if start > 1 then "kit-column-step=" .. (start - st.column - 1) else nil, "kit-prev", "chev-r"),
		U.text("kit-o", start .. "–" .. stop, "count"),
		button("next", "Next spheres", if stop < total then "kit-column-step=" .. (stop + 1 - st.column) else nil, nil, "chev-r"),
	}, "columns")
end

local function sphere_row(st)
	local col = st.model.columns[st.column]
	if not col then return nil end
	local draft = Writes.project(st, col)
	-- Only a pending draft has words here; the span otherwise pushes the
	-- review and the tip to the end, and the counts sit in its title.
	local counts = count(col) .. (if col.own then "" else " · no own bundle")
	return U.div("kit-srow", nodes(
		button("prev", "Previous sphere", if st.column > 1 then "kit-column-step=-1" else nil, "kit-ph-b kit-prev", "chev-r"),
		U.text("kit-ph-t", col.name, "sphere"),
		button("next", "Next sphere", if st.column < #st.model.columns then "kit-column-step=1" else nil, "kit-ph-b", "chev-r"),
		U.el("span", { key = "counts", text = draft or "", title = col.reason or counts, class = "kit-ph-n" }),
		review_badge(st),
		pop_tip(st, true)
	), "srow")
end

local function headings(st, cols)
	local col = st.model.columns[st.column]
	local short = st.only and not st.wide and not st.review
	local draft = short and col and Writes.project(st, col)
	local heads = {}
	for _, c in cols do
		local on = st.only and c.index == st.column
		local label = c.name .. " · " .. count(c)
		table.insert(heads, U.el("button", { key = "c" .. c.index, class = "kit-sh" .. (if on then " is-on" else ""),
			title = c.reason or label, attrs = { ["aria-pressed"] = tostring(on), ["aria-label"] = label }, actions = { click = "kit-column=" .. c.index },
		}, { U.text("kit-sh-t", c.name, "name"), U.text("kit-sh-n", if not c.own then "No own bundle" elseif not c.checked then "Unknown" else tostring(c.count), "count") }))
	end
	return U.div("kit-r kit-mx-h", {
		U.div("kit-n", nodes(review(st, short), if draft then U.text("kit-o kit-sum-c", draft, "total") else nil,
			pop_tip(st, false), column_pager(st, cols)), "n"),
		U.div("kit-cells", heads, "cells"),
	}, "headings")
end

local function mark(cell)
	if cell.tone == "open" then return U.el("span", { key = "m", class = "kit-dot" }) end
	if cell.tone == "namespace" then return U.el("span", { key = "m", class = "kit-half" }) end
	if STATE_ICONS[cell.tone] then return U.icon(STATE_ICONS[cell.tone]) end
	if cell.tone == "unknown" then return U.text("kit-unknown", if cell.label == "Varies by project" then "Varies" else cell.label, "state") end
	return nil
end

local function cell_node(st, item, col)
	local cell = Model.cell(item, col)
	local action = if Write.can_deny(item) then "kit-w-cell-row=" .. st.stamp .. ":" .. item.index .. ":" .. col.index else nil
	local staged = Writes.deny_mark(st, item, col)
	local tone = " is-" .. (TONES[cell.tone] or cell.tone)
	local class = if st.phone then "kit-st" .. (if action then " is-tap" else "") else "kit-c" .. (if st.only and col.index == st.column then " is-col" else "")
	local title = col.name .. ": " .. (cell.reason or cell.label)
	local label = col.name .. ": " .. cell.label
	local glyph
	if staged then
		class ..= if staged == "open" then " is-gain" else " is-lose"
		label = col.name .. (if staged == "open" then " gets it after Apply" else " loses it after Apply")
		title, glyph = label, U.icon(if staged == "open" then "plus" else "minus")
	elseif st.phone then
		if cell.tone == "absent" and not action then return nil end
		glyph = U.text("", (if cell.tone == "open" then "On" elseif cell.tone == "absent" then "Off" else cell.label)
			.. (if cell.list then " · " .. cell.list else ""), "state")
	else
		glyph = mark(cell)
	end
	return U.el(if action then "button" else "span", { key = "c" .. col.index, class = class .. tone,
		title = title, attrs = { ["aria-label"] = label }, actions = if action then { click = action } else nil,
	}, nodes(glyph))
end

local function cells(st, cols, draw)
	local kids = {}
	for i, col in cols do
		local kid = if draw then draw(col) else nil
		table.insert(kids, U.el("span", { key = "c" .. i, class = "kit-c" .. (if st.only and col.index == st.column then " is-col" else "") }, nodes(kid)))
	end
	return U.div("kit-cells", kids, "cells")
end

local function row(st, item, cols)
	local value = st.stamp .. ":" .. item.index
	local kids = nodes(Writes.pick(st, item), U.icon(ICONS[item.kind] or "file"), U.text("kit-nm", item.name, "name"),
		if st.by_kind or st.review then U.text("kit-o", item.group.label, "bundle") else nil,
		if item.disabled and not st.review and not st.phone then U.text("kit-tag", "Off in file", "off") else nil,
		if not st.review and Model.is_new(st, item) then U.div("kit-tag is-new", { U.icon("flame"), U.text("", "New", "t") }, "new") else nil,
		if item.notice then U.el("span", { class = "kit-tag is-bad", key = "warning", title = item.notice }, { U.icon("warn") }) else nil,
		Writes.mark(st, item))
	local col = st.model.columns[st.column]
	local right
	if st.phone then
		right = if col then cell_node(st, item, col) else nil
	else
		local entries = {}
		for _, c in cols do table.insert(entries, cell_node(st, item, c)) end
		right = U.div("kit-cells", entries, "cells")
	end
	return U.div("kit-r" .. (if st.cursor_key == item.key then " is-cur" else "") .. (if st.selected == item.key then " is-sel" else "")
		.. (if not st.review and (st.only or st.phone) and col and Model.cell(item, col).tone == "absent" then " is-dim" else ""), nodes(
		U.el("div", { class = "kit-n", key = "n", title = item.name, attrs = { role = "button" }, actions = { click = "kit-row=" .. value } }, kids),
		right
	), "r" .. item.index)
end

local function group_head(st, group, index, cols)
	local source, model = group.source, st.model
	local kind = source.kind
	local folded = Kit.folded(st, source)
	local col = model.columns[st.column]
	local summary = col and col.summary[source]
	local path = kind and kind ~= "rest" and kind ~= "outside" and kind ~= "review" and Model.short(source.path, model.home)
	local span = SPANS[kind]
	local label = span or (if col and col.own == source then "Own bundle" elseif col and path and col.bundles_by_path[path] then "Also use" else nil)
	local fold = "kit-fold-group=" .. index
	local attrs = { role = "button", ["aria-expanded"] = tostring(not folded) }
	if kind == "rest" and st.phone then
		return U.el("button", { key = "head", class = "kit-r kit-g kit-rest", attrs = attrs, actions = { click = fold } }, {
			U.icon(if folded then "chev-r" else "chev"), U.text("kit-g-t", source.label, "t"), U.text("kit-g-w", tostring(#group.rows), "n"),
		})
	end
	local has_path = path and (not st.phone or kind == "learned")
	local head = nodes(if not st.phone or folded then U.icon(if folded then "chev-r" else "chev") else nil,
		if kind ~= "rest" then U.icon(GROUP_ICONS[kind] or KIND_ICONS[source.label] or "box") else nil,
		U.text("kit-g-t", source.label, "t"),
		if has_path then U.text(if st.phone then "kit-g-w is-mono" else "kit-g-p" .. (if kind == "learned" then " is-keep" else ""), path, "p") else nil,
		if st.phone and label and not has_path then U.text("kit-g-w", label, "reach") else nil,
		if not kind or kind == "rest" then U.text("kit-g-w", tostring(#group.rows), "n")
			elseif not st.phone and summary and kind ~= "shelf" then U.text("kit-g-x" .. (if kind == "learned" then " is-drop" else ""), tokens(summary.tokens), "n") else nil,
		if source.exists == false then U.text("kit-o", "No bundle", "empty") else nil)
	local right
	if not st.phone then
		right = cells(st, cols, if span then nil else function(c)
			if c.own == source then return U.el("span", { class = "kit-dot is-own" }) end
			if path and c.bundles_by_path[path] then return U.el("span", { class = "kit-dot is-own is-also" }) end
			return nil
		end)
		if span then table.insert(right.c, U.text("kit-span" .. (if kind == "shelf" then " is-none" else ""), span, "span")) end
	end
	return U.div("kit-r kit-g", nodes(U.el("div", { key = "n", class = "kit-n", attrs = attrs, actions = { click = fold } }, head), right), "head")
end

local function auxiliary_row(st, cols, key, class, kids)
	return U.div("kit-r " .. class, nodes(U.div("kit-n", kids, "n"), if not st.phone then cells(st, cols) else nil), key)
end

local function grid(st, cols)
	local groups = { U.div("kit-grid-top", {}, "top") }
	local prev, rows
	local function finish_group()
		if not prev or Kit.folded(st, st.groups[prev].source) or st.query.text ~= "" then return end
		local source = st.groups[prev].source
		if source.other then
			table.insert(rows, auxiliary_row(st, cols, "other", "is-other", { U.text("kit-o", "Other files", "t"),
				button("open", "Open bundle folder", "kit-other=" .. source.path, "kit-o-b", "folder-open") }))
		elseif #st.groups[prev].rows == 0 and source.kind ~= "review" and source.kind ~= "rest" then
			table.insert(rows, auxiliary_row(st, cols, "empty", "is-other", { U.text("kit-o", "Empty", "t") }))
		end
	end
	for _, entry in st.rows do
		local group = st.groups[entry.group]
		if prev ~= entry.group then
			finish_group()
			prev = entry.group
			rows = { group_head(st, group, prev, cols) }
			table.insert(groups, U.div("kit-grp", rows, "g" .. prev))
		end
		local item = entry.item
		if item then
			table.insert(rows, row(st, item, cols))
			if st.review then
				local learned = Model.is_new(st, item)
				local icon = if learned then "brain" elseif item.notice then "warn" elseif item.disabled then "slash-circle" else "info"
				local reason = if learned then "New" elseif item.notice then item.notice elseif item.disabled then "Off in file" else item.fault_label
				local acts = { button("details", "Details", "kit-row=" .. st.stamp .. ":" .. item.index) }
				for _, verb in Writes.verbs(st, item, button, true, true) do table.insert(acts, verb) end
				if learned then table.insert(acts, button("seen", "Leave as it is", "kit-seen=" .. st.stamp .. ":" .. item.index, "kit-quiet")) end
				table.insert(rows, U.div("kit-rvw" .. (if item.notice then " is-warn" else ""), {
					U.div("kit-why", { U.icon(icon), U.text("", reason or "Review", "t") }, "why"), U.div("kit-acts", acts, "acts"),
				}, "review-" .. item.index))
			end
		elseif entry.more then
			local label = if entry.full then "Show fewer" else "… " .. tostring(entry.more) .. " more"
			table.insert(rows, auxiliary_row(st, cols, "more", "is-more", { button("fold", label, "kit-fold=" .. prev, "kit-more") }))
		end
	end
	finish_group()
	if st.hidden_rows > 0 then
		local label = if st.hidden_rows <= Kit.ROW_STEP then "… " .. st.hidden_rows .. " more rows"
			else "… Show " .. Kit.ROW_STEP .. " of " .. st.hidden_rows .. " more rows"
		table.insert(groups, U.div("kit-grp", { auxiliary_row(st, cols, "more", "is-more", { button("more", label, "kit-rows-more", "kit-more") }) }, "rows-more"))
	end
	if #groups == 1 then
		table.insert(groups, U.div("kit-empty", { U.text("", if st.query.text ~= "" then "No matches" elseif st.review then "Nothing to review" else "Kit is empty", "t") }, "empty"))
	end
	return U.div(if st.phone then "kit-ph" else "kit-mx-b", groups, "grid")
end

local function pane_head(title, icon, close, label)
	return U.div("kit-ib-h", nodes(if icon then U.icon(icon) else nil, U.text("kit-ib-t", title, "t"),
		if close then button("close", label, close, "kit-ib-x", "x") else nil), "head")
end

local function sphere_inspector(st)
	local col = st.only and st.model.columns[st.column]
	local body = { pane_head(if col then col.name else "Spheres", nil, if col then "kit-column-all" else nil, "Show all spheres") }
	if col then
		table.insert(body, U.text("kit-meta", Writes.project(st, col) or count(col), "total"))
		for i, b in st.model.bundles do
			local sum = col.summary[b]
			local path = Model.short(b.path, st.model.home)
			if sum or b == col.own or col.bundles_by_path[path] then
				table.insert(body, U.div("kit-sum", { U.icon(GROUP_ICONS[b.kind] or "box"),
					U.text("kit-sum-t", if b == col.own then "Own bundle" else b.label, "t"), U.text("kit-sum-p", path, "p"),
					U.text("kit-sum-n", tostring(if sum then sum.count else 0), "n") }, "b" .. i))
			end
		end
		local lists = {}
		for list in col.deny_lists do table.insert(lists, list) end
		table.sort(lists)
		if #lists > 0 then
			local chips = {}
			for i, list in lists do
				table.insert(chips, U.div("kit-chip is-list", { U.icon("slash-circle"), U.text("", list, "t") }, "list" .. i))
			end
			table.insert(body, U.div("kit-field", { U.text("kit-fl", "Denies", "l"), U.div("kit-chips", chips, "lists") }, "denies"))
		end
	else
		for _, c in st.model.columns do
			table.insert(body, U.el("button", { key = "c" .. c.index, class = "kit-sum", title = "Show only what " .. c.name .. " gets",
				actions = { click = "kit-column=" .. c.index } }, { U.el("span", { key = "orb", class = "sph-orb" }), U.text("kit-sum-t", c.name, "t"),
				U.text("kit-sum-p", if not c.own then "No own bundle" else "", "p"), U.text("kit-sum-n", Writes.project(st, c) or count(c), "n") }))
		end
	end
	return U.div("kit-insp", { U.div("kit-insp-b", { U.div("kit-ib", body, "ib") }, "body") }, "inspector")
end

function V.body(st, status, cx)
	st.wide = cx ~= nil and cx.cols > 136 and cx.rows > 25
	local phone = cx ~= nil and (cx.cols <= 80 or cx.rows <= 25)
	if phone ~= st.phone then st.phone, st.dirty = phone, true end
	local children = {}
	if status and status ~= "ready" then
		table.insert(children, U.div("kit-empty", nodes(U.text("", status, "state"),
			if status == "Install Spheres" or status == "Update Spheres" then button("help", "Installation help", "kit-help") else nil
		), "empty"))
	elseif not st.model then
		table.insert(children, U.div("kit-empty", nodes(U.text("", st.error or "Reading Kit…", "state"),
			if st.error then button("retry", "Try again", "kit-refresh") else nil
		), "empty"))
	else
		Kit.progress(st)
		local model, cols = st.model, {}
		local sdk = model.sdk
		if sdk.status ~= "ready" or st.error then
			local ver = sdk.installedVersion
			local label = if st.error then "Check failed" elseif ver then "Check unavailable" else "omp unavailable"
			local reason = st.error or (if ver then "Kit has no check for omp " .. ver .. " on this host." else "Kit cannot find omp on this host.")
			table.insert(children, U.div("kit-status", nodes(
				U.el("span", { class = "kit-o", title = reason, text = label }),
				if ver and sdk.status ~= "ready" then button("download", "Get omp check", if st.installing or st.pending then nil else "kit-download")
					elseif st.error then button("retry", "Try again", "kit-refresh") else nil,
				if st.installing or st.pending then U.wait_spinner("Get the omp check") else nil
			), "sdk"))
		end
		if model.reach_stale then
			table.insert(children, U.div("kit-status", {
				U.text("kit-o", "Reach may have changed", "label"), button("refresh", "Check reach", if not st.pending then "kit-refresh" else nil),
			}, "reach-status"))
		end
		if not phone then
			local start = math.floor((st.column - 1) / Kit.COLUMNS) * Kit.COLUMNS + 1
			for i = start, math.min(#model.columns, start + Kit.COLUMNS - 1) do table.insert(cols, model.columns[i]) end
			table.insert(children, headings(st, cols))
			table.insert(children, grid(st, cols))
		else
			table.insert(children, grid(st, cols))
		end
		local link = not st.review and based_on(st, model.columns[st.column])
		if link then table.insert(children, link) end
	end
	local panel = if st.model and st.wide then (if st.selected then item_detail(st, true, cx) else sphere_inspector(st)) else nil
	return U.el("div", { key = "kit", class = "kit-a" .. (if st.write.form then " is-editing" else ""),
		actions = if st.display or st.tip then { click = "kit-outside" } else nil },
		nodes(U.div("kit-mx" .. (if phone then " is-phone" else "") .. (if st.only then " has-col" else ""), children, "matrix"), panel))
end

function V.footer(st)
	if not st.model then return {} end
	local bar = Writes.bar(st, button, false)
	return nodes(bar, if st.phone then sphere_row(st) else nil)
end

function V.floating(st)
	return if st.display then display(st, true) else nil
end

local function field(label, body, key, mono)
	return U.div("kit-field", { U.text("kit-fl", label, "l"), U.text("kit-ro" .. (if mono then " is-mono" else ""), body, "v") }, key)
end

local function overlay(cx, key, title, icon, close, children, foot, compact)
	local bottom = cx.cols <= 80 or cx.rows <= 25
	local panel = U.node("overlay", {
		key = key, role = "kit-sheet", side = if bottom then "bottom" else nil, anchor = if bottom then nil else "center",
		size = if bottom then 0.85 elseif compact then "sm" else "md", head = title, icon = icon, modal = true,
		actions = { outside = close }, foot = "layer.scrim." .. key .. ".foot",
	}, { U.div("ar-sheet-b kit-sheet", children, "body"), U.div("ar-sheet-f kit-acts", foot, "foot") })
	return U.node("col", nil, { U.div("ar-sheet-layer kit-layer", { panel }, "scrim") })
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
	local children = nodes(
		if wide then pane_head(item.name, ICONS[item.kind] or "file", close, "Close") else nil,
		U.div("kit-meta", { U.text("", item.group.label, "source"), U.text("kit-meta-p", Model.short(item.path, model.home), "path"),
			U.text("", "Context " .. context, "context") }, "source"))
	local chips, details = {}, {}
	for _, sphere in model.columns do
		local reach = Model.cell(item, sphere)
		local simple = reach.tone == "open" or reach.tone == "absent"
		local action = if Write.can_deny(item) then "kit-w-cell=" .. sphere.index else nil
		local staged = Writes.deny_mark(st, item, sphere)
		local tone = if reach.tone == "absent" then "none" else TONES[reach.tone] or reach.tone
		table.insert(chips, U.el(if action then "button" else "span", { key = "c" .. sphere.index,
			class = "kit-chip is-" .. tone .. (if staged then " is-flip" else ""),
			title = sphere.name .. ": " .. (reach.reason or reach.label), actions = if action then { click = action } else nil }, nodes(
			if reach.tone == "open" then U.icon("check") else STATE_ICONS[reach.tone] and U.icon(STATE_ICONS[reach.tone]),
			U.text("", sphere.name .. (if not simple then " · " .. reach.label else ""), "name")
		)))
		if not simple then
			table.insert(details, field(sphere.name .. " · " .. reach.label, Model.reach(item, sphere) or "Kit could not check this item", "why-" .. sphere.index))
		end
	end
	table.insert(children, U.div("kit-field", { U.text("kit-fl", "Who gets it", "l"), U.div("kit-chips", chips, "chips") }, "reach"))
	local editing = st.write.form and st.write.form.kind == "edit" and st.write.form.item == item.key
	local edits
	if editing then
		local form
		form, edits = Writes.sheet(st, cx, button, overlay, textfield, true)
		table.insert(children, form)
	elseif item.description then table.insert(children, field("Description", item.description, "description")) end
	local owner = Model.owner(item.owner or item.group.owner)
	if owner then table.insert(children, field("Source owner", owner, "owner")) end
	if item.owner_stale then table.insert(children, field("Source changed", "Check the source owner again.", "owner-stale")) end
	if item.notice then table.insert(children, field("Scan notice", item.notice, "notice")) end
	for _, detail in details do table.insert(children, detail) end
	if col and model.sdk.status == "ready" and item.group.kind ~= "shelf" and item.kind ~= "extension" then
		table.insert(children, U.div("kit-field", {
			U.text("kit-fl", "Project folder · " .. col.name, "l"), textfield(st.project, "project", "/path/to/project", true),
			U.div("kit-seg", nodes(button("check", "Check with omp", if st.project_pending then nil else "kit-check"),
				if st.project_pending then U.wait_spinner("Check with omp") else nil), "check"),
		}, "project-field"))
	end
	if st.project_error then table.insert(children, U.text("kit-ro", st.project_error, "check-error")) end
	local checked = st.project_result
	if checked then
		table.insert(children, field("Project check · " .. checked.cell.label,
			Model.short(checked.path, model.home) .. ": " .. (checked.cell.reason or "No reason from omp"), "check-result"))
	end
	local foot = edits or Writes.verbs(st, item, button, false)
	local secondary = if wide then foot else {}
	local draft = if not wide then Writes.bar(st, button, true) else nil
	if draft then table.insert(children, draft) end
	if not editing and item.path:sub(1, 1) == "/" then
		if item.owner_stale then
			table.insert(secondary, button("check-source", "Check source", "kit-refresh"))
		elseif (item.owner and item.owner.source) or item.group.kind == "package" then
			table.insert(secondary, button("open-source", "Open source", "kit-source=" .. value))
		else table.insert(secondary, button("open-editor", "Open in editor", "kit-open=" .. value)) end
		if not item.owner_stale and item.owner and item.owner.kind == "chezmoi" then
			table.insert(secondary, button("copy", "Copy chezmoi command", "kit-copy-command=" .. value))
		end
		if item.kind ~= "extension" then
			local ask = button("ask", if st.callbacks.ask then "Ask an agent" else "Copy agent brief", "kit-ask=" .. value)
			table.insert(ask.c, 1, U.icon(if st.callbacks.ask then "sparkle" else "copy"))
			table.insert(secondary, ask)
		end
	end
	if st.review and Model.is_new(st, item) then table.insert(foot, button("seen", "Leave as it is", "kit-seen=" .. value)) end
	if not wide and #secondary > 0 then table.insert(children, U.div("kit-acts", secondary, "links")) end
	local content = U.div("kit-ib", children, "ib")
	if not wide then
		if not editing then table.insert(foot, button("close", "Close", close)) end
		return overlay(cx, "kit-item", item.name, ICONS[item.kind], if editing then "kit-w-close" else close, { content }, foot)
	end
	return U.div("kit-insp kit-item-panel", {
		U.div("kit-insp-b", { content }, "body"),
		U.div("kit-acts kit-insp-f", foot, "foot"),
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
			U.text("kit-ro", "Kit will download about " .. st.model.sdk.downloadMB .. " MB to this host. The check does not start MCP servers or executable providers.", "download"),
		}, { button("cancel", "Cancel", "kit-download-cancel"), button("download", "Get the check", "kit-download-ok", "is-primary") })
	end
	if st.selected and not st.wide then return item_detail(st, false, cx) end
	return nil
end

return V
