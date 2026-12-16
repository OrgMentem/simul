--!strict
-- The fixture's omp rewind page (lib/rewind_page.luau): omp's own page for
-- five turns of an agent, in the shape omp 19.6.1 draws it in Tern (probed
-- 2026-12-15): message cards of yours (`omp.user`), replies whose parts are
-- items of their own (`omp.assistant` col, parts `k0`, `t1`), tool cards;
-- every item clicks `rewind-pick`, omp's pick carries `mark = "pick"` and
-- every item after it `drop`. The pick moves as omp moves it: ↑ ↓ step
-- through the items, ← → jump between your messages.

local RewindTurns = {}

local n = 0
local function id(): string
	n += 1
	return "main/" .. n
end

local PICK = { click = "rewind-pick" }

local function user(text: string, time: string): any
	local row = id()
	return {
		id = row, k = "card", p = { role = "omp.user", tone = "user", actions = PICK },
		c = {
			{ id = row .. "/tools", k = "row", p = { role = "omp.user.tools", align = "center", gap = "xs" }, c = {
				{ id = row .. "/tools/3", k = "text", p = { role = "omp.user.time", spans = { { t = time, s = "dim mono" } } } },
			} },
			{ id = row .. "/1", k = "md", p = { text = text } },
		},
	}
end

local function thinking(text: string, took: number): any
	local row = id()
	return {
		id = row, k = "col", p = { role = "omp.assistant" },
		c = {
			{ id = row .. "/k0", k = "section", p = { role = "omp.thinking", collapsible = true, collapsed = true, head = row .. "/k0/head", took = took, actions = PICK }, c = {
				{ id = row .. "/k0/head", k = "text", p = { spans = { { t = "Thought for " .. math.floor(took / 1000) .. "s", s = "muted" } } } },
				{ id = row .. "/k0/body", k = "md", p = { text = text } },
			} },
		},
	}
end

local function reply(text: string): any
	local row = id()
	return { id = row, k = "col", p = { role = "omp.assistant" }, c = { { id = row .. "/t1", k = "md", p = { text = text, actions = PICK } } } }
end

local function read(path: string): any
	return { id = id(), k = "tool", p = { name = "read", title = "Read", target = path, targetKind = "path", status = "done", role = "omp.tool.read", took = 3, actions = PICK } }
end

local function edit(path: string, at: number, lines: { string }, meta: string): any
	local row = id()
	return {
		id = row, k = "tool",
		p = { name = "edit", title = "Edit", target = path .. ":" .. at, targetKind = "path", status = "done", frame = "card", meta = { meta }, role = "omp.tool.edit", took = 6, actions = PICK },
		c = { { id = row .. "/0", k = "diff", p = { path = path, hunks = { { oldStart = at, newStart = at, lines = lines } } } } },
	}
end

local function bash(command: string, output: string, took: number): any
	local row = id()
	return {
		id = row, k = "tool",
		p = { name = "bash", title = "Bash", target = command, targetKind = "command", status = "done", role = "omp.tool.bash", took = took, actions = PICK },
		c = { { id = row .. "/out", k = "ansi", p = { text = output, role = "omp.tool.bash.output" } } },
	}
end

local function page(newest: string?): { any }
	n = 0
	return {
		user("Where do the lane headers get their counts?", "09:12 AM"),
		thinking("The lanes draw in lib/v_lanes.luau. I'll read the header code first.", 1800),
		read("lib/v_lanes.luau"),
		reply("`Lanes.header` in `lib/v_lanes.luau` counts the cards of each lane; the dock repeats the same counts."),
		user("Show me the card gaps on the phone.", "09:20 AM"),
		bash("grep -n 'gap' lanes.css", "12:  gap: 8px;\n31:  gap: 14px;\n58:  gap: 4px;", 1400),
		reply("The phone uses 4 px between cards (line 58), against 14 px on the Mac. The cards touch on a small screen."),
		user("Move the counts into the lane header.", "09:31 AM"),
		thinking("The header already has room on the right. The dock's copy of the counts can go.", 2600),
		edit("lib/v_lanes.luau", 42, {
			" local head = U.div(\"lane-head\", {",
			"   U.text(\"lane-name\", lane.name),",
			"+  U.text(\"lane-count\", tostring(#lane.cards)),",
			" })",
		}, "+1"),
		bash("luau tests/lanes.test.luau", "ok  48 checks", 2100),
		reply("Each lane header now shows its count. The lane tests pass."),
		user("Add the oldest wait beside the count.", "09:44 AM"),
		edit("lib/v_lanes.luau", 44, {
			"-  U.text(\"lane-count\", tostring(#lane.cards)),",
			"+  U.text(\"lane-count\", tostring(#lane.cards) .. \" · \" .. oldest(lane)),",
		}, "+1 −1"),
		bash("luau tests/lanes.test.luau", "ok  49 checks", 2300),
		reply("The header reads `3 · 12m` now: three cards, the oldest waiting 12 minutes."),
		user(newest or "Tighten the card gaps on the phone.", "10:02 AM"),
		thinking("The header has room for the counts and the oldest wait. I will add them and tighten the card gaps on the phone.", 2200),
		read("lanes.css"),
		edit("lanes.css", 58, { "-  gap: 4px;", "+  gap: 10px;" }, "+1 −1"),
		bash("luau tests/lanes.test.luau", "ok  49 checks", 2200),
		reply("The phone's cards are 10 px apart now, and the lane headers carry the counts and the oldest wait."),
	}
end

-- The page's items in order (the nodes that click `rewind-pick`), and
-- whether each is a message of yours.
local function items(rows: { any }): { { node: any, user: boolean } }
	local out = {}
	for _, row in rows do
		if row.p.actions ~= nil then
			table.insert(out, { node = row, user = row.p.role == "omp.user" })
		elseif row.k == "col" then
			for _, part in row.c do
				if part.p.actions ~= nil then table.insert(out, { node = part, user = false }) end
			end
		end
	end
	return out
end

-- omp's pick per pane (an item's id); nil: the newest message of yours.
local picks: { [number]: string } = {}

local function place(list: { { node: any, user: boolean } }, pane: number): number
	local want = picks[pane]
	local newest = 1
	for i, item in list do
		if item.user then newest = i end
		if want ~= nil and item.node.id == want then return i end
	end
	return newest
end

-- omp's page for the card's prompt `newest`: from the `want`-th newest
-- message of yours, with omp's marks.
function RewindTurns.read(pane: number, newest: string?, want: number): any
	local rows = page(newest)
	local list = items(rows)
	local at = place(list, pane)
	for i, item in list do
		item.node.p.mark = if i == at then "pick" elseif i > at then "drop" else nil
	end
	local users: { number } = {}
	for i, row in rows do
		if row.p.role == "omp.user" then table.insert(users, i) end
	end
	local first = if #users > want then users[#users - want + 1] else 1
	local out = {}
	for i = first, #rows do table.insert(out, rows[i]) end
	local earlier = 0
	for _, u in users do
		if u < first then earlier += 1 end
	end
	return {
		sf = "s:2", rows = out, users = #users, earlier = earlier, truncated = false,
		pick = list[at].node.id, counter = at .. "/" .. #list,
	}
end

-- A move on the page (RewindPage.Op): returns omp's pick before it.
function RewindTurns.move(pane: number, op: any): string
	local list = items(page(nil))
	local at = place(list, pane)
	local before = list[at].node.id
	if op.kind == "act" then
		for _, item in list do
			if item.node.id == op.id then picks[pane] = op.id end
		end
	elseif op.key == "up" or op.key == "down" then
		local i = math.clamp(at + (if op.key == "up" then -1 else 1), 1, #list)
		picks[pane] = list[i].node.id
	elseif op.key == "left" or op.key == "right" then
		local step = if op.key == "left" then -1 else 1
		local i = at + step
		while i >= 1 and i <= #list and not list[i].user do i += step end
		if i >= 1 and i <= #list then picks[pane] = list[i].node.id end
	end
	return before
end

-- The words of omp's pick when it is a message of yours (omp gives them
-- back to its composer), and the page closes.
function RewindTurns.rewind(pane: number, pick: string?, newest: string?): (boolean, string?)
	local list = items(page(newest))
	local at = place(list, pane)
	picks[pane] = nil
	if pick ~= list[at].node.id then return false, nil end
	local item = list[at]
	if not item.user then return true, nil end
	for _, kid in item.node.c do
		if kid.k == "md" then return true, kid.p.text end
	end
	return true, nil
end

-- The same turns as the extension's outline (lib/rewind_card.luau): your
-- messages and each turn's last reply, with its steps and edits. Its ids
-- are omp's with `-` for `/`, as an outline's entry ids hold no slash.
function RewindTurns.outline(newest: string?): { any }
	local out = {}
	local steps, edits, answer = 0, 0, nil
	local function close()
		if answer ~= nil then
			table.insert(out, { id = (string.gsub(answer.id, "/", "-")), k = "answer", text = answer.p.text, steps = steps, edits = edits })
		end
		steps, edits, answer = 0, 0, nil
	end
	for _, row in page(newest) do
		if row.p.role == "omp.user" then
			close()
			for _, kid in row.c do
				if kid.k == "md" then table.insert(out, { id = (string.gsub(row.id, "/", "-")), k = "user", text = kid.p.text }) end
			end
		elseif row.k == "tool" then
			steps += 1
			if row.p.name == "edit" then edits += 1 end
		elseif row.k == "col" then
			for _, part in row.c do
				if part.k == "md" then answer = part end
			end
		end
	end
	close()
	-- An auto-compaction after the third turn's last step (its answer row
	-- stands for an earlier point, so the point just before it shows too).
	for i, row in out do
		if row.k == "user" and string.find(row.text, "^Add the oldest wait") ~= nil then
			table.insert(out, i, {
				id = "fx-compact", k = "compaction", before = "fx-compact-prev", tokens = 182400,
				text = "Make the lane headers carry the control-room facts",
			})
			break
		end
	end
	return out
end

return RewindTurns
