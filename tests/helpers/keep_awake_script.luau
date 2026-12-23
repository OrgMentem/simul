-- Prints one of lib/keep_awake.luau's scripts, named by the first argument,
-- for tests/keep_awake.test.sh.
local Keep = require("../../lib/keep_awake")

local name = ...
print(if name == "RELEASE" then Keep.RELEASE else Keep.SCRIPT)
