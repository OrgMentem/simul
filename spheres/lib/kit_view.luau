--!nonstrict
local Kit = require("./kit_state")
local Model = require("./kit_model")
local Keys = require("./kit_keys")
local Edit = require("./textedit")
local Nav = require("./navrow")
local U = require("./view_ui")
local Write = require("./kit_write")
local Writes = require("./kit_write_view")
local SourceView = require("./kit_source_view")
local Sources = require("./kit_sources")
local Git = require("./kit_git")
local Walk = require("./kit_walk")
local StartBudget = require("./start_budget")
local V = {}
local INFO = "Kit shows what a new omp session can use in each sphere's projects folder. Unknown means Kit cannot check what loads there."
local ICONS = { skill = "puzzle", rule = "shield", mcp = "plug", agent = "user", command = "terminal", extension = "code" }
-- How long a phone's Undo line stays before it folds into the history button.
local UNDO_FOLD_MS = 10000
local KIND_NAMES = { skill = "Skill", rule = "Rule", mcp = "MCP server", agent = "Subagent", command = "Command", extension = "Extension" }
local GROUP_ICONS = { sphere = "box", external = "box", global = "laptop", learned = "brain", shelf = "box", spheres = "globe" }
local KIND_ICONS = { Skills = ICONS.skill, Rules = ICONS.rule, ["MCP servers"] = ICONS.mcp, Subagents = ICONS.agent, Commands = ICONS.command, Extensions = ICONS.extension }
-- One meaning for each mark: a lock is a restricted list, a slashed circle a
-- deny, a power mark a file that turns the item off. The tip's legend draws
-- the same marks. Every other closed state has its word (lost, unknown, on
-- the Shelf, not loaded): Simul's struck eye means "hidden", and no mark
-- says "another item took the name".
local STATE_ICONS = { restricted = "lock", deny = "slash-circle", off = "power" }

local function state_icon(cell)
	if cell.tone == "off" and not cell.file then return nil end
	return STATE_ICONS[cell.tone]
end

-- A chip's mark for a state that keeps an item from a sphere: the table's
-- mark, `help` for Unknown, `warn` for a loss, and a dashed circle for
-- "does not get it". A state never rests on colour or outline alone.
local function closed_icon(cell)
	return state_icon(cell) or (if cell.tone == "unknown" then "help" elseif cell.tone == "lost" or cell.fault then "warn" else "circle-dashed")
end

local function worded(cell)
	return cell.tone == "lost" or cell.tone == "unknown" or (cell.tone == "off" and not cell.file)
end
local TONES = { open = "on", namespace = "ns", restricted = "locked", deny = "off", off = "file" }
local SPANS = { global = "Every agent", learned = "Every agent", spheres = "Every agent", shelf = "No sphere" }
-- A flame marks a new learned skill on its row, its review and the review's
-- control (conventions C13); the brain is the Learned bundle.
local REVIEWS = {
	{ id = "new", icon = "flame", count = "new" },
	{ id = "fault", icon = "warn", count = "faults" },
}
local item_detail
local sphere_row
local hold_rows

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

-- A control that Kit drops while it writes (`Write.act`) draws as off. It keeps its act, so the keyboard's
-- ring stays on it.
local function dimmed(node, busy)
	if busy then
		node.p.class ..= " is-wait"
		node.p.attrs["aria-disabled"] = "true"
	end
	return node
end

local selecting = Write.selecting

local function picked(st, item)
	return (st.write.picked and table.find(st.write.picked, item.key) ~= nil)
		or (st.chip_extra and table.find(st.chip_extra, item.key) ~= nil) or false
end

-- A change to one project's deny: an ordinary button with its glyph, a verb and not a link, and not
-- the primary fill, because it only opens a draft that Apply commits. The title names the item and
-- the whole folder. While Kit plans the draft, the glyph breathes (C11).
local function project_button(key, label, icon, act, title, flying)
	-- "queued": it waits behind another write, and a press takes it back.
	local node = button(key, label, act, "kit-pc" .. (if flying == "queued" then " kit-taken" elseif flying then " is-flying" else ""))
	table.insert(node.c, 1, U.icon(icon))
	node.p.title, node.p.attrs["aria-label"] = title, title
	return node
end

-- Folders to check in one tap: the folders in the sphere's projects folder (the scan's `folders`).
-- A name typed after its last / narrows them; the projects folder, a folder already picked, or a path
-- elsewhere shows them all, the picked one pressed.
local CHOICES = 8
local function project_choices(st, col)
	local folders = col.folders
	if not folders or #folders == 0 then return nil end
	local home, text = st.model.home, st.project.text
	-- The field holds ~/… or an absolute path; compare both sides as the page shows them.
	local typed = Model.short(((if text:sub(1, 2) == "~/" then home .. text:sub(2) else text):gsub("(.)/+$", "%1")), home)
	local shorts = {}
	for i, folder in folders do shorts[i] = Model.short(folder, home) end
	local root = Model.short(col.project or "", home)
	local narrows = typed:sub(1, #root + 1) == root .. "/" and table.find(shorts, typed) == nil
	local part = if narrows then string.lower(text:match("([^/]*)$") or "") else ""
	local chips = {}
	for i, folder in folders do
		local name = folder:match("([^/]+)$") or folder
		if part ~= "" and not string.find(string.lower(name), part, 1, true) then continue end
		local short = shorts[i]
		local node = button("p" .. i, name, "kit-project-pick=" .. folder, "sph-kit-chip", nil, short == typed)
		node.p.title = "Check " .. short
		table.insert(chips, node)
		if #chips == CHOICES then break end
	end
	return if #chips > 0 then U.div("kit-chips kit-picks", chips, "choices") else nil
end

local function textfield(buf, key, placeholder, mono)
	return U.node("editor", { key = key, role = if mono then "kit-in-m" else "kit-in", text = buf.text,
		cursor = Edit.cursor16(buf), anchor = Edit.anchor16(buf), placeholder = placeholder,
		-- The details around a field leave the one in use on a click (`kit-w-field-leave`): a click in a field is no such click.
		actions = { click = "kit-field-stay" } })
end

local function display(st, phone)
	local model = st.model
	local writable = model and not model.managed_on
	-- Kit draws one tree for every client (V.body), so the phone's own copy
	-- of this menu (V.floating) holds the source verbs.
	local sources = phone and writable and not st.review and Sources.idle(st)
	local folder_here = not st.callbacks.folder_settings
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
	-- The phone's own choice: by kind (the loadout) or by bundle. The phone's
	-- copy of this menu shows it; a narrow Mac pane keeps the Mac's.
	local phone_pivot
	if phone then
		local bundles = st.phone_bundles == true and not st.by_kind
		local ph = {}
		for i, label in { "Kind", "Bundle" } do
			local selected = bundles == (i == 2)
			table.insert(ph, U.div("ar-vm-pv" .. (if selected then " is-on" else ""),
				nodes(if selected then U.pill("kit-by-ph") else nil, U.text("", label, "l")), label))
		end
		local ph_title = if bundles then "Group by kind" else "Group by bundle"
		phone_pivot = U.el("button", U.slide({ key = "by-ph", class = "ar-vm-pivot kit-ch-ph", title = ph_title,
			attrs = { ["aria-label"] = ph_title }, actions = { click = "kit-group-phone" } }), ph)
	end
	local budget_row
	if st.callbacks.set_budget then
		local selected = st.callbacks.budget()
		local choices = { U.text("ar-vm-gl", "Start budget", "label") }
		for _, pair in StartBudget.CHOICES do
			local choice = button(pair[1], pair[2], "kit-start-budget=" .. pair[1], "ks-setting", nil, pair[1] == selected)
			choice.p.attrs["aria-label"] = "Start budget: " .. pair[2]
			table.insert(choices, choice)
		end
		budget_row = U.el("div", { key = "budget", class = "ar-vm-line ks-settings kit-budget-options",
			attrs = { role = "group", ["aria-label"] = "Start budget" } }, choices)
	end
	return U.el("div", { key = if phone then "display-phone" else "vm", class = "ar-vm kit-vm" .. (if phone then " is-phone" else ""),
		attrs = { role = "dialog", ["aria-label"] = "What you see in Kit" }, actions = { click = "kit-display-stay" } }, {
		U.div("ar-vm-sec", {
			U.div("ar-vm-head", nodes(U.text("ar-vm-gl", "Group by:", "gl"),
				U.el("button", U.slide({ key = "by", class = "ar-vm-pivot" .. (if phone then " kit-ch-dk" else ""), title = title,
					attrs = { ["aria-label"] = title }, actions = { click = "kit-group" } }), halves),
				phone_pivot,
				U.div("kit-vm-help", { U.ibutton("hint", "info", "Kit hint", "kit-info", "ar-info-b") }, "help")), "head"),
			U.div("ar-vm-list", nodes(
				budget_row,
				option("shelf", "Show the Shelf", "box", "kit-shelf", not st.hide_shelf),
				-- A phone has no toolbar row: its two source verbs sit with the other setup verbs,
				-- while Sources takes them (no pick, draft or write in the way).
				if sources then option("add-source", "Add source…", "branch", "kit-s-new") else nil,
				if sources then option("import", "Import from skills CLI…", "terminal", "kit-s-import") else nil,
				if writable then option("new", "New bundle…", "plus", "kit-w-new-bundle") else nil,
				if writable then option("history", "Recent changes", "history", "kit-w-history") else nil,
				-- Simul keeps the Kit folder's host setup in Settings › Projects › Kit
				-- (lib/kit_settings.luau); the Spheres block has no Settings, so here.
				if folder_here and model and model.kit_folder then option("kit-folder", "Kit folder", "folder", "kit-w-opens-folder")
					elseif folder_here and writable and model.default_kit_folder then option("set-up", "Set up Kit folder", "folder", "kit-w-setup-folder") else nil,
				if writable and model.kit_folder then option("give", "Move bundle to Kit…", "box", "kit-w-adopt-folder") else nil,
				-- Linking this host to a copied Kit is host-local, so a host that does not manage the Kit offers it too.
				if folder_here and model and model.default_kit_folder then option("existing", "Use existing Kit folder", "link", "kit-w-init-existing") else nil
			), "list"),
		}, "sec"),
	})
end

function V.find(st, cap)
	local panel = if st.display then display(st, false) else nil
	st.display_walk = if panel then { scope = "display", menu = true, list = Walk.collect(st, panel, "", {}) } else nil
	local clear
	if st.query.text ~= "" then
		clear = U.ibutton("x", "x", "Clear Find", "kit-find-clear", "ar-row-x")
		if st.find then clear = U.keep_tap(clear, "kit-find-clear") end
	end
	return Nav.find({
		key = "kit-find", class = "kit-find", text = st.query.text, cursor = Edit.cursor16(st.query),
		open = st.find == true, active = st.query.text ~= "", cap = cap or { keys = { "/" } }, clear = clear,
		-- Not the layers mark or the eye: in Projects they mean the layers and
		-- the shown spheres (C13). Kit's control arranges its table.
		first = Nav.display("display", "Kit display", "kit-display", st.display == true, nil, "table"),
		panel = panel,
	})
end

-- The foot row's Kit part, in both hosts: the key hints, which drop out one
-- by one (kit.css), and the + menu. A phone shows neither (its source verbs
-- are in Kit display); on its side it shows the sphere row here instead.
function V.hints(st, mode)
	local hide = mode == "off" or st.find or st.project_focus
	local writable = st.model and not st.model.managed_on
	-- What the keys go to: the field of more than one line, the open item, else the table. A sheet's hints
	-- replace these once it draws (`V.walk`).
	local fields = st.fields
	local focus = if fields and fields.focus and fields.lists and Write.multiline(fields, fields.focus)
		then (if fields.lists[fields.focus] then "list" else "lines") elseif st.selected then "item" else "table"
	local box = if not hide then U.div("ar-hints kit-hints", Keys.hints(focus, not st.model or writable, st.model ~= nil and Write.selection_first(st), st.model ~= nil and #st.model.columns == 0), "hints") else nil
	st.hints_box = box
	local side = if st.model and not st.selected then sphere_row(st, " kit-land") else nil
	local add = if writable and not st.write.form then SourceView.add(st) else nil
	local menu = add and add.c[2]
	st.menu_walk = if menu then { scope = "menu", menu = true, list = Walk.collect(st, menu, "", {}) } else nil
	return U.div("ks-footer", nodes(side, box, add), "kit-controls")
end

local tokens = Model.tokens

-- A sphere's context at the start of a session. A plus marks an MCP server
-- with no cached tools, which Kit cannot count.
local function context(col)
	return tokens(col.tokens) .. (if col.mcp > 0 then "+" else "")
end

local function count(col, short)
	if not col.checked then return "Unknown" end
	return (if col.estimated then "Estimate · " else "") .. U.plural(col.count, "item", "items") .. " · " .. context(col)
		.. (if short then "" else " tokens")
end

-- Each list has its own control while it has rows or is open.
local function review_title(st, r)
	local n = st[r.count]
	if st.review == r.id then return "Show all items" end
	return "Show " .. (if r.id == "new" then U.plural(n, "new learned skill", "new learned skills") else U.plural(n, "fault", "faults"))
end

local function reviews(st, short)
	local out = {}
	for _, r in REVIEWS do
		local n, on = st[r.count] or 0, st.review == r.id
		if n > 0 or on then
			local label = if r.id == "fault" then U.plural(n, "fault", "faults")
				elseif short then tostring(n) .. " new" else U.plural(n, "new skill", "new skills")
			local title = review_title(st, r)
			table.insert(out, U.el("button", { key = "review-" .. r.id, class = "kit-tag is-" .. r.id .. (if on then " is-on" else ""),
				title = title, attrs = { ["aria-label"] = title, ["aria-pressed"] = tostring(on) },
				actions = { click = "kit-review=" .. r.id } }, { U.icon(r.icon), U.text("kit-tag-t", label, "t") }))
		end
	end
	return out
end

-- In a narrow Mac pane each review is a control in the sphere row, its mark
-- and its count side by side, so it never takes a row of its own. The phone
-- hides them (`kit-ch-dk`): a line of Notices opens a review, and the
-- review's head closes it (review_head).
local function review_badges(st)
	local out = {}
	for _, r in REVIEWS do
		local n, on = st[r.count] or 0, st.review == r.id
		if n > 0 or on then
			local title = review_title(st, r)
			table.insert(out, U.el("button", { key = "review-" .. r.id, class = "kit-rc kit-ch-dk is-" .. r.id .. (if on then " is-on" else ""),
				title = title, attrs = { ["aria-label"] = title, ["aria-pressed"] = tostring(on) },
				actions = { click = "kit-review=" .. r.id } }, { U.icon(r.icon),
				U.text("kit-rc-n", if n > 99 then "99+" else tostring(n), "n") }))
		end
	end
	return out
end

-- What stands between the reader and a checked matrix. An estimate is a
-- state of the data, not a banner: one quiet chip names it and its cause.
-- Only a failed check takes a row, with its cause.
local function status(st)
	local omp, out = st.model.omp, {}
	-- The Kit header says first that changes happen on the owning host.
	local owner = st.model.managed_on
	if owner then
		-- One chip with its action, so the header stays clear of the sphere headings; Manage here asks
		-- in a sheet. A copy omp-devbox-sync delivers stays read-only: the next push would replace a change here.
		local delivered = st.model.delivered
		table.insert(out, { text = "This Kit is managed on " .. owner, joined = not delivered,
			label = if delivered then nil else "Manage here", act = if delivered or st.owner_claim then nil else "kit-owner-claim",
			title = "Change Kit on " .. owner .. "." .. (if delivered then " omp-devbox-sync delivers this copy, so this host shows it read-only."
				else " This host shows it read-only until you manage it here.") })
	end
	if owner and st.owner_claim_error then
		table.insert(out, { bad = true, text = "Kit stays managed on " .. owner, title = st.owner_claim_error })
	end
	if st.error then
		table.insert(out, { bad = true, text = "Check failed", title = st.error, label = "Try again", act = "kit-refresh" })
	elseif omp.status ~= "ready" and omp.status ~= "checking" then
		-- The scan says whether a column is an estimate; with none, nothing was checked.
		local estimated = false
		for _, col in st.model.columns do estimated = estimated or col.estimated == true end
		table.insert(out, { text = if omp.status == "unusable" then "omp cannot run" else "omp not found",
			title = (omp.reason or "Kit cannot find omp on this host") .. (if estimated then ", so it estimates what loads." else ".") })
	end
	if not st.error and omp.status == "ready" then
		-- The check is here, yet it failed for a sphere: that column is an estimate.
		local names, why = {}, nil
		for _, col in st.model.columns do
			if col.estimated then table.insert(names, col.name); why = why or col.reason end
		end
		if #names > 0 then
			table.insert(out, { text = "Estimated",
				title = table.concat(names, ", ") .. ": " .. (why or "omp has not checked what loads") })
		end
	end
	local git = Git.state(st)
	if git then table.insert(out, { text = git.text, label = git.label, act = git.act, title = git.title, joined = true }) end
	local kept = Kit.kept_text(st)
	if #kept > 0 then
		local names = {}
		for _, item in kept do table.insert(names, item.name) end
		-- Short, so the verb stays in view on a phone: the title names every item.
		local shown = #names .. " items"
		if #names == 1 then
			local cut = utf8.offset(names[1], 19)
			shown = if cut and cut <= #names[1] then string.sub(names[1], 1, cut - 1) .. "…" else names[1]
		end
		table.insert(out, { text = "Unsaved text: " .. shown, label = "Review", act = "kit-drafts-review", joined = true,
			title = "Kit does not show the text typed for " .. table.concat(names, ", ") .. " now. Review it, or discard it." })
	end
	-- Rows from the last check (on disk, or before this visit) or estimates
	-- stay in view while the full scan runs.
	if st.pending == "full" then
		table.insert(out, { text = "Checking with omp", short = "Checking", busy = true,
			title = if st.provisional == "cache" then "These rows are from the last check. Kit is checking with omp again."
				elseif st.provisional == "paint" then "These rows are estimates. Kit is checking with omp."
				else "Kit is checking with omp." })
	end
	return out
end

-- The Mac: each state is one chip on a line of its own over the table, so a
-- long state never runs under the sphere headings; short of room the line
-- cuts a chip's words, and the chip stays its button (its label names the
-- verb). The check that runs is a spinner beside the reviews
-- in the headings row instead: the table does not move each time a check
-- starts and ends.
local function status_chips(st)
	local line, busy = {}, nil
	for i, s in status(st) do
		if s.bad then continue end
		if s.busy then
			busy = U.el("span", { key = "status-" .. i, class = "kit-tag kit-est is-busy", title = s.title,
				attrs = { role = "status", ["aria-label"] = s.text } }, { U.wait_spinner(s.text) })
			continue
		end
		local label = if st.wide then s.text else s.short or s.text
		if s.joined and s.label then label = label .. " · " .. s.label end
		local kids = { U.text("kit-est-t", label, "t") }
		-- A control stays a button while it waits, so its box does not change.
		table.insert(line, U.el(if s.label then "button" else "span", { key = "status-" .. i, class = "kit-tag kit-est" .. (if s.label and not s.act then " is-off" else ""),
			title = s.title .. (s.more or ""),
			attrs = { ["aria-label"] = s.label or s.text }, actions = if s.act then { click = s.act } else nil }, kids))
	end
	return line, busy
end

-- A row with words: a failed check on every width (`bad`), and the phone's
-- other states (`good`), which lead its list and scroll away with it.
local function status_rows(st, good)
	local out = {}
	for i, s in status(st) do
		if (s.bad == true) == good then continue end
		table.insert(out, U.div("kit-status" .. (if s.bad then " is-bad" else ""), nodes(
			if s.bad then U.icon("x-circle") else nil,
			U.el("span", { key = "t", class = "kit-status-t", title = s.title, text = if s.bad then s.text .. ": " .. s.title else s.text }),
			if s.label then button("act", s.label, s.act) else nil,
			if s.busy then U.wait_spinner(s.label or s.text) else nil
		), "status-" .. i))
	end
	return out
end

local function legend_row(key, mark, text)
	return U.div("kit-lg", { U.el("span", { key = "m", class = "kit-lg-m" }, { mark }), U.text("kit-lg-t", text, "t") }, key)
end

local function hint_body(st)
	local legend = {
		legend_row("own", U.el("span", { class = "kit-dot is-own" }), "The sphere's own bundle"),
		legend_row("also", U.el("span", { class = "kit-dot is-own is-also" }), "A bundle from Also use"),
		legend_row("on", U.el("span", { class = "kit-dot" }), "Gets the item"),
		legend_row("ns", U.el("span", { class = "kit-half" }), "Gets it under a namespace"),
		legend_row("deny", U.icon(STATE_ICONS.deny), "Denied by a list"),
		legend_row("locked", U.icon(STATE_ICONS.restricted), "Not allowed by a restricted list"),
		legend_row("off", U.icon(STATE_ICONS.off), "Off in its file"),
		legend_row("dash", U.el("span", { class = "kit-dash", text = "–" }), "Unknown: the heading says why"),
		legend_row("new", U.icon("flame"), "New learned skill"),
	}
	-- The marks a phone draws: on its chips and in Who gets it.
	local chips = {
		legend_row("on", U.icon("check"), "Gets the item"),
		legend_row("ns", U.el("span", { class = "kit-half" }), "Gets it under a namespace"),
		legend_row("deny", U.icon(STATE_ICONS.deny), "Denied by a list"),
		legend_row("locked", U.icon(STATE_ICONS.restricted), "Not allowed by a restricted list"),
		legend_row("off", U.icon(STATE_ICONS.off), "Off in its file"),
		legend_row("none", U.icon("circle-dashed"), "Does not get it"),
		legend_row("give", U.icon("plus"), "Does not get it; a tap gives it"),
		legend_row("unknown", U.icon("help"), "Unknown"),
		legend_row("fault", U.icon("warn"), "Fault"),
		-- A phone's chip has the flame without its word.
		legend_row("new", U.icon("flame"), "New learned skill"),
	}
	-- The hint explains what the marks mean. A sphere's numbers live in Spheres.
	return { U.text("kit-ro", INFO, "intro"), U.text("kit-strong", "Legend", "legend-title"), U.div("kit-lgs is-dk", legend, "legend"), U.div("kit-lgs is-ph", chips, "legend-ph") }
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
	return U.div("kit-row2 kit-based-on", nodes(
		U.text("kit-o", state, "template"),
		if not st.model.managed_on then U.div("kit-acts", nodes(
			if parent then button("relink", "Use " .. parent, if ready then "kit-w-relink=" .. col.name .. ":" .. parent else nil) else nil,
			button("break", "Break link", if ready then "kit-w-break-link=" .. col.name else nil)
		), "actions") else nil
	), "based-on")
end

-- The chips' selection has the phone's foot (`chip_bar`).
local function chipbar_shows(st)
	local write = st.write
	return st.model ~= nil and not st.model.managed_on and not st.selected and selecting(st)
		and not (write.form or write.request or st.write_busy or write.error or st.recover_id or st.recovery)
end

-- The items that put a sphere over its start budget (`heavy`, from the scan) and that Kit lists. Counts live
-- in Spheres (decision 30); these items are the one exception.
local function heavy_items(st, sphere)
	local n = st.model.cost_warnings[sphere]
	local out = {}
	for _, ref in (n and n.heavy) or {} do
		local item = Write.item(st, Model.key(ref))
		if item then table.insert(out, { item = item, tokens = ref.tokens }) end
	end
	return out
end

-- The phone's sphere row: the sphere in view, whose name opens the list of
-- spheres (with their numbers); a narrow Mac pane adds the reviews. The
-- space between says only "Unknown" when Kit could not check the sphere.
-- Nothing while the chips' selection has the foot.
-- What a sphere over its start budget says on its name, or nil. A Mac table marks its heading where the
-- pane of all spheres is hidden (kit.css); the phone and the one-sphere list mark the sphere's name.
local function over_budget(st, name)
	local n = st.model.cost_warnings[name]
	return n and " · High context cost, " .. tokens(n.startTokens) .. " / " .. (n.startBudget / 1000) .. "k budget"
end

sphere_row = function(st, class)
	local col = st.model.columns[st.column]
	if not col or chipbar_shows(st) then return nil end
	local over = over_budget(st, col.name)
	local label = col.name .. ": all spheres" .. (over or "")
	local kids = nodes(
		U.el("button", { key = "sphere", class = "kit-sp", title = label, attrs = { ["aria-label"] = label },
			actions = { click = "kit-cost=pick" } }, nodes(U.text("kit-sp-l", col.name, "name"),
				if over then U.el("span", { key = "warn", class = "kit-sp-w" }, { U.icon("warn") }) else nil, U.icon("chev"))),
		U.el("span", { key = "state", text = if col.checked then "" else "Unknown", title = col.reason, class = "kit-ph-n" }))
	for _, badge in review_badges(st) do table.insert(kids, badge) end
	-- A narrow Mac pane has neither the phone's Needs you nor the sphere's pane: its way to what is over the budget.
	-- Its number is what the sheet lists: none when Kit lists the heavy item by another link.
	if over then
		local heavy = #heavy_items(st, col.name)
		local title = if heavy > 0 then U.plural(heavy, "item", "items") .. " over budget in " .. col.name
			else col.name .. " is over its start budget"
		table.insert(kids, U.el("button", { key = "budget", class = "kit-rc kit-ch-dk is-budget", title = title,
			attrs = { ["aria-label"] = title }, actions = { click = "kit-budget" } }, nodes(U.icon("warn"),
				if heavy > 0 then U.text("kit-rc-n", tostring(heavy), "n") else nil)))
	end
	-- The Undo line folded into this button (V.footer): Recent changes holds that change's Undo first.
	if st.undo_folded and not st.model.managed_on and (st.undo or st.local_undo) then
		table.insert(kids, button("history", "Recent changes", "kit-w-history", "kit-rc kit-hist kit-touch", "history"))
	end
	if not st.model.managed_on and not st.write.parked and (not st.review or #st.visible > 1)
		and not st.selected and not selecting(st) then
		-- Under a draft that runs, Select does nothing (kit_state).
		table.insert(kids, dimmed(button("select", "Select", "kit-chip-select", "kit-select"),
			st.write_busy and st.write.request ~= nil))
	end
	return U.div("kit-srow kit-only-ph" .. (class or ""), kids, "srow")
end

local function headings(st, cols, busy)
	local heads = {}
	for _, c in cols do
		local on = st.only and c.index == st.column
		-- A heading names the sphere. Its numbers live in Spheres; only a state shows here. A column
		-- that Kit could not check says its one cause here, and its cells a dash.
		local state = if not c.checked then
				if c.reason and c.reason:find("Varies by project", 1, true) then "No folder" else "Unknown"
			elseif not c.own then "No own bundle" else nil
		local label = c.name .. (if state then " · " .. state else "")
		local over = over_budget(st, c.name)
		table.insert(heads, U.el("button", { key = "c" .. c.index, class = "kit-sh" .. (if on then " is-on" else ""),
			title = (c.reason or label) .. (over or ""),
			attrs = { ["aria-pressed"] = tostring(on), ["aria-label"] = label .. (over or "") }, actions = { click = "kit-column=" .. c.index },
		}, nodes(
			if over then U.el("span", { key = "warn", class = "kit-sh-w" }, { U.icon("warn") }) else nil,
			U.text("kit-sh-t", c.name, "name"),
			if state then U.text("kit-sh-n", state, "state") else nil,
			-- The target of `change_column`'s reveal: it reaches past the fixed names (kit.css).
			if c.index == st.column then U.el("span", { key = "reach", class = "kit-reach" }) else nil
		)))
	end
	local left = reviews(st, not st.wide)
	if busy then table.insert(left, busy) end
	return U.div("kit-r kit-mx-h", { U.div("kit-n", left, "n"), U.div("kit-cells", heads, "cells") }, "headings")
end

local function mark(cell)
	if cell.tone == "open" then return U.el("span", { key = "m", class = "kit-dot" }) end
	if cell.tone == "namespace" then return U.el("span", { key = "m", class = "kit-half" }) end
	local icon = state_icon(cell)
	if icon then return U.icon(icon) end
	if worded(cell) then return U.text("kit-unknown", if cell.label == "Varies by project" then "Varies" else cell.label, "state") end
	return nil
end

-- A cell's state in words, for a screen reader.
local function said_words(cell)
	if cell.loaded_as then return "loads as " .. cell.loaded_as
	elseif cell.tone == "open" then return "loads"
	elseif cell.tone == "deny" then return if cell.list then "denied by list " .. cell.list else "denied"
	elseif cell.tone == "restricted" then return if cell.list then "not allowed by list " .. cell.list else "not allowed"
	elseif cell.tone == "off" and cell.file then return "off in its file"
	elseif cell.tone == "absent" then return "does not load" end
	return string.lower(cell.label)
end

-- What a press on the cell or chip does now (kit_write `kit-w-cell-quick`, `give`); with `phone`, on the
-- phone's cell, which opens the choices.
local function press_words(st, item, col, give, phone)
	local request = st.write.request
	if give then
		return if (not request or Write.queues(st)) and Write.quick_result(st, item, col) then "Press to give"
			else "Press for choices"
	end
	if phone then return "Press for choices" end
	-- While Kit writes, a click waits its turn and still does what it names (`Write.queues`).
	if request and not Write.queues(st) then
		local same = (request.op == "deny" or request.op == "lift" or request.op == "allow") and request.path == item.path
			and request.name == item.name and request.kind == item.kind and request.spheres and request.spheres[1] == col.name
		return if same then "Press to take the draft back" else "Press for choices"
	end
	local after = Write.quick_result(st, item, col)
	return if after == "deny" then "Press to deny" elseif after == "open" then "Press to allow" else "Press for choices"
end

-- What a press does on a cell or chip that already shows a change: one that waits its turn is taken back.
local function waiting_words(st, item, col)
	local _, queued = Write.pending_cell(st, item, col)
	return if queued then ". Press to take it back" else ""
end

-- A Mac cell, or with `phone` the phone's one cell for the sphere in view,
-- which the row draws beside the Mac's cells (kit.css shows one of them).
-- `bare`: a Mac cell without its mark, where the row says the state once.
local function cell_node(st, item, col, phone, bare)
	local cell = Model.cell(item, col)
	local source = st.sources.by_bundle[item.group.path]
	local class = if phone then "kit-st kit-only-ph" else "kit-c" .. (if st.only and col.index == st.column then " is-col" else "")
	local key = if phone then "ph" else "c" .. col.index
	if source then
		local clash = SourceView.clashes(source, item.name, col.name, true)
		if clash[1] then return U.div(class .. " ks-clash-cell", clash, key) end
	end
	-- An empty cell has nothing to turn off: its tap gives the item to the sphere (kit_write `give`).
	-- A phone's tap opens the choices; a Mac's click drafts at once (kit_state).
	local takes, give = Write.cell_takes(st, item, col)
	local action = if takes
		then (if phone then "kit-w-cell-pick=" else "kit-w-cell-row=") .. st.stamp .. ":" .. item.index .. ":" .. col.index else nil
	local staged, pending = Writes.deny_mark(st, item, col)
	local tone = " is-" .. (TONES[cell.tone] or cell.tone)
	local title = col.name .. ": " .. (cell.reason or cell.label)
	local said = said_words(cell)
	local kids
	if pending then
		-- The click's result, breathing until the scan after the change shows it (C11).
		local open = staged == "open"
		class ..= " is-pending"
		tone = if open then " is-on" else " is-off"
		title = col.name .. (if open then ": gets it" else ": Denied")
		said = if open then "loads after this change" else "denied after this change"
		local glyph = if open then U.el("span", { key = "m", class = "kit-dot" }) else U.icon(STATE_ICONS.deny)
		kids = if phone then nodes(glyph, if open then nil else U.text("kit-st-t", "Denied", "state")) else { glyph }
	elseif staged then
		class ..= if staged == "open" then " is-gain" else " is-lose"
		title = col.name .. (if staged == "open" then " gets it after Apply" else " loses it after Apply")
		said = if staged == "open" then "loads after Apply" else "does not load after Apply"
		kids = { U.icon(if staged == "open" then "plus" else "minus") }
	elseif phone then
		-- A plain "gets it" has no mark, and a row the sphere does not get stays
		-- in its bundle, dim (kit.css), and says so. A fault can keep an item
		-- in the sphere's list that omp does not load: that row has its words.
		-- Every sphere gets a new learned skill, so that review marks only a sphere that does not. A
		-- fault's row says its reason and its bundle (`kit-rw`).
		if cell.tone == "open" or st.review == "fault" then return nil end
		if cell.tone == "absent" then
			if st.review then return nil end
			if not Model.attached_fault(st.model, item, col) then
				return U.el("span", { key = key, class = class .. tone, title = col.name .. " does not get it" },
					{ U.text("kit-st-t", "Does not get", "state") })
			end
			said, title = "not loaded", col.name .. ": " .. cell.reason
		end
		-- The Mac's marks, and words for the state.
		-- A review covers the whole kit, so its rows keep only the mark.
		kids = nodes(mark(cell), if worded(cell) or st.review then nil
			elseif cell.tone == "absent" then U.text("kit-st-t", "Not loaded", "state")
			else U.text("kit-st-t", cell.label .. (if cell.list then " · " .. cell.list else ""), "state"))
	elseif give then
		-- The plus shows on hover: the click gives the item (kit.css).
		class ..= " is-give"
		kids = { U.icon("plus") }
		title, said = "Give to " .. col.name, "does not load"
	elseif bare then
		kids = nil
	elseif not col.checked and cell.tone == "unknown" then
		-- The column's heading says why.
		kids = { U.text("kit-dash", "–", "state") }
	else
		kids = nodes(mark(cell))
	end
	-- "code-review in clients: loads. Press to deny"
	local label = item.name .. " in " .. col.name .. ": " .. said
		.. (if not action then "" elseif not pending then ". " .. press_words(st, item, col, give, phone)
			elseif phone then "" else waiting_words(st, item, col))
	-- A phone's tap opens choices, which Kit drops while it writes: the cell draws as off.
	local off = phone and action ~= nil and not pending and st.write_busy == true
	if off then class ..= " is-wait" end
	return U.el(if action then "button" else "span", { key = key, class = class .. tone, title = title,
		attrs = { ["aria-label"] = label, ["aria-disabled"] = if off then "true" else nil },
		actions = if action then { click = action } else nil,
	}, kids)
end

local function cells(st, cols, draw)
	local kids = {}
	for i, col in cols do
		local kid = if draw then draw(col) else nil
		table.insert(kids, U.el("span", { key = "c" .. i, class = "kit-c" .. (if st.only and col.index == st.column then " is-col" else "") }, nodes(kid)))
	end
	return U.div("kit-cells", kids, "cells")
end

-- An MCP server's secret references: one quiet word, the worst state of its fields.
local function secret_state(st, item)
	local entry = Write.secret_item(st, item)
	if not entry then return nil end
	return U.el("span", { key = "secret", class = "kit-o", title = Write.SECRET_REASONS[entry.reason] or Write.SECRET_STATES[entry.state],
		text = Write.SECRET_STATES[entry.state] })
end

-- The state that a whole row shares: every sphere that Kit checked says the
-- same closed state for the same reason, and no cell holds a draft or a clash.
-- The row then says it once across its cells, which stay for their clicks and
-- the column's band. A column that Kit could not check says so in its heading.
local ROW_TONES = { unknown = true, lost = true, off = true, deny = true, restricted = true }
local function row_word(st, item, cols)
	local first, count = nil, 0
	for _, c in cols do
		if Writes.deny_mark(st, item, c) then return nil end
		if not c.checked then continue end
		local cell = Model.cell(item, c)
		if not ROW_TONES[cell.tone] or (first and (cell.label ~= first.label or cell.reason ~= first.reason)) then return nil end
		first, count = first or cell, count + 1
	end
	if count < 2 then return nil end
	local source = st.sources.by_bundle[item.group.path]
	if source then
		for _, c in cols do
			if SourceView.clashes(source, item.name, c.name, true)[1] then return nil end
		end
	end
	return first
end

-- The verb that a new skill's suggestion offers: a move to the sphere where omp learned it, with its name.
local function suggested_move(st, item, make)
	for _, index in item.proactive or {} do
		local n = st.model.row_notices[index]
		if n.kind == "learned-skill" and n.sphere then
			return make("suggested", "Move to " .. n.sphere,
				if Kit.can_propose(st) then "kit-proactive=" .. st.stamp .. ":" .. index else nil)
		end
	end
	return nil
end

-- A verb in a phone's row: short words in view, the full ones in its label.
local function row_verb(key, label, act, class)
	local node = button(key, label, act, class)
	local short = if key == "move" then "Move…" elseif label == "Keep in Learned" then "Keep"
		elseif key == "suggested" then "To " .. label:sub(#"Move to " + 1) else (label:gsub("^(Open line) %d+$", "%1"))
	node.c = { U.text("ar-btn-l", short) }
	return node
end

-- A phone's row in a review holds the two usual verbs: the one that leads the Mac's lines (a notice's
-- `fault`, `phone_fault`, or `review_line`), then Keep or Dismiss. The row's hold menu and details have the
-- others. While the reader selects, the whole row is the pick's target and the bar has the verbs (`chip_bar`).
local function phone_verbs(st, item, fault)
	if not st.review then return nil end
	local value = st.stamp .. ":" .. item.index
	if selecting(st) and not st.model.managed_on then
		local on = picked(st, item)
		return dimmed(U.el("button", { key = "cover", class = "kit-rp kit-ch-ph", attrs = { ["aria-label"] = (if on then "Unpick " else "Pick ") .. item.name,
			["aria-pressed"] = tostring(on) }, actions = { click = "kit-chip-pick=" .. value } }), st.write_busy)
	end
	local lead = if fault and fault.key then row_verb("notice", fault.label, fault.act)
		else (st.review == "new" and not st.model.managed_on and suggested_move(st, item, row_verb))
			or Writes.verbs(st, item, row_verb, true, true)[1]
	local seen = Model.can_leave(st, item)
	return U.div("kit-ra kit-ch-ph", nodes(lead,
		if seen then row_verb("seen", if fault then "Dismiss" else "Keep in Learned", "kit-seen=" .. value, "kit-quiet") else nil), "verbs")
end

-- A row: its name, the phone's cell for the sphere in view, then the Mac's
-- cells. `is-out`: the sphere in view does not get it (a phone dims it);
-- `is-dim`: the same while the Mac shows that one sphere. A Shelf row has no
-- marks: its heading says No sphere for every column. `fault`: in the faults list, what the phone's row says
-- and does (`phone_fault`).
local function row(st, item, cols, fault)
	local value = st.stamp .. ":" .. item.index
	-- A phone draws its items as chips (outside a review), so the row is the Mac's.
	local chips = not st.review
	local kids = nodes(Writes.pick(st, item, ICONS[item.kind] or "file"), U.text("kit-nm", item.name, "name"),
		-- In the faults list a phone sets the bundle on a line under the name, after the reason (kit.css).
		if fault then U.div("kit-rw", { U.text("kit-rw-t kit-ch-ph", fault.reason, "t"), U.text("kit-o kit-bl", item.group.label, "bundle") }, "reason")
			elseif st.by_kind and not st.review then U.text("kit-o kit-bl", item.group.label, "bundle") else nil,
		-- A phone's row keeps the mark alone, so the name has the width (kit.css).
		if st.review ~= "new" and Model.is_new(st, item) then U.el("span", { key = "new", class = "kit-tag is-new",
			title = "New learned skill", attrs = { ["aria-label"] = "New learned skill" } }, { U.icon("flame"), U.text("kit-new-t", "New", "t") }) else nil,
		if item.notice and st.review ~= "fault" then U.el("span", { class = "kit-tag is-bad", key = "warning", title = item.notice }, { U.icon("warn") }) else nil,
		secret_state(st, item),
		Writes.mark(st, item))
	local col = st.model.columns[st.column]
	local shelf = item.group.kind == "shelf"
	local word = if shelf then nil else row_word(st, item, cols)
	local entries = {}
	for _, c in cols do table.insert(entries, cell_node(st, item, c, false, shelf or word ~= nil)) end
	if word then
		local text = if word.label == "Unknown" and word.reason then "Unknown · " .. word.reason
			elseif word.list then word.label .. " · " .. word.list else word.label
		local icon = state_icon(word)
		table.insert(entries, U.el("span", { key = "span", class = "kit-span is-row", title = word.reason or word.label },
			nodes(if icon then U.icon(icon) else nil, U.text("kit-unknown", text, "t"))))
	end
	local out = not st.review and col and Model.cell(item, col).tone == "absent"
	local cur = st.cursor_key == item.key
	local taken = Write.pending_item(st, item) ~= nil
	-- The keyboard's row holds the target of the cursor's reveal: it reaches past the fixed headings (kit.css).
	if cur then table.insert(kids, U.el("span", { key = "reach", class = "kit-reach" })) end
	local name = item.name .. (if Model.is_new(st, item) then ", new learned skill" else "")
		.. (if fault then ", " .. fault.reason elseif item.notice then ", fault" else "")
	-- A phone's row in a review has the hold menu of the chips (a Mac draws no hold menu), after the fault's
	-- verbs that the row has no room for.
	local hold = if st.review and col and not st.model.managed_on and not selecting(st) and not st.write.parked
		then hold_rows(st, item, col, Model.cell(item, col), value) else nil
	if hold and fault and fault.key then
		local fix_label, fix = Writes.fix(st, item)
		if fix and fix ~= fault.act then table.insert(hold, 1, { id = fix, label = fix_label, icon = "pen" }) end
		for i, verb in fault.more or {} do
			if verb.act then table.insert(hold, i, { id = verb.act, label = verb.label, icon = verb.icon or "x" }) end
		end
	end
	return U.div("kit-r" .. (if cur then " is-cur" else "") .. (if st.selected == item.key then " is-sel" else "")
		.. (if out then " is-out" .. (if st.only then " is-dim" else "") elseif shelf then " is-dim" else "") .. (if chips then " kit-ch-dk" else ""), nodes(
		U.el("div", { class = "kit-n" .. (if taken then " is-pending" else ""), key = "n", title = item.name,
			attrs = { role = "button", ["aria-label"] = name },
			actions = { click = "kit-row=" .. value, hold = hold } }, kids),
		if col then cell_node(st, item, col, true) else nil,
		U.div("kit-cells", entries, "cells"),
		phone_verbs(st, item, fault)
	), "r" .. item.index)
end

-- The fold and the project action are separate controls. A missing folder keeps only Stop using.
local function bundle_action(st, bundle, writable)
	-- A scan after Apply can switch the same row from Use to Stop using.
	if not writable or not st.full_at or bundle.kind ~= "sphere" or bundle.managedSource or st.sources.by_bundle[bundle.path] then return nil end
	local attach = Write.can_attach(bundle)
	if not attach and not bundle.projects then return nil end
	local label = if attach then "Use in project…" else "Stop using…"
	local title = label .. " · " .. Write.assignment_label(st, bundle.path)
	local act = "kit-w-bundle-projects=" .. bundle.path
	local node = button("projects", label, act, "ks-update kit-bundle-projects")
	table.insert(node.c, 1, U.icon("folder"))
	table.insert(node.c, U.text("kit-project-short", if attach then "Use…" else "Stop using…", "short"))
	node.p.title, node.p.attrs["aria-label"] = title, title
	local menu = { { id = "kit-chip-hold=" .. act, label = label, icon = "folder" } }
	return node, menu
end

local function group_head(st, group, index, cols, writable)
	local source, model = group.source, st.model
	local kind = source.kind
	local folded = Kit.folded(st, source)
	local col = model.columns[st.column]
	local full = kind and kind ~= "rest" and kind ~= "outside" and kind ~= "review" and source.path
	-- No absolute path in a head: the bundle's name stands for it, and the tip keeps it.
	local path = full and Model.short(full, model.home)
	local shown_path = full and kind ~= "spheres" and Model.home_path(full, model.home)
	local span = SPANS[kind]
	local label = span or (if col and col.own == source then "Own bundle" elseif col and path and col.bundles_by_path[path] then "Also use" else nil)
	local git = st.sources.by_bundle[source.path]
	local fold = "kit-fold-group=" .. index
	local attrs = { role = "button", ["aria-label"] = source.label, ["aria-expanded"] = tostring(not folded) }
	local icon = if kind == "review" then (if st.review == "fault" then "warn" else "flame")
		elseif kind ~= "rest" then GROUP_ICONS[kind] or KIND_ICONS[source.label] or "box" else nil
	local source_nodes = if git then nodes(
		button("fold", if folded then "Expand bundle" else "Fold bundle", fold, "ks-fold", if folded then "chev-r" else "chev"),
		SourceView.head(git), SourceView.update(git)) else nil
	-- The Mac shows a bundle's path and marks each sphere's own bundle in its
	-- cells; a phone shows the reach of the sphere in view instead (kit.css).
	local head = nodes(if kind == "review" then nil else U.icon(if folded then "chev-r" else "chev"),
		if icon then U.icon(icon) else nil,
		U.text("kit-g-t", source.label, "t"),
		if shown_path then U.text("kit-g-p" .. (if kind == "learned" then " is-keep" else ""), shown_path, "p") else nil,
		if label and not span then U.text("kit-g-w kit-only-ph", label, "reach") else nil,
		if not kind or kind == "rest" or kind == "review" then U.text("kit-g-w", tostring(#group.rows), "n")
			elseif #group.rows == 0 and not source.other then U.text("kit-g-w", if source.exists == false then "Missing" else "Empty", "empty") else nil)
	local right = cells(st, cols, if span then nil else function(c)
		if c.own == source then return U.el("span", { class = "kit-dot is-own", title = c.name .. ": own bundle" }) end
		if path and c.bundles_by_path[path] then return U.el("span", { class = "kit-dot is-own is-also", title = c.name .. ": Also use" }) end
		return nil
	end)
	if span then table.insert(right.c, U.text("kit-span" .. (if kind == "shelf" then " is-none" else ""), span, "span")) end
	local projects, menu = bundle_action(st, source, writable)
	if projects then
		local caption = U.el("div", { key = "fold", class = "kit-bundle-fold", title = path, attrs = attrs,
			actions = { click = fold, hold = menu, menu = menu } }, head)
		return U.div("kit-r kit-g", { U.div("kit-n", { caption, projects }, "n"), right }, "head")
	end
	local name = if source_nodes then U.div("kit-n ks-bundle", source_nodes, "n")
		elseif kind == "review" then U.div("kit-n", head, "n")
		else U.el("div", { key = "n", class = "kit-n", title = path or nil, attrs = attrs, actions = { click = fold } }, head)
	-- The phone names its review in review_head, with the × that leaves it.
	return U.div("kit-r kit-g" .. (if kind == "review" then " is-flat kit-ch-dk" else ""), nodes(name, right), "head")
end

local function auxiliary_row(st, cols, key, class, kids)
	return U.div("kit-r " .. class, { U.div("kit-n", kids, "n"), cells(st, cols) }, key)
end


local BROKEN = { ["front-matter"] = "Missing or invalid front matter", ["blank-description"] = "Blank description" }

-- `line`: on a phone a notice under an item is one control, its words under
-- the item's name and its verb at the end. ⓘ explains nothing there, so only
-- a tone has a mark. `more`: the notice's other verbs ({ label, act, icon }),
-- buttons after the Mac's verb and the phone line's hold menu.
local function notice_line(key, title, detail, icon, label, act, line, more)
	if line then
		-- The line is one button: its name holds the notice's words, then the verb.
		local name = title .. (if detail then " · " .. detail else "") .. (if label then ": " .. label else "")
		local hold
		for _, verb in more or {} do
			if verb.act then
				hold = hold or { { id = act, label = label, icon = "chev-r" } }
				table.insert(hold, { id = verb.act, label = verb.label, icon = verb.icon or "x", danger = verb.danger })
			end
		end
		return U.el("div", { key = key, class = "kit-nt ks-notice kit-proactive is-line kit-only-ph" .. (if icon == "x-circle" then " is-error" elseif icon == "info" then " is-info" else ""),
			attrs = if act then { role = "button", ["aria-label"] = name } else nil,
			actions = if act then { click = act, hold = hold } else nil }, nodes(
			U.el("span", { key = "mark", class = "kit-nt-i" }, if icon == "info" then {} else { U.icon(icon) }),
			U.div("kit-proactive-copy", nodes(U.text("kit-nt-t", title, "title"),
				if detail then U.text("kit-o", detail, "detail") else nil), "copy"),
			if label then U.el("span", { key = "action", class = "kit-nt-go" .. (if act then "" else " is-off"), title = label },
				{ U.text("", label, "label"), U.icon("chev-r") }) else nil))
	end
	local verbs = { if label then button("action", label, act, "kit-link") else nil }
	for i, verb in more or {} do table.insert(verbs, button("more" .. i, verb.label, verb.act, "kit-link kit-quiet")) end
	return U.div("kit-nt ks-notice kit-proactive" .. (if icon == "info" then " is-info" elseif icon == "x-circle" then " is-error" else ""), nodes(U.icon(icon),
		U.div("kit-proactive-copy", nodes(U.text("kit-nt-t", title, "title"),
			if detail then U.text("kit-o", detail, "detail") else nil), "copy"),
		if #verbs > 1 then U.div("kit-nt-acts", verbs, "acts") else verbs[1]), key)
end

-- A notice under an item or a bundle head: the Mac's line with its button,
-- and the phone's one control (`kit-nt-pair` lays out as its two children).
-- `mac_only`: the phone's list shows this notice elsewhere, or not in the sphere in view.
local function notice_pair(key, title, detail, icon, label, act, more, mac_only)
	local mac = notice_line("dk", title, detail, icon, label, act, nil, more)
	mac.p.class ..= " kit-only-dk"
	return U.div("kit-nt-pair", { mac, if mac_only then nil else notice_line("ph", title, detail, icon, label, act, true, more) }, key)
end

-- The parts of a notice under an item: its key, words, mark, verb and act, then its other verbs (`more`).
-- A notice that fixes in Kit leads with that fix: Fix puts the caret in a blank description; a possible
-- secret opens its file at its line, and Not a secret sets it aside (Undo in the foot).
local function row_notice_parts(st, index, item)
	local n = st.model.row_notices[index]
	local kind = n.kind
	if n.left then return nil end
	if st.review == "fault" and kind == "learned-skill" then return nil end
	if kind == "unused-skill" and not Kit.unused_target(st, n) then return nil end
	-- Another host manages this Kit: a suggestion to move or deny is a change only that host makes.
	if (kind == "learned-skill" or kind == "unused-skill") and st.model.managed_on then return nil end
	-- In the review of new skills the suggestion is the row's first verb (review_line).
	if st.review == "new" and kind == "learned-skill" then return nil end
	local title, detail, icon
	if kind == "broken-skill" then
		title, detail, icon = "Broken skill", BROKEN[n.category] or "Check the front matter", "warn"
	elseif kind == "rule-secret" then
		title, detail, icon = "Possible secret", n.line and ("Line " .. tostring(n.line)), "warn"
	elseif kind == "mcp-start-failure" then
		title, icon = "MCP server failed to start", "x-circle"
	else
		title, icon = n.message, "info"
	end
	local changes = kind == "learned-skill" or kind == "unused-skill"
	local ready = not changes or Kit.can_propose(st)
	local key = "proactive-" .. index
	if kind == "broken-skill" and n.category == "blank-description" and item and Write.can_edit(item) and not st.model.managed_on then
		return key, title, detail, icon, "Fix", if Write.takes(st) then "kit-w-row-fix=" .. st.stamp .. ":" .. item.index else nil
	end
	if kind == "rule-secret" and n.line and item then
		local more = if st.model.managed_on then nil
			else { { label = "Not a secret", act = "kit-secret-no=" .. st.stamp .. ":" .. item.index .. ":" .. index, icon = "x" } }
		return key, title, detail, icon, "Open line " .. tostring(n.line), "kit-proactive-line=" .. st.stamp .. ":" .. index, more
	end
	-- The control names its result (PRODUCT.md, What to show, 6).
	local label = if kind == "unused-skill" then "Deny in " .. n.sphere
		elseif kind == "learned-skill" and n.sphere then "Move to " .. n.sphere else n.action.label
	return key, title, detail, icon, label, if ready then "kit-proactive=" .. st.stamp .. ":" .. index else nil
end

-- Why a fault is in the review, when no notice of its own says it. A loss names the item that took the name,
-- not its path (the details keep the path).
local function fault_reason(st, item)
	return U.sentence(Model.tilde(item.notice, st.model.home) or (if item.disabled then "Off in its file"
		elseif item.fault_label == "Lost" then Model.lost_to(st.model, item, item.fault) else item.fault or item.fault_label or "Review"))
end

-- What a phone's row in the faults list says and does: the item's first notice (`key`, whose own line the
-- phone then leaves out) with its verbs, else the item's state, whose verbs `Writes.verbs` has.
local function phone_fault(st, item)
	for _, index in item.proactive or {} do
		local kind = st.model.row_notices[index].kind
		if kind == "learned-skill" or kind == "unused-skill" then continue end
		local key, title, detail, _, label, act, more = row_notice_parts(st, index, item)
		if key then
			return { key = key, label = label, act = act, more = more,
				reason = if kind == "broken-skill" then detail else title .. (if detail then " · " .. detail else "") }
		end
	end
	return { reason = fault_reason(st, item) }
end

-- A phone's item is a chip in a paragraph under its
-- kind's heading. A chip has one tone and at most one mark: picked, a staged
-- change, a move, a fault, a new skill, or how the sphere in view closes it.
-- Only the phone's window draws chips (`kit-ch-ph`, kit.css `@media`): a narrow
-- Mac pane keeps its rows (`kit-ch-dk`), which hold the keyboard's cursor.
local CHIP_KINDS = { "skill", "rule", "mcp", "agent", "command", "extension" }

-- The other items of the same kind and name that the sphere also loads: the
-- agent sees two items that read the same.
local function twins(item, col)
	local out = {}
	local tone = Model.cell(item, col).tone
	if tone ~= "open" and tone ~= "namespace" then return out end
	for _, twin in item.same_name do
		local other = if twin ~= item then Model.cell(twin, col).tone else nil
		if other == "open" or other == "namespace" then table.insert(out, twin) end
	end
	return out
end

-- What the sphere in view does with the item, and why when it does not get it.
local function where_state(st, item, col, cell)
	if cell.tone == "absent" then
		if Model.attached(st.model, item, col) then return col.name .. " does not get it" end
		return col.name .. " does not use " .. item.group.label
	elseif cell.loaded_as then return col.name .. " gets it as " .. cell.loaded_as
	elseif cell.tone == "open" then return col.name .. " gets it"
	elseif cell.tone == "deny" and cell.list then return "Denied in " .. col.name .. " · list " .. cell.list
	end
	return cell.label .. " in " .. col.name .. (if cell.reason then " · " .. cell.reason else "")
end

hold_rows = function(st, item, col, cell, value)
	local rows = {}
	local give, quick = 0, nil
	if col and cell and Write.left_out(item, col) then give, quick = Write.give_count(st, item, col) end
	if give > 0 then
		-- A sheet must open from the press itself, never from the queue after a write.
		if not st.write_busy or quick and Write.queues(st) then
			local cell_act = "kit-chip-cell=" .. value .. ":" .. col.index
			table.insert(rows, { id = if quick then cell_act else "kit-chip-hold=" .. cell_act,
				label = "Give to " .. col.name .. (if quick then "" else "…"), icon = "plus" })
		end
	elseif col and cell and Write.can_deny(item) and cell.tone ~= "absent" then
		-- The same test as kit_write's `kit-w-cell-quick`: only these apply at once; the rest open the choices.
		-- Allow opens the item in this sphere only: other spheres that deny the same list keep the deny.
		local deny = not cell.manual and cell.tone == "open"
		local allow = not cell.manual and cell.tone == "deny" and cell.list ~= nil
		-- A restricted list: Allow here writes the sphere's own allow (kit_write `kit-w-cell-allow`).
		local restricted = cell.tone == "restricted" and cell.list ~= nil
		-- Deny and Allow apply at once; Change… opens the choices, a sheet (kit_state `kit-chip-hold`).
		local cell_act = "kit-chip-cell=" .. value .. ":" .. col.index
		-- Kit drops Change… while it writes: the row waits for the next render.
		if deny or allow or restricted or not st.write_busy then
			table.insert(rows, { id = if restricted then "kit-chip-allow=" .. value .. ":" .. col.index
					elseif deny or allow then cell_act else "kit-chip-hold=" .. cell_act,
				label = (if deny then "Deny in " elseif allow or restricted then "Allow in " else "Change in ") .. col.name
					.. (if deny or allow or restricted then "" else "…"),
				icon = if deny then "slash-circle" elseif allow or restricted then "check" else "pen",
				detail = if allow or restricted then cell.list else nil })
		end
	end
	if #rows == 0 and col and give == 0 then
		table.insert(rows, { id = "kit-chip-hold=kit-row=" .. value, label = "Change in " .. col.name .. "…", icon = "pen",
			detail = if cell and cell.tone == "absent" then "Not loaded here" else "See item details" })
	end
	local reason = Write.handoff_reason(item)
	table.insert(rows, { id = "kit-chip-hold=kit-w-row-move=" .. value, label = "Move to…", icon = "arrow-right", detail = reason })
	if not st.write_busy then table.insert(rows, { id = "kit-chip-select=" .. value, label = "Select", icon = "check" }) end
	-- The native menu wraps the action before its detail. Move already gives the full reason.
	if item.owner and item.owner.link and reason then
		reason = reason:gsub("^Link to the (.+) repo$", "%1 repo")
		local cut = utf8.offset(reason, 13)
		if cut then reason = reason:sub(1, cut - 1) .. "…" end
	end
	table.insert(rows, { id = "kit-chip-hold=kit-w-row-delete=" .. value, label = Write.delete_label(item),
		icon = "trash", danger = true, detail = reason })
	return rows
end

local function chip(st, item, col, mixed)
	local cell = if col then Model.cell(item, col) else nil
	local on = picked(st, item)
	-- A pick that cannot move (`chip_extra`): its stop mark says so (the lock is a restricted list's),
	-- and its label says why.
	local blocked = on and st.chip_extra ~= nil and table.find(st.chip_extra, item.key) ~= nil
	local staged, pending
	if col then staged, pending = Writes.deny_mark(st, item, col) end
	local out = cell and not pending and Model.out(st.model, item, col)
	local closed = cell and not out and (if pending then staged == "deny" else cell.tone ~= "open" and cell.tone ~= "namespace")
	-- A namespace is not a fault: the item loads, under another name. A fault dismissed in the review has no ring.
	local fault = (item.notice ~= nil or item.proactive_fault == true or (cell and cell.fault == true)) and Model.is_fault(st, item)
	local twin = col and #twins(item, col) > 0
	local new = Model.is_new(st, item)
	-- A Delete or a Move that Kit has taken (`Write.pending_item`): its mark breathes.
	local taken = Write.pending_item(st, item)
	-- A fault keeps its state's mark where it has one (off in file). A namesake needs no mark: its
	-- bundle's name tells the two apart.
	local glyph = if taken == "delete" then "trash" elseif taken == "move" or taken == "remove" then "arrow-right"
		elseif blocked then "circle-stop" elseif on then "check" elseif pending then (if staged == "deny" then STATE_ICONS.deny else nil)
		elseif staged == "open" then "plus" elseif staged then "minus"
		elseif Writes.mark(st, item) then "arrow-right" elseif fault then (cell and state_icon(cell)) or "warn"
		elseif new then "flame" elseif out then "circle-dashed" elseif closed then closed_icon(cell) else nil
	local class = "kit-chip-i" .. (if on then " is-on" else "") .. (if blocked then " is-blocked" else "")
		.. (if pending or taken then " is-pending" elseif staged then " is-staged" else "")
		.. (if fault then " is-fault" else "") .. (if new then " is-new" else "")
		.. (if out then " is-out" elseif closed then " is-off" else "")
	local state = if col then where_state(st, item, col, cell) else nil
	if pending then state = (if staged == "open" then "Allowing in " else "Denying in ") .. col.name
	elseif staged then state = state .. " · " .. (if staged == "open" then "gets it after Apply" else "loses it after Apply") end
	if state and twin then state ..= " · another item has this name" end
	if blocked then state = (if state then state .. " · " else "") .. "Cannot move: " .. (Write.handoff_reason(item) or "Kit cannot change it") end
	-- Grouped by kind, a kind's paragraph mixes bundles: the label names the
	-- bundle, and the chip does too when another bundle has the same name.
	local by_kind = st.by_kind or mixed
	local bundle = if by_kind and #item.same_name > 1 then item.group.label else nil
	local label = item.name .. (if by_kind then " · " .. item.group.label else "") .. (if state then " · " .. state else "")
		.. (if fault then " · Fault" .. (if item.notice then ": " .. item.notice else "") else "")
		.. (if new then " · New learned skill" else "")
	-- A Kit that another host manages picks nothing: a tap opens the item.
	local value = st.stamp .. ":" .. item.index
	local picking = not st.model.managed_on and selecting(st)
	local act = (if picking then "kit-chip-pick=" else "kit-row=") .. value
	local hold = if not picking and not st.model.managed_on and not st.write.parked then hold_rows(st, item, col, cell, value) else nil
	return dimmed(U.el("button", { key = "c" .. item.index, class = class, title = label,
		attrs = { ["aria-label"] = label, ["aria-pressed"] = if picking then tostring(on) else nil },
		actions = { click = act, hold = hold } },
		{ U.el("span", { key = "v", class = "kit-chip-v" }, nodes(if glyph then U.icon(glyph) else nil, U.text("kit-chip-t", item.name, "t"),
			-- Its own box: a long name gives way first, so the bundle stays readable.
			if bundle then U.text("kit-chip-b", "· " .. bundle, "b") else nil)) }), picking and st.write_busy)
end

-- A kind's heading and its paragraph of chips. The count leaves out the items
-- under "Not loaded"; the fold's chip ends the paragraph of the kind it cuts.
local function chip_section(st, group, pending, kind, col)
	local entry = pending.kinds[kind]
	local count = 0
	for _, item in group.rows do if item.kind == kind and not Model.out(st.model, item, col) then count += 1 end end
	local out = {}
	if not st.by_kind then
		table.insert(out, U.div("kit-ch-ph kit-kh", { U.text("kit-kh-t", Model.KINDS[kind] or kind, "t"),
			U.text("kit-kh-n", tostring(count), "n") }, "kh-" .. kind))
	end
	if pending.more and pending.more.kind == kind then table.insert(entry.chips, pending.more.node) end
	table.insert(out, U.div("kit-ch-ph kit-chp", entry.chips, "chp-" .. kind))
	return out
end

-- A stack suggestion: the package's skills for the projects of one sphere, under that sphere's own bundle.
-- Its verb uses them (Use in, from a source Kit has; Add source, from the public source Kit knows) or
-- shows them (Review skills); Not now sets it aside until the package's version changes. `phone`: the
-- phone's list names the sphere in view, so its line shows only there.
local function bundle_notices(st, path, shown, phone)
	local col = st.only and st.model.columns[st.column]
	local here = st.model.columns[st.column]
	local rows
	for _, index in st.model.stack_by_bundle[path] or {} do
		local notice = st.model.row_notices[index]
		if col and notice.sphere ~= col.name then continue end
		if phone and (not here or notice.sphere ~= here.name) then continue end
		if st.left[notice.left_key] then continue end
		-- Use in and a source review draft a change, which only the managing host makes.
		if st.model.managed_on and (notice.input or notice.existing_source) then continue end
		local key = notice.stack_key or (notice.existing_source and notice.existing_source .. "\0" .. notice.sphere)
		if key and shown[key] then continue end
		local title = notice.stack .. " skills"
		if key then shown[key] = true end
		if notice.stack_key then
			local count = st.model.stack_scopes[notice.stack_key]
			if count > 1 then title ..= " for " .. U.plural(count, "sphere", "spheres") end
		end
		rows = rows or {}
		local label = if notice.existing_source then "Use in " .. notice.sphere elseif notice.input then "Add source" else notice.action.label
		local later = { { label = "Not now", act = "kit-stack-later=" .. st.stamp .. ":" .. index, icon = "x" } }
		local act = if not key or Kit.can_propose(st) and not st.sources.busy then "kit-proactive=" .. st.stamp .. ":" .. index else nil
		if phone then
			local line = notice_line("stack-" .. index, title, notice.message, "info", label, act, true, later)
			table.insert(rows, line)
		else
			-- The phone's line of this pair shows in a bundle of the sphere in view only.
			table.insert(rows, notice_pair("stack-" .. index, title, notice.message, "info", label, act, later,
				not here or notice.sphere ~= here.name))
		end
	end
	return rows
end
-- Under a row of a review: why the item is there, then what to do with it.
-- The row itself opens the details, so no verb repeats that. A phone's row
-- holds both itself (`phone_fault`, `phone_verbs`).
local function review_line(st, item)
	if st.review == "fault" and item.proactive_fault and not item.notice then return nil end
	local picking = st.write.picked and #st.write.picked > 0
	if picking and st.review ~= "fault" then return nil end
	local value = st.stamp .. ":" .. item.index
	local acts = if picking then {} else Writes.verbs(st, item, button, true, true)
	if not picking and st.review == "new" and not st.model.managed_on then
		-- The sphere where the skill was learned leads, with its name.
		local move = suggested_move(st, item, button)
		if move then table.insert(acts, 1, move) end
	end
	local why
	if st.review == "fault" and (item.notice or not item.proactive_fault) then
		local icon = if item.notice then "warn" elseif item.disabled then STATE_ICONS.off else "info"
		why = U.div("kit-why", { U.icon(icon), U.text("", fault_reason(st, item), "t") }, "why")
		if item.fault_label == "Lost" and item.fault then why.p.title = item.fault end
	end
	if not picking and Model.can_leave(st, item) then
		-- For a new skill the button says where it stays.
		table.insert(acts, button("seen", if st.review == "new" then "Keep in Learned" else "Dismiss", "kit-seen=" .. value, "kit-quiet"))
	end
	if not picking then Writes.add_delete(st, item, button, acts) end
	return U.div("kit-rvw kit-ch-dk" .. (if item.notice then " is-warn" else ""), nodes(why, if #acts > 0 then U.div("kit-acts", acts, "acts") else nil), "review-" .. item.index)
end

-- The phone's last group: what the sphere in view does not get, by bundle,
-- folded to one line. The Mac keeps these rows in their bundles.
local function not_loaded(st, col, shelf, writable)
	-- By the item's bundle, also when Kit groups by kind or the Mac's
	-- "does not get" group (`rest`) holds them.
	local bundles, by_bundle, total = {}, {}, 0
	st.not_loaded_shown = nil
	for _, group in st.groups do
		for _, item in group.rows do
			if Model.out(st.model, item, col) or (shelf and item.group.kind == "shelf") then
				local entry = by_bundle[item.group]
				if not entry then
					entry = { bundle = item.group, items = {} }
					by_bundle[item.group] = entry
					table.insert(bundles, entry)
				end
				table.insert(entry.items, item)
				total += 1
			end
		end
	end
	if total == 0 then return nil end
	-- Find shows its matches without another tap.
	local open = st.not_loaded_open == true or st.query.text ~= ""
	local title = "Not loaded in " .. col.name
	local kids = { U.el("div", { key = "head", class = "kit-r kit-g kit-nl-h",
		attrs = { role = "button", ["aria-label"] = title, ["aria-expanded"] = tostring(open) },
		actions = { click = "kit-not-loaded" } }, { U.div("kit-n", { U.icon(if open then "chev" else "chev-r"), U.text("kit-g-t", title, "t"),
			U.text("kit-g-w", tostring(total), "n") }, "n") }) }
	if open then
		-- The chips' foot reads this to know a chip is in view.
		st.not_loaded_shown = {}
		for i, entry in bundles do
			local projects, menu = bundle_action(st, entry.bundle, writable)
			table.insert(kids, U.el("div", { key = "kh" .. i, class = "kit-ch-ph kit-kh",
				actions = if menu then { hold = menu, menu = menu } else nil }, nodes(
				U.text("kit-kh-t", entry.bundle.label, "t"), U.text("kit-kh-n", tostring(#entry.items), "n"), projects)))
			local chips = {}
			for _, item in entry.items do
				st.not_loaded_shown[item.key] = true
				table.insert(chips, chip(st, item, col))
			end
			table.insert(kids, U.div("kit-ch-ph kit-chp", chips, "chp" .. i))
		end
	end
	return U.div("kit-grp kit-nl kit-ch-ph", kids, "not-loaded")
end

-- The phone's open review leads with its name and ×, back to the loadout or
-- the bundles: the Notices line that opened it is gone, and a phone has no
-- esc. The Mac keeps its lit control above the table. During Find it counts
-- the matches of its total: rows and scan notices.
local function review_head(st)
	for _, r in REVIEWS do
		if st.review == r.id then
			local total = st[r.count] or 0
			local count = tostring(total)
			if st.query.text ~= "" then
				local shown = #Model.orphans_matching(st)
				for _, group in st.groups do
					if group.source.kind == "review" then shown += #group.rows end
				end
				count = tostring(shown) .. " of " .. count
			end
			local title = (if r.id == "fault" then "Faults" else "New learned skills") .. " · " .. count
			return U.div("kit-grp kit-rvh kit-ch-ph is-" .. r.id, { U.div("kit-ib-h", {
				U.icon(r.icon), U.text("kit-ib-t", title, "t"), button("close", "Close the review", "kit-review=" .. r.id, "sph-kit-bar-x", "x"),
			}, "head") }, "review-head")
		end
	end
	return nil
end

-- What brings a heavy item down: Shelf, Deny in the sphere, and for a rule that always loads, Make
-- conditional. Each applies at once with Undo (decision 35).
local function heavy_verbs(st, item, col)
	if st.model.managed_on then return {} end
	local value = st.stamp .. ":" .. item.index
	-- Off while Kit cannot take a write, so no press is lost.
	local ready = Write.takes(st)
	local verbs = {}
	if item.kind == "rule" and Write.can_edit(item) then
		table.insert(verbs, { label = "Make conditional", act = if ready then "kit-heavy=conditional:" .. value else nil, icon = "pen" })
	end
	if Write.can_move(item) and item.group.kind ~= "shelf" and item.group.kind ~= "learned" then
		table.insert(verbs, { label = "Shelf", act = if ready then "kit-heavy=shelf:" .. value else nil, icon = "box" })
	end
	if Write.can_deny(item) and Model.cell(item, col).tone == "open" then
		table.insert(verbs, { label = "Deny in " .. col.name, act = if ready then "kit-heavy=deny:" .. value .. ":" .. col.index else nil,
			icon = STATE_ICONS.deny })
	end
	return verbs
end

-- The phone's loadout (Kit.loadout): what a session in the sphere gets, by
-- kind, across bundles. Notices lead; what the sphere does not get waits in
-- "Not loaded" at the end. The Mac keeps its table.
local LOADOUT_SHOW = 12
-- A fault of the item in the sphere in view: its file (a scan notice, a
-- fault omp reports, off in its file), or its state there (a loss).
local function sphere_fault(st, item, col)
	return Model.is_fault(st, item) and (item.notice ~= nil or item.proactive_fault == true or item.disabled == true
		or Model.cell(item, col).fault == true)
end

-- A faulted item's line in Needs you: its first notice and fix, else the fix for its state.
-- The lone fault's line in Needs you. Its hold menu opens the review, which holds Dismiss.
local function fault_line(st, item, col, name)
	local review = { label = "Review", act = "kit-review=fault", icon = "chev-r" }
	for _, index in item.proactive or {} do
		local kind = st.model.row_notices[index].kind
		if kind == "learned-skill" or kind == "unused-skill" then continue end
		local key, title, detail, icon, label, act, more = row_notice_parts(st, index, item)
		if key then
			local menu = table.clone(more or {})
			table.insert(menu, review)
			return notice_line("ny-" .. key, name, title .. (if detail then " · " .. detail else ""), icon, label, act, true, menu)
		end
	end
	local cell = Model.cell(item, col)
	local title = Model.tilde(item.notice, st.model.home) or (if cell.fault then cell.label else "Fault")
	-- "Off in file" needs no reason beside Turn on; a loss names the item that took the name.
	local detail = if item.notice or cell.file then nil else cell.reason
	-- The line's verb fixes the fault (Turn on, Fix, Rename); the hold menu also opens the item.
	local fix_label, fix = Writes.fix(st, item)
	local open = "kit-row=" .. st.stamp .. ":" .. item.index
	return notice_line("ny-" .. item.index, name, if cell.tone == "lost" then detail or title else title .. (if detail then " · " .. detail else ""),
		"warn", fix_label or "Open", if fix_label then fix else open, true, nodes(if fix_label then { label = "Open", act = open, icon = "chev-r" } else nil, review))
end

-- An item's name in a line of Needs you, with its bundle when another bundle has the name.
local function line_name(item)
	return item.name .. (if #item.same_name > 1 then " · " .. item.group.label else "")
end

-- The suggestions for the sphere in view: a stack's skills, a skill that no session reads, and a
-- kept learned skill with a sphere to go to.
local function suggestions(st, col)
	local out, shown = {}, {}
	for _, bundle in st.model.bundles do
		for _, line in bundle_notices(st, bundle.path, shown, true) or {} do table.insert(out, line) end
	end
	for _, item in st.model.items do
		for _, index in item.proactive or {} do
			local n = st.model.row_notices[index]
			local wanted = (n.kind == "unused-skill" and n.sphere == col.name)
				or (n.kind == "learned-skill" and (n.sphere or col.name) == col.name and not Model.is_new(st, item))
			if not wanted then continue end
			local key, title, detail, icon, label, act, more = row_notice_parts(st, index, item)
			if key then table.insert(out, notice_line("ny-" .. key, line_name(item),
				title .. (if detail then " · " .. detail else ""), icon, label, act, true, more)) end
		end
	end
	return out
end

-- The phone's Needs you: one line for each group, with its count, that opens its review; a group of
-- one is that entry with its own verb. No entry shows twice. `clashes`: the loadout, whose bundles
-- hide, also lists a source's clashes.
local function needs_you(st, col, clashes)
	local model, lines = st.model, {}
	local finding = st.query.text ~= ""
	if not model.managed_on and st.write.parked then
		local node = notice_line("ny-parked", "Draft set aside", "Resume or discard it before you change Kit", "pen", "Resume", "kit-w-resume", true)
		node.p.actions.hold = { { id = "kit-w-resume", label = "Resume", icon = "pen" },
			{ id = "kit-w-discard", label = "Discard", icon = "trash", danger = true } }
		table.insert(lines, node)
	end
	-- Over the start budget: one item with its first fix, the others in its hold menu; more open the
	-- sphere's own sheet, which holds each item's fixes.
	local warning, heavy = model.cost_warnings[col.name], heavy_items(st, col.name)
	if #heavy == 1 then
		local entry = heavy[1]
		local verbs = heavy_verbs(st, entry.item, col)
		local first = table.remove(verbs, 1)
		local open = { label = "Open", act = "kit-heavy=open:" .. st.stamp .. ":" .. entry.item.index, icon = "chev-r" }
		table.insert(verbs, open)
		table.insert(lines, notice_line("ny-heavy-" .. entry.item.index, entry.item.name,
			tokens(entry.tokens) .. " of " .. tokens(warning.startTokens) .. " / " .. (warning.startBudget / 1000) .. "k budget", "warn",
			(first or open).label, (first or open).act, true, if first then verbs else nil))
	elseif #heavy > 1 then
		table.insert(lines, notice_line("ny-budget", #heavy .. " items over budget",
			tokens(warning.startTokens) .. " / " .. (warning.startBudget / 1000) .. "k", "warn", "Review", "kit-budget", true))
	end
	-- The item that a fault's own row names: it shows once, so a new skill's row then only counts.
	local named
	local total = st.faults or 0
	if total > 0 then
		local here, first = 0, nil
		for _, item in model.items do
			if item.group.kind ~= "shelf" and not Model.out(model, item, col) and sphere_fault(st, item, col) then
				here += 1
				first = first or item
			end
		end
		if total == 1 and first and not finding then
			named = first
			table.insert(lines, fault_line(st, first, col, line_name(first)))
		else
			-- A scan notice that names no item is in no sphere: it has its own word, not "elsewhere".
			local loose = #(model.orphans or {})
			local away = total - here - loose
			local where = {}
			if here > 0 then table.insert(where, here .. " here") end
			if away > 0 then table.insert(where, away .. " elsewhere") end
			if loose > 0 then table.insert(where, U.plural(loose, "scan notice", "scan notices")) end
			table.insert(lines, notice_line("ny-faults", if here < total then "Faults" else U.plural(total, "fault", "faults"),
				if here < total then table.concat(where, ", ") else nil,
				"warn", "Review", "kit-review=fault", true))
		end
	end
	local new = st.new or 0
	if new > 0 then
		-- Learned skills are in every sphere. One alone shows by its name, with its move when omp knows
		-- where it was learned.
		local only, line
		if new == 1 and not finding then
			for _, item in model.items do
				if item ~= named and Model.is_new(st, item) then only = item; break end
			end
		end
		for _, index in (only and only.proactive) or {} do
			if model.row_notices[index].kind ~= "learned-skill" then continue end
			local key, title, _, _, label, act = row_notice_parts(st, index, only)
			if key then line = notice_line("ny-" .. key, only.name, title, "flame", label, act, true,
				{ { label = "Review", act = "kit-review=new", icon = "chev-r" } }) end
		end
		table.insert(lines, line or notice_line("ny-new", if only then only.name else U.plural(new, "new learned skill", "new learned skills"),
			if only then "New learned skill" else nil, "flame", "Review", "kit-review=new", true))
	end
	if not finding then
		local list = suggestions(st, col)
		if #list == 1 then table.insert(lines, list[1])
		elseif #list > 1 then
			table.insert(lines, notice_line("ny-suggest", #list .. " skill suggestions", nil, "puzzle", "Review", "kit-suggest", true))
		end
	end
	for _, item in model.items do
		for n, secret in Write.secret_findings(st, item) do
			table.insert(lines, notice_line("ny-secret-" .. item.index .. "-" .. n, line_name(item), "Possible secret · Line " .. tostring(secret.line)
				.. (if secret.key then " · " .. secret.key else ""), "warn", "Review", "kit-w-secret-review=" .. Write.secret_value(secret), true))
		end
		local source = clashes and st.sources.by_bundle[item.group.path]
		if source and item.kind == "skill" and item.group.kind ~= "shelf" and not Model.out(model, item, col) then
			for _, line in SourceView.clashes(source, item.name, col.name) do
				table.insert(lines, U.div("ks-row-notice", { line }, "ny-clash-" .. item.index .. "-" .. line.p.key))
			end
		end
	end
	if #lines == 0 then return nil end
	table.insert(lines, 1, U.div("kit-ch-ph kit-kh", { U.text("kit-kh-t", "Needs you", "t") }, "kh"))
	return U.div("kit-grp kit-ny kit-ch-ph", lines, "notice-list")
end

local function loadout(st, col, writable)
	local model = st.model
	local finding = st.query.text ~= ""
	local kinds = {}
	-- A source's update or notice, above the kinds.
	local sources = {}
	-- A source whose bundle has no group of its own is in the source index already (grid).
	local present = {}
	for _, group in st.groups do present[group.source.path] = true end
	for _, bundle in model.bundles do
		local source = st.sources.by_bundle[bundle.path]
		if source and not finding and present[bundle.path] then
			local extra = SourceView.lines(source)
			local update = SourceView.update(source)
			if update or #extra > 0 then
				local children = { U.div("kit-r kit-g", { U.div("kit-n", nodes(SourceView.head(source), update), "n") }, "head") }
				for _, line in extra do table.insert(children, line) end
				table.insert(sources, U.div("kit-grp ks-index kit-ch-ph", children, "src-" .. source.id))
			end
		end
	end
	for _, group in st.groups do
		if group.source.kind == "rest" then continue end
		for _, item in group.rows do
			if item.group.kind == "shelf" or Model.out(model, item, col) then continue end
			local list = kinds[item.kind]
			if not list then list = {}; kinds[item.kind] = list end
			table.insert(list, item)
		end
	end
	local out = {}
	local notices = needs_you(st, col, true)
	if notices then table.insert(out, notices) end
	for _, node in sources do table.insert(out, node) end
	local kids = {}
	local open = st.loadout_open or {}
	st.loadout_shown = {}
	for _, kind in CHIP_KINDS do
		local list = kinds[kind]
		if not list then continue end
		-- Faults first, then what loads, then what a list or a file closes.
		local rank = {}
		for _, item in list do
			local cell = Model.cell(item, col)
			rank[item] = if sphere_fault(st, item, col) then 0 elseif Model.marked(st, item, col) and cell.tone ~= "open" and cell.tone ~= "namespace" then 2 else 1
		end
		table.sort(list, function(a, b)
			if rank[a] ~= rank[b] then return rank[a] < rank[b] end
			return string.lower(a.name) < string.lower(b.name)
		end)
		local chips, plain, hidden = {}, 0, 0
		for _, item in list do
			local fold = not open[kind] and st.query.text == "" and not Model.marked(st, item, col)
			if fold then plain += 1 end
			if fold and plain > LOADOUT_SHOW then hidden += 1
			else
				st.loadout_shown[item.key] = true
				table.insert(chips, chip(st, item, col, true))
			end
		end
		if hidden > 0 then
			table.insert(chips, button("more", "+ " .. tostring(hidden) .. " more", "kit-loadout-more=" .. kind, "kit-chip-i is-more"))
		elseif open[kind] and not finding then
			table.insert(chips, button("more", "Show fewer", "kit-loadout-more=" .. kind, "kit-chip-i is-more"))
		end
		table.insert(kids, U.div("kit-ch-ph kit-kh", { U.text("kit-kh-t", Model.KINDS[kind] or kind, "t"), U.text("kit-kh-n", tostring(#list), "n") }, "kh-" .. kind))
		table.insert(kids, U.div("kit-ch-ph kit-chp", chips, "chp-" .. kind))
	end
	if #kids > 0 then table.insert(out, U.div("kit-grp kit-lo kit-ch-ph", kids, "loadout")) end
	local rest = not_loaded(st, col, true, writable)
	if rest then table.insert(out, rest) end
	return out
end

-- The headings lead the body, so they scroll sideways with the cells; kit.css
-- keeps them at the top and each row's name at the left.
local function grid(st, cols, head)
	local groups = { head, U.div("kit-grid-top", {}, "top") }
	local writable = not st.review and not st.provisional and Write.ready(st) and not st.write.request and not Kit.read_only(st)
	-- The phone's states lead its list; a failed check has its row above the headings.
	local states = status_rows(st, true)
	if #states > 0 then table.insert(groups, U.div("kit-only-ph kit-ph-status", states, "ph-status")) end
	local col = st.model.columns[st.column]
	if st.review then
		table.insert(groups, review_head(st))
	elseif col and not Kit.loadout_view(st) then
		-- The phone's bundle view leads with Needs you too.
		local list = needs_you(st, col, false)
		if list then table.insert(groups, list) end
	end
	-- The lines under the cursor's row, whose verbs Tab walks (`V.body`), and after the controls over the
	-- table, what it walks of the table itself: every line that is not an item's.
	local under
	local table_lines = {}
	local function walked(node, at)
		table.insert(table_lines, { node = node, path = ".matrix.grid.rows." .. at })
	end
	local base = #groups
	if not st.review then
		for _, entry in SourceView.index(st) do
			table.insert(groups, entry)
			walked(entry, entry.p.key)
		end
	end
	local shown_stack = if not st.review and st.query.text == "" and next(st.model.stack_by_bundle) then {} else nil
	-- Set again below while "Not loaded" or the loadout draws its chips.
	st.not_loaded_shown, st.loadout_shown = nil, nil
	local prev, rows
	-- The phone's kinds of the group being drawn, put in at `at` when it ends. A review keeps its rows.
	local chips = not st.review
	-- The phone's loadout: the bundles hide there, and the loadout takes their place.
	local lo = chips and col and Kit.loadout(st)
	local lo_at = #groups + 1
	if lo then chips = false end
	local pending
	local function chip_kind(kind)
		local entry = pending.kinds[kind]
		if not entry then
			entry = { chips = {} }
			pending.kinds[kind] = entry
		end
		pending.last = kind
		return entry
	end
	local function finish_group()
		if pending then
			local at = pending.at
			for _, kind in CHIP_KINDS do
				if not pending.kinds[kind] then continue end
				for _, node in chip_section(st, st.groups[prev], pending, kind, col) do
					table.insert(rows, at, node)
					at += 1
				end
			end
			-- A bundle the sphere in view does not get at all leaves the phone's
			-- list for "Not loaded", unless it has a line of its own to show.
			local group = st.groups[prev]
			if col and not pending.lines and not group.source.other and #group.rows > 0 then
				local all_out = true
				for _, item in group.rows do
					if not Model.out(st.model, item, col) then all_out = false; break end
				end
				if all_out then pending.node.p.class ..= " kit-ch-dk" end
			end
			pending = nil
		end
		if not prev or Kit.folded(st, st.groups[prev].source) or st.query.text ~= "" then return end
		local source = st.groups[prev].source
		if source.other then
			local other = auxiliary_row(st, cols, "other", "is-other", { U.text("kit-o", "Other files", "t"),
				button("open", "Open bundle folder", "kit-other=" .. source.path, "kit-o-b", "folder-open") })
			table.insert(rows, other)
			walked(other, "g" .. prev .. ".other")
		end
	end
	for _, entry in st.rows do
		local group = st.groups[entry.group]
		if prev ~= entry.group then
			finish_group()
			prev = entry.group
			rows = { group_head(st, group, prev, cols, writable) }
			local source = st.sources.by_bundle[group.source.path]
			if shown_stack and not Kit.folded(st, group.source) then
				for _, line in bundle_notices(st, group.source.path, shown_stack) or {} do
					-- A phone's suggestions are in Needs you.
					if chips then line.p.class ..= " kit-ch-dk" end
					table.insert(rows, line)
				end
			end
			local above = #rows
			if source then for _, line in SourceView.lines(source) do table.insert(rows, line) end end
			for _, line in rows do walked(line, "g" .. prev .. "." .. line.p.key) end
			local node = U.div("kit-grp" .. (if lo then " kit-ch-dk" else ""), rows, "g" .. prev)
			table.insert(groups, node)
			if chips then pending = { at = #rows + 1, kinds = {}, node = node, lines = #rows > above or nil } end
		end
		local item = entry.item
		if item then
			local fault = if st.review == "fault" then phone_fault(st, item) else nil
			local item_row = row(st, item, cols, fault)
			table.insert(rows, item_row)
			local lines_at = #rows + 1
			-- An item the sphere in view does not get goes under "Not loaded" on the phone.
			local kind = if pending and not Model.out(st.model, item, col) then chip_kind(item.kind) else nil
			if kind then table.insert(kind.chips, chip(st, item, col)) end
			-- A notice: the line under the row. A phone's chips leave it to Needs you and the item.
			local function notice(key, title, detail, icon, label, act, more)
				local pair = notice_pair(key, title, detail, icon, label, act, more)
				table.insert(rows, pair)
				if pending or (fault and fault.key == key) then pair.p.class ..= " kit-ch-dk" end
			end
			for _, index in item.proactive or {} do
				local key, title, detail, icon, label, act, more = row_notice_parts(st, index, item)
				if key then notice(key, title, detail, icon, label, act, more) end
			end
			for i, finding in Write.secret_findings(st, item) do
				notice("secret-" .. item.index .. "-" .. i, "Possible secret",
					"Line " .. tostring(finding.line) .. (if finding.key then " · " .. finding.key else ""), "warn", "Review",
					"kit-w-secret-review=" .. Write.secret_value(finding))
			end
			local source = st.sources.by_bundle[item.group.path]
			if source and item.kind == "skill" then
				local col = st.model.columns[st.column]
				for _, line in SourceView.clashes(source, item.name, if st.only and col then col.name else nil) do
					table.insert(rows, U.div("ks-row-notice", { line }, "clashes-" .. item.index .. "-" .. line.p.key))
					if pending then pending.lines = true end
				end
			end
			-- Where the rows run in two columns (kit.css), a row with lines of its
			-- own takes the whole width, so its lines stay under it.
			if #rows >= lines_at + (if fault and fault.key then 1 else 0) then item_row.p.class ..= " has-nt" end
			if st.review then table.insert(rows, review_line(st, item)) end
			if item.key == st.cursor_key then
				under = { path = ".matrix.grid.rows.g" .. prev, nodes = table.move(rows, lines_at, #rows, 1, {}) }
			end
		elseif entry.more then
			local label = if entry.full then "Show fewer" else "… " .. tostring(entry.more) .. " more"
			local more = auxiliary_row(st, cols, "more", "is-more", { button("fold", label, "kit-fold=" .. prev, "kit-more") })
			if pending and pending.last then
				-- The phone's fold is the last chip of the kind it cuts: a bundle folds its skills.
				-- It counts only what the phone's paragraphs would show.
				more.p.class ..= " kit-ch-dk"
				local kind = if pending.kinds.skill then "skill" else pending.last
				local count = entry.more - (entry.absent or 0)
				if entry.full or count > 0 then
					pending.more = { kind = kind, node = button("more", if entry.full then "Show fewer" else "+ " .. tostring(count) .. " more",
						"kit-fold=" .. prev, "kit-chip-i is-more") }
				end
			end
			table.insert(rows, more)
			walked(more, "g" .. prev .. ".more")
		end
	end
	st.row_lines, st.table_lines = under, table_lines
	finish_group()
	if chips and col then
		local section = not_loaded(st, col, false, writable)
		if section then table.insert(groups, section) end
	end
	if lo then
		for i, node in loadout(st, col, writable) do
			table.insert(groups, lo_at + i - 1, node)
			base += 1
		end
	end
	if st.hidden_rows > 0 then
		local label = if st.hidden_rows <= Kit.ROW_STEP then "… " .. U.plural(st.hidden_rows, "more row", "more rows")
			else "… Show " .. Kit.ROW_STEP .. " of " .. st.hidden_rows .. " more rows"
		-- The loadout draws every match itself: the Mac's next rows are not the phone's.
		local more = U.div("kit-grp" .. (if lo then " kit-ch-dk" else ""), { auxiliary_row(st, cols, "more", "is-more", { button("more", label, "kit-rows-more", "kit-more") }) }, "rows-more")
		table.insert(groups, more)
		walked(more, "rows-more")
	end
	-- A scan notice that names no item (a file Kit cannot read, a check that
	-- did not run) has no row above: the faults list shows each one, or the
	-- count would promise rows that never show.
	local orphans = Model.orphans_matching(st)
	if #orphans > 0 then
		local lines = { U.div("kit-r kit-g is-flat", { U.div("kit-n", { U.icon("file"), U.text("kit-g-t", "Scan notices", "t"),
			U.text("kit-g-w", tostring(#orphans), "n") }, "n") }, "head") }
		for i, entry in orphans do
			if i > 30 then table.insert(lines, U.div("kit-nt", { U.text("kit-o", "See the CLI scan for more notices.", "t") }, "more")); break end
			local notice = entry.notice
			local path = notice.path and notice.path:sub(1, 1) == "/" and notice.path
			table.insert(lines, U.el("div", { key = "n" .. entry.index, class = "kit-nt" .. (if path then " is-tap" else ""), title = if path then "Open in editor" else nil,
				attrs = if path then { role = "button", ["aria-label"] = "Open in editor: " .. notice.message } else nil,
				actions = if path then { click = "kit-notice-open=" .. st.stamp .. ":" .. entry.index } else nil }, nodes(
				U.icon("warn"), U.text("kit-nt-t", U.sentence(notice.message), "t"),
				if notice.path then U.text("kit-nt-p", Model.short(notice.path, st.model.home), "p") else nil)))
		end
		local notices = U.div("kit-grp", lines, "notices")
		table.insert(groups, notices)
		walked(notices, "notices")
	end
	-- `base` counts the loadout's nodes too: "No matches" shows on the phone under its review lines.
	local empty = if #groups == base then U.div("sph-kit-empty", { U.text("", if st.query.text ~= "" then "No matches"
		elseif st.review == "fault" then "No faults" elseif st.review then "No new learned skills" else "Kit is empty", "t") }, "empty") else nil
	-- The rows sit in one box as tall as they are: a sticky heading stays inside
	-- its parent's box (Tern `sticky_offset`), and the scroller's own box is only
	-- as tall as the view, so the headings left with the rows after a long scroll.
	return U.div("kit-mx-b", nodes(U.div("kit-mx-i", groups, "rows"), empty), "grid")
end

local function pane_head(title, icon, close, label)
	return U.div("kit-ib-h", nodes(if icon then U.icon(icon) else nil, U.text("kit-ib-t", title, "t"),
		if close then button("close", label, close, "kit-ib-x", "x") else nil), "head")
end

-- The pane's numbers have labels: one line of headings over two columns.
local function sum_head(first)
	return U.div("kit-sum kit-sum-h", { U.text("kit-sum-p", first, "p"), U.text("kit-sum-n", "Items", "items"), U.text("kit-sum-n", "Context", "context") }, "labels")
end

-- `warned`: the high-cost warning holds the start figure and the budget, so this line leaves them out.
local function cost_text(cost, budget, warned)
	local label = U.plural(cost.skills, "skill", "skills") .. " · " .. tokens(cost.descriptionTokens) .. " description tokens"
	if warned or type(budget) ~= "number" or type(cost.startTokens) ~= "number" then return label end
	return label .. " · " .. tokens(cost.startTokens) .. " / " .. (budget / 1000) .. "k budget"
end

-- A sphere's row has room for one line: the skills and the start estimate.
-- The budget shows only on a sphere over it, beside the warning mark; the
-- row's tip holds the full numbers.
local function cost_brief(cost, warning)
	local start = cost.startTokens
	local label = U.plural(cost.skills, "skill", "skills") .. " · " .. tokens(if type(start) == "number" then start else cost.descriptionTokens)
	if warning then return label .. " / " .. (warning.startBudget / 1000) .. "k" end
	return label
end

-- The warning, then a row for each heavy item: its name (a tap opens it), its share and its verbs.
local function cost_warning(st, col)
	local n = st.model.cost_warnings[col.name]
	if not n then return {} end
	local out = { notice_line("cost-warning-" .. col.name, "High context cost",
		tokens(n.startTokens) .. " / " .. (n.startBudget / 1000) .. "k budget"
			.. (if n.estimateOnly then " · Items only, no probe" else ""), "warn") }
	for i, entry in heavy_items(st, col.name) do
		local item = entry.item
		local acts = {}
		for j, verb in heavy_verbs(st, item, col) do table.insert(acts, button("v" .. j, verb.label, verb.act)) end
		table.insert(out, U.div("kit-heavy", nodes(
			U.div("kit-heavy-h", { button("open", item.name, "kit-heavy=open:" .. st.stamp .. ":" .. item.index, "kit-link kit-heavy-t"),
				U.text("kit-heavy-n", tokens(entry.tokens), "n") }, "h"),
			if #acts > 0 then U.div("kit-acts", acts, "acts") else nil), "heavy-" .. col.name .. "-" .. i))
	end
	return out
end

-- Each sphere has one row. A sphere over the start budget marks its numbers
-- with the warning; the row itself shows the sphere in Kit. What puts it over
-- the budget is in the sphere's own details, not in this list.
local function cost_rows(st, drawer)
	local rows = {}
	for _, col in st.model.columns do
		local draft = not drawer and Writes.project(st, col)
		local cost = st.model.cost_by_sphere[col.name]
		local warning = st.model.cost_warnings[col.name]
		local tip = table.concat(nodes(
			if warning then "High context cost" else nil,
			if cost then cost_text(cost, st.model.start_budget) else nil,
			if cost and cost.estimateOnly and type(st.model.start_budget) == "number" then "Items only, no probe" else nil,
			if drawer then nil else col.reason or ("Show only what " .. col.name .. " gets")), "\n")
		table.insert(rows, U.el("button", { key = "c" .. col.index,
			class = "kit-sum" .. (if cost then " kit-cost-row" else "") .. (if warning then " is-warn" else "")
				.. (if drawer then " kit-sph-row" .. (if col.index == st.column then " is-on" else "") else ""),
			title = if tip ~= "" then tip else nil,
			attrs = if drawer then { ["aria-label"] = col.name, ["aria-pressed"] = tostring(col.index == st.column) } else nil,
			actions = { click = if drawer then "kit-sphere=" .. col.name else "kit-column=" .. col.index } },
			nodes(U.el("span", { key = "orb", class = "sph-orb" }), U.text("kit-sum-t", col.name, "t"),
				if draft or not cost then U.text("kit-sum-p", draft or table.concat(nodes(if not col.own then "No own bundle" else nil,
					if col.estimated and (st.model.omp.status == "ready" or st.model.omp.status == "checking") then "Estimate" else nil), " · "), "p") else nil,
				if warning and not draft then U.icon("warn") else nil,
				if not draft then U.text("kit-sum-total", if cost then cost_brief(cost, warning) else count(col, true), "total") else nil)))
	end
	return rows
end

local function first_sphere(st)
	local first = U.first_sphere(if Kit.read_only(st) then nil else "kit-new-sphere")
	for _, bundle in st.model.bundles do
		if Write.can_attach(bundle) then
			first.p.text = "A project can use a bundle without a sphere."
			break
		end
	end
	return first
end

local function sphere_inspector(st)
	if #st.model.columns == 0 then return U.div("kit-insp kit-all", { first_sphere(st) }, "inspector") end
	local col = st.only and st.model.columns[st.column]
	local body = { pane_head(if col then col.name else "Spheres", nil, if col then "kit-column-all" else nil, "Show all spheres") }
	if col then
		table.insert(body, U.text("kit-meta-k", Writes.project(st, col)
			or (if col.checked then count(col) .. " at the start of a session" else "Unknown"), "total"))
		local cost = st.model.cost_by_sphere[col.name]
		local warned = st.model.cost_warnings[col.name] ~= nil
		if cost then table.insert(body, U.text("kit-meta-k", cost_text(cost, st.model.start_budget, warned), "context-cost")) end
		for _, node in cost_warning(st, col) do table.insert(body, node) end
		for _, line in SourceView.sphere_lines(st, col.name) do table.insert(body, line) end
		table.insert(body, sum_head("Bundles"))
		for i, b in st.model.bundles do
			local sum = col.summary[b]
			local path = Model.short(b.path, st.model.home)
			if sum or b == col.own or col.bundles_by_path[path] then
				table.insert(body, U.div("kit-sum", { U.icon(GROUP_ICONS[b.kind] or "box"),
					U.text("kit-sum-t", if b == col.own then "Own bundle" else b.label, "t"), U.text("kit-sum-p is-mono", path, "p"),
					U.text("kit-sum-n", tostring(if sum then sum.count else 0), "n"),
					U.text("kit-sum-n", if sum then tokens(sum.tokens) else "", "tokens") }, "b" .. i))
			end
		end
		local lists = {}
		for list in col.deny_lists do table.insert(lists, list) end
		table.sort(lists)
		if #lists > 0 then
			local chips = {}
			for i, list in lists do
				table.insert(chips, U.div("sph-kit-chip is-list", { U.icon(STATE_ICONS.deny), U.text("", list, "t") }, "list" .. i))
			end
			table.insert(body, U.div("kit-field", { U.text("kit-fl", "Denies", "l"), U.div("kit-chips", chips, "lists") }, "denies"))
		end
	else
		for _, line in cost_rows(st, false) do table.insert(body, line) end
	end
	-- `kit-all`, the numbers of every sphere, shows only where it fits beside all the columns (kit.css).
	-- A sphere in view is the breakdown a heading's tap asked for, which shows at every width.
	local head = table.remove(body, 1)
	return U.div("kit-insp" .. (if col then "" else " kit-all"), { head, U.div("kit-insp-b", { U.div("kit-ib", body, "ib") }, "body") }, "inspector")
end

-- One tree serves every client of the pane, and `cx` has the size of the
-- client that used the pane last: Luau cannot tell which client looks. So
-- the tree holds the Mac's table and the phone's own nodes (`kit-only-ph`),
-- and each client's CSS shows its layout (kit.css: `@media` for a phone,
-- whose window is its pane; `@container` for a narrow Mac pane). `st.wide`
-- only shortens the Mac's chip words and picks a source's details: a sheet
-- where the pane beside the table may not be drawn.
function V.body(st, status_text, cx)
	st.wide = cx ~= nil and cx.cols > 136 and cx.rows > 25
	st.row_lines, st.table_lines = nil, nil
	local children, shown, head, matrix_body = {}, 0, nil, nil
	if status_text and status_text ~= "ready" then
		-- Simul's Arena: Spheres is absent, older or newer than this Simul, or
		-- not loaded. Simul draws this without Spheres' kit.css, so the
		-- classes are Simul's (styles/projects.css). Each control retries in place.
		local busy = st.presence_pending ~= nil
		local offer = status_text == "Install Spheres" or status_text == "Update Spheres"
		local newer = status_text == "Update Simul"
		table.insert(children, U.div("ar-kit-need", nodes(
			U.text("ar-kit-need-t", if newer then "This Spheres is newer than Simul: update Simul"
				elseif status_text == "Install Spheres" then "Kit needs the Spheres plugin"
				elseif status_text == "Update Spheres" then "Kit needs the Spheres from this Simul release" else status_text, "state"),
			U.div("ar-kit-need-a", nodes(
				if offer then button("install", status_text, if busy then nil else "kit-spheres-install", "is-primary") else nil,
				button("recheck", "Check again", if busy then nil else "kit-recheck"),
				if offer then button("help", "Installation help", "kit-help") else nil,
				if busy then U.wait_spinner("Spheres") else nil), "actions"),
			if st.install_error then U.div("ar-draft-state is-bad", { U.fail_glyph(true, st.install_fails),
				U.text("ar-draft-text", st.install_error, "t") }, "install-error") else nil
		), "empty"))
	elseif not st.model then
		table.insert(children, U.div("sph-kit-empty", nodes(U.text("", st.error or "Reading Kit…", "state"),
			if st.error then button("retry", "Try again", "kit-refresh") else nil
		), "empty"))
	else
		Kit.progress(st)
		local model = st.model
		for _, node in status_rows(st, false) do table.insert(children, node) end
		local line, busy = status_chips(st)
		if #line > 0 then table.insert(children, U.div("kit-stl kit-only-dk", line, "states")) end
		-- The Mac shows this in the pane beside the table (`sphere_inspector`).
		if #model.columns == 0 then table.insert(children, U.div("kit-only-ph", { first_sphere(st) }, "first-ph")) end
		-- Every sphere has its column; past the room the table gets, the body scrolls sideways.
		local cols = model.columns
		shown = #cols
		head = headings(st, cols, busy)
		matrix_body = grid(st, cols, head)
		table.insert(children, matrix_body)
		local link = not st.review and based_on(st, model.columns[st.column])
		if link then table.insert(children, link) end
	end
	-- The pane beside the table: the open item, a source's details or the spheres (kit.css says which
	-- fit). An open item is at least 380 px at the right edge, and the table gives it the room.
	local source = if st.model and not st.selected and st.wide then SourceView.inspector(st) else nil
	local panel = if st.model then (if st.selected then item_detail(st) else source or sphere_inspector(st)) else nil
	-- What Tab walks in this body: the open item, or a source's pane (which holds the keys, as a sheet does).
	-- Else the table: the verbs under the cursor's row, then the controls over it (the states with their verbs,
	-- the reviews), its bundle heads and lines, and the pane of the chosen sphere.
	local walk
	if panel and st.selected then
		walk = { scope = "i:" .. st.selected, list = Walk.collect(st, panel, "main.app.body.kit." .. panel.p.key, {}) }
	elseif source then
		walk = { scope = "p:" .. st.sources.form.id, sheet = true,
			list = Walk.collect(st, source, "main.app.body.kit." .. source.p.key, {}) }
	else
		local list = {}
		local function add(node, path) Walk.collect(st, node, "main.app.body.kit" .. path, list) end
		if st.cursor_key and st.row_lines then
			for _, node in st.row_lines.nodes do add(node, st.row_lines.path .. "." .. node.p.key) end
		end
		for _, node in children do
			if node ~= matrix_body then add(node, ".matrix." .. node.p.key) end
		end
		-- The reviews; a sphere's heading has `h` and `l`.
		if head then add(head.c[1], ".matrix.grid.rows.headings.n") end
		for _, line in st.table_lines or {} do add(line.node, line.path) end
		if st.only and panel then add(panel, "." .. panel.p.key) end
		walk = { scope = "table", list = list }
	end
	st.body_walk = walk
	-- A phone's Select in a review shows the rings before the first pick.
	local picking = (st.write.picked ~= nil and #st.write.picked > 0) or (st.review ~= nil and selecting(st))
	return U.el("div", { key = "kit", class = "kit-a" .. (if st.write.form then " is-editing" else "")
		.. (if status_text and status_text ~= "ready" then " ar-kit-out" else ""),
		actions = if st.display or st.add_menu then { click = "kit-outside" } else nil },
		nodes(U.div("kit-mx" .. (if st.only then " has-col" else "")
			.. (if shown > 0 then " is-c" .. math.min(shown, 40) else "") .. (if picking then " is-picking" else ""), children, "matrix"), panel))
end

-- A chip in the phone's list: one the matrix drew in a bundle's paragraph,
-- or, for an item the sphere does not get, one under an open "Not loaded".
local function in_view(st, item)
	if st.not_loaded_shown and st.not_loaded_shown[item.key] then return true end
	-- The loadout draws its own chips.
	if Kit.loadout(st) then return st.loadout_shown ~= nil and st.loadout_shown[item.key] == true end
	local col = st.model.columns[st.column]
	-- A review draws its rows, also of items the sphere does not get.
	if not st.review and col and Model.out(st.model, item, col) then return false end
	return item.shown_at == st.layout_generation
end

-- A verb of the phone's Select bar: its words, or its glyph on a narrow phone (kit.css).
local function pick_verb(key, label, name, act, icon, class)
	return U.el("button", { key = key, class = "ar-btn" .. (class or "") .. (if act then "" else " is-off"), title = label,
		attrs = { ["aria-label"] = name, ["aria-disabled"] = if not act then "true" else nil },
		actions = if act then { click = act } else nil }, { U.icon(icon), U.text("ar-btn-l", label) })
end

local function chip_bar(st)
	if not chipbar_shows(st) then return nil end
	local items, extra = Write.picks(st), {}
	for _, key in st.chip_extra or {} do
		local item = Write.item(st, key)
		if item then table.insert(extra, item) end
	end
	local count = #items + #extra
	local lines, acts = {}, {}
	local review = st.review
	-- Find can hide a pick; a verb for the picks still takes it.
	local hidden = 0
	for _, list in { items, extra } do
		for _, item in list do if not in_view(st, item) then hidden += 1 end end
	end
	-- Short, so the one bar holds it beside its verbs.
	local outside = if hidden == 0 then nil else tostring(hidden) .. " not shown"
	-- Three verbs leave no room for "Select items" in a review.
	table.insert(lines, U.text("kit-chipbar-n", if count == 0 and not review then "Select items" else tostring(count) .. " selected", "name"))
	-- One line under the count at most, so the bar keeps its height with any picks.
	local fits = #items <= Write.MOST_PICKS
	if not fits then table.insert(lines, U.text("kit-chipbar-s", Write.MOST_PICKS .. " at most", "most"))
	elseif outside then table.insert(lines, U.text("kit-chipbar-s", outside, "outside"))
	elseif #extra > 0 then
		-- A pick that cannot move keeps its stop mark on its chip and stays out of the verbs.
		table.insert(lines, U.text("kit-chipbar-s", tostring(#extra) .. " cannot move", "state"))
	end
	-- The verbs take the picks that can move. They are always there, dim with none or too many, so no target moves.
	table.insert(acts, pick_verb("move", if review then "Move…" else "Move to…", "Move " .. U.plural(#items, "item", "items") .. " to…",
		if #items > 0 and fits then "kit-w-picks-move" else nil, "arrow-right"))
	if review then
		local seen, new = Write.seen_picks(st), review == "new"
		table.insert(acts, pick_verb("seen", if new then "Keep" else "Dismiss",
			if new then "Keep " .. U.plural(#seen, "skill", "skills") .. " in Learned" else "Dismiss " .. U.plural(#seen, "fault", "faults"),
			if #seen > 0 then "kit-seen-picks=" .. Write.pick_token(st, seen) else nil, "check", " kit-quiet"))
	end
	table.insert(acts, pick_verb("delete", "Delete", "Delete " .. U.plural(#items, "item", "items"),
		if #items > 0 and fits then "kit-w-picks-delete=" .. Write.pick_token(st, items) else nil, "trash", " kit-del"))
	-- The nav row waits under this bar, so Find opens from here; picks outlast each search.
	-- A review is short, and Keep or Dismiss has the room of Find there.
	local find = if review then nil else U.el("div", { key = "find", class = "ar-btn kit-chipbar-find" .. (if st.query.text ~= "" then " is-on" else ""),
		title = "Find", attrs = { ["aria-label"] = "Find" }, actions = { click = "kit-find" } },
		{ U.icon("search"), Nav.field(st.query.text, Edit.cursor16(st.query), "", true) })
	return U.div("sph-kit-bar kit-chipbar kit-ch-ph" .. (if review then " is-review" else ""), nodes(U.div("kit-chipbar-t", lines, "t"), find,
		U.div("kit-chipbar-a", acts, "acts"), button("done", "Done", "kit-chip-clear", "kit-select")), "chipbar")
end

function V.footer(st)
	st.foot_walk = nil
	if not st.model then return {} end
	local writable = not st.model.managed_on
	local bar, slim
	if writable then
		local needs_you = not st.review and st.model.columns[st.column] ~= nil
		bar, slim = Writes.bar(st, button, "foot", needs_you)
	else
		-- It never folds (`slim`): Recent changes, which holds a folded Undo, is not open to this host.
		bar = Writes.local_bar(st, button)
	end
	-- On a phone the open item covers the list with its own verbs: the chips' foot waits under it,
	-- and so does the picks' bar, which the Mac draws beside the item.
	local chipbar = if writable and not st.selected then chip_bar(st) else nil
	if bar and st.selected and (st.write.picked or st.chip_extra) and not st.write.request then bar.p.class ..= " kit-ch-dk" end
	if chipbar then
		-- The phone shows the chips' foot; the Mac keeps today's bar.
		if bar then bar.p.class ..= " kit-ch-dk" end
		slim = false
	end
	-- A new change shows its line. A phone folds it into the history button when the reader does something
	-- else: a press outside it (`kit-undo-fold`; a scroll starts with one) or UNDO_FOLD_MS. The Mac keeps it.
	local change = st.local_undo or (st.undo and (st.undo.receipt or st.undo.id))
	if change ~= st.undo_shown then
		st.undo_shown, st.undo_folded = change, nil
		if change and st.api.timer then
			st.api.timer(UNDO_FOLD_MS, function()
				if st.undo_shown == change and st.active and not st.undo_folded then st.undo_folded = true; st.callbacks.render() end
			end)
		end
	end
	if bar and slim then
		if st.undo_folded then bar.p.class ..= " is-folded"
		-- An open item's bar holds this Undo, so a press there is not the reader leaving the line.
		elseif not st.selected then bar.p.actions = { outside = "kit-undo-fold" } end
	end
	-- A phone has two rows in one box: the bar, then the sphere row, whose
	-- name opens the spheres (Kit display holds the source verbs).
	-- is-find: with the keyboard up, the Undo line gives its room to the list.
	-- The Mac shows the bar alone.
	local srow = sphere_row(st)
	-- Tab walks the bar's buttons after the body's (`V.walk`).
	if bar then
		st.foot_walk = Walk.collect(st, bar, "", {})
		for _, entry in st.foot_walk do entry.fixed = true end
	end
	return { U.div("kit-foot" .. (if chipbar then " is-chip" else "") .. (if st.find then " is-find" else ""),
		nodes(bar, chipbar, srow), "kit-foot") }
end

function V.floating(st)
	return if st.display then display(st, true) else nil
end

local function field(label, body, key, mono)
	return U.div("kit-field", { U.text("kit-fl", label, "l"), U.text("kit-ro" .. (if mono then " is-mono" else ""), body, "v") }, key)
end

-- A sheet closes by its outside act: a tap outside, esc, or the phone's pull.
-- With no verb the sheet has no foot. One layer serves every client, and the
-- pane's size is the size of the client that used it last, so the sheet does
-- not choose its side from it: it is a centred card, and Tern draws every
-- overlay on the phone as a bottom sheet (`.sf-overlay.ph`, with the pull).
local function overlay(key, title, icon, close, children, foot, compact)
	local verbs = #foot > 0
	local panel = U.node("overlay", {
		key = key, role = "kit-sheet", anchor = "center",
		size = if compact then "sm" else "md", head = title, icon = icon, modal = true,
		actions = { outside = close }, foot = if verbs then "layer.scrim." .. key .. ".foot" else nil,
	}, { U.div("ar-sheet-b kit-sheet", children, "body"), if verbs then U.div("ar-sheet-f kit-acts", foot, "foot") else nil })
	return U.node("col", nil, { U.div("ar-sheet-layer kit-layer", { panel }, "scrim") })
end
V.overlay = overlay

local TOUR = {
	{ "What Kit shows", "Choose a sphere to see which skills, rules and tools its projects can load. Select an item to see where it comes from." },
	{ "New learned skills", "Learned skills are available across projects. Select Keep to leave a skill in Learned. It returns to the review if the file changes." },
	{ "Move to…", "Move a skill to a bundle when only the projects that use that bundle need it. Pick several items to move them together. The change applies at once; Undo takes it back." },
}

-- Move to secrets and Use Keychain entry need a value in an MCP server's env
-- or headers; without a Kit key, the first step is to set one up.
local function secret_actions(st, panel, foot)
	if panel.kind ~= "rule-secret" then return foot end
	local finding = Write.secret_finding(st, panel.path, panel.line, panel)
	if not (finding and finding.server) then return foot end
	local key = Write.secret_key(st)
	local value = Write.secret_value(finding)
	if key and not key.present then
		table.insert(foot, button("setup", "Set up secrets on this host", if not st.write_busy then "kit-w-secret-setup" else nil, "is-primary"))
	elseif not st.model.managed_on then
		table.insert(foot, button("keychain", "Use Keychain entry", if not st.write_busy then "kit-w-secret-keychain=" .. value else nil))
		table.insert(foot, button("move", "Move to secrets", if not st.write_busy then "kit-w-secret-move=" .. value else nil, "is-primary"))
	end
	return foot
end

local function kit_hint(st)
	local step = Kit.tour_step(st)
	if step then
		local copy = TOUR[step]
		return overlay("kit-tour", copy[1], "table", "kit-tour-dismiss", {
			U.div("kit-ib", {
				U.text("kit-fl", "Kit tour · " .. step .. " of " .. #TOUR, "step"),
				U.text("kit-ro", copy[2], "copy"),
			}, "guide"),
		}, nodes(button("dismiss", "Skip tour", "kit-tour-dismiss"),
			if step > 1 then button("back", "Back", "kit-tour-back") else nil,
			button("next", if step < #TOUR then "Next" else "Done", "kit-tour-next", "is-primary")), true)
	end
	if st.tip then
		return overlay("kit-hint", "Kit hint", "info", "kit-info-close", {
			U.div("kit-ib", hint_body(st), "guide"),
		}, { button("tour", "Show the tour", if Kit.can_start_tour(st) then "kit-tour-show" else nil, "is-primary") }, true)
	end
	return nil
end

-- A sphere's chip under Who gets it: the state's mark and the sphere's name. The state is in its
-- label and its tip. A tap turns the item off or on there at once (Undo takes it back); a chip that
-- needs a choice (a restriction, a pattern) opens the choices instead (kit_write `kit-w-cell-quick`).
local function who_chip(st, item, value, sphere)
	local reach = Model.cell(item, sphere)
	-- A namespace gets it under another name.
	local namespaced = reach.loaded_as ~= nil
	-- A sphere that does not get it: the tap gives it (kit_write `give`), and the chip shows a plus.
	local takes, give = Write.cell_takes(st, item, sphere)
	-- Stamped with the item and the column, as a cell is: a scan that reorders them drops a late tap.
	local action = if takes then "kit-w-cell-row=" .. value .. ":" .. sphere.index
		-- A ? with no sheet: a tap says why, as a phone shows no tip.
		elseif reach.label == "Varies by project" then "kit-why=" .. value
		else nil
	local staged, pending = Writes.deny_mark(st, item, sphere)
	local tone = if pending then (if staged == "open" then "on" else "off")
		elseif reach.tone == "absent" or give then "none" elseif namespaced then "on" else TONES[reach.tone] or reach.tone
	local said = if pending then (if staged == "open" then "loads after this change" else "denied after this change")
		elseif give or (reach.plain and reach.tone == "off") then "does not load"
		else said_words(reach)
	local icon = if pending then (if staged == "open" then "check" else STATE_ICONS.deny)
		elseif give then "plus" elseif reach.tone == "open" then "check" else closed_icon(reach)
	-- omp skips a broken item's file: a fault, not a plain "does not get it".
	if icon == "circle-dashed" and reach.tone == "off" and not reach.plain and item.proactive_fault then icon = "warn" end
	local mark = if namespaced and not pending then U.el("span", { key = "ns", class = "kit-half" }) else U.icon(icon)
	local title = if give and not pending then "Give to " .. sphere.name
		else sphere.name .. ": " .. (if pending then said else reach.reason or reach.label)
	-- The chip is a toggle: pressed while the sphere gets the item.
	local cell_act = takes and action
	local name = item.name .. " in " .. sphere.name .. ": " .. said
		.. (if cell_act and pending then waiting_words(st, item, sphere)
			elseif cell_act then ". " .. press_words(st, item, sphere, give, false)
			elseif action then ". Press for the reason" else "")
	local pressed = if pending then staged == "open" else reach.tone == "open" or reach.tone == "namespace"
	return U.el(if action then "button" else "span", { key = "c" .. sphere.index,
		class = "sph-kit-chip is-" .. tone .. (if pending then " is-pending" elseif staged then " is-flip" else ""),
		title = title, attrs = { ["aria-label"] = name, ["aria-pressed"] = if cell_act then tostring(pressed) else nil },
		actions = if action then { click = action } else nil,
	}, { mark, U.text("", sphere.name, "name") })
end

-- One line for each cause that a chip's mark alone does not say, directly under the chips, in plain
-- words, with the full reason in its tip.
local function causes(st, item)
	local model = st.model
	local order, by, checked = {}, {}, 0
	for _, sphere in model.columns do
		if sphere.checked then checked += 1 end
		if Writes.deny_mark(st, item, sphere) then continue end
		local reach = Model.cell(item, sphere)
		local text, varies = nil, false
		if reach.loaded_as then text = "Loads as " .. reach.loaded_as
		elseif reach.tone == "deny" then
			-- Kit's own "Off in <sphere>" list says no more than the mark.
			if reach.list ~= "Off in " .. sphere.name then text = reach.list .. " denies " .. (reach.pattern or "it") end
		elseif reach.tone == "restricted" then text = reach.list .. " does not allow it"
		elseif reach.tone == "unknown" then
			-- The ?'s tip and label say that it varies; a chip with no sheet shows the line after a tap.
			varies = reach.label == "Varies by project"
			text = if not varies then reach.reason or "Kit could not check it" elseif st.why == item.key then "varies" else nil
		elseif reach.tone == "lost" then text = reach.reason
		elseif reach.tone == "off" and not reach.file and not reach.plain then
			text = if reach.reason == "Disabled in omp settings" then "omp settings turn it off" else reach.reason
		end
		if not text then continue end
		local group = by[text]
		if not group then
			group = { text = text, varies = varies, spheres = {}, names = {}, full = reach.full or Model.reach(item, sphere) }
			by[text] = group
			table.insert(order, group)
		end
		table.insert(group.spheres, sphere)
		table.insert(group.names, sphere.name)
	end
	local lines = {}
	for i, group in order do
		local names = table.concat(group.names, ", ")
		local text = if group.varies then names .. (if #group.names == 1 then " has" else " have")
				.. " no projects folder, so it varies by project"
			-- A cause in every sphere that Kit checked needs no names.
			elseif checked > 1 and #group.names == checked then group.text
			else group.text .. " in " .. names
		table.insert(lines, U.el("div", { key = "why-" .. i, class = "kit-reason", title = group.full, text = text }))
	end
	return lines
end

-- The notices of an item that the Mac draws under its row: a phone, or a pane where the item covers
-- the table, shows them in the details. A broken skill's cause is a reason line already.
local function detail_notices(st, item)
	local out = {}
	for _, index in item.proactive or {} do
		if st.model.row_notices[index].kind == "broken-skill" then continue end
		local key, title, detail, icon, label, act, more = row_notice_parts(st, index, item)
		if key then table.insert(out, notice_line(key .. "-d", title, detail, icon, label, act, true, more)) end
	end
	return out
end

-- A folder's name, the last part of its path.
local function leaf(path)
	return path:match("([^/]+)/*$") or path
end

-- What omp's check of the picked folder found, in one short line; the tip has the folder and omp's reason.
local function check_line(st, item)
	local result = st.project_result
	if st.project_pending then
		return U.div("kit-check-line", { U.wait_spinner("Checking with omp"), U.text("kit-o", "Checking", "t") }, "check-result")
	end
	if not result or result.typed ~= st.project.text then return nil end
	local cell, name = result.cell, leaf(result.path)
	-- A list that only this folder's entry uses: say where the deny holds, not how a list works.
	local own = cell.tone == "deny" and cell.list and table.find(result.own_lists or {}, cell.list)
	local where = Model.short(result.path, st.model.home)
	local title = if own then "Off in " .. where .. " and its subfolders. The project's entry in the spheres file sets this."
		else where .. ": " .. (cell.reason or "No reason from omp")
	local text = if cell.tone == "open" then "Loads in " .. name
		elseif cell.tone == "namespace" then "Loads in " .. name .. " as " .. cell.loaded_as
		elseif cell.tone == "deny" then "Denied in " .. name .. (if own then "" else " by " .. cell.list)
		elseif cell.tone == "restricted" then "Not allowed in " .. name .. " by " .. cell.list
		elseif cell.tone == "unknown" then "Kit could not check " .. name
		elseif cell.tone == "lost" then cell.reason .. " in " .. name
		else "Not loaded in " .. name
	return U.el("div", { key = "check-result", class = "kit-check-line", title = title, text = text })
end

-- Folded to one line. Open: the entries that deny the item in a project, then the project folders of
-- the spheres that get it (the one in view first), and a field for any other folder. A picked folder, or ⏎ in the field, is checked with
-- omp; the verb shows for a project below a sphere's projects folder.
local function projects_block(st, item)
	local model = st.model
	local entries, more = item.project_denies or {}, item.projectDenyMore or 0
	-- A project can load an item even when no sphere exists.
	local checks = model.omp.status == "ready" and item.group.kind ~= "shelf" and item.kind ~= "extension"
	local spheres = if checks then Model.project_spheres(model, item, st.column) else {}
	if not checks and #entries == 0 and more == 0 then return nil end
	local open = st.projects_open == true
	-- Several lists can deny the item in one project, each with its own row below.
	local folders = {}
	for _, entry in entries do if not table.find(folders, entry.project) then table.insert(folders, entry.project) end end
	local denied = #folders + more
	local summary = if denied == 0 then nil
		elseif more == 0 and denied <= 2 then "off in " .. leaf(folders[1]) .. (if folders[2] then ", " .. leaf(folders[2]) else "")
		else "off in " .. U.plural(denied, "project", "projects")
	local label = "Projects" .. (if summary then ", " .. summary else "")
	local head = U.el("button", { key = "projects", class = "kit-proj-h", title = label,
		attrs = { ["aria-label"] = label, ["aria-expanded"] = tostring(open) }, actions = { click = "kit-projects" } }, nodes(
		U.icon(if open then "chev" else "chev-r"), U.text("kit-proj-t", "Projects", "t"),
		if summary then U.text("kit-o", summary, "off") else nil))
	if not open then return U.div("kit-field kit-proj", { head }, "projects-box") end
	local request = st.write.request
	local kids = { head }
	-- A project verb that waits behind another write (`Write.act`).
	local function waits(folder)
		for _, row in st.cell_queue or {} do
			if row.draft and row.key == item.key and row.draft.inProjects[1] == folder then return "queued" end
		end
		return nil
	end
	local takes = Write.takes(st)
	for i, entry in entries do
		local where = Model.short(entry.project, model.home)
		local lift = entry.lift and Write.can_deny(item)
		local flying = lift and st.write_busy and request and request.op == "lift" and request.path == item.path
			and request.inProjects and request.inProjects[1] == entry.project
		table.insert(kids, U.div("kit-pd", nodes(U.icon(STATE_ICONS.deny),
			U.text("kit-pd-l", "Off in " .. where .. (if entry.lift then "" else " · list " .. entry.list), "l"),
			if lift then project_button("on", "Allow", "check", if flying or not takes then nil
				else "kit-w-project-lift=" .. Write.project_value(st, item, Write.project_lift_value(entry)),
				"Allow " .. item.name .. " in " .. where, flying or waits(entry.project)) else nil), "pd" .. i))
	end
	if more > 0 then
		table.insert(kids, U.div("kit-pd", { U.icon(STATE_ICONS.deny),
			U.text("kit-pd-l", "Off in " .. more .. " more " .. (if more == 1 then "project" else "projects"), "l") }, "pd-more"))
	end
	-- An entry that the reply only counts has no row: a check of its folder still lifts it.
	if checks then
		for _, sphere in spheres do
			local choices = project_choices(st, sphere)
			if choices then table.insert(kids, U.div("kit-proj-s", { U.text("kit-fl", sphere.name, "l"), choices }, "s" .. sphere.index)) end
		end
		table.insert(kids, U.div("kit-field", { textfield(st.project, "project", "/path/to/project", true) }, "project-field"))
		local line = check_line(st, item)
		if line then table.insert(kids, line) end
		-- The verb follows the folder field, and its apply checks that folder with omp as Kit plans it
		-- (kit_write `project_action`).
		local change = Write.can_deny(item) and Write.project_action(st, item)
		-- The list above already offers Allow for the same list of an entry the scan found at this folder.
		if change and change.act == "kit-w-project-on" then
			for _, entry in entries do
				if entry.lift and entry.list == change.list and entry.project == change.path then change = nil; break end
			end
		end
		if change then
			local off = change.act == "kit-w-project-off"
			local where = Model.short(change.path, model.home)
			local flying = st.write_busy and request and request.path == item.path and request.inProjects
				and request.inProjects[1] == change.path
			table.insert(kids, U.div("kit-seg", { project_button("project",
				(if off then "Deny in " else "Allow in ") .. leaf(change.path), if off then STATE_ICONS.deny else "check",
				if flying or not takes then nil else change.act .. "=" .. Write.project_value(st, item, change.path),
				(if off then "Deny " else "Allow ") .. item.name .. " in " .. where, flying or waits(change.path)) }, "project-change"))
		end
		-- A check that failed, or a project verb whose check shows no change there: at the control.
		if st.project_error then table.insert(kids, U.text("kit-write-error", st.project_error, "check-error")) end
	end
	return U.div("kit-field kit-proj is-open", kids, "projects-box")
end

item_detail = function(st)
	local model = st.model
	local item = model.items[model.by_key[st.selected]]
	if not item then return nil end
	local value = st.stamp .. ":" .. item.index
	local col = model.columns[st.column]
	local cell = col and Model.cell(item, col)
	local weight = (cell and cell.tokens) or item.tokens
	local context_text = if weight then tokens(weight) .. " tokens" .. (if item.kind == "mcp" then " from cached tools" else "")
		elseif item.kind == "mcp" then "Context unknown: no cached tools" else "Context unknown"
	-- What it is and where it lives, then its file on a line of its own.
	local children = nodes(
		U.div("kit-meta", {
			U.text("kit-meta-k", (KIND_NAMES[item.kind] or "Item") .. " in " .. item.group.label .. " · " .. context_text, "source"),
			U.text("kit-meta-p", Model.short(item.path, model.home), "path"),
		}, "source"))
	local shelf = item.group.kind == "shelf"
	local chips, gets, checked = {}, false, true
	for _, sphere in model.columns do
		local reach = Model.cell(item, sphere)
		gets = gets or reach.tone == "open" or reach.tone == "namespace"
		checked = checked and reach.tone ~= "unknown"
		-- A Shelf item: the chips are the spheres that can give it.
		if shelf and not (Write.left_out(item, sphere) and Write.give_count(st, item, sphere) > 0) then continue end
		table.insert(chips, who_chip(st, item, value, sphere))
	end
	local nobody = not shelf and #model.columns > 0 and checked and not gets
	local reach = nodes(U.text("kit-fl", if nobody then "Who gets it · No sphere" else "Who gets it", "l"),
		if shelf then U.el("div", { key = "shelf", class = "kit-reason", text = "On the Shelf: no sphere gets it" }) else nil,
		if #chips > 0 then U.div("kit-chips", chips, "chips") else nil)
	if not shelf then
		for _, line in causes(st, item) do table.insert(reach, line) end
	end
	-- Items of the same name: for the sphere in view only, as one line in every sphere would repeat.
	local same = if col then twins(item, col) else {}
	if #same > 0 then
		local names, paths = {}, {}
		for _, twin in same do
			table.insert(names, twin.group.label .. "'s " .. twin.name)
			table.insert(paths, Model.short(twin.path, model.home))
		end
		table.insert(reach, U.el("div", { key = "twin", class = "kit-reason", title = table.concat(paths, "\n"),
			text = col.name .. " also loads " .. table.concat(names, ", ") }))
	end
	-- Another list for the sphere in view: a quiet link, not a drawer on every tap.
	-- A sphere that does not get it has no list to change.
	if col and Write.can_deny(item) and (cell == nil or cell.tone ~= "absent") then
		table.insert(reach, U.div("kit-acts kit-links", { dimmed(button("other-list", "Other list…",
			"kit-w-cell-pick=" .. value .. ":" .. col.index, "kit-link"), st.write_busy) }, "other-list"))
	end
	local who = U.div("kit-field kit-who", reach, "reach")
	table.insert(children, who)
	local notices = detail_notices(st, item)
	-- An item Kit can change shows its fields as fields: each saves when the reader leaves it.
	if Write.can_edit(item) and not model.managed_on then
		local fields = Writes.fields(st, item, button, textfield, field)
		if fields then table.insert(children, fields) end
	elseif item.description then table.insert(children, field("Description", item.description, "description")) end
	local owner = Model.owner(item.owner or item.group.owner)
	if owner then table.insert(children, field("Source owner", owner, "owner")) end
	if item.owner_stale then table.insert(children, field("Source changed", "Check the source owner again.", "owner-stale")) end
	if item.notice then table.insert(children, field("Scan notice", Model.tilde(item.notice, model.home), "notice")) end
	if item.unavailable then
		table.insert(children, field("Not on this host",
			"omp-devbox-sync left this server out of the copy omp loads here, because its secret stays on the managing host.", "unavailable"))
	end
	local secret = Write.secret_item(st, item)
	if secret then
		table.insert(children, field(Write.SECRET_STATES[secret.state],
			Write.SECRET_REASONS[secret.reason] or (secret.name or (secret.keychain and secret.keychain.service) or ""), "secret"))
	end
	local problem = item.kind == "mcp" and not item.unavailable and Write.secret_problem(st)
	if problem then table.insert(children, field("Secrets on this host", problem, "secret-problem")) end
	-- Another host's Kit still sets up this host's key and shows its recipient for the owner to add.
	local key = item.kind == "mcp" and not item.unavailable and (Write.can_item(item) or (item.read_only and item.path:sub(1, 1) == "/")) and Write.secret_key(st)
	if key and key.present and key.recipient then
		table.insert(children, field("This host's recipient", key.recipient, "recipient", true))
	end
	local projects = projects_block(st, item)
	if projects then table.insert(children, projects) end
	-- The foot changes the item; these only open it somewhere, so they sit in
	-- the body, quiet, on every width.
	local links = {}
	if item.path:sub(1, 1) == "/" then
		if item.owner_stale then
			-- A full scan that runs already checks the owner again.
			table.insert(links, button("check-source", "Check source", if st.pending == "full" then nil else "kit-refresh", "kit-link"))
		elseif (item.owner and item.owner.source) or item.group.kind == "package" then
			table.insert(links, button("open-source", "Open source", "kit-source=" .. value, "kit-link"))
		else table.insert(links, button("open-editor", "Open in editor", "kit-open=" .. value, "kit-link")) end
		if not item.owner_stale and item.owner and item.owner.kind == "chezmoi" then
			table.insert(links, button("copy", "Copy chezmoi command", "kit-copy-command=" .. value, "kit-link"))
		end
		if item.kind ~= "extension" then
			local ask = button("ask", if st.callbacks.ask then "Ask an agent" else "Copy agent brief", "kit-ask=" .. value, "kit-link")
			table.insert(ask.c, 1, U.icon(if st.callbacks.ask then "sparkle" else "copy"))
			table.insert(links, ask)
		end
	end
	if key then
		local busy = st.write_busy
		if not key.present then
			table.insert(links, button("secret-setup", "Set up secrets on this host", if not busy then "kit-w-secret-setup" else nil, "kit-link"))
		elseif not model.managed_on then
			table.insert(links, button("secret-store", "Store as secret", if not busy then "kit-w-secret-store" else nil, "kit-link"))
			table.insert(links, button("secret-host", "Add a host", if not busy then "kit-w-secret-host" else nil, "kit-link"))
		end
	end
	if #links > 0 then table.insert(children, U.div("kit-acts kit-links", links, "links")) end
	-- A phone on its side sets who gets it beside the fields (kit.css); elsewhere these boxes lay nothing out.
	local at, rest = table.find(children, who), {}
	for i = #children, at + 1, -1 do table.insert(rest, 1, table.remove(children, i)) end
	-- The item's notices are about who gets it: they stay with it.
	table.insert(notices, 1, who)
	children[at] = U.div("kit-cols", { U.div("kit-col", notices, "who"), U.div("kit-col", rest, "rest") }, "cols")
	local foot = Writes.verbs(st, item, button, false)
	if Model.can_leave(st, item) then
		table.insert(foot, button("seen", if st.review == "new" then "Keep in Learned" else "Dismiss", "kit-seen=" .. value))
	end
	Writes.add_delete(st, item, button, foot)
	-- A phone's bar of the open item stands in for its foot rows: back first, then the verbs, then Undo.
	local mac = #foot > 0
	table.insert(foot, 1, button("back", "Back to the list", "kit-close", "kit-touch kit-back", "arrow-left"))
	local bar, slim = Writes.bar(st, button, "foot", false)
	if slim then
		for _, control in bar.c do
			if control.p.class and control.p.class:find("kit-undo", 1, true) then
				control.p.class ..= " kit-touch"
				table.insert(foot, control)
			end
		end
	end
	local content = U.div("kit-ib", children, "ib")
	-- A tap on the details' text or room leaves the field in use, and leaving saves it.
	local typing = st.project_focus or (st.fields and st.fields.item == item.key and st.fields.focus)
	local leave = if typing then { click = "kit-w-field-leave" } else nil
	local head = pane_head(item.name, ICONS[item.kind] or "file", "kit-close", "Close")
	head.p.actions = leave
	if Write.pending_item(st, item) then head.p.class ..= " is-pending" end
	return U.div("kit-insp kit-item-panel", {
		head,
		U.el("div", { key = "body", class = "kit-insp-b", actions = leave }, { content }),
		U.div("kit-acts kit-insp-f" .. (if mac then "" else " kit-touch"), foot, "foot"),
	}, "kit-item")
end

-- Every key of Kit, on a host with no keys sheet of its own (`own_keys`, its other keys).
local function keys_sheet(st)
	local rows = {}
	for _, list in { Keys.rows, st.callbacks.own_keys } do
		for _, row in list do
			table.insert(rows, U.div("kit-key", { U.keycap({ keys = row.keys }), U.text("kit-key-l", row.label) }, "k" .. #rows))
		end
	end
	return overlay("kit-keys", "Keys", "keyboard", "kit-keys-close", { U.div("kit-keys", rows, "keys") }, {})
end

-- A write's reply can open a sheet over the Kit hint, the display menu or a panel that the reader opened
-- meanwhile. They go, or `Kit.act` would take the sheet's presses for theirs.
local function takes_page(st)
	st.tip, st.display, st.proactive_panel = nil, nil, nil
end

local function sheet_tree(st)
	if not st.active or not st.model then return kit_hint(st) end
	if st.keys then return keys_sheet(st) end
	if st.history and not st.model.managed_on then return Writes.history(st, button, overlay) end
	if (st.secrets and st.secrets.form) or Write.secret_draft(st)
		or (st.write.plan and not st.recover_id and not (st.write.auto and st.write_busy)
			and (st.write.plan.kitFolder or st.write.request and st.write.request.op == "move-learned"))
		or st.write.form then
		takes_page(st)
		return Writes.sheet(st, button, overlay, textfield)
	end
	if not st.model.managed_on and Write.hold_sheet(st) then
		local lines, controls = Writes.bar(st, button, "sheet")
		if lines then
			takes_page(st)
			local w = st.write
			local title = if st.recovery or (st.recover_id and not st.write_busy) or st.consent_pending then "Finish the last change"
				elseif w.error and not w.plan then "Kit could not make the change"
				elseif w.plan then "Review the change" else "Planning the change"
			-- Closing cancels a draft or clears an error; a recovery must be chosen.
			local close = if st.write_busy or st.recovery or st.recover_id or st.consent_pending then nil else "kit-w-clear"
			return overlay("kit-draft-sheet", title, "pen", close, { U.div("kit-sheet-body kit-draft-lines", lines, "b") }, controls)
		end
	end
	local owner = st.model.managed_on
	if owner and st.owner_claim then
		local busy = st.owner_claim == "busy"
		return overlay("kit-owner-claim", "Manage this Kit here?", "link", if busy then nil else "kit-owner-claim-no", nodes(
			U.text("kit-ro", owner .. " stops managing this Kit once it reads this spheres file. Kit on this host can then change it.", "why"),
			if busy then U.wait_spinner("Manage here") else nil
		), {
			button("claim", "Manage here", if busy then nil else "kit-owner-claim-yes", "is-primary") })
	end
	local kept = if st.drafts_ask then Kit.kept_text(st) else {}
	if #kept > 0 then
		local rows = { U.text("kit-ro", "Kit does not show this text now. It comes back with its item or field.", "why") }
		for i, item in kept do
			for _, row in item.fields do
				table.insert(rows, U.text("kit-ro", item.name .. " · " .. row.field .. (if row.text then ": " .. row.text else ""), "kept-" .. i .. "-" .. row.field))
			end
		end
		st.drafts_shown = true
		return overlay("kit-drafts", "Unsaved text", "pen", "kit-drafts-keep", { U.div("kit-sheet-body kit-draft-lines", rows, "b") },
			{ button("discard", "Discard this text", "kit-drafts-discard=" .. st.stamp, "is-danger") })
	end
	-- A quiet Use in draws no sheet and hides none: Kit stays in use while it runs.
	if st.sources.form and not st.sources.form.quiet then return SourceView.sheet(st) end
	if st.git.form then return Git.sheet(st, button, overlay) end
	local panel = st.proactive_panel
	if panel == "suggestions" then
		-- The phone's skill suggestions, each with its verb.
		local col = st.model.columns[st.column]
		return overlay("kit-suggest", "Skill suggestions", "puzzle", "kit-proactive-close", if col then suggestions(st, col) else {}, {})
	elseif type(panel) == "table" and panel.kind == "budget" then
		-- The details of a sphere over its start budget, on the phone and in a narrow Mac pane: the items,
		-- each with its fixes. It stays with the sphere that opened it (kit_state `settle` closes it).
		local body = {}
		for _, col in st.model.columns do if col.name == panel.sphere then body = cost_warning(st, col); break end end
		return overlay("kit-budget", panel.sphere .. " · Start budget", "warn", "kit-proactive-close", body, {})
	elseif panel == "cost" then
		return overlay("kit-cost", "Spheres", "globe", "kit-proactive-close", cost_rows(st, true), {})
	elseif type(panel) == "table" and panel.kind == "stack-skills" then
		local body = { field("Project", Model.short(panel.project, st.model.home), "project", true),
			U.text("kit-ro", panel.message, "reason") }
		for i, skill in panel.skills do
			table.insert(body, notice_line("skill-" .. i, skill.name, Model.short(skill.path, st.model.home), "info",
				"Open skill", "kit-proactive-skill=" .. i))
		end
		-- Not now sets the suggestion aside in its sphere, with Undo in the foot.
		-- class-ok: kit-stack: a node key, not a class.
		return overlay("kit-stack", "Review skills", "puzzle", "kit-proactive-close", body,
			{ button("later", "Not now", "kit-stack-later=sheet") })
	elseif panel then
		local rule = panel.kind == "rule-secret"
		return overlay("kit-proactive", if rule then "Possible secret" else "MCP server failed to start",
			if rule then "warn" else "x-circle", "kit-proactive-close", nodes(
				field("File", Model.short(panel.path, st.model.home), "path", true),
				if rule and panel.line then field("Line", tostring(panel.line), "line") else nil,
				-- Two servers can hold one field name, on one line in compact JSON.
				if rule and panel.server then field("Server", panel.server .. " · " .. panel.key, "server") else nil,
				if not rule and panel.name then field("Server", panel.name, "name")
					elseif panel.category then field("Category", U.sentence(panel.category:gsub("-", " ")), "category") else nil
			), secret_actions(st, panel, nodes(if rule then button("open", "Open in editor", "kit-proactive-file") else nil)), true)
	end
	local guide = kit_hint(st)
	if guide then return guide end
	return nil
end

-- Ends a render's walk, once the sheet of this render is known (`tree`, a `V.overlay`): a sheet holds the walk
-- and its own hints, else the body's walk stands.
function V.walk(st, tree)
	local walk = st.add_menu and st.menu_walk or st.display and st.display_walk or st.body_walk
	if not tree and walk and walk == st.body_walk and not walk.sheet and st.foot_walk then
		walk = { scope = walk.scope, list = table.move(st.foot_walk, 1, #st.foot_walk, #walk.list + 1, table.clone(walk.list)) }
	end
	if tree then
		local panel = tree.c[1].c[1]
		-- A sheet owns the page, whichever it is: the presses that waited go, as a press behind it would.
		Write.drop_waiting(st)
		local form = st.write.form
		walk = { sheet = true, scope = table.concat({ "s", panel.p.key, tostring(panel.p.head),
			tostring(form and form.serial or st.write.request or ""), st.recovery and st.recovery.id or "" }, ":"),
			list = Walk.collect(st, tree, "layer", {}) }
		if st.hints_box then
			-- A project picker has both a field and choices. Read the rows already drawn,
			-- rather than asking the host for its projects a second time.
			local choices = false
			if form and not st.write_focus then
				for _, entry in walk.list do
					if entry.act and (entry.node.p.class or ""):find("sph-choice-row", 1, true) then choices = true; break end
				end
			end
			st.hints_box.c = Keys.hints(if choices then "choices"
				elseif panel.p.key == "kit-draft-sheet" and Write.must_choose(st) then "choose" else "sheet")
		end
	end
	Walk.draw(st, walk, if st.api.now then st.api.now() else nil)
end

function V.sheet(st)
	if not st then return nil end
	st.drafts_shown = nil
	local tree = sheet_tree(st)
	V.walk(st, tree)
	return tree
end

return V
