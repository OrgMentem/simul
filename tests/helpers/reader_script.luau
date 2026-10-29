-- Prints the transcript reader's shell script (the `sh -c` argument of
-- Transcript.reader), for tests/reader.test.sh.
local Transcript = require("../../lib/transcript")

print(Transcript.reader(Transcript.start("/unused"))[3])
