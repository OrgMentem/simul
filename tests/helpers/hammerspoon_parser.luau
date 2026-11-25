-- Hand-written synthetic macOS documents; no private DB data.
local J = require("./json")
local H = {}
function H.eq(actual, expected, label)
	assert(actual == expected, "FAIL " .. label .. ": got " .. tostring(actual) .. ", expected " .. tostring(expected))
	print("ok " .. label)
end
function H.load(source, extra)
	local env = setmetatable(extra or { hs = { logger = { new = function() return {} end } } }, { __index = getfenv() })
	return setfenv(assert(loadstring(source, "simul.lua")), env)()
end
function H.assertions(id, date)
	return { data = { { storeAssertionRecords = id and { { assertionStartDateTimestamp = date,
		assertionDetails = { assertionDetailsModeIdentifier = id } } } or nil } } }
end
function H.config()
	return { data = { { modeConfigurations = {
		["mode.c"] = { mode = { name = "Cedar", symbolImageName = "tree.fill", tintColorName = "systemGreenColor" } },
		["mode.a"] = { mode = { name = "Atlas", symbolImageName = "globe", tintColorName = "systemBlueColor" } },
		["mode.b"] = { mode = { name = "Brook", symbolImageName = "drop.fill", tintColorName = "systemTealColor" } },
		["mode.d"] = { mode = { name = "Dune", symbolImageName = "sun.max.fill", tintColorName = "systemYellowColor" } },
		["mode.e"] = { mode = { name = "Ember", symbolImageName = "flame.fill", tintColorName = "systemOrangeColor" } },
		["mode.f"] = { mode = { name = "Fern", symbolImageName = "leaf.fill", tintColorName = "systemMintColor" } },
	} } } }
end
function H.run(source)
	local M, eq = H.load(source), H.eq
	local c = H.config()
	local p = M.focus_parse(H.assertions(), c)
	eq(p.error, nil, "parser: absent records mean no focus")
	eq(p.mode, nil, "parser: no focus on")
	eq(table.concat(p.modes, ","), "Atlas,Brook,Cedar,Dune,Ember,Fern", "parser: six names sorted")
	local renamed = H.config()
	renamed.data[1].modeConfigurations["mode.a"].mode.name = "Zephyr"
	renamed.data[1].modeConfigurations["mode.f"].mode.name = "Atlas"
	eq(table.concat(M.focus_parse(H.assertions(), renamed).modes, ","), "Atlas,Brook,Cedar,Dune,Ember,Zephyr",
		"parser: names sort independently of identifiers")
	eq(p.looks.Atlas.symbol, "globe", "parser: symbol")
	eq(p.looks.Fern.tint, "systemMintColor", "parser: tint")
	local own = H.config()
	own.data[1].modeConfigurations["mode.f"].mode.symbolDescriptorImageName = "_gm"
	eq(M.focus_parse(H.assertions(), own).looks.Fern.symbol, "_gm", "parser: Apple's own glyph beats the stand-in symbol")
	local n = 0; for _ in p.looks do n += 1 end
	eq(n, 6, "parser: six looks")
	eq(M.focus_parse(H.assertions("mode.b"), c).mode, "Brook", "parser: active identifier maps to name")
	eq(M.focus_parse(H.assertions("missing"), c).error, "assertions_unknown", "parser: unknown active identifier")
	c.data[1].modeConfigurations["unnamed"] = { mode = { symbolImageName = "star" } }
	eq(M.focus_parse(H.assertions("unnamed"), c).error, "assertions_name", "parser: active mode without name")
	eq(#M.focus_parse(H.assertions(), c).modes, 6, "parser: inactive unnamed mode omitted")
	c.data[1].modeConfigurations["mode.z"] = { mode = { name = "Atlas", symbolImageName = "wrong" } }
	p = M.focus_parse(H.assertions(), c)
	eq(#p.modes, 6, "parser: duplicate name once")
	eq(p.looks.Atlas.symbol, "globe", "parser: duplicate uses first identifier look")
	local a = H.assertions("mode.a", 10)
	table.insert(a.data[1].storeAssertionRecords, H.assertions("mode.b", 20).data[1].storeAssertionRecords[1])
	eq(M.focus_parse(a, c).mode, "Brook", "parser: latest numeric start wins")
	a.data[1].storeAssertionRecords[2].assertionStartDateTimestamp = 10
	eq(M.focus_parse(a, c).mode, "Atlas", "parser: tied dates keep array order")
	a.data[1].storeAssertionRecords[1].assertionStartDateTimestamp = nil
	eq(M.focus_parse(a, c).mode, "Brook", "parser: missing dates sort last")
	a.data[1].storeAssertionRecords[2].assertionStartDateTimestamp = nil
	eq(M.focus_parse(a, c).mode, "Atlas", "parser: no dates keep array order")
	eq(M.focus_parse_text("not json", "{}", J.decode).error, "assertions_json", "parser: invalid JSON")
	eq(M.focus_parse({}, c).error, "assertions_shape", "parser: no assertions data")
	eq(M.focus_parse(a, {}).error, "configurations_shape", "parser: no configuration data")
	local one = '{"data":[{"modeConfigurations":{"b":{"mode":{"name":"Brook"}},"a":{"mode":{"name":"Atlas"}}}}]}'
	local two = '{"data":[{"modeConfigurations":{"a":{"mode":{"name":"Atlas"}},"b":{"mode":{"name":"Brook"}}}}]}'
	eq(table.concat(M.focus_parse_text('{"data":[{}]}', one, J.decode).modes, ","),
		table.concat(M.focus_parse_text('{"data":[{}]}', two, J.decode).modes, ","), "parser: JSON key order cannot change names")
end
return setmetatable(H, { __call = function(_, source) H.run(source) end })
