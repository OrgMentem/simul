-- Prints the past sessions' shell script (Past.SCRIPT, the `sh -c` argument of
-- Past.argv), for tests/past.test.sh.
local Past = require("../../lib/past")

print(Past.SCRIPT)
