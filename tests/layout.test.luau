--!strict
-- Run with: luau tests/layout.test.luau
-- The layout file (lib/layout.luau): a good file applies, a bad one keeps
-- the last good settings, no file puts the defaults back.
local Layout = require("../lib/layout")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function order(): string
	return table.concat(Layout.header_order() or {}, ",")
end

Layout.reset()
check("no file: no header order", Layout.header_order() == nil and Layout.take(false, nil) == nil and Layout.rev() == 0)
check("a good file applies", Layout.take(true, { header_order = { "git", "health" } }) == nil and order() == "git,health" and Layout.rev() == 1)
check("the same settings again do not move the revision", Layout.take(true, { header_order = { "git", "health" }, later = true }) == nil and Layout.rev() == 1)
local why = Layout.take(true, { header_order = { "git", "Git!" } })
check("a bad id refuses the file and keeps the last good one", why ~= nil and string.find(why :: string, "Git!", 1, true) ~= nil and order() == "git,health")
check("a layer named twice refuses the file", Layout.take(true, { header_order = { "git", "git" } }) ~= nil and order() == "git,health")
check("an object for header_order refuses the file", Layout.take(true, { header_order = { git = 1 } }) ~= nil and order() == "git,health")
check("a file that is not an object is refused", Layout.take(true, "git") ~= nil and Layout.take(true, nil) ~= nil and order() == "git,health")
local long: { string } = {}
for i = 1, Layout.MAX_ORDER + 1 do table.insert(long, "l" .. i) end
check("more than the most layers refuses the file", Layout.take(true, { header_order = long }) ~= nil and order() == "git,health")
check("an empty order or none is the layers' order", Layout.take(true, { header_order = {} }) == nil and Layout.header_order() == nil and Layout.rev() == 2)
Layout.take(true, { header_order = { "forge" } })
check("the file going puts the defaults back", Layout.take(false, nil) == nil and Layout.header_order() == nil and Layout.rev() == 4)

Layout.reset()
if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
