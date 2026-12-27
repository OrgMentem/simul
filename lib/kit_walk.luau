--!nonstrict
-- The controls that Tab walks in a drawn tree, and the ring on the one in focus. A plugin block keeps the
-- keyboard in one hidden field, so Tab never reaches a plugin's buttons: Kit keeps and draws its own focus.
-- A control is known by what it does (`identity`), never by its place, so a scan or a new render cannot move
-- the focus to a neighbour. `kit_state` handles the keys; `kit_view` draws.
local Model = require("./kit_model")
local U = require("./view_ui")
local Walk = {}

-- Nodes that a Mac never shows, and the fields that only hold a phone's keyboard up.
local HIDDEN = { ["kit-only-ph"] = true, ["kit-touch"] = true, ["kit-ch-ph"] = true, ["ar-keep-tap"] = true,
	-- A pane's ×: esc closes it.
	["kit-ib-x"] = true }
-- Clicks that only take a press on a surface, not a control.
local SURFACES = { ["kit-w-field-leave"] = true, ["kit-outside"] = true, ["kit-display-stay"] = true }
-- Acts that name a sphere's column by its number.
local COLUMN_ACTS = { ["kit-w-cell-row"] = true, ["kit-w-cell-pick"] = true, ["kit-heavy"] = true }
-- Acts that name a row notice by its number.
local NOTICE_ACTS = { ["kit-proactive"] = true, ["kit-proactive-line"] = true, ["kit-stack-later"] = true }

local function has(class, word)
	return class ~= nil and string.find(" " .. class .. " ", " " .. word .. " ", 1, true) ~= nil
end

local function hidden(class)
	if not class then return false end
	for word in string.gmatch(class, "%S+") do if HIDDEN[word] then return true end end
	return false
end

local function notice_id(notice)
	if not notice then return "?" end
	if notice.kind == "rule-secret" then return Model.notice_key(notice) end
	return table.concat({ notice.kind, notice.path or "", notice.sphere or "", notice.stack or "", notice.message or "" }, "\t")
end

-- What `act` does, without the numbers that a scan renews: an item by its key, a sphere by its name, a notice
-- by what it says. An act this does not know keeps its numbers, so its focus ends at the next scan.
function Walk.identity(st, act)
	local name, value = string.match(act, "^([^=]*)=(.*)$")
	if not name then return act end
	-- The switch's act names the state it turns to.
	if name == "kit-w-always" or name == "kit-w-picks-delete" or name == "kit-seen-picks" then return name end
	if name == "kit-w-target" or name == "kit-w-bundle-attach" or name == "kit-w-bundle-detach" then
		return name .. "=" .. (string.match(value, "\31(.*)$") or value)
	end
	if name == "kit-w-drop-regex" then
		local buf = st.fields and st.fields.buffers[value]
		return name .. "=" .. (if buf then buf.text else value)
	end
	if name == "kit-proactive-skill" then
		local panel = st.proactive_panel
		local skill = type(panel) == "table" and panel.skills and panel.skills[tonumber(value) or 0]
		return name .. "=" .. (if skill then skill.path else value)
	end
	if name == "kit-g-move" then
		local form = st.git and st.git.form
		local secret = form and form.secrets and form.secrets[tonumber(value) or 0]
		-- One line can hold two secrets: the field names which.
		return name .. "=" .. (if secret then table.concat({ secret.path, tostring(secret.line), secret.server or "",
			secret["in"] or "", secret.key or "" }, "\t") else value)
	end
	if name == "kit-s-move-to-kit" then
		local install = st.sources.imports and st.sources.imports[tonumber(string.match(value, ":(%d+)$")) or 0]
		return name .. "=" .. (if install then install.lock .. "\t" .. install.name else value)
	end
	if name == "kit-fold" or name == "kit-fold-group" then
		local group = st.groups and st.groups[tonumber(value) or 0]
		return name .. "=" .. (if group then group.source.path or group.source.label else value)
	end
	local model = st.model
	if not model then return act end
	if NOTICE_ACTS[name] then
		local stamp, index = string.match(value, "^(%d+):(%d+)$")
		if tonumber(stamp) ~= st.stamp then return act end
		return name .. "=" .. notice_id(model.row_notices[tonumber(index)])
	end
	if name == "kit-notice-open" then
		local stamp, index = string.match(value, "^(%d+):(%d+)$")
		local notice = tonumber(stamp) == st.stamp and model.orphans and model.orphans[tonumber(index)]
		return if notice then name .. "=" .. (notice.path or "") .. "\t" .. notice.message else act
	end
	local before, stamp, index, rest = string.match(value, "^(.-)(%d+):(%d+)(.*)$")
	if not before or tonumber(stamp) ~= st.stamp or (before ~= "" and string.sub(before, -1) ~= ":") then return act end
	local item = model.items[tonumber(index)]
	if not item then return act end
	if name == "kit-secret-no" then
		return name .. "=" .. item.key .. ":" .. notice_id(model.row_notices[tonumber(string.match(rest, "^:(%d+)$")) or 0])
	end
	local column = COLUMN_ACTS[name] and model.columns[tonumber(string.match(rest, "^:(%d+)$")) or 0]
	return name .. "=" .. before .. item.key .. (if column then ":" .. column.name else rest)
end

-- The act of a control that a phone taps through a field (`U.keep_tap`): the field's key holds it.
local function keep_act(node)
	for _, child in node.c or {} do
		local coded = child.p and type(child.p.key) == "string" and string.match(child.p.key, "^keep%-(.*)$")
		if coded then return (string.gsub(coded, "%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)) end
	end
	return nil
end

-- Appends to `out` the controls under `node`, whose path Tern gives as `path`, in the order they are drawn:
-- { id, act?, field?, node (which takes the ring), path }.
function Walk.collect(st, node, path, out, parent)
	local p = node.p or {}
	local class = p.class
	if hidden(class) then return out end
	if node.k == "editor" then
		table.insert(out, { id = "field:" .. path, field = true, node = parent or node, path = path })
		return out
	end
	local act = p.actions and p.actions.click
	-- What the tap field does, not the button's own click, which can only keep the caret (`kit-field-stay`).
	if has(class, "ar-keep-control") then act = keep_act(node) or act end
	if act and not SURFACES[act] then
		table.insert(out, { id = Walk.identity(st, act), act = act, node = node, path = path })
	end
	local place = 0
	for _, child in node.c or {} do
		if type(child) == "table" then
			local key = child.p and child.p.key
			Walk.collect(st, child, path .. "." .. (if key ~= nil then tostring(key) else tostring(place)), out, node)
		end
		place += 1
	end
	return out
end

function Walk.find(walk, id)
	if walk then
		for i, entry in walk.list do if entry.id == id then return entry, i end end
	end
	return nil
end

-- The end of the path of the field that has the caret, or nil when none has. Kit's one-line Find counts too.
function Walk.caret(st)
	if st.find then return ".find.field.editor" end
	if st.project_focus then return ".project-field.project" end
	local form, secret = st.write.form, st.secrets and st.secrets.form
	if form and st.write_focus then return ".field-" .. st.write_focus .. ".editor" end
	if secret and secret.focus then return ".field-" .. secret.focus .. ".editor" end
	if st.fields and st.fields.focus and not form then return ".field-" .. st.fields.focus .. ".editor" end
	if st.sources.form and st.sources.form.focus then return ".editor" end
	local git = st.git.form
	-- The push result keeps the form: it has no remote field.
	if git and git.focus and (git.screen == "repo" or git.screen == "setup") then return ".remote.editor" end
	return nil
end

-- Moves the focus one control on (`back`: one before), from the focus, else from the field whose path ends with
-- `from`, else from the list's start (its end with `back`). Returns the control.
function Walk.move(st, back, from)
	local walk = st.walk
	local n = #walk.list
	local focus = st.focus
	local at
	if focus and not focus.gone then _, at = Walk.find(walk, focus.id) end
	if not at and from then
		for i, entry in walk.list do
			if entry.field and string.sub(entry.path, -#from) == from then at = i; break end
		end
	end
	at = if at then (at - 1 + (if back then -1 else 1)) % n + 1 elseif back then n else 1
	local entry = walk.list[at]
	st.focus = { id = entry.id, scope = walk.scope, stamp = st.stamp }
	return entry
end

-- Gives each control its own identity and drops none. Controls that `identity` joins and whose acts differ do
-- different things: each then keeps its act as it is, so a scan ends its focus. Controls with one act do one
-- thing, and count up.
local function number(list)
	local first, apart, count = {}, {}, {}
	for _, entry in list do
		local other = first[entry.id]
		if not other then first[entry.id] = entry
		elseif other.act ~= entry.act then apart[entry.id] = true end
	end
	for _, entry in list do
		local id = entry.id
		if apart[id] then id ..= "\31" .. (entry.act or "") end
		count[id] = (count[id] or 0) + 1
		entry.id = if count[id] > 1 then id .. "\31" .. count[id] else id
	end
end

local function add_cap(node, keys)
	local kids = node.c and table.clone(node.c) or {}
	table.insert(kids, U.keycap({ keys = keys }))
	node.c = kids
end

-- A render's walk is `walk` ({ scope, list, sheet?, menu? }), or nil: nothing to walk. The focus stays on its
-- control while that control is drawn in the same place; when it goes, the focus goes, and it never takes a
-- neighbour. When the control goes under the reader (also with its whole place, after a scan), `gone` holds one
-- ⏎ back. Draws the ring, and on a sheet the caps of the button that ⏎ presses and of the one that ⌘⏎ presses.
function Walk.draw(st, walk, now)
	if walk then number(walk.list) end
	st.walk = walk
	local focus = st.focus
	local on
	if focus then
		if not walk or focus.scope ~= walk.scope then
			-- With no scan since the ring was drawn, the reader went elsewhere.
			st.focus = if focus.gone or focus.stamp ~= st.stamp then { gone = true, scope = walk and walk.scope, stamp = st.stamp }
				else nil
		elseif not focus.gone then
			on = Walk.find(walk, focus.id)
			if on then focus.stamp = st.stamp
			else st.focus = { gone = true, scope = focus.scope, stamp = st.stamp } end
		end
	end
	local caret = Walk.caret(st)
	if on and not caret then on.node.p.class = (on.node.p.class or "") .. " is-kbd" end
	if not (walk and walk.sheet) then st.shown = nil; return end
	for _, entry in walk.list do
		local class = entry.node.p.class
		-- Another host manages this Kit: no key takes it over.
		if entry.act == "kit-owner-claim-yes" then continue end
		-- No key discards typed text: the reader presses the button, or walks to it.
		if entry.act and string.find(entry.act, "^kit%-drafts%-discard") then continue end
		if has(class, "is-primary") and (not walk.main or entry.node.p.key == "apply") then walk.main = entry
		elseif has(class, "is-danger") then walk.danger = entry end
	end
	-- What makes the sheet a new one to the reader: its place, its title, and the draft that its apply names.
	local drafted = walk.main or walk.danger
	local key = walk.scope
	if drafted and (string.match(drafted.act, "^kit%-w%-apply=") or string.match(drafted.act, "^kit%-s%-apply=")) then
		key ..= "\31" .. drafted.act
	end
	if not st.shown or st.shown.key ~= key then st.shown = { key = key, at = now } end
	walk.since = st.shown.at
	-- A Git remote that the reader typed takes ⏎ (`Kit.typed_remote`).
	if walk.main and not Walk.typed_remote(st) and (not on or on == walk.main) then add_cap(walk.main.node, { "⏎" }) end
	if walk.danger and (not on or on == walk.danger) then add_cap(walk.danger.node, { "⌘", "⏎" }) end
end

-- A remote URL in the Git sheet that is not the saved one: ⏎ saves it, so it does not press Push.
function Walk.typed_remote(st)
	local form = st.git.form
	if not (form and form.screen == "repo" and form.remote) then return false end
	local remote = st.git.status and st.git.status.remote
	return form.focus == true or form.remote.text ~= (remote and remote.url or "")
end

return Walk
