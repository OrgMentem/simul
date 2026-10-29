--!strict
-- Reasons for finished turns (wave 1, Reasons slice): the judge request with
-- Contracts.JUDGE's measured questions (`kind`, `need`, `waits_for`), its
-- parser with Contracts.THRESHOLD, and the phrase rules used when no decision
-- model answers. tools/judge.sh carries the request (omp first, keychain key
-- second); this module never sees a key.

local C = require("./contracts")

local Reasons = {}

export type Facts = { open_todos: number?, blocked: { string }? }

-- tools/judge.sh reads the request body (JSON) on stdin, sets the model of each
-- path (Contracts.JUDGE), and prints one JSON line: this shape, or `{ error }`
-- when both paths fail. 5 s per path; the host waits Contracts.TIME.judge_total_s.
export type JudgeOut = {
	via: ("omp" | "keychain")?,
	model: string?,
	answers: any?,
	usage: any?,
	error: string?,
}

-- The message's sentences for the choice questions: code fences, table rules
-- and list markers left out; at most Contracts.LIMIT.judge_sentences, the last.
function Reasons.sentences(text: string): { string }
	error("not built yet: Reasons.sentences (wave 1, Reasons slice)")
end

-- The System One request body (model set by tools/judge.sh) and its sentences.
function Reasons.request(text: string, facts: Facts): (any, { string })
	error("not built yet: Reasons.request (wave 1, Reasons slice)")
end

-- The reason from the judge's output: `need` for asks and offers, `waits_for`
-- for blocked; `unsure` under the kind threshold; no sentence under its
-- threshold; nil for `{ error }` (the caller then uses Reasons.rules).
function Reasons.parse(out: JudgeOut, sentences: { string }): C.Reason?
	error("not built yet: Reasons.parse (wave 1, Reasons slice)")
end

-- The phrase-rule reason (source "rules") when both judge paths fail.
function Reasons.rules(text: string, facts: Facts): C.Reason
	error("not built yet: Reasons.rules (wave 1, Reasons slice)")
end

return Reasons
