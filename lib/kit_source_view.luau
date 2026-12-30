--!nonstrict
local U = require("./view_ui")
local Edit = require("./textedit")
local Sources = require("./kit_sources")
local V = {}
local SETTINGS = { { "off", "Off" }, { "tell", "Tell me" }, { "text", "Text only" }, { "everything", "Everything" } }
local TITLE = { added = "Added", removed = "Removed", changed = "Changed" }
local TONE = { added = "is-add", removed = "is-remove", changed = "is-warn" }
local EXAMPLES = {
	{ "GitHub", "fieldwork/docs-skills" },
	{ "Git URL", "https://code.example.org/workbench/agent-skills.git" },
	{ "skills.sh", "https://skills.sh/fieldwork/docs-skills/link-check" },
}

local function act(verb, value)
	return "kit-s-" .. verb .. (if value then "=" .. value else "")
end

-- Apply names the draft it shows and what that draft writes: a click captured before a newer draft does nothing.
local function apply_act(draft)
	return act("apply", tostring(draft.id) .. "/" .. tostring(draft.effect))
end

local function button(key, label, action, class, icon, pressed)
	local node = U.button(key, label, action, { title = label, class = (class or "") .. (if action then "" else " is-off")
		.. (if pressed then " is-on" else "") })
	node.p.attrs = { ["aria-disabled"] = if not action then "true" else nil, ["aria-pressed"] = if pressed ~= nil then tostring(pressed) else nil }
	if icon then table.insert(node.c, 1, U.icon(icon)) end
	return node
end

local function field(label, value, key, mono)
	return U.div("kit-field", { U.text("kit-fl", label, "label"), U.text("kit-ro" .. (if mono then " is-mono" else ""), value, "value") }, key)
end

-- `problem`: what is wrong with the text, at the field (C17).
local function editor(label, buf, key, placeholder, enter, problem)
	return U.div("kit-field", { U.text("kit-fl", label, "label"), U.node("editor", {
		key = "editor", role = "kit-in-m", text = buf.text, cursor = Edit.cursor16(buf), anchor = Edit.anchor16(buf),
		placeholder = placeholder,
	}), enter, if problem then U.text("kit-write-error", problem, "error") else nil }, key)
end

-- What a draft does beyond its gesture: the reason it did not apply at once.
local function surprise_lines(draft, body)
	for i, line in draft.surprises or {} do
		table.insert(body, U.div("kit-nt ks-notice", { U.icon("warn"), U.text("kit-nt-t", line, "message") }, "surprise-" .. i))
	end
end

local function section(key, label, rows)
	return U.div("ks-section", { U.text("kit-g-t ks-section-title", label, "title"), U.div("ks-rows", rows, "rows") }, key)
end

-- What the user approves: the helpers as the Git config names them.
local function helper_rows(form, body)
	local consent = form.consent
	if not consent then return end
	local rows = {}
	for i, helper in consent.helpers do table.insert(rows, U.text("kit-ro is-mono", helper, "h" .. i)) end
	if #rows == 0 then
		table.insert(body, U.text("kit-ro", "Your Git config has no credential helper for this address.", "none"))
		return
	end
	table.insert(body, section("helpers", "Credential helpers", rows))
	table.insert(body, U.text("kit-ro", "These credential helpers run with your home folder and can read the files in it.", "home"))
end

local function short(sha)
	return sha and sha:sub(1, 7) or "—"
end

local function chip(key, label, icon, class, action)
	return U.el(if action then "button" else "span", { key = key, class = "kit-tag " .. (class or ""),
		title = label, actions = if action then { click = action } else nil },
		{ if icon then U.icon(icon) else nil, U.text("", label, "label") })
end

local function choice(key, label, meta, action, checked, tail, radio, reason)
	return U.el("button", { key = key, title = label, class = "ks-choice",
		attrs = { role = if radio then "radio" else "checkbox", ["aria-checked"] = tostring(checked), ["aria-description"] = reason },
		actions = { click = action } }, {
		U.div("ks-check" .. (if radio then " is-radio" else "") .. (if checked then " is-on" else ""),
			if checked and not radio then { U.icon("check") } else {}, "check"),
		U.div("ks-caption", { U.text("kit-ro", label, "name"), if meta then U.text("kit-meta-p", meta, "meta") else nil,
			if reason then U.text("kit-o", reason, "reason") else nil }, "text"), tail,
	})
end

local function update(source)
	return chip("update", "Update", "arrow-down", "ks-update", act("update", source.id))
end

local function age(at)
	local minutes = math.floor((os.time() - at / 1000) / 60)
	if minutes < 1 then return "just now" end
	if minutes < 60 then return U.plural(minutes, "minute", "minutes") .. " ago" end
	local hours = math.floor(minutes / 60)
	if hours < 24 then return U.plural(hours, "hour", "hours") .. " ago" end
	return U.plural(math.floor(hours / 24), "day", "days") .. " ago"
end

local function log_text(log)
	local elapsed = age(log.at)
	return "Updated · " .. U.plural(log.files, "file", "files") .. " · " .. elapsed -- c11-ok: persistent update log, not control feedback.
end

local function notice_line(entry, key, compact)
	local n = entry.notice
	-- A Kit that another host manages runs no source verb here (kit_sources `managed`).
	local action = if entry.managed then nil else n.action
	local winner = n.winner and n.winner:match("[^/]+$")
	return U.el(if compact and action then "button" else "div", { key = key,
		class = if compact then "ks-clash" else "kit-nt ks-notice",
		title = if compact and action then n.message .. " · " .. action.label else n.message,
		attrs = if compact and action then { ["aria-label"] = n.message .. " · " .. action.label } else nil,
		actions = if compact and action then { click = act("notice", entry.key) } else nil }, {
		U.icon(if n.urgency == "info" then "info" else "warn"),
		U.text(if compact then "ks-clash-t" else "kit-nt-t", if compact then winner or "Clash" else n.message, "message"),
		if not compact and action then button("action", action.label, act("notice", entry.key), "kit-link") else nil,
	})
end

-- The Mac's + menu in the foot row: the two ways to bring items into Kit.
function V.add(st)
	if st.review then return nil end
	local ready = Sources.idle(st)
	local open = st.add_menu and ready
	local title = "Add to Kit"
	local trigger = U.el("button", { key = "trigger", class = "ar-row-btn kit-add-b" .. (if open then " is-on" else "")
		.. (if ready then "" else " is-off"), title = title,
		attrs = { ["aria-label"] = title, ["aria-haspopup"] = "menu", ["aria-expanded"] = tostring(open == true),
			["aria-disabled"] = if not ready then "true" else nil },
		actions = if ready then { click = "kit-add" } else nil }, { U.icon("package"), U.icon(if open then "chev-up" else "chev") })
	local menu
	if open then
		local rows = {}
		for i, row in { { "branch", "Add source…", act("new") }, { "terminal", "Import from skills CLI…", act("import") } } do
			table.insert(rows, U.div("ar-vm-line", { U.el("div", { key = "t", class = "ar-vm-row", title = row[2],
				attrs = { role = "menuitem", ["aria-label"] = row[2] }, actions = { click = row[3] } },
				{ U.icon(row[1]), U.text("ar-vm-l", row[2], "l") }) }, "i" .. i))
		end
		menu = U.el("div", { key = "menu", class = "ar-vm kit-vm kit-add-menu", attrs = { role = "menu", ["aria-label"] = title },
			actions = { click = "kit-display-stay" } }, { U.div("ar-vm-sec", rows, "sec") })
	end
	return U.div("kit-add", { trigger, menu }, "add")
end

function V.head(source)
	local title = "Source details: " .. source.name
	local commit = short(source.commit)
	return U.el("button", { key = "source", class = "ks-bundle-caption", title = title,
		attrs = { ["aria-label"] = title }, actions = { click = act("detail", source.id) } }, {
		U.icon("branch"), U.text("kit-g-t ks-bundle-name", source.name, "title"),
		U.div("kit-g-p is-keep ks-bundle-ref", {
			if source.ref.kind ~= "commit" then U.text("ks-ref-name", source.ref.name .. " ·", "name") else nil,
			U.text("ks-short-commit", commit, "commit"),
		}, "ref"),
	})
end

function V.update(source)
	return if source.pending and not source.managed then update(source) else nil
end

function V.lines(source)
	local rows = {}
	if source.log and source.log.unread then
		table.insert(rows, U.el("button", { key = "last-update", class = "kit-nt ks-log", title = "Open source update log",
			actions = { click = act("detail", source.id) } }, { U.text("", log_text(source.log), "message") }))
	end
	for i, entry in source.notices or {} do
		local kind = entry.notice.kind
		if kind ~= "updated" and kind ~= "update" and kind ~= "conflict" and kind ~= "clash" then
			table.insert(rows, notice_line(entry, "source-notice-" .. i))
		end
	end
	return rows
end

function V.clashes(source, item, sphere, compact)
	local rows = {}
	for i, entry in source.notices or {} do
		local n = entry.notice
		if n.kind == "clash" and n.name == item and (not sphere or n.sphere == sphere) then
			table.insert(rows, notice_line(entry, "clash-" .. i, compact))
		end
	end
	return rows
end

function V.sphere_lines(st, sphere)
	local rows = {}
	for i, entry in st.sources.by_sphere[sphere] or {} do
		if entry.notice.kind == "clash" then table.insert(rows, notice_line(entry, "clash-" .. i)) end
	end
	return rows
end

function V.index(st)
	local present = {}
	for _, group in st.groups do present[group.source.path] = true end
	local rows, ids = {}, {}
	local col = st.only and st.model.columns[st.column]
	for id, source in st.sources.by_id do
		if not present[source.bundle] and (source.recovery or not col or table.find(source.spheres, col.name))
			and (st.query.text == "" or source.name:lower():find(st.query.text:lower(), 1, true)) then
			table.insert(ids, id)
		end
	end
	table.sort(ids, function(a, b) return st.sources.by_id[a].name < st.sources.by_id[b].name end)
	for _, id in ids do
		local source = st.sources.by_id[id]
		local children = { U.div("kit-r kit-g", { U.div("kit-n", { V.head(source), V.update(source) }, "n") }, "head") }
		for _, line in V.lines(source) do table.insert(children, line) end
		table.insert(rows, U.div("kit-grp ks-index", children, id))
	end
	for _, entry in st.sources.orphaned_recovery or {} do
		local notice = entry.notice
		local name = notice.name or notice.bundle
		if st.query.text == "" or name:lower():find(st.query.text:lower(), 1, true) then
			table.insert(rows, U.div("kit-grp ks-index", {
				U.div("kit-r kit-g", { U.div("kit-n", { U.icon("branch"), U.text("kit-g-t", name, "title") }, "n") }, "head"),
				notice_line(entry, "recovery"),
			}, "recover-" .. entry.key))
		end
	end
	return rows
end

local function sheet(st, title, icon, body, foot, compact, meta)
	local form = st.sources.form
	if form.error and not form.error_at then table.insert(body, U.text("kit-write-error", form.error, "error")) end
	if st.sources.busy then table.insert(foot, U.wait_spinner(title)) end
	-- Tap outside, esc and the phone's pull close the sheet; with no verb it has no foot.
	-- A centred card on every client: the phone draws it as a bottom sheet (kit_view `overlay`).
	local verbs = #foot > 0
	local panel = U.node("overlay", {
		key = "kit-source", role = "kit-sheet", anchor = "center",
		size = if compact then "sm" else "md", head = title, icon = icon, meta = meta,
		modal = true, actions = { outside = act("close") }, foot = if verbs then "layer.scrim.kit-source.foot" else nil,
	}, { U.div("ar-sheet-b kit-sheet ks-sheet ks-screen-" .. form.screen, body, "body"),
		if verbs then U.div("ar-sheet-f kit-acts ks-foot", foot, "foot") else nil })
	return U.node("col", nil, { U.div("ar-sheet-layer kit-layer ks-layer", { panel }, "scrim") })
end

local function flag(file)
	return if file.script then "Script" elseif file.mode == "100755" then "Executable"
		elseif file.mode == "120000" or file.beforeMode == "120000" then "Link" else nil
end

local function file_line(file, position, action)
	local mark = flag(file)
	local mode = if file.beforeMode and file.mode and file.beforeMode ~= file.mode then file.beforeMode .. " → " .. file.mode else nil
	return U.el(if action then "button" else "div", { key = "file-" .. position, class = "ks-file" .. (if action then " is-link" else ""),
		title = file.path, actions = if action then { click = action } else nil }, {
		U.icon(if mark == "Script" or mark == "Executable" then "terminal" else if mark == "Link" then "link" else "file"),
		U.text("ks-path", file.path, "name"),
		U.div("ks-file-facts", {
			if file.conflict then U.text("ks-status is-warn", "Conflict", "status") elseif file.status then U.text("ks-status " .. (TONE[file.status] or ""), TITLE[file.status] or file.status, "status") else nil,
			if mark then U.text("ks-status is-warn", mark, "mark") else nil,
			if mode then U.text("kit-meta-p ks-mode", mode, "mode") else nil,
		}, "facts"),
	})
end

local function skill_body(skills)
	local rows = {}
	for i, skill in skills do
		local kids = { U.div("ks-diff-head", { U.icon("puzzle"), U.text("kit-g-t", skill.name, "name"), U.text("kit-meta-p", skill.path, "path") }, "head") }
		for j, file in skill.files do table.insert(kids, file_line(file, j)) end
		table.insert(rows, U.div("ks-diff-group", kids, "skill-" .. i))
	end
	return rows
end

local function detail(st, source)
	-- Another host manages this Kit: the sheet shows the source, and its verbs, which write, are off.
	local form, busy = st.sources.form, st.sources.busy or source.managed == true
	local rows = {}
	for i, skill in source.skills do
		local show = form.skill == skill.path
		table.insert(rows, U.el("button", { key = "skill-" .. i, class = "kit-n ks-index-name", title = skill.name,
			actions = { click = act("open-skill", skill.path) }, attrs = { ["aria-expanded"] = tostring(show) } }, {
			U.icon("puzzle"), U.div("ks-caption", { U.text("kit-nm", skill.name, "name"), U.text("kit-meta-p", skill.path, "path") }, "text"),
			U.icon(if show then "chev" else "chev-r"),
		}))
		if show then for j, file in skill.files do table.insert(rows, file_line(file, i .. "-" .. j)) end end
	end
	local settings = {}
	for _, setting in SETTINGS do
		table.insert(settings, button(setting[1], setting[2], if not busy then act("setting", setting[1]) else nil,
			"ks-setting", nil, setting[1] == (source.setting or "text")))
	end
	local tracked = if source.ref.kind == "branch" then "Branch" elseif source.ref.kind == "tag" then "Tag" else "Commit"
	-- Each sphere as a chip: a tap uses the source there or stops it, at once with Undo (kit_sources `toggle_use`).
	-- A sphere that gets it through another sphere keeps it: its chip takes no tap.
	local spheres = {}
	for i, name in st.sources.spheres or source.spheres do
		local on = table.find(source.spheres, name) ~= nil
		local linked = on and source.attached ~= nil and not table.find(source.attached, name)
		local flip = form.flip and form.flip.sphere == name and form.flip.on ~= on
		local shown = if flip then form.flip.on else on
		-- While the list does not show a chip's change yet, no chip takes a tap (kit_sources `toggle_use`).
		local action = if not busy and not linked and not form.flip then act("use", source.version .. "/" .. name) else nil
		local title = if linked then name .. " gets it through another sphere" elseif shown then "Stop using in " .. name else "Use in " .. name
		table.insert(spheres, U.el(if action then "button" else "span", { key = "s" .. i,
			class = "sph-kit-chip is-" .. (if shown then "on" else "none") .. (if flip then " is-pending" else ""), title = title,
			attrs = { ["aria-label"] = title, ["aria-pressed"] = if action then tostring(shown) else nil },
			actions = if action then { click = action } else nil }, { U.icon(if shown then "check" else "plus"), U.text("", name, "name") }))
	end
	local body = {
		field("Remote", source.remote, "remote", true),
		U.div("ks-meta-row", { field("Ref · " .. tracked, source.ref.name, "ref", true), field("Accepted commit", source.commit, "commit", true) }, "revision"),
		U.div("kit-field ks-scope", { U.div("ks-scope-h", { U.text("kit-fl", "Also use", "label"), V.update(source) }, "head"),
			U.div("kit-chips", spheres, "chips"), if form.use_error then U.text("kit-write-error", form.use_error, "error") else nil }, "scope"),
		U.div("kit-field", { U.text("kit-fl", "Updates", "label"), U.div("kit-acts ks-settings", settings, "options"),
			choice("login", "Use my Git login", nil, if not busy then act("login") else nil,
				source.login == true and not (source.health and source.health.kind == "login-changed")) }, "settings"),
		section("included", U.plural(#source.skills, "skill", "skills"), rows),
		if source.log then U.text("kit-meta-p", log_text(source.log), "log") else nil,
	}
	-- Add source reached a remote that Kit has: these chips are its Use in (kit_sources `resolve`).
	if form.known then table.insert(body, 1, U.text("kit-ro", "Kit has this source. Tap a sphere to use it there.", "known")) end
	for _, line in V.lines({ notices = source.notices }) do table.insert(body, line) end
	local foot = {
		button("check", "Check now", if not busy and source.setting ~= "off" then act("check") else nil, "ks-checking"),
		button("pin", if source.ref.kind == "branch" then "Pin" else "Tracking", if not busy then act("pin") else nil, "ks-pin"),
		button("remove", "Remove", if not busy then act("remove", tostring(source.version)) else nil, "is-danger ks-remove"),
	}
	-- One Undo on screen for one change: Kit's foot has the last change's Undo, which a sheet covers, so there the
	-- sheet has its own. The Mac's pane leaves that change to the foot (`kit-only-ph`).
	local shown = st.undo and st.undo.id
	-- The source's last add or update, which the foot names only while it is the last change.
	if source.undo then
		table.insert(foot, button("undo", if source.log then "Undo update" else "Undo add",
			if not busy then act("undo", source.undo) else nil, if source.undo == shown then "kit-only-ph" else nil, "undo"))
	end
	if form.applied and shown == form.applied and form.applied ~= source.undo and not source.managed then
		table.insert(foot, button("use-undo", "Undo", if not st.sources.busy then "kit-w-undo=" .. shown else nil, "kit-only-ph", "undo"))
	end
	return body, foot
end

function V.inspector(st)
	local form = st.sources.form
	if not (form and form.screen == "detail") then return nil end
	local source = st.sources.by_id[form.id]
	if not source then return nil end
	local body, foot = detail(st, source)
	local head = U.div("kit-ib-h", { U.icon("branch"), U.text("kit-ib-t", source.name, "title"),
		U.ibutton("close", "x", "Close", act("close"), "kit-ib-x ks-detail-close") }, "head")
	if form.error then table.insert(body, U.text("kit-write-error", form.error, "error")) end
	if st.sources.busy then table.insert(foot, U.wait_spinner(source.name)) end
	return U.div("kit-insp ks-screen-detail", { head, U.div("kit-insp-b", { U.div("kit-ib", body, "fields") }, "body"),
		U.div("kit-insp-f kit-acts ks-detail-foot", foot, "foot") }, "inspector")
end

local function conflict_controls(form, file)
	local key = file.key
	local selected = form.choices and form.choices[key]
	return U.div("kit-acts ks-conflict", {
		button("mine", "Keep mine", act("mine", key), nil, nil, selected == "mine"),
		button("theirs", "Take theirs", act("theirs", key), nil, nil, selected == "theirs"),
		if file.mine or file.theirs then button("both", if file.mine and file.theirs then "Open both" else "Open file",
			act("both", key), "kit-link") else nil,
	}, "conflict")
end

local function diff(st, form, back)
	local source, draft = form.draft.source, form.draft
	local rows, groups, aliases, old, included, offered = {}, {}, {}, {}, {}, {}
	local previous = st.sources.by_id[source.id]
	if previous then for _, skill in previous.skills do old[skill.name] = true end end
	for _, skill in source.skills do included[skill.name] = true end
	for _, rename in source.renames or {} do aliases[rename.from], aliases[rename.to] = rename, rename end
	for _, skill in source.available or {} do offered[skill.name] = skill end
	local function group(name)
		local rename = aliases[name]
		local key = if rename then rename.to else name
		if groups[key] then return groups[key] end
		local option = offered[key]
		local caption = if rename then rename.from .. " → " .. rename.to else key
		local status = if rename then "renamed" elseif not old[key] then "added" elseif not included[key] then "removed" else "changed"
		local label = if rename then "Renamed" else TITLE[status]
		local pill = chip("status", label, nil, TONE[status] or "is-warn")
		local head = if option then choice("addition", caption, nil, act("addition", option.path), form.additions[option.path] == true, pill)
			else U.div("ks-diff-head", { U.icon("puzzle"), U.text("kit-g-t", caption, "skill"), pill }, "head")
		local kids = { head }
		if rename and rename.fromPath ~= rename.toPath then
			table.insert(kids, file_line({ path = rename.fromPath .. " → " .. rename.toPath }, "rename"))
		end
		groups[key] = kids
		table.insert(rows, U.div("ks-diff-group", kids, "skill-" .. (#rows + 1)))
		return kids
	end
	for i, file in source.files do
		local kids = group(file.skill)
		table.insert(kids, U.div("ks-change", { file_line(file, i, act("file", file.key)), if file.conflict then conflict_controls(form, file) else nil }, "f" .. i))
	end
	for _, rename in source.renames or {} do group(rename.to) end
	for _, skill in source.available or {} do group(skill.name) end
	local unresolved = (source.unresolved or 0) > 0 or form.choices_dirty
	local selected = form.choices and next(form.choices) ~= nil
	local busy = st.sources.busy
	local clash = draft.op == "source-clash"
	return sheet(st, if clash then "Skill order draft" else "Update draft", "pen", {
		U.div("ks-meta-row", {
			if clash and form.notice then field("Skill", form.notice.name, "skill")
				else field("Commit", short(source.before) .. " → " .. short(source.commit), "revision", true),
			field("Affected spheres", table.concat(source.spheres, ", "), "scope"),
		}, "meta"),
		if clash and form.notice then field("After Apply", form.notice.action.label, "after") else nil,
		if source.health then U.text("kit-ro", source.health.message, "health") else nil,
		if #rows > 0 then section("changes", U.plural(#rows, "skill change", "skill changes"), rows)
			elseif not clash then U.text("kit-o", "No file changes", "empty") else nil,
	}, { back, if not clash then button("skip", "Skip", if not busy then act("skip", draft.id) else nil, "ks-skip") else nil,
		if unresolved or form.additions_dirty then
			button("resolve", if unresolved then "Review choices" else "Review changes",
				if not busy and (selected or form.additions_dirty) then act("resolve-conflicts") else nil, "is-primary")
		else button("apply", if source.renames and #source.renames > 0 then "Follow rename" else "Apply",
			if not busy then apply_act(form.draft) else nil, "is-primary ks-update-apply") }, false, source.name)
end

local function imports(st, form)
	local s = st.sources
	local rows, groups = {}, {}
	for i, item in s.imports or {} do
		local group = groups[item.lock]
		if not group then
			group = { U.text("kit-meta-p", item.lock, "file") }
			groups[item.lock] = group
			table.insert(rows, section("scope-" .. i, if item.scope == "global" then "Global" else "Project", group))
		end
		table.insert(group, U.div("kit-r ks-install", {
			U.icon("puzzle"), U.div("ks-caption", { U.text("kit-nm", item.name, "name"),
				if item.remote then U.text("kit-meta-p", item.remote, "remote") else nil,
				if item.commit then U.text("kit-meta-p", short(item.commit), "sha") else nil }, "text"),
			if item.problem then U.text("kit-o", item.problem, "status")
			else button("move-to-kit", "Move to Kit", act("move-to-kit", s.serial .. ":" .. i), "ks-adopt")
		}, "install-" .. i))
	end
	if #rows == 0 and not s.loading and not s.list_error then table.insert(rows, U.text("kit-o", "No installs in skills CLI locks", "empty")) end
	if s.list_error then table.insert(rows, U.text("kit-write-error", s.list_error, "list-error")) end
	local valid = Sources.project_path(st, form.input.text) ~= nil
	table.insert(rows, editor("Another project folder", form.input, "project", "/path/to/project",
		button("read", "Read lock", if valid then act("project") else nil),
		if valid then nil else "Enter an absolute project folder path"))
	return sheet(st, "Import from skills CLI", "terminal", rows,
		{ if s.loading then U.wait_spinner("Read locks") else nil }, false)
end

local function source_fallback(form)
	return if form.resolved and form.resolved.fellBack
		then U.text("kit-ro", "Kit could not find the requested version. These skills come from the default branch.", "fallback") else nil
end

function V.sheet(st, launch)
	local s = st.sources
	local form = s.form
	if not form then return nil end
	local screen = form.screen
	local busy = s.busy
	local source = s.by_id[form.id]
	local back = button("back", "Back", if not busy then act("back") else nil)
	local local_review = if not busy and form.error and form.stack_notice and not form.draft
		then button("local-skills", "Review local skills", act("local-skills")) else nil
	if screen == "detail" then
		if st.wide and not launch then return nil end
		if launch or not source then
			local body = if not form.error and not busy then { U.text("kit-ro", "Source no longer in Kit", "note") } else {}
			return sheet(st, "Review update", "branch", body, {}, true)
		end
		local body, foot = detail(st, source)
		return sheet(st, source.name, "branch", body, foot, false)
	elseif screen == "paste" then
		local rows = {}
		for i, example in EXAMPLES do
			table.insert(rows, U.el("button", { key = "e" .. i, class = "ks-example", title = example[2],
				actions = if not busy then { click = act("example", example[2]) } else nil }, {
				U.text("kit-o", example[1], "label"), U.text("kit-meta-p", example[2], "value"), U.icon("chev-r"),
			}))
		end
		return sheet(st, "Add source", "branch", {
			editor("Source", form.input, "remote", "owner/repo, Git URL or skills.sh"), section("examples", "Examples", rows),
		}, { if form.error and not busy then button("login", "Use my Git login", act("resolve-login")) else nil,
			local_review,
			button("next", "Find skills", if not busy and form.input.text ~= "" then act("resolve") else nil, "is-primary ks-next") }, true)
	elseif screen == "skills" or screen == "spheres" then
		-- Add source: the skills and the spheres on one screen, and Add. Move to Kit has one
		-- skill already, so it shows only the spheres and drafts.
		local rows, any = {}, false
		for i, name in s.spheres or {} do
			local checked = form.spheres[name] == true
			local reason = form.suggestions and form.suggestions[name]
			table.insert(rows, choice("sphere-" .. i, name, nil, if form.draft then nil else act("sphere", name), checked, nil, nil, reason))
			any = any or checked
		end
		if #rows == 0 then table.insert(rows, U.text("kit-o", "Set up a sphere before you add a source", "empty")) end
		local selected = form.resolved or form.install
		local body = { section("scope", "Also use", rows) }
		local picked = true
		if screen == "skills" then
			local skills = {}
			for i, skill in form.resolved.skills do
				local scripted = false
				for _, file in skill.files do if file.script or file.mode == "100755" then scripted = true; break end end
				table.insert(skills, choice("skill-" .. i, skill.name, skill.path, if form.draft then nil else act("pick", skill.path),
					form.skills[skill.path] == true, if scripted then chip("script", "Script", "terminal", "ks-warn") else nil))
			end
			table.insert(body, 1, section("skills", U.plural(#skills, "skill", "skills"), skills))
			local fallback = source_fallback(form)
			if fallback then table.insert(body, fallback) end
			picked = next(form.skills) ~= nil
		end
		return sheet(st, if form.install then "Move to Kit" else "Add source", if form.install then "globe" else "branch", body,
			{ back, local_review, button("next", if form.install then "Review draft" else "Add",
				if not busy and not form.draft and any and picked then act("next") else nil, "is-primary ks-next") }, false,
			selected.name .. " · " .. short(selected.commit))
	elseif screen == "attach" then
		-- A Use in that applies at once draws no sheet (kit_view `sheet`); a surprise or a refusal does.
		-- A sphere chip in the source's details can also stop the source there (`form.detach`).
		local draft, notice = form.draft, form.stack_notice
		local sphere = form.sphere or notice.sphere
		local name = if draft then draft.source.name elseif source then source.name else notice.stack
		local body = {}
		if draft then surprise_lines(draft, body) end
		table.insert(body, field("Source", name, "source"))
		table.insert(body, field(if form.detach then "Remove from Also use" else "Add to Also use", sphere, "sphere"))
		if draft and not form.detach then table.insert(body, section("load", "What agents get", skill_body(draft.source.skills))) end
		return sheet(st, (if form.detach then "Stop using in " else "Use in ") .. sphere, "branch", body,
			{ local_review,
			if draft then button("apply", "Apply", if not busy then apply_act(draft) else nil, "is-primary ks-apply") else nil }, true)
	elseif screen == "add" then
		local draft = form.draft.source
		local body = {}
		surprise_lines(form.draft, body)
		for _, row in {
			field("Also use", table.concat(draft.spheres, ", "), "scope"),
			source_fallback(form) or false,
			if form.install then field("Original install", draft.original or form.install.path or form.install.lock, "original", true) else false,
			if form.install then field("Remove from lock", form.install.lock, "lock", true) else false,
			if form.install then U.text("kit-ro", "Kit moves the original install to Trash.", "trash") else false,
			section("load", "What agents get", skill_body(draft.skills)),
		} do if row then table.insert(body, row) end end
		return sheet(st, if form.install then "Move to Kit" else "Add source draft", "pen", body,
			{ back, button("apply", "Apply", if not busy then apply_act(form.draft) else nil, "is-primary ks-apply") }, false, draft.name .. " · " .. short(draft.commit))
	elseif screen == "import" then return imports(st, form)
	elseif screen == "pin" and source then
		-- A choice applies on its tap; the field applies on ⏎ or when Back or a close leaves it.
		return sheet(st, "Track a ref", "pin", {
			choice("head", "Follow default branch", nil, if not busy then act("track", "head") else nil, form.tracking == "head", nil, true),
			choice("commit", "Pin commit", short(source.commit), if not busy then act("track", "commit") else nil, form.tracking == "commit", nil, true),
			editor("Track a branch or tag", form.input, "tracking-ref", "refs/tags/v1.0.0", nil,
				if form.error_at == "ref" then form.error else nil),
		}, { back }, true, source.name)
	elseif screen == "login" and source or screen == "resolve-login" then
		local saved = screen == "login"
		local body = {
			field(if saved then "Remote" else "Source", if saved then source.remote else form.input.text, "remote", true),
			U.text("kit-ro", "Kit will use your Git login " .. (if saved
				then "for this host when it checks this source." else "to find skills on this host."), "scope"),
		}
		helper_rows(form, body)
		local ready = not busy and form.consent ~= nil and #form.consent.helpers > 0
		local foot = { back }
		-- A grant can always go: with no list, or a list that the user does not approve.
		if saved and source.login then table.insert(foot, button("off", "Turn off", if not busy then act("login-off") else nil)) end
		if form.asking then table.insert(foot, U.wait_spinner("Read credential helpers")) end
		table.insert(foot, button("confirm", "Use my Git login",
			if ready then act(if saved then "login-confirm" else "resolve-confirm") else nil, "is-primary"))
		return sheet(st, "Use my Git login?", "lock", body, foot, true, if saved then source.name else nil)
	elseif screen == "remove" then
		local draft = form.draft.source
		local body = {
			field("Remove from Also use", table.concat(draft.spheres, ", "), "scope"),
			field("Remove from Kit", U.plural(#draft.skills, "skill", "skills"), "items"),
		}
		surprise_lines(form.draft, body)
		return sheet(st, "Remove source", "trash", body,
			{ back, button("remove", "Remove", if not busy then apply_act(form.draft) else nil, "is-danger ks-remove-apply") }, true, draft.name)
	elseif screen == "diff" then return diff(st, form, back)
	elseif screen == "file" then
		local file = form.files[form.file]
		local preview = form.preview
		local before, after = if preview then preview.mine else nil, if preview then preview.theirs else nil
		local body = { file_line(file, 1) }
		if before and before == after then table.insert(body, field("Unchanged contents", before, "same", true))
		else
			if before then table.insert(body, field(if file.conflict then "Mine" else "Before", before, "before", true)) end
			if after then table.insert(body, field(if file.conflict then "Theirs" else "After", after, "after", true)) end
		end
		if file.conflict then table.insert(body, conflict_controls(form, file))
		elseif file.mine or file.theirs then
			table.insert(body, button("both", if file.mine and file.theirs then "Open both" else "Open file", act("both", file.key), "kit-link"))
		end
		return sheet(st, "File change", "file", body,
			{ button("back", "Back to draft", act("back"), "ks-file-back") }, false, form.draft.source.name)
	end
	return nil
end

return V
