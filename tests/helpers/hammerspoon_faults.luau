local H = require("./hammerspoon_parser")
local fake = require("./hammerspoon_fake")
return function(source)
	local eq = H.eq
	local live = '{"schema":2,"live":true,"focus":{},"at":1000}'
	local faults = { "gate.timer.new", "gate.mode", "gate.watch.new", "gate.watch.start", "source.home", "source.watch.new",
		"source.watch.start", "source.timer.new", "source.initial.new", "source.retry.new", "source.read", "source.decode",
		"log.info", "write.mode", "write.mkdir", "write.uuid", "write.open", "write.bytes", "write.close", "write.rename" }
	for _, fault in faults do
		local f = fake(source, "auto", live, fault)
		eq(#f.steps, 0, "load has no focus side effects: " .. fault)
		if fault == "source.retry.new" then f.files[f.a] = nil end
		eq(f.M.start(), f.M, "fault stays inside start: " .. fault)
		f.advance(0.5)
		eq(#f.hotkeys, 1, "fault binds hotkey once: " .. fault)
		f.hotkeys[1].callback()
		eq(f.strokes, 1, "fault leaves hotkey callback working: " .. fault)
		eq(type(f.urls["agent-radar"]), "function", "fault leaves URL bound: " .. fault)
		f.urls["agent-radar"]()
		eq(f.strokes, 2, "fault leaves URL callback working: " .. fault)
		eq(f.M.kanata_timer.active, true, "fault leaves kanata timer running: " .. fault)
		f.M.on_message("agent:prev")
		eq(f.strokes, 3, "fault leaves kanata commands working: " .. fault)
		if fault ~= "source.read" and fault ~= "source.decode" then
			eq(#f.errors, 1, "fault logs one protected error: " .. fault)
		end
		f.M.stop()
		for _, t in f.timers do eq(t.active, false, "stop ends timer after " .. fault .. ": " .. t.label) end
		for _, w in f.watches do eq(w.active, false, "stop ends watcher after " .. fault .. ": " .. w.label) end
	end
	-- All resource kinds, including pending one-shots, have strong M fields.
	local fields = { "focus_source_watch", "focus_source_timer", "focus_initial_timer", "focus_retry_timer", "focus_export_watch", "focus_gate_timer" }
	for _, retry in { false, true } do
		local f = fake(source, "auto", live)
		f.M.start()
		if retry then f.files[f.a] = nil; f.advance(0) end
		for _, item in f.timers do
			if item.active and item.label ~= "kanata.timer" then
				local held = false
				for _, field in fields do if f.M[field] == item then held = true end end
				eq(held, true, "resource has strong M field: " .. item.label)
			end
		end
		f.M.stop()
		local reads = f.mac_reads
		for _, field in fields do eq(f.M[field], nil, "stop clears field: " .. field) end
		for _, item in f.timers do
			eq(item.active, false, "stop stops timer: " .. item.label)
			if item.label ~= "kanata.timer" then item.callback() end
		end
		for _, item in f.watches do eq(item.active, false, "stop stops watcher: " .. item.label); item.callback() end
		eq(f.mac_reads, reads, "callbacks delivered after stop cannot read")
	end
	-- One stop error cannot stop cleanup or prevent the next hotkey bind.
	for _, label in { "gate.timer", "gate.watch", "source.timer", "source.watch", "source.initial", "source.retry" } do
		local f = fake(source, "auto", live, label .. ".stop")
		f.M.start()
		if label == "source.retry" then f.files[f.a] = nil; f.advance(0) end
		f.M.stop()
		for _, item in f.timers do eq(item.active, false, "stop error still stops timer: " .. label .. "/" .. item.label) end
		for _, item in f.watches do eq(item.active, false, "stop error still stops watcher: " .. label .. "/" .. item.label) end
		f.M.start()
		eq(#f.hotkeys, 2, "stop error allows next hotkey bind: " .. label)
		f.M.stop()
	end
	-- Change every word once at its source. All native diagnostics must follow.
	local emitted = {}
	local function translated(setting, fault)
		local f = fake(source, setting, live, fault)
		for key in f.M.text do f.M.text[key] = "translated:" .. key end
		return f
	end
	local function collect(f)
		for _, lines in { f.logs, f.errors } do
			for _, line in lines do
				local key = line:match("^translated:(.+)$")
				eq(key ~= nil and f.M.text[key] == line, true, "console line comes from M.text")
				emitted[key] = true
			end
		end
		f.M.stop()
	end
	local f = translated(false); f.M.start(); collect(f)
	f = translated(true); f.M.start(); f.advance(0); collect(f)
	f = translated("auto", "gate.watch.new"); f.M.start(); collect(f)
	f = translated("auto"); f.dirs[f.export_dir] = nil; f.M.start(); f.advance(10); collect(f)
	local cases = {
		assertions_unreadable = function(x) x.files[x.a] = nil end,
		configurations_unreadable = function(x) x.files[x.c] = nil end,
		assertions_json = function(x) x.files[x.a] = "not JSON" end,
		configurations_json = function(x) x.files[x.c] = "not JSON" end,
		assertions_shape = function(x) x.assertions = {} end,
		configurations_shape = function(x) x.configurations = {} end,
		assertions_identifier = function(x) x.assertions.data[1].storeAssertionRecords[1].assertionDetails = nil end,
		assertions_unknown = function(x) x.assertions = H.assertions("unknown") end,
		assertions_name = function(x) x.configurations.data[1].modeConfigurations["mode.a"].mode.name = nil end,
	}
	for key, prepare in cases do
		f = translated(true); prepare(f); f.M.start(); f.advance(0.5); collect(f)
		eq(emitted[key], true, "table diagnostic exercised: " .. key)
	end
	for _, key in { "home_missing", "path_missing" } do
		f = fake(source, true, live)
		local detail = key == "home_missing" and "HOME is missing" or "no output path"
		if key == "home_missing" then f.home = nil else f.M.focus_path = function() return nil end end
		f.M.start()
		eq(#f.errors, 1, "path diagnostic logs once: " .. key)
		eq(f.errors[1], "Focus: stopped after error; " .. detail, "path diagnostic full line: " .. key)
		emitted[key] = true
		f.M.stop()
	end
	for key in f.M.text do eq(emitted[key], true, "every M.text line exercised: " .. key) end
end
