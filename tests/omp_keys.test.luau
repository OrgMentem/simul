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
	check("the follow-up chord is the file's", OmpKeys.parse("app.message.followUp: alt+f").follow_up[1] == "alt+f" and b.follow_up[1] == "ctrl+q")
	check("json string value", j.model_prev[1] == "alt+p")
	check("json list value", #j.thinking == 2 and j.thinking[2] == "ctrl+t")
	check("no file is omp's defaults", OmpKeys.parse(nil).model_prev[1] == "shift+ctrl+p")
	check("a bad kv record reads as defaults", OmpKeys.read({ model_next = { 3 } }).model_next[1] == "ctrl+p")
	local c = OmpKeys.parse("app.thinking.cycle: shift+tab # cycle\napp.model.cycleForward: [ctrl+p, alt+n]  # forward\napp.model.cycleBackward: # none yet")
	check("a YAML comment after a chord is no chord (simul-a51af5ff613f2480)",
		table.concat(c.thinking, ",") == "shift+tab" and table.concat(c.model_next, ",") == "ctrl+p,alt+n" and c.model_prev[1] == "shift+ctrl+p")
	local q = OmpKeys.parse("app.thinking.cycle: [shift+tab, alt+'] # a\napp.model.cycleForward: 'ctrl+p' # b")
	check("a quote inside a bare chord does not swallow the comment or become a binding",
		table.concat(q.thinking, ",") == "shift+tab" and table.concat(q.model_next, ",") == "ctrl+p",
		table.concat(q.thinking, ","))
end

do
	local b = OmpKeys.parse([[
app.model.cycleForward: # alternative shortcuts
  - Ctrl+N # first choice

# This comment does not end the list.
  - 'alt+n'
app.model.selectTemporary:
  - alt+m
app.model.cycleBackward:
app.thinking.cycle:
- "Ctrl+T" # a YAML sequence can also start at the key's indentation
]])
	check("YAML block lists use each action's chords in order (simul-972f2b908868c4a8)",
		table.concat(b.model_next, ",") == "ctrl+n,alt+n" and table.concat(b.model_prev, ",") == "shift+ctrl+p"
		and table.concat(b.thinking, ",") == "ctrl+t",
		table.concat(b.model_next, ",") .. " / " .. table.concat(b.model_prev, ",") .. " / " .. table.concat(b.thinking, ","))
end

do
	local b = OmpKeys.parse([[
app.model.cycleForward:
  - 'Alt+/' # slash
  - "Ctrl+n Ctrl+p" # one invalid chord, not two valid ones
  - "Alt+,"
]])
	check("block items keep punctuation and do not split into multiple chords",
		table.concat(b.model_next, " ") == "alt+/ alt+," and OmpKeys.any(b.model_next, key("/", { alt = true })),
		table.concat(b.model_next, " "))
	local nested = OmpKeys.parse([[
keybindings:
  app.model.cycleForward:
    - Ctrl+N
  app.model.cycleBackward: [Alt+O]
app.thinking.cycle: "Ctrl+t"
]])
	check("only top-level bindings override the defaults",
		table.concat(nested.model_next, " ") == "ctrl+p" and table.concat(nested.model_prev, " ") == "shift+ctrl+p"
		and table.concat(nested.thinking, " ") == "ctrl+t",
		table.concat(nested.model_next, " ") .. " / " .. table.concat(nested.model_prev, " "))
end

do
	local b = OmpKeys.parse([[
app.model.cycleForward: [Ctrl+N, # first choice
  'Alt+]', # this bracket is part of the chord
  Alt+N
] # end: all alternatives
app.thinking.cycle: Ctrl+t
]])
	check("a multiline YAML flow list keeps all chords through its closing bracket",
		table.concat(b.model_next, " ") == "ctrl+n alt+] alt+n" and b.thinking[1] == "ctrl+t",
		table.concat(b.model_next, " "))
end

do
	local b = OmpKeys.parse([[
app.model.cycleForward: [Ctrl+N,
app.thinking.cycle: [Ctrl+T, Alt+T]
]])
	check("an unclosed flow list does not consume the next action",
		table.concat(b.model_next, " ") == "ctrl+n" and table.concat(b.thinking, " ") == "ctrl+t alt+t",
		table.concat(b.model_next, " ") .. " / " .. table.concat(b.thinking, " "))
end

do
	local b = OmpKeys.parse("app.model.cycleForward: [Ctrl+N,")
	check("an unclosed flow list at EOF keeps its complete chord",
		table.concat(b.model_next, " ") == "ctrl+n", table.concat(b.model_next, " "))
	local partial = OmpKeys.parse("app.model.cycleForward: [Ctrl+N,\n  Alt+N,\n  'Ctrl+T")
	check("an unclosed flow list keeps complete continuation items, not a partial quoted chord",
		table.concat(partial.model_next, " ") == "ctrl+n alt+n", table.concat(partial.model_next, " "))
	local double = OmpKeys.parse([=[app.model.cycleForward: ["Ctrl+N\"]=])
	check("an escaped double quote does not end a chord",
		table.concat(double.model_next, " ") == "ctrl+p", table.concat(double.model_next, " "))
	local single = OmpKeys.parse("app.model.cycleForward: ['Ctrl+N''")
	check("a doubled single quote does not end a chord",
		table.concat(single.model_next, " ") == "ctrl+p", table.concat(single.model_next, " "))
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
