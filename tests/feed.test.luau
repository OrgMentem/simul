-- Run with: luau tests/feed.test.luau
-- Synthetic feeds and injected IO only; no filesystem or process access.
local Feed = require("../lib/feed")

local T = require("./helpers/check")
local check = T.check

local NOW = 1000
local PATH = "/sessions/2026-11-05_alpha.jsonl"
local OTHER = "/sessions/2026-11-05_beta.jsonl"
local function sample(path: string?, pid: number?)
	return {
		schema = 1, writer = "tern-radar-feed", session_id = if path == OTHER then "beta" else "alpha",
		session_file = path or PATH, cwd = "/work", pid = pid or 42, omp_version = "18.16.0",
		bound_at = 900, heartbeat_s = 60, updated_at = NOW, seq = 5, rev = 3, changed_at = 990,
		state = "working", state_since = 980, compacting = false, retrying = false,
		wait = { kind = "ask", label = "Which?", since = 981 },
		run = { started_at = 980, will_continue = false }, step = { index = 2, started_at = 990 },
		turn = { started_at = 980, working = true, prompt_from = "Peer", say = "Checking", say_at = 984.5,
			needs_you = { action = "Approve the Touch ID prompt", at = 984.75 },
			hands = { { to = 7, at = 985, id = "hand7", expects_reply = false }, { to = 8, at = 986, id = "hand8", expects_reply = false } }, steers = {}, answers = {},
			last = { id = "turn-1", at = 970, stop = "stop", text = "Done", final_tail = "Done", final_chars = 4 } },
		dialog = { question = "Which?", options = { "One", "Two" } },
		tool = { name = "read", target = "a.luau", started_at = 991, failed = false },
		tools = { { id = "t1", name = "read", target = "a.luau", full = "read a.luau", failed = false } },
		tools_full_omitted = false,
		todo = { at = 990, progress = { done = 1, total = 2, phase = "Work", phase_i = 1, phase_n = 1, current = "Test" },
			phases = { { name = "Work", tasks = { { content = "Test", status = "in_progress" } } } },
			phases_omitted = false, blocked = { "Need input" } },
		usage = { at = 990, provider = "anthropic", model = "test", input = 10, output = 20,
			cache_read = 100, cache_write = 0, total = 130, cost = 0.1, stop = "stop" },
		cache = { at = 990, provider = "anthropic", model = "test", ttl_measured = 300, ttl_requested = 3600, reset = "model" },
		written_at = 990, context = { tokens = 10000, window = 200000, percent = 5 },
		subagents = { { id = "sub-1", name = "Worker", path = "Worker.jsonl", file = "/sessions/Worker.jsonl",
			agent = "task", invocation = "task", parent_id = "main", depth = 1, state = "running", task = "Read",
			tool = { name = "read", target = "b.luau" }, spawned_at = 980, started_at = 981, updated_at = 990 } },
	}
end

check("complete schema validates", Feed.validate(sample(), PATH) ~= nil)

do
	local function facts(bound_at, name, remote)
		return { feed = { updated_at = NOW, bound_at = bound_at, session_id = name, roles = { default = name }, keys = { of = name }, cycle = { name }, remote = remote } }
	end
	local roles, keys, cycle = Feed.machine_settings({ a = facts(10, "old"), b = facts(20, "new"), c = facts(30, "server", true) }, NOW)
	check("the newest omp of this machine gives the roles, keys and cycle, never one on another host",
		roles.default == "new" and keys.of == "new" and cycle[1] == "new")
	check("an omp on another host alone gives none", Feed.machine_settings({ c = facts(30, "server", true) }, NOW) == nil)
end

-- The newest text's time and the open needs_you request are additive detail:
-- a bad value reads as absent and keeps the feed.
for _, case in {
	{ "turn text time", function(v) v.turn.say_at = "now" end, "say_at" },
	{ "needs_you shape", function(v) v.turn.needs_you = "Approve" end, "needs_you" },
	{ "needs_you action", function(v) v.turn.needs_you = { action = string.rep("x", 161), at = 985 } end, "needs_you" },
	{ "needs_you time", function(v) v.turn.needs_you = { action = "Approve the prompt" } end, "needs_you" },
} do
	local value = sample()
	case[2](value)
	local feed = Feed.validate(value, PATH)
	check("a bad " .. case[1] .. " reads as absent and keeps the feed", feed ~= nil and (feed :: any).turn[case[3]] == nil)
end
do
	local value = sample()
	value.turn.hands = { { to = 7, at = 985 } }
	local feed = Feed.validate(value, PATH)
	local hands = if feed ~= nil then Feed.facts(feed, NOW).handoffs else nil
	check("a current feed accepts and projects a shell delivery without an id", hands ~= nil and hands[1].to == 7
		and hands[1].at == 985 and hands[1].id == nil and hands[1].expects_reply == nil)
end
do
	local value: any = sample()
	value.turn.last.stop, value.turn.last.by_user = "aborted", false
	local feed = Feed.validate(value, PATH)
	check("omp's own abort is no interruption", feed ~= nil and Feed.facts(feed, NOW).stop == nil)
	value.turn.last.by_user = true
	local own = Feed.validate(value, PATH)
	check("an abort you made carries its stop", own ~= nil and Feed.facts(own, NOW).stop == "aborted")
	value.turn.last.by_user = nil
	local legacy = Feed.validate(value, PATH)
	check("an older writer's abort gives no stop", legacy ~= nil and Feed.facts(legacy, NOW).stop == nil)
	value.turn.last.by_user = "yes"
	check("a by_user flag that is not a boolean fails validation", Feed.validate(value, PATH) == nil)
end
-- A failed turn carries its stop and omp's words as the card says them
-- (FEED.md `turn.last.error`); words a transcript read found stay while the
-- feed has none.
do
	local value: any = sample()
	value.turn.last.stop, value.turn.last.error = "error", '429 {"error":{"message":"Rate limited"}}'
	local feed = Feed.validate(value, PATH)
	local facts = if feed ~= nil then Feed.facts(feed, NOW) else nil
	check("a failed turn carries its stop and its words", facts ~= nil and facts.stop == "error" and facts.error == "429: Rate limited", facts and tostring(facts.error))
	value = sample()
	value.turn.last.stop, value.turn.last.error = "error", string.rep("x", 2001)
	local long = Feed.validate(value, PATH)
	local cut = if long ~= nil then Feed.facts(long, NOW) else nil
	check("words over the cap read as absent; the failure stays", cut ~= nil and cut.stop == "error" and cut.error == nil)
	value = sample()
	value.turn.last.stop = "error"
	local legacy = Feed.validate(value, PATH)
	local held = if legacy ~= nil then Feed.facts(legacy, NOW, { at = NOW, turn = "turn-1", turn_at = 970, stop = "error", error = "Overloaded" }) else nil
	check("an older writer's failure keeps the words a read found", held ~= nil and held.stop == "error" and held.error == "Overloaded")
	local other = if legacy ~= nil then Feed.facts(legacy, NOW, { at = NOW, turn = "turn-0", turn_at = 900, stop = "error", error = "Old" }) else nil
	check("an older failure's words do not carry over", other ~= nil and other.error == nil)
	value = sample()
	value.turn.last.error = "stray"
	local done = Feed.validate(value, PATH)
	local fine = if done ~= nil then Feed.facts(done, NOW) else nil
	check("a turn that did not fail has no stop and no words", fine ~= nil and fine.stop == nil and fine.error == nil)
end
do
	local value: any = sample()
	value.sphere_policy = { state = "degraded", reason = "needs_restart" }
	local valid = Feed.validate(value, PATH)
	check("a feed carries the policy state and reason", valid ~= nil
		and valid.sphere_policy.state == "degraded" and valid.sphere_policy.reason == "needs_restart")
	value.sphere_policy = { state = "degraded", reason = "needs_restart", restart = {
		{ item = "skill:spheres-kit", spheres = { "orgmentem", 7 } }, { item = "not an item" }, "junk",
	} }
	local items = Feed.validate(value, PATH)
	local restart = if items ~= nil then items.sphere_policy.restart else nil
	check("a restart keeps each valid item and its sphere names", restart ~= nil and #restart == 1
		and restart[1].item == "skill:spheres-kit" and #restart[1].spheres == 1 and restart[1].spheres[1] == "orgmentem")
	value.sphere_policy = { state = "degraded", reason = "deny_skipped", restart = { { item = "skill:x", spheres = {} } } }
	local other = Feed.validate(value, PATH)
	check("restart items go with needs_restart only", other ~= nil and other.sphere_policy.restart == nil)
	value.sphere_policy = { state = false, reason = "needs_restart" }
	local invalid = Feed.validate(value, PATH)
	check("an invalid policy field does not discard the other feed facts", invalid ~= nil and invalid.sphere_policy == nil)
end
do
	local value = sample()
	value.cache.reset = "miss"
	check("a refresh miss keeps the feed and its last warm request", Feed.validate(value, PATH) ~= nil
		and Feed.obs(value).at == 990 and Feed.obs(value).reset == "miss")
end
check("session suffix", Feed.session_id(PATH) == "alpha")
check("last underscore wins", Feed.session_id("/sessions/time_with_underscores_alpha.jsonl") == "alpha")
check("invalid suffix rejects", Feed.session_id("/sessions/time_bad id.jsonl") == nil)
check("missing suffix rejects", Feed.session_id("/sessions/alpha.jsonl") == nil)
do
	local facts: any = { omp_session = "alpha", turn = "t", last = { model = "m" } }
	local other = Feed.kept(facts, "/sessions/time_beta.jsonl")
	check("what a session last ran on does not show for the next one in its pane", other.last == nil and other.turn == "t" and facts.last ~= nil)
	check("and stays for its own, or while the transcript is not known", Feed.kept(facts, PATH) == facts and Feed.kept(facts, nil) == facts)
end
check("different session path rejects", Feed.validate(sample(), OTHER) == nil)
do
	local value = sample()
	value.role_overrides = { default = "anthropic/claude-fable-5-2" }
	local kept = Feed.validate(value, PATH)
	check("role_overrides pass validation", kept ~= nil and kept.role_overrides.default == "anthropic/claude-fable-5-2")
	local bad = sample()
	bad.role_overrides = "default"
	local read = Feed.validate(bad, PATH)
	check("bad role_overrides read as unknown, the feed stays", read ~= nil and read.role_overrides == nil)
	local auto = sample()
	auto.effort, auto.effort_configured = "high", "auto"
	local both = Feed.validate(auto, PATH)
	check("effort_configured passes beside effort", both ~= nil and both.effort_configured == "auto" and both.effort == "high")
	auto.picks = { { id = "p1", at = NOW } }
	check("an omp that takes picks says so, an older one does not", (Feed.validate(auto, PATH) :: any).picks == true and (Feed.validate(sample(), PATH) :: any).picks == nil)
	auto.pane, auto.context = 7, { tokens = 1, window = 10, thresholds = { warn = 0.2, bad = 0.5 } }
	local ended = Feed.ended(Feed.facts(Feed.validate(auto, PATH) :: any, NOW), "alpha", false).last :: any
	check("and that stays known when its feed ends, with its pane, its pid and the context's steps", ended.picks == 7 and ended.pid == 42 and ended.thresholds.bad == 0.5)
	local odd = sample()
	odd.effort_configured = "max; rm"
	local kept_feed = Feed.validate(odd, PATH)
	check("a bad effort_configured reads as unknown, the feed stays", kept_feed ~= nil and kept_feed.effort_configured == nil)
end

do
	local function extended(): any
		local value = sample()
		value.turn.start_env = { id = "h_1", from_pane = 4, from_title = "Peer; [worker]", expects_reply = true, reply_to = "h-0" }
		value.turn.hands[1] = { to = 7, at = 985, id = "h_2", expects_reply = false, reply_to = "h_1" }
		return value
	end
	local value = extended()
	value.turn.start_env.future = {}
	value.turn.hands[1].future = {}
	check("message additions accept unknown fields", Feed.validate(value, PATH) ~= nil)
	local facts = Feed.facts(value, NOW)
	check("prompt envelope projects unchanged", facts.prompt_env == value.turn.start_env)
	check("hand metadata projects unchanged", facts.handoffs[1].id == "h_2" and facts.handoffs[1].expects_reply == false and facts.handoffs[1].reply_to == "h_1")
	local invalid = {
		function(v) v.turn.start_env = false end,
		function(v) v.turn.start_env.id = "" end,
		function(v) v.turn.start_env.id = string.rep("a", 65) end,
		function(v) v.turn.start_env.id = "has space" end,
		function(v) v.turn.start_env.from_pane = 0 end,
		function(v) v.turn.start_env.from_pane = 1.5 end,
		function(v) v.turn.start_env.from_pane = "4" end,
		function(v) v.turn.start_env.from_title = {} end,
		function(v) v.turn.start_env.expects_reply = nil end,
		function(v) v.turn.start_env.expects_reply = "yes" end,
		function(v) v.turn.start_env.reply_to = "bad/id" end,
		function(v) v.turn.hands[1].id = string.rep("b", 65) end,
		function(v) v.turn.hands[1].id = {} end,
		function(v) v.turn.hands[1].id = "" end,
		function(v) v.turn.hands[1].expects_reply = 1 end,
		function(v) v.turn.hands[1].reply_to = "bad id" end,
	}
	for i, mutate in invalid do
		local bad = extended()
		mutate(bad)
		check("invalid message addition rejects " .. i, Feed.validate(bad, PATH) == nil)
	end
	value.turn.start_env.id = string.rep("a", 64)
	value.turn.start_env.reply_to = nil
	check("maximum id and absent reply validate", Feed.validate(value, PATH) ~= nil)
end


do
	local value: any = sample()
	value.turn.prompt_from = nil
	value.turn.start_irc = { id = "notice:42", from = "423/Review", label = string.rep("界", 200) }
	local steer = { id = "taken", from_pane = 7, from_title = "Lead", expects_reply = true }
	value.turn.steers = { steer }
	check("an IRC turn with a Simul steer validates", Feed.validate(value, PATH) ~= nil)
	local facts = Feed.facts(value, NOW)
	check("IRC origin projects independently from Simul steers", facts.start_irc ~= nil and facts.start_irc.id == "notice:42"
		and facts.start_irc.from == "423/Review" and facts.prompt_env == nil and facts.steers[1] == steer)
	value.turn.start_irc.label = nil
	check("IRC sender label is optional", Feed.validate(value, PATH) ~= nil)
	for _, bad in {
		false, {}, { id = "", from = "423" }, { id = string.rep("x", 65), from = "423" },
		{ id = "valid", from = "" }, { id = "valid", from = string.rep("界", 65) },
		{ id = "valid", from = "423", label = "" }, { id = "valid", from = "423", label = "A\nB" },
		{ id = "valid", from = "423", label = string.rep("界", 201) },
	} do
		value.turn.start_irc = bad
		check("malformed IRC origin rejects the feed", Feed.validate(value, PATH) == nil)
	end
	value.turn.start_irc = { id = "valid", from = "423" }
	value.turn.start_env = steer
	check("an IRC turn cannot also start with a Simul envelope", Feed.validate(value, PATH) == nil)
end

do
	local value: any = sample()
	value.turn.start_env = nil
	value.turn.guest = "Gus"
	check("a guest's turn validates", Feed.validate(value, PATH) ~= nil)
	for _, bad in { false, "", string.rep("x", 65), "A\nB" } :: { any } do
		value.turn.guest = bad
		check("a malformed guest name rejects the feed", Feed.validate(value, PATH) == nil)
	end
end

do
	local steer = { id = "st_1", from_pane = 4, from_title = "Lead", expects_reply = true }
	local value = sample()
	value.turn.steers = { steer }
	check("a steering writer's feed validates", Feed.validate(value, PATH) ~= nil)
	local facts = Feed.facts(value, NOW)
	check("a steer is delivered but does not begin the turn", facts.prompt_env == nil and facts.steers ~= nil and facts.steers[1] == steer)
	local opened = { id = "h_1", from_pane = 9, from_title = "Parent", expects_reply = true }
	value.turn.start_env = opened
	check("start_env names the turn's sender", Feed.facts(value, NOW).prompt_env == opened)
	value.turn.steers = { { id = "bad id", from_pane = 4, from_title = "Lead", expects_reply = true } }
	check("an invalid steer rejects the feed", Feed.validate(value, PATH) == nil)
	value.turn.steers, value.turn.start_env = {}, { id = "h_1", from_pane = 0, from_title = "Parent", expects_reply = true }
	check("an invalid start_env rejects the feed", Feed.validate(value, PATH) == nil)
	-- A turn with no start_env does not carry over its previous sender.
	value.turn.steers, value.turn.start_env = { steer }, nil
	local earlier = { at = NOW - 1, turn_started = value.turn.started_at, prompt_env = steer }
	check("a steering writer's turn carries no earlier sender", Feed.facts(value, NOW, earlier).prompt_env == nil)
end
do
	check("work: absent optional tally validates", Feed.validate(sample(), PATH) ~= nil)
	local value: any = sample()
	value.turn.work = { kinds = { { name = "read", n = 11 }, { name = "bash", n = 2 } },
		calls = 13, failed = 1, thoughts = 3 }
	check("work: whole-turn counts validate beyond the tool trail limit", Feed.validate(value, PATH) ~= nil)
	value.turn.work = { kinds = {}, calls = 0, failed = 0, thoughts = 0 }
	check("work: empty new-turn tally validates", Feed.validate(value, PATH) ~= nil)
	local bad = {
		{ "shape", false },
		{ "missing thoughts", { kinds = {}, calls = 0, failed = 0 } },
		{ "fractional calls", { kinds = {}, calls = 0.5, failed = 0, thoughts = 0 } },
		{ "negative failures", { kinds = {}, calls = 0, failed = -1, thoughts = 0 } },
		{ "infinite thoughts", { kinds = {}, calls = 0, failed = 0, thoughts = math.huge } },
		{ "NaN calls", { kinds = {}, calls = 0 / 0, failed = 0, thoughts = 0 } },
		{ "failed above calls", { kinds = {}, calls = 0, failed = 1, thoughts = 0 } },
		{ "wrong total", { kinds = { { name = "read", n = 1 } }, calls = 2, failed = 0, thoughts = 0 } },
		{ "bad kind shape", { kinds = { "read" }, calls = 1, failed = 0, thoughts = 0 } },
		{ "empty name", { kinds = { { name = "", n = 1 } }, calls = 1, failed = 0, thoughts = 0 } },
		{ "uppercase name", { kinds = { { name = "Read", n = 1 } }, calls = 1, failed = 0, thoughts = 0 } },
		{ "todo", { kinds = { { name = "todo", n = 1 } }, calls = 1, failed = 0, thoughts = 0 } },
		{ "ask", { kinds = { { name = "ask", n = 1 } }, calls = 1, failed = 0, thoughts = 0 } },
		{ "zero kind count", { kinds = { { name = "read", n = 0 } }, calls = 0, failed = 0, thoughts = 0 } },
		{ "fractional kind count", { kinds = { { name = "read", n = 0.5 } }, calls = 0, failed = 0, thoughts = 0 } },
		{ "duplicate kinds", { kinds = { { name = "read", n = 1 }, { name = "read", n = 1 } }, calls = 2, failed = 0, thoughts = 0 } },
		{ "object kinds", { kinds = { read = 2 }, calls = 2, failed = 0, thoughts = 0 } },
	}
	for _, case in bad do
		value.turn.work = case[2]
		check("work: rejects malformed " .. tostring(case[1]), Feed.validate(value, PATH) == nil)
	end
	local kinds = {}
	for i = 1, 32 do table.insert(kinds, { name = "tool" .. i, n = 1 }) end
	value.turn.work = { kinds = kinds, calls = 32, failed = 0, thoughts = 0 }
	check("work: accepts 32 kinds", Feed.validate(value, PATH) ~= nil)
	table.insert(kinds, { name = "tool33", n = 1 })
	value.turn.work.calls = 33
	check("work: rejects more than 32 kinds", Feed.validate(value, PATH) == nil)
end

do
	local value: any = sample()
	check("stream/jobs: absence accepts older writers", Feed.validate(value, PATH) ~= nil)
	value.turn.prompt, value.turn.items_omitted, value.turn.items_whole = "Prompt", 2, true
	value.turn.items = {
		{ k = "text", text = "Message" }, { k = "think", title = "Thinking" },
		{ k = "call", id = "r1", name = "read", full = "a.ts", out = "tail", started = 990, ended = 991, failed = false },
	}
	value.jobs = { { id = "bg_1", kind = "bash", label = "Tests", command = "npm test",
		status = "running", caption = "Checking", started = 990 } }
	check("stream/jobs: valid optional fields", Feed.validate(value, PATH) ~= nil)
	value.turn.prompt_id = "user-3"
	check("a saved prompt names its own entry", (Feed.validate(value, PATH) :: any).turn.prompt_id == "user-3")
	value.turn.prompt_id = string.rep("p", 257)
	check("a long prompt id is absent, never cut to a different entry", (Feed.validate(value, PATH) :: any).turn.prompt_id == nil)
	value.turn.answers_after = 2
	local placed: any = Feed.validate(value, PATH)
	check("stream: the place of the answers", placed ~= nil and placed.turn.answers_after == 2)
	for _, bad in { -1, 0.5, "2" } :: { any } do
		value.turn.answers_after = bad
		placed = Feed.validate(value, PATH)
		check("stream: a bad place of the answers reads as absent: " .. tostring(bad), placed ~= nil and placed.turn.answers_after == nil)
	end
	for _, change in {
		function(v) v.turn.prompt = {} end,
		function(v) v.turn.prompt = string.rep("x", 2001) end,
		function(v) v.turn.items_omitted = -1 end,
		function(v) v.turn.items_omitted = 0.5 end,
		function(v) v.turn.items_whole = "true" end,
		function(v) v.turn.items = false end,
		function(v) v.turn.items = { { k = "unknown" } } end,
		function(v) v.turn.items = { { k = "text", text = {} } } end,
		function(v) v.turn.items = { { k = "text", text = string.rep("x", 2001) } } end,
		function(v) v.turn.items = { { k = "think", title = "Thought", text = string.rep("x", 1201) } } end,
		function(v) v.turn.items = { { k = "think", title = false } } end,
		function(v) v.turn.items = { { k = "call", name = "ask" } } end,
		function(v) v.turn.items = { { k = "call", name = "todo" } } end,
		function(v) v.turn.items = { { k = "call", name = "read", failed = "true" } } end,
		function(v) v.turn.items = { { k = "call", name = "read", started = math.huge } } end,
		function(v) v.turn.items = { { k = "call", name = "read", out = string.rep("x", 601) } } end,
		function(v)
			v.turn.items = {}
			for _ = 1, 61 do table.insert(v.turn.items, { k = "text", text = "x" }) end
		end,
		function(v) v.turn.items = { [2] = { k = "text", text = "hole" } } end,
		function(v) v.jobs = "jobs" end,
		function(v) v.jobs = { { id = "", label = "Job", status = "running" } } end,
		function(v) v.jobs = { { id = "b", label = {}, status = "running" } } end,
		function(v) v.jobs = { { id = "b", label = "Job", status = "done" } } end,
		function(v) v.jobs = { { id = "b", label = "Job", status = "failed", ended = -1 } } end,
		function(v) v.jobs = { { id = "b", label = "Job", status = "running", caption = false } } end,
		function(v)
			v.jobs = {}
			for i = 1, 13 do table.insert(v.jobs, { id = tostring(i), label = "Job", status = "running" }) end
		end,
	} do
		local bad = table.clone(value)
		bad.turn = table.clone(value.turn)
		change(bad)
		check("stream/jobs: malformed optional field rejects payload", Feed.validate(bad, PATH) == nil)
	end
	value.turn.items = { { k = "text", text = string.rep("界", 2000) } }
	check("stream: text limit counts code points", Feed.validate(value, PATH) ~= nil)
end

do
	local value: any = sample()
	check("commands: absence accepts older writers", Feed.validate(value, PATH) ~= nil)
	value.commands = {
		{ name = "hello-ext", source = "extension" },
		{ name = "my-skill", source = "skill" },
		{ name = "fix-tests", source = "prompt" },
	}
	local valid = Feed.validate(value, PATH)
	check("commands: valid rows validate", valid ~= nil and #valid.commands == 3)
	value.commands = {}
	local empty = Feed.validate(value, PATH)
	check("commands: an empty catalog is a valid value", empty ~= nil and empty.commands ~= nil and #empty.commands == 0)
	for _, bad in {
		"commands",
		false,
		{ false },
		{ { name = "", source = "skill" } },
		{ { name = "has space", source = "skill" } },
		{ { name = "/slash", source = "skill" } },
		{ { name = string.rep("a", 65), source = "skill" } },
		{ { name = "ok" } },
		{ { name = "ok", source = "" } },
		{ { name = "ok", source = string.rep("s", 65) } },
		{ [2] = { name = "hole", source = "skill" } },
	} do
		local copy: any = sample()
		copy.commands = bad
		local kept = Feed.validate(copy, PATH)
		check("commands: a bad value drops the field, never the feed", kept ~= nil and kept.commands == nil)
	end
	local many: any = sample()
	many.commands = {}
	for i = 1, 201 do table.insert(many.commands, { name = "c" .. i, source = "skill" }) end
	local kept = Feed.validate(many, PATH)
	check("commands: more than 200 rows drops the field", kept ~= nil and kept.commands == nil)
end

-- omp 19.5's branch move (FEED.md `tree`): additive detail, so a bad value
-- drops the field and never the feed.
do
	local value: any = sample()
	value.tree = { from = "a2c4", to = "a1", at = 1767225720.5, prompt = "Fix the parser" }
	local valid = Feed.validate(value, PATH)
	check("tree: a valid move validates", valid ~= nil and valid.tree.from == "a2c4" and valid.tree.prompt == "Fix the parser")
	value.tree = { from = "a2c4", at = 1767225720.5 }
	valid = Feed.validate(value, PATH)
	check("tree: a move that gave nothing back keeps no prompt", valid ~= nil and valid.tree ~= nil and valid.tree.prompt == nil and valid.tree.to == nil)
	for _, bad in {
		"tree",
		{ at = 1 },
		{ from = "", at = 1 },
		{ from = "has space", at = 1 },
		{ from = string.rep("a", 257), at = 1 },
		{ from = "a", at = "now" },
		{ from = "a", at = 1, to = 7 },
		{ from = "a", at = 1, to = "has space" },
		{ from = "a", at = 1, to = string.rep("b", 257) },
		{ from = "a", at = 1, prompt = string.rep("界", 2001) },
	} do
		local copy: any = sample()
		copy.tree = bad
		local kept = Feed.validate(copy, PATH)
		check("tree: a bad value drops the field, never the feed", kept ~= nil and kept.tree == nil)
	end
end

local malformed = {
	{ "schema", function(v) v.schema = 2 end },
	{ "writer", function(v) v.writer = "other" end },
	{ "session id", function(v) v.session_id = "other" end },
	{ "exact session path", function(v) v.session_file = "/elsewhere/2026-11-05_alpha.jsonl" end },
	{ "missing session path", function(v) v.session_file = nil end },
	{ "pid", function(v) v.pid = 1.5 end },
	{ "nonfinite time", function(v) v.updated_at = math.huge end },
	{ "NaN time", function(v) v.bound_at = 0 / 0 end },
	{ "revision", function(v) v.rev = -1 end },
	{ "heartbeat", function(v) v.heartbeat_s = "60" end },
	{ "state", function(v) v.state = {} end },
	{ "state time", function(v) v.state_since = "now" end },
	{ "flag", function(v) v.retrying = "false" end },
	{ "wait shape", function(v) v.wait = false end },
	{ "wait label", function(v) v.wait.label = {} end },
	{ "wait kind", function(v) v.wait.kind = "mystery" end },
	{ "run shape", function(v) v.run = "working" end },
	{ "run flag", function(v) v.run.will_continue = 1 end },
	{ "step index", function(v) v.step.index = {} end },
	{ "turn shape", function(v) v.turn = {} end },
	{ "turn text", function(v) v.turn.say = {} end },
	{ "steers missing", function(v) v.turn.steers = nil end },
	{ "message destination", function(v) v.turn.hands[1].to = "7" end },
	{ "message time", function(v) v.turn.hands[1].at = "now" end },
	{ "array object", function(v) v.turn.hands = { bad = 1 } end },
	{ "array hole", function(v) v.turn.hands = { [1] = { to = 7, at = 985, id = "hand7", expects_reply = false }, [3] = { to = 8, at = 986, id = "hand8", expects_reply = false } } end },
	{ "last shape", function(v) v.turn.last = 3 end },
	{ "last id", function(v) v.turn.last.id = {} end },
	{ "last stop", function(v) v.turn.last.stop = "toolUse" end },
	{ "last chars", function(v) v.turn.last.final_chars = "4" end },
	{ "last after", function(v) v.turn.last.after = { 3 } end },
	{ "last after kind", function(v) v.turn.last.after = { "" } end },
	{ "replies shape", function(v) v.turn.replies = { "Done" } end },
	{ "replies chars", function(v) v.turn.replies = { { tail = "Done" } } end },
	{ "replies tail", function(v) v.turn.replies = { { tail = string.rep("x", 6001), chars = 6001 } } end },
	{ "replies count", function(v) v.turn.replies = table.create(5, { chars = 0 }) end },
	{ "dialog option", function(v) v.dialog.options = { {} } end },
	{ "dialog size", function(v) v.dialog.options = table.create(9, "x") end },
	{ "tool shape", function(v) v.tool = true end },
	{ "tool failed", function(v) v.tool.failed = "false" end },
	{ "tools full", function(v) v.tools[1].full = {} end },
	{ "tools omission marker missing", function(v) v.tools_full_omitted = nil end },
	{ "tools time", function(v) v.tools[1].ended_at = "now" end },
	{ "todo shape", function(v) v.todo = false end },
	{ "todo progress", function(v) v.todo.progress = {} end },
	{ "todo phase index", function(v) v.todo.progress.phase_i = "one" end },
	{ "todo task shape", function(v) v.todo.phases[1].tasks = { false } end },
	{ "todo blocker", function(v) v.todo.phases[1].tasks[1].blocker = {} end },
	{ "todo blocked", function(v) v.todo.blocked = { false } end },
	{ "usage shape", function(v) v.usage = 1 end },
	{ "usage tokens", function(v) v.usage.cache_read = "100" end },
	{ "cache shape", function(v) v.cache = true end },
	{ "cache ttl", function(v) v.cache.ttl_measured = 500 end },
	{ "cache reset", function(v) v.cache.reset = {} end },
	{ "subagent shape", function(v) v.subagents = { false } end },
	{ "subagent state", function(v) v.subagents[1].state = "mystery" end },
	{ "subagent path", function(v) v.subagents[1].path = {} end },
	{ "subagent tool", function(v) v.subagents[1].tool.target = {} end },
	{ "subagent time", function(v) v.subagents[1].updated_at = "now" end },
}
for _, case in malformed do
	local value = sample()
	case[2](value)
	check("reject malformed " .. case[1], Feed.validate(value, PATH) == nil)
end
-- A bad `context` reads as absent; the feed itself still holds.
local bad_context = {
	{ "context shape", function(v) v.context = true end },
	{ "context tokens", function(v) v.context.tokens = "10000" end },
	{ "context percent", function(v) v.context.percent = 101 end },
	{ "context thresholds shape", function(v) v.context.thresholds = true end },
	{ "context thresholds missing step", function(v) v.context.thresholds = { warn = 0.2 } end },
	{ "context thresholds text", function(v) v.context.thresholds = { warn = "0.2", bad = 0.8 } end },
	{ "context thresholds negative", function(v) v.context.thresholds = { warn = -0.1, bad = 0.8 } end },
	{ "context thresholds above one", function(v) v.context.thresholds = { warn = 0.2, bad = 1.01 } end },
	{ "context thresholds reversed", function(v) v.context.thresholds = { warn = 0.8, bad = 0.2 } end },
	{ "context thresholds nan", function(v) v.context.thresholds = { warn = 0 / 0, bad = 0.8 } end },
	{ "context thresholds infinite", function(v) v.context.thresholds = { warn = 0.2, bad = math.huge } end },
}
for _, case in bad_context do
	local value = sample()
	case[2](value)
	local kept = Feed.validate(value, PATH)
	check("bad " .. case[1] .. " reads as absent, feed kept", kept ~= nil and kept.context == nil and kept.run ~= nil)
end
local nullable = sample()
nullable.wait, nullable.dialog, nullable.tool, nullable.todo = nil, nil, nil, nil
nullable.usage, nullable.cache, nullable.context, nullable.turn.last = nil, nil, nil, nil
nullable.tools, nullable.subagents, nullable.turn.hands = {}, {}, {}
check("optional nested values may be absent", Feed.validate(nullable, PATH) ~= nil)
do
	local value = sample()
	value.state, value.wait.ids = "waiting-for-input", { "0a1b", "ff02" }
	local feed = Feed.validate(value, PATH)
	check("the ids of the open waits are read", feed ~= nil and Feed.waits({ feed = feed }, NOW)[2] == "ff02")
	check("a stale feed tells no waits", Feed.waits({ feed = feed }, NOW + 200) == nil and Feed.waits(nil, NOW) == nil)
	for _, bad in { { {} }, { 5 }, { "not hex" }, {} } do
		value = sample()
		value.wait.ids = bad
		feed = Feed.validate(value, PATH)
		check("bad ids of the waits read as absent, feed kept", feed ~= nil and feed.wait.ids == nil and feed.wait.label == "Which?")
	end
end
local later = sample()
later.turn.last.after = { "ttsr-injection" }
later.turn.replies = { { tail = "Tell me if you want it.", chars = 23 }, { after = {}, tail = "Fine.", chars = 5 } }
check("a later reply's kinds and the turn's earlier replies validate", Feed.validate(later, PATH) ~= nil)

local function rig(persistence: any?)
	local state = { values = {}, reads = 0, decodes = 0, calls = {}, callbacks = {}, mode = "ok" }
	local reader = Feed.new({
		dir = "/feeds",
		load_liveness = if persistence then function()
			persistence.loads += 1
			if persistence.load_error then error("kv unavailable") end
			return persistence.record
		end else nil,
		save_liveness = if persistence then function(record)
			persistence.writes += 1
			if persistence.save_error then error("kv unavailable") end
			persistence.record = record
		end else nil,
		read = function(path, bound)
			state.reads += 1
			check("read bound", bound == 65536)
			if state.mode == "read-error" then error("missing") end
			if state.mode == "oversize" then return string.rep("x", 65537) end
			-- The file's bytes: they differ for each value, and for a broken file.
			return (if state.mode == "decode-error" then "broken" else "") .. path .. "#" .. tostring(state.values[path])
		end,
		decode = function(raw)
			state.decodes += 1
			if state.mode == "decode-error" then error("bad json") end
			return state.values[(string.match(raw, "^(.-)#"))]
		end,
		run = function(argv, options, callback)
			table.insert(state.calls, argv)
			table.insert(state.callbacks, callback)
			check("ps timeout", options.timeout_ms == 2000)
			if state.mode == "spawn-error" then error("spawn failed") end
		end,
	})
	state.values["/feeds/alpha.json"] = sample()
	state.values["/feeds/beta.json"] = sample(OTHER, 43)
	return reader, state
end

for _, ids in { false, 7 } do
	local poller, state = rig()
	local waiting = state.values["/feeds/alpha.json"]
	waiting.state, waiting.wait.ids = "waiting-for-input", ids
	poller:poll({ PATH, OTHER }, NOW)
	state.callbacks[1]({ status = 0, stdout = " 42\n 43\n", timed_out = false })
	local first, second = poller:read(PATH, NOW), poller:read(OTHER, NOW)
	check("a poll ignores scalar wait ids and keeps both feeds: " .. tostring(ids),
		first ~= nil and first.wait.label == "Which?" and Feed.waits({ feed = first }, NOW) == nil
			and second ~= nil and second.session_id == "beta")
end

local reader, io = rig()
reader:poll({ PATH, OTHER, PATH }, NOW)
check("batch reads unique paths once", io.reads == 2)
check("one ps batch", #io.calls == 1)
check("exact ps argv", table.concat(io.calls[1], " ") == "/bin/ps -p 42,43 -o pid=")
check("unknown liveness not fresh", reader:read(PATH, NOW) == nil)
io.callbacks[1]({ status = 0, stdout = " 42\n 43\n", timed_out = false })
local value, key = reader:read(PATH, NOW)
check("successful ps permits feed", value ~= nil and key == "42:900:3")
check("read reuses poll IO", io.reads == 2)
check("alive query", reader:alive(PATH, NOW) == true)
reader:poll({ PATH, OTHER }, NOW + 1)
check("unchanged bytes are not decoded again", io.reads == 4 and io.decodes == 2 and reader:read(PATH, NOW + 1) == value)
check("ps cadence below sixty seconds", #io.calls == 1)
check("heartbeat freshness boundary", not Feed.fresh(sample(), NOW + 90) and Feed.fresh(sample(), NOW + 89.99))
check("one-second future timestamp tolerates clock flooring", Feed.fresh(sample(), NOW - 1))
check("farther future timestamp rejects", not Feed.fresh(sample(), NOW - 1.001))
check("a payload a heartbeat old is still fresh", reader:read(PATH, NOW + 60) ~= nil)
check("a payload 1.5 heartbeats old is not fresh", reader:read(PATH, NOW + 90) == nil)
reader:poll({ PATH, OTHER }, NOW + 60)
check("ps refresh at sixty seconds", #io.calls == 2)
-- The last answer holds while the new check runs (2026-11-07: clearing it made
-- every feed drop for a poll each minute).
check("a check in flight keeps the last answer", reader:alive(PATH, NOW + 60) == true and reader:read(PATH, NOW + 60) ~= nil)
check("an answer expires after 90 seconds", reader:alive(PATH, NOW + 90) == nil)
io.callbacks[2]({ status = 0, stdout = "43\n", timed_out = false })
check("dead pid rejects", reader:alive(PATH, NOW + 60) == false and reader:read(PATH, NOW + 60) == nil)

local reloaded = sample()
reloaded.updated_at, reloaded.seq = NOW + 61, 6
io.values["/feeds/alpha.json"] = reloaded
reader:poll({ PATH, OTHER }, NOW + 61)
check("known dead rejects new heartbeat", reader:read(PATH, NOW + 61) == nil)
check("dead pid does not hot retry", #io.calls == 2)

local freshReader, freshIO = rig()
freshReader:poll({ PATH }, NOW)
freshIO.callbacks[1]({ status = 0, stdout = "42", timed_out = false })
local first = freshReader:read(PATH, NOW)
for i, mode in { "read-error", "decode-error", "oversize" } do
	freshIO.mode = mode
	freshReader:poll({ PATH }, NOW + i)
	check(mode .. " never returns cached value as fresh", freshReader:read(PATH, NOW + i) == nil)
end
freshIO.mode = "ok"
freshReader:poll({ PATH }, NOW + 4)
check("last good recovers after failed reads", freshReader:read(PATH, NOW + 4) == first)
local older = sample()
older.rev, older.seq = 2, 4
freshIO.values["/feeds/alpha.json"] = older
freshReader:poll({ PATH }, NOW + 5)
check("revision cannot roll back after failed reads", freshReader:read(PATH, NOW + 5) == nil)
older = sample()
older.seq = 4
freshIO.values["/feeds/alpha.json"] = older
freshReader:poll({ PATH }, NOW + 6)
check("sequence cannot roll back", freshReader:read(PATH, NOW + 6) == nil)
older = sample()
older.updated_at = NOW - 1
freshIO.values["/feeds/alpha.json"] = older
freshReader:poll({ PATH }, NOW + 7)
check("timestamp cannot roll back", freshReader:read(PATH, NOW + 7) == nil)
local heartbeat = sample()
heartbeat.updated_at, heartbeat.seq = NOW + 8, 6
freshIO.values["/feeds/alpha.json"] = heartbeat
freshReader:poll({ PATH }, NOW + 8)
local beat, beatKey = freshReader:read(PATH, NOW + 8)
check("heartbeat keeps content identity", beat == heartbeat and beatKey == key)
local revision = sample()
revision.updated_at, revision.seq, revision.rev = NOW + 9, 7, 4
freshIO.values["/feeds/alpha.json"] = revision
freshReader:poll({ PATH }, NOW + 9)
local _, revisionKey = freshReader:read(PATH, NOW + 9)
check("content revision changes identity", revisionKey == "42:900:4")
local writer = sample(PATH, 44)
writer.bound_at, writer.updated_at, writer.seq, writer.rev = NOW + 10, NOW + 10, 1, 1
freshIO.values["/feeds/alpha.json"] = writer
freshReader:poll({ PATH }, NOW + 10)
check("new writer does not inherit old liveness", freshReader:read(PATH, NOW + 10) == nil)
freshIO.values["/feeds/alpha.json"] = revision
freshReader:poll({ PATH }, NOW + 11)
check("old writer cannot return after new bind", freshReader:read(PATH, NOW + 11) == nil)
freshIO.values["/feeds/alpha.json"] = writer
freshReader:poll({ PATH }, NOW + 60)
freshIO.callbacks[2]({ status = 0, stdout = "44", timed_out = false })
local rebound, reboundKey = freshReader:read(PATH, NOW + 60)
check("new writer may reset revision", rebound == writer and reboundKey == "44:1010:1")

-- Two panes on one session: the older omp writes the shared file again once
-- the newer one is gone.
for _, restart in { false, true } do
	local store: any = { loads = 0, writes = 0 }
	local shared, sharedIO = rig(store)
	shared:poll({ PATH }, NOW)
	sharedIO.callbacks[1]({ status = 0, stdout = "42", timed_out = false })
	local newer = sample(PATH, 44)
	newer.bound_at = NOW + 10
	newer.updated_at = NOW + 10
	sharedIO.values["/feeds/alpha.json"] = newer
	shared:poll({ PATH }, NOW + 10)
	shared:poll({ PATH }, NOW + 11)
	sharedIO.callbacks[#sharedIO.calls]({ status = 0, stdout = "44", timed_out = false })
	if restart then
		shared, sharedIO = rig(store)
	end
	local again = sample()
	again.updated_at, again.seq = NOW + 60, 6
	sharedIO.values["/feeds/alpha.json"] = again
	shared:poll({ PATH }, NOW + 60)
	check("the older writer waits while the newer one may still run", shared:read(PATH, NOW + 60) == nil)
	local later = sample()
	later.updated_at, later.seq = NOW + 120, 7
	sharedIO.values["/feeds/alpha.json"] = later
	shared:poll({ PATH }, NOW + 120)
	sharedIO.callbacks[#sharedIO.calls]({ status = 0, stdout = "42", timed_out = false })
	check("the older writer returns after the newer one is silent" .. (if restart then " (after a reload)" else ""),
		shared:read(PATH, NOW + 120) ~= nil)
end

local restart, restartIO = rig()
restart:poll({ PATH }, NOW)
check("reload requires own liveness check", restart:read(PATH, NOW) == nil and #restartIO.calls == 1)
restartIO.callbacks[1]({ status = 1, stdout = "", stderr = "", timed_out = false })
check("ps no-process exit marks dead", restart:alive(PATH, NOW) == false)

for _, result in {
	{ status = -1, stdout = "42", timed_out = true },
	{ status = 2, stdout = "42", timed_out = false },
	{ status = 0, stdout = "bad", timed_out = false },
	{ status = 0, stdout = "99", timed_out = false },
} do
	local bad, badIO = rig()
	bad:poll({ PATH }, NOW)
	badIO.callbacks[1](result)
	check("failed ps stays unknown", bad:alive(PATH, NOW) == nil and bad:read(PATH, NOW) == nil)
	bad:poll({ PATH }, NOW + 1)
	check("failed ps respects cadence", #badIO.calls == 1)
end
local spawn, spawnIO = rig()
spawnIO.mode = "spawn-error"
spawn:poll({ PATH }, NOW)
spawn:poll({ PATH }, NOW + 1)
check("spawn failures do not hot retry", #spawnIO.calls == 1 and spawn:read(PATH, NOW + 1) == nil)

local relink, relinkIO = rig()
relink:poll({ PATH }, NOW)
relink:poll({}, NOW + 1)
relink:poll({ PATH }, NOW + 2)
relinkIO.callbacks[1]({ status = 0, stdout = "42", timed_out = false })
check("detached generation ignores late pid result", relink:alive(PATH, NOW + 2) == nil)
local switched, switchedIO = rig()
switched:poll({ PATH }, NOW)
local changedWriter = sample(PATH, 44)
changedWriter.bound_at = NOW
switchedIO.values["/feeds/alpha.json"] = changedWriter
switched:poll({ PATH }, NOW + 1)
switchedIO.callbacks[1]({ status = 0, stdout = "42", timed_out = false })
check("writer generation ignores late pid result", switched:alive(PATH, NOW + 1) == nil)
local denied, deniedIO = rig()
denied:poll({ PATH }, NOW)
deniedIO.callbacks[1]({ status = 1, stdout = "", stderr = "permission denied", timed_out = false })
check("ps errors do not prove dead", denied:alive(PATH, NOW) == nil)
local expired, expiredIO = rig()
expiredIO.values["/feeds/alpha.json"].updated_at = NOW - 121
expired:poll({ PATH }, NOW)
check("over-120s files reject without ps", expired:read(PATH, NOW) == nil and #expiredIO.calls == 0)
local future, futureIO = rig()
local futureValue = sample()
futureValue.updated_at, futureValue.seq, futureValue.rev = NOW + 10000, 100, 100
futureIO.values["/feeds/alpha.json"] = futureValue
future:poll({ PATH }, NOW)
check("future file rejects without ps", future:read(PATH, NOW) == nil and #futureIO.calls == 0)
futureIO.values["/feeds/alpha.json"] = sample()
future:poll({ PATH }, NOW + 1)
futureIO.callbacks[1]({ status = 0, stdout = "42", timed_out = false })
check("future file cannot poison monotonic cache", future:read(PATH, NOW + 1) ~= nil)

local factValue = sample()
local reason = { kind = "blocked", source = "signal", need = "Input" }
local facts = Feed.facts(factValue, NOW, { at = NOW - 1, turn = "turn-1", reason = reason })
check("facts carry validated payload", facts.feed == factValue and facts.at == NOW)
check("facts map completed turn", facts.turn == "turn-1" and facts.turn_at == 970 and facts.text == "Done")
check("facts map progress and dialog", facts.progress == factValue.todo.progress and facts.dialog == factValue.dialog)
check("facts map every hand and the prompt start", #facts.handoffs == 2 and facts.handoffs[1].to == 7 and facts.handoffs[2].to == 8 and facts.prompt_from == "Peer" and facts.turn_started == 980)
check("same turn retains reason", facts.reason == reason)
check("different turn clears reason", Feed.facts(factValue, NOW, { at = NOW, turn = "old", reason = reason }).reason == nil)
-- A list every task of which closed before this turn's prompt (980) is the
-- last turn's; an open one carries over (2026-11-11: "wrapping up" at once).
local carried = sample()
carried.todo.at, carried.todo.progress = 970, { done = 2, total = 2, phase = "Work", phase_i = 1, phase_n = 1 }
check("a list closed before the prompt is not this turn's progress", Feed.stale_todo(carried) and Feed.facts(carried, NOW).progress == nil)
carried.todo.at = 985
check("a list closed in this turn is its progress", Feed.facts(carried, NOW).progress == carried.todo.progress)
carried.todo.at, carried.todo.progress = 970, { done = 1, total = 2 }
check("an open list from before the prompt carries over", Feed.facts(carried, NOW).progress == carried.todo.progress)
do
	local value: any = sample()
	local todo = value.todo
	todo.phases = {}
	for i = 1, 100 do
		table.insert(todo.phases, { name = "Work", tasks = { { content = "Task", status = if i == 100 then "blocked" else "completed" } } })
	end
	todo.progress = { done = 99, total = 100, phase_i = 100, phase_n = 100, current = "Task" }
	check("100 phases with 100 tasks fit the feed", Feed.validate(value, PATH) ~= nil)
	table.insert(todo.phases, { name = "Later", tasks = {} })
	todo.progress.phase_n = 101
	check("even an empty extra phase exceeds the feed limit", Feed.validate(value, PATH) == nil)
	todo.phases, todo.phases_omitted = nil, true
	local feed = Feed.validate(value, PATH)
	local facts = if feed then Feed.facts(feed, NOW) else nil
	check("omitting over-limit phase detail keeps the counts and blockers",
		facts ~= nil and facts.progress.done == 99 and facts.progress.total == 100 and facts.progress.phase_n == 101
		and facts.feed.todo.phases_omitted and facts.feed.todo.blocked[1] == "Need input")
end
local older = sample()
older.turn.hands = nil
check("older writer keeps same-turn transcript hands", Feed.facts(older, NOW, facts).handoffs == facts.handoffs)
older.turn.started_at = 1000
check("older writer cannot carry hands across prompts", Feed.facts(older, NOW, facts).handoffs == nil)
factValue.turn.last.id = nil
check("missing final id remains unjudgeable", Feed.facts(factValue, NOW).turn == nil)
local obs = Feed.obs(factValue)
check("cache uses measured ttl", obs.ttl == 300 and obs.at == 990 and obs.reset == "model")
factValue.cache = nil
check("unknown cache remains absent", Feed.obs(factValue) == nil)
local context = Feed.context(factValue, NOW)
check("context maps percent and counts", context.value == 0.05 and context.label == "10000" and context.total == "200K")
check("older context has no invented steps", context.thresholds == nil)
factValue.context.thresholds = { warn = 0.23, bad = 0.61 }
local custom_context = Feed.context(factValue, NOW)
check("custom context steps validate and project unchanged", Feed.validate(factValue, PATH) ~= nil
	and custom_context.thresholds.warn == 0.23 and custom_context.thresholds.bad == 0.61)
factValue.context.thresholds = { warn = 0, bad = 1 }
check("context steps accept normalized limits", Feed.validate(factValue, PATH) ~= nil)
check("the context window is written as omp writes it", Feed.compact(1000000) == "1M" and Feed.compact(1500000) == "1.5M"
	and Feed.compact(272000) == "272K" and Feed.compact(8192) == "8.2K" and Feed.compact(999) == "999" and Feed.compact(10000000) == "10M")
check("the context window: a count that would round to 1000 of one unit reads in the next (simul-8f1994b37d48185a)",
	Feed.compact(999600) == "1M" and Feed.compact(999499) == "999K" and Feed.compact(999.7e6) == "1B" and Feed.compact(999.4e6) == "999M"
	and Feed.compact(999.6) == "1K")
check("stale context is absent", Feed.context(factValue, NOW + 90) == nil)
check("reported state wins", Feed.state(factValue, "idle", NOW) == "idle")
check("unknown state uses feed", Feed.state(factValue, "unknown", NOW) == "working")
factValue.state = "waiting-for-input"
check("waiting state maps to Simul", Feed.state(factValue, nil, NOW) == "waiting_input")
check("stale state cannot replace unknown", Feed.state(factValue, "unknown", NOW + 90) == "unknown")

-- An entry holds a whole feed document: sessions the poll stopped listing go once
-- their checkpoint window has passed, so the reader's memory follows the live set.
local churn, churnIO = rig()
churn:poll({ PATH }, NOW)
churn:poll({ OTHER }, NOW + 1)
check("a session just left keeps its entry for its cadence window", churn:count() == 2)
churn:poll({ "/sessions/2026-11-05_gamma.jsonl" }, NOW + 2)
churn:poll({}, NOW + 3)
check("an entry that never held a feed goes when its session leaves", churn:count() == 2)
churn:poll({}, NOW + 60)
check("a session left for 60 seconds drops its entry", churn:count() == 1)
churn:poll({}, NOW + 61)
check("every session left drops every entry", churn:count() == 0)
churn:poll({ PATH }, NOW + 62)
check("a returning session reads again", churn:count() == 1 and #churnIO.calls == 3)

-- Tern says working from the prompt it hands omp; omp's feed says idle when
-- omp refused that prompt before any turn began (2026-11-14: OAuth 403).
local function idle_feed(since: number, updated: number)
	local value = sample()
	value.state, value.state_since, value.updated_at = "idle", since, updated
	return value
end
check("a just-sent prompt stays working before the feed writes again",
	Feed.settle(11, idle_feed(900, 1000), "working", 1000) == "working"
		and Feed.settle(11, idle_feed(900, 1029), "working", 1029) == "working")
check("an idle feed written UNSTARTED_S after Tern's working began makes it idle",
	Feed.settle(11, idle_feed(900, 1030), "working", 1030) == "idle"
		and Feed.settle(11, idle_feed(900, 1090), "working", 1090) == "idle")
do
	local old, new = sample(), idle_feed(1010, 1011)
	new.session_id, new.session_file = "beta", OTHER
	Feed.refused(14, 1010.5)
	check("the old session's working feed does not consume a refusal",
		Feed.settle(14, old, "working", 1011) == "working" and not Feed.unstarted(14)
			and Feed.settle(14, new, "working", 1011) == "idle" and Feed.unstarted(14))
	old.updated_at = 1012
	check("a heartbeat of the earlier work is not a new turn",
		Feed.settle(14, old, "working", 1012) == "working"
			and Feed.settle(14, new, "working", 1012) == "idle")
	local next_turn = sample(OTHER)
	next_turn.state_since, next_turn.updated_at = 1012.5, 1013
	check("a later working spell ends the correction",
		Feed.settle(14, next_turn, "working", 1013) == "working"
			and Feed.settle(14, new, "working", 1014) == "working" and not Feed.unstarted(14))
	Feed.refused(16, 1010.5)
	check("leaving Tern's working spell ends the correction",
		Feed.settle(16, new, "idle", 1011) == "idle" and Feed.settle(16, new, "working", 1012) == "working")
	Feed.refused(17, 1010.5)
	new.run.started_at, new.state_since, new.updated_at = 1011, 1012, 1013
	check("a later run that ended between polls also ends the correction",
		Feed.settle(17, new, "working", 1013) == "working")
end
check("a turn that ended after Tern's working began keeps Tern's word",
	Feed.settle(12, idle_feed(900, 1000), "working", 1000) == "working"
		and Feed.settle(12, idle_feed(1010, 1060), "working", 1060) == "working")
local compacting = idle_feed(900, 1060)
compacting.compacting = true
local retrying = idle_feed(900, 1060)
retrying.retrying = true
check("a compaction or retry keeps Tern's working",
	Feed.settle(13, idle_feed(900, 1000), "working", 1000) == "working"
		and Feed.settle(13, compacting, "working", 1060) == "working"
		and Feed.settle(13, retrying, "working", 1060) == "working")
check("a stale feed cannot end Tern's working", Feed.settle(13, idle_feed(900, 1060), "working", 1160) == "working")
check("a working feed keeps it working", Feed.settle(14, sample(), "working", NOW) == "working"
	and Feed.settle(14, sample(), "working", NOW + 60) == "working")
check("Tern's idle ends the spell", Feed.settle(11, idle_feed(900, 1100), "idle", 1100) == "idle"
	and Feed.settle(11, idle_feed(900, 1101), "working", 1101) == "working")
check("no feed keeps Tern's working", Feed.settle(15, nil, "working", NOW) == "working"
	and Feed.settle(15, nil, "working", NOW + 600) == "working")

-- A moved, reloaded or reopened window has no spell of its own: the stored
-- idle spell says Tern's working is a prompt omp never began.
do
	local simul = require("../lib/simul")
	local function row(pane, state)
		return { pane = pane, state = state, unstarted = Feed.unstarted(pane) or nil }
	end
	Feed.settle(31, idle_feed(900, 1000), "working", 1000)
	local state = Feed.settle(31, idle_feed(900, 1030), "working", 1030)
	local since = simul.track({ ["31"] = { state = "working", at = 1000, seen = 1000 } }, { row(31, state) }, 1030)
	since = simul.since(simul.dismiss(since, 31))
	-- Pane 32 stands for the same pane in the new VM.
	since["32"] = since["31"]
	state = Feed.settle(32, idle_feed(900, 1100), "working", 1100, since["32"])
	since = simul.track(since, { row(32, state) }, 1100)
	check("a new VM keeps a prompt omp never began idle and dismissed",
		state == "idle" and since["32"].dismissed == true and Feed.unstarted(32), state)
	state = Feed.settle(33, sample(), "working", NOW, since["32"])
	check("a turn omp began since shows working at once", state == "working", state)
	-- A spell Tern itself called idle: a prompt sent just before the reload,
	-- which omp has not written yet, is working.
	since = simul.track(since, { { pane = 32, state = "idle" } }, 1110)
	state = Feed.settle(34, idle_feed(900, 1110), "working", 1110, since["32"])
	check("a prompt just sent to an idle agent shows working at once", state == "working", state)
end

do
	local asked = idle_feed(900, 1000)
	asked.state = "waiting-for-input"
	local working = idle_feed(900, 1000)
	working.state = "working"
	check("a feed dates the state that Tern also reports",
		Feed.state_since(asked, "waiting_input", 1000) == 900 and Feed.state_since(working, "working", 1000) == 900)
	-- A dialog the feed does not name: its time is the turn's, not the question's.
	check("and no other state", Feed.state_since(working, "waiting_input", 1000) == nil)
	check("a stale feed dates nothing", Feed.state_since(asked, "waiting_input", 1200) == nil)
end

local persisted = { loads = 0, writes = 0 }
local durable, durableIO = rig(persisted)
check("liveness load is lazy", persisted.loads == 0 and persisted.writes == 0)
durable:poll({ PATH }, NOW)
local queued = persisted.record.sessions[PATH]
check("attempt checkpoint precedes spawn", persisted.writes == 1 and #durableIO.calls == 1
	and queued.writer == "42:900" and queued.checked == NOW and queued.live == nil)
local waiting, waitingIO = rig(persisted)
waiting:poll({ PATH }, NOW + 1)
check("reload preserves pending cadence", #waitingIO.calls == 0 and waiting:read(PATH, NOW + 1) == nil)
durableIO.callbacks[1]({ status = 0, stdout = "42", timed_out = false })
local saved = persisted.record.sessions[PATH]
check("successful liveness persists", persisted.writes == 2 and saved.live == true and saved.alive_at == NOW)
local savedFields = 0
for _ in saved do savedFields += 1 end
check("checkpoint contains no feed payload", savedFields == 4 and saved.good == nil and saved.candidate == nil)
table.freeze(saved)
table.freeze(persisted.record.sessions)
table.freeze(persisted.record)
local adopted, adoptedIO = rig(persisted)
adopted:poll({ PATH }, NOW + 2)
check("reload adopts matching live identity", #adoptedIO.calls == 0 and adopted:read(PATH, NOW + 2) ~= nil)
local loadCount, writeCount = persisted.loads, persisted.writes
adopted:poll({ PATH }, NOW + 3)
check("ordinary ticks do not reload or checkpoint", persisted.loads == loadCount and persisted.writes == writeCount)
local restoredWriter, restoredWriterIO = rig(persisted)
local nextWriter = sample(PATH, 44)
nextWriter.bound_at, nextWriter.updated_at = NOW + 1, NOW + 1
restoredWriterIO.values["/feeds/alpha.json"] = nextWriter
restoredWriter:poll({ PATH }, NOW + 2)
check("a new writer is checked at once and not trusted before", #restoredWriterIO.calls == 1
	and restoredWriter:read(PATH, NOW + 2) == nil)
restoredWriter:poll({ PATH }, NOW + 3)
check("and only once a minute after that", #restoredWriterIO.calls == 1)
restoredWriterIO.callbacks[1]({ status = 0, stdout = "44", timed_out = false })
check("its feed reads as soon as its process is known to run", restoredWriter:read(PATH, NOW + 3) ~= nil)
writeCount = persisted.writes
adoptedIO.values["/feeds/alpha.json"] = sample()
adoptedIO.values["/feeds/alpha.json"].updated_at = NOW + 60
adoptedIO.values["/feeds/alpha.json"].seq = 6
adopted:poll({ PATH }, NOW + 60)
check("restored cadence expires at sixty seconds", #adoptedIO.calls == 1 and persisted.writes == writeCount + 1)
check("checkpoint never mutates restored kv tables", saved.live == true and saved.alive_at == NOW)

for _, field in { "load_error", "save_error" } do
	local brokenStore = { loads = 0, writes = 0, [field] = true }
	local broken, brokenIO = rig(brokenStore)
	broken:poll({ PATH }, NOW)
	broken:poll({ PATH }, NOW + 1)
	check(field .. " fails closed without spawn", #brokenIO.calls == 0 and broken:read(PATH, NOW + 1) == nil)
	check(field .. " never loops kv writes", brokenStore.loads == 1 and brokenStore.writes <= 1)
end

for _, badSaved in {
	{ writer = {}, checked = NOW, live = true, alive_at = NOW },
	{ writer = "42:900", checked = "1000", live = true, alive_at = NOW },
	{ writer = "42:900", checked = NOW + 2, live = true, alive_at = NOW + 2 },
	{ writer = "42:900", checked = NOW - 60, live = true, alive_at = NOW - 60 },
	{ writer = "42:900", checked = NOW, live = "true", alive_at = NOW },
	{ writer = "42:900", checked = NOW, live = true, alive_at = NOW - 1 },
	{ writer = "42:900", checked = NOW, live = true },
} do
	local invalidStore = { loads = 0, writes = 0, record = { schema = 1, sessions = { [PATH] = badSaved } } }
	local invalid, invalidIO = rig(invalidStore)
	invalid:poll({ PATH }, NOW)
	check("invalid checkpoint cannot establish liveness", invalid:read(PATH, NOW) == nil and #invalidIO.calls == 1)
end
local tooMany = {}
for i = 1, 1025 do tooMany["/sessions/time_" .. tostring(i) .. ".jsonl"] = { writer = "42:900", checked = NOW } end
local bounded, boundedIO = rig({ loads = 0, writes = 0, record = { schema = 1, sessions = tooMany } })
bounded:poll({ PATH }, NOW)
check("oversized checkpoint fails closed", #boundedIO.calls == 0 and bounded:read(PATH, NOW) == nil)

local failedResultStore = { loads = 0, writes = 0 }
local failedResult, failedResultIO = rig(failedResultStore)
failedResult:poll({ PATH }, NOW)
failedResultStore.save_error = true
failedResultIO.callbacks[1]({ status = 0, stdout = "42", timed_out = false })
check("result checkpoint failure clears live result", failedResult:read(PATH, NOW) == nil)
failedResultStore.save_error = false
local failedReload, failedReloadIO = rig(failedResultStore)
failedReload:poll({ PATH }, NOW + 1)
check("failed result checkpoint retains attempt cadence", #failedReloadIO.calls == 0
	and failedReload:read(PATH, NOW + 1) == nil)

local deadStore = { loads = 0, writes = 0, record = { schema = 1, sessions = {
	[PATH] = { writer = "42:900", checked = NOW, live = false, alive_at = NOW },
} } }
local deadReload, deadReloadIO = rig(deadStore)
deadReload:poll({ PATH }, NOW + 1)
check("dead checkpoint remains dead across reload", deadReload:alive(PATH, NOW + 1) == false
	and #deadReloadIO.calls == 0 and deadReload:read(PATH, NOW + 1) == nil)

-- omp's Ctrl+P role order (FEED.md §4.9 `cycle`): role names in omp's order,
-- anything else reads as absent so the window keeps its last order.
local cycled = sample()
cycled.cycle = { "smol", "default", "slow", "plan" }
local cycle_ok = Feed.validate(cycled, PATH)
check("the feed's role order reads back in omp's order", cycle_ok ~= nil and cycle_ok.cycle ~= nil
	and table.concat(cycle_ok.cycle :: { string }, ",") == "smol,default,slow,plan")
local bad_cycle = sample()
bad_cycle.cycle = { "smol", "not a role" }
local bad_ok = Feed.validate(bad_cycle, PATH)
check("a malformed role order reads as absent, the feed stays", bad_ok ~= nil and bad_ok.cycle == nil
	and Feed.cycle({}) == nil and Feed.cycle("smol") == nil)

-- The open ask's form file (FEED.md §4.10): the feed's key, and the file's
-- checks before its html counts.
do
	local with = sample()
	with.ask_file = { call = "call_1|fc_2", bytes = 120 }
	local ok = Feed.validate(with, PATH)
	check("ask_file: a call id and a size validate", ok ~= nil and ok.ask_file ~= nil and ok.ask_file.call == "call_1|fc_2")
	local bad = sample()
	bad.ask_file = { call = "c1", bytes = Feed.ASK_BYTES + 1 }
	local kept = Feed.validate(bad, PATH)
	check("ask_file: a bad one reads as absent, the feed stays", kept ~= nil and kept.ask_file == nil)
	local celled = sample()
	celled.ask_file = { call = "js-ask-1", bytes = 120, cell = "toolu_1" }
	local from_cell = Feed.validate(celled, PATH)
	check("ask_file: an eval cell's ask names the cell", from_cell ~= nil and from_cell.ask_file ~= nil and from_cell.ask_file.cell == "toolu_1")
	local bad_cell = sample()
	bad_cell.ask_file = { call = "js-ask-1", bytes = 120, cell = "" }
	local no_cell = Feed.validate(bad_cell, PATH)
	check("ask_file: a bad cell reads as absent", no_cell ~= nil and no_cell.ask_file == nil)
	local files: { [string]: string } = {}
	local values: { [string]: any } = {}
	local bound = 0
	local reader = Feed.new({
		dir = "/feeds",
		read = function(path, max)
			bound = max
			local raw = files[path]
			if raw == nil then error("missing") end
			return raw
		end,
		decode = function(raw) return values[raw] end,
		run = function() end,
	})
	check("ask: a missing file gives none", reader:ask(PATH, "c1") == nil)
	files["/feeds/alpha.ask"] = "file"
	values.file = { schema = 1, session_id = "alpha", call = "c1", html = "<form></form>" }
	check("ask: the call's form, read within the cap", reader:ask(PATH, "c1") == "<form></form>" and bound == Feed.ASK_BYTES)
	check("ask: a file of another call gives none", reader:ask(PATH, "c2") == nil)
	values.file.session_id = "beta"
	check("ask: a file of another session gives none", reader:ask(PATH, "c1") == nil)
end

-- omp's receipts (FEED.md §4.11): the session's fresh feed only, its rows
-- checked one by one; a writer that keeps none gives nil, not an empty list.
do
	local value = sample()
	value.sends = {
		{ fp = "8:E256EE8E7AFF6957", at = 990.5, state = "held", loose = "4:ABCD" },
		{ fp = "8:e256ee8e7aff6957", at = 991, state = "taken", done_at = 991.2, loose = 5 },
		{ fp = "not a fingerprint", at = 992, state = "held" },
		{ fp = "3:abc", at = 993, state = "lost" },
	}
	local list = Feed.receipts(value, "alpha", NOW)
	check("receipts: valid rows, oldest first, fingerprints in lowercase", list ~= nil and #list == 2 and list[1].fp == "8:e256ee8e7aff6957"
		and list[1].state == "held" and list[2].done_at == 991.2 and list[1].loose == "4:abcd" and list[2].loose == nil)
	check("receipts: another session's feed gives none", Feed.receipts(value, "beta", NOW) == nil)
	check("receipts: a stale feed gives none", Feed.receipts(value, "alpha", NOW + Feed.FRESH_S) == nil)
	value.pane = 7
	local other = Feed.receipts(value, "alpha", NOW, 8)
	check("receipts: another pane's omp on the session gives none of this pane's", other ~= nil and #other == 0 and #(Feed.receipts(value, "alpha", NOW, 7) or {}) == 2)
	value.pane = nil
	value.sends = nil
	check("receipts: a writer without receipts gives none", Feed.receipts(value, "alpha", NOW) == nil)
	value.sends = {}
	local empty = Feed.receipts(value, "alpha", NOW)
	check("receipts: no receipt yet is an empty list", empty ~= nil and #empty == 0)
end

-- omp's compaction runs (FEED.md §4.12): the same gates as the receipts; a
-- writer that keeps none gives nil, a bad row is left out, a bad method name
-- reads as absent.
do
	local value = sample()
	value.compactions = {
		{ fp = "8:E256EE8E7AFF6957", at = 990.5, asked = "handoff", state = "running", started_at = 990.6 },
		{ fp = "8:e256ee8e7aff6957", at = 991, asked = "Remote", state = "failed", done_at = 991.2, error = "provider overloaded" },
		{ fp = "8:e256ee8e7aff6957", at = 991.5, asked = "two words", state = "done", done_at = 992, method = string.rep("a", 33) },
		{ fp = "8:e256ee8e7aff6957", at = 992, state = "lost" },
		{ fp = "3:abc", at = "soon", state = "done" },
	}
	local list = Feed.compactions(value, "alpha", NOW)
	check("compactions: a writer with compactions is not legacy", select(3, Feed.compactions(value, "alpha", NOW)) == nil)
	check("compactions: valid rows, oldest first, fingerprints in lowercase", list ~= nil and #list == 3 and list[1].fp == "8:e256ee8e7aff6957"
		and list[1].state == "running" and list[1].asked == "handoff" and list[2].error == "provider overloaded")
	check("compactions: method names in lowercase", list ~= nil and list[2].asked == "remote")
	check("compactions: a bad method name reads as absent", list ~= nil and list[3].asked == nil and list[3].method == nil and list[3].state == "done")
	value.compactions[2].error = string.rep("x", 400)
	local long = Feed.compactions(value, "alpha", NOW)
	check("compactions: a long error is clipped", long ~= nil and utf8.len(long[2].error :: string) :: number <= 300)
	check("compactions: another session's feed gives none", Feed.compactions(value, "beta", NOW) == nil)
	check("compactions: a stale feed gives none", Feed.compactions(value, "alpha", NOW + Feed.FRESH_S) == nil)
	value.pane = 7
	local other = Feed.compactions(value, "alpha", NOW, 8)
	check("compactions: another pane's omp on the session gives none of this pane's", other ~= nil and #other == 0)
	value.pane = nil
	value.compactions = nil
	local none, written = Feed.compactions(value, "alpha", NOW)
	check("compactions: a writer without runs gives none, with its write time", none == nil and written == value.updated_at)
	check("compactions: no fresh feed gives no write time either", select(2, Feed.compactions(value, "beta", NOW)) == nil)
	-- A 0.391.0 writer (until its omp restarts) writes `handoffs`, not
	-- `compactions`: its rows read as compactions asked as `handoff`.
	value.handoffs = {
		{ fp = "8:E256EE8E7AFF6957", at = 990.5, state = "not_started", method = "remote" },
		{ fp = "8:e256ee8e7aff6957", at = 991, state = "failed", done_at = 991.2, error = "no model" },
		{ fp = "8:e256ee8e7aff6957", at = 992, state = "lost" },
	}
	local old = Feed.compactions(value, "alpha", NOW)
	check("compactions: a 0.391.0 writer's handoffs read as handoff runs", old ~= nil and #old == 2
		and old[1].fp == "8:e256ee8e7aff6957" and old[1].asked == "handoff" and old[1].method == nil
		and old[1].state == "not_started" and old[2].state == "failed" and old[2].error == "no model")
	check("compactions: a 0.391.0 writer's rows are marked legacy", select(3, Feed.compactions(value, "alpha", NOW)) == true)
	check("compactions: a stale 0.391.0 feed gives none", Feed.compactions(value, "alpha", NOW + Feed.FRESH_S) == nil)
	value.pane = 7
	local other_old = Feed.compactions(value, "alpha", NOW, 8)
	check("compactions: another pane's 0.391.0 omp gives none of this pane's", other_old ~= nil and #other_old == 0)
	value.pane = nil
	value.compactions = {}
	local empty = Feed.compactions(value, "alpha", NOW)
	check("compactions: no run yet is an empty list, handoffs ignored", empty ~= nil and #empty == 0)
	check("compactions: an empty compactions list is not legacy", select(3, Feed.compactions(value, "alpha", NOW)) == nil)
end

-- The live model and run start (shared with window.luau `live_facts`).
do
	local value = sample()
	value.model = "anthropic/claude-haiku-4-5"
	value.effort_configured = "high"
	local facts = Feed.live_facts(value, "alpha", NOW, 7)
	check("live_facts: the feed's model and run start", facts ~= nil and facts.model == value.model and facts.model ~= nil
		and facts.run_started == 980)
	check("live_facts: the feed's configured effort", facts ~= nil and facts.effort == "high")
	check("live_facts: another session gives none", Feed.live_facts(value, "beta", NOW, 7) == nil)
	check("live_facts: a stale feed gives none", Feed.live_facts(value, "alpha", NOW + Feed.FRESH_S, 7) == nil)
	value.pane = 7
	check("live_facts: this pane's omp gives facts", Feed.live_facts(value, "alpha", NOW, 7) ~= nil)
	check("live_facts: another pane's omp gives none", Feed.live_facts(value, "alpha", NOW, 8) == nil)
	value.model, value.run, value.effort_configured = "no slash", { started_at = "soon" }, "two words"
	local bad = Feed.live_facts(value, "alpha", NOW, 7)
	check("live_facts: a bad model, run start and effort read as absent", bad ~= nil and bad.model == nil and bad.run_started == nil
		and bad.effort == nil)
end

-- The omp that came back after a wake, before the list shows it.
do
	local value: any
	local api: any = { getenv = function() return nil end, fs = { read = function() return "{}" end }, json = { decode = function() return value end } }
	local function read(row: any, woken: number?, change: { [string]: any }?): any
		value = sample()
		value.model, value.model_role, value.effort_configured, value.pane, value.picks, value.bound_at = "a/new", "slow", "high", 7, {}, 995
		for k, v in change or {} do value[k] = v end
		return (Feed.live(api, row, NOW, woken))
	end
	local asleep = { pane = 7, omp_session = "alpha", sleep = "asleep", current_model = "a/old", model_role = "default" }
	local out = read(asleep, 994)
	check("live: an omp that bound the session after the wake is awake", out.sleep == nil and out.current_model == "a/new" and out.model_role == "slow" and out.picks == true and asleep.sleep == "asleep")
	check("live: a file from before the wake is not", read(asleep, 996) == asleep)
	check("live: nor is one with no wake asked for", read(asleep, nil) == asleep)
	check("live: nor an omp that takes no picks", read(asleep, 994, { picks = false }) == asleep)
	check("live: nor one in another pane", read(asleep, 994, { pane = 8 }) == asleep)
	check("live: nor one of an unknown age", read(asleep, 994, { bound_at = false }) == asleep)
	local bare = { pane = 7, exact_session = "alpha" }
	out = read(bare, 994, { role_overrides = { slow = "a/new:high" } })
	check("live: an awake row with no feed yet takes it too", out.current_model == "a/new" and out.omp_session == "alpha" and out.role_overrides.slow == "a/new:high")
	check("live: but not with no wake asked for", read(bare, nil) == bare)
	local stale = { pane = 7, omp_session = "alpha", current_model = "a/old", model_role = "default", role_overrides = { slow = "a/new:max" } }
	check("live: the model, the role and the session's own roles are of one omp", read(stale, nil, { role_overrides = { slow = "a/new:low" } }).role_overrides.slow == "a/new:low")
end

-- omp's side-question runs (FEED.md §4.13): the same return rules.
do
	local value = sample()
	value.side_runs = {
		{ fp = "8:E256EE8E7AFF6957", at = 990.5, state = "started", topic = "t1", started_at = 990.9, qfp = "5:ABCDEF0123456789" },
		{ fp = "8:e256ee8e7aff6957", at = 991, state = "not_started", topic = 5, qfp = "not a fingerprint" },
		{ fp = "8:e256ee8e7aff6957", at = 992, state = "running" },
	}
	local list = Feed.side_runs(value, "alpha", NOW)
	check("side_runs: valid rows, oldest first", list ~= nil and #list == 2 and list[1].fp == "8:e256ee8e7aff6957"
		and list[1].topic == "t1" and list[1].started_at == 990.9 and list[2].state == "not_started" and list[2].topic == nil)
	check("side_runs: the question fingerprint in lowercase, a bad one absent", list ~= nil and list[1].qfp == "5:abcdef0123456789"
		and list[2].qfp == nil)
	check("side_runs: another session's feed gives none", Feed.side_runs(value, "beta", NOW) == nil)
	check("side_runs: a stale feed gives none", Feed.side_runs(value, "alpha", NOW + Feed.FRESH_S) == nil)
	value.pane = 7
	local other = Feed.side_runs(value, "alpha", NOW, 8)
	check("side_runs: another pane's omp gives none of this pane's", other ~= nil and #other == 0)
	value.pane = nil
	value.side_runs = nil
	local none, written = Feed.side_runs(value, "alpha", NOW)
	check("side_runs: a writer without runs gives none, with its write time", none == nil and written == value.updated_at)
	value.side_runs = {}
	local empty = Feed.side_runs(value, "alpha", NOW)
	check("side_runs: no run yet is an empty list", empty ~= nil and #empty == 0)
end

-- omp's composer (FEED.md §4.14): known only from a fresh feed's valid value.
do
	local value = sample()
	value.composer = { empty = true, at = 990 }
	check("composer: empty", Feed.composer(value, NOW) == true)
	value.composer = { empty = false, at = 990 }
	check("composer: holds text", Feed.composer(value, NOW) == false)
	check("composer: a stale feed is unknown", Feed.composer(value, NOW + Feed.FRESH_S) == nil)
	value.composer = nil
	check("composer: missing is unknown", Feed.composer(value, NOW) == nil)
	value.composer = { empty = "yes", at = 990 }
	check("composer: malformed is unknown", Feed.composer(value, NOW) == nil)
	local bad = sample()
	bad.composer = "nope"
	local kept = Feed.validate(bad, PATH)
	check("composer: a bad value does not reject the feed", kept ~= nil and kept.composer == nil)
end

-- Guesses (FEED.md §4.15): only while omp's composer shows the first as its ghost.
do
	local value = sample()
	value.prediction = { entry = "u1", choices = { "Ship it.", "Run the tests first.", "Wait." } }
	local got = Feed.guesses(value, NOW, "Ship it.")
	check("guesses: the list while the ghost is the first", got ~= nil and #got == 3 and got[1] == "Ship it." and got[3] == "Wait.")
	got = Feed.guesses(value, NOW, " Ship  it. ")
	check("guesses: the first as the ghost shows it, spacing aside", got ~= nil and got[1] == " Ship  it. " and got[2] == "Run the tests first.")
	check("guesses: another ghost takes none", Feed.guesses(value, NOW, "Run the tests first.") == nil)
	check("guesses: no ghost takes none", Feed.guesses(value, NOW, nil) == nil)
	check("guesses: a stale feed takes none", Feed.guesses(value, NOW + Feed.FRESH_S, "Ship it.") == nil)
	value.prediction = { entry = "u2", choices = { "Ship it." } }
	check("guesses: one guess is no list", Feed.guesses(value, NOW, "Ship it.") == nil)
	value.prediction = { entry = "u3", choices = { "Ship it.", "a", "b", "c", "d" } }
	check("guesses: more than four is malformed", Feed.guesses(value, NOW, "Ship it.") == nil)
	value.prediction = { entry = "u4", choices = { "Ship it.", string.rep("x", 501) } }
	check("guesses: a guess over 500 characters is malformed", Feed.guesses(value, NOW, "Ship it.") == nil)
	value.prediction = { entry = "u5", choices = { "Ship it.", 7 } }
	check("guesses: a guess that is no text is malformed", Feed.guesses(value, NOW, "Ship it.") == nil)
	-- Tern's decoded arrays carry a locked metatable, which table.clone refuses.
	value.prediction = { entry = "u6", choices = setmetatable({ "Ship it.", "Wait." }, { __metatable = "locked" }) }
	local ok, locked = pcall(Feed.guesses, value, NOW, "Ship it.")
	check("guesses: a decoded array with a locked metatable copies", ok and locked ~= nil and locked[2] == "Wait.", tostring(locked))
	value.prediction = nil
	check("guesses: an older writer has none", Feed.guesses(value, NOW, "Ship it.") == nil)
end

-- Receipt `via` (FEED.md §4.11): only the writer's words.
do
	local value = sample()
	value.sends = {
		{ fp = "8:e256ee8e7aff6957", at = 990, state = "taken", done_at = 991, via = "message" },
		{ fp = "8:e256ee8e7aff6957", at = 991, state = "taken", done_at = 992, via = "free" },
		{ fp = "8:e256ee8e7aff6957", at = 992, state = "back", done_at = 993, via = "composer" },
		{ fp = "8:e256ee8e7aff6957", at = 993, state = "taken", done_at = 994, via = "screen" },
		{ fp = "8:e256ee8e7aff6957", at = 994, state = "held" },
		{ fp = "8:e256ee8e7aff6957", at = 995, state = "taken", done_at = 996, via = "command" },
	}
	local list = Feed.receipts(value, "alpha", NOW)
	check("receipts: via read", list ~= nil and #list == 6 and list[6].via == "command" and list[1].via == "message" and list[2].via == "free" and list[3].via == "composer")
	check("receipts: an unknown via reads as absent, the row kept", list ~= nil and list[4].via == nil and list[4].state == "taken" and list[5].via == nil)
end

-- Context window and polling (FEED.md §4.5).
do
	local value = sample()
	value.context = { tokens = 1000, window = 200000, percent = 0.5 }
	local plain = Feed.context(value, NOW)
	check("context: the raw window, not polled without at", plain ~= nil and plain.window == 200000 and plain.polled == false)
	value.context.at = 995
	local polled = Feed.context(value, NOW)
	check("context: at means polled", polled ~= nil and polled.polled == true)
	local bad = sample()
	bad.context = { tokens = 1000, percent = 0.5, at = "now" }
	local kept = Feed.validate(bad, PATH)
	check("context: a bad at reads as absent, the feed kept", kept ~= nil and kept.context.at == nil)
	local read = kept and Feed.context(kept, NOW)
	check("context: no window gives none", read ~= nil and read.window == nil and read.polled == false)
end

print("feed tests passed")

-- Facts of a transcript matched by folder alone say so (`C.TurnFacts.guessed`).
do
	local facts: any = { omp_session = "alpha", turn = "t" }
	for via, guessed in { cwd = true, ambiguous = true, exact = false, remote = false } do
		check("facts of a " .. via .. " link", (Feed.kept(facts, nil, via).guessed == true) == guessed and facts.guessed == nil)
	end
end

-- An empty conversation since `/clear` takes the finished card out of Needs
-- you (simul.track `cleared_at`); one that can come back does not.
do
	local function empty(change)
		local value: any = sample()
		value.state, value.wait, value.dialog, value.tool, value.tools = "idle", nil, nil, nil, {}
		value.turn = { working = false, hands = {}, steers = {}, answers = {} }
		if change ~= nil then change(value) end
		local feed = Feed.validate(value, PATH)
		assert(feed ~= nil, "the feed validates")
		return Feed.cleared_at(Feed.facts(feed, NOW, { at = NOW - 5, omp_session = "alpha", cleared = "" }))
	end
	check("an empty conversation is cleared when it was read", empty() == NOW)
	check("a rewind to the first message is not: Undo brings the turn back", empty(function(v)
		v.tree = { from = "e9", at = 990 }
	end) == nil)
	check("nor is a turn that began", empty(function(v) v.turn.started_at = 990 end) == nil)
	check("nor one that failed before omp named it", empty(function(v)
		v.turn.last = { at = 990, stop = "error", error = "refused", final_chars = 0 }
	end) == nil)
	check("nor a transcript alone", Feed.cleared_at({ at = NOW, cleared = "" }) == nil)
end


do
	local Steps = require("../lib/steps")
	local value: any = sample()
	value.tool = { name = "wait", started_at = NOW - 5, failed = false }
	value.tools = { { name = "wait", started_at = NOW - 10, ended_at = NOW - 8, failed = false }, value.tool }
	value.turn.items = { { k = "call", name = "wait", started = NOW - 10, ended = NOW - 8 } }
	local facts = Feed.facts(value, NOW)
	check("the last wait still runs when only an earlier wait ended",
		Steps.wait_text(Steps.waiting(facts.step, facts.tool)) == "Reading b.luau" and facts.step.since == NOW - 5)
	local here, there = Feed.ended(facts, value.session_id, false), Feed.ended(facts, value.session_id, true)
	check("a wait stands when its feed ends, until the transcript is read", here.feed == nil and here.last ~= nil and Steps.waiting(here.step, here.tool) ~= nil)
	check("a remote agent has no such read: its wait ends with the feed, its to-dos stay",
		there.feed == nil and there.last ~= nil and there.step == nil and there.tool == nil and there.progress == facts.progress and facts.step ~= nil)
	check("another session keeps nothing of what the old one ran on", Feed.ended(facts, "other", false).last == nil)
	local busy = table.clone(facts)
	busy.tool, busy.step = { name = "edit" }, { files = 2 }
	check("a remote agent's other step stands", Feed.ended(busy, value.session_id, true).step == busy.step)
	value.tool.ended_at = NOW
	table.insert(value.turn.items, { k = "call", name = "wait", started = NOW - 5, ended = NOW })
	facts = Feed.facts(value, NOW)
	check("a finished wait leaves no waiting line while the turn and the worker run",
		Steps.waiting(facts.step, facts.tool) == nil and Steps.step(facts.step, facts.tool) == nil)
	table.insert(value.turn.items, { k = "text", text = "I have the results." })
	facts = Feed.facts(value, NOW)
	check("the message after a wait replaces the wait", Steps.step(facts.step, facts.tool) == "I have the results.")
	value.tool = { name = "wait", failed = false }
	value.tools, value.turn.items = {}, nil
	facts = Feed.facts(value, NOW)
	check("a writer with no tool times keeps the wait line", (Steps.wait_text(Steps.waiting(facts.step, facts.tool))) == "Reading b.luau")
end

-- More subagents than a card draws: the wait line counts them all, and says
-- so where the writer's list was cut (omp/FEED.md §4.6).
do
	local subs, jobs = {}, {}
	for i = 1, 16 do subs[i] = { name = "A" .. i, state = "running" } end
	for i = 1, 12 do jobs[i] = { id = "A" .. i, kind = "task", label = "A" .. i, status = "running" } end
	local function waits(extra: { [string]: any }?): string
		local value: any = { turn = { steers = {}, working = true, items = { { k = "call", name = "wait", started = NOW - 10 } } }, tool = { name = "wait" }, subagents = subs, jobs = jobs, session_id = "s" }
		for k, v in extra or {} do value[k] = v end
		local step = Feed.facts(value, NOW).step :: any
		return (require("../lib/steps").wait_text(step.waits))
	end
	local line = waits()
	check("waits: an older writer's full list may hold more", line == "16+\u{a0}subagents", line)
	line = waits({ subagents_live = 20, jobs_other = 0 })
	check("waits: the writer's own count is told", line == "20\u{a0}subagents", line)
	line = waits({ subagents_live = 20, jobs_other = 3 })
	check("waits: jobs beside subagents are not on the line", line == "20\u{a0}subagents", line)
	subs[16].state = "done"
	subs[16].ended_at = NOW
	line = waits({ subagents_live = 15, jobs_other = 0 })
	check("waits: one that ended past the eighth counts as done", line == "1/16\u{a0}subagents", line)
	local function stops(extra: { [string]: any }): string?
		local value: any = { updated_at = NOW, subagents = { { name = "A1", state = "running" } }, jobs = {} }
		for k, v in extra do value[k] = v end
		return Feed.stops(value, NOW)
	end
	check("stops: subagents the list cut are counted", stops({ subagents_live = 20 }) == "Its 20 subagents stop: A1, and 19 more", stops({ subagents_live = 20 }))
	local tan = stops({ subagents = { { id = "Flaky", name = "Flaky", state = "running" }, { job = "Scan", name = "task", state = "starting" } },
		jobs = { { id = "bg_2", agent = "Flaky", kind = "task", label = "/tan retries", status = "running" }, { id = "Scan", kind = "task", label = "Scan", status = "running" } } })
	check("stops: a subagent and its task job under another name count once", tan == "Its 2 subagents stop: Flaky, task", tan)
	check("stops: jobs the list cut are counted", stops({ jobs_other = 2 }) == "Its 2 background jobs and 1 subagent stop: A1, and 2 more", stops({ jobs_other = 2 }))
end

-- The writer says `failed` beside `halt` for an older reader; this one goes by `halt`.
do
	local value: any = sample()
	value.turn.items = { { k = "call", name = "bash", target = "bun test", full = "bun test", halt = "skipped", failed = true } }
	local read: any = Feed.validate(value, PATH)
	check("a halted call is no failure", read ~= nil and read.turn.items[1].halt == "skipped" and read.turn.items[1].failed == nil
		and (Feed.facts(read, NOW).step or {} :: any).tests == nil)
end

T.done()
