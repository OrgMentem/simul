--!strict
-- The fixture's rewind page (lib/rewind_page.luau): omp's own nodes for a
-- few turns of an agent, in the shape omp 19.6 draws them in Tern (probed
-- 2026-12-14 with ~/@dev/tern-plugins/mirror-probe): a message card of
-- yours (`omp.user`, its tools row with the Edit & resend pen and the time,
-- then the Markdown), then the turn's rows: thinking sections, tool cards
-- and the reply.

local RewindTurns = {}

local n = 0
local function id(): string
	n += 1
	return "main/" .. n
end

local function user(text: string, time: string): any
	local row = id()
	return {
		id = row, k = "card", p = { role = "omp.user", tone = "user" },
		c = {
			{ id = row .. "/tools", k = "row", p = { role = "omp.user.tools", align = "center", gap = "xs" }, c = {
				{ id = row .. "/tools/copy", k = "icon", p = { name = "copy", role = "omp.user.tool", actions = { click = "copy-message" } } },
				{ id = row .. "/tools/edit", k = "icon", p = { name = "edit", role = "omp.user.tool", actions = { click = "edit-turn" } } },
				{ id = row .. "/tools/dot", k = "text", p = { text = "·" } },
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
			{ id = row .. "/k0", k = "section", p = { role = "omp.thinking", collapsible = true, collapsed = true, head = row .. "/k0/head", took = took }, c = {
				{ id = row .. "/k0/head", k = "text", p = { spans = { { t = "Thought for " .. math.floor(took / 1000) .. "s", s = "muted" } } } },
				{ id = row .. "/k0/body", k = "md", p = { text = text } },
			} },
		},
	}
end

local function reply(text: string): any
	local row = id()
	return { id = row, k = "col", p = { role = "omp.assistant" }, c = { { id = row .. "/t1", k = "md", p = { text = text } } } }
end

local function read(path: string): any
	return { id = id(), k = "tool", p = { name = "read", title = "Read", target = path, targetKind = "path", status = "done", role = "omp.tool.read", took = 3 } }
end

local function edit(path: string, at: number, lines: { string }, meta: string): any
	local row = id()
	return {
		id = row, k = "tool",
		p = { name = "edit", title = "Edit", target = path .. ":" .. at, targetKind = "path", status = "done", frame = "card", meta = { meta }, role = "omp.tool.edit", took = 6 },
		c = { { id = row .. "/0", k = "diff", p = { path = path, hunks = { { oldStart = at, newStart = at, lines = lines } } } } },
	}
end

local function bash(command: string, output: string, took: number): any
	local row = id()
	return {
		id = row, k = "tool",
		p = { name = "bash", title = "Bash", target = command, targetKind = "command", status = "done", role = "omp.tool.bash", took = took },
		c = { { id = row .. "/out", k = "ansi", p = { text = output, role = "omp.tool.bash.output" } } },
	}
end

local EDITS = { edit = true, write = true }

local function turn(card: any, rows: { any }): any
	local text, pen, time
	for _, kid in card.c do
		if kid.k == "md" then text = kid.p.text end
		if kid.k == "row" then
			for _, tool in kid.c do
				if tool.p.actions ~= nil and tool.p.actions.click == "edit-turn" then pen = tool.id end
				if tool.p.role == "omp.user.time" then time = tool.p.spans[1].t end
			end
		end
	end
	local steps, edits = 0, 0
	for _, row in rows do
		if row.k == "tool" then
			steps += 1
			if EDITS[row.p.name] then edits += 1 end
		end
	end
	return { prompt = text, pen = pen, time = time, user = card, rows = rows, steps = steps, edits = edits }
end

-- The newest `want` of five turns; the newest message is `newest` (the
-- card's prompt) when given.
function RewindTurns.read(newest: string?, want: number): any
	n = 2
	local all = {
		turn(user("Where do the lane headers get their counts?", "09:12 AM"), {
			thinking("The lanes draw in lib/v_lanes.luau. I'll read the header code first.", 1800),
			read("lib/v_lanes.luau"),
			reply("`Lanes.header` in `lib/v_lanes.luau` counts the cards of each lane; the dock repeats the same counts."),
		}),
		turn(user("Show me the card gaps on the phone.", "09:20 AM"), {
			bash("grep -n 'gap' lanes.css", "12:  gap: 8px;\n31:  gap: 14px;\n58:  gap: 4px;", 1400),
			reply("The phone uses 4 px between cards (line 58), against 14 px on the Mac. The cards touch on a small screen."),
		}),
		turn(user("Move the counts into the lane header.", "09:31 AM"), {
			thinking("The header already has room on the right. The dock's copy of the counts can go.", 2600),
			edit("lib/v_lanes.luau", 42, {
				" local head = U.div(\"lane-head\", {",
				"   U.text(\"lane-name\", lane.name),",
				"+  U.text(\"lane-count\", tostring(#lane.cards)),",
				" })",
			}, "+1"),
			bash("luau tests/lanes.test.luau", "ok  48 checks", 2100),
			reply("Each lane header now shows its count. The lane tests pass."),
		}),
		turn(user("Add the oldest wait beside the count.", "09:44 AM"), {
			edit("lib/v_lanes.luau", 44, {
				"-  U.text(\"lane-count\", tostring(#lane.cards)),",
				"+  U.text(\"lane-count\", tostring(#lane.cards) .. \" · \" .. oldest(lane)),",
			}, "+1 −1"),
			bash("luau tests/lanes.test.luau", "ok  49 checks", 2300),
			reply("The header reads `3 · 12m` now: three cards, the oldest waiting 12 minutes."),
		}),
		turn(user(newest or "Tighten the card gaps on the phone.", "10:02 AM"), {
			thinking("The header has room for the counts and the oldest wait. I will add them and tighten the card gaps on the phone.", 2200),
			read("lanes.css"),
			edit("lanes.css", 58, {
				"-  gap: 4px;",
				"+  gap: 10px;",
			}, "+1 −1"),
			bash("luau tests/lanes.test.luau", "ok  49 checks", 2200),
			reply("The phone's cards are 10 px apart now, and the lane headers carry the counts and the oldest wait."),
		}),
	}
	local first = math.max(1, #all - want + 1)
	local turns = {}
	for i = first, #all do
		table.insert(turns, all[i])
	end
	return { turns = turns, earlier = first - 1, sf = "s:1", users = #all, newest = all[#all].user.id, sig = "fixture" }
end

return RewindTurns
