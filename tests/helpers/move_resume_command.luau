-- Emit the same command the window gives Tern's split, without opening a pane.
local Pane = require("../../spheres/lib/move_panes")
local cwd, inode, executable, session = ...
local layout = { split = function(_, _, _, launch) print(launch.command); return 2 end }
assert(Pane.resume({ layout = layout }, { pane = 1, kind = "direct", cwd_id = inode, profile = cwd,
	argv = { executable } }, session, cwd, { exited = 0 }, cwd, nil, { select(5, ...) }))
