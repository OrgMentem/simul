-- The module is the hotkeys only (0.232.0): it binds Hyper+A, the URL and
-- the kanata link, stops them all, and never reads the Mac's Focus files.
local F = require("./hammerspoon_fake")
local cases = require("./hammerspoon_cases")
return function(source)
	local eq = F.eq
	local live = '{"schema":2,"live":true,"at":1000}'
	local f = F.new(source, live)
	eq(#f.timers + #f.hotkeys + #f.reads, 0, "load has no side effects")
	eq(f.M.start(), f.M, "start returns the module")
	eq(#f.hotkeys, 1, "start binds the hotkey once")
	f.hotkeys[1].callback()
	eq(f.strokes, 1, "hotkey posts its chord")
	eq(type(f.urls["simul"]), "function", "start binds the URL")
	f.urls["simul"]()
	eq(f.strokes, 2, "URL posts its chord")
	eq(f.M.kanata_timer.active, true, "start runs the kanata timer")
	f.M.on_message("agent:prev")
	eq(f.strokes, 3, "a kanata message posts its chord")
	for _, path in f.reads do
		eq(string.find(path, "DoNotDisturb", 1, true), nil, "never reads the Focus files: " .. path)
	end
	f.M.start()
	eq(f.hotkeys[1].deleted, true, "start again drops the old hotkey")
	eq(#f.hotkeys, 2, "start again binds one new hotkey")
	f.M.stop()
	eq(f.hotkeys[2].deleted, true, "stop drops the hotkey")
	eq(f.urls["simul"], nil, "stop unbinds the URL")
	for _, t in f.timers do eq(t.active, false, "stop ends every timer") end
	eq(f.M.focus_start, nil, "no Focus writer is left")
	cases(source)
end
