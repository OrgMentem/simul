-- Run the same edit and publication inverse as the Edit spheres sheet.
-- The caller supplies the exact effective rows from the production writer.
local starting, home, published, latest, bundle, host = ...
local Edits = if host == "spheres" then require("../../spheres/lib/sphere_edits") else require("../../lib/sphere_edits")
local J = require("../../lib/ojson")
local draft = J.decode(starting)
local op = if bundle then { kind = "drop_bundle", sphere = "clients", path = bundle }
	else { kind = "list", sphere = "clients", list = "Private", mode = "off" }
local inverse, why = Edits.apply(draft, op, home)
assert(inverse, why)
if published and published ~= "" then
	local undo = Edits.published_undo(draft, J.decode(published), inverse)
	draft = J.decode(latest)
	local redo, failure = Edits.apply(draft, undo, home)
	assert(redo, failure)
end
print(J.encode(draft))
