--!strict
-- Window-only notes. A pane's transcript and omp's rewind overlay can have
-- the same node ids. Always bind the ranges to the surface we read.
local Notes = {}
local WAIT, REWIND = "simul-wait", "simul-rewind"
local TOP = { as = "table", root = "main", depth = 1, nodes = 5000 }
local waiting: { [number]: boolean } = {}
local rewinding: { [number]: number } = {}
local picks: { [number]: any } = {}
local store: any = nil
local reasons: any = nil
local contracts: any = nil

-- Reasons.sentences keeps each sentence verbatim. Match only the final
-- one, by its end rather than a search (the question may occur twice).
function Notes.question(text: string): (number?, number?)
	local stop = string.find(text, "%s*$") :: number
	local last = stop - 1
	local sentences = reasons.sentences(text)
	local sentence = sentences[#sentences]
	if not sentence or not string.find(sentence, "[?][*_~`]*$") or string.sub(text, last - #sentence + 1, last) ~= sentence then
		return nil, nil
	end
	return last - #sentence, last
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

local function message(cx: any, pane: number, later: number, user: boolean): (string?, any?)
	local top = read(cx, pane, TOP)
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

function Notes.jump(cx: any, agent: any)
	if not agent or agent.program ~= "omp" or agent.reason_kind ~= "asks" or agent.state ~= "idle" then return end
	local pane = agent.pane
	-- The assistant block may hold several md parts and a thought.
	-- row_at counts in turn order: 0 is in the newest message.
	local sf, row = message(cx, pane, 0, false)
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
		sf, row = message(cx, pick.pane, later, item.k == "user")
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
	if waiting[pane] then
		waiting[pane] = nil
		unmark(cx, pane, WAIT)
	end
	if rewinding[pane] then
		rewinding[pane] = nil
		unmark(cx, pane, REWIND)
	end
end

function Notes.clear_rewind(cx: any, roster: number, pane: number?)
	if pane then
		if rewinding[pane] then
			rewinding[pane] = nil
			unmark(cx, pane, REWIND)
		end
	end
	if picks[roster] then
		local p = picks[roster]
		if p and p.pane and rewinding[p.pane] == roster then
			rewinding[p.pane] = nil
			unmark(cx, p.pane, REWIND)
		end
	end
	picks[roster] = nil
end

function Notes.clicked(ev: any): boolean
	return ev.act == "click" and ev.id == WAIT and waiting[ev.pane] == true
end

-- A roster's rewind link is seen by every window on the host.
-- Only the window whose list holds its agent may mark or clear the pane.
function Notes.route(agents_fn: () -> ({ any }?), api: any): (link: any, cx: any) -> any
	local Model = require("./model")
	return function(link: any, cx: any): any
		local roster, pane, req, pick = string.match(link.url, "^tern%-simul://rewind%-note%-clear/(%d+)/(%d+)$")
		if roster == nil then
			roster, pane, req, pick = string.match(link.url, "^tern%-simul://rewind%-note/(%d+)/(%d+)/(.-)/(.+)$")
			if roster == nil then return nil end
			pane = tonumber(pane)
		else
			roster, pane = tonumber(roster), tonumber(pane)
		end
		local found = nil
		local ok, list = pcall(agents_fn)
		if ok and list then found = Model.by_pane(list, pane) end
		if found == nil then return nil end
		if req == nil then
			pcall(function() Notes.clear_rewind(cx, roster, pane) end)
		else
			local at = tonumber(pick)
			pick = if at ~= nil then at else pick
			pcall(function()
				Notes.rewind(cx, roster, { pane = pane, req = req, pick = pick }, api)
			end)
		end
		return { handled = true }
	end
end

store, reasons, contracts = require("./store"), require("./reasons"), require("./contracts")

return Notes
