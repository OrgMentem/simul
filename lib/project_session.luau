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
-- closes that tab's blocks and switches back, all in one callback, so the
-- view comes back to the session you were in.

local ProjectSession = {}

export type Row = { id: number, name: string, host: number? }

-- The session named like `project`, ignoring letter case, the lowest id on a
-- tie; with `host`, only that host's sessions.
function ProjectSession.named(list: { Row }, project: string, host: number?): number?
	if project == "" then
		return nil
	end
	local want = string.lower(project)
	local best: number? = nil
	for _, row in list do
		if (host == nil or row.host == host) and string.lower(row.name) == want and (best == nil or row.id < best) then
			best = row.id
		end
	end
	return best
end

-- Moves `pane` (just opened in the current session) to a new tab of the
-- session of `project`, without moving your view; makes that session first
-- when none is named like the project. `cwd` is the new session's folder; the
-- home folder and `/` belong to no project, as in lib/places.luau.
-- False and why when nothing moved.
function ProjectSession.move(cx: any, pane: number, project: string, cwd: string, home: string?): (boolean, string?)
	if project == "" or cwd == home or cwd == "/" then
		return false, "the folder names no project"
	end
	local current = cx.sessions:current()
	local found = ProjectSession.named(cx.sessions:list(), project, current.host)
	if found == current.id then
		return true, nil
	end
	if found ~= nil then
		local tab, err = cx.layout:move_to_new_tab(pane, found, { focus = false })
		return tab ~= nil, err
	end
	local made = cx.sessions:create({ name = project, cwd = cwd })
	local ok, tab, err = pcall(function()
		local starts: { [number]: boolean } = {}
		for _, info in cx.session:sessions() do
			if info.id == made.id then
				for _, id in info.tabs do
					starts[id] = true
				end
			end
		end
		local moved, why = cx.layout:move_to_new_tab(pane, made.id, { focus = false })
		if moved ~= nil then
			-- The shell (or block chooser) the new session started with.
			for _, row in cx.session:panes() do
				if row.pane ~= pane and row.tab ~= nil and starts[row.tab] then
					cx.layout:close(row.pane)
				end
			end
		else
			-- No agent went in: the session holds only its first shell.
			cx.sessions:close(made.id)
		end
		return moved, why
	end)
	cx.sessions:switch(current.id)
	if not ok then
		return false, tostring(tab)
	end
	return tab ~= nil, err
end

return ProjectSession
