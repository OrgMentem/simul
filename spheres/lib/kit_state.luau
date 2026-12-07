--!nonstrict
local Model = require("./kit_model")
local Edit = require("./textedit")
local Kv = require("./kv")
local Move = require("./folder_move")
local Kit = {}
local states = setmetatable({}, { __mode = "k" })
local SEEN = "kit_reviewed_v1"
local MAX_OUTPUT = 4 * 1024 * 1024
local FIND = "main.app.row.kit-find.field.editor"
Kit.SEARCH = FIND
Kit.PAGE_ROWS = 60
Kit.COLUMNS = 6
local WINDOW = 10

local function argv(api, args)
	local dir = api.plugin.dir
	if api.plugin.id == "simul" then
		local argv = { "kit" }
		for _, arg in args do table.insert(argv, arg) end
		return Move.bun_args(dir .. "/bin/simul", argv)
	end
	return Move.bun_args(dir .. "/src/kit/read-cli.ts", args)
end

local function cli(st, args, timeout, done)
	local api = st.api
	local home = api.getenv("SIMUL_KIT_FIXTURE_HOME")
	local config = api.getenv("TERN_CONFIG_DIR")
	local env = if home and config and config:find("/tmp/tern-sandbox/", 1, true) then {
		HOME = home, XDG_CONFIG_HOME = home .. "/cfg", XDG_STATE_HOME = home .. "/state", PI_CODING_AGENT_DIR = home .. "/agent",
		XDG_CACHE_HOME = home .. "/cache", XDG_DATA_HOME = home .. "/data",
	} else nil
	local ok = pcall(api.process.run, argv(api, args), { timeout_ms = timeout, env = env }, done)
	if not ok then done({ status = 1, stderr = "Kit cannot start Bun on this host" }) end
end

local function result(st, res)
	if res.status ~= 0 then
		return nil, if res.timed_out then "The check took too long" else string.sub((res.stderr or ""):match("[^\r\n]+") or "The check did not complete", 1, 240)
	end
	if #res.stdout > MAX_OUTPUT then return nil, "Kit received too much data" end
	local ok, raw = pcall(st.api.json.decode, res.stdout)
	if not ok or type(raw) ~= "table" or raw.version ~= 1 then return nil, "Update the Simul CLI on this host" end
	return raw
end

local function mark(st)
	st.dirty = true
end

function Kit.get(ui) return states[ui] end

function Kit.init(ui, api, saved, callbacks)
	if states[ui] then return states[ui] end
	saved = if type(saved) == "table" then saved else {}
	local st = { api = api, callbacks = callbacks, query = { text = "", cursor = 0 }, project = { text = "", cursor = 0 },
		folds = {}, column = 1, column_name = saved.sphere, only = saved.only == true, by_kind = saved.by_kind == true,
		hide_shelf = saved.hide_shelf == true, restoring = saved.item, cursor_key = saved.cursor, selected = nil, page = 1,
		review = saved.review == true, seen = {}, stamp = 0, visit = 0, dirty = true, review_count = 0 }
	if type(saved.query) == "string" then Edit.set(st.query, string.sub(saved.query, 1, 240)) end
	states[ui] = st
	return st
end

function Kit.save(st)
	if not st then return nil end
	local col = st.model and st.model.columns[st.column]
	return { sphere = col and col.name or st.column_name, only = st.only, by_kind = st.by_kind,
		hide_shelf = st.hide_shelf, item = st.selected or st.restoring, cursor = st.cursor_key, review = st.review, query = st.query.text }
end

local function receive(st, data)
	st.model = Model.load(data)
	st.stamp += 1
	st.error = nil
	for i, col in st.model.columns do if col.name == st.column_name then st.column = i; break end end
	st.column = math.clamp(st.column, 1, math.max(1, #st.model.columns))
	local key = st.selected or st.restoring
	st.selected = if key and st.model.by_key[key] then key else nil
	st.restoring = nil
	local current = st.model.columns[st.column]
	if st.selected then Edit.set(st.project, current and Model.short(current.project or "", st.model.home) or "") end
	mark(st)
end

local function select_sphere(st, sphere)
	st.column_name, st.only = sphere, true
	if st.model then
		for i, col in st.model.columns do if col.name == sphere then st.column = i; break end end
	end
	mark(st)
end

local function scan(st)
	if st.pending or st.installing or not st.active then return end
	local visit = st.visit
	st.pending = true
	cli(st, { "scan", "--reach", "--json" }, 30000, function(res)
		st.pending = nil
		if not st.active then return end
		if visit ~= st.visit then scan(st); return end
		local data, why = result(st, res)
		if data and type(data.columns) == "table" and type(data.items) == "table" and type(data.bundles) == "table"
			and type(data.notices) == "table" and type(data.sdk) == "table" then
			receive(st, data)
		else
			st.error = why or "Update the Simul CLI on this host"
		end
		st.callbacks.render()
	end)
end

function Kit.open(st, sphere)
	if sphere then select_sphere(st, sphere) end
	if st.active then return end
	st.active = true
	local ok, records = pcall(st.api.kv.get, SEEN)
	st.seen = if ok and type(records) == "table" then records else {}
	st.visit += 1
	scan(st)
end

function Kit.leave(st)
	if not st or not st.active then return end
	st.active, st.display, st.tip, st.find, st.project_focus = nil, nil, nil, nil, nil
	st.selected, st.project_result, st.project_pending, st.download = nil, nil, nil, nil
end

function Kit.progress(st)
	if not st.model or not st.dirty then return end
	st.dirty = false
	st.new, st.faults = Model.review(st.model, st.seen)
	st.review_count = st.new + st.faults
	st.groups = Model.groups(st)
	st.visible = {}
	local flattened = {}
	for gi, group in st.groups do
		local fold = st.folds[group.source.path]
		local limit = if fold == 0 or (fold == nil and group.source.kind == "rest") then 0
			elseif fold == true then #group.rows else math.min(#group.rows, WINDOW)
		if #group.rows == 0 then
			table.insert(flattened, { group = gi })
		else
			for n = 1, limit do table.insert(flattened, { group = gi, item = group.rows[n] }) end
			if limit < #group.rows or fold then table.insert(flattened, { group = gi, more = #group.rows - limit, full = fold == true }) end
		end
	end
	st.page_count = math.max(1, math.ceil(#flattened / Kit.PAGE_ROWS))
	local old
	if st.cursor_key and st.restore_cursor ~= false then
		for i, row in flattened do if row.item and row.item.key == st.cursor_key then old = i; break end end
		if old then st.page = math.ceil(old / Kit.PAGE_ROWS) end
	end
	st.page = math.clamp(st.page, 1, st.page_count)
	st.rows = {}
	local start = (st.page - 1) * Kit.PAGE_ROWS + 1
	for i = start, math.min(#flattened, start + Kit.PAGE_ROWS - 1) do
		local row = flattened[i]
		table.insert(st.rows, row)
		if row.item then table.insert(st.visible, row.item) end
	end
	st.restore_cursor = nil
end

local function save_seen(st, item)
	local ok, raw = pcall(st.api.kv.get, SEEN)
	local records = Kv.shallow(if ok and type(raw) == "table" then raw else st.seen)
	local size, oldest, mtime = 0, nil, math.huge
	for path, stamp in records do
		size += 1
		if stamp < mtime then oldest, mtime = path, stamp end
	end
	if size >= 512 and oldest and not records[item.path] then records[oldest] = nil end
	records[item.path] = item.mtime
	Kv.shared(st.api, SEEN, records)
	st.seen = records
	mark(st)
end

local function item_value(st, value)
	local stamp, index = string.match(value or "", "^(%d+):(%d+)$")
	return if tonumber(stamp) == st.stamp then st.model.items[tonumber(index)] else nil
end

local function select_item(st, item)
	st.selected, st.cursor_key, st.project_result, st.project_error, st.project_pending = item.key, item.key, nil, nil, nil
	st.project_focus, st.tip, st.display, st.find = nil, nil, nil, nil
	local col = st.model.columns[st.column]
	Edit.set(st.project, col and Model.short(col.project or "", st.model.home) or "")
	st.callbacks.focus("main.app")
end

local function project_check(st, item, col)
	if st.project_pending then return end
	local path = st.project.text
	if path:sub(1, 2) == "~/" then path = st.model.home .. path:sub(2) end
	if path:sub(1, 1) ~= "/" then st.project_error = "Enter an absolute project folder path"; return end
	local ticket = {}
	st.project_pending, st.project_focus, st.project_error = ticket, nil, nil
	st.callbacks.focus("main.app")
	cli(st, { "discover", "--sphere", col.name, "--project", path, "--json" }, 12000, function(res)
		if not st.active or st.project_pending ~= ticket then return end
		st.project_pending = nil
		local data, why = result(st, res)
		if data and type(data.cells) == "table" then
			st.project_result = { path = path, cell = Model.project_cell(st.model, item, data) }
		else st.project_error = why end
		st.callbacks.render()
	end)
end

local function download(st)
	local ver = st.download
	if not ver or st.installing or st.pending or st.model.sdk.installedVersion ~= ver then return end
	st.download, st.installing, st.error = nil, true, nil
	cli(st, { "install-sdk", "--omp-version", ver }, 30000, function(res)
		st.installing = nil
		if not st.active then return end
		if res.status == 0 then scan(st)
		else st.error = "Could not get the omp " .. ver .. " check. Open Kit again if omp changed." end
		st.callbacks.render()
	end)
end

local function change_column(st, i, only)
	local col = st.model.columns[i]
	if not col then return end
	st.column, st.column_name, st.only = i, col.name, only
	mark(st)
end

local function cursor(st, dir)
	Kit.progress(st)
	local i = 0
	for index, item in st.visible do if item.key == st.cursor_key then i = index; break end end
	if i > 0 and not st.visible[i + dir] and st.page + dir >= 1 and st.page + dir <= st.page_count then
		st.page += dir
		st.restore_cursor = false
		mark(st)
		Kit.progress(st)
		i = if dir == 1 then 0 else #st.visible + 1
	end
	local item = st.visible[if i == 0 then 1 else math.clamp(i + dir, 1, math.max(1, #st.visible))]
	if item then st.cursor_key = item.key; st.callbacks.reveal("main.app.body.kit.grid.r" .. item.index) end
end

function Kit.act(st, act, value)
	if not st.active then return false end
	if st.display and act ~= "kit-display" and act ~= "kit-group" and act ~= "kit-shelf" and act ~= "kit-find" then
		st.display = nil
		if act:sub(1, 4) == "kit-" then return true end
	end
	if act:sub(1, 4) ~= "kit-" then return false end
	if st.download and act ~= "kit-download-ok" and act ~= "kit-download-cancel" then return true end
	if st.selected and act ~= "kit-close" and act ~= "kit-seen" and act ~= "kit-open" and act ~= "kit-source"
		and act ~= "kit-copy-command" and act ~= "kit-ask" and act ~= "kit-check" then return true end
	if act ~= "kit-info" and act ~= "kit-notices" then st.tip = nil end
	if act == "kit-refresh" then scan(st)
	elseif act == "kit-find" then st.find = true; st.display = nil; st.callbacks.focus(FIND)
	elseif act == "kit-find-close" then st.find = nil; st.callbacks.focus("main.app")
	elseif act == "kit-find-clear" then Edit.set(st.query, ""); st.page, st.cursor_key = 1, nil; mark(st); st.callbacks.focus(if st.find then FIND else "main.app")
	elseif act == "kit-display" then st.display = not st.display or nil
	elseif act == "kit-info" or act == "kit-notices" then st.tip = if st.tip == act then nil else act
	elseif act == "kit-download-cancel" then st.download = nil
	elseif act == "kit-download-ok" then download(st)
	elseif not st.model then return true
	elseif act == "kit-download" and not st.installing then st.download = st.model.sdk.installedVersion
	elseif act == "kit-group" then st.by_kind = not st.by_kind; mark(st)
	elseif act == "kit-shelf" then st.hide_shelf = not st.hide_shelf; mark(st)
	elseif act == "kit-other" then
		for _, bundle in st.model.bundles do
			if bundle.path == value and bundle.other then st.callbacks.open(bundle.path); break end
		end
	elseif act == "kit-review" then st.review, st.page, st.cursor_key = not st.review, 1, nil; mark(st)
	elseif act == "kit-row" then local item = item_value(st, value); if item then select_item(st, item) end
	elseif act == "kit-close" then st.selected, st.project_focus, st.project_pending = nil, nil, nil; st.callbacks.focus("main.app")
	elseif act == "kit-seen" then
		local item = item_value(st, value)
		if st.review and item and item.group.kind == "learned" and item.mtime then
			save_seen(st, item); st.selected = nil
		end
	elseif act == "kit-open" or act == "kit-source" or act == "kit-copy-command" or act == "kit-ask" then
		local item = item_value(st, value)
		if item and st.selected == item.key then
			if act == "kit-copy-command" then st.callbacks.copy("chezmoi edit -- '" .. item.path:gsub("'", "'\\''") .. "'")
			elseif act == "kit-ask" then
				local brief = "Inspect this Kit item without changing files. Explain what supplies it and how a new omp session uses it.\n\n"
					.. item.kind .. ": " .. item.name .. "\nSource: " .. item.path
				if st.callbacks.ask then
					st.selected, st.project_focus = nil, nil
					st.callbacks.ask(brief)
				else st.callbacks.copy(brief) end
			else
				local path = if act == "kit-source" then (item.owner and item.owner.source) or item.path else item.path
				if path:sub(1, 1) == "/" then st.callbacks.open(path) end
			end
		end
	elseif act == "kit-check" then
		local item = st.selected and st.model.items[st.model.by_key[st.selected]]
		local col = st.model.columns[st.column]
		if item and col and st.model.sdk.status == "ready" then project_check(st, item, col) end
	elseif act == "kit-column" then
		local i = tonumber(value)
		if i then change_column(st, i, not (st.only and st.column == i)) end
	elseif act == "kit-column-step" then
		local i = st.column + (tonumber(value) or 0)
		change_column(st, math.clamp(i, 1, math.max(1, #st.model.columns)), true)
	elseif act == "kit-column-all" then st.only = false; mark(st)
	elseif act == "kit-next" or act == "kit-prev" then
		st.page += if act == "kit-next" then 1 else -1; st.cursor_key, st.restore_cursor = nil, false; mark(st)
		st.callbacks.reveal("main.app.body.kit.grid.top", "start")
	elseif act == "kit-fold" then
		Kit.progress(st)
		local g = st.groups[tonumber(value) or 0]
		if g then
			local id = g.source.path
			st.folds[id] = if st.folds[id] == true then nil else true
			if g.source.kind == "rest" and st.folds[id] == nil then st.folds[id] = 0 end
			mark(st)
		end
	elseif act == "kit-cursor-down" or act == "kit-cursor-up" then cursor(st, if act == "kit-cursor-down" then 1 else -1)
	elseif act == "kit-cursor-open" then
		Kit.progress(st)
		for _, item in st.visible do if item.key == st.cursor_key then select_item(st, item); break end end
	end
	return true
end

function Kit.event(st, ev)
	if not st or not st.active then return false end
	if ev.ev == "action" and type(ev.act) == "string" then
		local act, value = ev.act:match("^([^=]+)=(.*)$")
		if act then return Kit.act(st, act, value) end
		return Kit.act(st, ev.act, ev.value)
	end
	if ev.ev == "focus" and ev.id == FIND then return Kit.act(st, "kit-find") end
	if type(ev.id) ~= "string" then return false end
	local project = ev.id:match("%.kit%-item%.project$") ~= nil
	if project and ev.ev == "focus" then st.project_focus = true; return true end
	if ev.ev ~= "edit" or (not project and ev.id ~= FIND) then return false end
	local buf = if project then st.project else st.query
	if Edit.native(buf, ev, true) == "changed" and not project then st.page, st.cursor_key = 1, nil; mark(st) end
	return true
end

function Kit.key(st, key, bound)
	if not st or not st.active or type(key) ~= "table" then return false end
	local name = key.name
	local plain = not key.alt and not key.meta and not key.ctrl
	if plain and name == "escape" then
		if st.download then st.download = nil
		elseif st.selected then Kit.act(st, "kit-close")
		elseif st.display then st.display = nil
		elseif st.tip then st.tip = nil
		elseif st.find then Kit.act(st, "kit-find-close")
		elseif st.query.text ~= "" then Kit.act(st, "kit-find-clear")
		elseif st.review then Kit.act(st, "kit-review")
		elseif st.only then Kit.act(st, "kit-column-all")
		else return false end
		return true
	end
	if st.download then return plain end
	if st.project_focus or st.find then
		if plain and name == "enter" and st.find then return Kit.act(st, "kit-find-close") end
		-- The check always needs the button, not Return from its path field.
		if name ~= "enter" and #(key.text or "") <= 2048 then
			local buf = if st.project_focus then st.project else st.query
			if Edit.key(buf, key) == "changed" and not st.project_focus then st.page, st.cursor_key = 1, nil; mark(st) end
		end
		return true
	end
	if st.selected then return plain end
	if bound then return Kit.act(st, bound.act, bound.value) end
	return false
end

return Kit
