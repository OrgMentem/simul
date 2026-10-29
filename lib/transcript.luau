--!strict
-- Host-side transcript facts (wave 1, Transcript slice). host.luau runs a
-- bounded reader process per changed omp session file; this module builds its
-- argv, keeps complete lines only, and parses them into `TurnFacts`
-- (lib/contracts.luau): progress (lib/progress.luau), the last tool call, a
-- handoff (`tern run|send <pane>` in a bash tool call), the "[NAME session]"
-- prompt prefix, an open omp `ask` dialog, and the turn id the judge keys on.

local C = require("./contracts")

local Transcript = {}

-- Where the reader stopped in one file. `partial` is a bounded trailing line
-- that had no newline yet; `id` is the file's identity (size shrink or a new id
-- restarts from the last Contracts.TIME.progress_first_bytes).
export type ReadState = { path: string, offset: number, partial: string, id: string? }

-- The reader's argv for the next read (sh with tail, a byte cap and a line cap).
function Transcript.reader(state: ReadState): { string }
	error("not built yet: Transcript.reader (wave 1, Transcript slice)")
end

-- Splits the reader's output into complete lines and the next state.
function Transcript.advance(stdout: string, size: number, state: ReadState): ({ string }, ReadState)
	error("not built yet: Transcript.advance (wave 1, Transcript slice)")
end

-- Folds new complete JSONL lines into the pane's facts.
function Transcript.parse(lines: { string }, prev: C.TurnFacts?, now: number): C.TurnFacts
	error("not built yet: Transcript.parse (wave 1, Transcript slice)")
end

-- The target pane of a `tern run <pane> …` or `tern send <pane> …` command.
function Transcript.handoff(command: string): number?
	error("not built yet: Transcript.handoff (wave 1, Transcript slice)")
end

-- NAME from a prompt that starts with "[NAME session]".
function Transcript.prefix(text: string): string?
	error("not built yet: Transcript.prefix (wave 1, Transcript slice)")
end

return Transcript
