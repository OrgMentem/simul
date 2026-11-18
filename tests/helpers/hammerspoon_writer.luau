local H = require("./hammerspoon_parser")
local J = require("./json")
local Areas = require("../../lib/areas")
return function(source)
	local M, eq = H.load(source), H.eq
	local value = M.focus_parse(H.assertions("mode.a"), H.config())
	local function fixture(initial)
		local f = { file = initial, writes = 0, logs = {}, reads = 0, a = H.assertions("mode.a"), c = H.config(), statuses = {} }
		f.api = {
			path = "/test/state/agent-areas/focus.json", assertions = "/source/a", configurations = "/source/c",
			read = function(path) f.reads += 1; if path == "/source/a" then return f.a and "a" elseif path == "/source/c" then return f.c and "c" else return f.file end end,
			decode = function(text) if text == "a" then return f.a elseif text == "c" then return f.c else return J.decode(text) end end,
			write = function(_, text) f.writes += 1; f.file = text end,
			now = function() return 500 end,
			log = function(line) table.insert(f.logs, line) end,
			status = function(unreadable) table.insert(f.statuses, unreadable) end,
		}
		return f
	end
	local f, state = fixture(), {}
	M.focus_observe(state, value, f.api)
	eq(f.writes, 1, "writer: first look with no file writes")
	M.focus_observe(state, value, f.api)
	eq(f.writes, 1, "writer: unchanged source never writes")
	local v = M.focus_parse(H.assertions("mode.b"), H.config())
	M.focus_observe(state, v, f.api)
	eq(f.writes, 2, "writer: mode change writes")
	table.insert(v.modes, "Grove")
	M.focus_observe(state, v, f.api)
	eq(f.writes, 3, "writer: list change writes")
	v.looks.Atlas.tint = "systemRedColor"
	M.focus_observe(state, v, f.api)
	eq(f.writes, 4, "writer: look change writes")
	eq(J.decode(f.file).areas, nil, "writer: no areas key")
	f = fixture(M.focus_text(value, 10))
	M.focus_observe({}, value, f.api)
	eq(f.writes, 0, "writer: first look compares file ignoring metadata")
	local direct = f.file:gsub('"version":1', '"version":1,"areas":["other"]')
	f, state = fixture(direct), {}
	M.focus_observe(state, value, f.api)
	eq(f.file, direct, "writer: unchanged first look keeps another tool areas")
	local external = '{"version":1,"mode":"External","areas":["other"],"by":"other"}'
	f.file = external
	M.focus_observe(state, value, f.api)
	eq(f.file, external, "writer: unchanged source never restores our value")
	M.focus_observe(state, v, f.api)
	eq(J.decode(f.file).areas, nil, "writer: changed source removes another tool areas")
	f, state = fixture(M.focus_text(value, 1)), {}
	M.focus_observe(state, { error = "assertions_unknown", modes = value.modes, looks = value.looks }, f.api)
	eq(J.decode(f.file).mode, nil, "writer: cannot-name clears own mode")
	M.focus_observe(state, { error = "assertions_unknown", modes = value.modes, looks = value.looks }, f.api)
	eq(f.writes, 1, "writer: cannot-name clears only once")
	-- rename transition (Agent Radar → Simul): remove in phase 3
	f, state = fixture('{"version":1,"mode":"Atlas","by":"agent-radar-hammerspoon"}'), {}
	M.focus_observe(state, { error = "assertions_unknown" }, f.api)
	eq(J.decode(f.file).mode, nil, "writer: cannot-name clears legacy owned mode")
	eq(J.decode(f.file).by, "simul-hammerspoon", "writer: clearing a legacy file writes the new tag")
	f.file = f.file:gsub('"by":"simul%-hammerspoon"', '"by":"agent-radar-hammerspoon"')
	M.focus_observe(state, value, f.api)
	eq(J.decode(f.file).mode, "Atlas", "recovery: restores a matching legacy clear")
	eq(J.decode(f.file).by, "simul-hammerspoon", "recovery: restoring a legacy clear writes the new tag")
	for _, initial in { external, false } do
		f = fixture(initial or nil)
		M.focus_observe({}, { error = "assertions_unreadable" }, f.api)
		eq(f.writes, 0, "writer: cannot-name leaves " .. (initial and "another writer" or "absent file"))
	end
	-- Work item 3(b): no output until the second read; recovery never writes null.
	f, state = fixture(), {}; f.a = nil
	eq(M.focus_sample(state, f.api, false), "retry", "writer: failed read requests delayed retry")
	eq(f.writes, 0, "writer: first failure writes nothing")
	f.a = H.assertions("mode.a")
	M.focus_sample(state, f.api, true)
	eq(J.decode(f.file).mode, "Atlas", "writer: good next read writes actual mode")
	-- 3(c): every named failure gets its own line, once per reason transition.
	local reasons = { "assertions_unreadable", "configurations_unreadable", "assertions_json",
		"configurations_json", "assertions_shape", "configurations_shape",
		"assertions_identifier", "assertions_unknown", "assertions_name" }
	f, state = fixture(), {}
	for i, reason in reasons do
		M.focus_observe(state, { error = reason }, f.api)
		M.focus_observe(state, { error = reason }, f.api)
		eq(f.logs[i], M.text[reason], "writer: one case line for " .. reason)
		eq(#f.logs, i, "writer: repeated case stays quiet " .. reason)
	end
	-- 3(d): losing the source list keeps the previous file's list and looks.
	f, state = fixture(M.focus_text(value, 1)), {}; f.a = nil; f.c = nil
	eq(M.focus_sample(state, f.api, false), "retry", "writer: two unreadable sources retry")
	eq(f.writes, 0, "writer: no clearing before confirmed failed read")
	M.focus_sample(state, f.api, true)
	eq(J.decode(f.file).mode, nil, "writer: confirmed read failure clears own mode")
	eq(table.concat(Areas.known(f.file), ","), table.concat(value.modes, ","), "writer: failed read preserves modes")
	eq(Areas.looks(f.file).Atlas.symbol, "globe", "writer: failed read preserves looks")
	-- A source failure is not a macOS change. Keep the last successful value.
	f, state = fixture(M.focus_text(value, 1)), {}
	M.focus_sample(state, f.api, false)
	f.file = external; f.a = nil
	M.focus_sample(state, f.api, true)
	eq(f.writes, 0, "recovery: failure leaves another writer")
	f.a = H.assertions("mode.a"); M.focus_sample(state, f.api, true)
	eq(f.writes, 0, "recovery: unchanged source keeps another writer")
	eq(f.file, external, "recovery: external bytes stay unchanged")
	f.a = H.assertions("mode.b"); M.focus_sample(state, f.api, false)
	eq(f.writes, 1, "recovery: actual source change still writes")
	f, state = fixture(M.focus_text(value, 1)), {}
	M.focus_sample(state, f.api, false)
	f.a = nil; M.focus_sample(state, f.api, true)
	eq(f.writes, 1, "recovery: failure clears our own file")
	f.a = H.assertions("mode.a"); M.focus_sample(state, f.api, true)
	eq(f.writes, 2, "recovery: restore the file we cleared")
	eq(J.decode(f.file).mode, "Atlas", "recovery: restore actual mode")
	f.a = nil; M.focus_sample(state, f.api, true)
	f.file = external; f.a = H.assertions("mode.a"); M.focus_sample(state, f.api, true)
	eq(f.file, external, "recovery: another writer after our clear still wins")
	-- A reload can clear the old owned file before any successful observation.
	f, state = fixture(M.focus_text(value, 1)), {}
	f.a = nil
	eq(M.focus_sample(state, f.api, false), "retry", "first recovery: initial failure retries")
	M.focus_sample(state, f.api, true)
	eq(f.writes, 1, "first recovery: confirmed failure clears old owned file")
	eq(state.last, nil, "first recovery: no successful observation before clear")
	f.file = external; f.a = H.assertions("mode.a")
	M.focus_sample(state, f.api, false)
	eq(f.writes, 1, "first recovery: external replacement prevents restore")
	eq(f.file, external, "first recovery: external bytes stay unchanged")
	M.focus_sample(state, f.api, false)
	eq(f.writes, 1, "first recovery: unchanged source still leaves external file")
	f.a = H.assertions("mode.b"); M.focus_sample(state, f.api, false)
	eq(f.writes, 2, "first recovery: actual source change writes")
	f, state = fixture(M.focus_text(value, 1)), {}
	f.a = nil; M.focus_sample(state, f.api, true)
	f.a = H.assertions("mode.a"); M.focus_sample(state, f.api, false)
	eq(f.writes, 2, "first recovery: untouched own clear can restore")
	eq(J.decode(f.file).mode, "Atlas", "first recovery: restores the source name")
	-- 3(a): each nested slot has an individual wrong-type-versus-absent check.
	local slots = {
		{ "assertions root", "a", {} }, { "assertions data", "a", { "data" } },
		{ "assertions store", "a", { "data", 1 } }, { "records", "a", { "data", 1, "storeAssertionRecords" } },
		{ "record", "a", { "data", 1, "storeAssertionRecords", 1 } },
		{ "start date", "a", { "data", 1, "storeAssertionRecords", 1, "assertionStartDateTimestamp" } },
		{ "details", "a", { "data", 1, "storeAssertionRecords", 1, "assertionDetails" } },
		{ "identifier", "a", { "data", 1, "storeAssertionRecords", 1, "assertionDetails", "assertionDetailsModeIdentifier" } },
		{ "configurations root", "c", {} }, { "configurations data", "c", { "data" } },
		{ "configurations store", "c", { "data", 1 } }, { "configuration map", "c", { "data", 1, "modeConfigurations" } },
		{ "configuration entry", "c", { "data", 1, "modeConfigurations", "mode.a" } },
		{ "mode object", "c", { "data", 1, "modeConfigurations", "mode.a", "mode" } },
		{ "mode name", "c", { "data", 1, "modeConfigurations", "mode.a", "mode", "name" } },
		{ "symbol", "c", { "data", 1, "modeConfigurations", "mode.a", "mode", "symbolImageName" } },
		{ "tint", "c", { "data", 1, "modeConfigurations", "mode.a", "mode", "tintColorName" } },
	}
	for _, slot in slots do
		local function parse(bad)
			local inputs = { a = H.assertions("mode.a", 10), c = H.config() }
			local keys, target = slot[3], inputs[slot[2]]
			if #keys == 0 then inputs[slot[2]] = bad else
				for i = 1, #keys - 1 do target = target[keys[i]] end
				target[keys[#keys]] = bad
			end
			local result = M.focus_parse(inputs.a, inputs.c)
			return (result.error or "") .. M.focus_text(result, 0)
		end
		eq(parse(false), parse(nil), "parser type guard: " .. slot[1])
	end
	eq(M.focus_parse({ data = "not an array" }, H.config()).error, "assertions_shape", "parser: data string rejected")
	eq(M.focus_parse({ data = { [2] = {} } }, H.config()).error, "assertions_shape", "parser: sparse data rejected")
	eq(M.focus_parse({ data = { { storeAssertionRecords = { bad = {} } } } }, H.config()).mode, nil, "parser: record map rejected")
	-- Native atomic writer: every operation hits only this fake filesystem.
	local files, dirs, made, renamed, opened = {}, { ["/test"] = true }, {}, {}, {}
	local fs = {
		mode = function(path) return dirs[path] and "directory" end,
		mkdir = function(path) dirs[path] = true; table.insert(made, path); return true end,
		uuid = function() return "test-uuid" end,
		open = function(path, mode)
			table.insert(opened, { path, mode })
			return { write = function(_, text) files[path] = text; return true end, close = function() return true end }
		end,
		rename = function(from, to) table.insert(renamed, { from, to }); files[to] = files[from]; files[from] = nil; return true end,
		remove = function(path) files[path] = nil end,
	}
	M.focus_atomic("/test/new/agent-areas/focus.json", "bytes", fs)
	eq(table.concat(made, ","), "/test/new,/test/new/agent-areas", "atomic: creates missing parents and folder")
	eq(opened[1][1], "/test/new/agent-areas/.focus-test-uuid.tmp", "atomic: temp in same folder")
	eq(renamed[1][2], "/test/new/agent-areas/focus.json", "atomic: rename to final file")
	eq(files[renamed[1][2]], "bytes", "atomic: exact output bytes")
	fs.rename = function() return nil, "denied" end
	eq(pcall(M.focus_atomic, "/test/new/agent-areas/focus.json", "replacement", fs), false, "atomic: failed rename surfaces")
	eq(files[renamed[1][2]], "bytes", "atomic: failed rename keeps original")
	eq(files[opened[1][1]], nil, "atomic: failed write removes temp")
	eq(M.focus_path(function(key) return ({ HOME = "/test" })[key] end), "/test/.local/state/agent-areas/focus.json", "path: HOME fallback")
	eq(M.focus_path(function(key) return ({ HOME = "/test", XDG_STATE_HOME = "/state" })[key] end), "/state/agent-areas/focus.json", "path: XDG wins")
	eq(M.focus_path(function() return nil end), nil, "path: missing HOME fails closed")
end
