--!nonstrict
-- Kit C9: authored labels use sentence case; literal values and saved text do not change.
local C = require("../lib/contracts")
local Keys = require("../lib/keys")
local Sheets = require("../lib/v_sheets")
local Asks = require("../lib/asks")
local U = require("../lib/ui")
local Top = require("../lib/v_top")
local Fake = require("./helpers/fake_ui")
U.use(Fake.ui)

local function sentence(text)
	assert(not string.match(text, "^[a-z]") or string.match(text, "^omp[%s']") or text == "git init", text)
	assert(not string.find(text, "%. [A-Z]"), "a hint contains two sentences: " .. text)
end
for _, row in Keys do sentence(row.label) end
for _, row in Sheets.SETTINGS do
	sentence(row.label)
	sentence(row.hint)
end
-- Classifier states stay lowercase (kit C9 exception).
for _, label in C.GROUP_LABEL do assert(label == string.lower(label), label) end
for _, w in C.WHEN do assert(w.short == string.lower(w.short), w.short) end
-- A default that runs an omp command (/retry, /handoff) keeps omp's lowercase word.
for _, action in C.default_actions() do
	if string.sub(action.prompt, 1, 1) == "/" and string.sub(action.prompt, 1, 5) ~= "/btw " then
		assert(action.label == string.lower(action.label), action.label)
	else
		sentence(action.label)
	end
end
for _, state in { "decide", "tell", "step", "wait" } do
	for _, choice in Asks.choices({ group = state, kind = "check", agent_can = true }) do
		sentence(choice.label)
	end
end
for _, layer in Top.layer_list({ ui = { layers = {} }, layers = { have = { rumen = true, forge = true } } }) do
	sentence(layer.label)
	sentence(layer.title)
end
print("ok authored labels follow sentence case")

local saved = { actions = { { label = "my LABEL", prompt = "my PROMPT", when = { "turn" } } }, actions_rev = C.ACTIONS_REV }
local read = C.read_actions(saved)
assert(read[1].label == "my LABEL" and read[1].prompt == "my PROMPT")
assert(C.default_actions()[1].label == "Yes" and C.default_actions()[1].prompt == "yes")
assert(C.read_actions({ actions = { { label = "my LABEL", prompt = "my PROMPT", when = { "turn" } } }, actions_rev = 1 })[1].label == "my LABEL")
print("ok defaults change without changing saved labels or prompts")

assert(U.sentence("no area missing") == "No area missing")
assert(U.sentence("omp is not installed") == "omp is not installed")
assert(U.sentence("No area missing") == "No area missing")
assert(U.text("literal", "lowercase user title").p.text == "lowercase user title")
assert(U.text("literal", "/tmp/aB").p.text == "/tmp/aB")
assert(U.text("literal", "@smol").p.text == "@smol")
print("ok only standalone machine errors use display case")
