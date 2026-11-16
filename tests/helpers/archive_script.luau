-- Prints one of the closed-session index's scripts (lib/archive.luau), named
-- by the first argument, for tests/archive.test.sh.
local Archive = require("../../lib/archive")

local name = ...
print(if name == "READ_SCRIPT" then Archive.READ_SCRIPT else Archive.STAT_SCRIPT)
