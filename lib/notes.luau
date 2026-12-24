--!strict
-- Window-only notes. A pane's transcript and omp's rewind overlay can have
-- the same node ids. Always bind the ranges to the surface we read.
local require = require("./once")(function(path: string): any return (require(path)) end)
local Notes = {}
local WAIT, REWIND = "simul-wait", "simul-rewind"
-- SurfaceOpts has no tail cursor. Skip a truncated jump rather than
-- highlighting an earlier answer. A rewind can target much older rows.
local TOP = { as = "table", root = "main", depth = 1, nodes = 256 }
local HISTORY = { as = "table", root = "main", depth = 1, nodes = 5000 }
local pending: { [number]: boolean } = {}
local waiting: { [number]: boolean } = {}
local rewinding: { [number]: number } = {}
local picks: { [number]: any } = {}
local store: any = nil
local contracts: any = nil

local function space(b: number): boolean
	return b == 32 or (b >= 9 and b <= 13)
end

-- Scan the last 4 KiB once, backwards. Like Reasons.sentences, end a
-- sentence at a line break or .?! followed by whitespace. The offsets
-- refer to the original source, not a trimmed copy or a UTF-8 character.
function Notes.question(text: string): (number?, number?)
	local limit = math.max(1, #text - 4095)
	local last = #text
	while last >= limit and space(string.byte(text, last)) do last -= 1 end
	local i = last
	while i >= limit do
		local b = string.byte(text, i)
		if b ~= 42 and b ~= 95 and b ~= 126 and b ~= 96 then break end -- *_~`
		i -= 1
	end
	if i < limit or string.byte(text, i) ~= 63 then return nil, nil end
	i -= 1
	while i >= limit do
		local b = string.byte(text, i)
		if b == 10 or ((b == 46 or b == 63 or b == 33) and space(string.byte(text, i + 1))) then break end
		i -= 1
	end
	if i < limit and limit > 1 then return nil, nil end -- sentence extends beyond the scan
	while i < last and space(string.byte(text, i + 1)) do i += 1 end
	local _, marker = string.find(text, "^[%-%*%+]%s+", i + 1)
	if not marker then _, marker = string.find(text, "^%d+%.%s+", i + 1) end
	if not marker then _, marker = string.find(text, "^#+%s+", i + 1) end
	return marker or i, last
end

local function role(node: any): string?
	local p = node.p
	if not p then return nil end
	if node.k == "card" and p.chatPart == "prompt" then return "omp.user" end
	if node.k == "col" and p.chatPart == "reply" then return "omp.assistant" end
	if p.role then return p.role end
end

-- Find a turn from the tail, not by a substring match across the chat.
-- The outline has one final answer per turn, the surface can have many
-- assistant rows. A newer prompt always ends the search for its answer.
local function row_at(rows: { any }, later: number, user: boolean): string?
	for i = #rows, 1, -1 do
		local row = rows[i]
		local who = role(row)
		if who == "omp.user" then
			if later == 0 then return if user then row.id else nil end
			later -= 1
		elseif later == 0 and not user and who == "omp.assistant" then
			return row.id
		end
	end
	return nil
end

-- Read message bodies only: a folded thought, a tool, a timestamp and a
-- copy button aren't part of the answer. A plain text node counts its
-- drawn spans, an md node its source, both in zero-based UTF-8 bytes.
local function body(node: any, parts: { any })
	local p = node.p or {}
	if node.k == "tool" or node.k == "row" or p.chatPart == "thought" or string.match(p.role or "", "^omp%.thinking") then return end
	local text = nil
	if node.k == "md" or node.k == "text" then
		text = p.text
		if node.k == "text" and p.spans then
			local spans = {}
			for _, span in p.spans do table.insert(spans, span.t) end
			text = table.concat(spans)
		end
	end
	if type(text) == "string" and text ~= "" then
		table.insert(parts, { node = node.id, text = text, of = if node.k == "md" then "source" else "drawn" })
	end
	for _, child in node.c or {} do body(child, parts) end
end

local function read(cx: any, pane: number, opts: any): any
	local ok, tree = pcall(function() return cx.session:surface(pane, opts) end)
	return if ok and type(tree) == "table" and tree.main and tree.surface then tree else nil
end

local function message(cx: any, pane: number, later: number, user: boolean, outline: any): (string?, any?)
	local top = read(cx, pane, outline)
	if not top or top.surface.role ~= "omp.session" or top.main.more or not top.main.c then return nil, nil end
	local id = row_at(top.main.c, later, user)
	if not id then return nil, nil end
	local row = read(cx, pane, { root = id, nodes = 500 })
	if not row or row.surface.id ~= top.surface.id or row.main.id ~= id then return nil, nil end
	return row.surface.id, row.main
end

local function unmark(cx: any, pane: number, id: string)
	pcall(function() cx.session:unannotate(pane, id) end)
end

local function mark(cx: any, pane: number, spec: any): boolean
	local ok, set = pcall(function() return cx.session:annotate(pane, spec) end)
	return ok and set == true
end

local function highlight(cx: any, pane: number)
	-- The assistant block may hold several md parts and a thought.
	-- row_at counts in turn order: 0 is in the newest message.
	local sf, row = message(cx, pane, 0, false, TOP)
	if not row then return end
	local parts = {}
	body(row, parts)
	local part = parts[#parts]
	if not part then return end
	local first, last = Notes.question(part.text)
	if first == nil then return end
	if mark(cx, pane, {
		id = WAIT, surface = sf, look = "highlight", tone = "warning", badge = "waiting", title = "Reply in Simul",
		ranges = { { node = part.node, from = first, to = last, of = part.of } },
	}) then waiting[pane] = true end
end

-- Keep both surface reads off the jump link's time budget. A reply or
-- a new turn can cancel the pending highlight before the timer runs.
function Notes.jump(api: any, agent: any)
	if agent.program ~= "omp" or agent.reason_kind ~= "asks" or agent.state ~= "idle" then return end
	local pane = agent.pane
	if pending[pane] then return end
	pending[pane] = true
	api.timer(0, function(cx: any?)
		if not pending[pane] then return end
		pending[pane] = nil
		if cx ~= nil then highlight(cx, pane) end
	end)
end

-- The card's ids are session entries, not TSP node ids. Check the text
-- within the chosen turn: an old turn may no longer be on the surface
-- (compaction or resume). Never underline a different turn in its place.
local function target(cx: any, pick: any, data: any): (string?, { any }?)
	local sf, row, expected
	if type(pick.pick) == "number" then
		local at = pick.pick
		local item = data.rows[at]
		if not item or (item.k ~= "user" and item.k ~= "answer") or not item.text then return nil, nil end
		local later = 0
		for i = at + 1, #data.rows do
			if data.rows[i].k == "user" then later += 1 end
		end
		sf, row = message(cx, pick.pane, later, item.k == "user", HISTORY)
		expected = item.text
	else
		-- Every step: omp itself names the selected node, including nodes
		-- nested in a reply. An old acknowledgement cannot move the note.
		local tree = read(cx, pick.pane, { root = pick.pick, nodes = 500 })
		if not tree or tree.surface.role ~= "omp.rewind" or tree.surface.id ~= data.sf
			or tree.main.id ~= pick.pick or not tree.main.p or tree.main.p.mark ~= "pick" then return nil, nil end
		sf, row = data.sf, tree.main
	end
	if not row then return nil, nil end
	local parts, ranges = {}, {}
	body(row, parts)
	for _, part in parts do
		if #ranges == 16 then break end
		if expected == nil or string.find(expected, part.text, 1, true) or string.find(part.text, expected, 1, true) then
			table.insert(ranges, { node = part.node, from = 0, to = #part.text, of = part.of })
		end
	end
	return sf, if #ranges > 0 then ranges else nil
end

-- Both pickers publish only the current pick, through a link to the
-- roster's home window. The pane note is stable while it lives: a new
-- window's cached store already holds the transfer the roster picked in.
function Notes.rewind(cx: any, roster: number, pick: any?, api: any)
	local old = picks[roster]
	if not old and not pick then return end
	if old and pick and old.pane == pick.pane and old.req == pick.req and old.pick == pick.pick then return end
	picks[roster] = pick
	if old and rewinding[old.pane] == roster then
		unmark(cx, old.pane, REWIND)
		rewinding[old.pane] = nil
	end
	if not pick then return end
	local data = store.get(api, contracts.rewind_key(roster))
	if not data or data.pane ~= pick.pane or data.req ~= pick.req or not data.rows then return end
	local sf, ranges = target(cx, pick, data)
	if ranges and mark(cx, pick.pane, {
		id = REWIND, surface = sf, look = "underline", badge = "rewind to", ranges = ranges,
	}) then rewinding[pick.pane] = roster end
end

function Notes.clear(cx: any, pane: number)
	pending[pane] = nil
	if waiting[pane] then
		waiting[pane] = nil
		unmark(cx, pane, WAIT)
	end
	if rewinding[pane] then
		rewinding[pane] = nil
		unmark(cx, pane, REWIND)
	end
end

function Notes.clicked(ev: any): boolean
	return ev.act == "click" and ev.id == WAIT and waiting[ev.pane] == true
end

-- A roster's rewind link is seen by every window on the host.
-- Only the window whose list holds its agent may mark or clear the pane.
function Notes.route(agents_fn: () -> ({ any }?), api: any): (link: any, cx: any) -> any
	local Model = require("./model")
	return function(link: any, cx: any): any
		local owner, target_pane, req, pick = string.match(link.url, "^tern%-simul://rewind%-note/(%d+)/(%d+)/(.-)/(.+)$")
		if owner == nil then
			owner, target_pane = string.match(link.url, "^tern%-simul://rewind%-note%-clear/(%d+)/(%d+)$")
		end
		local roster, pane = tonumber(owner), tonumber(target_pane)
		if not roster or not pane then return nil end
		if req == nil then
			local old = picks[roster]
			if not old or old.pane ~= pane then return nil end
			Notes.rewind(cx, roster, nil, api)
		else
			local ok, list = pcall(agents_fn)
			if not ok or not list or not Model.by_pane(list, pane) then return nil end
			pcall(Notes.rewind, cx, roster, { pane = pane, req = req, pick = tonumber(pick) or pick }, api)
		end
		return { handled = true }
	end
end

store, contracts = require("./store"), require("./contracts")

return Notes
