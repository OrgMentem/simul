-- Prints the temp folder's script (the `sh -c` argument of
-- NewFolder.temp_argv), for tests/private-dir.test.sh.
local NewFolder = require("../../lib/new_folder")

print(NewFolder.temp_argv("", "")[3])
