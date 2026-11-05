-- Prints the past sessions' summary script (Past.SUMMARY_SCRIPT, the `sh -c`
-- argument of Past.summary_argv), for tests/summary.test.sh.
local Past = require("../../lib/past")

print(Past.SUMMARY_SCRIPT)
