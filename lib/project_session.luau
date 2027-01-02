--!strict
-- The Tern session of a project: where a new, resumed or brought-back agent
-- goes. It is the session named like the project (letter case ignored), on
-- the host the window shows; with none, Simul makes one with the project's
-- name (user, 2026-12-05: "simul should make a session named after the
-- project, if one doesn't exist"). The user keeps one Tern session per project
-- (PRODUCT.md), so the name is the user's own word for the place. Before
-- 0.341.0 the session that held most of a folder's agents decided, which
-- kept every new agent of a moved project in the session its first agents
-- happened to open in.
--
-- `cx.sessions:create` switches the window to the new session and opens a
-- shell tab there (agents.md, probed 2026-11-01). `move` moves the agent in,
-- closes the session's other blocks and switches back, all in one callback,
-- so the view comes back to the session you were in.

local Jump = require("./jump")
local NewFolder = require("./new_folder")

local ProjectSession = {}

export type Row = { id: number, name: string, host: number? }

-- Lower case of the letters Tern users name sessions with: ASCII, Latin-1,
-- Latin Extended-A, Greek and Cyrillic (`string.lower` changes ASCII only,
-- so `Étude` would miss `étude`). Text that is not UTF-8 gets `string.lower`.
local function fold_code(c: number): number
	if (c >= 0x41 and c <= 0x5A) or (c >= 0xC0 and c <= 0xDE and c ~= 0xD7) then
		return c + 32
	elseif c >= 0x100 and c <= 0x17F then
		-- Pairs: upper even, lower odd, except where the pairs shift by one.
		if (c >= 0x139 and c <= 0x148) or (c >= 0x179 and c <= 0x17E) then
			return if c % 2 == 1 then c + 1 else c
		elseif c == 0x130 or c == 0x138 or c == 0x149 or c == 0x178 then
			return if c == 0x178 then 0xFF else c
		end
		return if c % 2 == 0 then c + 1 else c
	elseif c >= 0x391 and c <= 0x3A9 and c ~= 0x3A2 then
		return c + 32
	elseif c >= 0x410 and c <= 0x42F then
		return c + 32
	elseif c >= 0x400 and c <= 0x40F then
		return c + 80
	end
	return c
end

function ProjectSession.fold(text: string): string
	local ok, out = pcall(function()
		local codes = {}
		for _, c in utf8.codes(text) do
			table.insert(codes, fold_code(c))
		end
		return utf8.char(table.unpack(codes))
	end)
	return if ok then out else string.lower(text)
end

-- The session named like `project`, ignoring letter case, the lowest id on a
-- tie; with `host`, only that host's sessions.
function ProjectSession.named(list: { Row }, project: string, host: number?): number?
	if project == "" then
		return nil
	end
	local want = ProjectSession.fold(project)
	local best: number? = nil
	for _, row in list do
		if (host == nil or row.host == host) and ProjectSession.fold(row.name) == want and (best == nil or row.id < best) then
			best = row.id
		end
	end
	return best
end

-- The session that holds `pane`, nil while the window does not list it; and
-- whether the pane has the focus.
local function session_of(cx: any, pane: number): (number?, boolean)
	for _, row in cx.session:panes() do
		if row.pane == pane then
			for _, info in cx.session:sessions() do
				if row.tab ~= nil and table.find(info.tabs, row.tab) then return info.id, row.focused == true end
			end
		end
	end
	return nil, false
end

-- The blocks of session `id` other than `pane`.
local function others(cx: any, id: number, pane: number): { number }
	local tabs: { [number]: boolean } = {}
	for _, info in cx.session:sessions() do
		if info.id == id then
			for _, tab in info.tabs do
				tabs[tab] = true
			end
		end
	end
	local out = {}
	for _, row in cx.session:panes() do
		if row.pane ~= pane and row.tab ~= nil and tabs[row.tab] then
			table.insert(out, row.pane)
		end
	end
	return out
end

-- Moves `pane` (just opened in the current session) to a new tab of the
-- session of `project`, without moving your view; makes that session first
-- when none is named like the project. `cwd` is the new session's folder; the
-- home folder, `/` and a temp agent's folder belong to no project, as in
-- lib/places.luau. False and why when nothing moved.
-- `from`: the session that holds the pane, when that is not the one you are in.
function ProjectSession.move(cx: any, pane: number, project: string, cwd: string, home: string?, from: number?): (boolean, string?)
	if project == "" or cwd == home or cwd == "/" or NewFolder.in_temp(cwd) then
		return false, "the folder names no project"
	end
	local current = cx.sessions:current()
	local found = ProjectSession.named(cx.sessions:list(), project, current.host)
	if found == (from or current.id) then
		return true, nil
	end
	if found ~= nil then
		local tab, err = cx.layout:move_to_new_tab(pane, found, { focus = false })
		return tab ~= nil, err
	end
	local made = cx.sessions:create({ name = project, cwd = cwd })
	local moved = false
	local ok, tab, err = pcall(function()
		local tab, why = cx.layout:move_to_new_tab(pane, made.id, { focus = false })
		moved = tab ~= nil
		if moved then
			-- The shell (or block chooser) the new session started with,
			-- read after the move so a list that was late still shows it.
			for _, other in others(cx, made.id, pane) do
				cx.layout:close(other)
			end
		end
		return tab, why
	end)
	if not moved then
		-- No agent went in: the session holds only its first shell.
		pcall(function()
			cx.sessions:close(made.id)
		end)
	end
	-- Back to the session you were in, by name when Tern rejects the id.
	pcall(Jump.switch_session, cx, current.id)
	if not ok then
		return moved, tostring(tab)
	end
	return moved, err
end

-- `move` once the folder's project is known, from the session that holds the
-- pane (the one you are in, for a new pane the window does not list yet):
-- `look` gives nil while its files are not read yet (lib/mount_fs.luau). A
-- stand-in name could make a session that nothing removes, so without an
-- answer in time the agent stays where it is. So does one that you closed,
-- moved or went into meanwhile. `failed` gets each reason, also a late one.
-- False and why when it is certain at once that nothing moves. `moved`: it is
-- in its project's session; one of the two is called once.
ProjectSession.FIRST_MS, ProjectSession.LOOK_MS, ProjectSession.LOOKS = 100, 500, 20

function ProjectSession.move_known(timer: any, cx: any, pane: number, look: (cx: any) -> string?, cwd: string, home: string?,
	failed: (why: string) -> (), wait: { left: number, from: number, host: number?, seen: boolean }?, moved: (() -> ())?): (boolean, string?)
	local function stop(why: string): (boolean, string?)
		failed(why)
		return false, why
	end
	local listed = true
	local from: number? = nil
	if wait == nil then
		local ok, at = pcall(session_of, cx, pane)
		from = if ok then at else nil
	else
		from = wait.from
		local ok, at, focused = pcall(session_of, cx, pane)
		-- Tern can list a new pane late.
		listed = ok and at ~= nil
		if not listed and wait.seen then return stop("it is gone") end
		if listed and at ~= wait.from then return stop("it is in another session now") end
		-- A tab does not go away from under your hands.
		if listed and focused then return stop("you are in it") end
	end
	local project = look(cx)
	local current = cx.sessions:current()
	if project ~= nil and listed and (wait == nil or current.host == wait.host) then
		local ok, done, why = pcall(ProjectSession.move, cx, pane, project, cwd, home, from)
		if ok and done == true then
			if moved ~= nil then moved() end
			return true, nil
		end
		return stop(tostring(if ok then why else done))
	end
	local left = if wait then wait.left - 1 else ProjectSession.LOOKS
	if left < 0 then
		return stop(if project == nil then "its folder did not answer" elseif not listed then "the window does not list it"
			else "the window shows another host")
	end
	local again = { left = left, from = from or current.id, host = if wait then wait.host else current.host,
		seen = wait ~= nil and (wait.seen or listed) }
	timer(if wait then ProjectSession.LOOK_MS else ProjectSession.FIRST_MS, function(late: any)
		if late == nil then return failed("no window to move it in") end
		ProjectSession.move_known(timer, late, pane, look, cwd, home, failed, again, moved)
	end)
	return true, nil
end

return ProjectSession
