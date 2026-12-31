--!nonstrict
local Info = require("./info")
local Inventory = require("./inventory")
local Mode = require("./spheres_mode")
local Spheres = require("./spheres")
local Text = require("./textedit")
local U = require("./view_ui")

local V = { mode = Mode }
local ICON = { folder = "folder", projects_folder = "folder-plus", remote = "link", marker = "tag" }
local EMPTY = {}
Text.set(EMPTY, "")
-- A phone's bar shows at most this many spheres inline (V.bar).
local PHONE_STRIP = 3

local function orb()
	return U.el("span", { key = "orb", class = "sph-orb", attrs = { ["aria-hidden"] = "true" } })
end

local function action(tag, key, class, title, act, kids, attrs)
	attrs = attrs or {}
	attrs["aria-label"] = title
	return U.el(tag, { key = key, class = class, title = title, attrs = attrs, actions = if act then { click = act } else nil }, kids)
end

local function labeled(label, icon, tail)
	local kids = {}
	if icon then table.insert(kids, icon) end
	table.insert(kids, label)
	if tail then table.insert(kids, tail) end
	return kids
end

function V.toggle(st, reason)
	local title = if reason then "Edit spheres · Read only: " .. reason elseif st then "Done editing spheres (esc)" else "Edit spheres"
	return action("button", "edit-spheres", "ar-vm-lorder sph-toggle" .. (if st then " is-on" else ""), title,
		if st then "sph:done" else "sph:open", { orb(), U.text("ar-vm-lorder-t", "Edit spheres", "t") }, { ["aria-pressed"] = tostring(st ~= nil) })
end

local function error_node(st, control)
	local e = st.error
	if e == nil or e.control ~= control then return nil end
	return U.div("sph-error", { U.fail_glyph(true, st.error_seq), U.text("sph-error-t", e.text, "why") }, "error")
end

local function with_error(st, control, node)
	local err = error_node(st, control)
	return if err then U.div("sph-control", { node, err }, "act-" .. Mode.segment(control)) else node
end

local function checking(st, control)
	return if st.busy == control then U.wait_spinner("Checking project access") else nil
end

local function chip(st, key, add, act, class, title, tail, icon)
	return action(if act then "button" else "span", key, "sph-chip" .. (class or ""), title or Mode.signal_text(add, st.home), act,
		{ U.icon(icon or ICON[add.kind]), U.text("sph-chip-t", Mode.signal_text(add, st.home), "t"), tail })
end

local function suggestion(st, sug)
	local lit = st.draft and st.draft.suggestion == sug.id
	local tail = if not lit and sug.name then U.el("span", { key = "tail", class = "sph-tail" }, { U.icon("plus"), U.text("", sug.name, "name") }) else nil
	return chip(st, "suggest-" .. Mode.segment(sug.id), sug.add, if st.reason then nil else "sph:suggest=" .. sug.id,
		" is-suggest" .. (if lit then " is-on" else ""), "Suggested auto-add: " .. Mode.signal_text(sug.add, st.home), tail, "lightbulb")
end

local function list_title(reg, name)
	local list = reg.lists[name]
	return if list and #list.items > 0 then name .. " · " .. table.concat(list.items, ", ") else name
end

local function kit(st, sphere)
	local reg, kids = st.snap.reg, {}
	for _, kind in { "deny", "allow" } do
		for _, list in sphere[kind] do
			local title = (if kind == "deny" then "Deny: " else "Allow: ") .. list_title(reg, list)
			table.insert(kids, action("span", kind .. "-" .. Mode.segment(list), "sph-list-mark", title, nil,
				{ U.icon(if kind == "deny" then "slash-circle" else "unlock"), U.text("sph-chip-t", list, "name") }))
		end
	end
	table.insert(kids, U.ibutton("edit", "pen", (if st.reason then "View sphere " else "Edit sphere ") .. sphere.name, "sph:edit=" .. sphere.name, "sph-edit"))
	return U.div("sph-kit", kids, "kit")
end

local function group_line(st, name, sphere, suggestions, wide_kit)
	local children, chips = {}, {}
	for _, sug in suggestions or {} do table.insert(chips, suggestion(st, sug)) end
	if sphere then
		local seen = {}
		for _, add in sphere.auto_adds do
			local id = add.kind .. "|" .. add.value
			if seen[id] then continue end
			seen[id] = true
			local lit = st.draft and st.draft.remove == name and st.draft.add.kind == add.kind and st.draft.add.value == add.value
			table.insert(chips, chip(st, "add-" .. Mode.segment(id), add, if st.reason then nil else "sph:rule=" .. name .. "|" .. id,
				if lit then " is-on" else nil, "Auto-add: " .. Mode.signal_text(add, st.home)))
		end
	end
	if #chips == 0 and not sphere then return nil end
	if #chips > 0 then
		local info = if sphere then "Auto-adds in " .. name else "Suggestions for a new sphere"
		table.insert(children, action("span", "wand", "sph-wand", info, nil, { U.icon("wand") }))
		local n = if st.more[name] or st.draft and st.draft.remove == name then #chips else math.min(4, #chips)
		for i = 1, n do table.insert(children, chips[i]) end
		if n < #chips then
			local more = #chips - n
			table.insert(children, U.button("more", "+" .. more, "sph:more=" .. name, { class = "sph-more", title = "Show " .. more .. " more auto-adds" }))
		end
	end
	if wide_kit then
		table.insert(children, U.div("sph-line-fill", {}, "fill"))
		table.insert(children, wide_kit)
	end
	return if #children > 0 then U.div("sph-line", children, "line") else nil
end

local function card_signals(st, card)
	local children = {}
	for _, hit in Mode.card_signals(st, card) do
		local add, sphere = hit.add, hit.sphere
		local tail
		if sphere and sphere ~= card.group then
			local target = st.snap.names[sphere]
			local parts = { orb(), U.text("", sphere, "name") }
			if #target.deny > 0 then
				table.insert(parts, action("span", "denies", "sph-denies", "Denied here too: " .. table.concat(target.deny, ", "), nil, { U.icon("slash-circle") }))
			end
			tail = U.el("span", { key = "tail", class = "sph-tail" }, parts)
		end
		local plain = add.kind == "projects_folder"
		local title = if plain then "In the projects folder of " .. sphere elseif sphere then "Auto-add of " .. sphere else "Draft an auto-add"
		local act = if plain or st.reason then nil else "sph:signal=" .. card.id .. "|" .. hit.id
		local d = st.draft
		local lit = d and d.origin == card.id and d.add.kind == add.kind and d.add.value == add.value and d.remove == sphere
		local class = (if plain then " is-folder" else "") .. (if sphere then " is-rule" else "")
			.. (if hit.wins then " is-win" else "") .. (if lit then " is-on" else "")
		table.insert(children, chip(st, "signal-" .. Mode.segment(hit.id), add, act, class, title, tail))
	end
	return U.div("sph-signals", children, "signals")
end

function V.checkouts(st, card)
	local info = card.inventory
	local rows = { U.text("sph-checkout-reason", card.checkout_reason .. " · " .. info.source, "reason") }
	for i, dir in info.folders do
		local on = dir == card.path
		local short = Spheres.short(dir, st.home)
		local label = short .. (if info.branches[dir] then " · " .. info.branches[dir] else "")
		local what = if on then "Current checkout: " else "Choose checkout: "
		local button = U.button("checkout-" .. i, label, if on then nil else "sph:checkout=" .. card.id .. "|" .. i,
			{ class = "sph-checkout" .. (if on then " is-on" else ""), title = what .. dir })
		button.p.attrs = { ["aria-pressed"] = tostring(on) }
		table.insert(rows, button)
	end
	return U.div("sph-checkouts", rows, "checkouts")
end

function V.inventory(st, can_scan)
	local info = st.inventory
	if not info then return nil end
	local kids = {}
	if info.pending then
		table.insert(kids, U.text("", "Reading projects on this host…", "state"))
	else
		-- A pass that stopped early goes on by itself; only a lasting gap
		-- needs words and a deeper scan.
		local lasting = Inventory.lasting(info.gaps)
		local text = if #lasting > 0 then "Partial inventory: " .. table.concat(lasting, ", ")
			elseif #info.gaps > 0 then "Finding older projects…" else "Projects on " .. info.host
		table.insert(kids, U.text("", text, "status"))
		if can_scan and #lasting > 0 then table.insert(kids, U.button("rescan", "Scan again", "sph:rescan")) end
	end
	return U.div("sph-inventory", kids, "inventory")
end

local function card_node(st, ctx, card, label)
	local project, picked, preview = card.project, st.picked[card.id], Mode.preview(st)
	local dest = preview.moves[card.id]
	local head = {
		U.el("span", { key = "pick", class = "sph-pick" }, { if picked then U.icon("check") else nil }),
		U.text("ar-pname", label, "title"),
	}
	if card.inventory.disambiguate then head[2].p.title = card.inventory.disambiguate end
	local tile = st.source.tile(ctx, project.name, label)
	if tile then table.insert(head, 2, tile) end
	if st.find then table.insert(head, U.tap_field("sph-keep", "preserve")) end
	if card.pin ~= nil then
		table.insert(head, action("span", "pin", "sph-pin", "Placed by hand in " .. Mode.label(card.group), nil, { U.icon("pin") }))
	end
	local move = st.source.move_control and st.source.move_control(st, card)
	if move then table.insert(head, move) end
	if project.repo and not st.reason then
		-- A card Discovery found: Hide writes `repo-out:` (lib/repo_projects.luau).
		table.insert(head, U.ibutton("hide", "eye-off", "Hide " .. label, "sph:hide=" .. project.cwd, "sph-bulb"))
	end
	if dest then
		local name = Mode.label(dest)
		table.insert(head, action("span", "dest", "sph-dest", "Would move to " .. name, nil, { U.icon("arrow-right"), U.text("", name, "name") }))
	end
	local cls = "ar-pbox is-bare sph-card is-c" .. st.source.color(ctx, project)
		.. (if picked then " is-picked" else "") .. (if dest then " is-moving" elseif preview.matches[card.id] then " is-matching" else "")
	local kids = { action("div", "head", "ar-phead sph-card-head", (if picked then "Picked: " else "Pick ") .. label,
		"sph:pick=" .. card.id, head, { role = "button", ["aria-pressed"] = tostring(picked == true) }) }
	if picked or st.draft and st.draft.origin == card.id then
		table.insert(kids, V.checkouts(st, card))
		table.insert(kids, card_signals(st, card))
	end
	return U.el("div", { key = card.id, class = cls, motionKey = card.id }, kids)
end

local function grid(st, ctx, cards, key, path, draw)
	local children = {}
	for _, item in cards do
		local card, label = item.card, item.label
		if Mode.shown(st, card, label) then
			table.insert(children, card_node(st, ctx, card, label))
			if not st.reason then draw.cards[path .. "." .. key .. "." .. card.id] = card.id end
		end
	end
	if #children == 0 then return nil end
	return U.el("div", { key = key, class = "sph-grid", drag = if st.reason then nil else "sph:card-drag" }, children)
end

-- A sphere's own logo (`ctx.sphere_logos`: image blob ids by sphere name).
local function sphere_logo(ctx, name)
	local blob = ctx.sphere_logos and ctx.sphere_logos[name]
	return if blob then U.logo(blob) else nil
end

local function group(st, ctx, name, cards, sphere, suggestions, path, draw)
	local other = name == Mode.OTHER
	local key = "g-" .. name
	local id = path .. "." .. key
	local folded = Mode.folded(st, name)
	local count = #cards
	local label = Mode.label(name)
	local title = (if folded then "Show " else "Fold ") .. label
	local head_kids = {
		action("div", "fold", "sph-fold", title, "sph:fold=" .. name,
			{ U.div("sph-fold-title", labeled(U.text("ar-pgname", label, "name"), if sphere then sphere_logo(ctx, name) else nil,
				U.icon(if folded then "chev-r" else "chev")), "title"),
				U.text("ar-pgcount", if count > 0 or Mode.empty_known(st, sphere) then U.plural(count, "project", "projects") else "…", "count") },
			{ role = "button", ["aria-expanded"] = tostring(not folded) }),
	}
	if st.busy and st.busy == "head:" .. name then table.insert(head_kids, checking(st, st.busy)) end
	if sphere then
		local compact = kit(st, sphere)
		compact.p.class ..= " is-compact"
		table.insert(head_kids, compact)
		if not st.reason then draw.heads[id] = name end
	elseif #st.snap.suggestions > 0 and not st.reason then
		local n = #st.snap.suggestions
		table.insert(head_kids, action("button", "bulb", "sph-bulb", U.plural(n, "suggestion", "suggestions"), "sph:suggest",
			{ U.icon("lightbulb"), U.text("", tostring(n), "count") }))
	end
	local main, repos = {}, {}
	for _, item in cards do
		if other and item.card.project.repo then table.insert(repos, item) else table.insert(main, item) end
	end
	local head = U.div("ar-pghead sph-head" .. (if other then " is-none" else ""), head_kids, "head")
	local wide_kit = if sphere then kit(st, sphere) else nil
	if wide_kit then wide_kit.p.class ..= " is-wide" end
	local content = {}
	local err = error_node(st, "head:" .. name)
	if err then table.insert(content, err) end
	local line = group_line(st, name, sphere, suggestions, wide_kit)
	if line then table.insert(content, line) end
	if not folded then
		local body = grid(st, ctx, main, "cards", id .. ".body", draw)
		if body then table.insert(content, body) end
		if #repos > 0 then
			local open, forced = Mode.repos_visible(st)
			local what = U.plural(#repos, "repository", "repositories")
			table.insert(content, action(if forced then "div" else "button", "repos-toggle", "sph-repos",
				if forced then what else (if open then "Fold " else "Show ") .. what, if forced then nil else "sph:repos",
				{ U.icon("branch"), U.text("", what, "t"), if forced then nil else U.icon(if open then "chev" else "chev-r") },
				{ ["aria-expanded"] = tostring(open) }))
			if open then
				local rows = grid(st, ctx, repos, "repos", id .. ".body", draw)
				if rows then table.insert(content, rows) end
			end
		end
		local hidden = Mode.hidden(st)[name]
		if hidden and #hidden > 0 then
			local open = st.hidden_open[name] == true
			local what = #hidden .. " hidden"
			table.insert(content, action("button", "hidden-toggle", "sph-repos", (if open then "Fold " else "Show ") .. "the hidden cards",
				"sph:hidden=" .. name, { U.icon("eye-off"), U.text("", what, "t"), U.icon(if open then "chev" else "chev-r") },
				{ ["aria-expanded"] = tostring(open) }))
			if open then
				local chips = {}
				for _, path in hidden do
					local base = string.match(path, "([^/]+)$") or path
					table.insert(chips, action(if st.reason then "span" else "button", "show-" .. path, "sph-chip", "Show " .. Spheres.short(path, st.home) .. " again",
						if st.reason then nil else "sph:show=" .. path, { U.icon("eye"), U.text("sph-chip-t", base, "t") }))
				end
				table.insert(content, U.div("sph-signals", chips, "hidden"))
			end
		end
	end
	if not st.reason then draw.groups[id] = name end
	return U.el("div", { key = key, class = "ar-pgroup sph-group" .. (if folded then " is-folded" else ""),
		drop = if st.reason then nil else "sph:drop" }, { head, U.div("sph-group-body", content, "body") })
end

function V.board(st, ctx, head, sort)
	local draw = { cards = {}, groups = {}, targets = {}, typing = {}, heads = {}, order = {} }
	for _, sphere in st.snap.reg.spheres do table.insert(draw.order, sphere.name) end
	local order_key = "spheres:" .. table.concat(draw.order, "|")
	draw.order_id = "main.app.body.projects.inner." .. order_key
	st.draw = draw
	local boxes, by = {}, {}
	-- Focus limits the board, not the draft or access inputs.
	local view = ctx.focus_view and ctx.focus_view.spheres
	local members = if view then {} else nil
	if members then for _, name in view do members[name] = true end end
	for _, card in st.snap.cards do
		if members and card.which.display and not members[card.which.display] and not st.picked[card.id] then continue end
		table.insert(boxes, card)
	end
	sort(boxes)
	for _, card in boxes do
		local label = st.source.label(ctx, card.project.name)
		local bucket = by[card.group]
		if bucket == nil then bucket = {}; by[card.group] = bucket end
		table.insert(bucket, { card = card, label = label })
	end
	local suggestions = {}
	for _, sug in st.snap.suggestions do
		local name = sug.sphere or Mode.OTHER
		local list = suggestions[name]
		if list == nil then list = {}; suggestions[name] = list end
		table.insert(list, sug)
	end
	local spheres = {}
	for _, sphere in st.snap.reg.spheres do
		local name = sphere.name
		-- The container key carries the order from the lift to the release.
		table.insert(spheres, group(st, ctx, name, by[name] or {}, sphere, suggestions[name], draw.order_id, draw))
	end
	table.insert(head.c, Info.mark(st.ui, "spheres-about", "About editing spheres", {
		"Auto-adds take projects that match a folder, Git remote, or marker file, now and later.",
		"Pick projects and choose a sphere, or drag them there. Auto gives them back to the auto-adds.",
		if st.source.standalone then "Tap a dashed chip to preview a suggestion. Spheres asks before it lifts a deny."
			else "Tap a dashed chip to preview a suggestion. Simul asks before it lifts a deny.",
	}, { class = "sph-about", action = if Mode.can_tour(st) then { label = "Show the tour", act = "sph:tour-show" } else nil }))
	local kids = { head, U.el("div", { key = order_key, class = "sph-spheres", drag = if st.reason then nil else "sph:order" }, spheres) }
	local other_hidden = Mode.hidden(st)[Mode.OTHER]
	if by[Mode.OTHER] or suggestions[Mode.OTHER] or other_hidden then
		table.insert(kids, group(st, ctx, Mode.OTHER, by[Mode.OTHER] or {}, nil, suggestions[Mode.OTHER], "main.app.body.projects.inner", draw))
	end
	-- A file that cannot be read has no spheres to show, not none.
	if #spheres == 0 and not st.view.link_issue and st.snap.reg.problems[1] == nil then
		table.insert(kids, 2, U.first_sphere(if st.reason or st.busy then nil else "sph:new"))
	end
	if st.reason then table.insert(kids, 2, U.div("sph-read-only", { U.icon("lock"), U.text("", "Read only · " .. st.reason, "why") }, "read-only")) end
	local inventory = V.inventory(st, true)
	if inventory then table.insert(kids, 2, inventory) end
	return U.keep_scroll("ar-projects is-grouped sph-board", kids, "projects", st.find == true)
end

local function input(key, buf, placeholder, class, title)
	return U.node("input", { key = key, role = class, title = title or placeholder, placeholder = placeholder,
		text = buf.text, cursor = Text.cursor16(buf), anchor = Text.anchor16(buf) })
end

local function find(st)
	local kids = { U.icon("search"), input("field", st.query, if st.find then "Find projects" else "", "sph-find-field", "Find projects") }
	if not st.find then table.insert(kids, U.text("sph-find-label", "Find", "label")) end
	if st.find then table.insert(kids, U.ibutton("clear", "x", "Close Find", "sph:find-close", "sph-find-clear")) end
	return U.div("sph-find" .. (if st.find then " is-open" else ""), kids, "find")
end

local function target(st, t, enabled, droppable, strip_key)
	local key, dest = "to:" .. t.key, "sph:to=" .. t.key
	local class = "ar-btn sph-target" .. (if t.lead then " is-on" else "") .. (t.class or "")
		.. (if t.current then " is-current" elseif not enabled then " is-off" else "")
	local title = (if st.draft then "Auto-add to " else "Move to ") .. t.label
	if t.key == Mode.AUTO then title = "Let auto-add place the projects again" end
	if t.key == Mode.OTHER then title = "Keep in Other; matching denies still apply" end
	if t.key == Mode.NEW then title = "Name a new sphere" end
	if t.key == Mode.TARGETS then title = "Choose a sphere by name" end
	if t.current then title = t.label .. " · Current" end
	local active = enabled and not st.busy
	local node = action("button", key, class, title, if active then dest else nil,
		labeled(U.text("ar-btn-l", t.label, "t"), if t.sphere then orb() elseif t.icon then U.icon(t.icon) else nil))
	if active and (t.key == Mode.NEW or t.key == Mode.TARGETS) then
		node.p.class ..= " ar-keep-control"
		table.insert(node.c, U.tap_field("ar-keep-tap", "trigger"))
		st.draw.typing["main.app.row." .. strip_key .. "." .. key .. ".trigger.editor"] = true
	end
	local wait = checking(st, key)
	if wait then table.insert(node.c, wait) end
	if droppable then
		node.p.drop = "sph:drop"
		st.draw.targets["main.app.row." .. strip_key .. "." .. key] = t.key
	end
	return node
end

function V.bar(st)
	local d, kids, strip = st.draft, {}, {}
	if st.strip_draft ~= d then
		st.strip_draft = d
		st.strip_revision = (st.strip_revision or 0) + 1
	end
	local strip_key = if st.strip_revision then "strip-" .. st.strip_revision else "strip"
	local undo = st.undo[#st.undo]
	if undo then
		local act = if st.reason or st.busy then nil else "sph:undo"
		table.insert(kids, action("button", "undo", "ar-btn sph-undo", "Undo: " .. undo.label .. " (u)", act,
			{ checking(st, "undo") or U.icon("undo"), U.text("ar-btn-l", "Undo", "l") }))
	end
	local live = d ~= nil or #st.picks > 0
	if live then
		-- Clears the draft first, then the picks, as esc does.
		local n = #st.picks
		local label = if d or n == 0 then nil else U.text("ar-btn-l", n .. " picked", "l")
		table.insert(kids, action("button", "clear", "ar-btn sph-clear", if d then "Cancel this draft (esc)" else "Clear picks (esc)",
			if st.busy then nil else "sph:clear", { U.icon("x"), label }))
	end
	local strip_class = "sph-strip"
	if d and d.remove then
		table.insert(strip, chip(st, "remove", d.add, nil, " is-on"))
	else
		local count = #st.snap.reg.spheres
		local many = count > Mode.STRIP
		local can_drop = d == nil and st.reason == nil and not st.busy
		if d then table.insert(strip, U.div("sph-arrow", { U.icon("arrow-right") }, "arrow")) end
		local targets = Mode.targets(st)
		local function offer(t)
			table.insert(strip, target(st, t, live and not t.current and st.reason == nil, can_drop, strip_key))
		end
		for _, t in targets do if t.lead then offer(t) end end
		local shown = 0
		for _, t in targets do
			if t.sphere and not t.lead and (not many or shown < Mode.INLINE) then
				shown += 1
				offer(t)
			end
		end
		-- A phone with more than PHONE_STRIP spheres shows this one button
		-- instead of the inline spheres, Other and New (styles/spheres-edit.css).
		local sheet = count > PHONE_STRIP
		if sheet then strip_class ..= " is-many" end
		if many or sheet then
			local n = #st.picks
			local label = if d then "Auto-add to…" elseif n > 0 then "Move " .. n .. " to…" else "Move to…"
			offer({ key = Mode.TARGETS, label = label, class = " sph-target-sheet" .. (if many then "" else " is-phone-only") })
		end
		for _, t in targets do if not t.sphere and not t.lead then offer(t) end end
	end
	table.insert(kids, U.div(strip_class, strip, strip_key))
	table.insert(kids, find(st))
	if d then
		if d.suggestion then table.insert(kids, U.ibutton("dismiss", "eye-off", "Dismiss this suggestion", if st.busy then nil else "sph:dismiss", "sph-dismiss")) end
		local preview = Mode.preview(st)
		local label = (if d.remove then "Remove" else "Auto-add") .. " · " .. (if preview.pending or preview.error then "…" else preview.count)
		local enabled = (d.remove or d.target) and not st.reason and not st.busy and not preview.pending and not preview.error
		local apply = U.button("apply", label, if enabled then "sph:apply" else nil, { class = if enabled then "is-primary" else "is-off",
			title = preview.error or (if preview.pending then "Checking this folder…" elseif d.remove or d.target then label .. " (⏎)" else "Choose a sphere first") })
		local wait = checking(st, "apply")
		if wait then table.insert(apply.c, 1, wait) end
		table.insert(kids, apply)
	end
	if st.source.standalone and not live then
		table.insert(kids, action("button", "new-sphere", "ar-btn sph-create", "New sphere",
			if st.busy or st.reason then nil else "sph:new", { U.icon("plus"), U.text("ar-btn-l", "New sphere", "l") }))
	elseif not st.source.standalone then
		table.insert(kids, action("button", "done", "ar-btn sph-done", "Done editing spheres (esc)", if st.busy then nil else "sph:done",
			{ U.icon("check"), U.text("ar-btn-l", "Done", "l") })) -- c11-ok: the control that leaves Edit spheres, not a success notice.
	end
	local e = st.error
	if e and (e.control == "undo" or e.control == "apply" or e.control == "dismiss" or e.control == "hide" or string.sub(e.control, 1, 3) == "to:") then
		table.insert(kids, error_node(st, e.control))
	end
	return U.div("ar-row sph-bar" .. (if live then " is-live" else "") .. (if d then " has-draft" else "") .. (if st.busy then " is-busy" else "")
		.. (if st.find then " is-finding" else ""), kids, "row")
end

local function heading(key, text, icon, info)
	return U.div("sph-label", labeled(U.text("", text, "label"), if icon then U.icon(icon) else nil, info), key)
end

local function row(key, text, icon, right, class)
	return U.div("sph-sheet-row" .. (class or ""), labeled(U.text("sph-value", text, "t"), if icon then U.icon(icon) else nil, right), key)
end

local DISCOVER = { { "default", "Default" }, { "none", "None" }, { "git", "Git" }, { "folders", "Folders" } }

-- What the sheet's choice means here, with today's Settings › Discovery.
local function discover_note(st, sheet)
	local pick, period = sheet.discover, st.discovery
	if pick == "none" then return "No cards without an agent in this sphere." end
	local lead = if pick == "default" then "Default: " else ""
	if period == nil or period == "off" then
		return lead .. (if st.source.standalone then "none while Discovery is Off." else "none while Settings › Projects › Discovery is Off.")
	end
	if pick == "folders" then
		local folder = Spheres.norm(sheet.folder.text, st.home)
		if folder == nil then return "Folders needs a projects folder: it shows each folder directly in it." end
		return "Each folder directly in " .. Spheres.short(folder, st.home) .. ", at any age."
	end
	return lead .. "Git repositories up to 2 levels down, active in the last " .. period .. " d"
		.. (if pick == "default" and not st.source.standalone then " (Settings › Projects)." else ".")
end

-- A list's items, each with its ×, and the field that adds one (⏎).
local function list_items(st, sheet, name, list, live, kids)
	local chips = {}
	for i, item in list.items do
		local mark = if live then U.ibutton("remove", "x", "Remove " .. item .. " from " .. name, if st.busy then nil else "sph:item=" .. Mode.segment(name) .. "|" .. item) else nil
		table.insert(chips, U.div("sph-item", { U.text("sph-item-t", item, "t"), mark }, "item-" .. i))
	end
	if #chips > 0 then table.insert(kids, U.div("sph-items", chips, "items")) end
	if live then
		local buf = sheet.items[name] or EMPTY
		local field = input("add", buf, "Add an item, such as mcp:notion", "sph-path", "Add an item to " .. name .. " (⏎)")
		table.insert(kids, field)
	end
	local e = error_node(st, "item:" .. name)
	if e then table.insert(kids, e) end
end

-- The images to pick as the logo, the current one lit.
local function logo_choices(st, ctx, sheet)
	local current = Spheres.norm(sheet.base.logo or "", st.home)
	local tiles = {}
	local choices, more = Mode.logo_choices(st, ctx, sheet)
	for i, choice in choices do
		local on = choice.path == current
		table.insert(tiles, action("button", "logo-" .. i, "sph-logo" .. (if on then " is-on" else ""), choice.label,
			if on or st.busy then nil else "sph:logo=" .. Spheres.short(choice.path, st.home), { U.logo(choice.blob) }, { ["aria-pressed"] = tostring(on) }))
	end
	-- Nil while the sheet was read only (the owner of the file changed).
	local search = sheet.search
	if search and search.finding or more then table.insert(tiles, U.wait_spinner("Looking for images in its projects")) end
	if #tiles == 0 then
		return U.text("sph-item-text is-prose", if search and search.cut then "The search for images took too long" else "No logo or icon images in its projects", "logos")
	end
	return U.div("sph-logos", tiles, "logos")
end

local function edit_body(st, ctx, sheet, body)
	local s, ro = sheet.base, st.reason ~= nil
	-- The sphere in the file applies each control at once; the new-project
	-- step's sheet (save_draft) keeps its choices until Save.
	local live = not ro and not st.save_draft
	local rendered_name = if ro then row("name", s.name, "pen") else input("field", sheet.field, "Sphere name", "sph-name",
		if live then "Sphere name (⏎ renames)" else nil)
	table.insert(body, rendered_name)
	if not st.save_draft then
		local children = Mode.dependants(st, s.name)
		if #children > 0 then table.insert(body, U.text("sph-item-text", "Also changes " .. table.concat(children, ", "), "dependants")) end
	end
	local e = error_node(st, "name")
	if e then table.insert(body, e) end
	for _, control in { "name", "folder", "logo" } do
		local wait = checking(st, control)
		if wait then table.insert(body, U.div("sph-wait", { wait }, "wait-" .. control)) end
	end
	table.insert(body, heading("folder-label", "Projects folder", "folder-plus", Info.mark(st.ui, "spheres-folder", "Projects folder", {
		"New projects go here.", "Projects in it join the sphere.", "Its .agents folder supplies the sphere’s own bundle.",
	}, { below = true, align = "start" })))
	local folder = Spheres.projects_folder(s, st.home)
	table.insert(body, if ro then row("folder", if folder then Spheres.short(folder, st.home) else "No projects folder", "folder")
		else input("folder", sheet.folder, "No projects folder", "sph-path", if live then "Projects folder (⏎ applies)" else "Projects folder"))
	e = error_node(st, "folder")
	if e then table.insert(body, e) end
	if not st.save_draft then
		-- The picture itself stands in for the label's icon once it loads.
		local label = labeled(U.text("", "Logo", "label"), sphere_logo(ctx, s.name) or U.icon("image"),
			Info.mark(st.ui, "spheres-logo", "Logo", {
				"Projects in this sphere that have no mark of their own show this logo.",
				"Pick an image from your projects, or type the path of a PNG, JPEG, WebP or SVG file of at most 256 KiB on the host computer.",
			}, { below = true, align = "start" }))
		if live and s.logo then
			table.insert(label, #label, U.ibutton("remove", "x", "Remove the logo", if st.busy then nil else "sph:logo="))
		end
		table.insert(body, U.div("sph-label", label, "logo-label"))
		if live then table.insert(body, logo_choices(st, ctx, sheet)) end
		table.insert(body, if ro then row("logo", s.logo or "No logo", "image")
			else input("logo", sheet.logo, "/path/to/logo.png", "sph-path", "Logo, an image file (⏎ applies)"))
		e = error_node(st, "logo")
		if e then table.insert(body, e) end
	end
	if not st.save_draft then
		-- Auto-adds: each × and a typed one apply when they move no project;
		-- one that moves projects goes to the board's draft with its count.
		table.insert(body, heading("auto-label", "Auto-adds", "wand", Info.mark(st.ui, "spheres-auto", "Auto-adds", {
			"An auto-add takes projects that match a folder, Git remote, or marker file, now and later.",
			"Type ~/folder, github.com/owner/*, or a marker such as .obsidian, then press ⏎.",
			"If the change moves projects, the board shows them with the count first.",
		}, { below = true, align = "start" })))
		local adds, seen = {}, {}
		for i, add in s.auto_adds do
			local id = add.kind .. "|" .. add.value
			if seen[id] then continue end
			seen[id] = true
			local text = Mode.signal_text(add, st.home)
			local mark = if live then U.ibutton("remove", "x", "Remove the auto-add " .. text, if st.busy then nil else "sph:auto-remove=" .. add.kind .. "|" .. add.value) else nil
			table.insert(adds, U.div("sph-item", { U.icon(ICON[add.kind] or "wand"), U.text("sph-item-t", text, "t"), mark }, "add-" .. i))
		end
		if #adds > 0 then table.insert(body, U.div("sph-items is-adds", adds, "adds")) end
		if live then
			table.insert(body, input("auto", sheet.auto, "Folder, Git remote or marker", "sph-path", "Add an auto-add (⏎)"))
		elseif #adds == 0 then
			table.insert(body, U.text("ar-faint", "No auto-adds", "no-adds"))
		end
		local wait = checking(st, "auto")
		if wait then table.insert(body, U.div("sph-wait", { wait }, "auto-wait")) end
		e = error_node(st, "auto")
		if e then table.insert(body, e) end
	end
	-- Cards without an agent (`discover`, lib/repo_projects.luau): each
	-- choice applies on its tap; Settings › Discovery Off stops them all.
	local discovery_label = "Discovery"
	table.insert(body, heading("discover-label", discovery_label, "search", Info.mark(st.ui, "spheres-discover", discovery_label, {
		"Discovery shows folders even when they have no open panes.",
		"Hide a card in Edit spheres to keep it out of Discovery.",
	}, { below = true, align = "start" })))
	local picks = {}
	for _, o in DISCOVER do
		local on = sheet.discover == o[1]
		if not ro or on then
			table.insert(picks, U.button(o[1], o[2], if ro or st.busy then nil else "sph:discover=" .. o[1], { class = if on then "is-on" else nil }))
		end
	end
	local discover = { row("name", "", nil, U.div("sph-choices", picks, "choices")),
		U.text("sph-item-text is-prose", discover_note(st, sheet), "note") }
	local wait = checking(st, "discover")
	if wait then table.insert(discover[1].c, wait) end
	e = error_node(st, "discover")
	if e then table.insert(discover, e) end
	table.insert(body, U.div("sph-list sph-discover", discover, "discover"))
	local kit = Mode.kit_link(st)
	table.insert(body, heading("bundles", "Bundle", "box", if kit then U.button("kit", "View in Kit", "sph:kit", { class = "sph-kit-link" }) else nil))
	local proposed = Spheres.norm(sheet.folder.text, st.home)
	if proposed then table.insert(body, row("own", Spheres.short(proposed .. "/.agents", st.home), nil, nil, " is-path")) end
	local also = {}
	local template = sheet.template and st.snap.names[sheet.template]
	local template_folder = template and Spheres.projects_folder(template, st.home)
	for i, path in sheet.bundles do
		local label = Spheres.short(path, st.home)
		local mark = if ro then nil else U.ibutton("remove", "x", "Stop using " .. label, "sph:bundle=" .. path)
		if sheet.template then
			table.insert(also, row("bundle-" .. i, if template_folder and path == template_folder .. "/.agents" then sheet.template else label,
				"box", mark, " sph-bundle-chip"))
		else
			table.insert(body, row("bundle-" .. i, label, nil, mark, " is-path"))
		end
	end
	if not proposed and #sheet.bundles == 0 then table.insert(body, U.text("ar-faint", "No bundle", "no-bundle")) end
	for _, name in sheet.also do
		local mark = if ro then nil else U.ibutton("remove", "x", "Stop using the bundle of " .. name, "sph:also=" .. name)
		table.insert(also, row("also-" .. name, name, "box", mark, " sph-bundle-chip"))
	end
	if not ro then table.insert(also, U.ibutton("plus", "plus", "Use another sphere’s bundle", "sph:also-add", "sph-also")) end
	wait = checking(st, "also") or checking(st, "bundle")
	if wait then table.insert(also, wait) end
	table.insert(body, U.div("sph-also-row", { heading("heading", "Also use"), U.div("sph-also-list", also, "bundles") }, "also-use"))
	for _, control in { "also", "bundle" } do
		e = error_node(st, control)
		if e then table.insert(body, e) end
	end
	if sheet.adding then
		local candidates = {}
		for _, other in st.snap.reg.spheres do
			local name = other.name
			if name ~= sheet.name and not table.find(sheet.also, name) then
				table.insert(candidates, U.button(name, name, "sph:also=" .. name))
			end
		end
		table.insert(body, if #candidates > 0 then U.div("sph-also-list", candidates, "candidates") else U.text("ar-faint", "No other spheres to add", "candidates"))
	end
	table.insert(body, heading("lists", "Lists", "list", Info.mark(st.ui, "spheres-lists", "About lists", {
		"A deny closes matching items wherever this sphere holds a project.",
		"Restricted items need an allow from a sphere with the strongest match.",
		"A list’s items belong to the list: every sphere that uses it gets the change.",
	}, { align = "start" })))
	local names = {}
	for name in st.snap.reg.lists do table.insert(names, name) end
	table.sort(names)
	for _, name in names do
		local list = st.snap.reg.lists[name]
		local modes = {}
		for _, mode in { "off", "deny", "allow" } do
			if mode == "allow" and not list.restricted then continue end
			local on = (sheet.modes[name] or "off") == mode
			if not ro or on then
				table.insert(modes, U.button(mode, U.sentence(mode), if ro or st.busy then nil else "sph:list=" .. mode .. "|" .. name, { class = if on then "is-on" else nil }))
			end
		end
		local busy = checking(st, "list:" .. name) or checking(st, "item:" .. name)
		if busy then table.insert(modes, 1, busy) end
		local kids = { row("name", name, if list.restricted then "lock" else nil, U.div("sph-choices", modes, "choices")) }
		e = error_node(st, "list:" .. name)
		if e then table.insert(kids, e) end
		if live then
			list_items(st, sheet, name, list, true, kids)
		elseif #list.items > 0 then
			table.insert(kids, U.text("sph-item-text", table.concat(list.items, " · "), "items"))
		end
		table.insert(body, U.div("sph-list", kids, "list-" .. Mode.segment(name)))
	end
	if #names == 0 then table.insert(body, U.text("ar-faint", "No lists", "no-lists")) end
	-- The refusal of an item typed for a list that the file no longer has.
	local gone = st.error and string.match(st.error.control, "^item:(.+)$")
	if gone and not st.snap.reg.lists[gone] then table.insert(body, error_node(st, st.error.control)) end
end

local function access_names(st, ctx, keys)
	local names = {}
	for _, key in keys do
		local found = st.snap.by_root[key]
		local name = if found then st.source.label(ctx, found.project.name) else key
		table.insert(names, name .. (if found and name ~= key then " (" .. key .. ")" else ""))
	end
	return table.concat(names, ", ")
end

function V.layer(st, ctx)
	local sheet = st.sheet
	if not sheet then return nil end
	local body, title, icon, sub, controls = {}, "", "", "", {}
	local function commit(key, label, danger)
		local node = U.button(key, label, if st.reason or st.busy then nil else "sph:" .. key,
			{ class = if danger then "is-danger" elseif st.busy then "is-off" else "is-primary" })
		local wait = if key == "confirm" and st.busy then U.wait_spinner("Checking project access") else checking(st, key)
		if wait then table.insert(node.c, 1, wait) end
		return with_error(st, key, node)
	end
	if sheet.kind == "edit" then
		title, icon = sheet.name, ""
		edit_body(st, ctx, sheet, body)
		if st.reason then controls = {}
		elseif st.save_draft then controls = { commit("save", "Save") }
		else
			-- Each control applies on its own; the foot holds Undo and Delete.
			local undo = st.undo[#st.undo]
			if undo then
				local node = action("button", "undo", "ar-btn sph-undo", "Undo: " .. undo.label, if st.busy then nil else "sph:undo",
					{ checking(st, "undo") or U.icon("undo"), U.text("ar-btn-l", "Undo", "l") })
				table.insert(controls, with_error(st, "undo", node))
			end
			table.insert(controls, commit("delete", "Delete", true))
		end
	elseif sheet.kind == "new" then
		title, icon = "New sphere", "plus"
		table.insert(body, input("field", sheet.field, "Sphere name", "sph-name"))
		if sheet.folder then
			local count, why = Mode.joins(st, sheet)
			table.insert(body, heading("folder-label", "Projects folder", "folder-plus", Info.mark(st.ui, "spheres-folder", "Projects folder", {
				"New projects go here.", "Projects in it join the sphere.", "Its .agents folder supplies the sphere’s own bundle.",
			}, { below = true, align = "start" })))
			table.insert(body, input("folder", sheet.folder, "No projects folder", "sph-path", "Projects folder"))
			table.insert(body, U.text("ar-faint", why or (if count == nil then "Checking this folder…"
				elseif count == 0 then "No project joins yet"
				else U.plural(count, "project joins", "projects join") .. " this sphere"), "joins"))
		end
		local create = commit("create", if sheet.aim then "Use name" else "Create")
		-- Over two fields the reason would cover the folder: it is a line here.
		local err = if sheet.folder then error_node(st, "create") else nil
		if err then
			table.insert(body, err)
			create = create.c[1]
		end
		controls = { create }
	elseif sheet.kind == "targets" then
		title, icon = if st.draft then "Auto-add to…" else "Move to…", "arrow-right"
		table.insert(body, input("field", sheet.field, "Find a sphere", "sph-name"))
		local choices = Mode.choices(st)
		for _, t in choices do
			local title = t.label .. (if t.current then " · Current" else "")
			local is_waiting = checking(st, "to:" .. t.key)
			local choice = action("button", "choice-" .. Mode.segment(t.key), "sph-choice-row" .. (if t.current then " is-current" else ""),
				title, if t.current or st.busy then nil else "sph:to=" .. t.key, labeled(U.text("sph-value", t.label, "t"),
					is_waiting or (if t.sphere then orb() elseif t.icon then U.icon(t.icon) else nil),
					if t.current then U.text("ar-faint", "Current", "current") else nil))
			table.insert(body, with_error(st, "to:" .. t.key, choice))
		end
		if #choices == 0 then table.insert(body, U.text("ar-faint", "No matching spheres", "empty")) end
		controls = {}
	else
		title, icon = "Allow again?", "unlock"
		for _, list in sheet.result.lists do
			table.insert(body, heading("list-" .. Mode.segment(list.list), list.list, "slash-circle"))
			for i, item in list.items do
				local what = if item.uncertain then "May open: " .. item.text else item.text
				table.insert(body, U.div("sph-access", { U.text("sph-item-text", what, "item"), U.text("", access_names(st, ctx, item.keys), "projects") },
					"item-" .. Mode.segment(list.list) .. "-" .. i))
			end
		end
		if #sheet.result.unknown > 0 then
			table.insert(body, heading("unknown", "Unresolved paths or signals", "warn"))
			for _, unknown in sheet.result.unknown do
				local base = "unknown-" .. Mode.segment(unknown.root)
				table.insert(body, U.text("", access_names(st, ctx, { unknown.root }), base))
				for i, list in unknown.lists do
					table.insert(body, U.text("sph-item-text", list.list .. " · " .. table.concat(list.patterns, " · "), base .. "-" .. i))
				end
			end
		end
		controls = { commit("confirm", sheet.job.verb) }
	end
	local typing = sheet.focus ~= nil and not st.reason
	if typing then
		-- Buttons still run on click, not focus: a drag can start on them.
		local function keep(node)
			if node.k == "el" and node.p.tag == "button" and node.p.actions and node.p.actions.click then
				node.p.class = (node.p.class or "") .. " ar-keep-control"
				table.insert(node.c, U.tap_field("ar-keep-tap", "preserve"))
			else
				for _, child in node.c or {} do keep(child) end
			end
		end
		for _, child in body do keep(child) end
	end
	-- A centred card on every client; Tern draws it on the phone as a bottom sheet.
	local panel = U.node("overlay", {
		key = "sheet", role = "ar.sphere-edit", head = title, meta = sub, icon = icon,
		modal = true, actions = { outside = "sph:cancel" },
		anchor = "center", size = "sm",
		foot = if #controls > 0 then "layer.scrim.sheet.foot" else nil,
	}, { U.keep_scroll("ar-sheet-b sph-sheet", body, "body", typing), if #controls > 0 then U.div("ar-sheet-f", controls, "foot") else nil })
	return U.node("col", nil, { U.div("ar-sheet-layer is-sphere-edit sph-view" .. (if st.source.standalone then " sph-standalone" else ""), { panel }, "scrim") })
end

-- A step's copy is a tour body list: strings and `{ icon = name }`, the
-- control's own icon in the line.
local TOUR = {
	{ "sph-kit", "Spheres", { "A sphere groups projects and sets what new agents get. Select ", { icon = "pen" },
		" to edit it. Drag its header to sort. To move a sphere far, first fold the spheres with ", { icon = "chev" }, "." } },
	{ "sph-wand", "How auto-add works", { "An auto-add uses a folder, Git remote, or marker file. Select its chip to see which projects match." } },
	{ "is-suggest", "Suggestions", { "A dashed chip with ", { icon = "lightbulb" }, " marks a suggested auto-add. Select it to see which projects would move." } },
	{ "sph-strip", "Place projects by hand", { "Pick projects and choose a sphere, or drag them there. Pick them again and choose Auto to use the auto-adds." } },
}

-- Each step's first target and its node path (dot path of keys from "main",
-- for the roster's reveal; keyless nodes add no segment).
local function spotlight(node: any, targets, paths, compact: boolean, path: string)
	local class = node.p and node.p.class
	local key = node.p and node.p.key
	if key then path ..= "." .. key end
	if class then
		local hidden = (string.find(class, "sph-kit is-compact", 1, true) and not compact)
			or (string.find(class, "sph-kit is-wide", 1, true) and compact)
		if hidden then return end
		for i, step in TOUR do
			if not targets[i] and string.find(" " .. class .. " ", " " .. step[1] .. " ", 1, true) then targets[i], paths[i] = node, path end
		end
	end
	for _, child in node.c or {} do spotlight(child, targets, paths, compact, path) end
end

-- Draws the step's card over `app` and returns the target's path when the
-- step is new since the last draw, so the board scrolls it to the top, clear
-- of the card (on a phone the card covers the bottom of the board).
function V.tour(st, app): string?
	st.tour_drawn = false
	if not st.tour or st.sheet or not Mode.can_tour(st) then st.tour_shown = nil; return nil end
	local targets, paths, order = {}, {}, {}
	spotlight(app, targets, paths, (st.ui.settings_cols or 120) < 112, "main")
	for i in TOUR do if targets[i] then table.insert(order, i) end end
	local step
	for i, n in order do if n >= st.tour then step = i; break end end
	if not step then return nil end
	local id = order[step]
	st.tour_drawn, st.tour_prev, st.tour_next = true, order[step - 1], order[step + 1]
	local target = targets[id]
	target.p.class ..= " sph-tour-target"
	app.p.class ..= " sph-touring"
	local dots = {}
	for i in order do table.insert(dots, U.el("span", { key = "d" .. i, class = if i == step then "is-on" else nil })) end
	local content = TOUR[id]
	table.insert(app.c, U.div("ar-tour-card ar-tour-ph sph-tour-card", {
		U.div("ar-tour-top", { U.text("ar-tour-title", content[2], "t"), U.button("skip", "Skip tour", "sph:tour-end") }, "top"),
		U.tour_body(content[3], "copy"),
		U.div("ar-tour-foot", { U.div("ar-tour-dots", dots, "dots"), U.button("back", "Back", if step > 1 then "sph:tour-back" else nil),
			U.button("next", if st.tour_next then "Next" else "Done", "sph:tour-next", { class = "is-primary" }) }, "foot"),
	}, "spheres-tour"))
	-- A resize can swap the target (the wide kit for the compact one).
	local path = paths[id]
	if st.tour_shown == path then return nil end
	st.tour_shown = path
	return path
end

return V
