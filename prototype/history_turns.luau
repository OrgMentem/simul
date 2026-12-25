--!strict
-- The fixture's conversations, all invented: what a card has over its newest
-- turn (lib/v_history.luau), in the form that omp/history.ts leaves it in
-- (lib/history.luau). Oldest turn first. `ago`: minutes before now (today's
-- turns); else `day` (days before today) and `at` (its clock). `parts`: what omp
-- did, in order: a string is a message, a table a run of steps; the last string
-- is the reply. The newest turn is the card's own (`fixture.stream`).

type Run = { took: number, calls: { string }, thoughts: number }
type Turn = {
	you: string?, from: string?, answers: { { q: string, a: string } }?,
	day: number?, at: string?, ago: number?, parts: { any }, compacted: number?,
	job: string?, -- a background job that finished and woke omp again
}

local function w(took: string, calls: { string }, thoughts: number?): Run
	local minutes, seconds = string.match(took, "^(%d+)m (%d+)s$")
	local secs = if minutes ~= nil then tonumber(minutes) :: number * 60 + (tonumber(seconds) :: number) else tonumber(string.match(took, "%d+")) :: number
	return { took = secs, calls = calls, thoughts = thoughts or 0 }
end

local ledger: { Turn } = {
	{ day = 3, at = "09:04", you = "Read the ledger app and tell me how the nightly export builds its rows.", parts = {
		w("1m 10s", { "Read jobs/export.ts", "Read api/statement.ts", "Read db/schema.sql", "Search ledger_rows", "Search round(", "Read jobs/report.ts" }, 2),
		"The export runs `jobs/export.ts` at 02:00. It reads `ledger_rows_v1`, groups the rows by account and writes one CSV file for each account.\n\nTwo things surprised me:\n\n- It reads **only** the old table.\n- It rounds each amount before it adds them, so a long month can drift by a cent.",
	} },
	{ day = 3, at = "09:11", you = "Show me one account that drifts.", parts = {
		w("38s", { "Run psql -f drift.sql", "Read jobs/export.ts", "Run node check-drift.js" }),
		"Account `4471`, March:\n\n| How | Total |\n| --- | --- |\n| Exact amounts, rounded at the end | 1,204.12 |\n| Rounded per row, then added | 1,204.11 |\n\nThe report uses the first, the export the second.",
	} },
	{ day = 3, at = "09:20", you = "Fix the rounding. Smallest change.", parts = {
		w("12s", { "Read jobs/export.ts" }, 1),
		"I will move the rounding to the end and keep the column format.",
		w("40s", { "Edit jobs/export.ts", "Run npm test export" }),
		"The export now rounds once, after the sum. One line changed in `jobs/export.ts`, and the 31 export tests pass.",
	} },
	{ day = 3, at = "09:31", you = "Who else reads the old table?", parts = {
		w("1m 22s", { "Search ledger_rows_v1", "Read api/statement.ts", "Read tools/backfill.ts", "Read jobs/report.ts", "Run git log tools/backfill.ts" }),
		"Three places read `ledger_rows_v1`:\n\n1. `jobs/export.ts`, the nightly export\n2. `api/statement.ts`, the statement download\n3. `tools/backfill.ts`, not used since June\n\nThe report job already reads the new table.",
	} },
	{ day = 3, at = "11:02", you = "Delete the backfill tool then.", parts = {
		w("20s", { "Run git rm tools/backfill.ts", "Edit package.json", "Run npm test" }),
		"Gone, with its test and its script entry. Nothing imported it.",
	} },
	{ day = 3, at = "14:40", you = "Plan the move to the new table. No code yet.", parts = {
		w("2m 05s", { "Read db/schema.sql", "Read jobs/export.ts", "Read api/statement.ts", "Read docs/ledger.md", "Search numeric(", "Read jobs/report.ts" }, 4),
		"## Plan\n\n1. **One reader.** Put the reads behind `readLedger()`, so the export and the download share it.\n2. **Copy the rows.** Move the old rows into `ledger_rows_v2` in one transaction.\n3. **Switch.** Point `readLedger()` at the new table.\n4. **Remove** the old table after one month.\n\n## Risks\n\n- The old table rounds amounts to two decimals. The new one keeps four.\n- The export file has no column for the extra decimals. A partner reads that file, so its format must not change.\n\nStep 1 changes no result. I would start there.",
	} },
	{ day = 3, at = "14:58", you = "Step 2 looks risky. What happens if the copy stops halfway?", parts = {
		"Nothing is lost. The copy runs in one transaction, so a stop puts everything back.\n\nThe cost is a lock: writes to the ledger wait while the copy runs. I have not measured how long that is.",
	} },
	{ day = 2, at = "08:50", you = "Start with step 1.", parts = {
		w("25s", { "Read jobs/export.ts", "Read api/statement.ts" }, 1),
		"The two callers want different shapes: the export wants rows by account, the download wants one account by date. I will give the reader one query and two small helpers.",
		w("2m 40s", { "Write lib/read-ledger.ts", "Edit jobs/export.ts", "Edit api/statement.ts", "Run npm test" }),
		"One export test compares the order of the rows, and my query returns them in another order. I will sort by date and id, as the old code did.",
		w("48s", { "Edit lib/read-ledger.ts", "Run npm test" }),
		"Step 1 is in. Both callers use `readLedger()` from `lib/read-ledger.ts`, and the results are the same as before: I compared a full export byte by byte.",
	} },
	{ day = 2, at = "09:32", you = "Tests?", parts = {
		"All 118 pass. I added four for the reader: an empty account, one row, two rows on the same day, and a month that ends in a leap day.",
	} },
	{ day = 2, at = "10:15", you = "Why is there a flag in the reader?", parts = {
		w("9s", { "Read lib/read-ledger.ts" }),
		"`LEDGER_SOURCE` picks the table. It lets us switch back in one step if the new table shows a wrong total. It can go when the old table goes.",
	} },
	{ day = 2, at = "10:19", you = "Ok, keep it. Default to the old table.", parts = {
		w("16s", { "Edit lib/read-ledger.ts", "Run npm test read-ledger" }),
		"The default is `v1`. The new table is used only when `LEDGER_SOURCE=v2` is set.",
	} },
	{ day = 2, at = "13:05", from = "SHIP", you = "The release leaves on Thursday. Does the ledger change block it?", parts = {
		"No. The reader is behind a flag that defaults to the old table, so the release behaves as it does today.",
	} },
	{ day = 2, at = "15:44", you = "Do the statement download next. Same numbers as the screen, please.", parts = {
		w("1m 30s", { "Read api/statement.ts", "Read ui/statement.tsx", "Run npm run dev", "Open /accounts/4471" }, 2),
		"The screen shows two decimals and the file shows four. I will format the file as the screen does.",
		w("55s", { "Edit api/statement.ts", "Run npm test statement" }),
		"The download and the screen show the same numbers now. I checked 20 accounts, among them the three that drifted before.",
	} },
	{ day = 2, at = "16:20", you = "Staging has old rows too. Check them all against the new table.", parts = {
		w("3m 12s", { "Run psql staging -c 'select count(*)'", "Write check-rows.sql", "Run psql staging -f check-rows.sql", "Read out/check-rows.csv" }, 1),
		"Staging has **412** old rows.\n\n- 409 are in the new table with the same total.\n- 3 differ by less than a cent, because the old table rounds.\n- 0 are missing.\n\nThe three rows are in `out/check-rows.csv`.",
	} },
	{ day = 1, at = "09:02", compacted = 182000, you = "Where were we?", parts = {
		"The reader is in and both callers use it. Staging has 412 old rows, and 3 of them differ by a rounding. Next is step 2, the copy.",
	} },
	{ day = 1, at = "09:10", you = "Write the migration.", parts = {
		w("30s", { "Read db/migrations/041.sql", "Read db/schema.sql" }, 1),
		"I will follow the shape of migration 041: one file up, one file down.",
		w("1m 48s", { "Write db/migrations/042_ledger_v2.sql", "Write db/migrations/042_down.sql", "Run npm run migrate:local", "Run psql local -f check-rows.sql" }),
		"Migration `042_ledger_v2.sql` copies the rows and keeps the old table. Locally it moved 58 rows, and the check finds no difference.",
	} },
	{ day = 1, at = "09:48", you = "Make it safe to run twice.", parts = {
		w("42s", { "Edit db/migrations/042_ledger_v2.sql", "Run npm run migrate:local", "Run npm run migrate:local" }),
		"A second run now changes nothing: `entry_id` is unique, and the copy skips the rows it has already moved.\n\n```sql\ninsert into ledger_rows_v2 (entry_id, account, amount, booked_on)\nselect entry_id, account, amount, booked_on\nfrom ledger_rows_v1\non conflict (entry_id) do nothing;\n```",
	} },
	{ day = 1, at = "11:30", you = "How long does it lock the table?", parts = {
		w("2m 20s", { "Run psql staging -f time-lock.sql", "Run psql staging -f time-lock.sql", "Run psql staging -f time-lock.sql" }),
		"About 40 seconds on staging: 38, 41 and 40 in three runs. Reads go on, writes wait.",
	} },
	{ day = 1, at = "14:05", you = "Can we avoid the lock?", parts = {
		w("50s", { "Read api/ledger.ts", "Search insert into ledger_rows" }, 3),
		"Yes, at a price:\n\n| Way | Lock | Extra work |\n| --- | --- | --- |\n| Copy in one go | 40 s | none |\n| Copy in batches | under 1 s each | a job, and a check at the end |\n| Write to both tables | none | two weeks with two writers |\n\nThe ledger has almost no writes between 01:00 and 05:00, so a lock at night hurts nobody.",
	} },
	{ day = 1, at = "14:30", you = "Too complicated. Keep the lock and run it at night.", parts = {
		"Agreed. I added a note to the migration that says when to run it, and why.",
	} },
	{ day = 1, at = "16:41", you = "Dry run on staging, please.", parts = {
		w("2m 02s", { "Run npm run migrate:staging -- --dry-run", "Run psql staging -f check-rows.sql" }),
		"The dry run is clean.\n\n```\nrows to copy      412\ncopied            412\nskipped             0\ntime         1m 52s\n```\n\nI rolled it back, so staging is as it was.",
	} },
	{ day = 1, at = "16:55", you = "Which amounts differ?", parts = {
		w("14s", { "Read out/check-rows.csv" }),
		"| Entry | Old | New |\n| --- | --- | --- |\n| `a-1093` | 12.35 | 12.3450 |\n| `a-2210` | 0.01 | 0.0050 |\n| `a-3127` | 88.13 | 88.1250 |\n\nAll three are fees that were split between accounts.",
	} },
	{ day = 1, at = "17:20", answers = { { q = "Round the old amounts, or keep four decimals?", a = "Keep four decimals" } }, parts = {
		w("31s", { "Edit lib/read-ledger.ts", "Edit docs/ledger.md", "Run npm test" }),
		"The new table keeps four decimals. The export and the screen still show two, so nobody outside sees a change. I wrote the rule into `docs/ledger.md`.",
	} },
	{ ago = 372, you = "Morning. Anything overnight?", parts = {
		w("22s", { "Read logs/export.log", "Run psql -c 'select max(booked_on)'" }),
		"The nightly export ran at 02:00 and wrote 214 files. No errors, and the totals match the report.",
	} },
	{ ago = 340, you = "Compare last night's export with the new reader.", parts = {
		w("1m 35s", { "Run LEDGER_SOURCE=v2 npm run export:local", "Run diff -r out/night out/local" }, 1),
		"212 files are identical. Two differ by a cent, `4471` and `5120`, and in both the new reader is right: they hold fees that were split.",
	} },
	{ ago = 300, you = "Good. What is left?", parts = {
		"Four things, in this order:\n\n- [x] One reader for the export and the download\n- [x] The migration, safe to run twice\n- [ ] A rollback that somebody else can run\n- [ ] A date for the move\n\nThe rollback is about an hour of work.",
	} },
	{ ago = 292, you = "Write the rollback first.", parts = {
		w("28s", { "Read db/migrations/042_down.sql", "Read docs/runbook.md" }, 1),
		"A rollback must also put back the rows that were written after the move. I will copy those back by date.",
		w("1m 20s", { "Edit db/migrations/042_down.sql", "Write docs/runbook-ledger.md", "Run npm run migrate:local", "Run npm run migrate:down" }),
		"The down file misses rows that were booked in the second of the move. I will compare by `entry_id`, not by time.",
		w("40s", { "Edit db/migrations/042_down.sql", "Run npm run migrate:down", "Run psql local -f check-rows.sql" }),
		"The rollback works, and `docs/runbook-ledger.md` explains it in six steps. I tried it with rows written after the move: they come back too.",
	} },
	{ ago = 281, from = "omp", job = "npm run staging:copy", you = "`npm run staging:copy` is done.", parts = {
		"The staging copy is there. Its 412 old rows are the same as last night's.",
	} },
	{ ago = 96, you = "Show me the rollback in five lines.", parts = {
		w("6s", { "Read docs/runbook-ledger.md" }),
		"```sh\nexport LEDGER_SOURCE=v1        # readers go back at once\nnpm run migrate:down           # rows written since come back\npsql -f check-rows.sql         # must print 0 differences\nnpm run export:local           # compare with last night\nnpm run deploy -- --only api   # makes the setting stay\n```",
	} },
}

local lanes: { Turn } = {
	{ day = 1, at = "15:12", you = "Where do the lane headers get their counts?", parts = {
		w("24s", { "Read lib/lanes.ts", "Search laneCount" }),
		"`header()` in `lib/lanes.ts` counts the cards of each lane. The foot row repeats the same counts.",
	} },
	{ day = 1, at = "15:20", you = "Show me the card gaps on the phone.", parts = {
		w("8s", { "Search gap: in lanes.css" }),
		"The phone uses 4 px between cards, against 14 px on the Mac. The cards touch on a small screen.",
	} },
	{ ago = 190, you = "Move the counts into the lane header.", parts = {
		w("20s", { "Read lib/lanes.ts" }, 1),
		"The header has room on the right, so the copy in the foot row can go.",
		w("50s", { "Edit lib/lanes.ts", "Edit lanes.css", "Run npm test lanes" }),
		"Each lane header now shows its count, and the foot row no longer repeats it. The 48 lane tests pass.",
	} },
	{ ago = 160, you = "Add the oldest wait beside the count.", parts = {
		w("1m 02s", { "Edit lib/lanes.ts", "Run npm test lanes" }),
		"The header reads `3 · 12m`: three cards, and the oldest has waited 12 minutes.",
	} },
	{ ago = 95, you = "It jumps when a card arrives.", parts = {
		w("1m 40s", { "Read lib/lanes.ts", "Read lanes.css", "Run npm run dev" }, 2),
		"The wait changes its width each minute, and that pushes the count.\n\nI gave the numbers a fixed width. The header now stays still when a card comes, goes or gets older.",
	} },
	{ ago = 41, you = "Better. Now the cards.", parts = {
		"Two questions decide how they look: how much of a closed card you want to see, and if the phone shows one lane or all of them.\n\nMy suggestion: two lines for a closed card, and one lane at a time on the phone.",
	} },
}

local release: { Turn } = {
	{ day = 4, at = "10:05", you = "Collect what changed since the last release.", parts = {
		w("1m 15s", { "Run git log v2.3.0..", "Read CHANGELOG.md", "Read docs/index.md" }),
		"41 commits, and 6 of them matter to a reader:\n\n- Statements download as a file\n- The report opens in half the time\n- Accounts can have a colour\n- Search finds amounts\n- Two fixes for sums that were off by a cent",
	} },
	{ day = 4, at = "10:30", you = "Which one is the headline?", parts = {
		"The download. People asked for it 19 times, and it is the only change you can show in one picture.",
	} },
	{ day = 2, at = "17:02", you = "Write a first draft, 200 words at most.", parts = {
		w("48s", { "Write docs/release-post.md" }, 1),
		"The draft is in `docs/release-post.md`: 184 words. It opens with the download and ends with the two fixes.",
	} },
	{ day = 1, at = "09:40", you = "Shorter. And no \"we are excited\".", parts = {
		w("22s", { "Edit docs/release-post.md" }),
		"It has 121 words now. The first sentence says what you can do that you could not do before.",
	} },
	{ day = 1, at = "09:52", you = "Add a screenshot of the download button.", parts = {
		w("1m 08s", { "Run npm run dev", "Open /accounts/4471", "Write docs/img/download.png", "Edit docs/release-post.md" }),
		"The picture is in. It uses the demo account, so it shows no real name.",
	} },
	{ ago = 75, you = "Does every link work?", parts = {
		w("19s", { "Run npx linkcheck docs/release-post.md" }),
		"Yes, all five. One went through a redirect, so I wrote its new address.",
	} },
}

-- Its newest message is a worker's (prototype/fixture.luau): two came before it.
local docs: { Turn } = {
	{ day = 1, at = "16:10", you = "Does the docs build still take four minutes?", parts = {
		w("1m 02s", { "Run npm run docs:build", "Read docs/build.log" }),
		"No, 1 minute 50 now. The images were built twice.",
	} },
	{ day = 1, at = "16:31", you = "Good. Which languages do we ship?", parts = {
		w("4s", { "Read docs/languages.json" }),
		"Nine: English, German, French, Spanish, Portuguese, Italian, Dutch, Polish and Japanese.",
	} },
	{ ago = 150, you = "Check the build, the links and the search in all of them. Use three workers.", parts = {
		w("35s", { "Read docs/languages.json", "Write notes/checks.md" }),
		"Three workers are on it: W1 takes the build, W2 the links, W3 the search. I write here when all three are done.",
	} },
	{ ago = 121, from = "W1", you = "The build is clean in all nine languages.", parts = { "Noted. I wait for W2 and W3." } },
	{ ago = 104, from = "W2", you = "Four links are dead, all in the Portuguese pages.", parts = {
		w("20s", { "Read docs/pt/links.csv" }),
		"I added the four links to the list. W3 is still on the search.",
	} },
}

-- A worker: every turn is its lead's.
local worker: { Turn } = {
	{ ago = 40, from = "LEAD", you = "Get the release branch and build it once.", parts = {
		w("1m 10s", { "Run git switch release/2.4", "Run npm ci", "Run npm run build" }),
		"The branch is built, with no warnings.",
	} },
	{ ago = 31, from = "LEAD", you = "Run the unit tests first.", parts = {
		w("48s", { "Run npm test" }),
		"All 212 unit tests pass.",
	} },
	{ ago = 22, from = "LEAD", you = "Is the shared runner free?", parts = {
		"Yes, for the next hour. Two jobs waited in its queue, and both are done.",
	} },
}

-- A call as the feed gives it: its tool, its target, what came out.
local TOOLS: { [string]: string } = { Read = "read", Edit = "edit", Write = "edit", Run = "bash", Search = "grep", Open = "browser" }
local OUT: { [string]: string } = {
	["Read db/migrations/042_down.sql"] = "-- down\ninsert into ledger_rows_v1 select * from ledger_rows_v2\n  where booked_on >= :moved_at;\ndrop table ledger_rows_v2;",
	["Read docs/runbook.md"] = "# Runbook\n\n1. Stop the export job\n2. Check the queue is empty\n3. …",
	["Run npm run migrate:local"] = "042_ledger_v2.sql   58 rows   0.9 s",
	["Run npm run migrate:down"] = "042_down.sql   3 rows came back   0.4 s",
	["Run psql local -f check-rows.sql"] = " differences\n-------------\n           0",
	["Run psql staging -f check-rows.sql"] = " rows | differences\n------+-------------\n  412 |           3",
	["Run npm test"] = "118 passing (4 s)",
	["Read jobs/export.ts"] = "const rows = await readLedger({ account });\nconst total = round(sum(rows));",
}
local THOUGHTS = {
	"What breaks if this stops halfway? The copy is one transaction, so nothing is half done",
	"Both callers must see the same numbers, so I compare them before I change anything",
	"The old code sorted by date, then by id. Keep that order",
	"A lock is fine at night. During the day it would stop the bookings",
}

local Turns = {}

-- The turns before the card's own, by the agent's title.
local function of(title: string): { Turn }
	if string.find(title, "LEDGER", 1, true) ~= nil then return ledger end
	if string.find(title, "roster", 1, true) ~= nil then return lanes end
	if string.find(title, "ATLAS", 1, true) ~= nil then return docs end
	if string.match(title, "^W%d") ~= nil then return worker end
	return release
end

local function when(turn: Turn, now: number): number
	if turn.ago ~= nil then return now - turn.ago * 60 end
	local hour, minute = string.match(turn.at or "", "^(%d+):(%d+)$")
	local d: any = os.date("*t", now - (turn.day or 0) * 86400)
	-- Of the local clock: `os.time` reads a table as UTC.
	local at = os.time({ year = d.year, month = d.month, day = d.day, hour = tonumber(hour) :: number, min = tonumber(minute) :: number, sec = 0 }) :: number
	local off: any, utc: any = os.date("*t", at), os.date("!*t", at)
	return at - ((os.time(off) :: number) - (os.time(utc) :: number))
end

-- The card's own turn: `prompt`, `started`, `answers`, `text`.
export type Live = { prompt: string, started: number, answers: { any }?, answers_at: number?, text: string? }

local built: { [string]: { source: any, texts: { [string]: string } } } = {}

-- The conversation of an agent as a `History.Source` with all its pages; `cut`:
-- a rewind took out the turns from this one on.
function Turns.source(session: string, title: string, live: Live?, now: number, cut: number?): any
	local key = table.concat({ session, title, tostring(cut), if live ~= nil then live.started .. live.prompt else "", now // 3600 }, "|")
	if built[key] ~= nil then return built[key].source end
	local index: any = { schema = 2, session = session, last = "", turns = {}, pages = {} }
	local pages: { [string]: { any } }, reads: { [string]: any } = {}, {}
	local units: { any }, texts: { [string]: string } = {}, {}
	local turn: any, last_id = nil, ""
	local function add(unit: any)
		unit.n, unit.steps, unit.edits = turn.n, turn.steps, turn.edits
		table.insert(units, unit)
		last_id = unit.id
	end
	local function open(text: string, at: number, from: string?)
		local n = #index.turns + 1
		turn = { n = n, id = "u" .. n, at = at, who = if from ~= nil then "agent" else "you", from = from, head = string.match(text, "^[^\n]*"), steps = 0, edits = 0, page = "" }
		if from ~= nil then turn.to = if last_id ~= "" then last_id else false else index.last = turn.id end
		texts[turn.id] = text
		table.insert(index.turns, turn)
		add({ k = "prompt", id = turn.id, at = at, who = turn.who, from = from, text = text, to = turn.to })
	end
	local function parts(list: { any })
		for i, part in list do
			local id = turn.n .. "-" .. #units
			if type(part) == "string" then
				add({ k = "text", id = "t" .. id, text = part, full = if i == #list then true else nil })
				if i == #list then turn.said = string.gsub(string.match(part, "^[^\n]*") or "", "[*`#]", "") end
				continue
			end
			local kinds: { any }, items: { any }, edits, at = {}, {}, 0, turn.at + 5
			local by: { [string]: any } = {}
			for k = 1, part.thoughts do
				table.insert(items, { k = "think", id = id .. "-h" .. k, title = THOUGHTS[(#units + k) % #THOUGHTS + 1], text = THOUGHTS[(#units + k) % #THOUGHTS + 1] .. "." })
			end
			for k, call in part.calls do
				local verb, target = string.match(call, "^(%a+)%s+(.*)$")
				local name = TOOLS[verb or ""] or "bash"
				if name == "edit" then edits += 1 end
				if by[name] == nil then
					by[name] = { name, 0 }
					table.insert(kinds, by[name])
				end
				by[name][2] += 1
				table.insert(items, { k = "call", id = id .. "-c" .. k, name = name, target = target, full = target, out = OUT[call], started = at, ended = at + part.took / #part.calls })
				at += part.took / #part.calls
			end
			reads["w" .. id] = { items = items, omitted = 0 }
			add({ k = "work", id = "w" .. id, calls = #part.calls, thoughts = part.thoughts, failed = 0, kinds = kinds, took = part.took })
			turn.steps += #part.calls
			turn.edits += edits
		end
	end
	for _, one in of(title) do
		local at = when(one, now)
		if one.compacted ~= nil and turn ~= nil then
			turn.compactions = (turn.compactions or 0) + 1
			add({ k = "compaction", id = "c" .. turn.n, at = at - 60, title = "The move to the new ledger table", tokens = one.compacted, to = last_id })
		end
		if one.answers ~= nil and turn ~= nil then
			turn.answers = (turn.answers or 0) + 1
			local rows: { any } = {}
			for _, row in one.answers do table.insert(rows, { q = row.q, a = { row.a } }) end
			add({ k = "answers", id = "q" .. turn.n, at = at, items = rows, to = false })
		elseif one.job ~= nil and turn ~= nil then
			add({ k = "after", id = "j" .. turn.n .. "-" .. #units, at = at, kinds = { "async-result" }, to = last_id })
		elseif cut ~= nil and #index.turns + 1 >= cut then
			break
		else
			open(one.you or "", at, one.from)
		end
		parts(one.parts)
	end
	if live ~= nil and cut == nil then
		local from, text = string.match(live.prompt, "^%[([^%]]-) session%]%s*(.*)$")
		open(text or live.prompt, live.started, from)
		if live.answers ~= nil then
			turn.answers = 1
			local rows: { any } = {}
			for _, row in live.answers do table.insert(rows, { q = row.question, a = { row.answer } }) end
			add({ k = "answers", id = "q" .. turn.n, at = live.answers_at, items = rows, to = false })
		end
		if live.text ~= nil then parts({ live.text }) end
	end
	-- Some turns to a page.
	for n = 1, #index.turns, 5 do
		local page = { id = "p" .. n .. "-" .. #units, first = n, last = math.min(n + 4, #index.turns), bytes = 0 }
		pages[page.id] = {}
		for _, unit in units do
			if unit.n >= page.first and unit.n <= page.last then
				table.insert(pages[page.id], unit)
				page.bytes += #(unit.text or "") + 100
			end
		end
		for k = page.first, page.last do index.turns[k].page = page.id end
		table.insert(index.pages, page)
	end
	local source = { session = session, index = index, pages = pages, units = reads, wanted = {}, ran = true, running = false, due = false, epoch = 0 }
	built[key] = { source = source, texts = texts }
	return source
end

-- What Simul's omp extension writes of it for a rewind (`<session>.outline`): the
-- user-role messages and omp's replies.
function Turns.outline(source: any): { any }
	local rows: { any } = {}
	for _, page in source.index.pages do
		for _, unit in source.pages[page.id] do
			if unit.k == "prompt" and unit.to == nil then
				table.insert(rows, { id = unit.id, k = "user", text = unit.text, at = unit.at })
			elseif unit.full then
				table.insert(rows, { id = unit.id, k = "answer", text = unit.text, steps = unit.steps, edits = unit.edits })
			end
		end
	end
	return rows
end

-- Where a rewind to `target` cuts: the first turn that goes, and the message that
-- comes back. Nil: no such place.
function Turns.cut(source: any, target: string): (number?, string?)
	for _, turn in source.index.turns do
		if turn.id == target and turn.to == nil then
			for _, page in source.index.pages do
				for _, unit in source.pages[page.id] do
					if unit.id == target then return turn.n, unit.text end
				end
			end
		end
		if turn.to == target then return turn.n, nil end
	end
	for _, page in source.index.pages do
		for _, unit in source.pages[page.id] do
			if unit.id == target then return unit.n + 1, nil end
		end
	end
	return nil, nil
end

-- The turn that is the newest after a rewind to turn `cut`, as the card's own.
function Turns.newest(source: any, cut: number): Live?
	local turn = source.index.turns[cut - 1]
	if turn == nil then return nil end
	local live: any = { started = turn.at, prompt = "", text = nil }
	for _, page in source.index.pages do
		for _, unit in source.pages[page.id] do
			if unit.n ~= turn.n then continue end
			if unit.k == "prompt" then live.prompt = (if turn.from ~= nil then "[" .. turn.from .. " session] " else "") .. unit.text end
			if unit.full then live.text = unit.text end
		end
	end
	return live
end

return Turns
