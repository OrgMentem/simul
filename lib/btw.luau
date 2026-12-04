--!strict
-- omp's side questions (`/btw …`) on the open card (user, 2026-11-04: "I'd
-- like to show the btw answer on the card (dismissible)"). omp 18.16 answers
-- one beside the turn and keeps it in the session's BTW history: one file per
-- question, `entry-<id>.json`, in `btw-history` beside the session file
-- (`<session>.jsonl` -> `<session>/btw-history`; packages/coding-agent/src/
-- session/btw-history.ts), rewritten while the answer streams. Tern shows its
-- BTW panel only in the agent's pane, so the roster reads these files.
-- Pure: the roster lists and reads the files (lib/v_card.luau draws it).

local Btw = {}

-- One side question: `status` is omp's ("running", "complete", "cancelled",
-- "error", "interrupted"); times in seconds.
export type Record = { id: string, question: string, answer: string, status: string, error: string?, created: number, updated: number }

-- A question stays on the card this long after its last change, unless it
-- was dismissed.
Btw.KEEP_S = 3600
-- At most this many records are read from one history (the newest names).
Btw.MAX_FILES = 12
-- A finished record is read again this often (seconds): omp rewrites it
-- when a follow-up is asked in its BTW sheet.
Btw.AGAIN_S = 5
-- A record file larger than this is not read.
Btw.MAX_BYTES = 256 * 1024

-- The BTW history folder of an omp session file, or nil when the path is not
-- one.
function Btw.dir(session: string?): string?
	if session == nil then
		return nil
	end
	local base = string.match(session, "^(.+)%.jsonl$")
	return if base ~= nil then base .. "/btw-history" else nil
end

-- Whether a file name is a record (`entry-<id>.json`); its id.
function Btw.entry(name: string): string?
	return string.match(name, "^entry%-([%w_%-]+)%.json$")
end

-- The newest record names of a listing (omp's ids grow with time), newest
-- last, at most MAX_FILES.
function Btw.newest_names(names: { string }): { string }
	local out: { string } = {}
	for _, name in names do
		if Btw.entry(name) ~= nil then
			table.insert(out, name)
		end
	end
	table.sort(out)
	while #out > Btw.MAX_FILES do
		table.remove(out, 1)
	end
	return out
end

-- A record from its decoded JSON; nil when it is not one. omp 18.19 keeps a
-- topic's follow-ups (asked in its BTW sheet) in `followUps`, each a turn with
-- the same fields: the record is its latest turn, under the topic's id.
function Btw.from(raw: any): Record?
	if type(raw) ~= "table" or type(raw.id) ~= "string" or type(raw.question) ~= "string" then
		return nil
	end
	local turn = raw
	if type(raw.followUps) == "table" then
		local last = raw.followUps[#raw.followUps]
		if type(last) == "table" and type(last.question) == "string" then
			turn = last
		end
	end
	local created = if type(turn.createdAt) == "number" then turn.createdAt / 1000 else 0
	local updated = if type(turn.updatedAt) == "number" then turn.updatedAt / 1000 else created
	return {
		id = raw.id,
		question = turn.question,
		answer = if type(turn.answer) == "string" then turn.answer else "",
		status = if type(turn.status) == "string" then turn.status else "complete",
		error = if type(turn.error) == "string" then turn.error else nil,
		created = created,
		updated = updated,
	}
end

-- Whether omp finished the turn with no text to show: omp 18.19 runs a side
-- question with the agent's tools, and a reply that is only a tool call (or
-- only thinking) is saved as `complete` with an empty answer.
function Btw.empty(record: Record): boolean
	return record.status == "complete" and string.find(record.answer, "%S") == nil and record.error == nil
end

-- Whether omp is still writing the answer.
function Btw.running(record: Record): boolean
	return record.status == "running"
end

-- The record the card shows: the newest asked, not dismissed, still running or
-- changed within KEEP_S. Nil when there is none.
function Btw.pick(records: { Record }, dismissed: { [string]: boolean }?, now: number): Record?
	local best: Record? = nil
	for _, record in records do
		if (dismissed == nil or not dismissed[record.id]) and (Btw.running(record) or now - record.updated <= Btw.KEEP_S) then
			if best == nil or record.created > best.created then
				best = record
			end
		end
	end
	return best
end

-- omp 19 adds a native note only after it persists the new topic.
-- Inspect the heading, never the answer: an answer can quote another question.
function Btw.note_question(row: any): string?
	local role = if type(row.p) == "table" then row.p.role else nil
	if role == "omp.btw.note" or role == "omp.btw.note.active" then
		for _, head in row.c or {} do
			if head.p and head.p.role == "omp.btw.note.head" then
				for _, child in head.c or {} do
					if child.p and child.p.role == "omp.btw.note.question" and type(child.p.text) == "string" then
						return child.p.text
					end
				end
			end
		end
	end
	return nil
end

function Btw.refusal(words: string): boolean
	return words == "A /btw action is in progress. Please wait."
		or string.find(words, "A /btw question is still running", 1, true) == 1
		or words == "No active model available for /btw."
		or string.find(words, "Cannot open /btw history:", 1, true) == 1
		or string.find(words, "Could not save /btw history:", 1, true) == 1
end

return Btw
