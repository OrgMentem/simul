--!strict
-- Each layer action has the form `layer-act=<layer>|<folder>|<item>|<n>`; an
-- item is its key, after its list and \31 for a line of a list (LayerAct.ref).
-- The last field selects the n-th action in the card header (empty folder),
-- on a folder line (empty key), or on an item. A tap on a line uses a key
-- or a content hash. The
-- roster finds the action again in the fact table, so a node carries no
-- prompt or path. Four kinds: `draft` fills a new agent's prompt in its
-- folder and never sends; `open` opens a file; `link` opens a URL through
-- Tern's link route; `refresh` runs the layer's source now, for the folder
-- or for every folder of the card.
local Layers = require("./layers")
local LayerAct = {}

-- What the roster hands in (roster.luau is at Luau's local limit):
-- columns() the fact table's columns now (Projects.columns; a hook, as
-- lib/v_projects.luau requires lib/layer_sources.luau, which requires the
-- sources) · open_new(cwd, prompt) opens the new-agent
-- sheet with the prompt · open_file(path) opens a file where the tap was ·
-- open_url(url) opens a link · shown(cwd) whether the
-- roster still shows that folder's card (a draft that waits on its run is
-- dropped when the card went, e.g. after a focus change) · run(a, cwd,
-- item) does an action of the Run layer (lib/run_layer.luau), whose kinds
-- are its own (run, stop, log, hide, open, close, stop-all, more, pin,
-- unpin, add).
export type Hooks = {
	columns: () -> { any },
	open_new: (cwd: string, prompt: string?, deferred: boolean?) -> (),
	open_file: (path: string) -> (),
	open_url: (url: string) -> (),
	shown: ((cwd: string) -> boolean)?,
	say: ((text: string, deferred: boolean) -> ())?,
	run: ((a: any, cwd: string?, item: string?) -> ())?,
}

-- Whether what a tap does shows only on the Mac: the Git block, a file in
-- Tern's editor, or a link through the Mac window's link route. The phone
-- runs no window half (no `route.link`), and a block's `cx:open` reaches the
-- Mac's window, so the phone draws these without a tap (projects.css
-- `is-mac`). `act` is a node's act; `kind` the provider action's kind;
-- `layer` the layer whose action it is. The Run layer's kinds are its own
-- (lib/run_layer.luau): its `open` asks the Mac's window half to open the
-- run's page, which the phone shows too (0.331.5).
function LayerAct.mac_only(act: string?, kind: string?, layer: string?): boolean
	if layer ~= "run" and (kind == "open" or kind == "link") then return true end
	if act == nil then return false end
	return string.sub(act, 1, 4) == "git=" or string.sub(act, 1, 9) == "open-url="
end

local function escape(s: string): string
	return (string.gsub(s, "[%%|\31]", function(ch: string): string return string.format("%%%02X", string.byte(ch)) end))
end

local function address(layer: string, cwd: string?, item: string?, slot: string): string
	return "layer-act=" .. escape(layer) .. "|" .. escape(cwd or "") .. "|" .. escape(item or "") .. "|" .. slot
end

-- How an address names a line: two lists of a folder may hold one key.
function LayerAct.ref(item: { key: string, list: string? }): string
	return if item.list ~= nil then item.list .. "\31" .. item.key else item.key
end

-- The line `ref` names in a folder's cell, and its key. A line that left its
-- list (the answer changed under the tap) is found in another only when
-- exactly one holds the key.
local function line_of(cell: any, ref: string): (any?, string)
	local list, key = string.match(ref, "^([^\31]*)\31(.*)$")
	key = key or ref
	local function held(items: { any }?): any?
		for _, it in items or {} do
			if it.key == key then return it end
		end
		return nil
	end
	local lines = cell.lines
	if lines == nil then return held(cell.items), key :: string end
	local there = if list ~= nil then held(lines[list]) else held(cell.own_items)
	if there ~= nil then return there, key :: string end
	local found, n = held(cell.own_items), 0
	if found ~= nil then n = 1 end
	for _, items in lines do
		local it = held(items)
		if it ~= nil then found, n = it, n + 1 end
	end
	return if n == 1 then found else nil, key :: string
end

function LayerAct.id(layer: string, cwd: string?, item: string?, n: number, key: string?): string
	return address(layer, cwd, item, if key ~= nil then "k" .. escape(key) else tostring(n))
end

-- Tests replace the native hash in the plain Luau CLI, as for Actions.sha256.
LayerAct.sha256 = function(data: string): string return tern.sha256(data) end

-- Cache the slot on each immutable parsed action. Equal answers can replace
-- the objects without a redraw, so the slot must depend only on their fields.
local slots: { [any]: string } = setmetatable({}, { __mode = "k" }) :: any
local function tap_slot(tap: any): string
	local slot = slots[tap]
	if slot == nil then
		if tap.key ~= nil then
			slot = "t" .. escape(tap.key)
		else
			-- The parser removes NUL from text and rejects it in paths.
			local content = table.concat({
				tap.kind, tap.cwd or "", tap.path or "", tap.url or "", tap.prompt or "", tap.prompt_from or "",
				tap.label or "", tap.icon or "", tap.title or "",
			}, "\0")
			slot = "u" .. LayerAct.sha256(content)
		end
		slots[tap] = slot
	end
	return slot
end

function LayerAct.tap_id(layer: string, cwd: string, item: string?, tap: any): string
	return address(layer, cwd, item, tap_slot(tap))
end

-- A layer action that a menu names by its kind alone (`m<kind>`): the
-- Run submenu of a project card's menu (RunLayer.menu), whose commands
-- need not have a button on the row.
function LayerAct.menu_id(layer: string, cwd: string, item: string?, kind: string): string
	return address(layer, cwd, item, "m" .. escape(kind))
end

local function unescape(s: string): string
	return (string.gsub(s, "%%(%x%x)", function(hex: string): string return string.char(tonumber(hex, 16) :: number) end))
end

local function menu_parts(value: string): (string?, string?, string?, string?)
	local raw_layer, raw_cwd, raw_item, kind = string.match(value, "^([^|]*)|([^|]*)|([^|]*)|m([^|]+)$")
	if raw_layer == nil then return nil, nil, nil, nil end
	local item = unescape(raw_item :: string)
	return unescape(raw_layer), unescape(raw_cwd :: string), if item ~= "" then item else nil, unescape(kind :: string)
end

-- The action `value` names, its column and its folder (nil: the header's).
-- The last field is the action's place, or `k` and its key (an action that
-- has one is found by it alone, so a stale view cannot pick a neighbour).
function LayerAct.find(columns: { any }, value: string): (any?, any?, string?, string?)
	local raw_layer, raw_cwd, raw_item, which = string.match(value, "^([^|]*)|([^|]*)|([^|]*)|([^|]+)$")
	if raw_layer == nil then
		return nil, nil, nil, nil
	end
	local layer, cwd, item = unescape(raw_layer), unescape(raw_cwd :: string), unescape(raw_item :: string)
	local tag = string.sub(which :: string, 1, 1)
	local tap = tag == "t" or tag == "u"
	local key = if tag == "k" then unescape(string.sub(which :: string, 2)) else nil
	local n = if not tap and key == nil then tonumber(which) else nil
	if not tap and key == nil and n == nil then
		return nil, nil, nil, nil
	end
	for _, col in columns do
		if col.id ~= layer then
			continue
		end
		local owner: any = col
		if cwd ~= "" then
			owner = col.cells[cwd]
			if item ~= "" and owner ~= nil then
				-- Every line of the folder, shown or not: a chip in the header
				-- acts on a line that only its row form shows (a run).
				owner, item = line_of(owner, item)
			end
		end
		local a: any = nil
		if tap then
			if cwd ~= "" and owner ~= nil and owner.tap ~= nil and tap_slot(owner.tap) == which then a = owner.tap end
		elseif owner ~= nil and owner.actions ~= nil and key ~= nil then
			for _, candidate in owner.actions do
				if candidate.key == key then a = candidate; break end
			end
		elseif owner ~= nil and owner.actions ~= nil then
			a = owner.actions[n :: number]
			if a ~= nil and a.key ~= nil then a = nil end
		end
		return a, col, if cwd ~= "" then cwd else nil, if item ~= "" then item else nil
	end
	return nil, nil, nil, nil
end

-- Runs the action `value` names. False when the act was not a layer action;
-- an action that is gone (the facts changed under the tap) does nothing.
function LayerAct.run(act: string, value: any, hooks: Hooks): boolean
	if act ~= "layer-act" then
		return false
	end
	if type(value) ~= "string" then
		return true
	end
	local m_layer, m_cwd, m_item, m_kind = menu_parts(value)
	if m_kind ~= nil then
		-- Only the Run layer's kinds come from a menu; its window checks the
		-- command and the run again.
		if m_layer == "run" and m_cwd ~= "" and hooks.run ~= nil then hooks.run({ kind = m_kind }, m_cwd, m_item) end
		return true
	end
	local a, col, cwd, item = LayerAct.find(hooks.columns(), value)
	if a == nil or col == nil then
		return true
	end
	if col.id == "run" then
		if hooks.run ~= nil then hooks.run(a, cwd, item) end
		return true
	end
	if a.kind == "draft" then
		local at = a.cwd or cwd
		if a.prompt_from == "run" then
			local columns, open_new, shown, say = hooks.columns, hooks.open_new, hooks.shown, hooks.say
			local label = col.label or col.id
			Layers.ask_prompt(col.id, {
				act = { key = a.key, dir = cwd or "", item = item or "" },
				cwd = at,
				-- The action is still there (its chip on: columns are the
				-- layers that are on) and its folder's card still shows.
				current = function()
					local now = LayerAct.find(columns(), value)
					return now ~= nil and now.kind == "draft" and now.prompt_from == "run" and now.cwd == a.cwd
						and (cwd == nil or shown == nil or shown(cwd))
				end,
				deliver = function(folder, prompt) open_new(folder, prompt, true) end,
				failed = if say ~= nil then function() say(label .. " gave no message", true) end else nil,
			})
			-- The program can run for half a minute.
			if say ~= nil then say(label .. " is writing the message", false) end
		elseif at ~= nil then
			hooks.open_new(at, a.prompt)
		end
	elseif a.kind == "open" and a.path ~= nil then
		hooks.open_file(a.path)
	elseif a.kind == "link" and a.url ~= nil then
		hooks.open_url(a.url)
	elseif a.kind == "refresh" then
		local run: ((cwds: { string }) -> ())? = col.refresh
		if run == nil then
			return true
		end
		local folders: { string } = {}
		if a.cwd ~= nil or cwd ~= nil then
			table.insert(folders, (a.cwd or cwd) :: string)
		else
			for folder in col.cells do table.insert(folders, folder) end
			table.sort(folders)
		end
		run(folders)
	end
	return true
end

return LayerAct
