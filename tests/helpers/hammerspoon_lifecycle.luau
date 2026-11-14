local H = require("./hammerspoon_parser")
local fake = require("./hammerspoon_fake")
local J = require("./json")
return function(source)
	local eq = H.eq
	local live = '{"schema":2,"live":true,"focus":{"mode":null,"view":null},"at":1000}'
	local off = '{"schema":2,"live":true,"at":1000}'
	local closed = {
		{ "no file", false }, { "not JSON", "not JSON" },
		{ "another schema", '{"schema":1,"live":true,"focus":{},"at":1000}' },
		{ "live false", '{"schema":2,"live":false,"focus":{},"at":1000}' },
		{ "stale at", '{"schema":2,"live":true,"focus":{},"at":819}' },
		{ "no at", '{"schema":2,"live":true,"focus":{}}' },
		{ "wrong at", '{"schema":2,"live":true,"focus":{},"at":"1000"}' },
		{ "no focus", off }, { "wrong focus", '{"schema":2,"live":true,"focus":false,"at":1000}' },
	}
	for _, case in closed do
		local f = fake(source, "auto", case[2] or nil)
		f.M.start(); f.advance(65)
		eq(f.mac_reads, 0, "gate " .. case[1] .. ": no macOS read")
		eq(f.writes, 0, "gate " .. case[1] .. ": no write")
		eq(#f.watches, 1, "gate " .. case[1] .. ": only export watcher")
		eq(#f.timers, 2, "gate " .. case[1] .. ": only kanata and gate timers")
		eq(#f.logs, 1, "gate " .. case[1] .. ": no repeated console line")
		eq(f.logs[1], f.M.text.closed, "gate " .. case[1] .. ": closed line")
		f.M.stop()
	end
	-- A watcher cannot be our only way to discover a newly created export.
	local missing = fake(source, "auto", nil)
	missing.dirs[missing.export_dir] = nil
	-- Hammerspoon returns its watcher from new/start, without a path-exists
	-- error or forwarding FSEventStreamStart's Boolean. Event delivery is not
	-- promised: this scenario deliberately delivers no native events.
	local native = missing.hs.pathwatcher.new(missing.export_dir, function() error("unexpected watcher event") end)
	eq(type(native), "table", "missing export: fake new returns watcher")
	eq(native:start(), native, "missing export: fake start returns watcher")
	native:stop(); missing.watches = {}
	missing.M.start(); missing.advance(10)
	eq(missing.M.focus_running, true, "missing export: focus part keeps running")
	eq(missing.M.focus_export_watch, nil, "missing export: no watcher before folder exists")
	eq(#missing.watches, 0, "missing export: no native watcher construction")
	eq(missing.mac_reads, 0, "missing export: no macOS reads")
	eq(missing.writes, 0, "missing export: no writes")
	eq(#missing.logs, 2, "missing export: waiting and closed lines only once")
	eq(missing.logs[1], missing.M.text.waiting, "missing export: waiting line")
	eq(missing.logs[2], missing.M.text.closed, "missing export: closed line")
	eq(#missing.hotkeys, 1, "missing export: hotkey bound once")
	missing.hotkeys[1].callback(); missing.urls["agent-radar"](); missing.M.on_message("agent:prev")
	eq(missing.strokes, 3, "missing export: hotkey URL and kanata callbacks work")
	eq(missing.M.kanata_timer.active, true, "missing export: kanata timer stays active")
	missing.dirs[missing.export_dir], missing.files[missing.attention] = true, live
	missing.advance(4.99)
	eq(missing.mac_reads, 0, "missing export: source waits for gate timer")
	missing.advance(0.01) -- NO watcher event, only the five-second gate timer.
	eq(missing.M.focus_open, true, "missing export: gate timer opens gate without event")
	eq(missing.M.focus_export_watch.active, true, "missing export: gate timer starts export watcher")
	eq(missing.writes, 1, "missing export: gate timer leads to first source write")
	eq(missing.logs[3], missing.M.text.readable, "missing export: readable line follows gate timer")
	local watch = missing.M.focus_export_watch
	missing.advance(5)
	eq(missing.M.focus_export_watch, watch, "missing export: reuse existing watcher")
	eq(#missing.logs, 3, "missing export: no repeated waiting line")
	missing.M.stop()
	local f = fake(source, false, live)
	f.M.start(); f.advance(120)
	eq(f.mac_reads, 0, "switch false: no macOS reads")
	eq(f.writes, 0, "switch false: no writes")
	eq(#f.watches, 0, "switch false: no watchers")
	eq(#f.timers, 1, "switch false: only original kanata timer")
	eq(#f.reads, 0, "switch false: no file reads at all")
	eq(#f.logs, 1, "switch false: closed line only once")
	f = fake(source, true, nil)
	f.M.start()
	eq(f.mac_reads, 0, "gate true: first source read waits for its timer")
	f.advance(0)
	eq(f.writes, 1, "gate true: works without export")
	eq(f.M.focus_gate_timer, nil, "gate true: no gate timer")
	eq(f.M.focus_export_watch, nil, "gate true: no export watcher")
	eq(f.files[f.output] and J.decode(f.files[f.output]).mode, "Atlas", "gate true: source mode written")
	f.advance(120)
	eq(f.mac_reads, 6, "source safety timer reads two files per minute")
	eq(f.writes, 1, "source safety timer never writes unchanged state")
	eq(#f.logs, 1, "readable line prints only once")
	f.M.stop()
	f = fake(source, "auto", off)
	f.M.start(); f.files[f.attention] = live
	-- Drive gate timer alone: it cannot read macOS in its callback.
	f.M.focus_gate_timer.callback()
	eq(f.mac_reads, 0, "gate timer reads attention only even when it opens")
	f.advance(0)
	eq(f.writes, 1, "gate on: first source write")
	eq(f.logs[2], f.M.text.readable, "gate on: readable console line")
	local reads = f.mac_reads
	f.M.focus_gate_timer.callback()
	eq(f.mac_reads, reads, "quiet gate timer never reads macOS")
	local oldWatch, oldTimer = f.M.focus_source_watch, f.M.focus_source_timer
	f.files[f.attention] = off; f.event("gate")
	eq(f.M.focus_open, false, "gate off: source closed")
	eq(oldWatch.active, false, "gate off: source watcher stopped")
	eq(oldTimer.active, false, "gate off: source timer stopped")
	f.advance(60); oldWatch.callback(); oldTimer.callback()
	eq(f.mac_reads, reads, "gate off: queued old callbacks cannot read")
	eq(f.writes, 1, "gate off: no write")
	f.files[f.attention] = live; f.event("gate"); f.advance(0)
	eq(f.M.focus_open, true, "gate on-off-on: source restarts")
	eq(f.writes, 1, "gate reopen compares unchanged file")
	f.assertions = H.assertions("mode.b"); f.event("source")
	eq(J.decode(f.files[f.output]).mode, "Brook", "source watcher writes a changed mode")
	local external = '{"version":1,"mode":"Other","areas":["dev"],"by":"other"}'
	f.files[f.output] = external; f.event("source"); f.advance(60)
	eq(f.files[f.output], external, "source event and timer leave another writer alone")
	f.now = 1181; f.M.focus_gate_timer.callback()
	eq(f.M.focus_open, false, "gate timer closes stale export without event")
	reads = f.mac_reads; f.event("source")
	eq(f.mac_reads, reads, "stale gate reads no macOS file")
	f = fake(source, "auto", live)
	f.M.start(); f.advance(0)
	f.files[f.attention] = off
	reads = f.mac_reads; f.event("source")
	eq(f.mac_reads, reads, "source callback rechecks gate before reading")
	-- The first failure never clears. Events during the delay cannot force it.
	f = fake(source, true, nil)
	f.M.start(); f.advance(0); f.files[f.a] = nil; f.event("source")
	local count = f.writes
	reads = f.mac_reads
	f.event("source"); f.advance(0.49)
	eq(f.mac_reads, reads, "retry: events do not read during delay")
	eq(f.writes, count, "retry: no clear before 0.5 seconds")
	f.files[f.a] = "assertions"; f.assertions = H.assertions("mode.b"); f.advance(0.01)
	eq(J.decode(f.files[f.output]).mode, "Brook", "retry: second good read writes mode not null")
	f.files[f.a], f.files[f.c] = nil, nil; f.event("source"); f.advance(0.5)
	eq(J.decode(f.files[f.output]).mode, nil, "retry: confirmed failure clears own mode")
	eq(#J.decode(f.files[f.output]).modes, 6, "retry: confirmed failure keeps list")
	eq(J.decode(f.files[f.output]).looks.Atlas.symbol, "globe", "retry: confirmed failure keeps looks")
	eq(f.logs[2], f.M.text.unreadable, "permission: unreadable line")
	count = #f.logs; f.event("source"); f.advance(0.5)
	eq(#f.logs, count, "permission and reason lines do not repeat")
	f.files[f.a], f.files[f.c] = "assertions", "configurations"; f.event("source")
	eq(f.logs[#f.logs], f.M.text.readable, "permission: recovery changes line")
	f = fake(source, "auto", live)
	f.M.start(); f.files[f.a] = nil; f.advance(0)
	reads = f.mac_reads; f.files[f.attention] = off; f.advance(0.5)
	eq(f.mac_reads, reads, "retry: gate closes before retry source read")
	eq(f.writes, 0, "retry: closed gate writes nothing")
	f.M.stop()
end
