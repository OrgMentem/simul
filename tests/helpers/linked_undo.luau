-- Run the same edit and publication inverse as the Edit spheres sheet.
-- The caller supplies the exact effective rows from the production writer.
local Edits = require("../../lib/sphere_edits")
local J = require("../../lib/ojson")
local starting, home, published, latest = ...
local draft = J.decode(starting)
local inverse, why = Edits.apply(draft, { kind = "list", sphere = "clients", list = "Private", mode = "off" }, home)
assert(inverse, why)
if published then
	local undo = Edits.published_undo(draft, J.decode(published), inverse)
	draft = J.decode(latest)
	local redo, failure = Edits.apply(draft, undo, home)
	assert(redo, failure)
end
print(J.encode(draft))
