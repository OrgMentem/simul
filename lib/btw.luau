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

-- A record from its decoded JSON; nil when it is not one.
function Btw.from(raw: any): Record?
	if type(raw) ~= "table" or type(raw.id) ~= "string" or type(raw.question) ~= "string" then
		return nil
	end
	local created = if type(raw.createdAt) == "number" then raw.createdAt / 1000 else 0
	local updated = if type(raw.updatedAt) == "number" then raw.updatedAt / 1000 else created
	return {
		id = raw.id,
		question = raw.question,
		answer = if type(raw.answer) == "string" then raw.answer else "",
		status = if type(raw.status) == "string" then raw.status else "complete",
		error = if type(raw.error) == "string" then raw.error else nil,
		created = created,
		updated = updated,
	}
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

return Btw
