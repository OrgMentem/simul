--!strict
-- Run with: luau tests/omp_keys.test.luau
local OmpKeys = require("../lib/omp_keys")

local T = require("./helpers/check")
local check = T.check

local function key(name: string, mods: { [string]: boolean }?, text: string?): any
	local m = mods or {}
	return { name = name, text = text, ctrl = m.ctrl == true, alt = m.alt == true, shift = m.shift == true, meta = m.meta == true }
end

-- Parsing: the user's own file overrides one action and keeps omp's defaults for the rest.
do
	local b = OmpKeys.parse("app.model.cycleForward: ctrl+p\napp.model.cycleBackward: alt+p\napp.model.selectTemporary: alt+m")
	check("yaml override", b.model_prev[1] == "alt+p" and #b.model_prev == 1)
	check("yaml keeps the forward chord", b.model_next[1] == "ctrl+p")
	check("an unset action keeps omp's default", b.thinking[1] == "shift+tab")
	local j = OmpKeys.parse('{\n  "app.model.cycleBackward": "alt+p",\n  "app.thinking.cycle": ["shift+tab", "ctrl+t"]\n}')
	check("json string value", j.model_prev[1] == "alt+p")
	check("json list value", #j.thinking == 2 and j.thinking[2] == "ctrl+t")
	check("no file is omp's defaults", OmpKeys.parse(nil).model_prev[1] == "shift+ctrl+p")
	check("a bad kv record reads as defaults", OmpKeys.read({ model_next = { 3 } }).model_next[1] == "ctrl+p")
	local c = OmpKeys.parse("app.thinking.cycle: shift+tab # cycle\napp.model.cycleForward: [ctrl+p, alt+n]  # forward\napp.model.cycleBackward: # none yet")
	check("a YAML comment after a chord is no chord (simul-a51af5ff613f2480)",
		table.concat(c.thinking, ",") == "shift+tab" and table.concat(c.model_next, ",") == "ctrl+p,alt+n" and c.model_prev[1] == "shift+ctrl+p")
	local q = OmpKeys.parse("app.thinking.cycle: [shift+tab, alt+'] # a\napp.model.cycleForward: 'ctrl+p' # b")
	check("a quote inside a chord opens no string; a quoted chord keeps its comment out",
		#q.thinking == 2 and q.thinking[1] == "shift+tab" and table.find(q.thinking, "a") == nil and table.concat(q.model_next, ",") == "ctrl+p",
		table.concat(q.thinking, ","))
end

-- Matching Tern key events.
do
	check("ctrl+p", OmpKeys.matches("ctrl+p", key("p", { ctrl = true })))
	check("ctrl+p is not plain p", not OmpKeys.matches("ctrl+p", key("p", nil, "p")))
	check("ctrl+p is not shift+ctrl+p", not OmpKeys.matches("ctrl+p", key("p", { ctrl = true, shift = true })))
	check("shift+ctrl+p", OmpKeys.matches("shift+ctrl+p", key("p", { ctrl = true, shift = true })))
	check("shift+tab", OmpKeys.matches("shift+tab", key("tab", { shift = true })))
	check("tab alone is not shift+tab", not OmpKeys.matches("shift+tab", key("tab")))
	check("alt+p with the flag", OmpKeys.matches("alt+p", key("p", { alt = true })))
	check("alt+p as macOS types it (π, no flag)", OmpKeys.matches("alt+p", key("π", nil, "π")))
	check("π does not match ctrl+p", not OmpKeys.matches("ctrl+p", key("π", nil, "π")))
	check("any of a list", OmpKeys.any({ "ctrl+t", "shift+tab" }, key("tab", { shift = true })))
end

-- Caps in the plugin's style.
do
	local caps, upper = OmpKeys.caps("shift+ctrl+p")
	check("shift+letter is one uppercase cap", caps[1] == "⌃" and caps[2] == "P" and #caps == 2 and upper)
	local tab = OmpKeys.caps("shift+tab")
	check("shift+tab", tab[1] == "⇧" and tab[2] == "⇥")
	local alt = OmpKeys.caps("alt+p")
	check("alt+p", alt[1] == "⌥" and alt[2] == "p")
end

T.done()
