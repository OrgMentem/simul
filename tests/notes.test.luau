--!nonstrict
-- Run with: luau tests/notes.test.luau
local Notes = require("../lib/notes")
local T = require("./helpers/check")
local check = T.check

-- The final sentence of the newest answer is the question.
local from, to = Notes.question("First sentence. Which one?")
check("the final question range ends at its last byte", from == 16 and to == 26)
local a, b = Notes.question("First sentence. Which one?  \n")
check("trailing space and line feed stay outside", a == 16 and b == 26)
local none = Notes.question("All done.")
check("a finished answer without a question stays unmarked", none == nil)

local prefix = string.rep("é", 3000) .. ".\n- "
local question = "**Which café?**"
local start, stop = Notes.question(prefix .. question .. string.rep(" ", 3000))
check("a long reply keeps original byte offsets and excludes the list marker", start == #prefix and stop == #prefix + #question)
check("a question outside the tail stays unmarked", Notes.question("Ready?" .. string.rep(" ", 4096)) == nil)

do
	local callback, marked, removed
	local api = { timer = function(_, fn) callback = fn end }
	local agent = { pane = 7, state = "idle", program = "omp", reason_kind = "asks" }
	local session = {}
	local cx = { session = session }
	local outline = { id = "main", c = { { id = "reply", k = "col", p = { chatPart = "reply" } } } }
	local answer = { id = "reply", c = { { id = "answer", k = "md", p = { text = "Ready. Go?" } } } }
	local reads = 0
	function session:surface(_, opts)
		reads += 1
		return { surface = { id = "s:1", role = "omp.session" }, main = if opts.root == "main" then outline else answer }
	end
	function session:annotate(pane, spec)
		if pane == agent.pane then marked = spec end
		return true
	end
	function session:unannotate(pane, id)
		if pane == agent.pane then removed = id end
	end
	Notes.jump(api, agent)
	check("a jump does not read the transcript in the link callback", reads == 0)
	Notes.clear(cx, agent.pane)
	callback(cx)
	check("a new turn cancels a pending highlight", reads == 0 and marked == nil)
	Notes.jump(api, agent)
	outline.more = 1
	callback(cx)
	check("a truncated outline cannot mark an earlier answer", marked == nil)
	outline.more = nil
	Notes.jump(api, agent)
	callback(cx)
	check("the deferred highlight uses the newest question", marked and marked.id == "simul-wait"
		and marked.ranges[1].node == "answer" and marked.ranges[1].from == 7 and marked.ranges[1].to == 10)
	Notes.clear(cx, agent.pane)
	check("a reply removes the visible highlight", removed == "simul-wait")
end

T.done()
