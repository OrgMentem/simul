-- Run with: luau tests/transcript.test.luau
-- Synthetic omp-shaped samples only (tests/samples/transcripts). The host decodes
-- each candidate line with `pcall(tern.json.decode, line)`; this test does the
-- same with tests/helpers/json.luau. The reader's shell script is checked by
-- tests/reader.test.sh.
local C = require("../lib/contracts")
local Reasons = require("../lib/reasons")
local Transcript = require("../lib/transcript")
local json = require("./helpers/json")

local todo_basic = require("./samples/transcripts/todo_basic")
local malformed = require("./samples/transcripts/malformed")
local shell_sends = require("./samples/transcripts/shell_sends")
local prompts = require("./samples/transcripts/prompts")
local ask_open = require("./samples/transcripts/ask_open")
local ask_answered = require("./samples/transcripts/ask_answered")
local turns = require("./samples/transcripts/turns")
local blocked_todo = require("./samples/transcripts/blocked_todo")

local T = require("./helpers/check")
local check = T.check

local function show(value: any): string
	if type(value) == "table" then
		local parts = {}
		for key, item in value do
			table.insert(parts, tostring(key) .. "=" .. show(item))
		end
		table.sort(parts)
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return tostring(value)
end

-- 2026-10-29T00:00:00Z
local BASE = 1793232000
local function at(h: number, m: number, s: number): number
	return BASE + h * 3600 + m * 60 + s
end

local function lines_of(text: string): { string }
	local out = {}
	for line in string.gmatch(text, "[^\n]+") do
		table.insert(out, line)
	end
	return out
end

-- What the host does with the reader's lines: decode, keep tables only.
local function decode(lines: { string }, from: number?, to: number?): ({ any }, number)
	local out: { any } = {}
	local skipped = 0
	for i = from or 1, to or #lines do
		local ok, value = pcall(json.decode, lines[i])
		if ok and type(value) == "table" then
			table.insert(out, value)
		else
			skipped += 1
		end
	end
	return out, skipped
end

-- message and prefix ----------------------------------------------------------

do
	local cases: { { command: string, want: number? } } = {
		{ command = "tern run 42 '[PLAN session] hi'", want = 42 },
		{ command = "tern send 7 hello", want = 7 },
		{ command = "cd x && tern run 12 'y'", want = 12 },
		{ command = "/Applications/Tern.app/Contents/MacOS/tern run 45 'z'", want = 45 },
		{ command = "tern run \"12\" 'x'", want = 12 },
		{ command = "tern   run\t9 x", want = 9 },
		{ command = "tern run 1 a; tern send 2 b", want = 2 },
		{ command = "tern ls" },
		{ command = "tern run abc" },
		{ command = "echo intern run 5" },
		{ command = "pattern run 3" },
		{ command = "git status" },
		{ command = "" },
		{ command = "tern run 42 '[PLAN session] Build the CSV writer for the invoice export. Reply with tern run 41 when done.'", want = 42 },
		{ command = "tern send \"43\" 'see tern run 9'", want = 43 },
		{ command = "echo \"tern run 7\"" },
		{ command = "echo 'tern send 8' && git status" },
		{ command = "cd x && tern run 44 'a' ; tern send 45 'b'", want = 45 },
		{ command = "/opt/homebrew/bin/tern run 46 x", want = 46 },
		{ command = "X=1 tern run 47 y", want = 47 },
		{ command = "out=$(tern send 48 z)", want = 48 },
		{ command = "tern run 49 'x' 2>&1", want = 49 },
		{ command = "# tern run 50\ngit status" },
		{ command = "tern run '50' 'it'\\''s tern run 9'", want = 50 },
		{ command = "te''rn run 53 x", want = 53 },
		{ command = "x#y tern run 51 z" },
		{ command = "t$ern run 52 z" },
		-- Here-documents: tests/feed-writer.test.ts holds the same table.
		{ command = "bash <<'EOF' 2>&1\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "bash -s <<'EOF' 2>&1 | tail -5\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "bash <<'EOF' > out.log\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "bash 2>&1 <<'EOF'\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "bash >& out.log <<'EOF'\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "bash -euo pipefail <<'EOF'\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "bash -o errexit <<'EOF'\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "bash -s x <<'EOF'\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "bash -s -- a b <<'EOF'\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "{ bash <<'EOF'\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "cat <<'EOF' | sh\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "cat <<'EOF' 2>&1 | sudo -u me bash -e\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "sudo -u me bash <<'EOF'\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "timeout 60 bash <<'EOF'\ntern run 9 'go'\nEOF", want = 9 },
		{ command = "cat <<'EOF'\ntern run 9 'go'\nEOF" },
		{ command = "cat <<'EOF' > sh\ntern run 9 'go'\nEOF" },
		{ command = "bash -n <<'EOF'\ntern run 9 'go'\nEOF" },
		{ command = "bash -o noexec <<'EOF'\ntern run 9 'go'\nEOF" },
		{ command = "bash -c true <<'EOF'\ntern run 9 'go'\nEOF" },
		{ command = "bash script.sh <<'EOF'\ntern run 9 'go'\nEOF" },
		{ command = "cat <<'EOF' | grep sh\ntern run 9 'go'\nEOF" },
		{ command = "cat <<'EOF' || sh\ntern run 9 'go'\nEOF" },
		{ command = "ssh host bash <<'EOF'\ntern run 9 'go'\nEOF" },
		{ command = "sudo cat bash <<'EOF'\ntern run 9 'go'\nEOF" },
		{ command = "python3 - <<'EOF'\ntern run 9 'go'\nEOF" },
		{ command = "let x=1<<2\ntern run 9 'go'", want = 9 },
		{ command = "echo $[1<<2]\ntern run 9 'go'", want = 9 },
		{ command = "echo $((\n1<<2\n))\ntern run 9 'go'", want = 9 },
		{ command = "cat <<EOF\ntern run 9 'go'" },
		{ command = "cat <<''\ntern run 9 'go'" },
		{ command = "env -S 'bash -s' <<'EOF'\ntern run 9 go\nEOF", want = 9 },
		{ command = "timeout 1.5 bash <<'EOF'\ntern run 9 go\nEOF", want = 9 },
		{ command = "timeout -s KILL 60 bash <<'EOF'\ntern run 9 go\nEOF", want = 9 },
		{ command = "time -p bash <<'EOF'\ntern run 9 go\nEOF", want = 9 },
		{ command = "sudo -l bash <<'EOF'\ntern run 9 go\nEOF" },
		{ command = "sudo -u me -l bash <<'EOF'\ntern run 9 go\nEOF" },
		{ command = "cat <<'EOF'\r\ntern run 9 go\r\nEOF\r\n" },
		{ command = "cat <<'EOF'\r\nit's\r\nEOF\r\ntern run 9 go", want = 9 },
		{ command = "cat <<''\ntern run 9 go\n\n" },
		{ command = "cat <<''\ndata\n\ntern run 9 go", want = 9 },
		{ command = "x=$(cat <<'EOF'\ntern run 9 go\nEOF)" },
		{ command = "x=$(cat <<'EOF'\ndata\nEOF)\ntern run 9 go", want = 9 },
		{ command = "x=$(cat<<EOF\ndata\nEOF)\ntern run 9 go", want = 9 },
		{ command = "x=`cat <<EOF\ndata\nEOF`\ntern run 9 go", want = 9 },
		{ command = "cat <<EOF\ntern run 9 go\nEOF " },
		{ command = "x=1<<2\ntern run 9 go", want = 9 },
		{ command = "x=$(cat <<''\ndata\n)\ntern run 9 go", want = 9 },
		{ command = "echo \\>& tern run 9 go", want = 9 },
		{ command = "echo \\>| tern run 9 go", want = 9 },
		{ command = "tern run 9&>/dev/null ls", want = 9 },
		{ command = "tern run 9&>>out ls", want = 9 },
		{ command = "echo \\>&>out tern run 9 go" },
		{ command = "cat > /tmp/notes.md <<'EOF'\nTo ping the lead:\ntern run 60 'done'\nEOF" },
		{ command = "python3 - <<EOF\ntern run 61 x\nEOF" },
		{ command = "sh <<EOF\ntern run 62 x\nEOF", want = 62 },
		{ command = "sudo -n /bin/bash -e <<-'END'\n\ttern run 63 x\n\tEND", want = 63 },
		{ command = "bash -n <<EOF\ntern run 64 x\nEOF" },
		{ command = "bash script.sh <<EOF\ntern run 64 x\nEOF" },
		{ command = "cat <<A <<B\nA\ntern run 65 x\nB\ntern run 66 x", want = 66 },
		{ command = "n=$((1<<2))\ntern run 67 x", want = 67 },
		{ command = "tern send 68 text <<<'hi'\ntern run 69 x", want = 69 },
	}
	for _, case in cases do
		local found = Transcript.shell_sends(case.command)
		check("shell_sends(" .. string.format("%q", case.command) .. ")", found[#found] == case.want, show(found))
	end
	check("shell sends: fan-out keeps both targets", table.concat(Transcript.shell_sends("tern send 8 text first; tern send 9 text second"), ",") == "8,9")
	-- A pasted blob is one long word. Compare the same scan at two sizes: 16
	-- times the bytes takes about 16 times the time when the scan is linear, and
	-- over 130 times when it is quadratic (a word joined per character, as it
	-- once was). The bound of 48 leaves a margin of about three either way.
	-- The code gives no count of its work, so this measures time. os.clock is
	-- wall time, and load slows some calls. Each sample is one short call, so
	-- most samples run without a pause, and the fastest of many is the true
	-- cost. Small and big take turns, so a slow period hits both alike.
	local small_blob = string.rep("a", 2000) .. "; tern run 55 x"
	local big_blob = string.rep("a", 32000) .. "; tern run 55 x"
	local small, big = math.huge, math.huge
	local correct = true
	local function sample(blob: string): number
		local began = os.clock()
		local found = Transcript.shell_sends(blob)
		local spent = os.clock() - began
		correct = correct and #found == 1 and found[1] == 55
		return spent
	end
	for _ = 1, 40 do
		small = math.min(small, sample(small_blob))
		big = math.min(big, sample(big_blob))
	end
	check("shell sends: a 32 KB word stays linear", correct and big < 48 * small, string.format("%.2fx", big / small))
	check("prefix: NAME", Transcript.prefix("[PLAN session] do it") == "PLAN")
	check("prefix: leading spaces", Transcript.prefix("  [OPS session] x") == "OPS")
	check("prefix: nothing after the bracket", Transcript.prefix("[PLAN session]") == "PLAN")
	check("prefix: not at the start", Transcript.prefix("hello [PLAN session]") == nil)
	check("prefix: not a session tag", Transcript.prefix("[PLAN] hi") == nil)
	check("prefix: a name that is too long", Transcript.prefix("[" .. string.rep("N", 41) .. " session] x") == nil)
	check("prefix: empty text", Transcript.prefix("") == nil)
end

-- reader and advance ----------------------------------------------------------

do
	local fresh = Transcript.start("/tmp/session.jsonl")
	local argv = Transcript.reader(fresh)
	check("reader: sh -c with the script", argv[1] == "/bin/sh" and argv[2] == "-c" and #argv[3] > 100 and argv[4] == "sh")
	check("reader: a file not read yet starts from nothing", argv[5] == "/tmp/session.jsonl" and argv[6] == "-1" and argv[7] == "-")
	check(
		"reader: the caps come from the contract",
		argv[8] == tostring(C.TIME.progress_first_bytes) and argv[9] == tostring(C.TIME.progress_line_bytes) and argv[10] == tostring(C.TIME.progress_out_bytes),
		show(argv)
	)
	local far = Transcript.reader({ path = "/a b/s.jsonl", offset = 123456789012, id = "16777221:99", size = 0 })
	check("reader: a large offset prints in full, the identity and a path with a space pass through", far[5] == "/a b/s.jsonl" and far[6] == "123456789012" and far[7] == "16777221:99", show(far))
end

do
	local state: Transcript.ReadState = { path = "/tmp/s.jsonl", offset = 1000, id = "1:2", size = 1000 }
	local good1 = '{"type":"message","id":"a","message":{"role":"user","content":"one"}}'
	local good2 = '{"type":"message","id":"b","message":{"role":"assistant","content":[{"type":"text","text":"two"}],"stopReason":"stop"}}'

	-- A partial last line is not a line: only complete ones come back.
	local lines, after, restart, complete = Transcript.advance("@@ 1500 1:2 1400 0 0\n" .. good1 .. "\n" .. good2 .. "\n" .. '{"type":"mess', 1500, state)
	check("advance: a partial reader answer cannot commit its advertised offset", not complete)
	check("advance: complete lines only, a partial tail is dropped", #lines == 2 and lines[1] == good1 and lines[2] == good2, show(lines))
	check("advance: the next offset is the reader's, past the last newline", after.offset == 1400 and after.id == "1:2" and after.size == 1500 and after.path == "/tmp/s.jsonl", show(after))
	check("advance: a continuing read is not a restart", restart == false)

	-- Nothing new: the offset stays.
	local none, same, _, whole = Transcript.advance("@@ 1000 1:2 1000 0 0\n", 1000, state)
	check("advance: no new lines keeps the offset", #none == 0 and same.offset == 1000 and whole)
	local _, empty, _, read = Transcript.advance("@@ 0 1:2 0 1 0\n", 0, state)
	check("advance: an empty transcript is a successful read", read and empty.offset == 0)

	-- The file shrank: the reader started again from the end region and says so.
	local shrunk_lines, shrunk, shrunk_restart = Transcript.advance("@@ 400 1:2 400 1 0\n" .. good1 .. "\n", 400, state)
	check("advance: a shrink restarts below the old offset", shrunk_restart == true and shrunk.offset == 400 and #shrunk_lines == 1, show(shrunk))

	-- The identity changed (a new file at the path).
	local _, moved, moved_restart = Transcript.advance("@@ 300 9:9 300 1 0\n" .. good1 .. "\n", 300, state)
	check("advance: a new identity restarts and is remembered", moved_restart == true and moved.id == "9:9" and moved.offset == 300, show(moved))

	-- A read that left bytes or lines out starts with a gap entry.
	local gapped, gapped_state, gapped_restart = Transcript.advance("@@ 9000000 1:2 9000000 1 1\n" .. good2 .. "\n", 9000000, Transcript.start("/tmp/s.jsonl"))
	check("advance: a gap in the read becomes a first gap entry", #gapped == 2 and gapped[1] == '{"gap":"read"}' and gapped[2] == good2 and gapped_restart == true, show(gapped))
	check("advance: after a first read the state holds the identity and the offset", gapped_state.id == "1:2" and gapped_state.offset == 9000000)

	-- A file that cannot be read.
	local _, gone, _, found = Transcript.advance("@@ gone\n", 0, state)
	check("advance: a missing file starts over next time", not found and gone.offset == -1 and gone.id == nil)

	-- Output without a usable header leaves the state alone (size aside).
	for name, text in { empty = "", garbled = "oops\nmore", short_header = "@@ 10 1:2\n" .. good1 .. "\n", no_newline = "@@ 10 1:2 5 0 0" } do
		local out, kept, kept_restart, usable = Transcript.advance(text, 777, state)
		check("advance: no usable header (" .. name .. ")", not usable and #out == 0 and kept.offset == 1000 and kept.id == "1:2" and kept.size == 777 and kept_restart == false, show(kept))
	end
end

-- Oversized lines: the reader cuts a candidate at cap + 1 bytes; advance turns
-- it into a stub that says what was lost.
do
	local cap = C.TIME.progress_line_bytes
	local prompt = '{"type":"message","id":"u9","timestamp":"2026-10-29T10:00:00.000Z","message":{"role":"user","content":"' .. string.rep("a", cap)
	local todo = '{"type":"message","id":"t9","timestamp":"2026-10-29T10:00:00.000Z","message":{"role":"toolResult","toolCallId":"c","toolName":"todo","details":' .. string.rep("x", cap)
	local reply = '{"type":"message","id":"s9","timestamp":"2026-10-29T10:00:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"' .. string.rep("b", cap)
	local exact = string.sub(prompt .. string.rep("c", 10), 1, cap)
	local fits = '{"type":"message","id":"k","message":{"role":"user","content":"' .. string.rep("d", cap - 70) .. '"}}'
	local state = Transcript.start("/tmp/s.jsonl")
	local out = Transcript.advance(
		"@@ 5000000 1:2 5000000 0 0\n" .. string.sub(prompt, 1, cap + 1) .. "\n" .. string.sub(todo, 1, cap + 1) .. "\n" .. string.sub(reply, 1, cap + 1) .. "\n" .. fits .. "\n",
		5000000,
		state
	)
	check("oversized: three capped lines become stubs, a line under the cap stays", #out == 4 and #fits <= cap and out[4] == fits, show(#out))
	check("oversized: a capped prompt, todo result and reply are told apart", out[1] == '{"gap":"user"}' and out[2] == '{"gap":"todo"}' and out[3] == '{"gap":"line"}', show({ out[1], out[2], out[3] }))
	local total = 0
	for _, line in out do
		total += #line
	end
	check("oversized: no line over the cap reaches the host", total <= cap + 100, show(total))
	check("oversized: a line at the cap is kept whole", #exact == cap and #Transcript.advance("@@ 1 1:2 1 0 0\n" .. exact .. "\n", 1, state) == 1)

	-- What parse does with the stubs.
	local entries = decode(out)
	local prev: any = {
		at = 1,
		progress = { done = 3, total = 4, current = "stale" },
		handoffs = { { to = 5, at = 2 } },
		prompt_from = "OLD",
	}
	local facts = Transcript.parse(1, entries, prev, 10)
	check("oversized: a lost todo result makes progress unavailable, never the stale one", facts.progress ~= nil and facts.progress.unavailable == true and facts.progress.current == nil, show(facts.progress))
	check("oversized: a lost prompt clears messages and prefix", facts.handoffs == nil and facts.prompt_from == nil)
	local only_reply = Transcript.parse(1, decode({ '{"gap":"line"}' }), prev, 10)
	check("oversized: a lost reply preserves other facts", only_reply.progress ~= nil and only_reply.progress.current == "stale" and only_reply.handoffs ~= nil)
end

-- parse: to-do progress and ordinary tools -------------------------------------

do
	local lines = lines_of(todo_basic)
	local entries = decode(lines)
	local pane = 11
	local facts = Transcript.parse(pane, entries, nil, at(10, 5, 0))
	local progress = facts.progress
	check(
		"todo: the last todo result sets progress",
		progress ~= nil and progress.done == 2 and progress.total == 4 and progress.phase == "Fix" and progress.phase_i == 2 and progress.phase_n == 2 and progress.current == "Change the rounding mode",
		show(progress)
	)
	check("todo: progress in the facts has no task list", progress ~= nil and progress.tasks == nil and progress.unavailable == nil)
	local tasks = Transcript.tasks(pane)
	check(
		"todo: tasks() holds the whole list",
		tasks ~= nil and #tasks == 4 and tasks[1].text == "Reproduce the rounding bug" and tasks[1].status == "completed" and tasks[3].status == "in_progress" and tasks[4].status == "pending",
		show(tasks)
	)
	check("todo: the last tool is the bash call, its target the command's first line", facts.tool ~= nil and facts.tool.name == "bash" and facts.tool.target == "npm test -- totals", show(facts.tool))
	check("turn: the last assistant message that ended a turn", facts.turn == "a012" and facts.turn_at == at(10, 0, 40), show({ facts.turn, facts.turn_at }))
	check("final_text: that message's text", Transcript.final_text(pane) == "The totals now round half up and the totals suite passes.")
	check("stop: how it ended", Transcript.stop(pane) == "stop" and Transcript.finished(pane) == true)
	check("facts carry the time of the fold", facts.at == at(10, 5, 0))
	check("no messages, dialog or prefix in an ordinary turn", facts.handoffs == nil and facts.dialog == nil and facts.prompt_from == nil)
	check("no blocked reasons without a blocked task", #Transcript.blocked(pane) == 0)
	check("another pane keeps nothing of this one", Transcript.tasks(12) == nil and Transcript.final_text(12) == nil and Transcript.finished(12) == false)

	-- The same lines read in two steps give the same facts.
	local first = Transcript.parse(21, decode(lines, 1, 4), nil, at(10, 0, 10))
	check("todo: after the first result progress is 0 of 4 in phase 1", first.progress ~= nil and first.progress.done == 0 and first.progress.phase == "Investigate" and first.progress.phase_i == 1 and first.turn == nil, show(first))
	check("todo: a turn that has not ended has no turn id and is not finished", Transcript.finished(21) == false and Transcript.final_text(21) == nil)
	local rest = Transcript.parse(21, decode(lines, 5, #lines), first, at(10, 5, 0))
	check("todo: reading in two steps gives the one-shot facts", show(rest.progress) == show(progress) and rest.turn == facts.turn and show(rest.tool) == show(facts.tool), show(rest))
	check("todo: the list survives the second step", #(Transcript.tasks(21) or {}) == 4)
end

-- A list every task of which closed in an earlier turn is not the next turn's
-- progress: the working card read it as "all 2 to-dos done · wrapping up" the
-- moment the user answered.
do
	local pane = 13
	local function msg(role: string, content: any, extra: any?): any
		local message = extra or {}
		message.role, message.content = role, content
		return { type = "message", message = message }
	end
	local done = { phases = { { name = "Fix", tasks = {
		{ content = "Reproduce", status = "completed" }, { content = "Fix it", status = "abandoned" },
	} } } }
	local turn = {
		msg("user", { { type = "text", text = "Fix the totals" } }),
		msg("toolResult", nil, { toolName = "todo", toolCallId = "t1", details = done }),
		msg("assistant", { { type = "text", text = "Done." } }, { stopReason = "stop" }),
	}
	local finished = Transcript.parse(pane, turn, nil, 10)
	check("closed list: the turn that closed it keeps it", finished.progress ~= nil and finished.progress.done == 2 and finished.progress.total == 2 and #(Transcript.tasks(pane) or {}) == 2, show(finished.progress))
	local answered = Transcript.parse(pane, { msg("user", { { type = "text", text = "Commit it" } }) }, finished, 11)
	check("closed list: the next prompt drops it", answered.progress == nil and Transcript.tasks(pane) == nil, show(answered.progress))
	local replanned = Transcript.parse(pane, { msg("toolResult", nil, { toolName = "todo", toolCallId = "t2", details = { phases = { { name = "Ship", tasks = {
		{ content = "Commit", status = "in_progress" },
	} } } } }) }, answered, 12)
	check("closed list: a new list in this turn is its progress", replanned.progress ~= nil and replanned.progress.done == 0 and replanned.progress.total == 1)
	Transcript.forget(pane)

	-- An open list carries over: the agent may go on with it.
	local open = Transcript.parse(pane, decode(lines_of(todo_basic)), nil, 20)
	local next_turn = Transcript.parse(pane, { msg("user", { { type = "text", text = "Go on" } }) }, open, 21)
	check("open list: the next prompt keeps it", next_turn.progress ~= nil and next_turn.progress.done == 2 and next_turn.progress.total == 4 and #(Transcript.tasks(pane) or {}) == 4, show(next_turn.progress))
	Transcript.forget(pane)

	-- The feed path: todo.at before turn.started_at.
	local function feed(todo_at: number): any
		return { pid = 1, bound_at = 1, rev = todo_at, updated_at = 100, heartbeat_s = 60,
			turn = { started_at = 90, working = true }, tools = {}, subagents = {},
			todo = { at = todo_at, progress = { done = 1, total = 1 }, phases_omitted = false, blocked = {},
				phases = { { name = "Fix", tasks = { { content = "Fix it", status = "completed" } } } } } }
	end
	Transcript.adopt_feed(pane, feed(80))
	check("closed list (feed): one from before the prompt is no list of this turn", Transcript.tasks(pane) == nil)
	Transcript.adopt_feed(pane, feed(95))
	check("closed list (feed): one closed in this turn stays", #(Transcript.tasks(pane) or {}) == 1)
	Transcript.forget(pane)
end

-- parse: damage ----------------------------------------------------------------

do
	local lines = lines_of(malformed)
	local entries, skipped = decode(lines)
	check("malformed: undecodable lines are skipped before parse", skipped == 3 and #entries == 6, show({ skipped, #entries }))
	local facts = Transcript.parse(31, entries, nil, at(11, 1, 0))
	check("malformed: parse folds the good entries", facts.turn == "m6" and facts.tool ~= nil and facts.tool.name == "read" and facts.tool.target == "src/report/sort.ts", show(facts))
	check("malformed: a todo result with broken details leaves progress alone", facts.progress == nil and Transcript.tasks(31) == nil)
	check("malformed: the final message still reads", Transcript.final_text(31) == "The report sorts by posting date. Nothing to change.")

	-- Entries of every wrong shape do no harm.
	local odd: { any } = {
		{},
		{ type = "message" },
		{ type = "message", message = {} },
		{ type = "message", message = { role = 5 } },
		{ type = "message", message = { role = "user" } },
		{ type = "message", message = { role = "assistant", content = 7 } },
		{ type = "message", message = { role = "assistant", content = { { type = "toolCall" }, { type = "toolCall", name = 3 }, "x" } } },
		{ type = "message", message = { role = "assistant", content = { { type = "toolCall", name = "ask", arguments = "no" } }, stopReason = "toolUse" } },
		{ type = "message", message = { role = "assistant", content = { { type = "toolCall", name = "bash", arguments = { command = 5 } } }, stopReason = "toolUse" } },
		{ type = "message", message = { role = "toolResult", toolName = "todo" } },
		{ type = "message", message = { role = "toolResult", toolName = "ask", toolCallId = 4 } },
		{ gap = 5 },
		{ type = "message", timestamp = "yesterday", message = { role = "assistant", content = "plain text", stopReason = "stop" } },
	}
	local ok, result = pcall(Transcript.parse, 32, odd, nil, 100)
	check("malformed: entries of the wrong shape do not raise", ok, tostring(result))
	check("malformed: the last odd entry still ended a turn, its time is the fold's", ok and (result :: any).turn ~= nil and (result :: any).turn_at == 100, show(result))
	check("malformed: a message that is a plain string reads as text", Transcript.final_text(32) == "plain text")
end

-- parse: a to-do result followed by more than 4 MiB of other output ----------

do
	local todo_line = lines_of(todo_basic)[4]
	local update_line = lines_of(todo_basic)[10]
	local filler = '{"type":"message","id":"f1","timestamp":"2026-10-29T10:05:00.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"fc","name":"bash","arguments":{"command":"echo '
		.. string.rep("x", 900)
		.. '"}}],"stopReason":"toolUse"}}'
	local first = C.TIME.progress_first_bytes
	local blob = todo_line .. "\n" .. string.rep(filler .. "\n", math.floor(first / (#filler + 1)) + 50)
	check("4 MiB: the generated file is over the first-read cap", #blob > first, tostring(#blob))

	-- The window the reader prints for it: the last `first` bytes from a line
	-- start, and no more than the output cap of candidates.
	local window = string.sub(blob, #blob - first + 1)
	window = string.sub(window, (string.find(window, "\n", 1, true) :: number) + 1)
	check("4 MiB: the window holds none of the to-do result", string.find(window, '"toolName":"todo"', 1, true) == nil)
	local printed = string.sub(window, #window - C.TIME.progress_out_bytes + 1)
	printed = string.sub(printed, (string.find(printed, "\n", 1, true) :: number) + 1)

	local header = string.format("@@ %d 1:2 %d 1 1\n", #blob, #blob)
	local read_lines, state, restart = Transcript.advance(header .. printed, #blob, Transcript.start("/tmp/big.jsonl"))
	check("4 MiB: the first read has a gap entry first and is a restart", read_lines[1] == '{"gap":"read"}' and restart == true and state.offset == #blob, show(state))
	local entries = decode(read_lines)
	local facts = Transcript.parse(41, entries, nil, 1000)
	check("4 MiB: no todo result in the window: progress is unavailable", facts.progress ~= nil and facts.progress.unavailable == true and facts.progress.total == 0, show(facts.progress))
	check("4 MiB: the list is gone too", Transcript.tasks(41) == nil)

	-- A read that jumped ahead on a known file (restart false) must not keep the
	-- progress from before the gap.
	local before = Transcript.parse(42, decode(lines_of(todo_basic), 1, 10), nil, 500)
	check("4 MiB: setup, progress known before the gap", before.progress ~= nil and before.progress.done == 2)
	local clamped_lines, _, clamped_restart = Transcript.advance(string.format("@@ %d 1:2 %d 0 1\n", #blob, #blob) .. printed, #blob, { path = "/tmp/big.jsonl", offset = 100, id = "1:2", size = 100 })
	check("4 MiB: a clamped read is not a restart", clamped_restart == false)
	local after = Transcript.parse(42, decode(clamped_lines), before, 1000)
	check("4 MiB: progress is unavailable, not the stale 2 of 4", after.progress ~= nil and after.progress.unavailable == true and after.progress.done == 0 and after.progress.current == nil, show(after.progress))

	-- A todo result after the gap is real again.
	local mended = Transcript.parse(42, decode({ '{"gap":"read"}', update_line, filler }), before, 1001)
	check("4 MiB: a to-do result after the gap gives progress again", mended.progress ~= nil and mended.progress.unavailable == nil and mended.progress.done == 2 and mended.progress.total == 4, show(mended.progress))

	-- The reader keeps the last to-do result of a cut read in front: the gap
	-- comes first, so the kept result still counts.
	local kept_lines = Transcript.advance(header .. todo_line .. "\n" .. printed, #blob, Transcript.start("/tmp/big.jsonl"))
	local kept = Transcript.parse(43, decode(kept_lines), nil, 1002)
	check("4 MiB: a todo result kept in front of a cut read counts", kept.progress ~= nil and kept.progress.unavailable == nil
		and kept.progress.total == 4 and kept.progress.done == 0, show(kept.progress))
end

-- parse: messages ---------------------------------------------------------------

do
	local pane = 5051
	local header = "[simul_message id: h_1; from: 4; title: ✓ Peer 世界; reply: yes; re: h-0]"
	local env = Transcript.envelope(header .. "\nDo the work")
	check("envelope keeps readable title and correlation", env ~= nil and env.id == "h_1" and env.from_pane == 4
		and env.from_title == "✓ Peer 世界" and env.expects_reply and env.reply_to == "h-0")
	local notify = Transcript.envelope("[simul_message id: notice; from: 5; title: ; reply: no; re: -]")
	check("the old Simul envelope is no longer routing metadata", Transcript.envelope("[handoff id: old; from: 5; title: ; reply: no; re: -]") == nil)
	check("envelope accepts empty title and notification", notify ~= nil and notify.from_title == "" and not notify.expects_reply and notify.reply_to == nil)
	local huge = Transcript.envelope("[simul_message id: huge; from: 4; title: " .. string.rep("界", 100000) .. "; reply: no; re: -]\nTask")
	check("envelope clips parsed titles to 200 characters", huge ~= nil and utf8.len(huge.from_title) == 200
		and string.sub(huge.from_title, -3) == "…")
	for _, text in {
		"prefix\n" .. header, " " .. header,
		(string.gsub(header, "from: 4", "from: 0")),
		(string.gsub(header, "id: h_1", "id: " .. string.rep("a", 65))),
		(string.gsub(header, "reply: yes", "reply: true")),
		(string.gsub(header, "Peer", "Peer;")),
		(string.gsub(header, "Peer", "Peer]")),
		(string.gsub(header, "Peer", "Peer\r")),
		(string.gsub(header, "Peer", "Peer\n")),
	} do
		check("malformed envelope rejects", Transcript.envelope(text) == nil)
	end
	local function entry(message)
		return { type = "message", message = message }
	end
	local function call(id, name, args)
		return entry({ role = "assistant", stopReason = "toolUse",
			content = { { type = "toolCall", id = id, name = name, arguments = args } } })
	end
	local function result(id, failed, details)
		return entry({ role = "toolResult", toolName = "simul_message", toolCallId = id, isError = failed, details = details })
	end
	local facts = Transcript.parse(pane, { entry({ role = "user", content = header .. "\nDo the work" }),
		call("send", "simul_message", { to = "7", text = "Work", expects_reply = true, reply_to = "h_1" }) }, nil, 100)
	check("prompt projects envelope without legacy prefix", facts.prompt_env ~= nil and facts.prompt_env.id == "h_1" and facts.prompt_from == nil)
	check("message call alone creates no edge", facts.handoffs == nil)
	Transcript.adopt_feed(pane, { pid = 1, bound_at = 1, rev = 1,
		turn = { working = true, started_at = 100 }, tools = {}, subagents = {} }, true)
	local success = result("send", false, { id = "h_2", to = 7, expects_reply = true, reply_to = "h_1", future = {} })
	facts = Transcript.parse(pane, { success }, facts, 105)
	check("successful result preserves metadata across memo adoption", facts.handoffs ~= nil and #facts.handoffs == 1
		and facts.handoffs[1].id == "h_2" and facts.handoffs[1].at == 100
		and facts.handoffs[1].expects_reply == true and facts.handoffs[1].reply_to == "h_1")
	facts = Transcript.parse(pane, { success }, facts, 106)
	check("message id deduplicates result rereads", #facts.handoffs == 1)
	facts = Transcript.parse(pane, { call("bad", "simul_message", { to = "8", text = "Work" }),
		result("bad", true, { id = "h_3", to = 8, expects_reply = false }),
		result("invalid", false, { id = "bad id", to = 8, expects_reply = false }) }, facts, 107)
	check("failed and malformed results add no edges", #facts.handoffs == 1)
	local orphan = Transcript.parse(5052, { result("lost", false, { id = "orphan", to = 9, expects_reply = false }) }, nil, 108)
	check("successful result works when call is outside read", orphan.handoffs ~= nil and orphan.handoffs[1].id == "orphan")
	local old = Transcript.parse(5099, { entry({ role = "toolResult", toolName = "handoff", toolCallId = "old", isError = false,
		details = { id = "old", to = 21, expects_reply = true } }) }, nil, 109)
	check("the old tool result does not record a delivery", old.handoffs == nil)
	local spawned = Transcript.parse(5053, { entry({ role = "toolResult", toolName = "simul_spawn", toolCallId = "sp", isError = false,
		details = { id = "sp_1", to = 21, expects_reply = true, spawn = true, reports_to = "parent" } }) }, nil, 109)
	check("a spawn result is a hand with its reply wish", spawned.handoffs ~= nil and spawned.handoffs[1].id == "sp_1"
		and spawned.handoffs[1].to == 21 and spawned.handoffs[1].expects_reply == true)
	facts = Transcript.parse(pane, { entry({ role = "user", content = "New request" }) }, facts, 110)
	check("new prompt clears envelope and hands", facts.prompt_env == nil and facts.handoffs == nil)
	facts = Transcript.parse(pane, { call("shell", "bash", { command = "tern send 9 'work'" }) }, facts, 111)
	check("a shell call records hand", facts.handoffs ~= nil and facts.handoffs[1].to == 9)
	facts = Transcript.parse(pane, { entry({ role = "toolResult", toolCallId = "shell", isError = true }) }, facts, 112)
	check("failed shell result retracts hand across reads", facts.handoffs == nil)
end

-- The report that the writer sent when a turn ended, from its session entry:
-- a worker whose omp ended still counts as the one that reported.
do
	local Links = require("../lib/links")
	local STAMP = "2026-12-25T12:00:09.000Z"
	local function said(id, reply, re)
		return { type = "message", message = { role = "user", content = "[simul_message id: " .. id .. "; from: 16; title: LEAD; reply: " .. reply .. "; re: " .. re .. "]\nGo" } }
	end
	local function told(data)
		return { type = "custom", customType = "simul-answered", data = data, timestamp = STAMP }
	end
	local function turn(id, reply, re, task, question)
		return { env = { id = id, from_pane = 16, from_title = "LEAD", expects_reply = reply, reply_to = re }, started_at = 50, task = task, re_question = question }
	end
	local lineage = { parent_session = "lead", parent_pane = 16, reports_to = "parent", spawn_id = "s", at = 1 }
	local n = 5400
	local function read(entries, prev)
		n += 1
		local facts = Transcript.parse(n, entries, prev, 100)
		facts.lineage = lineage
		local hand = Links.answered_lead(facts)
		return if hand ~= nil then hand.id else nil, facts
	end
	for _, case in {
		{ "an older entry answers the prompt's request", { said("t1", "yes", "-"), told({ id = "r1", reply_to = "t1" }) }, "r1" },
		{ "an older entry tells the request that an answered question was about", { said("a1", "no", "q1"), told({ id = "r1", reply_to = "t0" }) }, "r1" },
		{ "an older entry with no request leaves it unknown", { said("a1", "no", "q1"), told({ id = "r1" }) }, nil },
		{ "an older second report keeps the request", { said("a1", "no", "q1"), told({ id = "r1", reply_to = "t0" }), told({ id = "r2" }) }, "r1" },
		{ "an entry gives the turn's request", { said("a1", "no", "q1"), told({ id = "r1", to = 16, reply_to = "t0", turn = turn("a1", false, "q1", "t0", true) }) }, "r1" },
		{ "a report on a later request of the turn counts", { said("t1", "yes", "-"), told({ id = "r1", to = 16, reply_to = "t2", turn = turn("t1", true, nil, "t2") }) }, "r1" },
		{ "also when an older writer kept the first request", { said("t1", "yes", "-"), told({ id = "r1", to = 16, reply_to = "t2", turn = turn("t1", true, nil, "t1") }) }, "r1" },
		{ "a follow-up to a report asks nothing", { said("a1", "no", "r0"), told({ id = "r1", to = 16, turn = turn("a1", false, "r0", nil, false) }) }, "r1" },
		{ "the lead's answer with no known request stays unknown", { said("a1", "no", "q1"), told({ id = "r1", to = 16, turn = turn("a1", false, "q1", nil, true) }) }, nil },
		{ "a prompt out of reach comes from the entry", { told({ id = "r1", to = 16, reply_to = "t1", turn = turn("t1", true, nil, "t1") }) }, "r1" },
		{ "an older entry with no prompt in reach says nothing", { told({ id = "r1", reply_to = "t1" }) }, nil },
		{ "an entry of the turn before is not this turn's", { said("t2", "yes", "-"), told({ id = "r1", to = 16, reply_to = "t1", turn = turn("t1", true, nil, "t1") }) }, nil },
		{ "nor one after your own prompt", { { type = "message", message = { role = "user", content = "Mine" } }, told({ id = "r1", to = 16, reply_to = "t1", turn = turn("t1", true, nil, "t1") }) }, nil },
		{ "nor one after /clear", { { type = "reset_boundary" }, told({ id = "r1", to = 16, reply_to = "t1", turn = turn("t1", true, nil, "t1") }) }, nil },
		{ "a native message that woke omp since ends it", { said("t1", "yes", "-"), { type = "message", message = { role = "assistant", stopReason = "stop", content = "Done." } },
			told({ id = "r1", to = 16, reply_to = "t1", turn = turn("t1", true, nil, "t1") }), { type = "custom_message", customType = "irc:incoming", details = { id = "irc1" } },
			{ type = "message", message = { role = "assistant", stopReason = "stop", content = "Which key may I use?" } } }, nil },
		{ "also when the entry comes after it", { said("t1", "yes", "-"), { type = "message", message = { role = "assistant", stopReason = "stop", content = "Done." } },
			{ type = "custom_message", customType = "irc:incoming", details = { id = "irc1" } }, told({ id = "r1", to = 16, reply_to = "t1", turn = turn("t1", true, nil, "t1") }),
			{ type = "message", message = { role = "assistant", stopReason = "stop", content = "Which key may I use?" } } }, nil },
		{ "but the next request's report counts", { said("t1", "yes", "-"), { type = "message", message = { role = "assistant", stopReason = "stop", content = "Done." } },
			{ type = "custom_message", customType = "irc:incoming", details = { id = "irc1" } }, said("t2", "yes", "-"),
			{ type = "message", message = { role = "assistant", stopReason = "stop", content = "Done." } }, told({ id = "r2", to = 16, reply_to = "t2", turn = turn("t2", true, nil, "t2") }) }, "r2" },
		{ "a native message in a turn whose prompt is out of reach does not", { { type = "custom_message", customType = "irc:incoming", details = { id = "irc1" } },
			{ type = "message", message = { role = "assistant", stopReason = "stop", content = "Done." } }, told({ id = "r1", to = 16, reply_to = "t1", turn = turn("t1", true, nil, "t1") }) }, "r1" },
		{ "a native message in the working turn does not", { said("t1", "yes", "-"), { type = "custom_message", customType = "irc:incoming", details = { id = "irc1" } },
			{ type = "message", message = { role = "assistant", stopReason = "stop", content = "Done." } }, told({ id = "r1", to = 16, reply_to = "t1", turn = turn("t1", true, nil, "t1") }) }, "r1" },
		{ "a later prompt ends it", { said("t1", "yes", "-"), told({ id = "r1", reply_to = "t1" }), said("t2", "yes", "-") }, nil },
		{ "a malformed entry says nothing", { said("t1", "yes", "-"), told({ id = "bad id", reply_to = "t1" }), told("x"), told({ id = "r1", to = -1, reply_to = "t1" }), told({ id = "r1", turn = {} }) }, nil },
	} do
		local got = read(case[2])
		check("report entry: " .. case[1], got == case[3], tostring(got))
	end
	local done = { type = "message", message = { role = "assistant", stopReason = "stop", content = "Done." } }
	local report = told({ id = "r1", to = 16, reply_to = "t1", turn = turn("t1", true, nil, "t1") })
	for _, from in { "Reviewer", "412", "412/Helper-2" } do
		local notice = { type = "custom_message", customType = "irc:incoming", details = { id = "n1", from = from } }
		local before = read({ said("t1", "yes", "-"), done, report, notice })
		local after = read({ said("t1", "yes", "-"), done, notice, report })
		local expected = if from == "Reviewer" then "r1" else nil
		check("report entry: sender " .. from .. " after the report", before == expected, tostring(before))
		check("report entry: sender " .. from .. " before the report", after == expected, tostring(after))
	end
	local peer = { type = "message", message = { role = "custom", customType = "irc:incoming", details = { id = "n2", from = "412" } } }
	check("report entry: a peer in a custom-role message also wakes omp", read({ said("t1", "yes", "-"), done, peer, report }) == nil)
	check("report entry: a gap forgets the wake before it", read({ said("t1", "yes", "-"), done, peer, { gap = "read" }, report }) == "r1")
	local _, facts = read({ said("t1", "yes", "-"), told({ id = "r1", reply_to = "t1" }) })
	check("report entry: its hand", #facts.handoffs == 1 and facts.handoffs[1].to == 16 and facts.handoffs[1].at == 1798200009 and facts.handoffs[1].expects_reply == false)
	facts = Transcript.parse(n, { told({ id = "r1", reply_to = "t1" }) }, facts, 101)
	check("report entry: read twice, it is one hand", #facts.handoffs == 1)
end

-- A worker hibernates while its lead still works. Run the placement that
-- consumes the read, first with the report queued, then after the lead took it.
do
	local Links = require("../lib/links")
	local env = { id = "build", from_pane = 16, from_title = "Lead", expects_reply = true }
	local prompt = { type = "message", id = "p", message = { role = "user", attribution = "agent", timestamp = 50000,
		content = "[simul_message id: build; from: 16; title: Lead; reply: yes; re: -]\nBuild." } }
	local function reply(id, text, at)
		return { type = "message", id = id, message = { role = "assistant", content = text, timestamp = at * 1000, stopReason = "stop" } }
	end
	local first = reply("one", "Built.", 55)
	local turn = { env = env, started_at = 50, task = "build" }
	local report = { type = "custom", customType = "simul-answered", timestamp = 56000,
		data = { id = "done", to = 16, reply_to = "build", turn = turn } }
	local hand = { id = "done", to = 16, at = 56, reply_to = "build", expects_reply = false }
	local function place(facts, saved, took, lead_start)
		local pane = facts.pane or 18
		local worker = { pane = pane, state = "idle", lane = "needs", omp_session = facts.omp_session or "worker",
			turn_started = facts.turn_started, turn_id = Links.turn_id(facts), prompt_env = facts.prompt_env, task = facts.task,
			hands = facts.handoffs, from_read = facts.feed == nil, start_irc = facts.start_irc }
		local lead = { pane = 16, state = "working", lane = "working", omp_session = "lead", turn_started = lead_start or 40,
			steers = if took then { { id = "done", from_pane = pane, expects_reply = false, reply_to = "build" } } else nil }
		local agents = { [16] = lead, [pane] = worker }
		local turns = Links.prepare(agents, saved)
		local edges = Links.reconcile(agents, Links.read(saved), 70)
		local lane = Links.place_all(agents, 70, edges)[pane].lane
		return { schema = 1, turns = turns, panes = { [tostring(pane)] = edges } }, lane, worker.reported
	end
	local live = { turn_started = 50, turn = "one", turn_at = 55, prompt_env = env, task = "build", handoffs = { hand }, feed = {} }
	local queued = place(live)
	local taken = place(live, queued, true)
	local function notice(from)
		return { type = "custom_message", customType = "irc:incoming", details = { id = "note", from = from } }
	end
	for i, entries in {
		{ prompt, first, report, notice("Reviewer") },
		{ prompt, first, notice("Build.Test"), reply("two", "Checked.", 55.5), report },
	} do
		local facts = Transcript.parse(5500 + i, entries, nil, 60)
		local before = table.clone(live)
		before.turn, before.turn_at = facts.turn, facts.turn_at
		local pending = place(before)
		local saved, lane = place(facts, pending)
		check("a local report keeps the worker idle while its lead is busy " .. i, lane == "idle" and #Links.read(saved) == 1)
		local later, read, id = place(facts, saved, true)
		check("the lead can take the report after hibernation " .. i, read == "idle" and id == "done" and #Links.read(later) == 0)
		check("the worker stays idle after the lead moves on " .. i, select(2, place(facts, later, false, 65)) == "idle")
	end
	for i, from in { "412", "412/Helper-2", "", "not/a/sender", string.rep("x", 65), 412, false } do
		local pane = 5510 + i
		local prior = Transcript.parse(pane, { prompt, first, report }, nil, 57)
		local woke = Transcript.parse(pane, { notice(from or nil) }, prior, 58)
		local facts = Transcript.parse(pane, { reply("question", "Which release?", 59) }, woke, 60)
		local saved, lane = place(facts, queued)
		local _, later, id = place(facts, saved, true)
		check("a queued report cannot hide a later question from " .. tostring(from), lane == "needs" and later == "needs" and id == nil)
		check("nor can a taken report from the earlier turn " .. i, select(2, place(facts, taken)) == "needs")
	end
	local explicit = { type = "message", message = { role = "toolResult", toolName = "simul_message", toolCallId = "c",
		timestamp = 54000, details = { id = "done", to = 16, expects_reply = false, reply_to = "build", delivered = true } } }
	local question = reply("question", "Which release?", 59)
	local facts = Transcript.parse(5520, { prompt, explicit, first, notice("412"), question }, nil, 60)
	facts.lineage = { parent_session = "lead", parent_pane = 16, reports_to = "parent", spawn_id = "sp", at = 1 }
	check("an explicit receipt cannot skip the new question", Links.answered_lead(facts) == nil and select(2, place(facts, taken)) == "needs")
	-- The live writer named this native opener. Its replay after a restart
	-- folds that reply back into the earlier assignment without an opener.
	local native = place({ turn_started = 58, turn = "question", turn_at = 59, feed = {},
		start_irc = { id = "note", from = "412" } }, queued)
	local moved = Links.move(native, { [18] = 19 })
	local replay = { pane = 19, turn_started = 50, prompt_env = env, task = "build", turn = "question", turn_at = 59, feed = {} }
	check("the same native reply stays visible after a move and replay", select(2, place(replay, moved)) == "needs")
	local other = { omp_session = "another", turn_started = 50, turn = "question", turn_at = 59, feed = {} }
	check("another session with the same clock does not inherit a taken report", select(2, place(other, taken)) == "needs")
	-- The turn answered a later steer. Its last reply is still in reach,
	-- but the read can miss the report or take an aside for its prompt.
	local steered = table.clone(live)
	steered.task, steered.handoffs = "next", { { id = "done", to = 16, at = 56, reply_to = "next", expects_reply = false } }
	local waiting = place(steered)
	local aside = { type = "message", message = { role = "user", attribution = "agent", timestamp = 50200,
		content = "[simul_message id: note; from: 17; title: Peer; reply: no; re: -]\nNote." } }
	for i, opening in { prompt, aside } do
		local short = Transcript.parse(5521 + i, { opening, first }, nil, 60)
		check("the same reply keeps the request it answered after a short read " .. i, select(2, place(short, waiting)) == "idle")
	end
	local invalid = Transcript.parse(5521, { { gap = "read" },
		{ type = "custom", customType = "simul-answered", data = { id = "bad id", turn = turn } }, question }, nil, 60)
	check("an invalid report cannot restore a missing prompt", invalid.prompt_env == nil and invalid.turn_started == nil)
	local old = Transcript.parse(5524, { prompt, first, notice("412") }, nil, 56)
	local resumed = Transcript.parse(5524, { { gap = "read" }, reply("last", "Done.", 65),
		{ type = "custom", customType = "simul-answered", timestamp = 66000,
			data = { id = "later", to = 16, reply_to = "new", turn = { started_at = 60,
				env = { id = "new", from_pane = 16, from_title = "Lead", expects_reply = true } } } } }, old, 67)
	resumed.lineage = facts.lineage
	local recovered = Links.answered_lead(resumed)
	check("a skipped prompt forgets the previous wake across reads", resumed.turn_started == 60 and recovered ~= nil and recovered.id == "later")
end

-- A Simul request arrived after an IRC wake, before the first model reply.
-- Replay sees the request as the prompt. The sender's hand arrives later still.
do
	local Links = require("../lib/links")
	local request = { id = "check", from_pane = 16, from_title = "Lead", expects_reply = true }
	local replay = Transcript.parse(5525, {
		{ type = "custom_message", customType = "irc:incoming", details = { id = "wake", from = "412" } },
		{ type = "message", message = { role = "user", attribution = "agent", timestamp = 51000,
			content = "[simul_message id: check; from: 16; title: Lead; reply: yes; re: -]\nCheck it." } },
		{ type = "message", id = "question", message = { role = "assistant", timestamp = 55000,
			content = "Which release?", stopReason = "stop" } },
	}, nil, 56)
	local function poll(saved, live, sender, hand)
		local worker = { pane = 18, state = "idle", lane = "needs", omp_session = "worker", turn_id = Links.turn_id(replay),
			turn_started = if live then 50 else replay.turn_started,
			start_irc = if live then { id = "wake", from = "412" } else nil,
			steers = if live then { request } else replay.steers, prompt_env = if live then nil else replay.prompt_env }
		local lead = { pane = sender, state = "working", lane = "working", omp_session = "lead", turn_started = 40,
			hands = if hand then { { id = hand, to = 18, at = 51, expects_reply = true } } else nil }
		local agents = { [sender] = lead, [18] = worker }
		local turns = Links.prepare(agents, saved)
		local edges = Links.reconcile(agents, Links.read(saved), 120)
		local placed = Links.place_all(agents, 120, edges)
		return { schema = 1, turns = turns, panes = { [tostring(sender)] = edges } }, edges[1], placed[18]
	end
	local live = poll(nil, true, 16)
	local reread = poll(live, false, 16)
	local _, edge, worker = poll(reread, false, 16, "check")
	check("a late hand finds the request the IRC turn took before its first reply", edge ~= nil and edge.to_turn == 50)
	check("the request was a steer, not a reason to hide the worker's question", worker.lane == "needs" and worker.kind == "unanswered")
	local _, moved = poll(Links.move(reread, { [16] = 17 }), false, 17, "check")
	local _, other = poll(reread, false, 17, "check")
	check("the steer follows a moved sender but not an unrelated pane", moved ~= nil and moved.to_turn == 50
		and other ~= nil and other.to_turn == nil)
end

-- A transcript read keeps a hand's receipt (`delivered`): the lead's turn
-- took it, so the report counts while the feed is away.
do
	local kept = Transcript.parse(5071, { { type = "message", message = { role = "toolResult", toolName = "simul_message", toolCallId = "r2",
		isError = false, details = { id = "r2", to = 4, expects_reply = false, reply_to = "t1", delivered = true } } } }, nil, 1001)
	check("a hand keeps the receipt that the receiver took it", kept.handoffs ~= nil and kept.handoffs[1].delivered == true)
end

-- Another agent's message that omp took as a steer belongs to the running
-- turn (omp/FEED.md §4.3): before, it began a turn whose sender was that
-- agent. A steer you type still starts a turn.
do
	local pane = 5054
	local function entry(message)
		return { type = "message", message = message }
	end
	local facts = Transcript.parse(pane, {
		entry({ role = "user", content = "You prompted this", timestamp = 1000000 }),
		entry({ role = "toolResult", toolName = "simul_message", toolCallId = "h", isError = false, details = { id = "out_1", to = 7, expects_reply = true } }),
		entry({ role = "user", content = "[simul_message id: st_1; from: 4; title: Lead; reply: yes; re: -]\nCheck this", steering = true, timestamp = 1006000 }),
		entry({ role = "assistant", stopReason = "stop", content = { { type = "text", text = "Done" } }, timestamp = 1009000 }),
	}, nil, 1010)
	check("an agent's steer keeps the turn's start, sender and hands", facts.turn_started == 1000 and facts.prompt_env == nil
		and facts.handoffs ~= nil and #facts.handoffs == 1 and facts.handoffs[1].id == "out_1")
	check("an agent's steer counts as delivered", facts.steers ~= nil and #facts.steers == 1
		and facts.steers[1].id == "st_1" and facts.steers[1].from_pane == 4 and facts.steers[1].expects_reply == true)
	local typed = Transcript.parse(pane, { entry({ role = "user", content = "also this", steering = true, timestamp = 1011000 }) }, facts, 1011)
	check("a steer you type starts a turn", typed.turn_started == 1011 and typed.steers == nil and typed.handoffs == nil)
	-- omp goes on after a steer that came after a complete reply: an empty
	-- abort then ends the turn, as it ended the steer's own turn before.
	local aborted = Transcript.parse(5055, {
		entry({ role = "user", content = "You prompted this", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "stop", content = { { type = "text", text = "Done" } }, timestamp = 1009000 }),
		entry({ role = "user", content = "[simul_message id: st_2; from: 4; title: Lead; reply: no; re: -]\nStop", steering = true, timestamp = 1012000 }),
		entry({ role = "assistant", stopReason = "aborted", content = {}, timestamp = 1013000 }),
	}, nil, 1013)
	check("an abort after a steer that followed a complete reply ends the turn", aborted.turn_at == 1013 and aborted.turn_started == 1000)
	local function stop_of(message: { [string]: any }): string?
		return Transcript.parse(5957, {
			entry({ role = "user", content = "Go", timestamp = 1000000 }),
			entry({ role = "assistant", stopReason = "toolUse", content = { { type = "toolCall", id = "c1", name = "read", arguments = {} } }, timestamp = 1001000 }),
			entry(message),
		}, nil, 1003).stop
	end
	local USER_STOP = "Interrupted by user"
	check("stop: an abort you made mid-work is carried", stop_of({ role = "assistant", stopReason = "aborted", errorMessage = USER_STOP, content = {}, timestamp = 1002000 }) == "aborted")
	check("stop: omp's resume notice is no interruption", stop_of({ role = "assistant", stopReason = "aborted", errorMessage = "Previous OMP process exited before completing the turn.", content = {}, timestamp = 1002000 }) == nil)
	check("stop: omp's own abort (a rule, a failed edit preview) is no interruption", stop_of({ role = "assistant", stopReason = "aborted", errorMessage = "Streaming edit preview failed", content = {}, timestamp = 1002000 }) == nil)
	local esc = Transcript.parse(5957, {
		entry({ role = "user", content = "Go", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "toolUse", content = { { type = "toolCall", id = "c1", name = "read", arguments = {} } }, timestamp = 1001000 }),
		entry({ role = "assistant", stopReason = "aborted", errorMessage = USER_STOP, content = {}, timestamp = 1002000 }),
	}, nil, 1003)
	local cut = Transcript.parse(5957, { { gap = "user" } }, esc, 1004)
	check("stop: a prompt the reader cut clears the abort", esc.stop == "aborted" and cut.stop == nil and cut.turn == esc.turn, tostring(cut.stop))
	local esc3 = Transcript.parse(5960, {
		entry({ role = "user", content = "Go", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "aborted", errorMessage = USER_STOP, content = {}, timestamp = 1002000 }),
	}, nil, 1003)
	local long = Transcript.parse(5960, { { gap = "line" } }, esc3, 1004)
	check("stop: an entry the reader cut (maybe a later reply) clears the abort", esc3.stop == "aborted" and long.stop == nil, tostring(long.stop))
	local esc2 = Transcript.parse(5959, {
		entry({ role = "user", content = "Go", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "aborted", errorMessage = USER_STOP, content = { { type = "text", text = "Half" } }, timestamp = 1002000 }),
	}, nil, 1003)
	local next_turn = Transcript.parse(5959, { entry({ role = "user", content = "Next", timestamp = 1004000 }) }, esc2, 1005)
	check("stop: a prompt clears the ended turn's abort", esc2.stop == "aborted" and next_turn.stop == nil, tostring(next_turn.stop))
	check("stop: a turn that finished gives no stop", stop_of({ role = "assistant", stopReason = "stop", content = { { type = "text", text = "Hi" } }, timestamp = 1002000 }) == nil)
	check("stop: an unknown stopReason never goes out", stop_of({ role = "assistant", stopReason = string.rep("x", 600), content = { { type = "text", text = "Hi" } }, timestamp = 1002000 }) == nil)
	-- A failed turn (user, 2026-12-10: "this session stopped with an error,
	-- but the card doesnt show the error text"): its stop and omp's words.
	local failed = Transcript.parse(5961, {
		entry({ role = "user", content = "Go", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "error", errorMessage = '529 {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}', content = {}, timestamp = 1002000 }),
	}, nil, 1003)
	check("error: a failed turn carries its stop and its words", failed.stop == "error" and failed.error == "529: Overloaded" and failed.turn_at == 1002, tostring(failed.error))
	local wordless = Transcript.parse(5962, {
		entry({ role = "user", content = "Go", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "error", content = {}, timestamp = 1002000 }),
	}, nil, 1003)
	check("error: a failure without words still carries its stop", wordless.stop == "error" and wordless.error == nil)
	local again = Transcript.parse(5961, { entry({ role = "user", content = "retry", timestamp = 1004000 }) }, failed, 1005)
	check("error: a prompt clears the failure", again.stop == nil and again.error == nil)
	-- The reader's stand-in for a refusal (omp keeps only a `provider_refusal`
	-- entry; tests/reader.test.sh), then the calls omp never ran.
	local refused = Transcript.parse(5963, {
		entry({ role = "user", content = "Go", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "toolUse", content = { { type = "toolCall", id = "c1", name = "read", arguments = {} } }, timestamp = 1001000 }),
		entry({ role = "toolResult", toolCallId = "c1", timestamp = 1001500 }),
		{ type = "message", id = "25fef63c", timestamp = "1970-01-01T00:16:42.000Z", message = { role = "assistant", stopReason = "error", content = {}, errorMessage = "Refusal (cyber): Cyber safeguards flagged this message." } },
		entry({ role = "toolResult", toolCallId = "c2", isError = true, timestamp = 1002100 }),
	}, nil, 1003)
	check("error: a refusal ends the turn with its words", refused.stop == "error" and refused.turn == "25fef63c" and refused.turn_at == 1002
		and refused.error == "Refusal (cyber): Cyber safeguards flagged this message.", tostring(refused.error))
	local fallback = Transcript.parse(5963, {
		entry({ role = "assistant", stopReason = "toolUse", content = { { type = "toolCall", id = "c3", name = "read", arguments = {} } }, timestamp = 1004000 }),
		entry({ role = "assistant", stopReason = "stop", content = { { type = "text", text = "Done" } }, timestamp = 1005000 }),
	}, refused, 1006)
	check("error: a turn that goes on to finish (omp's fallback model) drops the failure", fallback.stop == nil and fallback.error == nil)
	-- Simul 0.213.0: a message arrives as an agent's aside (no steering
	-- flag). While the turn works it joins that turn; with no turn working it
	-- starts one. An agent's message without an envelope stays hidden.
	local aside = Transcript.parse(5056, {
		entry({ role = "user", content = "You prompted this", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "toolUse", content = { { type = "toolCall", id = "r", name = "read", arguments = {} } }, timestamp = 1001000 }),
		entry({ role = "toolResult", toolName = "read", toolCallId = "r", isError = false, timestamp = 1002000 }),
		entry({ role = "user", content = "[simul_message id: as_1; from: 4; title: Lead; reply: no; re: -]\n<simul-message from-pane=\"4\" kind=\"message\">\nNote\n\nMore\n</simul-message>", attribution = "agent", timestamp = 1003000 }),
		entry({ role = "assistant", stopReason = "stop", content = { { type = "text", text = "Done" } }, timestamp = 1004000 }),
		entry({ role = "user", content = "omp's own note", attribution = "agent", timestamp = 1005000 }),
	}, nil, 1006)
	check("an agent's aside while the turn works joins it", aside.turn_started == 1000 and aside.steers ~= nil and aside.steers[1].id == "as_1")
	local next_turn = Transcript.parse(5056, {
		entry({ role = "user", content = "[simul_message id: as_2; from: 4; title: Lead; reply: yes; re: -]\n<simul-message from-pane=\"4\" kind=\"request\">\nNote\n\nGo\n</simul-message>", attribution = "agent", timestamp = 1007000 }),
	}, aside, 1007)
	check("an agent's message with no turn working starts one", next_turn.turn_started == 1007 and next_turn.prompt_env ~= nil
		and next_turn.prompt_env.id == "as_2" and next_turn.steers == nil)
	-- After you stop omp, a message only joins its context: no turn starts.
	local function said(id: string, at: number): any
		return entry({ role = "user", content = "[simul_message id: " .. id .. "; from: 4; title: Lead; reply: no; re: -]\n<simul-message from-pane=\"4\" kind=\"message\">\nNote\n\nMore\n</simul-message>", attribution = "agent", timestamp = at })
	end
	local stopped = Transcript.parse(5058, {
		entry({ role = "user", content = "You prompted this", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "aborted", errorMessage = "Interrupted by user", content = { { type = "text", text = "Half" } }, timestamp = 1001000 }),
		entry({ role = "toolResult", toolName = "read", toolCallId = "r", isError = true, timestamp = 1001500 }),
		said("w_1", 1002000),
	}, nil, 1003)
	check("a message to a stopped omp starts no turn", stopped.turn_started == 1000 and stopped.steers == nil and stopped.stop == "aborted")
	local resumed = Transcript.parse(5058, { entry({ role = "user", content = "Go on", timestamp = 1004000 }) }, stopped, 1004)
	check("your next turn takes it", resumed.turn_started == 1004 and resumed.steers ~= nil and resumed.steers[1].id == "w_1")
	local reply = entry({ role = "assistant", stopReason = "stop", content = { { type = "text", text = "On it" } }, timestamp = 1005000 })
	Transcript.forget(5060)
	local long = Transcript.parse(5060, {
		entry({ role = "user", content = "You prompted this", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "aborted", errorMessage = "Interrupted by user", content = { { type = "text", text = "Half" } }, timestamp = 1001000 }),
		said("w_3", 1002000), { gap = "user" }, reply,
	}, nil, 1005)
	check("a prompt too long to read also takes it, and no turn opens for it", long.turn_started == nil and long.prompt_env == nil, tostring(long.turn_started))
	local woke = Transcript.parse(5059, {
		entry({ role = "user", content = "You prompted this", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "aborted", errorMessage = "Interrupted by user", content = { { type = "text", text = "Half" } }, timestamp = 1001000 }),
		said("w_2", 1002000),
		entry({ role = "assistant", stopReason = "stop", content = { { type = "text", text = "On it" } }, timestamp = 1003000 }),
	}, nil, 1005)
	check("a reply with no prompt before it says the message woke omp", woke.turn_started == 1002 and woke.prompt_env ~= nil and woke.prompt_env.id == "w_2" and woke.steers == nil)
	local function after(last: any): any
		return Transcript.parse(5060, {
			entry({ role = "user", content = "You prompted this", timestamp = 1000000 }),
			entry({ role = "assistant", stopReason = "aborted", errorMessage = "Interrupted by user", content = { { type = "text", text = "Half" } }, timestamp = 1001000 }),
			said("w_3", 1002000),
			entry(last),
		}, nil, 1005)
	end
	local cut = after({ role = "assistant", stopReason = "aborted", errorMessage = "Interrupted by user", content = {}, timestamp = 1003000 })
	check("a turn stopped before any text was still woken by the message", cut.turn_started == 1002 and cut.prompt_env ~= nil and cut.prompt_env.id == "w_3")
	local notice = after({ role = "assistant", stopReason = "aborted", errorMessage = "Previous OMP process exited before completing the turn.", content = {}, timestamp = 1003000 })
	check("omp's resume notice answers no message", notice.turn_started == 1000 and notice.steers == nil)
	-- A continue with no prompt goes on with the stopped turn.
	local directive = { role = "developer", content = "Continue.", userInitiated = true, timestamp = 1003000 }
	local went_on = Transcript.parse(5061, {
		entry({ role = "user", content = "You prompted this", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "aborted", errorMessage = "Interrupted by user", content = { { type = "text", text = "Half" } }, timestamp = 1001000 }),
		said("w_4", 1002000),
		entry(directive),
		entry({ role = "assistant", stopReason = "stop", content = { { type = "text", text = "Done" } }, timestamp = 1004000 }),
	}, nil, 1005)
	check("a continue takes what waited into the stopped turn", went_on.turn_started == 1000 and went_on.steers ~= nil and went_on.steers[1].id == "w_4")
	local later = Transcript.parse(5062, {
		entry({ role = "user", content = "You prompted this", timestamp = 1000000 }),
		entry({ role = "assistant", stopReason = "aborted", errorMessage = "Interrupted by user", content = { { type = "text", text = "Half" } }, timestamp = 1001000 }),
		entry(directive),
		entry({ role = "assistant", stopReason = "toolUse", content = { { type = "toolCall", id = "r", name = "read", arguments = {} } }, timestamp = 1004000 }),
		said("w_5", 1005000),
		entry({ role = "assistant", stopReason = "stop", content = { { type = "text", text = "Done" } }, timestamp = 1006000 }),
	}, nil, 1007)
	check("a steer after a continued stop opens no turn", later.turn_started == 1000 and later.steers ~= nil and later.steers[1].id == "w_5")
end

do
	local lines = lines_of(shell_sends)
	local pane = 51
	local f1 = Transcript.parse(pane, decode(lines, 1, 8), nil, at(12, 1, 0))
	check("shell sends: every target of both commands survives", f1.handoffs ~= nil and #f1.handoffs == 3 and f1.handoffs[3].to == 44 and f1.handoffs[3].at == at(12, 0, 30), show(f1.handoffs))
	check("message: the turn ended, and it ended with a message", f1.turn == "h008" and Transcript.finished(pane) == true)
	check("message: the tool is the last call", f1.tool ~= nil and f1.tool.name == "bash")

	local f2 = Transcript.parse(pane, decode(lines, 9, 9), f1, at(12, 10, 0))
	check("shell sends: a new prompt clears this turn's hands", f2.handoffs == nil and f2.prompt_from == "BUILD" and f2.turn_started == at(12, 10, 0), show(f2))
	check("message: a prompt after the turn means it is not finished", Transcript.finished(pane) == false and f2.turn == "h008")

	local f3 = Transcript.parse(pane, decode(lines, 10, 11), f2, at(12, 10, 15))
	check("shell sends: quoted examples add nothing", f3.handoffs == nil)

	local f4 = Transcript.parse(pane, decode(lines, 12, 14), f3, at(12, 11, 0))
	check("shell sends: a full CLI path adds the next turn's target", f4.handoffs ~= nil and #f4.handoffs == 1 and f4.handoffs[1].to == 45 and f4.handoffs[1].at == at(12, 10, 20) and f4.turn == "h014", show(f4.handoffs))

	local f5 = Transcript.parse(pane, {}, f4, at(13, 10, 10))
	check("shell sends: a turn's hands do not expire after an hour", f5.handoffs ~= nil and #f5.handoffs == 1 and f5.handoffs[1].at == at(12, 10, 20), show(f5.handoffs))
	local f6 = Transcript.parse(pane, {}, f5, at(14, 0, 0))
	check("shell sends: the turn keeps its hands until a new prompt", f6.handoffs ~= nil and f6.handoffs[1].to == 45)

	-- Reading the same entries again does not count them twice.
	local again = Transcript.parse(pane, decode(lines, 12, 14), f4, at(12, 11, 30))
	check("shell sends: rereading entries does not duplicate edges", again.handoffs ~= nil and #again.handoffs == 1, show(again.handoffs))

	-- Every message remains, not only an hourly sample.
	local many: { any } = {}
	for i = 1, 70 do
		table.insert(many, {
			type = "message",
			id = "x" .. i,
			message = {
				role = "assistant",
				content = { { type = "toolCall", id = "c" .. i, name = "bash", arguments = { command = "tern send 8 'ping " .. i .. "'" } } },
				stopReason = "toolUse",
				timestamp = (at(15, 0, 0) + i) * 1000,
			},
		})
	end
	local capped = Transcript.parse(52, many, nil, at(15, 5, 0))
	check("shell sends: more than sixty targets stay in turn order", capped.handoffs ~= nil and #capped.handoffs == 70 and capped.handoffs[1].at == at(15, 0, 1) and capped.handoffs[70].at == at(15, 0, 70))
	check("shell sends: millisecond message timestamps convert to seconds", capped.handoffs ~= nil and capped.handoffs[70].to == 8)
end

-- parse: prompt_from -------------------------------------------------------------

do
	local entries = decode(lines_of(prompts))
	local pane = 61
	local facts: any = nil
	local seen: { any } = {}
	for i, entry in entries do
		facts = Transcript.parse(pane, { entry }, facts, at(12, 30, i))
		seen[i] = facts.prompt_from
	end
	check("prompt_from: a prefixed prompt", seen[1] == "PILOT")
	check("prompt_from: the turn ending keeps it", seen[2] == "PILOT")
	check("prompt_from: a synthetic message is no prompt", seen[3] == "PILOT")
	check("prompt_from: a message attributed to an agent is no prompt", seen[4] == "PILOT")
	check("prompt_from: a plain prompt clears it", seen[5] == nil)
	check("prompt_from: leading spaces and a text block", seen[6] == "OPS")
	check("prompt_from: a synthetic message does not start a turn", (function(): boolean
		local one = Transcript.parse(62, { entries[1], entries[2] }, nil, 1)
		local two = Transcript.parse(62, { entries[3] }, one, 2)
		return Transcript.finished(62) == true and two.turn == one.turn
	end)())
end

-- parse: dialogs ------------------------------------------------------------------

do
	local open = Transcript.parse(71, decode(lines_of(ask_open)), nil, at(13, 0, 30))
	check(
		"dialog: an ask call with no result is open, with its question and options",
		open.dialog ~= nil and open.dialog.question == "Which database should the export cache use?" and #open.dialog.options == 3 and open.dialog.options[1] == "SQLite" and open.dialog.options[3] == "In memory",
		show(open.dialog)
	)
	check("dialog: an open ask is not a finished turn", open.turn == nil and Transcript.finished(71) == false)

	local lines = lines_of(ask_answered)
	local pending = Transcript.parse(72, decode(lines, 1, 2), nil, at(13, 10, 30))
	check("dialog: open before the result arrives", pending.dialog ~= nil and #pending.dialog.options == 2)
	local answered = Transcript.parse(72, decode(lines, 3, 3), pending, at(13, 11, 5))
	check("dialog: the tool result closes it", answered.dialog == nil)
	local done = Transcript.parse(72, decode(lines, 4, 4), answered, at(13, 11, 15))
	check("dialog: the turn that follows is finished and has no dialog", done.dialog == nil and done.turn == "r004" and Transcript.final_text(72) == "Using SQLite for the export cache.")
	local whole = Transcript.parse(73, decode(lines), nil, at(13, 12, 0))
	check("dialog: an answered ask read in one go leaves none", whole.dialog == nil and whole.turn == "r004")

	-- A result for another call does not close it; a new prompt does.
	local held = Transcript.parse(78, decode(lines, 1, 2), nil, at(13, 10, 30))
	local other = Transcript.parse(78, decode({
		'{"type":"message","id":"o1","message":{"role":"toolResult","toolCallId":"zzz","toolName":"ask","content":[]}}',
	}), held, 1)
	check("dialog: a result for another call leaves it open", other.dialog ~= nil)
	local typed = Transcript.parse(78, decode({
		'{"type":"message","id":"o2","message":{"role":"user","content":"never mind","attribution":"user"}}',
	}), other, 2)
	check("dialog: a prompt typed instead ends it", typed.dialog == nil)

	-- Limits.
	local options: { any } = {}
	for i = 1, 9 do
		table.insert(options, { label = if i == 1 then string.rep("o", 100) else "option " .. i })
	end
	local long = Transcript.parse(76, {
		{
			type = "message",
			id = "q",
			message = { role = "assistant", content = { { type = "toolCall", id = "k", name = "ask", arguments = { questions = { { question = string.rep("q", 700), options = options } } } } }, stopReason = "toolUse" },
		},
	}, nil, 1)
	check(
		"dialog: the question and the options are cut to the limits",
		long.dialog ~= nil and utf8.len(long.dialog.question) == C.LIMIT.question and #long.dialog.options == C.LIMIT.options and utf8.len(long.dialog.options[1]) == C.LIMIT.option,
		show(long.dialog and { utf8.len(long.dialog.question), #long.dialog.options })
	)
	local bare = Transcript.parse(77, {
		{
			type = "message",
			id = "q",
			message = { role = "assistant", content = { { type = "toolCall", id = "k", name = "ask", arguments = { questions = { { question = "Ready?" } } } } }, stopReason = "toolUse" },
		},
	}, nil, 1)
	check("dialog: a question without options is open with none", bare.dialog ~= nil and bare.dialog.question == "Ready?" and #bare.dialog.options == 0)
	local many = {}
	for n = 1, 11 do many[n] = { label = "opt" .. n } end
	local cut = Transcript.parse(78, {
		{ type = "message", id = "q", message = { role = "assistant", content = { { type = "toolCall", id = "k", name = "ask", arguments = { questions = { { question = "Which?", options = many } } } } }, stopReason = "toolUse" } },
	}, nil, 1)
	check("dialog: the options it leaves out are counted", cut.dialog ~= nil and #cut.dialog.options == 8 and cut.dialog.more == 3, show(cut.dialog and cut.dialog.more))
end

-- parse: turn, turn_at, stop, reason ----------------------------------------------

do
	local lines = lines_of(turns)
	local pane = 81
	local f1 = Transcript.parse(pane, decode(lines, 1, 4), nil, at(14, 2, 0))
	check("turn: the message that ended it, and when it was written", f1.turn == "t004" and f1.turn_at == at(14, 1, 0), show({ f1.turn, f1.turn_at }))
	check("turn: a tool call ending in toolUse is not a turn end", f1.turn ~= "t002")
	f1.reason = { kind = "done", source = "rules" }

	local f2 = Transcript.parse(pane, decode(lines, 5, 6), f1, at(14, 5, 30))
	check("turn: unchanged while the next turn runs; the reason carries over", f2.turn == "t004" and f2.turn_at == at(14, 1, 0) and f2.reason ~= nil and f2.reason.kind == "done", show(f2))
	check("turn: a prompt means the old turn is no longer the current state", Transcript.finished(pane) == false and f2.tool ~= nil and f2.tool.target == "make check")

	local f3 = Transcript.parse(pane, decode(lines, 7, 7), f2, at(14, 6, 5))
	check("turn: an aborted message ends the next turn; the old reason goes", f3.turn == "t007" and f3.turn_at == at(14, 6, 0) and f3.reason == nil, show(f3))
	check("stop: aborted, no final text", Transcript.stop(pane) == "aborted" and Transcript.final_text(pane) == nil and Transcript.finished(pane) == true)
	check("stop: an abort without omp's user label is omp's own: no stop", f3.stop == nil, tostring(f3.stop))

	local fraction = Transcript.parse(82, {
		{ type = "message", id = "z1", timestamp = "2026-10-29T10:00:00.500Z", message = { role = "assistant", content = { { type = "text", text = "hi" } }, stopReason = "stop" } },
	}, nil, 1)
	check("time: an ISO time with milliseconds", fraction.turn_at == at(10, 0, 0) + 0.5, show(fraction.turn_at))
	local ms_only = Transcript.parse(83, {
		{ type = "message", id = "z2", message = { role = "assistant", content = { { type = "text", text = "hi" } }, stopReason = "stop", timestamp = (at(10, 0, 0) + 0.25) * 1000 } },
	}, nil, 1)
	check("time: the message's milliseconds when the entry has no ISO time", ms_only.turn_at == at(10, 0, 0) + 0.25, show(ms_only.turn_at))
	local length = Transcript.parse(84, {
		{ type = "message", id = "z3", message = { role = "assistant", content = { { type = "text", text = "cut off" } }, stopReason = "length" } },
	}, nil, 1)
	check("turn: a length stop ends a turn too", length.turn == "z3" and Transcript.stop(84) == "length")

	-- The final text cap.
	local huge = Transcript.parse(85, {
		{ type = "message", id = "z4", message = { role = "assistant", content = { { type = "text", text = string.rep("w", C.LIMIT.full_text + 500) } }, stopReason = "stop" } },
	}, nil, 1)
	local text = Transcript.final_text(85)
	check("final_text: at most LIMIT.full_text characters", huge.turn == "z4" and text ~= nil and utf8.len(text) == C.LIMIT.full_text)

	-- Forgetting a pane.
	Transcript.forget(pane)
	check("forget: the memory of a pane goes", Transcript.final_text(pane) == nil and Transcript.stop(pane) == nil and Transcript.finished(pane) == false)
end

-- parse: a turn of several replies ----------------------------------------------
-- After a complete reply, a hidden message (a rule check's `ttsr-injection`,
-- an advisor's review or one of omp's reminders) or a stop hook makes omp
-- go on. The turn's last message can then correct or add to the reply.

do
	local function prompt(id: string, text: string): any
		return { type = "message", id = id, message = { role = "user", content = text, attribution = "user" } }
	end
	local function said(id: string, text: string, stop: string?): any
		return { type = "message", id = id, message = { role = "assistant", content = { { type = "text", text = text } }, stopReason = stop or "stop" } }
	end
	local function hidden(kind: string): any
		return { type = "custom_message", customType = kind }
	end
	local function calls(id: string): { any }
		return {
			{ type = "message", id = id, message = { role = "assistant", stopReason = "toolUse", content = { { type = "toolCall", id = id .. "c", name = "read", arguments = { path = "a.ts" } } } } },
			{ type = "message", message = { role = "toolResult", toolCallId = id .. "c", toolName = "read" } },
		}
	end
	local function texts(replies: { C.Reply }?): string
		local out = {}
		for _, reply in replies or {} do
			table.insert(out, reply.text .. "<" .. (if reply.after then table.concat(reply.after, "+") else "first") .. ">")
		end
		return table.concat(out, " | ")
	end
	local reply = "The fix is ready. Tell me if you want it."
	local fix = "One fact was wrong. The rest of my previous reply is still correct."

	local entries = { prompt("p1", "Speed up the reads."), hidden("async-result") }
	for _, entry in calls("w1") do table.insert(entries, entry) end
	table.insert(entries, said("a1", reply))
	entries[#entries].timestamp = "2026-11-22T13:50:00.000Z"
	table.insert(entries, hidden("ttsr-injection"))
	table.insert(entries, said("a2", fix))
	local pane = 91
	local facts = Transcript.parse(pane, entries, nil, 100)
	check("replies: the last message still ends the turn and keys the judge", facts.turn == "a2" and Transcript.final_text(pane) == fix)
	check("replies: the judge reads the reply, then the later one with what made omp write it",
		texts(Transcript.turn_replies(pane)) == reply .. "<first> | " .. fix .. "<ttsr-injection>", texts(Transcript.turn_replies(pane)))
	local earlier, after = Transcript.earlier(pane)
	check("replies: the open card gets the earlier reply and the final one's kinds",
		texts(earlier) == reply .. "<first>" and after ~= nil and after[1] == "ttsr-injection" and #after == 1)
	check("replies: an earlier reply carries when omp wrote it", earlier ~= nil and earlier[1].at == 1795355400, show(earlier))
	check("replies: a hidden message before the first reply is work, not a kind",
		(Transcript.turn_replies(pane) :: { C.Reply })[1].after == nil)

	local split = Transcript.parse(92, { entries[1], entries[2], entries[3], entries[4], entries[5] }, nil, 100)
	Transcript.parse(92, { entries[6], entries[7] }, split, 101)
	check("replies: reading in two steps gives the same turn", texts(Transcript.turn_replies(92)) == texts(Transcript.turn_replies(pane)))

	-- A stop hook leaves no entry; omp's reminders and another agent's
	-- message are kinds too, each once.
	local quiet = Transcript.parse(93, {
		prompt("q1", "Go."), said("q2", "Done. Merge it?"), said("q3", "I have not merged it; I need your go-ahead."),
		{ type = "message", message = { role = "developer", content = "You stopped with 1 incomplete todo item(s)" } },
		{ type = "message", message = { role = "user", content = "[PILOT session] done", attribution = "agent" } },
		{ type = "message", message = { role = "developer", content = "Continue." } },
		said("q4", "All to-dos are closed."),
	}, nil, 100)
	check("replies: two complete replies in a row, no entry between: a continuation with no kind",
		quiet.turn == "q4" and texts(Transcript.turn_replies(93)) == "Done. Merge it?<first> | I have not merged it; I need your go-ahead.<> | All to-dos are closed.<developer+agent>",
		texts(Transcript.turn_replies(93)))

	-- An error or an abort is no reply: the reply before it stays the first,
	-- and what came before the retry counts once.
	Transcript.parse(94, {
		prompt("r1", "Write the notes."), said("r2", reply), hidden("ttsr-injection"),
		said("r3", "Partial", "aborted"), hidden("ttsr-injection"), said("r4", fix),
	}, nil, 100)
	check("replies: an aborted retry in between is no earlier reply", texts(Transcript.turn_replies(94)) == reply .. "<first> | " .. fix .. "<ttsr-injection>", texts(Transcript.turn_replies(94)))
	Transcript.parse(95, { prompt("e1", "Go."), said("e2", reply), hidden("advisor"), said("e3", "Provider error", "error") }, nil, 100)
	local _, error_after = Transcript.earlier(95)
	check("replies: a turn that ended in an error keeps its reply for the open card, with no kinds of its own",
		texts((Transcript.earlier(95))) == reply .. "<first>" and error_after == nil and Transcript.stop(95) == "error")

	-- A new prompt starts again; past LIMIT.replies the first stays.
	Transcript.parse(pane, { prompt("p2", "Next."), said("b1", "Only one reply.") }, facts, 102)
	check("replies: a new prompt drops the old turn's replies", texts(Transcript.turn_replies(pane)) == "Only one reply.<first>" and (Transcript.earlier(pane)) == nil)
	local long = { prompt("m0", "Go.") }
	for i = 1, C.LIMIT.replies + 3 do
		table.insert(long, said("m" .. i, "R" .. i))
		table.insert(long, hidden("advisor"))
	end
	table.insert(long, said("mz", "Last"))
	Transcript.parse(96, long, nil, 100)
	local kept = Transcript.earlier(96) :: { C.Reply }
	check("replies: the first earlier reply and the newest after it stay",
		#kept == C.LIMIT.replies and kept[1].text == "R1" and kept[#kept].text == "R" .. (C.LIMIT.replies + 3) and kept[2].text == "R5", texts(kept))

	-- A read that cannot see the turn's start knows no earlier reply.
	local seen = Transcript.parse(97, { prompt("g1", "Go."), said("g2", reply), hidden("advisor") }, nil, 100)
	local gapped = Transcript.parse(97, { { gap = "read" }, said("g3", fix) }, seen, 101)
	check("replies: after a read gap the next reply is the first known", gapped.turn == "g3" and texts(Transcript.turn_replies(97)) == fix .. "<first>")
end

-- parse: omp's notice when it resumes a session -----------------------------------------

do
	-- A turn ends, omp compacts the idle session and adds a reminder, then
	-- every omp exits. On resume, omp writes an empty aborted message with the
	-- notice in `errorMessage`.
	local ended = {
		{ type = "message", id = "r1", timestamp = "2026-10-29T03:45:00.000Z", message = { role = "user", content = "Review the three branches.", attribution = "user" } },
		{
			type = "message",
			id = "r2",
			timestamp = "2026-10-29T03:45:40.000Z",
			message = { role = "assistant", content = { { type = "thinking", thinking = "..." }, { type = "text", text = "I reviewed the three branches. Merge the first?" } }, stopReason = "stop" },
		},
		{ type = "compaction", id = "r3", timestamp = "2026-10-29T04:38:07.000Z" },
		{ type = "message", id = "r4", timestamp = "2026-10-29T04:38:07.100Z", message = { role = "custom", content = "<system-reminder>eval state</system-reminder>" } },
		{ type = "custom", id = "r5", customType = "session_exit", timestamp = "2026-10-30T06:25:45.000Z" },
	}
	local notice = {
		type = "message",
		id = "r6",
		timestamp = "2026-10-30T06:25:47.000Z",
		message = { role = "assistant", content = {}, stopReason = "aborted", errorMessage = "Previous OMP process exited before completing the turn." },
	}
	local after = { type = "custom_message", id = "r7", customType = "eval-state-context", timestamp = "2026-10-30T06:25:49.000Z" }

	local pane = 86
	local f1 = Transcript.parse(pane, ended, nil, at(5, 0, 0))
	check("text: the facts carry the turn's text", f1.turn == "r2" and f1.text == "I reviewed the three branches. Merge the first?", show(f1))
	f1.reason = { kind = "asks", source = "classifier", need = "Merge the first?" }
	local f2 = Transcript.parse(pane, { notice, after }, f1, at(30, 26, 0))
	check("resume: the notice after an ended turn is not a turn; the reason stays", f2.turn == "r2" and f2.turn_at == at(3, 45, 40) and f2.reason ~= nil and f2.reason.kind == "asks", show(f2))
	check(
		"resume: the turn keeps its text, its stop and its end",
		f2.text == "I reviewed the three branches. Merge the first?" and Transcript.final_text(pane) == f2.text and Transcript.stop(pane) == "stop" and Transcript.finished(pane) == true
	)
	local all = table.clone(ended)
	table.insert(all, notice)
	table.insert(all, after)
	check("resume: read in one go, the same turn", Transcript.parse(87, all, nil, at(30, 26, 0)).turn == "r2")

	-- omp went on by itself (a tool call with no prompt) and the exit cut that
	-- turn: the notice ends it.
	local going = table.clone(ended)
	table.insert(going, {
		type = "message",
		id = "r8",
		timestamp = "2026-10-29T04:38:10.000Z",
		message = { role = "assistant", content = { { type = "toolCall", id = "k", name = "bash", arguments = { command = "make check" } } }, stopReason = "toolUse" },
	})
	table.insert(going, notice)
	local cut = Transcript.parse(88, going, nil, at(30, 26, 0))
	check("resume: after a tool call with no prompt, the notice ends the cut turn", cut.turn == "r6" and cut.text == nil and Transcript.stop(88) == "aborted" and Transcript.finished(88) == true, show(cut))

	-- After a resume omp runs a pending `ask` again; you cancel it, and omp
	-- writes an empty abort. That abort is a real turn end.
	local rerun = Transcript.parse(90, {
		{ type = "message", id = "s1", message = { role = "user", content = "Fill in the form.", attribution = "user" } },
		{ type = "message", id = "s2", message = { role = "assistant", content = { { type = "toolCall", id = "q", name = "ask", arguments = { questions = { { question = "Sign in now?" } } } } }, stopReason = "toolUse" } },
		{ type = "message", id = "s3", message = { role = "assistant", content = {}, stopReason = "aborted", errorMessage = "Previous OMP process exited before completing the turn." } },
		{ type = "message", id = "s4", message = { role = "toolResult", toolCallId = "q", toolName = "ask", content = { { type = "text", text = "Ask tool was cancelled by the user" } } } },
		{ type = "message", id = "s5", message = { role = "assistant", content = {}, stopReason = "aborted", errorMessage = "Request was aborted" } },
	}, nil, at(30, 26, 0))
	check("resume: an abort after a re-run tool's result ends a turn", rerun.turn == "s5" and Transcript.stop(90) == "aborted", show(rerun))

	-- A gap drops the text with the turn.
	local gapped = Transcript.parse(pane, { { gap = "read" } }, f2, at(30, 27, 0))
	check("text: a gap drops it with the turn", gapped.turn == nil and gapped.text == nil)

	-- The text is cut at LIMIT.text.
	local long = Transcript.parse(89, {
		{ type = "message", id = "z5", message = { role = "assistant", content = { { type = "text", text = string.rep("w", C.LIMIT.text + 50) } }, stopReason = "stop" } },
	}, nil, 1)
	check("text: at most LIMIT.text characters", long.text ~= nil and utf8.len(long.text) == C.LIMIT.text)
end

-- parse: blocked to-do, restart, tool targets -----------------------------------------

do
	local facts = Transcript.parse(91, decode(lines_of(blocked_todo)), nil, at(15, 1, 0))
	local reasons = Transcript.blocked(91)
	check("blocked: the reason of a blocked task", #reasons == 1 and reasons[1] == "Waiting for the registry login to be renewed", show(reasons))
	check("blocked: progress counts it as open and current", facts.progress ~= nil and facts.progress.done == 1 and facts.progress.total == 3 and facts.progress.current == "Push to staging", show(facts.progress))
	check("blocked: the turn is finished", facts.turn == "b004" and Transcript.finished(91) == true)

	-- A read that begins again (prev nil) forgets the pane's memory.
	Transcript.parse(91, decode({ '{"type":"message","id":"n1","message":{"role":"user","content":"hello","attribution":"user"}}' }), nil, 2)
	check("restart: parse without prev starts the pane's memory over", #Transcript.blocked(91) == 0 and Transcript.tasks(91) == nil and Transcript.finished(91) == false)
end

do
	local function call(name: string, args: any): any
		return { type = "message", id = "c", message = { role = "assistant", content = { { type = "toolCall", id = "k", name = name, arguments = args } }, stopReason = "toolUse" } }
	end
	local function tool_of(name: string, args: any): any
		return Transcript.parse(95, { call(name, args) }, nil, 1).tool
	end
	local bash = tool_of("bash", { command = "\n\n   " .. string.rep("a", 300) .. "\nsecond line" })
	check("tool: a bash target is the first non-blank line, cut to LIMIT.tool", bash ~= nil and bash.name == "bash" and bash.target ~= nil and utf8.len(bash.target) == C.LIMIT.tool, show(bash))
	check("tool: a read path", show(tool_of("read", { path = "src/a.ts" })) == "{name=read,target=src/a.ts}")
	check("tool: an edit path", show(tool_of("edit", { path = "src/b.ts", edits = {} })) == "{name=edit,target=src/b.ts}")
	check("tool: an edit whose input names the file in its header", show(tool_of("edit", { input = "[src/c.ts#AB12]\nPUT 1:\n+x" })) == "{name=edit,target=src/c.ts}")
	check("tool: a patch whose input names the file", show(tool_of("edit", { input = "*** Begin Patch\n*** Update File: src/d.ts\n@@" })) == "{name=edit,target=src/d.ts}")
	check("tool: a search pattern", show(tool_of("grep", { pattern = "sortBy" })) == "{name=grep,target=sortBy}")
	local plain = tool_of("todo", { ops = {} })
	check("tool: a call with no obvious target has the name only", plain ~= nil and plain.name == "todo" and plain.target == nil, show(plain))
end

-- Whole-turn work is not limited by the visible tool trail.
do
	local pane = 902
	local function msg(role: string, content: any, extra: any?, at: number?): any
		local message: any = { role = role, content = content, timestamp = (at or 10) * 1000 }
		for key, value in extra or {} do message[key] = value end
		return { type = "message", message = message }
	end
	local function call(id: string, name: string): any
		return { type = "toolCall", id = id, name = name, arguments = {} }
	end
	local prompt = msg("user", "Count all calls", nil, 10)
	local content: { any } = { { type = "thinking" }, call("first", "bash") }
	for i = 1, C.LIMIT.tools + 3 do table.insert(content, call("read" .. i, "read")) end
	table.insert(content, call("todo", "todo"))
	table.insert(content, call("ask", "ask"))
	table.insert(content, { type = "thinking" })
	local failure = msg("toolResult", nil, { toolCallId = "first", isError = true })
	check("work: unknown pane has no tally", Transcript.work(pane) == nil)
	local facts = Transcript.parse(pane, {
		prompt, msg("assistant", content, { stopReason = "toolUse" }, 20), failure, failure,
		msg("toolResult", nil, { toolCallId = "todo", toolName = "todo", isError = true }),
		msg("toolResult", nil, { toolCallId = "ask", toolName = "ask", isError = true }),
	}, nil, 20)
	local work = Transcript.work(pane) :: C.Work
	check("work: counts past LIMIT.tools and excludes todo and ask", work.calls == C.LIMIT.tools + 4 and #(Transcript.tools(pane) or {}) == C.LIMIT.tools)
	check("work: kinds stay in first-call order", #work.kinds == 2 and work.kinds[1].name == "bash" and work.kinds[1].n == 1 and work.kinds[2].name == "read" and work.kinds[2].n == C.LIMIT.tools + 3)
	check("work: an evicted call fails once across duplicate results", work.failed == 1)
	check("work: thinking blocks count, not just assistant messages", work.thoughts == 2)
	check("work: prompt starts a whole running turn", work.whole and work.started == 10 and work.ended == nil)
	facts = Transcript.parse(pane, {
		failure, msg("assistant", { { type = "thinking" }, { type = "text", text = "Done" } }, { stopReason = "stop" }, 30),
	}, facts, 30)
	work = Transcript.work(pane) :: C.Work
	check("work: failures stay deduplicated across reads", work.failed == 1)
	check("work: final assistant time ends the turn", work.ended == 30 and work.thoughts == 3)
	facts = Transcript.parse(pane, { msg("user", "Next", nil, 40) }, facts, 40)
	work = Transcript.work(pane) :: C.Work
	check("work: a new prompt resets every count and time", #work.kinds == 0 and work.calls == 0 and work.failed == 0 and work.thoughts == 0 and work.started == 40 and work.ended == nil and work.whole)
	facts = Transcript.parse(pane, {
		msg("assistant", { call("first", "read") }, { stopReason = "toolUse" }), failure,
	}, facts, 41)
	work = Transcript.work(pane) :: C.Work
	check("work: reused ids can fail again in a new turn", work.calls == 1 and work.failed == 1 and work.kinds[1].name == "read")
	facts = Transcript.parse(pane, { { gap = "line" } }, facts, 42)
	work = Transcript.work(pane) :: C.Work
	check("work: a cut assistant line makes counts a floor", not work.whole and work.calls == 1)
	facts = Transcript.parse(pane, { { gap = "read" }, msg("assistant", { call("new", "grep") }, { stopReason = "toolUse" }) }, facts, 43)
	work = Transcript.work(pane) :: C.Work
	check("work: a read gap drops possibly older-turn counts", not work.whole and work.calls == 1 and work.kinds[1].name == "grep" and work.started == nil)
	facts = Transcript.parse(pane, { prompt }, facts, 44)
	check("work: a prompt after a gap restores whole-turn knowledge", (Transcript.work(pane) :: C.Work).whole)
	facts = Transcript.parse(pane, { { gap = "user" } }, facts, 45)
	work = Transcript.work(pane) :: C.Work
	check("work: a cut prompt starts an incomplete new tally", not work.whole and work.calls == 0 and work.started == nil)
	Transcript.parse(pane, { msg("assistant", { call("orphan", "read") }, { stopReason = "toolUse" }) }, nil, 46)
	work = Transcript.work(pane) :: C.Work
	check("work: without the prompt counts are a floor", not work.whole and work.calls == 1 and work.started == nil)
	Transcript.forget(pane)
end

-- tools(): the last LIMIT.tools calls of the current turn ------------------------

do
	local pane = 96
	local function call(i: number): any
		return {
			type = "message",
			id = "tc" .. i,
			message = { role = "assistant", content = { { type = "toolCall", id = "k" .. i, name = "read", arguments = { path = "src/f" .. i .. ".ts" } } }, stopReason = "toolUse" },
		}
	end
	local prompt: any = { type = "message", id = "tp", message = { role = "user", content = "next task", attribution = "user" } }

	check("tools: none before any call", Transcript.tools(pane) == nil)
	local entries: { any } = {}
	local L = C.LIMIT.tools
	for i = 1, L + 1 do
		table.insert(entries, call(i))
	end
	local facts = Transcript.parse(pane, entries, nil, 1)
	local tools = Transcript.tools(pane)
	check("tools: one call over the limit keeps the last LIMIT, oldest first", tools ~= nil and #tools == L and tools[1].target == "src/f2.ts" and tools[L].target == "src/f" .. (L + 1) .. ".ts" and tools[1].name == "read", show(tools))
	check("tools: the last one is facts.tool", tools ~= nil and facts.tool ~= nil and tools[#tools].name == facts.tool.name and tools[#tools].target == facts.tool.target)
	check("tools: a call keeps its id and its whole input for the open card", tools ~= nil and tools[L].id == "k" .. (L + 1) and tools[L].full == "src/f" .. (L + 1) .. ".ts" and facts.tool.id == nil and facts.tool.full == nil, show(tools))
	-- A message to a subagent (omp's write to agent://<id>) keeps its text, not its address.
	Transcript.parse(95, { { type = "message", id = "w1", message = { role = "assistant", stopReason = "toolUse",
		content = { { type = "toolCall", id = "m1", name = "write", arguments = { path = "agent://Access", content = "Check the focus order." } } } } } }, nil, 1)
	local sent = Transcript.tools(95)
	check("tools: a message to a subagent keeps its text for the open card", sent ~= nil and sent[1].full == "Check the focus order." and sent[1].target == "agent://Access", show(sent))
	Transcript.forget(95)

	-- The list carries across reads.
	local more = Transcript.parse(pane, { call(L + 2) }, facts, 2)
	local after = Transcript.tools(pane)
	check("tools: a later read appends and drops the oldest", after ~= nil and #after == L and after[1].target == "src/f3.ts" and after[#after].target == "src/f" .. (L + 2) .. ".ts" and more.tool ~= nil, show(after))

	-- A change to the returned list does not reach the memory.
	if after ~= nil then
		table.remove(after, 1)
	end
	check("tools: the caller gets a copy", #(Transcript.tools(pane) or {}) == C.LIMIT.tools)

	local reset = Transcript.parse(pane, { prompt }, more, 3)
	check("tools: a new prompt resets them, and the last turn's call", Transcript.tools(pane) == nil and reset.tool == nil, show(reset.tool))
	local again = Transcript.parse(pane, { call(8) }, reset, 4)
	local fresh = Transcript.tools(pane)
	check("tools: the new turn starts its own list", fresh ~= nil and #fresh == 1 and fresh[1].target == "src/f8.ts" and again.tool ~= nil)

	-- A lost prompt (stub) resets too; so does a read that begins again.
	Transcript.parse(pane, { { gap = "user" } }, again, 5)
	check("tools: a lost prompt resets them", Transcript.tools(pane) == nil)
	Transcript.parse(pane, { call(9) }, nil, 6)
	check("tools: a read without prev starts over", #(Transcript.tools(pane) or {}) == 1)

	Transcript.forget(pane)
	check("tools: forget clears them", Transcript.tools(pane) == nil)
end

-- A read gap invalidates the current turn's facts ---------------------------------

do
	local pane = 97
	local lines = lines_of(shell_sends)
	-- The first turn of the shell sends sample ends with a message; then a prompt and
	-- a tool call in the next turn, a question open, a prefix set.
	local before = Transcript.parse(pane, decode(lines, 1, 9), nil, at(12, 10, 5))
	before = Transcript.parse(pane, {
		{ type = "message", id = "g1", timestamp = "2026-10-29T12:10:30.000Z", message = { role = "assistant", content = { { type = "toolCall", id = "ak", name = "ask", arguments = { questions = { { question = "Which one?", options = { { label = "A" } } } } } } }, stopReason = "toolUse" } },
	}, before, at(12, 10, 31))
	check(
		"gap: setup, the facts before the gap are all set",
		before.turn == "h008" and before.turn_at ~= nil and before.prompt_from == "BUILD" and before.dialog ~= nil and Transcript.tools(pane) ~= nil and before.handoffs == nil,
		show(before)
	)
	local gapped = Transcript.parse(pane, { { gap = "read" } }, before, at(12, 11, 0))
	check("gap: turn, time, hands, prefix and question clear", gapped.turn == nil and gapped.turn_at == nil and gapped.handoffs == nil and gapped.prompt_from == nil and gapped.dialog == nil, show(gapped))
	check("gap: the tool calls and the final text are dropped, the turn is not finished", Transcript.tools(pane) == nil and Transcript.final_text(pane) == nil and Transcript.stop(pane) == nil and Transcript.finished(pane) == false)
	check("gap: a stale reason does not carry over", gapped.reason == nil)
	check("gap: progress becomes unavailable", gapped.progress ~= nil and gapped.progress.unavailable == true)
	check("gap: the prompt start clears", gapped.turn_started == nil)

	-- Entries after the gap rebuild them.
	local rebuilt = Transcript.parse(pane, decode({
		'{"gap":"read"}',
		'{"type":"message","id":"g2","timestamp":"2026-10-29T12:12:00.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c","name":"bash","arguments":{"command":"tern run 55 \'x\'"}}],"stopReason":"toolUse"}}',
		'{"type":"message","id":"g3","timestamp":"2026-10-29T12:12:10.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Sent."}],"stopReason":"stop"}}',
	}), before, at(12, 13, 0))
	check(
		"gap: entries after the gap rebuild the turn, the message and the tools",
		rebuilt.turn == "g3" and rebuilt.turn_at == at(12, 12, 10) and rebuilt.handoffs ~= nil and rebuilt.handoffs[1].to == 55 and rebuilt.dialog == nil and #(Transcript.tools(pane) or {}) == 1 and Transcript.finished(pane) == true,
		show(rebuilt)
	)
	check("gap: a prefix from before the gap is not rebuilt", rebuilt.prompt_from == nil)
end

do
	local pane = 5098
	local facts = Transcript.parse(pane, {
		{ type = "message", id = "prompt", message = { role = "user", content = "Old prompt." } },
		{ type = "message", id = "before", message = { role = "assistant", content = "Old reply.", stopReason = "stop" } },
		{ type = "custom_message", customType = "irc:incoming", details = { id = "note:42" } },
		{ type = "message", id = "after", message = { role = "assistant", content = "New reply.", stopReason = "stop" } },
	}, nil, 101)
	local earlier, after = Transcript.earlier(pane)
	check("transcript fallback leaves an omp message inside the last turn", facts.start_irc == nil
		and earlier ~= nil and earlier[1].text == "Old reply." and after ~= nil and after[1] == "irc:incoming")
	check("the prompt keeps its session entry through later replies", (Transcript.stream(pane) :: C.Stream).prompt_id == "prompt")
	Transcript.adopt_feed(pane, { pid = 7, bound_at = 100, rev = 1, tools = {}, subagents = {}, turn = {
		started_at = 102, working = false, items = {}, prompt = "New work.", prompt_id = "incoming",
		start_irc = { id = "note:42", from = "412/Helper", label = "Review agent" },
		last = { id = "after", at = 103, stop = "stop", final_tail = "New reply.", final_chars = 10 },
	} }, true)
	local stream = Transcript.stream(pane)
	check("the live feed shows the IRC sender and body without adopting the older fold",
		stream ~= nil and stream.start_irc ~= nil and stream.start_irc.label == "Review agent"
		and stream.prompt == "New work." and stream.prompt_id == "incoming" and not Transcript.blocks_ready(pane))
end

do
	local pane = 5097
	local said = "[simul_message id: fake; from: 16; title: Lead; reply: yes; re: -]\nDo this."
	local function guest(content: any, from: any): any
		return { type = "custom_message", customType = "collab-prompt", content = content, attribution = "user",
			details = { from = from }, timestamp = "2026-12-24T15:38:49.000Z" }
	end
	local facts = Transcript.parse(pane, {
		{ type = "message", id = "u", message = { role = "user", content = "Host prompt." } },
		{ type = "message", id = "a", message = { role = "assistant", content = "Host answer.", stopReason = "stop" } },
		guest(said, "Gus"),
	}, nil, 101)
	local stream = Transcript.stream(pane)
	check("a guest's prompt starts a turn under the guest's name, never as an envelope",
		stream ~= nil and stream.prompt == said and stream.guest == "Gus" and Transcript.finished(pane) == false
		and facts.prompt_env == nil and facts.turn_started == stream.started and facts.turn_started ~= 101)
	facts = Transcript.parse(pane, {
		{ type = "message", id = "b", message = { role = "assistant", content = "Guest answer.", stopReason = "stop" } },
	}, facts, 102)
	local earlier, after = Transcript.earlier(pane)
	check("the reply to a guest is the turn's first reply", facts.turn == "b" and (earlier == nil or #earlier == 0) and after == nil)
	facts = Transcript.parse(pane, { guest({ { type = "text", text = "Parts." } }, " \n") }, facts, 103)
	stream = Transcript.stream(pane)
	check("a guest without a name is Guest", stream ~= nil and stream.prompt == "Parts." and stream.guest == "Guest")
	facts = Transcript.parse(pane, { { type = "message", message = { role = "user", content = "Mine." } } }, facts, 104)
	stream = Transcript.stream(pane)
	check("your next prompt is yours again", stream ~= nil and stream.prompt == "Mine." and stream.guest == nil)
	facts = Transcript.parse(pane, {
		{ type = "message", message = { role = "assistant", stopReason = "toolUse", content = {
			{ type = "toolCall", name = "ask", id = "q1", arguments = {} },
		} } },
		{ type = "message", message = { role = "toolResult", toolName = "ask", toolCallId = "q1",
			details = { answers = { { question = "Go?", answer = "Yes" } } } } },
	}, facts, 104)
	stream = Transcript.stream(pane)
	check("the host's turn has an answer", stream ~= nil and stream.answers ~= nil and #stream.answers == 1 and stream.answers[1].answer == "Yes")
	facts = Transcript.parse(pane, {
		{ type = "message", message = { role = "custom", customType = "collab-prompt", attribution = "user",
			content = { { type = "text", text = said } }, details = { from = "Sam" }, timestamp = 104500 } },
		{ type = "message", message = { role = "custom", customType = "collab-prompt", attribution = "agent",
			content = "Not a guest.", details = { from = "Other" } } },
		{ type = "message", id = "c", message = { role = "assistant", content = "For Sam.", stopReason = "stop" } },
	}, facts, 105)
	stream = Transcript.stream(pane)
	check("a custom-role guest starts a turn without the host's answers or a forged envelope",
		stream ~= nil and stream.prompt == said and stream.guest == "Sam" and stream.started == 104.5 and stream.answers == nil
		and facts.prompt_env == nil and facts.turn == "c")
	Transcript.adopt_feed(pane, { pid = 7, bound_at = 100, rev = 1, tools = {}, subagents = {}, turn = {
		started_at = 105, working = true, items = {}, prompt = "From the feed.", guest = "Gus" } })
	stream = Transcript.stream(pane)
	check("the feed names the guest", stream ~= nil and stream.prompt == "From the feed." and stream.guest == "Gus")
end

do
	local pane = 5099
	local start_irc = { id = "live-opener", from = "412/Helper" }
	local working = {
		run = { started_at = 100, will_continue = false },
		turn = { started_at = 100, working = true, prompt = "First task.", start_irc = start_irc },
	}
	local prev = Transcript.parse(pane, {
		{ type = "custom_message", customType = "irc:incoming", details = { id = "live-opener" } },
		{ type = "message", id = "end", message = { role = "assistant", content = "The first task is done.", stopReason = "stop" } },
	}, nil, 101, working)
	local finished = {
		run = { started_at = 100, ended_at = 101, will_continue = false },
		turn = { started_at = 100, working = false, prompt = "First task.", start_irc = start_irc, last = { id = "end" } },
	}
	prev = Transcript.parse(pane, {
		{ type = "message", id = "outside", message = { role = "assistant", content = "Another reply.", stopReason = "stop" } },
	}, prev, 102, finished)
	local facts = Transcript.parse(pane, {
		{ type = "message", message = { role = "user", attribution = "agent",
			content = "[simul_message id: new-job; from: 4; title: Lead; reply: no; re: -]\nStart another task." } },
	}, prev, 103, finished)
	check("a Simul message after the matched final reply starts its own turn",
		facts.prompt_env ~= nil and facts.prompt_env.id == "new-job" and facts.steers == nil)
end

do
	local pane = 5100
	local first, last = "First reply before the aside.", "Last reply after the aside."
	local feed = {
		pid = 7, bound_at = 99, rev = 1, tools = {}, subagents = {},
		run = { started_at = 100, will_continue = false },
		turn = {
			started_at = 100, working = false, prompt = "Review the release.",
			start_irc = { id = "wake-before-aside", from = "412/Helper" },
			last = { id = "first", at = 101, stop = "stop", final_tail = first, final_chars = #first },
		},
	}
	local prev = Transcript.parse(pane, {
		{ type = "custom_message", customType = "irc:incoming", details = { id = "wake-before-aside" } },
		{ type = "message", id = "first", message = { role = "assistant", stopReason = "stop", content = first } },
	}, nil, 101, feed)
	for i, run in {
		{ started_at = 100, will_continue = false },
		{ started_at = 100, ended_at = 102, will_continue = true },
	} do
		feed.run = run
		Transcript.adopt_feed(pane, feed, true)
		prev = Transcript.parse(pane, {
			{ type = "message", message = { role = "user", attribution = "agent",
				content = "[simul_message id: aside-" .. i .. "; from: 4; title: Lead; reply: no; re: -]\nCheck the result." } },
		}, prev, 102, feed)
	end
	feed.rev = 2
	feed.run = { started_at = 100, ended_at = 104, will_continue = false }
	feed.turn.last = { id = "final", at = 103, stop = "stop", final_tail = last, final_chars = #last }
	feed.turn.replies = { { chars = #first } }
	Transcript.parse(pane, {
		{ type = "message", id = "final", message = { role = "assistant", stopReason = "stop", content = last } },
	}, prev, 104, feed)
	Transcript.adopt_feed(pane, feed, true)
	local replies = Transcript.turn_replies(pane)
	check("asides read before the final revision keep both IRC replies",
		replies ~= nil and #replies == 2 and replies[1].text == first and replies[2].text == last)
end

-- A feed writer before 0.367.3 sends no reply times: the transcript's own
-- read of the same reply gives it one when both saw the turn from its
-- prompt; a different reply in the same place, or a feed that began
-- mid-turn (the writer replays fewer entries), gets none.
do
	local function run(pane: number, tail: string, whole: boolean, gap: string?): number?
		local first, last = "First reply.", "Last reply."
		local entries = {
			if gap == "user" then { gap = "user" } else { type = "message", message = { role = "user", content = "Go." } },
			{ type = "message", id = "r1", timestamp = "2026-11-22T13:50:00.000Z", message = { role = "assistant", stopReason = "stop", content = first } },
			{ type = "custom_message", customType = "async-result" },
			{ type = "message", id = "r2", message = { role = "assistant", stopReason = "stop", content = last } },
		}
		if gap == "line" then table.insert(entries, 3, { gap = "line" }) end
		Transcript.parse(pane, entries, nil, 1795355500)
		Transcript.adopt_feed(pane, {
			pid = 7, bound_at = 99, rev = 1, tools = {}, subagents = {},
			run = { started_at = 100, ended_at = 104, will_continue = false },
			turn = {
				started_at = 100, working = false, prompt = "Go.", items_whole = whole,
				last = { id = "r2", at = 1795355500, stop = "stop", final_tail = last, final_chars = #last },
				replies = { { tail = tail, chars = #tail } },
			},
		}, true)
		local earlier = Transcript.earlier(pane)
		return if earlier ~= nil and earlier[1] ~= nil then earlier[1].at else -1
	end
	check("replies: an old feed's reply takes its time from the transcript's same reply", run(5102, "First reply.", true) == 1795355400)
	check("replies: an old feed's other reply takes no time from the transcript", run(5103, "Another reply.", true) == nil)
	check("replies: an old feed that began mid-turn takes no time from the transcript", run(5104, "First reply.", false) == nil)
	check("replies: a prompt the reader cut still lets the same reply take its time", run(5105, "First reply.", true, "user") == 1795355400)
	check("replies: a capped line in the turn (a large tool call) keeps the same reply's time", run(5106, "First reply.", true, "line") == 1795355400)
	for p = 5102, 5106 do Transcript.forget(p) end
end

-- A mid-turn request from the transcript (omp/FEED.md turn.say_at,
-- turn.needs_you): as the feed writer, the newest text's time, and the
-- needs_you call that newer text, a message, a prompt and the turn's end close.
do
	local pane = 96
	local function msg(role: string, content: any, extra: { [string]: any }?): any
		local m: { [string]: any } = { role = role, content = content }
		for k, v in extra or {} do
			m[k] = v
		end
		return { type = "message", message = m }
	end
	local function ask_you(text: string?): any
		local content: { any } = {}
		if text ~= nil then table.insert(content, { type = "text", text = text }) end
		table.insert(content, { type = "toolCall", id = "ny", name = "needs_you", arguments = { action = "  Approve the\nTouch ID prompt " } })
		return msg("assistant", content, { stopReason = "toolUse" })
	end
	local read = msg("assistant", { { type = "toolCall", id = "r", name = "read", arguments = { path = "a.ts" } } }, { stopReason = "toolUse" })
	local facts = Transcript.parse(pane, {
		msg("user", "Turn off the recycle bin", { attribution = "user" }),
		msg("assistant", { { type = "text", text = "Please approve with Touch ID." }, { type = "toolCall", id = "b", name = "bash", arguments = { command = "sleep 5" } } }, { stopReason = "toolUse" }),
	}, nil, 10)
	check("say_at: when omp wrote the newest text", Transcript.say(pane) == "Please approve with Touch ID." and Transcript.say_at(pane) == 10 and Transcript.needs_you(pane) == nil)
	facts = Transcript.parse(pane, { read }, facts, 20)
	check("say_at: a message with no text keeps the newest text's time", Transcript.say_at(pane) == 10)
	local input = Transcript.midturn_input(pane, "the user")
	check("midturn_input: the turn's prompt and the newest text as one block", input ~= nil and input.opening == "Turn off the recycle bin"
		and #input.blocks == 1 and input.blocks[1].text == "Please approve with Touch ID." and input.blocks[1].after == "tool results", show(input))
	facts = Transcript.parse(pane, { ask_you("I opened the page.") }, facts, 30)
	local open = Transcript.needs_you(pane)
	check("needs_you: the call opens a request; its own message's text does not close it", open ~= nil and open.action == "Approve the Touch ID prompt" and open.at == 30, show(open))
	facts = Transcript.parse(pane, { read }, facts, 40)
	check("needs_you: calls with no text keep it", Transcript.needs_you(pane) ~= nil)
	facts = Transcript.parse(pane, { msg("assistant", { { type = "text", text = "Signed in." } , { type = "toolCall", id = "r2", name = "read", arguments = { path = "b.ts" } } }, { stopReason = "toolUse" }) }, facts, 50)
	check("needs_you: newer text closes it", Transcript.needs_you(pane) == nil)
	facts = Transcript.parse(pane, { ask_you(), msg("user", "[simul_message id: steer01; from: 5; title: Lead; reply: no; re: -]\nGo on", { attribution = "agent" }) }, facts, 60)
	check("needs_you: another agent's message in the turn closes it, and its text asks no more",
		Transcript.needs_you(pane) == nil and Transcript.say(pane) == nil and Transcript.say_at(pane) == nil and Transcript.midturn_input(pane, "the user") == nil)
	facts = Transcript.parse(pane, { ask_you("Check it."), msg("assistant", { { type = "text", text = "  \n " }, { type = "toolCall", id = "r3", name = "read", arguments = { path = "c.ts" } } }, { stopReason = "toolUse" }) }, facts, 62)
	check("needs_you: text of white space alone neither closes it nor replaces the newest text",
		Transcript.needs_you(pane) ~= nil and Transcript.say(pane) == "Check it." and Transcript.say_at(pane) == 62)
	facts = Transcript.parse(pane, { { type = "custom_message", customType = "irc:incoming", content = "<irc>hi</irc>", details = { id = "x1", from = "412" } } }, facts, 64)
	check("needs_you: an omp message from another agent closes it", Transcript.needs_you(pane) == nil and Transcript.say(pane) == nil)
	facts = Transcript.parse(pane, { ask_you("Check it."), msg("user", "A note from a peer", { attribution = "agent" }) }, facts, 66)
	check("needs_you: another agent's message without an envelope closes it", Transcript.needs_you(pane) == nil)
	facts = Transcript.parse(pane, {
		msg("assistant", { { type = "text", text = "Which branch should I use?" }, { type = "toolCall", id = "q1", name = "ask", arguments = { question = "Which branch?", options = { { label = "main" } } } } }, { stopReason = "toolUse" }),
		msg("toolResult", nil, { toolCallId = "q1", toolName = "ask", details = { question = "Which branch?", selectedOptions = { "main" } } }),
		read,
	}, facts, 68)
	check("ask answered, then tool-only messages: the question is no mid-turn request",
		Transcript.say(pane) == nil and Transcript.say_at(pane) == nil and Transcript.midturn_input(pane, "the user") == nil and not Transcript.asking(pane))
	facts = Transcript.parse(pane, {
		msg("assistant", { { type = "text", text = "Pick the folder." }, { type = "toolCall", id = "c1", name = "eval", arguments = { code = "await tool.ask({ html: `<form><input name=\"f\"></form>` })" } } }, { stopReason = "toolUse" }),
		-- The reader's stub of a cell omp moved to the background.
		msg("toolResult", nil, { toolCallId = "c1", details = { async = { state = "running" } } }),
	}, facts, 69)
	check("an eval cell in the background: its ask's text stays the open request", Transcript.say(pane) == "Pick the folder.")
	-- The reader's stub of a cell's result names no tool.
	facts = Transcript.parse(pane, { msg("toolResult", nil, { toolCallId = "c1" }) }, facts, 69)
	check("a cell's end takes the form of its ask", Transcript.ask_form(pane) == nil and Transcript.ask_posts(pane) == nil)
	facts = Transcript.parse(pane, { { type = "tool_start", toolName = "eval", toolCallId = "c0" } }, facts, 69)
	check("another cell's start opens nothing", Transcript.ask_form(pane) == nil)
	facts = Transcript.parse(pane, { { type = "tool_start", toolName = "eval", toolCallId = "c1" } }, facts, 69)
	check("the same cell run again (/retry) asks with its form", Transcript.ask_form(pane) ~= nil and Transcript.ask_text(pane) == "Pick the folder.")
	facts = Transcript.parse(pane, { msg("toolResult", nil, { toolCallId = "c1" }) }, facts, 69)
	facts = Transcript.parse(pane, {
		msg("assistant", { { type = "text", text = "Pick the name." }, { type = "toolCall", id = "c2", name = "eval", arguments = { code = "await tool.ask({ html: `<form><input name=\"n\"></form>` })" } } }, { stopReason = "toolUse" }),
	}, facts, 69)
	local shown = Transcript.ask_posts(pane)
	check("the next ask shows only its own text", shown ~= nil and #shown == 1 and Transcript.ask_text(pane) == "Pick the name.", tostring((Transcript.ask_text(pane))))
	facts = Transcript.parse(pane, {
		msg("toolResult", nil, { toolCallId = "c2" }),
		read,
	}, facts, 69)
	check("an eval cell's ask answered: its text is no mid-turn request either", Transcript.say(pane) == nil)
	facts = Transcript.parse(pane, { ask_you(), msg("user", "Use the passkey", { attribution = "user" }) }, facts, 70)
	check("needs_you: a prompt closes it", Transcript.needs_you(pane) == nil)
	facts = Transcript.parse(pane, { ask_you(), msg("assistant", { { type = "text", text = "Done." } }, { stopReason = "stop" }) }, facts, 80)
	check("needs_you: the turn's end closes it", Transcript.needs_you(pane) == nil and Transcript.say_at(pane) == nil)
	Transcript.forget(pane)
end

-- The open working card: what omp said, failed calls and subagents ----------

do
	local pane = 97
	local function msg(role: string, content: any, extra: { [string]: any }?): any
		local m: { [string]: any } = { role = role, content = content }
		for k, v in extra or {} do
			m[k] = v
		end
		return { type = "message", message = m }
	end
	local entries = {
		msg("user", "fix the totals", { attribution = "user" }),
		msg("assistant", {
			{ type = "text", text = "I will read the totals first." },
			{ type = "toolCall", id = "b1", name = "bash", arguments = { command = "npm test" } },
		}, { stopReason = "toolUse" }),
		msg("toolResult", nil, { toolCallId = "b1", isError = true }),
		msg("assistant", {
			{ type = "toolCall", id = "t1", name = "task", arguments = { tasks = {
				{ name = "MapReader", task = "# Target\nFind where the reader drops results\nmore" },
				{ name = "bad name", task = "x" },
			} } },
		}, { stopReason = "toolUse" }),
	}
	Transcript.parse(pane, entries, nil, 1)
	check("say: omp's words before its tool calls", Transcript.say(pane) == "I will read the totals first.", tostring(Transcript.say(pane)))
	local tools = Transcript.tools(pane) or {}
	check("a failed result marks its call", tools[1] ~= nil and tools[1].failed == true and tools[1].full == "npm test" and tools[2].failed == nil, show(tools))
	local subs = Transcript.subagents(pane) or {}
	local items = (Transcript.stream(pane) or { items = {} }).items
	check("a task call's stream item says how many agents it starts", items[#items].name == "task" and items[#items].agents == 2 and items[#items - 1].agents == nil, show(items))
	check("a task call lists its named subagents, running, with the task's first line", #subs == 1 and subs[1].name == "MapReader" and subs[1].task == "Find where the reader drops results" and subs[1].state == "running", show(subs))
	local facts = Transcript.parse(pane, { msg("assistant", { { type = "text", text = "Done." } }, { stopReason = "stop" }) }, Transcript.parse(pane, {}, nil, 1), 2)
	check("a finished turn says nothing more", Transcript.say(pane) == nil and facts.turn ~= nil)
	check("say_at: the time of the newest text; none once the turn ended", Transcript.say_at(pane) == nil)
	Transcript.parse(pane, { msg("user", "next", { attribution = "user" }) }, facts, 3)
	check("a new prompt clears the subagents", Transcript.subagents(pane) == nil)
	check("sub_dir: the session file without .jsonl", Transcript.sub_dir("/s/a.jsonl") == "/s/a" and Transcript.sub_dir(nil) == nil)
	local last = Transcript.last_tool({
		msg("assistant", { { type = "toolCall", name = "read", arguments = { path = "a.ts" } } }),
		msg("assistant", { { type = "toolCall", name = "bash", arguments = { command = "cd /x && ls" } } }),
		{ type = "custom" },
	})
	check("last_tool: the newest call in a subagent's tail", last ~= nil and last.name == "bash" and last.target == "cd /x && ls", show(last))
	local closed = { type = "custom", customType = "session_exit" }
	local reply = msg("assistant", { { type = "text", text = "Done." } }, { stopReason = "stop" })
	reply.timestamp = "2026-12-09T04:16:46.250Z"
	local _, ended, at = Transcript.last_tool({ reply, closed })
	check("last_tool: a reply before omp closed the session ended, at the reply's time", ended == true and at == 1796789806.25, tostring(at))
	local busy = msg("assistant", { { type = "toolCall", name = "bash", arguments = { command = "make" } } }, { stopReason = "toolUse" })
	local cut, cut_ended = Transcript.last_tool({ busy, closed })
	check("last_tool: a session closed mid-call ended too", cut_ended == true and cut ~= nil and cut.name == "bash")
	local _, again = Transcript.last_tool({ reply, closed, busy })
	check("last_tool: a reply after session_exit runs again", again == false)
	local message = { type = "custom_message", customType = "irc:incoming" }
	local _, reopened, reopened_at = Transcript.last_tool({ reply, closed, message })
	check("last_tool: a message after session_exit reopens it: it runs before its first reply", reopened == false and reopened_at == nil)
	local _, prompted = Transcript.last_tool({ reply, msg("user", "and one more thing") })
	check("last_tool: a prompt after its last reply runs", prompted == false)
	local shown_only = { type = "custom_message", customType = "tools", excludeFromContext = true }
	local _, quiet = Transcript.last_tool({ reply, shown_only })
	check("last_tool: an entry kept from the model (display only) starts no turn", quiet == true)
end

do
	local pane = 98
	local dir = "/s/parent"
	Transcript.set_sessions({ [pane] = dir .. ".jsonl" })
	local function notice(kind: string, file: string): any
		return { type = "custom_message", customType = kind, details = { sessionFile = file } }
	end
	local facts = Transcript.parse(pane, {
		notice("background-tan-dispatch", "/s/parent/FlakyRetryTest.jsonl"),
		notice("background-tan-dispatch", "/s/parent-fork/Neighbor.jsonl"),
		notice("other", "/s/parent/FlakyRetryTask.jsonl"),
	}, nil, 1)
	facts = Transcript.parse(pane, { { type = "message", message = { role = "user", content = "next turn" } } }, facts, 2)
	local later = {}
	for i = 1, C.LIMIT.subagents + 1 do
		table.insert(later, notice("background-tan-dispatch", dir .. "/Later" .. i .. ".jsonl"))
	end
	Transcript.parse(pane, later, facts, 3)
	local paths = Transcript.tan_paths(pane, dir) or {}
	check("history: a tangent remains known after a new turn and more dispatches than the card can show", paths["FlakyRetryTest.jsonl"] == true and paths["Later" .. (C.LIMIT.subagents + 1) .. ".jsonl"] == true)
	check("history: only a dispatch in the linked parent directory counts", paths["Neighbor.jsonl"] == nil and paths["FlakyRetryTask.jsonl"] == nil and Transcript.tan_paths(pane, "/s/parent-fork") == nil)
	Transcript.forget(pane)
	check("history: forgetting a pane drops its tangent paths", Transcript.tan_paths(pane, dir) == nil)
	Transcript.set_sessions({})
end

-- Validated feed adoption uses the same memo accessors as transcript folding.
do
	local pane = 901
	local value: any = {
		pid = 11, bound_at = 10, rev = 1, updated_at = 100, heartbeat_s = 60,
		turn = {
			started_at = 90, working = false, hands = {}, answers = {},
			last = { id = "feed-end", at = 99, stop = "stop", final_chars = 4, final_tail = "Done" },
		},
		todo = {
			blocked = { "Need access" }, phases_omitted = false,
			phases = { { name = "Ship", tasks = { { content = "Publish", status = "blocked", blocker = "Need access" } } } },
		},
		tools = { { id = "read1", name = "read", target = "a.ts", full = "a.ts", failed = true } },
		tools_full_omitted = false,
		subagents = { { path = "Parent/Parent.Child.jsonl", state = "done", task = "Inspect" } },
	}
	Transcript.adopt_feed(pane, value)
	local partial = Transcript.work(pane) :: C.Work
	check("feed work: absent tally derives a floor from tools", not partial.whole and partial.calls == 1 and partial.failed == 1 and partial.thoughts == nil and partial.kinds[1].name == "read" and partial.kinds[1].n == 1)
	check("feed work: partial counts keep finished turn times", partial.started == 90 and partial.ended == 99)
	check("feed: finished, stop, final text and start replace the fold", Transcript.finished(pane) and Transcript.stop(pane) == "stop" and Transcript.final_text(pane) == "Done" and Transcript.full_final_text(pane) == "Done" and Transcript.turn_start(pane) == 90)
	check("feed: todo details and exact blockers seed the memo", #(Transcript.tasks(pane) or {}) == 1 and Transcript.blocked(pane)[1] == "Need access")
	local tools = Transcript.tools(pane) or {}
	local subs = Transcript.subagents(pane) or {}
	check("feed: tools and nested completed subagents seed the memo", tools[1].failed == true and tools[1].full == "a.ts" and subs[1].kind == "nested" and subs[1].state == "done")
	check("feed: complete payload needs no detail read", not Transcript.feed_needs_detail(value))
	local guardedTurn = table.clone(value.turn)
	guardedTurn.hands = nil
	local noHands = table.clone(value)
	noHands.turn = guardedTurn
	check("feed: absent hands requests transcript fallback", Transcript.feed_needs_detail(noHands))
	local noAnswers = table.clone(value)
	noAnswers.turn = table.clone(value.turn)
	noAnswers.turn.answers = nil
	check("feed: the size guard omitting answers requests transcript fallback", Transcript.feed_needs_detail(noAnswers))
	-- `eval` has no full argument: the writer's marker tells it from the
	-- size guard's cut.
	local evalRow = table.clone(value)
	evalRow.tools = { { id = "e1", name = "eval", failed = false, started_at = 100, ended_at = 101 } }
	evalRow.tools_full_omitted = false
	check("feed: a tool with no full argument needs no detail read when the size guard cut nothing", not Transcript.feed_needs_detail(evalRow))
	-- An eval cell can ask (`tool.ask`). The feed shows no dialog for it,
	-- so a running cell reads the transcript for its form.
	local evalAsking = table.clone(evalRow)
	evalAsking.tools = { { id = "e2", name = "eval", failed = false, started_at = 100 } }
	check("feed: a running eval cell reads the transcript (it may ask)", Transcript.feed_needs_detail(evalAsking))
	local guarded = table.clone(evalRow)
	guarded.tools_full_omitted = true
	check("feed: tool rows the size guard cut request transcript fallback", Transcript.feed_needs_detail(guarded))
	local askTool = table.clone(evalRow)
	askTool.tools = { { id = "a1", name = "ask", failed = false } }
	check("feed: an ask call needs the transcript for its form even when the size guard cut nothing", Transcript.feed_needs_detail(askTool))
	local waiting = table.clone(evalRow)
	waiting.wait = { kind = "ask", label = "Pick one", since = 99 }
	check("feed: an open ask whose row left the last eight tools still needs the transcript", Transcript.feed_needs_detail(waiting))
	check("feed: freshness uses writer time and expires at 90 seconds", Transcript.feed(pane, 189) == value and Transcript.feed(pane, 190) == nil)

	local running = table.clone(value)
	running.rev = 2
	running.turn = { started_at = 101, working = true, say = "Checking", last = value.turn.last }
	running.todo, running.tools, running.subagents = nil, {}, {}
	Transcript.adopt_feed(pane, running)
	check("feed: a new turn clears stale lists and exposes say", not Transcript.finished(pane) and Transcript.say(pane) == "Checking" and Transcript.tasks(pane) == nil and #Transcript.blocked(pane) == 0 and Transcript.tools(pane) == nil and Transcript.subagents(pane) == nil)
	local asking = table.clone(running)
	asking.rev = 3
	asking.turn = { started_at = 101, working = true, say = "Please approve the prompt.", say_at = 104.5,
		needs_you = { action = "Approve the Touch ID prompt", at = 105.25 }, last = value.turn.last }
	Transcript.adopt_feed(pane, asking)
	local open = Transcript.needs_you(pane)
	check("feed: the newest text's time and the open needs_you request", Transcript.say_at(pane) == 104.5
		and open ~= nil and open.action == "Approve the Touch ID prompt" and open.at == 105.25, show(open))
	local timed = table.clone(running)
	timed.rev = 21
	timed.tools = {
		{ id = "t1", name = "bash", target = "ls", failed = false, started_at = 101, ended_at = 102 },
		{ id = "t2", name = "read", target = "b.ts", failed = false, started_at = 103 },
	}
	Transcript.adopt_feed(pane, timed)
	local held = Transcript.tools(pane) or {}
	check("feed: only a call that started and has not ended runs", held[1].running == false and held[2].running == true)
	timed.rev, timed.turn = 22, { started_at = 101, working = false, last = value.turn.last }
	Transcript.adopt_feed(pane, timed)
	check("feed: no call runs once the turn ended", ((Transcript.tools(pane) or {})[2] or {}).running == false)

	local long = table.clone(value)
	long.rev = 3
	long.turn = { working = false, last = { id = "long", stop = "stop", final_chars = 7004, final_tail = "tail" } }
	long.todo, long.tools, long.subagents = nil, {}, {}
	Transcript.adopt_feed(pane, long)
	check("feed: long final supplies the judge tail but never fake full text", Transcript.final_text(pane) == "tail" and Transcript.full_final_text(pane) == nil and Transcript.feed_needs_detail(long))
	local text = string.rep("x", 7000) .. "tail"
	Transcript.parse(pane, {
		{ type = "message", id = "long", message = { role = "assistant", stopReason = "stop", content = { { type = "text", text = text } } } },
	}, nil, 102)
	Transcript.adopt_feed(pane, long, true)
	check("feed: bounded detail fills full text without replacing judge tail", Transcript.full_final_text(pane) == text and Transcript.final_text(pane) == "tail")
	local beat = table.clone(long)
	beat.updated_at = 110
	Transcript.adopt_feed(pane, beat)
	check("feed: heartbeat keeps same-revision detail", Transcript.full_final_text(pane) == text)
	local changed = table.clone(beat)
	changed.rev = 4
	Transcript.adopt_feed(pane, changed)
	check("feed: a new revision keeps the whole text the transcript read of the same message", Transcript.full_final_text(pane) == text)
	local other = table.clone(changed)
	other.rev = 41
	other.turn = { working = false, last = { id = "other", stop = "stop", final_chars = 7004, final_tail = "tail" } }
	Transcript.adopt_feed(pane, other)
	check("feed: a new revision of another message discards the old whole text", Transcript.full_final_text(pane) == nil)

	local omitted = table.clone(value)
	omitted.rev = 5
	omitted.todo = { blocked = { "Exact blocker" }, phases_omitted = true }
	omitted.tools = { { id = "read1", name = "read", failed = false } }
	omitted.turn = { working = false, last = { id = "feed-end", stop = "stop", final_chars = 4 } }
	Transcript.adopt_feed(pane, omitted)
	check("feed: size-guard omissions stay unknown and request fallback", Transcript.tasks(pane) == nil and Transcript.full_final_text(pane) == nil and Transcript.feed_needs_detail(omitted))
	Transcript.parse(pane, {
		{ type = "message", message = { role = "assistant", stopReason = "toolUse", content = {
			{ type = "toolCall", id = "read1", name = "read", arguments = { path = "a.ts" } },
		} } },
		{ type = "message", message = { role = "toolResult", toolName = "todo", details = { phases = value.todo.phases } } },
		{ type = "message", id = "feed-end", message = { role = "assistant", stopReason = "stop", content = { { type = "text", text = "Done" } } } },
	}, nil, 110)
	Transcript.adopt_feed(pane, omitted, true)
	local restored = Transcript.tools(pane) or {}
	check("feed: detail restores omitted tasks and tool arguments", #(Transcript.tasks(pane) or {}) == 1 and restored[1].full == "a.ts")
	check("feed: detail never overwrites authoritative stop, failure or blockers", Transcript.finished(pane) and restored[1].failed == false and Transcript.blocked(pane)[1] == "Exact blocker" and Transcript.full_final_text(pane) == "Done")
	Transcript.clear_feed(pane)
	check("feed: validation failure revokes authority without discarding detail", Transcript.feed(pane, 112) == nil and Transcript.full_final_text(pane) == "Done")
	local facts = Transcript.parse(pane, {
		{ type = "message", id = "fallback", message = { role = "assistant", stopReason = "stop", content = { { type = "text", text = "Fallback" } } } },
	}, nil, 111)
	check("feed: ordinary fallback parsing replaces adopted state", facts.turn == "fallback" and Transcript.full_final_text(pane) == "Fallback" and Transcript.feed(pane, 112) == nil)
	local asking = table.clone(running)
	asking.dialog = { question = "Which?", options = { "A", "B" } }
	Transcript.adopt_feed(pane, asking)
	local answered = Transcript.parse(pane, {
		{ type = "message", message = { role = "toolResult", toolName = "ask", toolCallId = "unpublished-id" } },
	}, { at = 112, dialog = asking.dialog }, 113)
	check("feed: incremental transcript fallback can close an adopted ask", answered.dialog == nil)
	Transcript.forget(pane)
	check("feed: forget drops every adopted memo", Transcript.final_text(pane) == nil and Transcript.tools(pane) == nil)
end

-- A feed's turn of several replies: the earlier ones' ends and the last one's
-- kinds; a cut or dropped reply asks for the transcript, which then stands in.
do
	local pane = 902
	local reply = "The fix is ready. Tell me if you want it."
	local value: any = {
		pid = 11, bound_at = 10, rev = 1, updated_at = 100, heartbeat_s = 60,
		turn = {
			started_at = 90, working = false, hands = {}, answers = {},
			replies = { { tail = reply, chars = utf8.len(reply) } },
			last = { id = "fix", at = 99, stop = "stop", final_chars = 4, final_tail = "Fine", after = { "ttsr-injection" } },
		},
		tools = {}, subagents = {},
	}
	Transcript.adopt_feed(pane, value)
	local replies = Transcript.turn_replies(pane) or {}
	check("feed replies: the judge reads the earlier reply, then the last with its kinds",
		#replies == 2 and replies[1].text == reply and replies[1].after == nil and replies[2].text == "Fine" and (replies[2].after :: { string })[1] == "ttsr-injection")
	check("feed replies: whole earlier replies need no transcript", not Transcript.feed_needs_detail(value))

	local cut = table.clone(value)
	cut.rev = 2
	cut.turn = table.clone(value.turn)
	cut.turn.replies = { { tail = "want it.", chars = utf8.len(reply) } }
	Transcript.adopt_feed(pane, cut)
	local earlier = Transcript.earlier(pane) or {}
	check("feed replies: a reply cut to its end is marked so and asks for the transcript", earlier[1].cut == true and earlier[1].text == "want it." and Transcript.feed_needs_detail(cut))
	Transcript.parse(pane, {
		{ type = "message", message = { role = "user", content = "Go.", attribution = "user" } },
		{ type = "message", id = "first", message = { role = "assistant", stopReason = "stop", content = { { type = "text", text = reply } } } },
		{ type = "custom_message", customType = "ttsr-injection" },
		{ type = "message", id = "fix", message = { role = "assistant", stopReason = "stop", content = { { type = "text", text = "Fine" } } } },
	}, nil, 101)
	Transcript.adopt_feed(pane, cut, true)
	local whole = Transcript.earlier(pane) or {}
	check("feed replies: the transcript's whole reply stands in for the cut one", whole[1].text == reply and whole[1].cut == nil)

	local dropped = table.clone(cut)
	dropped.rev = 3
	dropped.turn = table.clone(value.turn)
	dropped.turn.replies = { { chars = utf8.len(reply) } }
	Transcript.adopt_feed(pane, dropped)
	check("feed replies: a reply the size guard dropped comes from the transcript that read the turn", ((Transcript.earlier(pane) or {})[1] or {}).text == reply and Transcript.feed_needs_detail(dropped))
	Transcript.adopt_feed(904, dropped)
	check("feed replies: with no transcript read, a dropped reply keeps the turn from the judge", Transcript.turn_replies(904) == nil and Transcript.earlier(904) == nil)
	Transcript.forget(904)

	local old = table.clone(value)
	old.rev = 4
	old.turn = { started_at = 90, working = false, last = { id = "fix", at = 99, stop = "stop", final_chars = 4, final_tail = "Fine" } }
	Transcript.adopt_feed(pane, old)
	check("feed replies: a writer before 0.69.0 gives a turn of one reply", #(Transcript.turn_replies(pane) or {}) == 1 and Transcript.earlier(pane) == nil)
	Transcript.forget(pane)

	-- The host adopts the fresh feed after every slice of a transcript read,
	-- which replaces the memo: the fold goes on where the slice stopped.
	local long_reply = string.rep("w", 7000) .. " Tell me if you want it."
	local sliced: any = {
		pid = 11, bound_at = 10, rev = 1, updated_at = 100, heartbeat_s = 60,
		turn = {
			started_at = 90, working = false,
			replies = { { tail = string.sub(long_reply, -6000), chars = utf8.len(long_reply) } },
			last = { id = "fix2", at = 99, stop = "stop", final_chars = 4, final_tail = "Fine", after = { "ttsr-injection" } },
		},
		tools = {}, subagents = {},
	}
	local first_slice = Transcript.parse(905, {
		{ type = "message", message = { role = "user", content = "Go.", attribution = "user" } },
		{ type = "message", id = "first2", message = { role = "assistant", stopReason = "stop", content = { { type = "text", text = long_reply } } } },
	}, nil, 101)
	Transcript.adopt_feed(905, sliced, true)
	check("feed replies: mid-read, the cut reply shows until the read reaches the feed's message", (Transcript.earlier(905) :: { C.Reply })[1].cut == true)
	Transcript.parse(905, {
		{ type = "custom_message", customType = "ttsr-injection" },
		{ type = "message", id = "fix2", message = { role = "assistant", stopReason = "stop", content = { { type = "text", text = "Fine" } } } },
	}, first_slice, 102)
	Transcript.adopt_feed(905, sliced, true)
	local read_whole = Transcript.earlier(905) or {}
	check("feed replies: once the sliced read reaches it, the whole first reply stands in", #read_whole == 1 and read_whole[1].text == long_reply and read_whole[1].cut == nil)
	Transcript.forget(905)
end

-- A read that goes on from its kept offset across feed revisions (host,
-- Simul 0.185.3) never reads a line twice: a to-do result or a long final
-- message it read while the host still held the older revision must outlast
-- the adoption of that revision and stand in once a later one omits them.
do
	local pane = 906
	local long = string.rep("z", 7000) .. " Done."
	local function rev(n: number, last: any, todo: any): any
		return {
			pid = 11, bound_at = 10, rev = n, updated_at = 100, heartbeat_s = 60,
			turn = { started_at = 90, working = last == nil, hands = {}, answers = {}, items = {}, last = last },
			tools = {}, tools_full_omitted = false, subagents = {}, todo = todo,
		}
	end
	local phases = { { name = "Work", tasks = { { content = "Old step", status = "in_progress" } } } }
	local older = rev(1, nil, { at = 95, progress = { done = 0, total = 1 }, phases = phases, phases_omitted = false, blocked = {} })
	Transcript.adopt_feed(pane, older)
	local facts = Transcript.parse(pane, {
		{ type = "message", message = { role = "user", content = "Go.", attribution = "user" } },
	}, nil, 100)
	Transcript.adopt_feed(pane, older, true)
	-- The next slice reads a newer to-do result and the long final message
	-- before the feed's next revision names them.
	Transcript.parse(pane, {
		{ type = "message", message = { role = "toolResult", toolName = "todo", toolCallId = "t2",
			details = { phases = { { name = "Work", tasks = { { content = "New step", status = "in_progress" } } } } } } },
		{ type = "message", id = "end", message = { role = "assistant", stopReason = "stop", content = { { type = "text", text = long } } } },
	}, facts, 101)
	Transcript.adopt_feed(pane, older, true)
	local newer = rev(2, { id = "end", at = 99, stop = "stop", final_chars = utf8.len(long), final_tail = string.sub(long, -6000) },
		{ at = 98, progress = { done = 0, total = 1 }, phases = nil, phases_omitted = true, blocked = {} })
	Transcript.adopt_feed(pane, newer, true)
	local tasks = Transcript.tasks(pane) or {}
	check("kept offset: a to-do list read before the feed omitted it stands in", #tasks == 1 and tasks[1].text == "New step", tasks[1] and tasks[1].text)
	check("kept offset: a long final message read before the feed named it stays whole", Transcript.full_final_text(pane) == long)
	Transcript.forget(pane)
end

do
	local pane = 903
	local value: any = {
		pid = 11, bound_at = 10, rev = 1, updated_at = 100,
		turn = { started_at = 10, working = false,
			work = { kinds = { { name = "read", n = 12 }, { name = "bash", n = 3 } }, calls = 15, failed = 2, thoughts = 4 },
			last = { id = "end", at = 90, stop = "stop", final_chars = 0 } },
		tools = {}, subagents = {},
	}
	Transcript.adopt_feed(pane, value)
	local work = Transcript.work(pane) :: C.Work
	check("feed work: whole counts survive a shed tool trail", work.whole and work.calls == 15 and work.failed == 2 and work.thoughts == 4 and #work.kinds == 2 and work.kinds[1].n == 12)
	check("feed work: whole counts use current turn times", work.started == 10 and work.ended == 90)
	value.turn.working = true
	value.turn.started_at = 100
	value.rev = 2
	Transcript.adopt_feed(pane, value)
	check("feed work: working turn never inherits previous end time", (Transcript.work(pane) :: C.Work).ended == nil)
	value.turn.work = nil
	value.tools = {
		{ id = "a", name = "ask", failed = true },
		{ id = "t", name = "todo", failed = true },
		{ id = "r", name = "read", failed = true },
		{ id = "r", name = "read", failed = true },
	}
	value.rev = 3
	Transcript.adopt_feed(pane, value)
	work = Transcript.work(pane) :: C.Work
	check("feed work: partial tally excludes ask and todo and deduplicates failure ids", not work.whole and work.calls == 2 and work.failed == 1 and #work.kinds == 1 and work.kinds[1].n == 2 and work.thoughts == nil)
	Transcript.forget(pane)
end

-- A reply over LIMIT.stream_text: the stream cuts it, and the whole final
-- message stands in once the reply ended (omp goes on for a background job, so
-- the card still draws the stream). A message before more tool calls stays cut.
do
	local pane = 906
	local function msg(role: string, content: any, extra: any?): any
		local message = extra or {}
		message.role, message.content = role, content
		return { type = "message", message = message }
	end
	local early = "Plan:\n" .. string.rep("a", C.LIMIT.stream_text)
	local reply = "Dumps ran.\n" .. string.rep("b", C.LIMIT.stream_text) .. "\n**The two other proxies:** fine."
	local facts = Transcript.parse(pane, {
		msg("user", "Go"),
		msg("assistant", { { type = "text", text = early }, { type = "toolCall", id = "b1", name = "bash", arguments = { command = "true" } } }, { stopReason = "toolUse" }),
		msg("toolResult", nil, { toolCallId = "b1" }),
	}, nil, 100)
	local items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: a long message before more calls stays cut", utf8.len(items[1].text) == C.LIMIT.stream_text)
	Transcript.parse(pane, { msg("assistant", { { type = "text", text = "Part one." }, { type = "text", text = reply } }, { stopReason = "stop" }) }, facts, 101)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: an ended long reply stands whole, its own part only", items[#items].text == reply and utf8.len(items[1].text) == C.LIMIT.stream_text)
	Transcript.forget(pane)
	-- The feed path: the reply ended, omp goes on (state working, turn not).
	local cut = string.sub(reply, 1, C.LIMIT.stream_text - 1) .. "…"
	local value: any = {
		pid = 12, bound_at = 10, rev = 1, updated_at = 100, heartbeat_s = 60, state = "working", tools = {}, subagents = {},
		turn = {
			started_at = 90, working = false, hands = {}, answers = {}, items_omitted = 0, items_whole = true,
			items = { { k = "call", name = "bash", target = "true" }, { k = "text", text = cut } },
			last = { id = "r1", at = 99, stop = "stop", final_chars = utf8.len(reply), final_tail = reply },
		},
	}
	Transcript.adopt_feed(pane, value)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: the feed's ended reply stands whole while omp goes on", items[2].text == reply)
	-- Two parts with the same head: which one the item is stays unknown.
	value.rev, value.turn.last.final_tail = 2, reply .. "\n" .. reply
	value.turn.last.final_chars = utf8.len(value.turn.last.final_tail)
	Transcript.adopt_feed(pane, value)
	check("stream: a head the final message holds twice stays cut", (Transcript.stream(pane) :: C.Stream).items[2].text == cut)
	-- omp went on in the same turn (a background job's result): calls follow
	-- the reply and the turn works again. The reply still stands whole.
	value.rev, value.turn.last.final_tail, value.turn.last.final_chars = 3, reply, utf8.len(reply)
	table.insert(value.turn.items, { k = "call", name = "bash", target = "next" })
	value.turn.working = true
	Transcript.adopt_feed(pane, value)
	check("stream: a reply omp went on after in the same turn stands whole", (Transcript.stream(pane) :: C.Stream).items[2].text == reply)
	-- A new turn whose `last` is still the previous turn's reply: a message of
	-- this turn with the same head stays cut.
	value.rev, value.turn.started_at = 4, 120
	Transcript.adopt_feed(pane, value)
	check("stream: a live turn's message never takes the previous turn's reply", (Transcript.stream(pane) :: C.Stream).items[2].text == cut)
	-- The previous reply and the new prompt in the same millisecond: still the
	-- previous turn's.
	value.rev, value.turn.started_at = 41, 99
	Transcript.adopt_feed(pane, value)
	check("stream: a reply as old as the turn's prompt is the previous turn's", (Transcript.stream(pane) :: C.Stream).items[2].text == cut)
	-- An earlier reply of the turn (turn.replies) stands whole too.
	value.rev, value.turn.started_at = 5, 90
	value.turn.last = { id = "r2", at = 110, stop = "stop", final_chars = 4, final_tail = "Done" }
	value.turn.replies = { { tail = reply, chars = utf8.len(reply), at = 99 } }
	Transcript.adopt_feed(pane, value)
	check("stream: an earlier reply of the turn stands whole", (Transcript.stream(pane) :: C.Stream).items[2].text == reply)
	-- Two items with the same head: which reply each one is stays unknown.
	table.insert(value.turn.items, { k = "text", text = cut })
	value.rev = 6
	Transcript.adopt_feed(pane, value)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: items that share a head stay cut", items[2].text == cut and items[4].text == cut)
	-- An earlier reply the feed sends as its end only quotes the message: the
	-- call after the message began before that reply was written.
	table.remove(value.turn.items)
	value.turn.items[3] = { k = "call", name = "bash", target = "next", started = 95 }
	value.turn.replies = { { tail = "Quoted:\n" .. reply .. "\nAll good.", chars = 9000, at = 99 } }
	value.rev = 7
	Transcript.adopt_feed(pane, value)
	check("stream: a message an earlier reply quotes stays cut", (Transcript.stream(pane) :: C.Stream).items[2].text == cut)
	Transcript.forget(pane)
end

-- The transcript path: a reply omp went on after in the same turn stands
-- whole, a reply's first part ends where its next part starts (a thought
-- between them), a message the reply quotes stays cut, and a message of the
-- next turn never takes the previous turn's reply.
do
	local pane = 907
	local function msg(role: string, content: any, ms: number, extra: any?): any
		local message = extra or {}
		message.role, message.content, message.timestamp = role, content, ms
		return { type = "message", message = message }
	end
	local long = "Findings:\n" .. string.rep("c", C.LIMIT.stream_text)
	local facts = Transcript.parse(pane, {
		msg("user", "Go", 100000),
		msg("assistant", { { type = "text", text = long }, { type = "thinking", thinking = "Weigh." }, { type = "text", text = "Short end." } }, 100500, { stopReason = "stop" }),
	}, nil, 100)
	local items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: a reply's first part stands whole without its next part", items[1].text == long and items[3].text == "Short end.")
	facts = Transcript.parse(pane, {
		msg("assistant", { { type = "toolCall", id = "w1", name = "wait", arguments = {} } }, 101000, { stopReason = "toolUse" }),
		msg("toolResult", nil, 101500, { toolCallId = "w1" }),
	}, facts, 101)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: the transcript's reply stands whole while omp goes on", not Transcript.finished(pane) and items[1].text == long)
	facts = Transcript.parse(pane, {
		msg("user", "Next", 102000),
		msg("assistant", { { type = "text", text = long }, { type = "toolCall", id = "b2", name = "bash", arguments = { command = "true" } } }, 102500, { stopReason = "toolUse" }),
	}, facts, 102)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: the next turn's message stays cut", utf8.len(items[1].text) == C.LIMIT.stream_text)
	local recap = "Recap:\n" .. long .. "\nDone."
	facts = Transcript.parse(pane, {
		msg("toolResult", nil, 103000, { toolCallId = "b2" }),
		msg("assistant", recap, 103500, { stopReason = "stop" }),
	}, facts, 103)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: a message the reply quotes stays cut, the reply stands whole", utf8.len(items[1].text) == C.LIMIT.stream_text and items[#items].text == recap)
	-- A `todo` call leaves no row: the reply's own first row, after the
	-- quoted message, still tells them apart.
	facts = Transcript.parse(pane, {
		msg("user", "Again", 104000),
		msg("assistant", { { type = "text", text = long }, { type = "toolCall", id = "t3", name = "todo", arguments = {} } }, 104500, { stopReason = "toolUse" }),
		msg("toolResult", nil, 105000, { toolCallId = "t3" }),
		msg("assistant", recap, 105500, { stopReason = "stop" }),
	}, facts, 105)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: a message the reply quotes before a todo call stays cut", #items == 2 and utf8.len(items[1].text) == C.LIMIT.stream_text and items[2].text == recap)
	-- The first part also holds a line that the next part starts: the part
	-- ends where the reply's last part starts.
	local first = long .. "\nDone.\nMore."
	facts = Transcript.parse(pane, {
		msg("user", "Last", 106000),
		msg("assistant", { { type = "text", text = first }, { type = "text", text = "Done." } }, 106500, { stopReason = "stop" }),
	}, facts, 106)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: a part that holds its next part's line ends where that part starts", items[1].text == first and items[2].text == "Done.")
	-- An empty text block has no row but joins the message as one more "\n".
	facts = Transcript.parse(pane, {
		msg("user", "Empty", 106600),
		msg("assistant", { { type = "text", text = long }, { type = "text", text = "Done." }, { type = "text", text = "" } }, 106700, { stopReason = "stop" }),
	}, facts, 106)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: an empty text block after the last part leaves the parts apart", #items == 2 and items[1].text == long and items[2].text == "Done.")
	-- omp went on without a call: a later reply that says a line of the
	-- first one is no part of it.
	local report = long .. "\nAll tests passed.\nOne caveat: the probe was slow."
	Transcript.parse(pane, {
		msg("user", "Report", 107000),
		msg("assistant", report, 107500, { stopReason = "stop" }),
		msg("assistant", "All tests passed.", 108500, { stopReason = "stop" }),
	}, facts, 108)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: a later reply is no part of the reply before it", items[1].text == report and items[2].text == "All tests passed.")
	-- The cut falls right after a line break, and the next reply is the line
	-- after it: the line still belongs to the first reply.
	local edge = string.rep("e", C.LIMIT.stream_text - 2) .. "\nDone."
	Transcript.parse(pane, {
		msg("user", "Edge", 109000),
		msg("assistant", edge, 109500, { stopReason = "stop" }),
		msg("assistant", "Done.", 110500, { stopReason = "stop" }),
	}, facts, 110)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("stream: a reply cut right after a line break keeps the line after it", items[1].text == edge and items[2].text == "Done.")
	Transcript.forget(pane)
end

do
	local pane = 904
	local function msg(role: string, content: any, extra: any?): any
		local message = extra or {}
		message.role, message.content = role, content
		return { type = "message", message = message }
	end
	local facts = Transcript.parse(pane, {
		msg("user", { { type = "text", text = "First prompt" } }),
		msg("assistant", {
			{ type = "text", text = "I will check." },
			{ type = "thinking", thinking = "Before\n**Find the caller**\nThe body." },
			{ type = "toolCall", id = "r1", name = "read", arguments = { path = "a.ts" } },
			{ type = "toolCall", id = "t1", name = "todo", arguments = {} },
			{ type = "toolCall", id = "a1", name = "ask", arguments = {} },
			{ type = "thinking", thinking = "First words\n  without a heading" },
			{ type = "thinking", thinkingSignature = "redacted" },
			{ type = "thinking", narration = true, thinking = "Please approve the prompt with Touch ID." },
		}, { stopReason = "toolUse" }),
		msg("toolResult", nil, { toolCallId = "r1", isError = true }),
	}, nil, 100)
	local stream = Transcript.stream(pane) :: C.Stream
	check("stream: keeps ordered text, thought and call parts; excludes todo/ask", #stream.items == 6
		and stream.items[1].k == "text" and stream.items[2].k == "think" and stream.items[3].k == "call")
	check("stream: a narration block is the agent's text, not a thought",
		stream.items[6].k == "text" and stream.items[6].text == "Please approve the prompt with Touch ID.")
	check("stream: thought titles prefer first bold heading then first words", stream.items[2].title == "Find the caller"
		and stream.items[4].title == "First words without a heading")
	check("stream: redacted thought has a title without text", stream.items[5].title == "Thinking" and stream.items[5].text == nil)
	check("stream: error stub marks call without inventing output or times", stream.items[3].failed == true
		and stream.items[3].out == nil and stream.items[3].started == nil and stream.items[3].full == "a.ts")
	check("stream: prompt and whole flag", stream.prompt == "First prompt" and stream.whole and stream.started == 100 and stream.omitted == 0)
	stream.items[1].text = "mutated"
	check("stream: accessor copies item rows", (Transcript.stream(pane) :: C.Stream).items[1].text == "I will check.")
	check("stream: transcript has no jobs", Transcript.jobs(pane) == nil)
	-- With entry times, a call starts at its message and ends at its result;
	-- the newest call with no result yet is the one that runs (own pane: the
	-- checks below go on from this pane's memo).
	local tpane = 9040
	Transcript.parse(tpane, {
		{ type = "message", timestamp = "2026-11-07T01:00:00.000Z", message = { role = "user", content = "Go" } },
		{ type = "message", timestamp = "2026-11-07T01:00:02.000Z", message = { role = "assistant", stopReason = "toolUse", content = {
			{ type = "toolCall", id = "s1", name = "bash", arguments = { command = "sleep 3" } },
		} } },
		{ type = "message", timestamp = "2026-11-07T01:00:05.000Z", message = { role = "toolResult", toolCallId = "s1" } },
		{ type = "message", timestamp = "2026-11-07T01:00:06.000Z", message = { role = "assistant", stopReason = "toolUse", content = {
			{ type = "toolCall", id = "s2", name = "bash", arguments = { command = "sleep 4" } },
		} } },
	}, nil, 200)
	local timed = (Transcript.stream(tpane) :: C.Stream).items
	check("stream: a call's result ends it at the result's time", timed[1].ended ~= nil and timed[1].ended - timed[1].started == 3)
	check("stream: a call with no result yet has started and runs", timed[2].started ~= nil and timed[2].ended == nil)
	Transcript.parse(tpane, { msg("toolResult", nil, { toolCallId = "s2" }) }, { at = 201 }, 201)
	local untimed = (Transcript.stream(tpane) :: C.Stream).items[2]
	check("stream: a result with no time still ends its call", untimed.ended == untimed.started)
	Transcript.forget(tpane)
	local parts = {}
	for i = 1, 65 do table.insert(parts, { type = "text", text = tostring(i) }) end
	facts = Transcript.parse(pane, { msg("assistant", parts, { stopReason = "toolUse" }) }, facts, 101)
	stream = Transcript.stream(pane) :: C.Stream
	check("stream: keeps newest 60 and counts omitted items", #stream.items == 60 and stream.omitted == 11
		and stream.items[1].text == "6" and stream.items[60].text == "65")
	facts = Transcript.parse(pane, { msg("user", "Next prompt") }, facts, 102)
	stream = Transcript.stream(pane) :: C.Stream
	check("stream: prompt resets items and omitted count", #stream.items == 0 and stream.omitted == 0 and stream.prompt == "Next prompt" and stream.whole)
	local form = '<form><select name="push"></select><input type="checkbox" name="to"><textarea name="notes"></textarea><input type=password name=token></form>'
	local function ask(id: string): any
		return msg("assistant", { { type = "toolCall", id = id, name = "ask", arguments = { html = form } } }, { stopReason = "toolUse" })
	end
	local answers = { { name = "push", question = "Push?", answer = "Other: after CI" }, { name = "to", question = "Publish to", answer = "npm, GitHub" },
		{ name = "notes", question = "Notes", answer = "line one\nline two" }, { name = "skip", question = "Announce", answer = "" },
		{ name = "token", question = "Token", answer = "hunter2" } }
	Transcript.parse(pane, { ask("q1"), msg("toolResult", nil, { toolCallId = "q1", toolName = "ask", details = { answers = answers } }) }, facts, 102)
	stream = Transcript.stream(pane) :: C.Stream
	local got = stream.answers or {}
	check("stream: an ask's answers keep each question and answer as omp shows them", #got == 5 and got[1].question == "Push?"
		and got[1].answer == "Other: after CI" and got[2].answer == "npm, GitHub" and got[3].answer == "line one\nline two"
		and got[4].answer == "" and stream.prompt == "Next prompt")
	check("stream: the answers know how many of the turn's items came before them", stream.answers_after == 0)
	check("stream: a password field's answer is masked", got[5].answer == "•••••••")
	Transcript.parse(pane, { ask("q2"), msg("toolResult", nil, { toolCallId = "q2", toolName = "ask", isError = true, details = {} }) }, facts, 102)
	check("stream: a cancelled ask keeps the last answers", #((Transcript.stream(pane) :: C.Stream).answers or {}) == 5)
	Transcript.parse(pane, { msg("toolResult", nil, { toolCallId = "unseen", toolName = "ask", details = { answers = { answers[1] } } }) }, facts, 102)
	check("stream: a result whose call was not read shows nothing (its passwords are unknown)", #((Transcript.stream(pane) :: C.Stream).answers or {}) == 5)
	local function ended(id: string, text: string): any
		return msg("toolResult", { { type = "text", text = text } }, { toolCallId = id, toolName = "ask", isError = true, details = {} })
	end
	Transcript.parse(pane, { ask("q2b"), ended("q2b", "Ask input was cancelled") }, facts, 102)
	stream = Transcript.stream(pane) :: C.Stream
	check("stream: an ask an omp exit ended is no cancel of yours", #(stream.answers or {}) == 5 and stream.answers_cancelled == nil)
	Transcript.parse(pane, { ask("q2c"), ended("q2c", "Ask tool was cancelled by the user") }, facts, 102)
	stream = Transcript.stream(pane) :: C.Stream
	check("stream: an ask you cancelled shows as cancelled, with no answers", stream.answers ~= nil and #stream.answers == 0
		and stream.answers_cancelled == true and stream.answers_at ~= nil)
	Transcript.parse(pane, { ask("q3"), msg("toolResult", nil, { toolCallId = "q3", toolName = "ask",
		details = { question = "Old omp?", selectedOptions = { "A" }, customInput = "mine" } }) }, facts, 102)
	got = (Transcript.stream(pane) :: C.Stream).answers or {}
	check("stream: an omp before HTML forms gives the same rows", #got == 1 and got[1].question == "Old omp?" and got[1].answer == "A, Other: mine"
		and (Transcript.stream(pane) :: C.Stream).answers_cancelled == nil)
	Transcript.parse(pane, { msg("assistant", { { type = "text", text = "Two fonts are missing." }, { type = "toolCall", id = "q4", name = "ask", arguments = { html = form } } }, { stopReason = "toolUse" }),
		msg("toolResult", nil, { toolCallId = "q4", toolName = "ask", details = { question = "Old omp?", selectedOptions = { "A" }, customInput = "mine" } }),
		msg("assistant", { { type = "text", text = "Installed." }, { type = "toolCall", id = "r4", name = "read", arguments = { path = "a" } } }, { stopReason = "toolUse" }) }, facts, 102)
	stream = Transcript.stream(pane) :: C.Stream
	check("stream: what omp does after your answers does not move them", stream.answers_after == 1 and #stream.items == 3, tostring(stream.answers_after))
	local function answer_feed(started: number, answers: any?): any
		return { pid = 2, bound_at = 2, rev = started, turn = { working = false, started_at = started, prompt = "Next prompt",
			items = {}, answers = answers }, tools = {}, tools_full_omitted = true, subagents = {} }
	end
	Transcript.adopt_feed(pane, answer_feed(100), true)
	got = (Transcript.stream(pane) :: C.Stream).answers or {}
	check("stream: a feed whose size guard omitted answers takes the transcript's answers of its turn", #got == 1 and got[1].answer == "A, Other: mine")
	Transcript.adopt_feed(pane, answer_feed(101), false)
	check("stream: and keeps them over a changed revision", #((Transcript.stream(pane) :: C.Stream).answers or {}) == 1)
	Transcript.adopt_feed(pane, answer_feed(103), false)
	check("stream: answers from before the feed's turn began are not its own", (Transcript.stream(pane) :: C.Stream).answers == nil)
	Transcript.adopt_feed(pane, answer_feed(100, {}), false)
	check("stream: a writer that sends answers is trusted when it has none", #((Transcript.stream(pane) :: C.Stream).answers or {}) == 0)
	-- The host's JSON arrays carry a protected metatable (tern.json).
	local sealed = setmetatable({ { question = "Q", answer = "A" } }, { __metatable = "array" })
	local adopted = pcall(Transcript.adopt_feed, pane, answer_feed(100, sealed), false)
	check("stream: a feed's answers array with a protected metatable is copied", adopted
		and ((Transcript.stream(pane) :: C.Stream).answers or {})[1].answer == "A")
	Transcript.parse(pane, { msg("user", "Next prompt") }, facts, 102)
	check("stream: a new prompt clears the answers", (Transcript.stream(pane) :: C.Stream).answers == nil)
	Transcript.parse(pane, { { gap = "line" } }, facts, 103)
	check("stream: cut line makes whole false", not (Transcript.stream(pane) :: C.Stream).whole)
	Transcript.parse(pane, { { gap = "read" }, msg("assistant", { { type = "text", text = "Tail" } }) }, nil, 104)
	stream = Transcript.stream(pane) :: C.Stream
	check("stream: mid-file read has unknown prompt and whole false", not stream.whole and stream.prompt == nil and #stream.items == 1)
	Transcript.parse(pane, { msg("assistant", { { type = "thinking", thinking = string.rep("x", 2000) } }) }, nil, 105)
	stream = Transcript.stream(pane) :: C.Stream
	check("stream: bounded thought and title", utf8.len(stream.items[1].text :: string) == 1200
		and utf8.len(stream.items[1].title :: string) == 120 and not stream.whole)
	local value: any = { pid = 1, bound_at = 1, rev = 1, turn = { working = true, started_at = 90,
		prompt = "Feed prompt", items = { { k = "call", id = "c", name = "bash", out = "Output", started = 91 } },
		items_omitted = 7, items_whole = true, answers = { { question = "Q", answer = "A" } }, answers_at = 92, answers_after = 8 }, tools = {},
		jobs = { { id = "bg_1", label = "Tests", status = "running", started = 80 } },
		subagents = { { name = "Worker", state = "done", started_at = 70, ended_at = 89 } } }
	Transcript.adopt_feed(pane, value)
	stream = Transcript.stream(pane) :: C.Stream
	check("stream: feed maps all turn fields", stream.prompt == "Feed prompt" and stream.started == 90
		and stream.whole and stream.omitted == 7 and stream.items[1].out == "Output" and stream.answers_after == 8)
	local jobs = Transcript.jobs(pane) :: { C.Job }
	check("jobs: feed rows map", #jobs == 1 and jobs[1].started == 80)
	jobs[1].label = "mutated"
	check("jobs: accessor copies rows", (Transcript.jobs(pane) :: { C.Job })[1].label == "Tests")
	local subs = Transcript.subagents(pane) :: { C.Subagent }
	check("subagents: feed times map", subs[1].started == 70 and subs[1].ended == 89)
	value.turn.items = nil
	check("stream: older working feed requests transcript detail", Transcript.feed_needs_detail(value))
	Transcript.adopt_feed(pane, value, true)
	check("stream: older feed keeps explicitly read stream detail", (Transcript.stream(pane) :: C.Stream).items[1].out == "Output")
	Transcript.clear_feed(pane)
	check("jobs: revoked feed has no jobs", Transcript.jobs(pane) == nil)
	Transcript.forget(pane)
	check("stream: forget removes stream", Transcript.stream(pane) == nil)
end

-- The feed's size guard can drop `turn.prompt`: once the transcript read the
-- turn, the open card's stream takes the prompt from it again. Only the same
-- turn start restores it: a transcript slice that ends at the previous prompt
-- (a moment before this turn) must not put that prompt on this turn's card.
do
	local pane = 932
	local function read(pane: number)
		Transcript.parse(pane, { { type = "message", message = { role = "user", content = "Shed prompt" } } }, nil, 100)
	end
	local function shed(started: number): any
		return { pid = 1, bound_at = 1, rev = 1, turn = { working = true, started_at = started, items = {},
			hands = {} }, tools = {}, subagents = {} }
	end
	read(pane)
	check("stream: a feed with no prompt asks for the transcript", Transcript.feed_needs_detail(shed(100)))
	Transcript.adopt_feed(pane, shed(100), true)
	check("stream: a prompt the size guard dropped comes from the transcript that read the turn",
		(Transcript.stream(pane) :: C.Stream).prompt == "Shed prompt")
	Transcript.forget(pane)
	read(933)
	Transcript.adopt_feed(933, shed(102.4), true)
	check("stream: a slice that ends at the previous prompt does not put it on the next turn",
		(Transcript.stream(933) :: C.Stream).prompt == nil)
	Transcript.forget(933)
end

-- An omp from before 0.63.0 sends no stream items: each new revision of its
-- feed drops the stream and the host reads the transcript again from the
-- start (host.luau poll_feeds, finish_extract). The open card keeps the stream
-- it had until that read is done.
do
	local pane = 905
	local function msg(role: string, content: any, extra: any?): any
		local message = extra or {}
		message.role, message.content = role, content
		return { type = "message", message = message }
	end
	local function feed(rev: number, started: number): any
		return { pid = 1, bound_at = 1, rev = rev, turn = { working = true, started_at = started }, tools = {}, subagents = {} }
	end
	local turn = {
		msg("user", { { type = "text", text = "Fix the totals" } }),
		msg("assistant", { { type = "text", text = "I will check." }, { type = "toolCall", id = "r1", name = "read", arguments = { path = "a.ts" } } }, { stopReason = "toolUse" }),
	}
	-- Revision 1 and its read, done.
	local first = feed(1, 100)
	Transcript.adopt_feed(pane, first)
	Transcript.parse(pane, turn, nil, 100)
	Transcript.adopt_feed(pane, first, true)
	Transcript.release(pane)
	local function items(): number
		local stream = Transcript.stream(pane)
		return if stream ~= nil then #stream.items else -1
	end
	check("held stream: a finished read shows the whole turn", items() == 2)
	-- Revision 2: the host holds, adopts (the stream goes), then reads from the
	-- start in slices: the first slice is the older part of the file.
	local second = feed(2, 100)
	Transcript.hold(pane, second)
	Transcript.adopt_feed(pane, second, false)
	check("held stream: a new revision keeps the stream while the read starts over", items() == 2)
	Transcript.parse(pane, { { gap = "read" }, msg("assistant", { { type = "text", text = "An older turn" } }) }, nil, 101)
	Transcript.adopt_feed(pane, second, true)
	check("held stream: a read's first slice never shows", items() == 2 and (Transcript.stream(pane) :: C.Stream).items[1].text == "I will check.")
	-- Revision 3 during that read keeps the first hold.
	Transcript.hold(pane, feed(3, 100))
	Transcript.adopt_feed(pane, feed(3, 100), false)
	check("held stream: a second revision during the read keeps it", items() == 2)
	-- The read for revision 3, in two slices.
	local older = Transcript.parse(pane, { { gap = "read" }, msg("assistant", { { type = "text", text = "An older turn" } }) }, nil, 102)
	Transcript.adopt_feed(pane, feed(3, 100), true)
	Transcript.parse(pane, { turn[1], turn[2], msg("assistant", { { type = "text", text = "Found it." } }, { stopReason = "toolUse" }) }, older, 102)
	Transcript.adopt_feed(pane, feed(3, 100), true)
	Transcript.release(pane)
	check("held stream: the read's end shows the new stream", items() == 3)
	-- A new turn holds nothing: the card shows its fill until the read is done.
	Transcript.hold(pane, feed(4, 200))
	Transcript.adopt_feed(pane, feed(4, 200), false)
	check("held stream: a new turn never shows the last turn's stream", Transcript.stream(pane) == nil)
	Transcript.parse(pane, { { gap = "read" }, msg("assistant", { { type = "text", text = "An older turn" } }) }, nil, 201)
	check("held stream: nor the read's first slice", Transcript.stream(pane) == nil)
	Transcript.release(pane)
	-- A feed with items carries the stream itself.
	Transcript.hold(pane, feed(5, 200))
	local current = feed(5, 200)
	current.turn.items = { { k = "text", text = "From the feed" } }
	Transcript.adopt_feed(pane, current, false)
	check("held stream: a feed with items shows them at once", items() == 1 and (Transcript.stream(pane) :: C.Stream).items[1].text == "From the feed")
	Transcript.forget(pane)
end

-- The feed's tool rows over a stream read from the transcript: the read lags
-- the feed (and holds the stream while it starts over), so the call that runs
-- comes from the feed.
do
	local pane = 906
	local function msg(role: string, content: any, extra: any?): any
		local message = extra or {}
		message.role, message.content = role, content
		return { type = "message", timestamp = "2026-11-07T01:00:00.000Z", message = message }
	end
	local T0 = 1794013200 -- 2026-11-07T01:00:00Z
	local function feed(rev: number, started: number, tools: { any }): any
		return { pid = 1, bound_at = 1, rev = rev, turn = { working = true, started_at = started }, tools = tools, subagents = {} }
	end
	local first = feed(1, T0, { { id = "c1", name = "bash", target = "ls", started_at = T0 + 1, ended_at = T0 + 2 } })
	Transcript.adopt_feed(pane, first)
	Transcript.parse(pane, {
		msg("user", { { type = "text", text = "Go" } }),
		msg("assistant", { { type = "toolCall", id = "c1", name = "bash", arguments = { command = "ls" } } }, { stopReason = "toolUse" }),
	}, nil, T0 + 1)
	Transcript.adopt_feed(pane, first, true)
	local items = (Transcript.stream(pane) :: C.Stream).items
	check("feed tools: a call the transcript has not seen end takes the feed's end", #items == 1 and items[1].ended == T0 + 2 and items[1].started == T0 + 1)
	-- Revision 2: a new call runs; the transcript read starts over and holds.
	local second = feed(2, T0, {
		{ id = "c1", name = "bash", target = "ls", started_at = T0 + 1, ended_at = T0 + 2 },
		{ id = "t1", name = "todo", started_at = T0 + 3 },
		{ id = "c2", name = "bash", target = "npm test", full = "npm test", started_at = T0 + 3 },
	})
	Transcript.hold(pane, second)
	Transcript.adopt_feed(pane, second, false)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("feed tools: the running call ends the held stream, todo left out", #items == 2 and items[2].id == "c2" and items[2].started == T0 + 3 and items[2].ended == nil and items[2].target == "npm test")
	-- The call ends before the transcript has it: it stays, ended.
	local ended = feed(3, T0, {
		{ id = "c1", name = "bash", target = "ls", started_at = T0 + 1, ended_at = T0 + 2 },
		{ id = "c2", name = "bash", target = "npm test", started_at = T0 + 3, ended_at = T0 + 9, failed = true },
	})
	Transcript.hold(pane, ended)
	Transcript.adopt_feed(pane, ended, false)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("feed tools: a call that ended before the transcript has it stays, ended", #items == 2 and items[2].id == "c2" and items[2].ended == T0 + 9 and items[2].failed == true)
	-- The feed is lost for a poll (a late heartbeat, a pid check): the host
	-- holds, clears the feed and reads again from the start; the feed comes back.
	Transcript.hold(pane, nil)
	Transcript.clear_feed(pane)
	Transcript.parse(pane, { { gap = "read" }, msg("assistant", { { type = "text", text = "An older turn" } }) }, nil, T0 + 10)
	check("feed tools: a lost feed keeps the stream", Transcript.stream(pane) ~= nil and #(Transcript.stream(pane) :: C.Stream).items == 1)
	local back = feed(4, T0, ended.tools)
	Transcript.hold(pane, back)
	Transcript.adopt_feed(pane, back, false)
	items = (Transcript.stream(pane) :: C.Stream).items
	check("feed tools: the same turn's feed coming back keeps the stream", #items == 2 and items[1].id == "c1" and items[2].id == "c2")
	-- A stream of another turn takes no call of this one.
	local other = feed(3, T0 + 600, { { id = "c9", name = "bash", target = "ls", started_at = T0 + 601 } })
	Transcript.adopt_feed(pane, other, true)
	local stream = Transcript.stream(pane)
	check("feed tools: another turn's stream takes no running call", stream == nil or #stream.items == 1)
	Transcript.forget(pane)
end

-- classify_input: every visible text block of the turn, each labelled by what
-- came just before it; the prompt that started the turn; the end kept.
do
	local function prompt(id: string, text: string): any
		return { type = "message", id = id, message = { role = "user", content = text, attribution = "user" } }
	end
	local function assistant(id: string, content: any, stop: string?): any
		return { type = "message", id = id, message = { role = "assistant", content = content, stopReason = stop or "stop" } }
	end
	local function result(call: string, tool: string): any
		return { type = "message", message = { role = "toolResult", toolCallId = call, toolName = tool } }
	end
	local function listing(input: any): string
		local out = {}
		for _, block in input.blocks do
			table.insert(out, "[" .. block.after .. "] " .. block.text)
		end
		return table.concat(out, " | ")
	end
	local LABEL = C.CLASSIFY.AFTER
	local pane = 931
	local facts = Transcript.parse(pane, {
		prompt("p1", "Pick the database for the ledger."),
		assistant("a1", {
			{ type = "thinking", thinking = "hidden thoughts" },
			{ type = "text", text = "Let me look at the schema." },
			{ type = "toolCall", id = "c1", name = "read", arguments = { path = "schema.sql" } },
		}, "toolUse"),
		result("c1", "read"),
		assistant("a2", {
			{ type = "text", text = "Two options fit." },
			{ type = "thinking", thinking = "more hidden thoughts" },
			{ type = "text", text = "Postgres or SQLite." },
			{ type = "toolCall", id = "c2", name = "ask", arguments = { questions = { { question = "Which one?", options = { "Postgres", "SQLite" } } } } },
		}, "toolUse"),
		result("c2", "ask"),
		assistant("a3", { { type = "text", text = "SQLite it is." }, { type = "toolCall", id = "c3", name = "bash", arguments = { command = "ls" } } }, "toolUse"),
		result("c3", "bash"),
		assistant("a4", { { type = "text", text = "The ledger now uses SQLite. Want a migration?" } }),
		{ type = "custom_message", customType = "ttsr-injection" },
		{ type = "custom_message", customType = "advisor" },
		assistant("a5", { { type = "text", text = "One correction: the file is ledger.db." } }),
		{ type = "message", message = { role = "developer", content = "Continue." } },
		{ type = "message", message = { role = "user", content = "[PILOT session] note", attribution = "agent" } },
		assistant("a6", { { type = "text", text = "Noted." } }),
	}, nil, 200)
	check("classify_input: the turn ended on its last message", facts.turn == "a6")
	local input = Transcript.classify_input(pane, "the user or the system") :: Reasons.ClassifyInput
	check("classify_input: the opening is the prompt that started the turn, with its sender", input ~= nil and input.opening == "Pick the database for the ledger." and input.who == "the user or the system")
	check("classify_input: every text block in order, labelled by what came before it, no thinking and no tool calls",
		listing(input) == "[" .. LABEL.opening .. "] Let me look at the schema."
			.. " | [" .. LABEL.tools .. "] Two options fit."
			.. " | [" .. LABEL.own .. "] Postgres or SQLite."
			.. " | [" .. LABEL.answer .. "] SQLite it is."
			.. " | [" .. LABEL.tools .. "] The ledger now uses SQLite. Want a migration?"
			.. " | [a rule check and an advisor review] One correction: the file is ledger.db."
			.. " | [an omp reminder and another agent's message] Noted.",
		listing(input))
	check("classify_input: the blocks are the fold's, not the replies' (text before tool calls is read)", #input.blocks == 7 and #(Transcript.turn_replies(pane) :: { C.Reply }) == 3)
	local function marks(input: any): string
		local out = {}
		for _, block in input.blocks do
			table.insert(out, if block.woke then "W" else "-")
		end
		return table.concat(out)
	end
	check("classify_input: another agent's message marks the next block as after a message that answers waits", marks(input) == "------W", marks(input))

	-- A background job's result answers a wait, through tool calls before the
	-- next text; a rule check does not.
	Transcript.parse(9311, {
		prompt("w1", "Clean the NAS."),
		assistant("w2", { { type = "text", text = "Its result will arrive here when it finishes." } }),
		{ type = "custom_message", customType = "ttsr-injection" },
		assistant("w3", { { type = "text", text = "Fixed the rule." } }),
		{ type = "custom_message", customType = "async-result" },
		assistant("w4", { { type = "toolCall", id = "wc", name = "bash", arguments = { command = "ls" } } }, "toolUse"),
		result("wc", "bash"),
		assistant("w5", { { type = "text", text = "Option A is set up and working." } }),
	}, nil, 200)
	local woke = Transcript.classify_input(9311, "x") :: Reasons.ClassifyInput
	check("classify_input: a job's result marks the next text block, tool results between or not", marks(woke) == "--W", marks(woke))

	-- A hidden message of a kind with no label, and a stop hook (no entry).
	Transcript.parse(932, {
		prompt("q1", "Go."), assistant("q2", { { type = "text", text = "Done." } }),
		{ type = "custom_message", customType = "mystery-kind" },
		assistant("q3", { { type = "text", text = "Second." } }),
		assistant("q4", { { type = "text", text = "Third." } }),
	}, nil, 200)
	local hidden = Transcript.classify_input(932, "another agent") :: Reasons.ClassifyInput
	check("classify_input: an unknown hidden kind is a hidden system message; no entry means its own earlier text",
		listing(hidden) == "[" .. LABEL.opening .. "] Done. | [" .. LABEL.hidden .. "] Second. | [" .. LABEL.own .. "] Third." and hidden.who == "another agent", listing(hidden))

	-- A message that is a plain string, and an empty prompt.
	Transcript.parse(933, { prompt("s1", "Hi."), { type = "message", id = "s2", message = { role = "assistant", content = "Plain text answer.", stopReason = "stop" } } }, nil, 200)
	check("classify_input: a message whose content is a string is one block", listing(Transcript.classify_input(933, "x") :: any) == "[" .. LABEL.opening .. "] Plain text answer.")

	-- Reading in two steps gives the same blocks.
	local entries: { any } = {
		prompt("t1", "Go."), assistant("t2", { { type = "text", text = "First." }, { type = "toolCall", id = "tc", name = "read", arguments = { path = "x" } } }, "toolUse"),
		result("tc", "read"), assistant("t3", { { type = "text", text = "Second?" } }),
	}
	local part = Transcript.parse(934, { entries[1], entries[2] }, nil, 200)
	Transcript.parse(934, { entries[3], entries[4] }, part, 201)
	check("classify_input: a read in two steps gives the same blocks", listing(Transcript.classify_input(934, "x") :: any) == "[" .. LABEL.opening .. "] First. | [" .. LABEL.tools .. "] Second?")

	-- The end is kept at LIMIT.classify_text: early blocks drop, the first kept one is cut.
	local big = string.rep("a", 15000)
	local huge = Transcript.parse(935, {
		prompt("u1", "Go."), assistant("u2", { { type = "text", text = big }, { type = "toolCall", id = "uc", name = "read", arguments = { path = "x" } } }, "toolUse"),
		result("uc", "read"), assistant("u3", { { type = "text", text = string.rep("b", 9000) .. "END" } }),
		}, nil, 200)
	local kept = Transcript.classify_input(935, "x") :: Reasons.ClassifyInput
	local total = 0
	for _, block in kept.blocks do total += utf8.len(block.text) :: number end
	check("classify_input: at most LIMIT.classify_text characters, the end kept",
		huge.turn == "u3" and total == C.LIMIT.classify_text and #kept.blocks == 2 and kept.blocks[1].after == LABEL.opening and utf8.len(kept.blocks[1].text) == C.LIMIT.classify_text - 9003
		and string.sub(kept.blocks[2].text, -3) == "END")
	local memory = 0
	for _, block in (Transcript.classify_input(935, "x") :: Reasons.ClassifyInput).blocks do memory += 1 end
	check("classify_input: a turn of many blocks keeps memory bounded", (function(): boolean
		local list: { any } = { prompt("m1", "Go.") }
		for i = 1, 40 do
			table.insert(list, assistant("m" .. (i + 1), { { type = "text", text = string.rep("z", 3000) }, { type = "toolCall", id = "mc" .. i, name = "read", arguments = { path = "x" } } }, "toolUse"))
			table.insert(list, result("mc" .. i, "read"))
		end
		table.insert(list, assistant("mend", { { type = "text", text = "The end." } }))
		Transcript.parse(936, list, nil, 200)
		local got = Transcript.classify_input(936, "x") :: Reasons.ClassifyInput
		local chars = 0
		for _, block in got.blocks do chars += utf8.len(block.text) :: number end
		return chars == C.LIMIT.classify_text and got.blocks[#got.blocks].text == "The end."
	end)())

	-- No final text, or the turn never ended in text: nothing to classify.
	Transcript.parse(937, { prompt("n1", "Go."), assistant("n2", { { type = "toolCall", id = "nc", name = "read", arguments = { path = "x" } } }) }, nil, 200)
	check("classify_input: a turn that ended with no text gives nil", Transcript.classify_input(937, "x") == nil)
	check("classify_input: an unknown pane gives nil", Transcript.classify_input(9999, "x") == nil)

	-- A gap read: the prompt is unknown, so the opening is empty.
	Transcript.parse(938, { { gap = "read" }, assistant("g1", { { type = "text", text = "Late." } }) }, nil, 200)
	check("classify_input: a read that began mid-turn has no opening", (Transcript.classify_input(938, "x") :: Reasons.ClassifyInput).opening == "")

	-- With the feed and no transcript read: the replies stand in as the blocks.
	local reply = "The fix is ready. Tell me if you want it."
	local value: any = {
		pid = 11, bound_at = 10, rev = 1, updated_at = 100, heartbeat_s = 60,
		turn = {
			started_at = 90, working = false, hands = {}, prompt = "Fix it, please.",
			replies = { { tail = reply, chars = utf8.len(reply) }, { tail = "Second.", chars = 7, after = { "ttsr-injection" } } },
			last = { id = "fix", at = 99, stop = "stop", final_chars = 4, final_tail = "Fine", after = { "advisor", "async-result" } },
		},
		tools = {}, subagents = {},
	}
	Transcript.adopt_feed(939, value)
	local fed = Transcript.classify_input(939, "the user or the system") :: Reasons.ClassifyInput
	check("classify_input: a feed's prompt is the opening", fed ~= nil and fed.opening == "Fix it, please.")
	check("classify_input: a feed's replies are the blocks (the first after the opening, later ones after their hidden kinds)",
		listing(fed) == "[" .. LABEL.opening .. "] " .. reply .. " | [a rule check] Second. | [an advisor review and a background job result] Fine", listing(fed))
	check("blocks_ready: a feed alone has only the replies' ends, so the host reads the transcript first", Transcript.blocks_ready(939) == false and Transcript.blocks_ready(931) == true)
	check("classify_input: a feed's reply after a job's result is marked, one after a rule check is not", marks(fed) == "--W", marks(fed))
	local old_feed = table.clone(value)
	old_feed.rev = 2
	old_feed.turn = { started_at = 90, working = false, last = { id = "fix", at = 99, stop = "stop", final_chars = 4, final_tail = "Fine" } }
	Transcript.adopt_feed(940, old_feed)
	local bare = Transcript.classify_input(940, "x") :: Reasons.ClassifyInput
	check("classify_input: a feed with no prompt gives an empty opening, and one reply is one block", bare.opening == "" and listing(bare) == "[" .. LABEL.opening .. "] Fine")
	-- A transcript read of the same turn gives the fold's whole blocks over the feed's replies.
	Transcript.parse(939, {
		prompt("f0", "Fix it, please."), assistant("f1", { { type = "text", text = "Looking." }, { type = "toolCall", id = "fc", name = "read", arguments = { path = "x" } } }, "toolUse"),
		result("fc", "read"), assistant("fix", { { type = "text", text = "Fine" } }),
	}, nil, 201)
	value.rev = 2
	Transcript.adopt_feed(939, value, true)
	local both = Transcript.classify_input(939, "x") :: Reasons.ClassifyInput
	check("classify_input: once the transcript fold has read the feed's message, its blocks stand in", listing(both) == "[" .. LABEL.opening .. "] Looking. | [" .. LABEL.tools .. "] Fine", listing(both))
	check("blocks_ready: once the fold reached the feed's last message, the classifier reads the text written between tool calls",
		Transcript.blocks_ready(939) and #both.blocks == 2 and both.blocks[1].text == "Looking." and both.blocks[2].text == "Fine")
	-- A transcript that stops short of the feed's message gives no blocks: the feed's reply ends serve (the host logs it).
	local short_feed = table.clone(value)
	short_feed.rev = 3
	short_feed.turn = table.clone(value.turn)
	short_feed.turn.last = { id = "later", at = 120, stop = "stop", final_chars = 4, final_tail = "Late" }
	Transcript.adopt_feed(939, short_feed, true)
	local stale = Transcript.classify_input(939, "x") :: Reasons.ClassifyInput
	check("blocks_ready: a fold that has not reached the feed's message is not used", Transcript.blocks_ready(939) == false and stale.blocks[#stale.blocks].text == "Late")
	-- A working feed needed transcript detail; its final revision needs none, but
	-- the retained offset goes on: the later slice must go on with the fold that
	-- read up to it (the host passes a previous), else the turn's earlier blocks
	-- are lost and the classifier would see only what came after the offset.
	local function sequence(pane_id: number, keep_fold: boolean): (boolean, Reasons.ClassifyInput)
		local feed_value: any = {
			pid = 11, bound_at = 10, rev = 1, updated_at = 100, heartbeat_s = 60,
			turn = { started_at = 90, working = false, hands = {}, prompt = "Pick the database.",
				last = { id = "fin", at = 99, stop = "stop", final_chars = 21, final_tail = "Please decide: A or B?" } },
			tools = {}, subagents = {},
		}
		local first_slice = Transcript.parse(pane_id, {
			prompt("s0", "Pick the database."),
			assistant("s1", { { type = "text", text = "I need a decision first." }, { type = "toolCall", id = "sc", name = "read", arguments = { path = "x" } } }, "toolUse"),
			result("sc", "read"),
		}, nil, 100)
		Transcript.adopt_feed(pane_id, feed_value)
		-- The next slice begins where the first stopped.
		Transcript.parse(pane_id, { assistant("fin", { { type = "text", text = "Please decide: A or B?" } }) }, if keep_fold then { at = 101 } else nil, 101)
		Transcript.adopt_feed(pane_id, feed_value, true)
		local input = Transcript.classify_input(pane_id, "x") :: Reasons.ClassifyInput
		local ready = Transcript.blocks_ready(pane_id)
		Transcript.forget(pane_id)
		return ready, input
	end
	local whole_ready, whole_turn = sequence(941, true)
	check("a read that goes on with its fold gives the whole turn: the earlier request is read", whole_ready and #whole_turn.blocks == 2 and whole_turn.blocks[1].text == "I need a decision first." and whole_turn.opening == "Pick the database.")
	local lost_ready, lost = sequence(942, false)
	check("a fold started again from the offset is not the whole turn: not ready, the feed's replies serve", not lost_ready and #lost.blocks == 1 and lost.blocks[1].text == "Please decide: A or B?")
	Transcript.adopt_feed(943, { pid = 11, bound_at = 10, rev = 1, updated_at = 100, heartbeat_s = 60,
		turn = { started_at = 90, working = false, hands = {}, last = { id = "fin", at = 99, stop = "stop", final_chars = 4, final_tail = "Done" } }, tools = {}, subagents = {} })
	Transcript.parse(943, { assistant("fin", { { type = "text", text = "Done" } }) }, nil, 101)
	Transcript.adopt_feed(943, { pid = 11, bound_at = 10, rev = 2, updated_at = 101, heartbeat_s = 60,
		turn = { started_at = 90, working = false, hands = {}, last = { id = "fin", at = 99, stop = "stop", final_chars = 4, final_tail = "Done" } }, tools = {}, subagents = {} }, true)
	check("blocks_ready: a fold that never saw the turn's prompt is not ready, even at the feed's last message", Transcript.blocks_ready(943) == false)
	Transcript.forget(943)
	for _, pane_id in { 931, 932, 933, 934, 935, 936, 937, 938, 939, 940 } do
		Transcript.forget(pane_id)
	end
end

-- omp's restore after a process exit (2026-11-19, a real session): the
-- pending ask ends ("Ask input was cancelled"), an empty aborted message
-- follows, and omp runs the same call again (the reader's `tool_start`). The
-- form waits once more, so the card can answer it in place.
do
	local pane = 77
	local html = '<form><fieldset><legend>Update Tern?</legend><label><input type="radio" name="action" value="hold" checked> Hold</label><label><input type="radio" name="action" value="upgrade"> Update</label></fieldset></form>'
	local id = "call_1|fc_2"
	local entries = {
		{ type = "message", message = { role = "assistant", stopReason = "toolUse", content = { { type = "toolCall", id = id, name = "ask", arguments = { html = html } } } } },
		{ type = "tool_start", toolName = "ask", toolCallId = id },
		{ type = "message", message = { role = "toolResult", toolCallId = id, toolName = "ask", isError = true, content = { { type = "text", text = "Ask input was cancelled" } } } },
		{ type = "message", message = { role = "assistant", content = {}, stopReason = "aborted", errorMessage = "Previous OMP process exited before completing the turn." } },
	}
	local ended = Transcript.parse(pane, entries, nil, 100)
	check("resume: the cancelled call holds no form until it runs again", Transcript.ask_form(pane) == nil and ended.dialog == nil)
	local other = Transcript.parse(pane, { { type = "tool_start", toolName = "ask", toolCallId = "another" } }, ended, 101)
	check("resume: another call's start opens nothing", Transcript.ask_form(pane) == nil and other.dialog == nil)
	local again = Transcript.parse(pane, { { type = "tool_start", toolName = "ask", toolCallId = id } }, other, 102)
	check("resume: the same call run again waits with its form", Transcript.ask_form(pane) ~= nil)
	-- A questions ask (omp before HTML forms) gets its dialog back too.
	local qid = "call_q"
	local q = { type = "message", message = { role = "assistant", stopReason = "toolUse", content = { { type = "toolCall", id = qid, name = "ask", arguments = { questions = { { question = "Ship it?", options = { "Yes", "No" } } } } } } } }
	local cut = Transcript.parse(pane, { q, { type = "message", message = { role = "toolResult", toolCallId = qid, toolName = "ask", isError = true, content = {} } } }, again, 102)
	local back = Transcript.parse(pane, { { type = "tool_start", toolName = "ask", toolCallId = qid } }, cut, 102)
	check("resume: a questions ask run again has its dialog back", cut.dialog == nil and back.dialog ~= nil and back.dialog.question == "Ship it?", show(back.dialog))
	id = qid
	Transcript.parse(pane, { { type = "message", message = { role = "toolResult", toolCallId = id, toolName = "ask", details = { answers = {} } } } }, again, 103)
	check("resume: its answer closes it", Transcript.ask_form(pane) == nil)
	Transcript.forget(pane)
end

-- An agent that posts its findings with `write out://…` and then asks with a
-- form that has no text: the asking card shows the post, then any text
-- of the ask's own message. A failed write, another path and an answered
-- call's posts are not shown with the next call.
do
	local pane = 78
	local form = '<form><fieldset><legend>Gate 1</legend><label><input type="radio" name="spine" value="keep" checked> Keep</label></fieldset></form>'
	local function msg(content: { any }): any
		return { type = "message", message = { role = "assistant", stopReason = "toolUse", content = content } }
	end
	local function call(id: string, name: string, args: any): any
		return { type = "toolCall", id = id, name = name, arguments = args }
	end
	local function res(id: string, name: string, err: boolean?): any
		return { type = "message", message = { role = "toolResult", toolCallId = id, toolName = name, isError = err } }
	end
	local findings = "## Findings\n\nThe spine holds."
	local facts = Transcript.parse(pane, {
		{ type = "message", message = { role = "user", content = "Run the gate." } },
		msg({ call("w0", "write", { path = "/tmp/notes.md", content = "Not a post." }) }), res("w0", "write"),
		msg({ call("w1", "write", { path = "out://gate-1.md", content = findings }) }), res("w1", "write"),
		msg({ call("w2", "write", { path = "out://broken.md", content = "Never shown." }) }), res("w2", "write", true),
		msg({ call("e1", "edit", { input = "x" }) }), res("e1", "edit"),
		{ type = "message", timestamp = "2026-11-22T13:50:00.500Z", message = { role = "assistant", stopReason = "toolUse", content = { call("a1", "ask", { html = form }) } } },
	}, nil, 100)
	local said, said_at = Transcript.ask_text(pane)
	check("ask posts: a textless ask shows the turn's out:// post", said == findings, show(said))
	check("ask posts: the text carries when omp wrote the call", said_at ~= nil and math.abs((said_at :: number) - 1795355400.5) < 0.01, show(said_at))
	facts = Transcript.parse(pane, { res("a1", "ask"), msg({ { type = "text", text = "One more choice." }, call("a2", "ask", { html = form }) }) }, facts, 101)
	check("ask posts: an answered call's post does not come back with the next", Transcript.ask_text(pane) == "One more choice.", show(Transcript.ask_text(pane)))
	facts = Transcript.parse(pane, {
		res("a2", "ask"),
		{ type = "message", timestamp = "2026-11-22T13:51:00.000Z", message = { role = "assistant", stopReason = "toolUse",
			content = { call("w3", "write", { path = "out://gate-2.md", content = "Second post." }) } } }, res("w3", "write"),
		msg({ { type = "text", text = "See the post." }, call("a3", "ask", { html = form }) }),
	}, facts, 102)
	check("ask posts: the post comes first, then the ask's own text", Transcript.ask_text(pane) == "Second post.\n\nSee the post.", show(Transcript.ask_text(pane)))
	local posts = Transcript.ask_posts(pane) or {}
	check("ask posts: the same text as its posts, each with its time, the ask's own message last",
		#posts == 2 and posts[1].text == "Second post." and posts[1].at == 1795355460 and posts[1].own == nil and posts[1].said == nil
		and posts[2].text == "See the post." and posts[2].own == true, show(posts))
	facts = Transcript.parse(pane, { res("a3", "ask") }, facts, 103)
	check("ask posts: an answered call shows nothing", Transcript.ask_text(pane) == nil)
	check("ask posts: an answered call has no posts", Transcript.ask_posts(pane) == nil)
	facts = Transcript.parse(pane, {
		msg({ call("w4", "write", { path = "out://old.md", content = "Old turn." }) }), res("w4", "write"),
		{ type = "message", message = { role = "user", content = "Next." } },
		msg({ call("a4", "ask", { html = form }) }),
	}, facts, 104)
	check("ask posts: a new prompt drops the last turn's posts", Transcript.ask_text(pane) == nil, show(Transcript.ask_text(pane)))
	-- Posts past the card's limit lose their end; the ask's own text stays
	-- whole, under the roster's cut, which counts bytes (two-byte "é").
	local big = string.rep("é", 20000)
	Transcript.parse(pane, {
		res("a4", "ask"),
		msg({ call("w5", "write", { path = "out://big1.md", content = big }) }), res("w5", "write"),
		msg({ call("w6", "write", { path = "out://big2.md", content = big }) }), res("w6", "write"),
		msg({ { type = "text", text = "Pick one of the two." }, call("a5", "ask", { html = form }) }),
	}, facts, 105)
	local clipped = Transcript.ask_text(pane) or ""
	check("ask posts: long posts leave the ask's own text whole, under the card's byte limit",
		string.sub(clipped, -#"…\n\nPick one of the two.") == "…\n\nPick one of the two." and #clipped < C.LIMIT.full_text
		and utf8.len(clipped) ~= nil, show(#clipped))
	local cut = Transcript.ask_posts(pane) or {}
	check("ask posts: the post the cut falls in ends in an ellipsis, the ask's own post stays whole",
		#cut == 3 and cut[1].text == big and string.sub(cut[2].text, -#"…") == "…" and cut[3].text == "Pick one of the two."
		and cut[3].own == true, show(#cut))
	facts = Transcript.parse(pane, {
		{ type = "message", message = { role = "user", content = "Another gate." } },
		msg({
			call("w7", "write", { path = "out://ok.md", content = big }),
			call("w8", "write", { path = "out://broken.md", content = big }),
			{ type = "text", text = "Keep this?" }, call("a6", "ask", { html = form }),
		}),
	}, nil, 106)
	facts = Transcript.parse(pane, { res("w7", "write"), res("w8", "write", true) }, facts, 107)
	local kept = Transcript.ask_posts(pane) or {}
	check("ask posts: a late failure drops only the failed, clipped write from the open question",
		#kept == 2 and kept[1].text == big and kept[2].own == true and Transcript.ask_text(pane) == big .. "\n\nKeep this?")
	facts = Transcript.parse(pane, {
		res("a6", "ask"), msg({ call("w9", "write", { path = "out://broken.md", content = "Not sent." }), call("a7", "ask", { html = form }) }),
	}, facts, 108)
	Transcript.parse(pane, { res("w9", "write", true) }, facts, 109)
	check("ask posts: losing the only write leaves the form without a post",
		Transcript.ask_posts(pane) == nil and Transcript.ask_text(pane) == nil and Transcript.ask_form(pane) ~= nil)
	Transcript.forget(pane)
end

-- An agent that says what it found in the messages between its tool calls
-- and then asks with a form and no text: the asking card shows that text,
-- oldest first, with any `out://` post in its place and the ask's own text
-- last. An answer, and the newest LIMIT.posts, bound what comes back.
do
	local pane = 79
	local form = '<form><label><input type="radio" name="done" value="yes"> Done</label></form>'
	local function msg(content: { any }): any
		return { type = "message", message = { role = "assistant", stopReason = "toolUse", content = content } }
	end
	local function text(t: string): any
		return { type = "text", text = t }
	end
	local function call(id: string, name: string, args: any): any
		return { type = "toolCall", id = id, name = name, arguments = args }
	end
	local function res(id: string, name: string): any
		return { type = "message", message = { role = "toolResult", toolCallId = id, toolName = name } }
	end
	local facts = Transcript.parse(pane, {
		{ type = "message", message = { role = "user", content = "Why is the clipboard flaky?" } },
		msg({ text("Before the ask."), call("b0", "bash", { command = "log show" }) }), res("b0", "bash"),
		msg({ call("a0", "ask", { html = form }) }), res("a0", "ask"),
		msg({ text("`blueutil` hung on a prompt."), call("b1", "bash", { command = "blueutil" }) }), res("b1", "bash"),
		msg({ { type = "thinking", thinking = "hidden" }, call("b2", "bash", { command = "true" }) }), res("b2", "bash"),
		msg({ text("I check the screen."), call("w1", "write", { path = "out://shot.md", content = "The prompt." }) }), res("w1", "write"),
		msg({ call("a1", "ask", { html = form }) }),
	}, nil, 100)
	check("ask context: a textless ask shows the text the turn wrote since the last answer, a post in its place",
		Transcript.ask_text(pane) == "`blueutil` hung on a prompt.\n\nI check the screen.\n\nThe prompt.", show(Transcript.ask_text(pane)))
	facts = Transcript.parse(pane, {
		res("a1", "ask"),
		msg({ text("The link recovered."), call("b3", "bash", { command = "log" }) }), res("b3", "bash"),
		msg({ text("Final test, please."), call("a2", "ask", { html = form }) }),
	}, facts, 101)
	check("ask context: the ask's own text comes last, after the earlier text",
		Transcript.ask_text(pane) == "The link recovered.\n\nFinal test, please.", show(Transcript.ask_text(pane)))
	local many: { any } = { res("a2", "ask") }
	for i = 1, C.LIMIT.posts + 2 do
		table.insert(many, msg({ text("step " .. i), call("s" .. i, "bash", { command = "true" }) }))
		table.insert(many, res("s" .. i, "bash"))
	end
	table.insert(many, msg({ call("a3", "ask", { html = form }) }))
	facts = Transcript.parse(pane, many, facts, 102)
	local said = Transcript.ask_text(pane) or ""
	check("ask context: only the newest LIMIT.posts texts come back",
		string.sub(said, 1, 7) == "step 3\n" and string.sub(said, -#("step " .. (C.LIMIT.posts + 2))) == "step " .. (C.LIMIT.posts + 2), show(said))
	-- An `out://` post outlasts the message texts after it, to the count
	-- and to the card's bytes.
	local kept: { any } = { res("a3", "ask"),
		msg({ call("w2", "write", { path = "out://findings.md", content = "The findings." }) }), res("w2", "write") }
	for i = 1, C.LIMIT.posts + 1 do
		table.insert(kept, msg({ text("note " .. i), call("n" .. i, "bash", { command = "true" }) }))
		table.insert(kept, res("n" .. i, "bash"))
	end
	table.insert(kept, msg({ call("a4", "ask", { html = form }) }))
	facts = Transcript.parse(pane, kept, facts, 103)
	said = Transcript.ask_text(pane) or ""
	check("ask context: an out:// post outlasts LIMIT.posts message texts after it",
		string.sub(said, 1, 13) == "The findings." and string.find(said, "note 1\n", 1, true) == nil
		and string.sub(said, -#("note " .. (C.LIMIT.posts + 1))) == "note " .. (C.LIMIT.posts + 1), show(said))
	-- As before message texts came: the newest LIMIT.posts posts, the
	-- newest last and whole.
	local full: { any } = { res("a4", "ask") }
	for i = 1, C.LIMIT.posts do
		table.insert(full, msg({ call("p" .. i, "write", { path = "out://p" .. i .. ".md", content = string.rep("p", 8192) }) }))
		table.insert(full, res("p" .. i, "write"))
	end
	table.insert(full, msg({ call("p9", "write", { path = "out://last.md", content = "Last post." }) }))
	table.insert(full, res("p9", "write"))
	table.insert(full, msg({ call("a4b", "ask", { html = form }) }))
	facts = Transcript.parse(pane, full, facts, 103)
	said = Transcript.ask_text(pane) or ""
	check("ask context: the newest of LIMIT.posts + 1 posts shows whole",
		string.sub(said, -#"Last post.") == "Last post." and #said < C.LIMIT.full_text, show(#said))
	local long = string.rep("x", 33000)
	facts = Transcript.parse(pane, {
		res("a4b", "ask"),
		msg({ text(long), call("l1", "bash", { command = "true" }) }), res("l1", "bash"),
		msg({ text(long), call("l2", "bash", { command = "true" }) }), res("l2", "bash"),
		msg({ call("w3", "write", { path = "out://short.md", content = "Short post." }) }), res("w3", "write"),
		msg({ call("a5", "ask", { html = form }) }),
	}, facts, 104)
	said = Transcript.ask_text(pane) or ""
	check("ask context: long message texts give way to an out:// post in the card's bytes",
		string.sub(said, -#"Short post.") == "Short post." and #said < C.LIMIT.full_text, show(#said))
	-- An ask answer the reader cut at the line cap ends the posts before it;
	-- any other capped line (a long tool result) keeps them.
	local cap = C.TIME.progress_line_bytes
	local answer = '{"type":"message","id":"q9","message":{"role":"toolResult","toolCallId":"a6","toolName":"ask","content":"' .. string.rep("y", cap)
	local result = '{"type":"message","id":"r9","message":{"role":"toolResult","toolCallId":"g0","toolName":"bash","content":"' .. string.rep("z", cap)
	local stubs = Transcript.advance("@@ 5000000 1:2 5000000 0 0\n" .. string.sub(answer, 1, cap + 1) .. "\n" .. string.sub(result, 1, cap + 1) .. "\n",
		5000000, Transcript.start("/tmp/s.jsonl"))
	check("ask context: a capped ask answer is told from another capped tool result",
		stubs[1] == '{"gap":"answer"}' and stubs[2] == '{"gap":"line"}', show(stubs))
	-- An ask call's entry over the line cap stays whole because the card
	-- needs its form.
	local long_ask = '{"type":"message","message":{"role":"assistant","content":[{"type":"thinking","thinking":"' .. string.rep("t", cap)
		.. '"},{"type":"toolCall","id":"a9","name":"ask","arguments":{"html":"<form></form>"}}]}}'
	local kept = Transcript.advance("@@ 5000000 1:2 5000000 0 0\n" .. long_ask .. "\n", 5000000, Transcript.start("/tmp/s.jsonl"))
	check("ask context: an ask call's entry over the line cap stays whole", kept[1] == long_ask, show(#(kept[1] or "")))
	facts = Transcript.parse(pane, {
		res("a5", "ask"),
		msg({ text("Kept over a long result."), call("g0", "bash", { command = "true" }) }),
		{ gap = "line" },
		msg({ text("Before the answer."), call("a6", "ask", { html = form }) }),
	}, facts, 105)
	check("ask context: a capped tool result keeps the posts before it",
		Transcript.ask_text(pane) == "Kept over a long result.\n\nBefore the answer.", show(Transcript.ask_text(pane)))
	facts = Transcript.parse(pane, {
		msg({ text("Not shown."), call("g1", "bash", { command = "true" }) }), res("g1", "bash"),
		{ gap = "answer" },
		msg({ text("After the answer."), call("a7", "ask", { html = form }) }),
	}, facts, 106)
	check("ask context: a capped ask answer drops the posts before it",
		Transcript.ask_text(pane) == "After the answer.", show(Transcript.ask_text(pane)))
	Transcript.forget(pane)
end

-- An ask made from an `eval` cell: the transcript holds only the cell's
-- code. The card's form comes from the file beside the session file or
-- from the code if the cell defines it. The cell's result is the answer.
do
	local pane = 79
	local form = '<form><p>Mark each.</p><fieldset><legend>1. notes.md</legend><p>11 Nov · reach: one project</p><label>Verdict <select name="v1"><option>keep</option><option>undo</option></select></label></fieldset></form>'
	local read_path: string? = nil
	local was = Transcript.read_file
	Transcript.read_file = function(path: string): string?
		read_path = path
		return form
	end
	Transcript.set_sessions({ [pane] = "/s/2026-11-25T16-20-35Z_x.jsonl" })
	local function cell(id: string, code: string): any
		return { type = "message", message = { role = "assistant", stopReason = "toolUse", content = {
			{ type = "toolCall", id = id, name = "eval", arguments = { language = "js", code = code } } } } }
	end
	local function done(id: string): any
		return { type = "message", message = { role = "toolResult", toolCallId = id, toolName = "eval", details = { language = "js" } } }
	end
	local facts = Transcript.parse(pane, {
		{ type = "message", message = { role = "user", content = "Sample the files." } },
		cell("e0", "print(1)"), done("e0"),
		cell("e1", 'const f = await read("local://4.log"); const r = await tool.ask({html: f.trim()}); return r;'),
	}, nil, 100)
	local spec = Transcript.ask_form(pane)
	check("eval ask: the form comes from the local:// file the cell read",
		spec ~= nil and read_path == "/s/2026-11-25T16-20-35Z_x/local/4.log", show(read_path))
	check("eval ask: a fieldset's field carries its legend and the text above it",
		spec ~= nil and spec.fields[1].section == "1. notes.md" and #spec.fields[1].lead == 1 and spec.fields[1].lead[1].kind == "text"
			and spec.fields[1].lead[1].text == "11 Nov · reach: one project",
		show(spec and spec.fields[1].lead))
	facts = Transcript.parse(pane, { done("e1") }, facts, 101)
	check("eval ask: the cell's result answers it", Transcript.ask_form(pane) == nil)
	facts = Transcript.parse(pane, { cell("e2", "await tool.ask({ html: `" .. form .. "` })") }, facts, 102)
	local literal = Transcript.ask_form(pane)
	check("eval ask: a form written in the cell needs no file", literal ~= nil and #literal.fields == 1)
	Transcript.parse(pane, { done("e2"), cell("e3", "await tool.ask({ html: form })") }, facts, 103)
	check("eval ask: a form held in a variable gives no form", Transcript.ask_form(pane) == nil)
	Transcript.read_file = was
	Transcript.set_sessions({})
	Transcript.forget(pane)
end

-- An ask you cancel ends omp's turn: its result is the cancel, then an empty
-- aborted message. The open card shows what the ask said and its form in
-- place of the final message the turn never wrote (Transcript.cancelled_ask).
do
	local pane = 51402
	local form = '<form><p>Both rules match billing mail.</p><fieldset><legend>Which rule wins?</legend>'
		.. '<label><input type="radio" name="r" value="a"> Invoices</label><label><input type="radio" name="r" value="b"> Vendors</label></fieldset></form>'
	local function entry(ts: string, message: any): any
		return { type = "message", timestamp = "2026-12-08T15:" .. ts .. ".000Z", message = message }
	end
	local function asked(ts: string, id: string, text: string?): any
		local content: { any } = {}
		if text ~= nil then table.insert(content, { type = "text", text = text }) end
		table.insert(content, { type = "toolCall", id = id, name = "ask", arguments = { html = form } })
		return entry(ts, { role = "assistant", stopReason = "toolUse", content = content })
	end
	local function result(ts: string, id: string, text: string): any
		return entry(ts, { role = "toolResult", toolCallId = id, toolName = "ask", isError = true, details = {}, content = { { type = "text", text = text } } })
	end
	local function aborted(ts: string): any
		return entry(ts, { role = "assistant", stopReason = "aborted", content = {} })
	end
	local facts = Transcript.parse(pane, {
		entry("00:00", { role = "user", content = "Fix the mail rules." }),
		asked("01:00", "q1", "I checked both rules."),
		result("02:00", "q1", "Ask tool was cancelled by the user"),
		aborted("02:01"),
	}, nil, 200)
	local got = Transcript.cancelled_ask(pane)
	check("cancelled ask: the finished turn has no final message", Transcript.finished(pane) and Transcript.full_final_text(pane) == nil)
	check("cancelled ask: it keeps what the ask said and its form",
		got ~= nil and got.said == "I checked both rules." and got.form ~= nil and got.form.fields[1].question == "Which rule wins?"
			and #got.form.fields[1].options == 2 and got.form.tabs[1].parts ~= nil and got.at ~= nil, show(got and got.said))
	facts = Transcript.parse(pane, {
		entry("03:00", { role = "user", content = "Ask me again." }),
		asked("04:00", "q2", nil),
		result("05:00", "q2", "Ask input was cancelled"),
		aborted("05:01"),
	}, facts, 300)
	check("cancelled ask: an ask an omp exit ended is no cancel of yours", Transcript.cancelled_ask(pane) == nil)
	facts = Transcript.parse(pane, {
		entry("06:00", { role = "user", content = "Once more." }),
		asked("07:00", "q3", nil),
		result("08:00", "q3", "Ask tool was cancelled by the user"),
		aborted("08:01"),
	}, facts, 400)
	got = Transcript.cancelled_ask(pane)
	check("cancelled ask: an ask that said nothing still gives its form", got ~= nil and got.said == nil and got.form ~= nil)
	facts = Transcript.parse(pane, { entry("09:00", { role = "user", content = "Pick Invoices." }) }, facts, 500)
	check("cancelled ask: a new prompt ends it", Transcript.cancelled_ask(pane) == nil)
	Transcript.parse(pane, {
		entry("10:00", { role = "assistant", stopReason = "stop", content = { { type = "text", text = "Invoices wins now." } } }),
	}, facts, 600)
	check("cancelled ask: a turn that ends in a message has none", Transcript.cancelled_ask(pane) == nil)
	-- A read that lost the next turn's start never shows the earlier cancel.
	facts = Transcript.parse(pane, {
		entry("11:00", { role = "user", content = "Try again." }),
		asked("12:00", "q4", "Said."),
		result("13:00", "q4", "Ask tool was cancelled by the user"),
		aborted("13:01"),
	}, facts, 700)
	check("cancelled ask: a cancel shows before a gap", Transcript.cancelled_ask(pane) ~= nil)
	facts = Transcript.parse(pane, { { gap = "read" }, aborted("14:01") }, nil, 800)
	check("cancelled ask: a read that lost the turn's start shows none", Transcript.cancelled_ask(pane) == nil)
	Transcript.forget(pane)
	-- An ask with nothing the card can draw (a swipe deck) keeps the bubble.
	Transcript.parse(pane, {
		entry("15:00", { role = "user", content = "Triage." }),
		entry("16:00", { role = "assistant", stopReason = "toolUse", content = { { type = "text", text = "Three cards." },
			{ type = "toolCall", id = "d1", name = "ask", arguments = { html = "<form><booldeck><card name=\"a\"><p>A?</p></card></booldeck></form>" } } } }),
		result("17:00", "d1", "Ask tool was cancelled by the user"),
		aborted("17:01"),
	}, nil, 900)
	check("cancelled ask: an ask with no form or question to draw gives none", Transcript.cancelled_ask(pane) == nil)
	Transcript.forget(pane)
end

-- The feed's form file (FEED.md §4.10) gives the open ask's form before the
-- transcript does. Its call alone decides when the host reads it again.
do
	local pane = 80
	local form = '<form><fieldset><legend>Send it?</legend><label><input type="radio" name="send" value="yes"> Yes</label></fieldset></form>'
	check("feed ask: a new call is due", Transcript.feed_ask_due(pane, "c1", 100))
	Transcript.feed_ask(pane, "c1", nil, 100)
	check("feed ask: a file that did not read is read again after 5 s",
		not Transcript.feed_ask_due(pane, "c1", 104) and Transcript.feed_ask_due(pane, "c1", 105))
	check("feed ask: no form while the file did not read", Transcript.ask_form(pane) == nil)
	Transcript.feed_ask(pane, "c1", form, 105)
	local spec = Transcript.ask_form(pane)
	check("feed ask: the file's form, with no transcript read",
		spec ~= nil and #spec.fields == 1 and spec.fields[1].section == "Send it?", show(spec and spec.fields[1]))
	check("feed ask: a form that read is not read again", not Transcript.feed_ask_due(pane, "c1", 200) and Transcript.ask_form(pane) == spec)
	-- The transcript holds c1's result while the feed still names c1: its
	-- form is no longer the open ask's. omp's restore runs it again: it is.
	local ended = Transcript.parse(pane, { { type = "message", message = { role = "toolResult", toolName = "ask", toolCallId = "c1" } } }, nil, 200)
	check("feed ask: no form for a call the transcript saw end", Transcript.ask_form(pane) == nil)
	Transcript.parse(pane, { { type = "tool_start", toolName = "ask", toolCallId = "c1" } }, ended, 200)
	check("feed ask: the form again once omp runs that call again", Transcript.ask_form(pane) == spec)
	check("feed ask: the next call and the ask's end are due",
		Transcript.feed_ask_due(pane, "c2", 200) and Transcript.feed_ask_due(pane, nil, 200))
	-- A cell asks while a later `ask` of its batch waits for it: the card is
	-- the cell's, not the ask's.
	local both = 81
	Transcript.parse(both, { { type = "message", message = { role = "assistant", content = { { type = "toolCall", id = "c9", name = "ask", arguments = { html = form } } } } } }, nil, 100)
	Transcript.feed_ask(both, "c9", form, 100)
	check("feed ask: a cell's card does not take a waiting ask's form", Transcript.ask_form(both, "x@cell/cell#1#5-a-b") == nil)
	Transcript.feed_ask(both, "tool-1", form, 100, "cell#1")
	check("feed ask: it takes the cell's", Transcript.ask_form(both, "x@cell/cell#1#5-a-b") ~= nil)
	Transcript.feed_ask(both, "yield-to-ask:e1", form, 100)
	check("feed ask: a closing question's form shows while a cell runs, not for a call", Transcript.ask_form(both, "x@cell/cell#1#5-a-b") ~= nil
		and Transcript.ask_form(both, "x@call/c1") == nil)
	-- The transcript already holds the next ask while the feed still names
	-- the last one: the transcript's form.
	local newer = '<form><fieldset><legend>Hold it?</legend><label><input type="radio" name="hold" value="yes"> Yes</label></fieldset></form>'
	Transcript.parse(pane, { { type = "message", message = { role = "assistant", stopReason = "toolUse", content = {
		{ type = "toolCall", id = "c2", name = "ask", arguments = { html = newer } } } } } }, nil, 201)
	local next_spec = Transcript.ask_form(pane)
	check("feed ask: a newer open call in the transcript wins over the feed's last one",
		next_spec ~= nil and next_spec.fields[1].section == "Hold it?", show(next_spec and next_spec.fields[1]))
	Transcript.feed_ask(pane, nil, nil, 202)
	check("feed ask: once the feed shows no ask, the transcript's form stays",
		Transcript.ask_form(pane) == next_spec and not Transcript.feed_ask_due(pane, nil, 203))
	Transcript.forget(pane)
end

-- An `eval` cell's ask when the cell builds its form in a Python f-string:
-- the transcript holds only the cell's code, so the form comes from the
-- feed's form file, which names the cell (`cell`) as well as the ask's call.
do
	local pane = 81
	local form = '<form><fieldset><legend>Icon for the changed-files count</legend><label><input type="radio" name="icon" value="files" checked> files</label><label><input type="radio" name="icon" value="doc"> doc</label></fieldset></form>'
	local code = 'rows = "".join(rows_of(names))\nhtml = f"<form>{rows}</form>"\nr = await tool.ask({"html": html})'
	local facts = Transcript.parse(pane, { { type = "message", message = { role = "assistant", stopReason = "toolUse", content = {
		{ type = "toolCall", id = "e1", name = "eval", arguments = { language = "py", code = code } } } } } }, nil, 100)
	check("eval feed ask: a form the cell builds is not in the transcript", Transcript.ask_form(pane) == nil)
	-- A closing question's form has no call: one the transcript still holds open
	-- (a cell in the background) does not hide it (omp/FEED.md §4.10).
	Transcript.feed_ask(pane, "yield-to-ask:ab12", form, 99)
	check("feed ask: a closing question's form passes an open call", Transcript.ask_form(pane, "dock/composer/ask/0@reply/main/9#1") ~= nil)
	check("feed ask: but is never the form of a call's ask", Transcript.ask_form(pane, "dock/composer/ask/0@call/toolu_2") == nil and Transcript.ask_form(pane) == nil)
	Transcript.parse(82, {}, nil, 100)
	Transcript.feed_ask(82, "toolu_1", form, 99)
	check("feed ask: a call's ask takes that call's form alone", Transcript.ask_form(82, "x@call/toolu_1") ~= nil and Transcript.ask_form(82, "x@call/toolu_2") == nil)
	check("feed ask: the first mark of the id counts", Transcript.ask_form(82, "x@call/a@reply/b") == nil)
	Transcript.forget(82)
	Transcript.feed_ask(pane, "js-ask-1", form, 100, "e1")
	local spec = Transcript.ask_form(pane)
	check("eval feed ask: the form file of the cell's ask gives the form",
		spec ~= nil and #spec.fields == 1 and spec.fields[1].section == "Icon for the changed-files count", show(spec and spec.fields[1]))
	facts = Transcript.parse(pane, { { type = "message", message = { role = "toolResult", toolCallId = "e1", toolName = "eval",
		details = { language = "py", async = { state = "running", jobId = "eval-py", type = "eval" } } } } }, facts, 100)
	check("eval feed ask: the form stays while the cell runs on in the background", Transcript.ask_form(pane) == spec)
	Transcript.parse(pane, { { type = "message", message = { role = "toolResult", toolCallId = "e1", toolName = "eval", details = { language = "py" } } } }, facts, 101)
	check("eval feed ask: no form once the cell ended, while the feed still names it", Transcript.ask_form(pane) == nil)
	Transcript.forget(pane)
end

do
	local pane = 51401
	local locked = { __metatable = "protected" }
	local message = setmetatable({ kind = "text", text = "A visible message" }, locked)
	local job = setmetatable({ id = "probe", label = "Read a file", state = "running" }, locked)
	Transcript.adopt_feed(pane, { pid = 7, bound_at = 100, rev = 1, tools = {}, subagents = {},
		turn = { started_at = 102, working = true, items = { message } }, jobs = { job } })
	local stream, jobs = Transcript.stream(pane), Transcript.jobs(pane)
	check("protected feed messages and jobs remain visible",
		stream ~= nil and stream.items[1].text == "A visible message" and jobs ~= nil and jobs[1].id == "probe")
	local handoffs = setmetatable({ { id = "send", to = 16, at = 101 } }, locked)
	local steers = setmetatable({ { id = "reply", from_pane = 17, from_title = "Sender", expects_reply = false } }, locked)
	local facts = Transcript.parse(pane, {}, { at = 102, handoffs = handoffs, steers = steers }, 103)
	check("protected saved handoffs and messages survive the next fold",
		facts.handoffs ~= nil and facts.handoffs[1].id == "send" and facts.steers ~= nil and facts.steers[1].id == "reply")
	Transcript.forget(pane)
end

-- parse: the user's to-do edit and /clear --------------------------------------

do
	local todo_line = lines_of(todo_basic)[10]
	local edit = '{"type":"custom","customType":"user_todo_edit","data":{"phases":[{"name":"Work","tasks":[{"content":"One","status":"completed"}]}]},"id":"e1"}'
	local edited = Transcript.parse(61, decode({ todo_line, edit }), nil, 100)
	check("a user_todo_edit entry replaces the list", edited.progress ~= nil and edited.progress.total == 1 and edited.progress.done == 1, show(edited.progress))

	local asked = '{"type":"message","id":"u1","message":{"role":"user","content":"Old prompt.","attribution":"user"}}'
	local reply = '{"type":"message","id":"a1","message":{"role":"assistant","content":[{"type":"text","text":"Which one?"}],"stopReason":"stop"}}'
	local prev = Transcript.parse(62, decode({ asked, edit, reply }), nil, 100)
	prev.reason = { kind = "asks", source = "rules" }
	local facts = Transcript.parse(62, decode({ '{"type":"reset_boundary"}' }), prev, 101)
	check("/clear empties the conversation and its reason", facts.turn == nil and facts.text == nil and facts.reason == nil
		and facts.turn_started == nil and facts.cleared == "" and Transcript.final_text(62) == nil and Transcript.finished(62), show(facts))
	check("/clear keeps the to-do list", facts.progress ~= nil and facts.progress.total == 1 and Transcript.tasks(62) ~= nil)
	local next_turn = Transcript.parse(62, decode({ asked }), facts, 102)
	check("the mark holds through the next prompt", next_turn.cleared == "", show(next_turn.cleared))
	local bare = '{"type":"message","id":"a2","message":{"role":"assistant","content":[{"type":"toolCall","id":"c","name":"read","arguments":{}}],"stopReason":"toolUse"}}'
	local said = '{"type":"message","id":"a3","message":{"role":"assistant","content":[{"type":"text","text":"Reading it."},{"type":"toolCall","id":"d","name":"read","arguments":{}}],"stopReason":"toolUse"}}'
	local working = Transcript.parse(62, decode({ bare, said }), next_turn, 103)
	check("and shows the turn's own text", working.cleared == "Reading it.", show(working.cleared))
	local done = Transcript.parse(62, decode({ reply }), working, 104)
	check("a reply with text ends the mark", done.cleared == nil)
end

-- A command omp moved to the background has a result at once: it says nothing
-- about how the command ends; its `async-result` does.
do
	local Steps = require("../lib/steps")
	local function run(pane: number, status: string?)
		local entries: { any } = {
			{ type = "message", id = "u1", message = { role = "user", content = "Run the tests." } },
			{ type = "message", id = "a1", timestamp = "2026-12-25T10:00:01.000Z", message = { role = "assistant", stopReason = "toolUse", content = {
				{ type = "toolCall", id = "c1", name = "bash", arguments = { command = "bun test", async = true } } } } },
			{ type = "message", timestamp = "2026-12-25T10:00:02.000Z", message = { role = "toolResult", toolCallId = "c1", details = { async = { state = "running", jobId = "bg_1" } } } },
		}
		if status ~= nil then
			table.insert(entries, { type = "custom_message", customType = "async-result", timestamp = "2026-12-25T10:10:00.000Z", details = { jobs = { { jobId = "bg_1", status = status } } } })
		end
		local facts = Transcript.parse(pane, entries, nil, 100)
		local work = Transcript.work(pane)
		return Steps.outcome(facts.step), (work :: any).failed
	end
	local running = run(9401)
	check("a test run in the background gives no result", running == nil, show(running))
	local passed = run(9402, "completed")
	check("its completed job is a pass", passed == "tests pass", show(passed))
	local item = (Transcript.stream(9402) :: any).items[1]
	check("the job's end does not move the call's end", item.job_end ~= nil and item.job_end > item.ended, show(item))
	local failed, n = run(9403, "failed")
	check("its failed job is a failure, counted once", failed == "tests fail" and n == 1, show({ failed, n }))
	local cancelled = run(9404, "cancelled")
	check("a cancelled job leaves the tests unknown", cancelled == nil, show(cancelled))
end

-- One edit call names its files in its input's headers: all of them count.
do
	local Steps = require("../lib/steps")
	local function edit(pane: number, input: string): any
		local facts = Transcript.parse(pane, {
			{ type = "message", id = "u1", message = { role = "user", content = "Fix it." } },
			{ type = "message", id = "a1", timestamp = "2026-12-25T10:00:01.000Z", message = { role = "assistant", stopReason = "toolUse", content = {
				{ type = "toolCall", id = "c1", name = "edit", arguments = { input = input } } } } },
			{ type = "message", timestamp = "2026-12-25T10:00:02.000Z", message = { role = "toolResult", toolCallId = "c1" } },
		}, nil, 100)
		return { facts.step and facts.step.files, Steps.words(facts.tool :: any) }
	end
	for i, case in {
		{ "@@:open src/a.ts\n@@:find\nx\n@@:rep\ny", 1, "Editing a.ts" },
		{ "@@:open src/a.ts\n@@:find\n\\@@:open no.ts\n@@:rep\ny\n@@:open \"my file.ts\"\n@@:find\nx\n@@:rep\ny\n@@:open src/a.ts", 2, "Editing a.ts and 1 more" },
		{ "*** Begin Patch\n*** Update File: a.ts\n*** Move to: b.ts\n*** Delete File: c.ts\n*** Add File: d.ts\n+x\n*** End Patch", 3, "Editing a.ts and 2 more" },
		{ "[src/a.ts#1A2B]\nREM\n[b.ts#3C4D]\nMV c.ts", 2, "Editing a.ts and 1 more" },
		{ "*** Begin Patch\n  *** Update File: a.ts  \n@@\n *** Update File: context.ts\n*** End Patch", 1, "Editing a.ts" },
		{ "@@:open \"caf\\u00e9.ts\"\n@@:find\nx", 1, "Editing café.ts" },
		{ "@@:open all\n@@:open a.ts\n@@:open b.ts All\n@@:open \"c.ts\n@@:open \"d\" x \"e\"", 1, "Editing a.ts" },
	} :: { { any } } do
		local got = edit(9500 + i, case[1])
		check("edit files " .. i, got[1] == case[2] and got[2] == case[3], show(got))
	end
end

-- A header full of spaces takes no quadratic time.
do
	local began = os.clock()
	Transcript.parse(9519, { { type = "message", id = "a1", message = { role = "assistant", stopReason = "toolUse", content = {
		{ type = "toolCall", id = "c1", name = "edit", arguments = { input = "@@:open a" .. string.rep(" ", 40000) .. "b" } } } } } }, nil, 100)
	check("a long header is read fast", os.clock() - began < 1, tostring(os.clock() - began))
end

-- A result omp made for a call that never ran, or cut, is no failure.
do
	local Steps = require("../lib/steps")
	for i, case in {
		{ { __synthetic = true, source = "interrupt_skipped", executed = false }, "Skipped due to queued user message.", "skipped" },
		{ { __synthetic = true, source = "assistant_stop_aborted", executed = false }, "Tool execution was aborted.", "skipped" },
		{ {}, "Tool was not executed because the run was aborted: Interrupted by user.", "skipped" },
		{ { __interrupted = true, source = "interrupt_skipped", execution = "started" }, "Skipped due to queued user message.", "stopped" },
	} :: { { any } } do
		local entries: { any } = { { type = "message", id = "u1", message = { role = "user", content = "Test." } } }
		for n = 1, 3 do
			table.insert(entries, { type = "message", id = "a" .. n, message = { role = "assistant", stopReason = "toolUse", content = {
				{ type = "toolCall", id = "c" .. n, name = "bash", arguments = { command = "bun test" } } } } })
			table.insert(entries, { type = "message", message = { role = "toolResult", toolCallId = "c" .. n, isError = true, details = case[1], content = { { type = "text", text = case[2] } } } })
		end
		local facts = Transcript.parse(9520 + i, entries, nil, 100)
		local step: any = facts.step or {}
		local work: any = Transcript.work(9520 + i)
		local item = (Transcript.stream(9520 + i) :: any).items[1]
		check("never a failure " .. i, step.tests == nil and step.fails == nil and work.failed == 0 and not item.failed and item.halt == case[3],
			show({ Steps.outcome(facts.step), work.failed, item }))
	end
end

T.done()
