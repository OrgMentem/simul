--!strict
-- Synthetic agents only. No process, transcript, provider or user data is read,
-- and nothing here reaches a real pane: every verb is a stub that records what
-- it was asked and changes the fixture's own state in kv.
--
-- Active only with SIMUL_FIXTURE=1 and a sandbox TERN_CONFIG_DIR. The
-- window half lists `fixture.agents(now)` instead of `cx.agents:list()`, takes
-- `fixture.sessions()` for its Tern sessions, reads `fixture.turns(now)`
-- instead of the host's `turns_v2` and an agent's ask dialog from
-- `fixture.verbs.dialog` (an omp 19 ask card or deck, which
-- `fixture.verbs.event` answers as omp does); the block's
-- full-text and to-do reads go to `fixture.final_text` and `fixture.tasks`.
--
-- kv keys the fixture owns (a scenario switch touches only these):
--   fixture_scenario   the scenario name
--   fixture_t0         epoch s the scenario began; ages and cache clocks count from it
--   fixture_mut        what the verbs changed: states, restarts, started (and resumed) agents, sessions and ask cards
--   fixture_calls      { verb, pane, at } of every verb call, newest last
--   fixture_send       the outcome the next `ask` follows (SENDS)
--   fixture_delivered  { pane, text, at } of every text `ask` took

local C = require("../lib/contracts")
local Commands = require("../lib/commands")
local Form = require("../lib/form")
local Places = require("../lib/places")
local cache = require("../lib/cache")
local simul = require("../lib/simul")
local StartOptions = require("../lib/start_options")
local Lapse = require("./lapse")

local fixture = {}
-- The host's `tern` API: present in a fixture run, absent under the plain
-- luau CLI, where a test sets it on this module's environment instead
-- (`getfenv(fixture.set).tern`) and then turns `fixture.enabled` on.
local function live(): boolean
	local api: any = tern
	if api == nil then
		return false
	end
	local config = api.getenv("TERN_CONFIG_DIR") or ""
	return api.getenv("SIMUL_FIXTURE") == "1"
		and string.sub(config, 1, #"/tmp/tern-sandbox/simul/") == "/tmp/tern-sandbox/simul/"
end
fixture.enabled = live()

-- An explicit fixture export can reach only its temp state and its own bar
-- stub. Seed the existing publisher overrides before its first send.
local export_ready = false
function fixture.export_ready(): boolean
	if not fixture.enabled or tern.getenv("SIMUL_FIXTURE_EXPORT") ~= "1" then return false end
	if export_ready then return true end
	local state = tern.getenv("XDG_STATE_HOME") or ""
	if not (string.match(state, "^/tmp/.") or string.match(state, "^/private/tmp/.")
		or string.match(state, "^/var/folders/.") or string.match(state, "^/private/var/folders/.")) then return false end
	local stub = state .. "/bin/sketchybar"
	if not tern.fs.exists(stub) then return false end
	require("../lib/kv").set(tern, "sketchybar", stub)
	require("../lib/kv").set(tern, "export_dir", state .. "/simul")
	export_ready = true
	return true
end
fixture.model_roles = {
	default = "anthropic/claude-sonnet-5-5",
	slow = "anthropic/claude-opus-5-5:max",
	plan = "openai/gpt-6-astra:high",
	smol = "openai-codex/gpt-6.1-terra:auto",
	task = "openai-codex/gpt-6.1-sol:xhigh",
	commit = "openai-codex/gpt-6-luna:auto",
	vision = "openai-codex/gpt-6-astra:auto",
}
-- omp's `cycleOrder` with a role of the user's own in it (`plan`), so the
-- sandbox shows a role set other than omp's default.
fixture.model_cycle = { "smol", "default", "slow", "plan" }
-- A sample of omp's model catalogue (`omp models --json`) in the format
-- lib/model_pick.luau keeps. The sandbox never runs omp.
fixture.models = {}
for _, m in {
	{ "anthropic/claude-haiku-5-5", "Claude Haiku 5.5" }, { "anthropic/claude-sonnet-5-5", "Claude Sonnet 5.5" },
	{ "anthropic/claude-opus-5-5", "Claude Opus 5.5" }, { "anthropic/claude-fable-5-2", "Claude Fable 5.2" },
	{ "cerebras/gpt-oss-120b", "GPT OSS 120B" }, { "cerebras/llama3.1-8b", "Llama 3.1 8B" },
	{ "cerebras/qwen-3-coder-480b", "qwen-3-coder-480b" }, { "cerebras/qwen-3.8-27b", "Qwen3.8 27B" },
	{ "cerebras/zai-glm-4.7", "Z.AI GLM-4.7" }, { "mistral/codestral-latest", "Codestral" },
	{ "mistral/devstral-2512", "Devstral 2" }, { "mistral/deepseek-v4-1-flash-1017", "DeepSeek V4.1 Flash" },
	{ "mistral/zai-glm-5-3", "GLM-5.3" }, { "mistral/zai-glm-5-3-flash", "GLM-5.3-Flash" },
	{ "openai/o3-mini", "o3-mini" }, { "openai/o4-mini", "o4-mini" }, { "openai/gpt-4", "GPT-4" },
	{ "openai-codex/gpt-5.6-terra", "GPT-5.6 Terra" }, { "openai-codex/gpt-6-astra", "GPT-6 Astra" },
	{ "openai-codex/gpt-6-luna", "GPT-6 Luna" }, { "openai-codex/gpt-6-sol", "GPT-6 Sol" },
	{ "openai-codex/gpt-6.1-sol", "GPT-6.1 Sol" }, { "openai-codex/gpt-6.1-terra", "GPT-6.1 Terra" },
	{ "openrouter/~anthropic/claude-haiku-latest", "Claude Haiku Latest" },
	{ "openrouter/~anthropic/claude-sonnet-latest", "Claude Sonnet Latest" },
	{ "openrouter/z-ai/glm-5.3-flash", "GLM 5.3 Flash" }, { "openrouter/z-ai/glm-5.3-prime", "GLM 5.3 Prime" },
	{ "openrouter/z-ai/glm-5v-turbo", "GLM 5V Turbo" },
} do
	table.insert(fixture.models, { selector = m[1], name = m[2], hay = string.lower(m[1] .. " " .. m[2]) })
end
-- An example keybindings file: Option-P cycles backward; the other keys
-- keep omp's defaults.
fixture.omp_keybindings = "app.model.cycleForward: ctrl+p\napp.model.cycleBackward: alt+p\n"
-- The prompt each agent's Edit & resend gave back to "omp's composer"
-- (`fixture.edit_turn`), by pane, until a send to that agent; the window's
-- lib/rewound.luau stands for it in a real poll.
fixture.rewound = {} :: { [string]: string }
-- The panes whose rewind a card's resend asked for (`Agent.rewound_card`).
fixture.rewound_card = {} :: { [string]: boolean }
-- The rewind on the card's answers (`verbs.card_rewind`) until the
-- window's check takes them, by request nonce; the panes whose last card
-- rewind an Undo can still take back.
fixture.card_answers = {} :: { [string]: any }
fixture.card_undo = {} :: { [string]: boolean }
-- omp's idle-compaction settings and its plan for a session's model, as a
-- feed carries them (FEED.md `idle_compaction`): on, from 200K tokens, 300 s
-- for a short cache, server compaction while warm, then Smolscan,
-- Snapcompact and Shake on a cold send. Codex keeps its cache; commandcode's
-- model has no server compaction and no image input.
local OMP_ORDER = { "remote", "smolscan", "snapcompact", "shake" }
local function omp_idle(model: string): any
	local provider = string.match(model, "^[^/]+")
	return { enabled = true, threshold = 200000, timeout_s = 300, order = OMP_ORDER, warm = { "remote" },
		plan = if provider == "commandcode" then { timer = {}, cold = { "smolscan", "shake" }, persistent = false }
			else { timer = { "remote" }, cold = { "smolscan", "snapcompact", "shake" }, persistent = provider == "openai-codex" } }
end

-- A small, synthetic sample of omp's catalogue; no CLI or provider runs.
fixture.cold_catalog = { models = {
	{ selector = "anthropic/claude-opus-5-5", name = "Opus 5.5", contextWindow = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } },
	{ selector = "anthropic/claude-sonnet-5-5", name = "Sonnet 5.5", contextWindow = 1000000, cost = { input = 2, output = 10, cacheRead = 0.1, cacheWrite = 2.5 } },
	{ selector = "openai-codex/gpt-6.1-terra", name = "GPT-6.1 Terra", contextWindow = 500000, cost = { input = 1, output = 5, cacheRead = 0.05, cacheWrite = 0 } },
	-- `plan`'s model, so the cold choices price every role of the cycle.
	{ selector = "openai/gpt-6-astra", name = "GPT-6 Astra", contextWindow = 1000000, cost = { input = 3, output = 15, cacheRead = 0.3, cacheWrite = 0 } },
	{ selector = "commandcode/gpt-6.1-terra", name = "GPT-6.1 Terra", contextWindow = 1050000, cost = { input = 0, output = 0, cacheRead = 0, cacheWrite = 0 } },
} }

-- The judge's verdict: low for a status question or a go-ahead, in the grey
-- band (Cold.unsure) for a message with "maybe", else high.
function fixture.cold_recommend(message: string): any
	local status, go = require("../lib/cold").cues(message)
	local unsure = string.find(string.lower(message), "maybe", 1, true) ~= nil
	return { ok = true, missing = if status or go then 0.1 else 0.8,
		worse = if status or go then 0.08 else 0.6, unrecoverable = if status or go then 0.05 elseif unsure then 0.35 else 0.65, ms = 250 }
end

local function project_dir(project: string): string
	if fixture.enabled and fixture.scenario() == "focus" then
		local dir = require("./focus/cases").dir(project)
		if dir ~= nil then return dir end
	end
	local root = tern.getenv("SIMUL_FIXTURE_ROOT")
	return (root or "/work") .. "/" .. project
end

export type Call = { verb: string, pane: number, at: number, options: StartOptions.Options?, command: string? }

-- A transcript message as `Verbs.transcript` (lib/actions.luau) returns it.
type Message = { role: string, text: string }

-- prototype/run reads this list too. Keep one quoted name per line.
fixture.SCENARIOS = {
	"baseline",
	"policy",
	"code",
	"focus",
	"crew-asks",
	"crew-both",
	"crew-loose",
	"crew-states",
	"crew-many",
	"crew-projects",
	"empty",
	"calm",
	"busy3",
	"landing",
	"lean",
	"pair",
	"quiet",
	"busy6",
	"form",
	"palette",
	"reminder",
	"stale",
	"cold-rule",
	"context-thresholds",
	"undrawn",
	"background",
	"error",
	"noquestion",
	"otherwindow",
	"windows",
	"no-extension", -- baseline; three omps run without Simul's extension, one works
	"no-extension-yet", -- the same, and no omp has it
	"huge",
	"perf",
	"actions",
	"askshape",
	"idle-compact",
	-- idle-compact's cards, "Split the importer" playing its cache to cold in
	-- 45 s through omp's idle compaction (prototype/lapse.luau).
	"idle-lapse",
	-- idle-compact's cards with "Speed up the catalog search" marked done, so
	-- an idle-lane card shows the dashed line after omp's idle compaction
	-- (Card.top_edge, 0.267.0).
	"idle-compact-done",
	-- baseline with two warm idle agents, so the idle lane has two tiers (warm,
	-- then cold) and its rail a warm sleeve, then a gap before the first cold pip.
	"tiers",
	"askdrawer", -- EXPORT (a form with rich text), FORM, SHIP and GALLERY
	"deck", -- busy3 and an omp 19.4 swipe deck of three cards (TRIAGE)
	"cancelled", -- MAIL and DEPS: questions you cancelled (lib/v_cancelled.luau)
	"askposts", -- askdrawer, EXPORT's and SHIP's asking text as posts (lib/v_ask_posts.luau), SITE's reply before your answers, TITLES's work around them
	"interrupted", -- baseline; LEDGER's turn was interrupted before it replied (Esc): its card says so
	"cutoff", -- busy3 after a restart that cut off four agents (lib/cut_off.luau): a press wakes each in 3 s, but RELAY, which does not wake
	"midturn", -- pair and two working agents that wait for you to act outside the chat (mid-turn requests): NAS by its text, SIGN by its needs_you call
	-- The README's captures (tools/shots.sh readme): four cards that need you,
	-- a crew and three agents at work, five idle, over eight projects.
	"showcase",
	"waiting", -- agents in omp's `wait` call: they work through subagents, or wait for a job or a reply; three crews, in one every member waits
} :: { string }

-- The outcomes of `ask`, set by `fixture.set_send`:
--   sent          the text shows in the transcript 1.5 s later
--   not_delivered `ask` takes it, but the agent reports a delivery error and the text never shows
--   unconfirmed   `ask` takes it and the text never shows, with no error
--   changed       `ask` finds the agent changed (it works now) and refuses
--   unreadable    the transcript cannot be read until after the send; then `sent`
fixture.SENDS = { "sent", "not_delivered", "unconfirmed", "changed", "unreadable" } :: { string }

local LATEST = "0.70.0"
local OLD = "0.69.0"
local DEFAULT_DIR = "/tmp/simul-fixture"
local DELIVER_AFTER_S = 1.5
-- A steer or follow-up to a working agent waits in its queue this long, as
-- omp holds one until the running tool ends (`recall` can take it back).
local HELD_S = 25
-- A started agent appears after this delay, as omp takes a moment to start.
-- A resumed session keeps its `resuming` line during the delay.
local LISTED_AFTER_S = 5
local MAX_CALLS = 100
local MAX_DELIVERED = 40
local MAX_STARTED = 20
-- Panes the verbs hand out for `start`; the scenarios use 9001 to 9299.
local FIRST_STARTED_PANE = 9301
local WINDOW_2_GEN = "fixture-window-2-gen"
local FIXTURE_ERROR = "the agent list did not answer"

local K = {
	scenario = "fixture_scenario",
	t0 = "fixture_t0",
	mut = "fixture_mut",
	calls = "fixture_calls",
	send = "fixture_send",
	delivered = "fixture_delivered",
	cuts = "fixture_cuts", -- by pane: the first turn that a rewind took out
}

-- kv access ---------------------------------------------------------------------

-- A kv read or write can raise (a bad store file); the fixture then behaves as
-- if the key were empty.
local function get(key: string): any
	local ok, value = pcall(tern.kv.get, key)
	return if ok then value else nil
end

local function put(key: string, value: any)
	pcall(tern.kv.set, key, value)
end

local function listed(name: string, names: { string }): boolean
	return table.find(names, name) ~= nil
end

function fixture.scenario(): string
	local name = get(K.scenario)
	if type(name) == "string" and listed(name, fixture.SCENARIOS) then
		return name
	end
	local first = tern.getenv("SIMUL_FIXTURE_SCENARIO")
	if first ~= nil and listed(first, fixture.SCENARIOS) then
		return first
	end
	return "baseline"
end

-- What the verbs changed since the scenario began. Keys are `tostring(pane)` so
-- the maps encode as JSON objects.
-- A resumed session (`file`) keeps its title; a plain start or plus has none.
type Started = {
	pane: number, cwd: string, prompt: string, at: number, file: string?, title: string?,
	options: StartOptions.Options?, command: string?,
}
-- An omp 19 form as events left it: the open field, each field's picks or
-- text, any open Other input or note, and the errors after Submit.
type FormState = {
	picked: { [string]: { [string]: boolean } },
	own: { [string]: string },
	values: { [string]: string },
	open: number,
	other: boolean,
	note: { n: number, text: string }?,
	notes: { [string]: { [string]: string } },
	done: boolean,
	errors: { [string]: string },
	-- The highlighted option in each field.
	cursor: { [string]: string },
}
-- An omp 19.4 swipe deck: the form's text, the deck's yes and no labels, and
-- its cards (a title, then a line of text or code; labels of their own).
type DeckSpec = {
	intro: string,
	yes: string,
	no: string,
	cards: { { title: string, text: string?, code: string?, yes: string?, no: string? } },
}
-- A deck as the events left it: each decided card's verdict ("yes", "no",
-- "skip") in order, and done once submitted or cancelled.
type DeckState = { verdicts: { string }, done: boolean }
type Mut = {
	states: { [string]: { state: string, at: number, from: string?, result: string? } },
	restarted: { [string]: { at: number, turn: boolean } },
	dismissed: { [string]: boolean },
	-- Of those, the ones the experimental `auto_dismiss` setting dismissed.
	auto: { [string]: boolean },
	woke: { [string]: boolean },
	-- Of those, the ones snoozed (0.79.0), and a snoozed one's own wake time
	-- (0.83.0).
	snoozed: { [string]: boolean },
	alerts: { [string]: string },
	-- Agents whose alert the roster cleared (`verbs.seen`), until their state changes.
	seen: { [string]: boolean },
	-- Agents whose card you read in Simul (window.luau `mark_read`), until
	-- their state changes.
	read: { [string]: boolean },
	sessions: { [string]: number },
	started: { Started },
	-- The HTML forms the events left as they are now, by pane.
	forms: { [string]: FormState },
	-- The swipe decks the events left as they are now, by pane.
	decks: { [string]: DeckState },
	sides: { [string]: { serial: number, active_until: number, rows: { any } } },
	-- The background agents brought here or closed, by pane.
	gone: { [string]: boolean },
	cold: { [string]: any },
	next_pane: number,
}

local function fresh_mut(): Mut
	return { states = {}, restarted = {}, dismissed = {}, auto = {}, woke = {}, snoozed = {}, alerts = {}, seen = {}, read = {}, sessions = {}, started = {}, forms = {}, decks = {}, sides = {}, gone = {}, cold = {}, next_pane = FIRST_STARTED_PANE }
end

local function mutations(): Mut
	local raw = get(K.mut)
	if type(raw) ~= "table" then
		return fresh_mut()
	end
	local out = fresh_mut()
	for _, name in { "states", "restarted", "dismissed", "auto", "woke", "snoozed", "alerts", "seen", "read", "sessions", "started", "forms", "decks", "sides", "gone", "cold" } do
		if type(raw[name]) == "table" then
			(out :: any)[name] = raw[name]
		end
	end
	if type(raw.next_pane) == "number" then
		out.next_pane = raw.next_pane
	end
	return out
end

-- The epoch second the scenario began. A scenario that nobody switched to
-- begins at its first read.
local function epoch(now: number): number
	local t0 = get(K.t0)
	if type(t0) == "number" then
		return t0
	end
	put(K.t0, now)
	return now
end

-- Switches the scenario and forgets what the verbs changed. Nothing else is
-- touched: the `ask` outcome stays, so a test sets it once.
function fixture.set(name: string): boolean
	if not fixture.enabled or not listed(name, fixture.SCENARIOS) then
		return false
	end
	put(K.scenario, name)
	put(K.t0, os.time())
	put(K.mut, fresh_mut())
	put(K.calls, {})
	put(K.delivered, {})
	put(K.cuts, {})
	table.clear(fixture.rewound)
	table.clear(fixture.rewound_card)
	-- A reply that made a fixture worker yours (lib/crew_choice.luau) is
	-- forgotten with the rest.
	for _, agent in fixture.agents(os.time()) do
		local key = C.report_key(fixture.cold_session(agent.pane))
		put(key, nil)
		put(key .. "~w", nil)
	end
	return true
end

-- The fixture projects' logos (prototype/logos), as a settings `logos` value
-- names them; the roster uses them while the settings name none. Three of the
-- eight projects have one, so a logo and an initial show side by side.
-- What `omp usage --json` answers (lib/quota.luau): Claude on two accounts, a
-- short window with less left than its week, an old reading and a balance.
function fixture.quota(): any
	local now = os.time() * 1000
	local HOUR = 3600000
	local function limit(id: string, used: number, hours: number?, resets: number?, tier: string?): any
		return { id = id, amount = { usedFraction = used, unit = "percent" }, scope = { tier = tier },
			window = if hours ~= nil then { id = id, label = id, durationMs = hours * HOUR, resetsAt = now + (resets :: number) * HOUR } else nil }
	end
	return { reports = {
		{ provider = "openai-codex", fetchedAt = now, limits = { limit("codex:7d", 0.62, 168, 153) } },
		{ provider = "anthropic", fetchedAt = now, limits = { limit("claude:5h", 0.1, 5, 3), limit("claude:7d", 0.84, 168, 37), limit("claude:7d:fable", 1, 168, 37, "fable") } },
		{ provider = "anthropic", fetchedAt = now, limits = { limit("claude:5h", 0, 5, 5), limit("claude:7d", 0.6, 168, 90) } },
		{ provider = "commandcode", fetchedAt = now, limits = { limit("cc:5h", 0.94, 5, 2), limit("cc:7d", 0.4, 168, 100), limit("cc:balance", 0) } },
		{ provider = "cursor", fetchedAt = now - 2 * HOUR, limits = { limit("cursor:month", 0, 744, 297) } },
		{ provider = "neuralwatt", fetchedAt = now, limits = { limit("nw:balance", 0.35) } },
	} }
end

function fixture.logos(): { [string]: string }
	if not fixture.enabled then
		return {}
	end
	local dir = tern.plugin.dir .. "/prototype/logos/"
	return {
		["ledger-app"] = dir .. "ledger-app.png",
		mailroom = dir .. "mailroom.png",
		["pixel-forge"] = dir .. "pixel-forge.png",
		keystone = dir .. "keystone.png",
	}
end

-- The past sessions of the fixture's project directories (`/work/<project>`):
-- titles and ages only, behind paths nothing opens. pixel-forge has none (its
-- card has no last line) and mailroom one (no `older` button). A session a
-- stub agent resumed is live, so it is left out, as the host's look would.
local PAST: { [string]: { { title: string, age: number } } } = {
	["ledger-app"] = {
		{ title = "\u{eafe} LEDGER: Split the import job", age = 3 * 3600 },
		{ title = "Audit the ledger tables", age = 26 * 3600 },
		{ title = "\u{eafe} LEDGER: Fix the rounding in the exports", age = 2 * 86400 },
		{ title = "Move the nightly job to the queue", age = 4 * 86400 },
		{ title = "Draft the schema notes for the review", age = 6 * 86400 },
		{ title = "Rename the CSV columns", age = 9 * 86400 },
	},
	papyrus = {
		{ title = "\u{f0453} SHIP: Tag the 2.4 release", age = 5 * 3600 },
		{ title = "Write the changelog for 2.4", age = 2 * 86400 },
		{ title = "Check the PDF fonts", age = 8 * 86400 },
	},
	mailroom = {
		{ title = "\u{f0237} PILOT: Rotate the old keys", age = 2 * 86400 },
	},
	["raven-kit"] = {
		{ title = "Tidy the lane tabs", age = 40 * 60 },
		{ title = "Probe the spinner icons", age = 30 * 3600 },
		{ title = "Port the cache rules", age = 3 * 86400 },
		{ title = "Write the phone layout notes", age = 12 * 86400 },
	},
	["atlas-docs"] = {
		{ title = "\u{f0453} ATLAS: Fix the broken anchors", age = 7 * 3600 },
		{ title = "Sort the glossary", age = 5 * 86400 },
	},
	["quill-notes"] = {
		{ title = "Import the old notes", age = 2 * 86400 },
		{ title = "Pick a sync format", age = 6 * 86400 },
	},
	["harbor-ci"] = {
		{ title = "Pin the runner image", age = 9 * 3600 },
		{ title = "Split the slow test job", age = 3 * 86400 },
		{ title = "Cache the build tools", age = 10 * 86400 },
	},
	-- A project with a Tern session and no agent (fixture.sessions).
	["orbit-maps"] = {
		{ title = "\u{f0453} ORBIT: Redraw the tile cache", age = 20 * 3600 },
		{ title = "Swap the geocoder", age = 4 * 86400 },
	},
}

local function past_file(project: string, n: number): string
	return DEFAULT_DIR .. "/past/" .. project .. "/" .. tostring(n) .. ".jsonl"
end

function fixture.past(now: number): { [string]: { C.PastSession } }
	local out: { [string]: { C.PastSession } } = {}
	if not fixture.enabled then
		return out
	end
	local t0 = epoch(now)
	local live: { [string]: boolean } = {}
	for _, started in mutations().started do
		if type(started.file) == "string" then
			live[started.file] = true
		end
	end
	for project, sessions in PAST do
		local list: { C.PastSession } = {}
		for i, session in sessions do
			local file = past_file(project, i)
			if not live[file] then
				table.insert(list, { file = file, title = session.title, at = t0 - session.age })
			end
		end
		if #list > 0 then
			out[project_dir(project)] = list
		end
	end
	return out
end

-- What the session explorer says of the fixture's past sessions (canned, as
-- Past.parse_summaries would give them from the files), by `<project>/<n>` of
-- their file names: how long each ran (it ended when it was last written), the
-- user messages, the model, the first prompt, the last reply and the files it
-- edited. atlas-docs's second session has none: its explorer shows `no
-- summary`.
local OPUS, SONNET, HAIKU = "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5"
local SUMMARIES: { [string]: { ran: number, turns: number, model: string, prompt: string, outcome: string, files: { string }? } } = {
	["ledger-app/1"] = {
		ran = 52 * 60, turns = 9, model = OPUS,
		prompt = "The nightly import job takes 40 minutes and blocks the exports. Split it into a fetch step and a write step so the exports can run while the fetch waits on the bank API.",
		outcome = "Split `import_job` into `fetch_statements` and `write_entries`, joined by a queue table. The exports no longer wait: **12 min** end to end in the staging run. Tests pass; the old job name stays as an alias until the cron change lands.",
		files = { "jobs/import.py", "jobs/queue.py", "tests/test_import.py" },
	},
	["ledger-app/2"] = {
		ran = 25 * 60, turns = 4, model = OPUS,
		prompt = "Audit the ledger tables for rows that break double entry: every journal must sum to zero. Report, do not fix.",
		outcome = "Found **3 journals** that do not balance, all from the 2025-09 migration (ids 88121, 88140, 88177), each off by a rounding cent. The report is in `ledger-audit.md`; nothing changed.",
		files = { "notes/ledger-audit.md" },
	},
	["ledger-app/3"] = {
		ran = 74 * 60, turns = 14, model = OPUS,
		prompt = "The CSV export rounds each line, then sums, so the total is off by a cent on long statements. Fix it so the total matches the ledger.",
		outcome = "Exports now sum in exact decimals and round once at the end. Added a property test over 10,000 random statements; the old snapshots needed one cent of change in two files.",
		files = { "exports/csv.py", "tests/test_exports.py", "tests/snapshots/long.csv" },
	},
	["ledger-app/4"] = {
		ran = 38 * 60, turns = 6, model = SONNET,
		prompt = "Move the nightly job from cron to the job queue, with retries.",
		outcome = "The nightly job is a queue task with 3 retries and a 10 min back-off. The cron entry is gone. Not deployed: the queue worker needs the new env var `LEDGER_QUEUE_URL` first.",
		files = { "jobs/nightly.py", "deploy/cron.yml", "deploy/worker.yml" },
	},
	["ledger-app/5"] = {
		ran = 18 * 60, turns = 3, model = SONNET,
		prompt = "Draft schema notes for Thursday's review: the tables, their owners, and what changed since June.",
		outcome = "Draft in `schema-notes.md`: 14 tables, 3 changed since June (`journals`, `accounts`, `fx_rates`). Open question for the review: who owns `fx_rates`.",
		files = { "docs/schema-notes.md" },
	},
	["ledger-app/6"] = {
		ran = 9 * 60, turns = 2, model = HAIKU,
		prompt = "Rename the CSV columns to snake_case.",
		outcome = "Renamed 11 columns in the export header. The import side reads both names for one release.",
		files = { "exports/csv.py" },
	},
	["papyrus/1"] = {
		ran = 31 * 60, turns = 5, model = OPUS,
		prompt = "Tag the 2.4 release: bump the version, check the changelog, build, tag.",
		outcome = "Tagged **v2.4.0** and pushed the tag. The build artefacts are in `dist/`. Did not publish to the registry: you asked to do that by hand.",
		files = { "package.json", "CHANGELOG.md" },
	},
	["papyrus/2"] = {
		ran = 22 * 60, turns = 4, model = SONNET,
		prompt = "Write the changelog for 2.4 from the merged PRs since 2.3.",
		outcome = "Changelog for 2.4: 6 features, 9 fixes, 1 breaking change (the `--legacy-fonts` flag is gone). Grouped by area, each with its PR number.",
		files = { "CHANGELOG.md" },
	},
	["papyrus/3"] = {
		ran = 47 * 60, turns = 8, model = OPUS,
		prompt = "Some PDFs render with a fallback font on Linux. Find out which fonts are not embedded.",
		outcome = "Two fonts were subset but not embedded when the input used a system font: `Inter` and `Source Serif`. Fixed the embed flag; the 12 sample PDFs now show no fallback in `pdffonts`.",
		files = { "render/fonts.ts", "render/pdf.ts" },
	},
	["mailroom/1"] = {
		ran = 15 * 60, turns = 3, model = SONNET,
		prompt = "Rotate the old DKIM keys and the SMTP relay password. Keep the old ones valid for a day.",
		outcome = "New DKIM selector `mr2026b` is published; the old one stays until tomorrow 10:00. The relay password is rotated in the vault. Remove `mr2025a` from DNS after the overlap.",
	},
	["raven-kit/1"] = {
		ran = 12 * 60, turns = 3, model = OPUS,
		prompt = "The lane tabs wrap on the phone at 390 px. Tidy them so they stay on one line.",
		outcome = "The lane tabs drop their counts below 420 px and keep the dot, so all four fit at 390 px. Checked in the sandbox at 390 and 760.",
		files = { "lanes.css" },
	},
	["raven-kit/2"] = {
		ran = 41 * 60, turns = 7, model = OPUS,
		prompt = "Probe which spinner icons Tern renders and how big they are.",
		outcome = "`starburst` and `braille` render at about 16 px; `dots` and `line` draw nothing. The table is in `spinners.md`.",
		files = { "notes/spinners.md" },
	},
	["raven-kit/3"] = {
		ran = 66 * 60, turns = 11, model = OPUS,
		prompt = "Port the cache rules from the old Python helper to Luau, same thresholds.",
		outcome = "Ported to `cache.luau` with the same thresholds (warm under 5 min, cold over 60). 18 cases carried over to the Luau tests; all pass.",
		files = { "lib/cache.luau", "tests/cache.test.luau" },
	},
	["raven-kit/4"] = {
		ran = 20 * 60, turns = 3, model = SONNET,
		prompt = "Write notes on the phone layout: what changes below 520 px and why.",
		outcome = "Notes in `phone.md`: one lane at a time, tabs on top, no dock, sheets full width. Two open questions about landscape.",
		files = { "docs/phone.md" },
	},
	["atlas-docs/1"] = {
		ran = 28 * 60, turns = 5, model = SONNET,
		prompt = "The link checker reports 23 broken anchors. Fix them.",
		outcome = "Fixed 21 anchors (headings that were renamed). Two point into the API reference that is generated at build time; left them and opened an issue.",
		files = { "guide/setup.md", "guide/deploy.md", "guide/faq.md" },
	},
	["quill-notes/1"] = {
		ran = 58 * 60, turns = 10, model = OPUS,
		prompt = "Import my old notes from the Evernote export in ~/Downloads/notes.enex.",
		outcome = "Imported 312 notes and 41 attachments. 6 notes had broken HTML and came in as plain text; they carry the tag `import-check`.",
		files = { "import/enex.ts" },
	},
	["quill-notes/2"] = {
		ran = 35 * 60, turns = 6, model = OPUS,
		prompt = "Compare sync formats for the notes: plain Markdown files, SQLite, or Automerge. Recommend one.",
		outcome = "Recommendation: **plain Markdown files** with front matter, synced by the folder. SQLite is faster but merges badly; Automerge is heavy for one user. The write-up is in `sync.md`.",
		files = { "docs/sync.md" },
	},
	["harbor-ci/1"] = {
		ran = 14 * 60, turns = 3, model = SONNET,
		prompt = "Pin the CI runner image so the builds stop breaking on upstream updates.",
		outcome = "Pinned `runner:24.04` by digest in both workflows. Renovate now opens a PR when the digest changes.",
		files = { ".github/workflows/ci.yml", ".github/workflows/release.yml", "renovate.json" },
	},
	["harbor-ci/2"] = {
		ran = 49 * 60, turns = 8, model = OPUS,
		prompt = "The test job takes 22 minutes. Split it so it runs in parallel.",
		outcome = "Split into 4 shards by timing data; the slowest shard is 7 min. The integration tests stay in one shard because they share a database.",
		files = { ".github/workflows/ci.yml", "scripts/shard.sh" },
	},
	["harbor-ci/3"] = {
		ran = 21 * 60, turns = 4, model = SONNET,
		prompt = "Cache the build tools between CI runs.",
		outcome = "Cached the toolchain and the package store by lockfile hash. A warm run saves about 3 minutes.",
		files = { ".github/workflows/ci.yml" },
	},
	["orbit-maps/1"] = {
		ran = 83 * 60, turns = 15, model = OPUS,
		prompt = "The tile cache draws stale tiles after a style change. Redraw it so a style change invalidates the right tiles only.",
		outcome = "Tiles are now keyed by style hash and zoom. A style change drops only the layers whose rules changed; a full redraw at zoom 12 went from 9 s to 1.4 s.",
		files = { "src/cache/tiles.rs", "src/style/hash.rs", "tests/cache.rs" },
	},
	["orbit-maps/2"] = {
		ran = 44 * 60, turns = 7, model = OPUS,
		prompt = "Swap the geocoder from the paid API to the self-hosted one. Keep the old one as a fallback.",
		outcome = "The self-hosted geocoder answers first; the paid API is the fallback on a timeout over 800 ms. 97 of 100 sample addresses match the old results.",
		files = { "src/geo/client.rs", "config/geocoder.toml" },
	},
}

-- The canned summaries of these fixture sessions (by their files), as the
-- host's read would keep them; a session with none is left out.
function fixture.summaries(sessions: { C.PastSession }): { [string]: C.PastSummary }
	local out: { [string]: C.PastSummary } = {}
	for _, session in sessions do
		local project, n = string.match(session.file, "/past/([^/]+)/(%d+)%.jsonl$")
		local canned = if project ~= nil and n ~= nil then SUMMARIES[project .. "/" .. n] else nil
		if canned ~= nil then
			out[session.file] = {
				prompt = canned.prompt,
				outcome = canned.outcome,
				started = session.at - canned.ran,
				ended = session.at,
				turns = canned.turns,
				model = canned.model,
				files = canned.files or {},
			}
		end
	end
	return out
end

-- Find's closed sessions (lib/archive.luau) in place of the host's index: the
-- past sessions above with their canned first prompts, plus sessions the
-- past look never lists: older ones, and folders with no project card. Under
-- the `focus` scenario they sit under its home. The archive-only files
-- resume as unknown sessions.
local ARCHIVE: { { project: string, home: string, title: string, age: number, prompt: string } } = {
	{ project = "ledger-app", home = "Projects/ledger-app", title = "Port the cron schedule to UTC", age = 14 * 86400, prompt = "The nightly cron runs at local time and skips a day at DST. Move it to UTC." },
	{ project = "ledger-app", home = "Projects/ledger-app", title = "Add the FX rates table", age = 19 * 86400, prompt = "Add an fx_rates table and backfill it from the sample rates feed." },
	{ project = "raven-kit", home = "Projects/raven-kit", title = "Move the poller off cron", age = 27 * 86400, prompt = "The poller still runs from a cron entry. Move it into the host timer." },
	{ project = "billing-v1", home = "Projects/billing-v1", title = "Retire the old invoice cron", age = 63 * 86400, prompt = "The v1 invoice cron still runs every night. Find what reads its output, then turn it off." },
	{ project = "billing-v1", home = "Projects/billing-v1", title = "Export the unpaid invoices", age = 70 * 86400, prompt = "Export the unpaid v1 invoices to CSV for the migration." },
	{ project = "photo-archive", home = "Personal/photo-archive", title = "Collect the sample photos", age = 9 * 86400, prompt = "Set a monthly cron that copies the sample photos into photo-archive/incoming." },
	{ project = "scratch", home = "scratch", title = "Test a cron parser", age = 29 * 86400, prompt = "Compare two cron expression parsers on the crontab samples." },
}

function fixture.archive(now: number): { { file: string, at: number, cwd: string, title: string, prompt: string? } }
	local out: { { file: string, at: number, cwd: string, title: string, prompt: string? } } = {}
	if not fixture.enabled then
		return out
	end
	local t0 = epoch(now)
	local focus = fixture.scenario() == "focus"
	for project, sessions in PAST do
		for i, session in sessions do
			local canned = SUMMARIES[project .. "/" .. tostring(i)]
			table.insert(out, { file = past_file(project, i), at = t0 - session.age, cwd = project_dir(project), title = session.title, prompt = if canned ~= nil then canned.prompt else nil })
		end
	end
	local home = if focus then require("./focus/cases").HOME else nil
	for i, e in ARCHIVE do
		local cwd = if home ~= nil then home .. "/" .. e.home else project_dir(e.project)
		table.insert(out, { file = DEFAULT_DIR .. "/archive/" .. e.project .. "/" .. tostring(i) .. ".jsonl", at = t0 - e.age, cwd = cwd, title = e.title, prompt = e.prompt })
	end
	return out
end

-- Canned layer facts use the agents' /work folders. The git timestamps below
-- are ages in seconds, converted to epochs by fixture.layers. Repos include
-- the cards' own folders; the view leaves those out of the repos card.
local LAYER_GIT: { [string]: C.LayerGit } = {
	-- Its changed files, commits to push and last subject (the row forms).
	["ledger-app"] = { b = "migrate-schema", def = false, d = 7, a = 3, t = 25 * 60, s = "Split the import job",
		f = { { x = ".M", p = "src/import.ts" }, { x = "M.", p = "src/schema.sql" }, { x = "??", p = "notes/migration.md" }, { x = "D.", p = "old/legacy.sql" } },
		c = { { h = "a1b2c3d", s = "Add the rollback step" }, { h = "e4f5a6b", s = "Split the import job" } } },
	papyrus = { b = "main", def = true, d = 0, a = 0, t = 2 * 3600 },
	mailroom = { b = "rotate-keys", def = false, d = 2, a = 0, t = 50 * 60 },
	["raven-kit"] = { b = "projects/layer-chips-in-card-headers", def = false, d = 14, a = 6, t = 8 * 60 },
	["atlas-docs"] = { b = "main", def = true, d = 1, a = 0, t = 7 * 3600 },
	["quill-notes"] = { b = "main", def = true, d = 0, a = 0, t = 2 * 86400 },
	["harbor-ci"] = { b = "pin-runner", def = false, d = 3, a = 1, t = 9 * 3600 },
	["pixel-forge"] = { b = "main", def = true, d = 0, a = 0, t = 30 * 60 },
	["kiln-tools"] = { b = "main", def = true, d = 0, a = 0, t = 12 * 86400 },
	["orbit-maps"] = { b = "tile-cache", def = false, d = 5, a = 0, t = 20 * 3600 },
	["courier-kit"] = { b = "preview-spikes", def = false, d = 9, a = 2, t = 40 * 60 },
	inkwell = { b = "main", def = true, d = 0, a = 0, t = 3 * 3600 },
	["tide-api"] = { b = "main", def = true, d = 4, a = 0, t = 26 * 3600 },
	["marlin-sdk"] = { b = "v3", def = false, d = 0, a = 1, t = 4 * 86400 },
	dotfiles = { b = "main", def = true, d = 2, a = 0, t = 6 * 86400 },
	["ferry-cli"] = { b = "main", def = true, d = 0, a = 0, t = 21 * 86400 },
	["lumen-site"] = { b = "redesign", def = false, d = 11, a = 0, t = 45 * 86400 },
	["retired-tools"] = { b = "main", def = true, d = 0, a = 0, t = 100 * 86400 },
}
-- The fixture's one layer provider: an issue tracker, in the shape of the
-- example in docs/reference/layer-providers.md (open, P0, P1, opened in 7
-- days per folder).
local TRACKER: { [string]: { o: number, p0: number, p1: number, n7: number } } = {
	["ledger-app"] = { o = 23, p0 = 1, p1 = 4, n7 = 6 },
	papyrus = { o = 9, p0 = 0, p1 = 1, n7 = 2 },
	mailroom = { o = 41, p0 = 0, p1 = 7, n7 = 11 },
	["raven-kit"] = { o = 64, p0 = 0, p1 = 9, n7 = 18 },
	["atlas-docs"] = { o = 5, p0 = 0, p1 = 0, n7 = 0 },
	["harbor-ci"] = { o = 12, p0 = 2, p1 = 3, n7 = 4 },
	["courier-kit"] = { o = 37, p0 = 0, p1 = 5, n7 = 12 },
	["tide-api"] = { o = 18, p0 = 0, p1 = 2, n7 = 5 },
	["marlin-sdk"] = { o = 7, p0 = 0, p1 = 1, n7 = 0 },
}

-- Layer views (docs/reference/layer-providers.md, "Values and views"): a
-- week of tickets opened per day, summing to n7,
-- in a fixed pattern so the shots repeat.
local WEEK_SHAPE = { 1, 3, 0, 2, 4, 1, 2 }
local function week_of(total: number): { number }
	local out: { number } = {}
	local left = total
	for i = 1, 7 do
		local v = if i == 7 then left else math.min(left, math.floor(total * WEEK_SHAPE[i] / 13 + 0.5))
		left -= v
		table.insert(out, v)
	end
	return out
end

-- With SIMUL_FIXTURE_TICKETS=1 the tracker also lists a folder's top
-- tickets, each a draft whose prompt goes in the new agent's message, and
-- suggests its counts for the new-agent form's start page (lib/start_lane.luau).
type Ticket = { id: string, p: string, t: string, ask: string }
local TICKETS: { [string]: { Ticket } } = {
	["ledger-app"] = {
		{ id = "LED-17", p = "P0", t = "Totals drift after a rollback", ask = "Fix LED-17: the ledger totals drift after a rollback. Reproduce it with the rollback fixture, find where the totals are cached, fix it and add a test." },
		{ id = "LED-21", p = "P1", t = "Import stalls on files over 2 GB", ask = "Fix LED-21: the import job stalls on files over 2 GB. Profile the reader, stream the file in chunks and add a test with a large fixture." },
		{ id = "LED-24", p = "P1", t = "Schema docs miss the new columns", ask = "Do LED-24: the schema docs miss the columns that migrate-schema adds. Update docs/schema.md from src/schema.sql." },
	},
	["raven-kit"] = {
		{ id = "RK-88", p = "P1", t = "Chips overflow the card header", ask = "Fix RK-88: layer chips overflow the card header at narrow widths. Make them wrap or fold behind a count." },
		{ id = "RK-91", p = "P1", t = "Sheet loses its scroll on toggle", ask = "Fix RK-91: the layer sheet jumps to the top after a toggle. Keep its scroll offset across renders." },
	},
	["harbor-ci"] = {
		{ id = "HCI-4", p = "P0", t = "Runner pin breaks the arm64 job", ask = "Fix HCI-4: the runner pin breaks the arm64 job. Find the image tag that has both architectures and pin it." },
		{ id = "HCI-6", p = "P0", t = "Cache key ignores the lockfile", ask = "Fix HCI-6: the CI cache key ignores the lockfile, so stale modules ship. Add the lockfile hash to the key." },
	},
}

local function tracker_provider(): C.LayerProvider
	local tickets = tern.getenv("SIMUL_FIXTURE_TICKETS") == "1"
	local dirs: { [string]: C.LayerFacts } = {}
	for name, t in TRACKER do
		local bits: { C.LayerBit } = {}
		if t.p0 > 0 then table.insert(bits, { text = "P0 " .. tostring(t.p0), tone = "bad" }) end
		if t.p1 > 0 then table.insert(bits, { text = "P1 " .. tostring(t.p1) }) end
		table.insert(bits, { text = tostring(t.o) .. " open", tone = "strong" })
		-- Quiet (the provider's own call): no P0 and nothing new this week.
		local facts: C.LayerFacts = { bits = bits, title = string.format("%d open tickets · %d opened this week", t.o, t.n7), quiet = t.p0 == 0 and t.n7 == 0,
			vals = { p0 = t.p0, p1 = t.p1, o = t.o, n7 = t.n7, week = week_of(t.n7) } }
		if tickets and TICKETS[name] ~= nil then
			local items: { C.LayerItem } = {}
			for _, k in TICKETS[name] do
				table.insert(items, { key = k.id, text = k.t, sub = k.p .. " · " .. k.id, tone = if k.p == "P0" then "bad" else nil,
					tap = { kind = "draft", label = "Draft", title = k.id .. ": " .. k.t, prompt = k.ask } })
			end
			facts.items = items
		end
		dirs["/work/" .. name] = facts
	end
	return { id = "tracker", label = "Tracker", icon = "list-checks", title = "Open tickets and their priorities", every = 180, forge = false, dirs = dirs,
		cols = { { id = "p0", label = "P0" }, { id = "p1", label = "P1" }, { id = "o", label = "Open" }, { id = "n7", label = "New" }, { id = "week", label = "Opened per day", kind = "trend" } },
		view = { shape = "table", bar = "o", start = if tickets then { "p0", "p1", "o" } else nil } }
end

-- The omp layer: what omp/stats-layer.sh answers (every value as a col,
-- cost and sessions as its own facts, the `window` option), for the
-- fixture's /work folders. Usage in 7 days: cost ($), sessions, requests,
-- tokens, failed requests, minutes since the last request, the 7 days
-- before ($), the share of the week in the last 24 hours, and 30 days as
-- weeks. Folders not listed had no omp use.
type OmpUse = { cost: number, s: number, r: number, tok: number, f: number, last: number, prev: number, day: number, month: number }
local OMP_USE: { [string]: OmpUse } = {
	["ledger-app"] = { cost = 412.6, s = 14, r = 6120, tok = 1.21e9, f = 31, last = 4, prev = 288.0, day = 0.31, month = 3.4 },
	papyrus = { cost = 18.57, s = 3, r = 279, tok = 5.4e7, f = 2, last = 130, prev = 22.1, day = 0.0, month = 4.1 },
	mailroom = { cost = 96.4, s = 6, r = 1390, tok = 2.8e8, f = 9, last = 52, prev = 41.2, day = 0.22, month = 2.6 },
	["raven-kit"] = { cost = 2954.1, s = 85, r = 47801, tok = 8.9e9, f = 46, last = 1, prev = 2480.5, day = 0.19, month = 3.9 },
	["atlas-docs"] = { cost = 4.12, s = 1, r = 38, tok = 6.1e6, f = 0, last = 7 * 60, prev = 0, day = 0.0, month = 2.0 },
	["harbor-ci"] = { cost = 61.3, s = 5, r = 820, tok = 1.6e8, f = 66, last = 9 * 60, prev = 70.4, day = 0.0, month = 3.1 },
	["pixel-forge"] = { cost = 7.9, s = 2, r = 112, tok = 1.9e7, f = 0, last = 35, prev = 3.3, day = 0.64, month = 3.2 },
	["orbit-maps"] = { cost = 133.0, s = 4, r = 1720, tok = 3.6e8, f = 12, last = 20 * 60, prev = 190.8, day = 0.0, month = 3.6 },
	["courier-kit"] = { cost = 64.8, s = 8, r = 2180, tok = 3.2e8, f = 14, last = 41, prev = 51.2, day = 0.28, month = 3.8 },
	inkwell = { cost = 0.84, s = 1, r = 14, tok = 1.2e6, f = 0, last = 3 * 60, prev = 1.2, day = 1.0, month = 1.5 },
	["tide-api"] = { cost = 39.5, s = 3, r = 560, tok = 1.1e8, f = 3, last = 26 * 60, prev = 12.0, day = 0.0, month = 2.2 },
	["marlin-sdk"] = { cost = 12.2, s = 1, r = 190, tok = 3.3e7, f = 0, last = 4 * 1440, prev = 15.8, day = 0.0, month = 4.4 },
	dotfiles = { cost = 2.1, s = 2, r = 41, tok = 4.0e6, f = 0, last = 6 * 1440, prev = 0.9, day = 0.0, month = 2.9 },
}
local OMP_WORDS: { [string]: string } = { ["24h"] = "24 hours", ["7d"] = "7 days", ["30d"] = "30 days" }
-- A week's spend per day in a fixed pattern, so the shots repeat.
local OMP_DAYS = { 0.08, 0.14, 0.06, 0.2, 0.24, 0.12, 0.16 }

-- One folder's usage in the window; nil when omp was not used in it.
local function omp_scaled(u: OmpUse, window: string): OmpUse?
	local k = if window == "24h" then u.day elseif window == "30d" then u.month else 1
	if (window == "24h" and u.last > 1440) or (window == "7d" and u.last > 7 * 1440) or k <= 0 then
		return nil
	end
	local function n(v: number): number
		return math.max(1, math.floor(v * k + 0.5))
	end
	return {
		cost = u.cost * k,
		s = if window == "24h" then math.max(1, math.floor(u.s * math.min(1, k * 2) + 0.5)) else n(u.s),
		r = n(u.r),
		tok = u.tok * k,
		f = math.floor(u.f * k + 0.5),
		last = u.last,
		prev = u.prev * k,
		day = u.day,
		month = u.month,
	}
end

-- The omp layer's answer (JSON-shaped, as from a provider) for `window`;
-- with `dirs`, a run's facts for those folders, else the describe answer.
function fixture.omp_answer(window: string, dirs: { string }?, now: number): any
	local out: any = {
		simul_layer = 1,
		label = "omp " .. window,
		icon = "gauge",
		title = "omp usage in the last " .. OMP_WORDS[window],
		every = 300,
		options = { window = { label = "Window", values = { "24h", "7d", "30d" }, default = "7d" } },
		cols = {
			{ id = "cost", label = "Cost", kind = "money" },
			{ id = "sessions", label = "Sessions", unit = "sessions", unit_one = "session" },
			{ id = "failed", label = "Failed", kind = "percent" },
			{ id = "change", label = "Change", kind = "delta" },
			{ id = "tokens", label = "Tokens", kind = "tokens", unit = "tokens" },
			{ id = "requests", label = "Requests", unit = "requests", unit_one = "request" },
			{ id = "last", label = "Last request", kind = "age" },
			{ id = "days", label = "Spend per day", kind = "trend" },
		},
		view = { shape = "bars", bar = "cost", facts = { "cost", "sessions" } },
		dirs = {},
	}
	if dirs == nil then return out end
	local total, sessions, tokens = 0, 0, 0
	for _, dir in dirs do
		local base = OMP_USE[string.match(dir, "([^/]+)$") or ""]
		local u = if base ~= nil then omp_scaled(base, window) else nil
		if u == nil then continue end
		total += u.cost
		sessions += u.s
		tokens += u.tok
		local failed = if u.r > 0 then u.f * 100 / u.r else 0
		local change = if u.prev > 0 then (u.cost / u.prev - 1) * 100 else 100
		local cost = if u.cost >= 100 then string.format("$%d", math.floor(u.cost + 0.5)) else string.format("$%.2f", u.cost)
		local days: { number } = {}
		for _, share in OMP_DAYS do table.insert(days, math.floor(u.cost * share * 100 + 0.5) / 100) end
		out.dirs[dir] = {
			bits = { { text = cost, tone = "strong" }, { text = tostring(u.s) .. (if u.s == 1 then " session" else " sessions") } },
			title = string.format("omp, last %s: %s · %d sessions · %d requests · %d failed", OMP_WORDS[window], cost, u.s, u.r, u.f),
			quiet = u.cost < 1,
			vals = { cost = u.cost, sessions = u.s, failed = failed, change = change, tokens = u.tok, requests = u.r, last = now - u.last * 60, days = days },
			tones = { cost = "strong", failed = if failed >= 5 then "warn" else nil, change = if change >= 50 then "warn" else nil },
		}
	end
	out.totals = {
		{ label = "Cost", value = string.format("$%d", math.floor(total + 0.5)) },
		{ label = "Sessions", value = tostring(sessions) },
		{ label = "Tokens", value = string.format("%.1fB", tokens / 1e9) },
	}
	return out
end

-- kiln-tools has PRs but no tracker project; atlas-docs a forge with none open.
local LAYER_FORGE: { [string]: C.LayerForge } = {
	-- Its open PRs and issues (the row forms).
	["ledger-app"] = { pr = 2, is = 3,
		prs = { { n = 42, t = "Migrate the ledger schema", u = "https://github.com/acme/ledger-app/pull/42" }, { n = 40, t = "Batch the import job", u = "https://github.com/acme/ledger-app/pull/40" } },
		iss = { { n = 17, t = "Totals drift after a rollback", u = "https://github.com/acme/ledger-app/issues/17" }, { n = 15, t = "Import stalls on large files", u = "https://github.com/acme/ledger-app/issues/15" } } },
	papyrus = { pr = 1, is = 0 },
	mailroom = { pr = 0, is = 2 },
	["raven-kit"] = { pr = 3, is = 1 },
	["atlas-docs"] = { pr = 0, is = 0 },
	["harbor-ci"] = { pr = 1, is = 0 },
	["courier-kit"] = { pr = 4, is = 1 },
	["tide-api"] = { pr = 2, is = 4 },
	["marlin-sdk"] = { pr = 0, is = 1 },
	["kiln-tools"] = { pr = 1, is = 2 },
}

-- SIMUL_FIXTURE_HAVE lists the sources the fixture machine has (default
-- "tracker,forge": the example provider and a forge; "forge" shows a
-- machine with no provider).
local function fixture_have(): { tracker: boolean, forge: boolean }
	local list = "," .. (tern.getenv("SIMUL_FIXTURE_HAVE") or "tracker,forge") .. ","
	return { tracker = string.find(list, ",tracker,", 1, true) ~= nil, forge = string.find(list, ",forge,", 1, true) ~= nil }
end

-- Each fixture tick (host.luau): the omp layer answers again when the
-- window the rosters chose changed, through Layers.provider_take as a
-- provider's answer would come. Only where the fixture has the tracker
-- layers (SIMUL_FIXTURE_HAVE).
local omp_seen: string? = nil
function fixture.layer_tick(Layers: any)
	if not fixture.enabled or fixture.scenario() == "focus" or not fixture_have().tracker then return end
	local now = os.time()
	if omp_seen == nil then Layers.provider_take("omp", fixture.omp_answer("7d", nil, now), false) end
	local opts, key = Layers.options("omp")
	if key == omp_seen then return end
	omp_seen = key
	Layers.run_started("omp", opts)
	local dirs: { string } = {}
	for name in OMP_USE do table.insert(dirs, "/work/" .. name) end
	table.sort(dirs)
	Layers.provider_take("omp", fixture.omp_answer(if opts ~= nil then opts.window else "7d", dirs, now), true)
end

-- The project page's probe of a fixture folder (host.luau `Probing`): canned,
-- believable numbers in the shape of lib/probe.luau's `Probe`. Its parts add up
-- to its total, as real ones do. The folder has a CLAUDE.md that does not load
-- and one leftover worktree, so the page shows a failing check and a fix.
local function base_probe(cwd: string, now: number): any
	local mine = cwd .. "/.omp/AGENTS.md"
	local user = "/Users/me/.omp/agent/AGENTS.md"
	local day = 86400
	return {
		at = now,
		ok = true,
		omp = "18.18.3",
		model = "claude-opus-5-5",
		window = 1000000,
		total = 24310,
		parts = {
			{ id = "main", label = "main prompt", tokens = 5100 },
			{ id = "skills", label = "skill list", tokens = 1846 },
			{ id = "tools", label = "tool definitions", tokens = 14200 },
			{ id = "files", label = "context files", tokens = 2292 },
			{ id = "other", label = "other prompt blocks", tokens = 872 },
		},
		largest = {
			{ name = "eval", kind = "tool", tokens = 9050 },
			{ name = "task", kind = "tool", tokens = 1880 },
			{ name = "skill list", kind = "skills", tokens = 1846 },
			{ name = ".omp/AGENTS.md", kind = "file", tokens = 1190 },
			{ name = "~/.omp/agent/AGENTS.md", kind = "file", tokens = 1102 },
		},
		files = {
			loaded = { user, mine },
			shadowed = { { path = cwd .. "/CLAUDE.md", by = mine } },
			tokens = { [user] = 1102, [mine] = 1190 },
		},
		changes = {
			{ at = now - 2 * day, text = "tool eval grew", tokens = 420 },
			{ at = now - 6 * day, text = "omp 18.18.2 → 18.18.3", tokens = 310 },
			{ at = now - 9 * day, text = ".omp/AGENTS.md grew", tokens = 180 },
			{ at = now - 14 * day, text = "skill list grew", tokens = 260 },
			{ at = now - 20 * day, text = "tool catalog_lookup removed", tokens = -540 },
		},
		orphans = {
			{ path = "/Users/me/.omp/wt/t012345678", reason = "task-isolation leftover (no live task owns it)" },
		},
	}
end

-- Each fixture project's own probe (0.198.0), so Health and Context show
-- every case they draw: checks that fail or pass, a stale or failed probe,
-- one never probed, and starts over and under a 24k budget. `above`: a
-- context file in /work (the folder above every fixture project) that the
-- project's sphere would add; `own`: the project's own .omp/AGENTS.md.
-- `seed`: what the host has when it starts (Probing.poll): ok, none or
-- failed. `age` in days.
-- `checkout`: an ovnfs checkout of the project that no pane's session runs
-- and whose folder lacks its work (Probe.ovnfs_leftovers).
local PROBES: { [string]: { seed: string, age: number?, above: string?, own: number?, shadowed: boolean?, lost: boolean?, orphans: number?, checkout: boolean?, error: string? } } = {
	release = { seed = "ok", age = 0.1, above = "dev", own = 1190, shadowed = true, orphans = 1, checkout = true },
	["ledger-app"] = { seed = "ok", age = 1.2, above = "dev", own = 6240 },
	papyrus = { seed = "ok", age = 0.4, above = "writing", own = 900 },
	["atlas-docs"] = { seed = "none", above = "writing" },
	mailroom = { seed = "failed", age = 0.2, own = 1700, error = "omp did not answer within 30 s" },
	["raven-kit"] = { seed = "ok", age = 0.3, above = "dev", own = 2100, orphans = 3 },
	["pixel-forge"] = { seed = "ok", age = 0.6, own = 0 },
	["kiln-tools"] = { seed = "ok", age = 3, above = "dev", own = 1500 },
	["quill-notes"] = { seed = "ok", age = 9, above = "writing", own = 3600 },
	["harbor-ci"] = { seed = "ok", age = 0.8, above = "dev", own = 2900, lost = true },
	["orbit-maps"] = { seed = "ok", age = 0.5, own = 1300 },
}
local PROBE_SHARED = 19800
local PROBE_ABOVE: { [string]: { path: string, tokens: number } } = {
	dev = { path = "/work/AGENTS.md", tokens = 1850 },
	writing = { path = "/work/.claude/CLAUDE.md", tokens = 420 },
}

function fixture.probe(cwd: string, now: number): any
	local base = base_probe(cwd, now)
	local spec = PROBES[string.match(cwd, "([^/]+)/*$") or cwd]
	if spec == nil then
		return base
	end
	local day = 86400
	local p = table.clone(base)
	p.at = now - math.floor((spec.age or 0) * day)
	local own = spec.own or 1190
	local above = if spec.above ~= nil then PROBE_ABOVE[spec.above] else nil
	local total = PROBE_SHARED + own + (if above ~= nil then above.tokens else 0)
	local scale = total / base.total
	p.total = total
	local parts = {}
	for _, part in base.parts do
		local copy = table.clone(part)
		copy.tokens = math.floor(part.tokens * scale + 0.5)
		table.insert(parts, copy)
	end
	p.parts = parts
	local mine = cwd .. "/.omp/AGENTS.md"
	local user = "/Users/me/.omp/agent/AGENTS.md"
	local loaded = { user, mine }
	local tokens = { [user] = 1102, [mine] = own }
	if above ~= nil then
		table.insert(loaded, 2, above.path)
		tokens[above.path] = above.tokens
	end
	local shadowed: { { path: string, by: string? } } = {}
	if spec.shadowed then
		table.insert(shadowed, { path = cwd .. "/CLAUDE.md", by = mine })
	end
	if spec.lost then
		table.insert(shadowed, { path = cwd .. "/.cursorrules" })
	end
	p.files = { loaded = loaded, shadowed = shadowed, tokens = tokens }
	local orphans = {}
	local ids = { "t012345678", "t123456789", "t23456789a" }
	for i = 1, spec.orphans or 0 do
		table.insert(orphans, { path = "/Users/me/.omp/wt/" .. ids[i], reason = "task-isolation leftover (no live task owns it)" })
	end
	if spec.checkout then
		table.insert(orphans, {
			path = "/Users/me/checkouts/release-notes",
			kind = "ovnfs-checkout",
			parentRepo = cwd,
			reason = "No pane runs the omp session that opened it, and its folder lacks some of its work",
			checkout = {
				name = "release-notes",
				id = "7VTMLYQUN2LSWZ5LSDBCUCFLGY",
				touched = "2026-12-18T15:06:35.177164847Z",
				session = "01a287cd-9199-7267-87fa-2147aff6ca6b",
				files = { "CHANGELOG.md", "lib/notes.luau", "lib/notes_view.luau", "tests/notes.test.luau" },
				more = 3,
			},
		})
	end
	p.orphans = orphans
	if spec.seed == "failed" then
		p.ok = false
		p.error = spec.error
	end
	return p
end

-- The probes the fixture host has when it starts (host.luau Probing.poll):
-- every fixture project's but the ones never probed.
function fixture.probe_seeds(now: number): { [string]: any }
	local out: { [string]: any } = {}
	for name, spec in PROBES do
		if spec.seed ~= "none" then
			out["/work/" .. name] = fixture.probe("/work/" .. name, now)
		end
	end
	return out
end

function fixture.layers(now: number): C.Layers
	local out: C.Layers = { git = {}, forge = {}, repos = {}, providers = {}, have = { forge = false } }
	if not fixture.enabled then
		return out
	end
	if fixture.scenario() == "focus" then return require("./focus/cases").layers(now) end
	local have = fixture_have()
	out.have = { forge = have.forge }
	for name, facts in LAYER_GIT do
		local dir = "/work/" .. name
		local git = table.clone(facts)
		git.t = now - facts.t
		out.git[dir] = git
		table.insert(out.repos, { n = name, c = dir, t = git.t })
	end
	if have.tracker then
		table.insert(out.providers, tracker_provider())
		-- The omp layer comes from fixture.layer_tick, as a provider's answer.
	end
	if have.forge then
		for name, facts in LAYER_FORGE do
			-- The repository tools/layers.sh reads from the origin.
			out.forge["/work/" .. name] = { pr = facts.pr, is = facts.is, u = "forge.example/acme/" .. name, prs = facts.prs, iss = facts.iss }
		end
	end
	table.sort(out.repos, function(a: C.LayerRepo, b: C.LayerRepo): boolean
		return a.t > b.t
	end)
	return out
end

-- The fixture window's Tern sessions, which the window hands to
-- lib/places.luau as it hands a real window's: "Default" with a shell in the
-- home folder (no card), ledger-app's (a project with agents, so no second
-- card), orbit-maps with a shell and past sessions, and kiln-tools with a shell
-- and no past session (a card that is its header alone). None in the `empty`
-- scenario, so its projects view keeps the empty state.
-- The Run layer's commands of the fixture's /work folders, which are not on
-- disk (lib/run_layer.luau `fixture`): the shapes detection finds. nil for
-- any other folder, which Simul then reads. raven-kit has twelve scripts,
-- so its row shows three and `⋯ 9 more`; harbor-ci has `test` twice.
local RUN_CMDS: { [string]: { { string } } } = {
	["atlas-docs"] = { { "docs", "docs", "zensical serve" }, { "just:linkcheck", "linkcheck", "just linkcheck" } },
	["ledger-app"] = { { "npm:build", "build", "pnpm build" }, { "npm:dev", "dev", "pnpm dev" }, { "npm:test", "test", "pnpm test" } },
	["harbor-ci"] = { { "npm:test", "test", "npm run test" }, { "just:runner", "runner", "just runner --local" }, { "just:test", "test", "just test" } },
	["raven-kit"] = {},
}
for _, n in { "build", "clean", "db:seed", "dev", "e2e", "format", "lint", "preview", "release", "storybook", "test", "typecheck" } do
	table.insert(RUN_CMDS["raven-kit"], { "npm:" .. n, n, "npm run " .. n })
end
function fixture.run_commands(cwd: string): { any }?
	local list = RUN_CMDS[string.match(cwd, "^/work/(.+)$") or ""]
	if list == nil then return nil end
	local out = {}
	for _, c in list do table.insert(out, { key = c[1], label = c[2], cmd = c[3], yours = false }) end
	return out
end

local FIXTURE_HOME = "/Users/fixture"

function fixture.sessions(): { Places.Session }
	if not fixture.enabled or fixture.scenario() == "empty" then
		return {}
	end
	if fixture.scenario() == "focus" then return require("./focus/cases").sessions() end
	-- `showcase` shows its agents' eight projects alone.
	if fixture.scenario() == "showcase" then return {} end
	return {
		{ id = 4, name = "Default", cwds = { FIXTURE_HOME } },
		{ id = 5, name = "ledger-app", cwds = { "/work/ledger-app", "/work/ledger-app" } },
		{ id = 6, name = "orbit-maps", cwds = { "/work/orbit-maps" } },
		{ id = 7, name = "kiln-tools", cwds = { "/work/kiln-tools" } },
	}
end

-- The fixture's directories are not on disk: a project is its folder's name,
-- every folder is there and none holds `.git`.
fixture.PLACE_IO = {
	home = FIXTURE_HOME,
	project = function(cwd: string): string
		return string.match(cwd, "([^/]+)/*$") or cwd
	end,
	folder = function(_dir: string): boolean
		return true
	end,
	repo = function(_dir: string): boolean
		return false
	end,
} :: Places.Io

-- The title of a fixture past session, by its file.
local function past_title(file: string): string?
	for project, sessions in PAST do
		for i, session in sessions do
			if past_file(project, i) == file then
				return session.title
			end
		end
	end
	return nil
end

function fixture.send_outcome(): string
	local outcome = get(K.send)
	if type(outcome) == "string" and listed(outcome, fixture.SENDS) then
		return outcome
	end
	return "sent"
end

function fixture.set_send(outcome: string): boolean
	if not fixture.enabled or not listed(outcome, fixture.SENDS) then
		return false
	end
	put(K.send, outcome)
	return true
end

function fixture.calls(): { Call }
	local raw = get(K.calls)
	local out: { Call } = {}
	if type(raw) == "table" then
		for _, item in raw do
			if type(item) == "table" and type(item.verb) == "string" and type(item.pane) == "number" and type(item.at) == "number" then
				table.insert(out, { verb = item.verb, pane = item.pane, at = item.at, options = item.options, command = item.command })
			end
		end
	end
	return out
end

local function record(verb: string, pane: number, options: StartOptions.Options?, command: string?)
	local calls = fixture.calls()
	table.insert(calls, { verb = verb, pane = pane, at = os.time(), options = options, command = command })
	while #calls > MAX_CALLS do
		table.remove(calls, 1)
	end
	put(K.calls, calls)
end

-- Text -------------------------------------------------------------------------

-- `seed` repeated and cut to exactly `n` characters (ASCII), for the perf
-- scenario's field-limit strings.
local function pad(seed: string, n: number): string
	local out = seed
	while #out < n do
		out ..= " " .. seed
	end
	return string.sub(out, 1, n)
end

-- The baseline head's final message: Markdown with a list, a fenced code block,
-- a long URL and a question at the end, over 2,000 characters.
local LONG_QUESTION = [=[
I found 412 rows in the old ledger schema (`ledger_rows_v1`) while I checked the nightly export, and I can migrate them now. The choice changes how long both readers stay alive, so I need your decision before I touch the database.

## What I checked

- The export job reads only the old table; the report job reads both tables.
- No row is written twice: the `entry_id` column is unique in both schemas.
- A dry run on the staging copy took 1 minute 52 seconds and changed 412 rows with no error.
- The two readers disagree on one thing only: the old one rounds amounts, the new one keeps four decimals.

Two risks remain. The nightly export locks the old table for about 40 seconds, so a migration that starts during it waits. And the report job caches its schema at start-up, so it needs a restart after the cut-over; I can do that for you, but I will not do it without your go-ahead. I have not changed anything outside the staging copy.

## Options

1. **Migrate now.** About 2 minutes of read-only mode; the old reader goes away in this release.
2. **Keep both readers for a week.** No downtime, but every new row is written twice until the cut-over on Monday.
3. **Migrate tonight.** The same as option 1, started by the scheduler at 02:00, with a rollback ready until 06:00.

The migration itself is short:

```sql
BEGIN;
ALTER TABLE ledger_rows ADD COLUMN amount_exact NUMERIC(18, 4);
UPDATE ledger_rows SET amount_exact = amount_cents / 100.0 WHERE amount_exact IS NULL;
CREATE UNIQUE INDEX ledger_rows_entry_idx ON ledger_rows (entry_id);
COMMIT;
```

To check the row count on the staging copy yourself:

```bash
psql "$STAGING_URL" -c 'SELECT count(*) FROM ledger_rows_v1;'
```

The rollback drops the new column and the index. It needs no data from a backup, and I tested it on the staging copy twice. The full plan, with the timing of each step and the rollback script, is at https://example.com/ledger-app/docs/migrations/2026/10/ledger-schema-v3-rollout-plan-with-timings-and-rollback-steps?utm_source=agent-report&utm_medium=card&utm_campaign=ledger-migration&ref=0123456789abcdef0123456789abcdef

Sam Lee reviewed the staging run and has no objection. Which do you want: migrate now, keep both readers for a week, or migrate tonight?]=]

local LONG_NEED = "Which do you want: migrate now, keep both readers for a week, or migrate tonight?"

-- A final message over 64 KiB: the section repeated until it is long enough,
-- with the question at the very end. The real reader cuts at
-- Contracts.LIMIT.full_text; this one does not, so the roster's own cut is seen.
local huge_text: string? = nil

local function huge_message(): string
	if huge_text == nil then
		local section = "## Audit of the ledger tables\n\nThe table `ledger_rows` has 412 rows in the old schema and 9,804 in the new one. "
			.. "Every row was compared field by field against the staging copy, and the differences are listed below.\n\n"
			.. "- `entry_id` is unique in both tables.\n- `amount_cents` rounds half up in the old reader and half even in the new one.\n"
			.. "- `posted_at` is stored in local time in the old table and in UTC in the new one.\n\n"
			.. "```sql\nSELECT entry_id, amount_cents FROM ledger_rows_v1 WHERE amount_cents % 5 = 0 ORDER BY entry_id;\n```\n\n"
		local parts = {}
		local size = 0
		local n = 0
		while size <= C.LIMIT.full_text + 4096 do
			n += 1
			local part = section .. "Report part " .. tostring(n) .. " ends here.\n\n"
			table.insert(parts, part)
			size += #part
		end
		huge_text = table.concat(parts) .. LONG_NEED
	end
	return huge_text :: string
end

-- The to-do task texts of the working agents.
local TASKS = {
	"Read the lane styles",
	"Draft the card layout",
	"Write the lane header",
	"Add the cache clock",
	"Wire the reason labels",
	"Edit lanes.css",
	"Check the narrow layout",
	"Run the view tests",
	"Review the diff",
	"Write the changelog entry",
	"Update the README",
	"Tag the release",
}

-- Specs -------------------------------------------------------------------------

type CacheSpec = { age: number, ttl: number, reset: string? }

-- An omp ask call: its questions as the dialog shows them (`name`: the tab's
-- name; `recommended`: an option number).
type AskQuestion = { name: string, question: string, options: { string }, multi: boolean? }

-- One synthetic agent and the host facts that go with it. `age` is the seconds
-- its state had lasted when the scenario began.
type Spec = {
	pane: number,
	state: string,
	title: string, -- as Tern shows it: "<icon> <TAG>: <title>"
	project: string, -- "" for an agent without a directory
	age: number,
	model: string?,
	from: string?,
	looked: boolean?,
	dismissed: boolean?,
	alert: boolean?,
	prompt: string?, -- the last prompt in this scenario
	stop: string?, -- omp's stopReason of its last turn ("aborted": you interrupted it; "error": it failed)
	error: string?, -- with stop "error": why, as lib/failure.luau puts omp's errorMessage
	text: string?, -- the last message, as Tern reports it
	turn_text: string?, -- the turn's text in the transcript, when Tern's last message is another (omp's resume notice)
	-- A turn of several replies: its complete replies before the final one
	-- (Contracts.Reply), and what made omp write the final one.
	earlier: { C.Reply }?,
	after: { string }?,
	context: number?,
	context_thresholds: C.ContextThresholds?,
	sphere_policy: C.SpherePolicy?,
	idle_summary: boolean?,
	version: string?, -- the omp it runs
	cache: CacheSpec?,
	nocache: boolean?,
	nolaunch: boolean?,
	session: number?,
	result: string?,
	head: boolean?, -- the baseline's queue head: the `noquestion` scenario cannot read its message
	progress: C.Progress?,
	blocked: number?, -- the index of the blocked to-do task
	tool: C.Tool?,
	reason: C.Reason?,
	earlier_ago: number?, -- an `asks` reminder: how long ago the requests in `reason.earlier` were asked
	dialog: C.Dialog?, -- the transcript's dialog; one with `ask` gets its first question
	ask: { AskQuestion }?, -- the dialog open in its pane (waiting_input only)
	-- `id`: a native message that expects a reply.
	hands: { { to: number, ago: number, id: string? } }?,
	-- Its lead, for a worker the lead's turn never handed work to (a loose
	-- child once the lead finishes; scenario `crew-loose`).
	spawned_by: number?,
	-- Its last turn was this lead's request, and it sent the lead its report
	-- (Links.prepare sets `reported`; scenario `crew-states`).
	report_to: number?,
	-- Its folder no longer exists (`fixture.cwd_gone`).
	cwd_gone: boolean?,
	turn_age: number?,
	prompt_from: string?,
	prediction: string?, -- omp's guess at the next message (its composer's ghost text)
	guesses: { string }?, -- all of omp's guesses, the first being `prediction` (FEED.md §4.15)
	-- Tern lists it but no longer draws it: no model, no context meter, no
	-- guess at the next message (until a restart draws it again). Tern still
	-- gives its last message, read from the session.
	undrawn: boolean?,
	-- What a restart cut off in it, `age` ago: it sleeps (lib/cut_off.luau).
	cut_off: { turn: boolean, subs: number }?,
	-- The ask card's HTML form (waiting_input only).
	form_html: string?,
	-- An omp 19.4 swipe deck (`<booldeck>` cards; waiting_input only).
	deck: DeckSpec?,
	-- What an asking card's text is made of (`fixture.ask_posts`, the
	-- `askposts` scenario): each post's text, how long ago omp wrote it, and
	-- `own` for the message that holds the ask call.
	posts: { { text: string, ago: number, own: boolean? } }?,
	-- The `landing` scenario: the agent works until this many seconds after
	-- the scenario began, then takes the spec's own state (its turn ends then).
	finish_after: number?,
	-- The host facts carry an omp feed (context tokens, model, compaction).
	feed: boolean?,
	-- An idle summary (`idle_summary`) written this many seconds before the
	-- scenario began (default 4200).
	summary_age: number?,
	-- A working agent's open mid-turn request (TurnFacts.midturn): from the
	-- classifier (its quote as `need`, its short words as `short`) or from a
	-- `needs_you` call (signal), made this many seconds before the scenario began.
	midturn: { source: C.ReasonSource, need: string, short: string?, ago: number }?,
	-- A working agent's stream (fixture.stream), in place of the default one.
	script: { ScriptItem }?,
	waits: C.Waits?, -- what its running `wait` call waits for
}

local function hand_of(hand: { to: number, ago: number, id: string? }, t0: number): C.Hand
	local native = if hand.id ~= nil then true else nil
	return { to = hand.to, at = t0 - hand.ago, id = hand.id, expects_reply = native, delivered = native }
end

local function idle_agent(pane: number, title: string, project: string, age: number, text: string): Spec
	return { pane = pane, state = "idle", title = title, project = project, age = age, text = text, model = "Sonnet 5.5", session = 1 }
end

-- Twenty agents, including a release crew with two independent needs.
local function baseline(): { Spec }
	local specs: { Spec } = {}

	-- The queue head: a finished turn that asks, with a long question. Its cache is
	-- warm with a deadline before the dialog's, so it leads the queue.
	table.insert(specs, {
		pane = 9001, state = "idle", title = "\u{eafe} LEDGER: Pick a migration path", project = "ledger-app", age = 180,
		model = "Opus 5.5", from = "working", alert = true, session = 3, head = true, result = "done",
		text = LONG_QUESTION, context = 0.24, version = LATEST,
		prediction = "Migrate now, and keep the old reader for a week.",
		guesses = {
			"Migrate now, and keep the old reader for a week.",
			"Show me both paths side by side first.",
			"Wait until the reader is ported, then migrate.",
			"Run the migration on a copy of the ledger first.",
		},
		cache = { age = 1200, ttl = 3600 },
		progress = { phase = "migrate", phase_i = 1, phase_n = 2, done = 2, total = 6, current = "Wait for the migration choice" },
		reason = { kind = "asks" :: C.ReasonKind, source = "classifier" :: C.ReasonSource, need = LONG_NEED, confidence = 0.97, open_todos = 4 },
	})
	table.insert(specs, {
		pane = 9002, state = "waiting_input", title = "\u{f0453} SHIP: Publish the release", project = "papyrus", age = 540,
		model = "Opus 5.5", alert = true, session = 2,
		text = "Push tag v2.4.0 to origin?", context = 0.41, version = OLD,
		cache = { age = 60, ttl = 3600 },
		ask = {
			{ name = "push", question = "Push tag v2.4.0 to origin?", options = { "Push it now", "After the release notes", "Not yet" } },
		},
	})

	-- LEAD fans out to three workers; a silent finish never hides behind it.
	table.insert(specs, {
		pane = 9003, state = "working", title = "LEAD: Ship the release", project = "release", age = 840,
		model = "Opus 5.5", session = 4, version = OLD, context = 0.33, turn_age = 840,
		text = "I handed the release checks to the workers and await their results.",
		reason = { kind = "awaits", source = "rules" },
		progress = { phase = "release", done = 1, total = 4, current = "Collect the release checks" },
		hands = { { to = 9004, ago = 600 }, { to = 9006, ago = 600 }, { to = 9007, ago = 600 } },
	})
	table.insert(specs, {
		pane = 9005, state = "working", title = "Redesign the roster", project = "raven-kit", age = 720,
		model = "Opus 5.5", session = 5, version = OLD, context = 0.72,
		progress = { phase = "build", phase_i = 2, phase_n = 3, done = 6, total = 9, current = "Edit lanes.css" },
		tool = { name = "edit", target = "lanes.css" },
	})
	table.insert(specs, {
		pane = 9004, state = "working", title = "W1: Check the release notes", project = "release", age = 599,
		model = "Sonnet 5.5", session = 4, version = LATEST, turn_age = 599,
		text = "The release notes check passes. I am collecting the final changes.", prompt_from = "LEAD",
	})
	table.insert(specs, {
		pane = 9006, state = "idle", title = "W2: Check the package", project = "release", age = 120,
		model = "Sonnet 5.5", from = "working", alert = true, result = "done", session = 4, version = LATEST,
		turn_age = 599, prompt_from = "LEAD", text = "The package check finished.", cache = { age = 2880, ttl = 3600 },
	})
	table.insert(specs, {
		pane = 9007, state = "waiting_input", title = "W3: Run the release tests", project = "release", age = 60,
		model = "Sonnet 5.5", session = 4, version = LATEST, turn_age = 599, prompt_from = "LEAD",
		cache = { age = 3360, ttl = 3600 }, text = "The shared runner has two intermittent failures.",
		ask = { { name = "tests", question = "Two tests fail only on the shared runner. Rerun them or skip them for this release?", options = { "Rerun both tests", "Skip them for this release" } } },
	})
	-- Ten independent idle agents.
	local idle = idle_agent(9008, "ATLAS: Review the docs build, the link checker and the search index for every language we ship", "atlas-docs", 5400,
		"All three checks are done:\n\n- **Build:** clean in all nine languages\n- **Links:** four are dead, all in the Portuguese pages\n- **Search:** Japanese finds nothing, because its index is empty\n\nThe index is a real fault: Japanese readers have had no search since the last release. I can fix both in about 20 minutes.")
	-- Its newest message is a worker's: the card rests at yours.
	idle.prompt_from = "W3"
	idle.context = 0.88
	idle.version = LATEST
	table.insert(specs, idle)
	idle = idle_agent(9009, "Fix a flaky test", "harbor-ci", 7200, "The test passes ten times in a row now.")
	idle.version = OLD
	table.insert(specs, idle)
	table.insert(specs, idle_agent(9010, "Port the notes", "quill-notes", 86400, "The notes are ported; the old folder is untouched."))
	table.insert(specs, idle_agent(9011, "Update the deps", "pixel-forge", 10800, "All dependencies are on their newest minor version."))
	table.insert(specs, idle_agent(9012, "Draft the release post", "papyrus", 14400, "The draft is in docs/release-post.md."))
	-- You cancelled its question (PROTO_ANSWERS): its text still asks for the decision.
	table.insert(specs, idle_agent(9013, "Check the mail rules", "ledger-app", 18000, "Two rules match both inboxes. The fix needs one decision from you."))
	idle = idle_agent(9014, "Scratch session", "", 21600, "Nothing to report.")
	idle.nolaunch = true
	table.insert(specs, idle)
	-- A dismissed finished turn: idle lane, not in the queue.
	idle = idle_agent(9015, "Rename the module", "raven-kit", 28800, "The module is renamed and the imports are fixed.")
	idle.from = "working"
	idle.dismissed = true
	idle.result = "done"
	table.insert(specs, idle)
	table.insert(specs, idle_agent(9016, "Audit the keys", "atlas-docs", 32400, "Every key in the table has a test."))
	table.insert(specs, idle_agent(9017, "Prune the logs", "mailroom", 172800, "The logs are pruned to the last 30 days."))

	-- Two parked agents (the idle lane's rows with bring back) and an exited
	-- one (history: it leaves the lanes, 0.133.0).
	table.insert(specs, {
		pane = 9018, state = "parked", title = "Sort the old branches", project = "quill-notes", age = 50400,
		model = "Sonnet 5.5", nolaunch = true, text = "Parked while the review waits.",
	})
	table.insert(specs, {
		pane = 9019, state = "parked", title = "Check the invoices", project = "ledger-app", age = 90000,
		model = "Sonnet 5.5", nolaunch = true, text = "Parked until the new quarter starts.",
	})
	table.insert(specs, {
		pane = 9020, state = "exited", title = "Clean the cache dir", project = "pixel-forge", age = 1800, result = "exited",
		model = "Sonnet 5.5", nolaunch = true, nocache = true, text = "The cache dir is clean.",
	})
	return specs
end

local function by_pane(specs: { Spec }): { [number]: Spec }
	local out: { [number]: Spec } = {}
	for _, spec in specs do
		out[spec.pane] = spec
	end
	return out
end

-- The agents of the busy scenarios that are not needs-you: they give the lanes
-- something to hold next to the queue.
local function filler(): { Spec }
	local all = by_pane(baseline())
	return { all[9005], all[9006], all[9010], all[9012], all[9018] }
end

-- Three needs-you agents with reasons the baseline lacks: a failed turn, a
-- label the classifier was unsure of, and a finished turn with no reason yet.
local function busy3(): { Spec }
	local specs: { Spec } = {
		{
			pane = 9211, state = "idle", title = "Rebuild the search index", project = "ledger-app", age = 3600,
			model = "Sonnet 5.5", from = "working", alert = true, session = 3, result = "failed", nocache = true,
			text = "The index build failed: the disk is full.", context = 0.52, version = LATEST,
			stop = "error", error = "429: You've reached your 5-hour usage limit for your plan. Your limit resets at 11:14.",
		},
		{
			pane = 9212, state = "idle", title = "Review the inbox rules", project = "ledger-app", age = 420,
			model = "Opus 5.5", from = "working", alert = true, session = 3, result = "done",
			text = "I made the change. Let me know how it looks.", context = 0.37, version = LATEST,
			cache = { age = 235, ttl = 300 },
			reason = { kind = "unsure", source = "classifier", confidence = 0.22 },
		},
		{
			pane = 9213, state = "idle", title = "Update the changelog", project = "papyrus", age = 1500,
			model = "Sonnet 5.5", from = "working", looked = true, session = 2, result = "done",
			text = "Turn complete.", context = 0.15, version = LATEST,
			cache = { age = 900, ttl = 3600, reset = "compaction" },
		},
	}
	for _, spec in filler() do
		table.insert(specs, spec)
	end
	return specs
end

-- The `form` scenario's ask: an intro, two choice groups, a textarea and a
-- number field.
local FORM_HTML = [=[
<p>Plan the 2.5 release with me. The answers stay on this form until you submit it.</p>
<fieldset>
<legend>Channel</legend>
<label><input type="radio" name="channel" value="beta" checked> Beta</label>
<label><input type="radio" name="channel" value="stable"> Stable</label>
<label><input type="radio" name="channel" value="both"> Both at once</label>
</fieldset>
<fieldset>
<legend>Checks</legend>
<label><input type="checkbox" name="checks" value="lint" checked> Lint</label>
<label><input type="checkbox" name="checks" value="docs"> Docs build</label>
<label><input type="checkbox" name="checks" value="notes"> Release notes</label>
</fieldset>
<label>Notes <textarea name="notes"></textarea></label>
<label>Days <input type="number" name="days" value="3"></label>
]=]

-- busy3's agents plus one waiting on that form.
local function form(): { Spec }
	local specs = busy3()
	table.insert(specs, {
		pane = 9230, state = "waiting_input", title = "\u{f0453} FORM: Plan the release", project = "papyrus", age = 240,
		model = "Opus 5.5", alert = true, session = 2, version = LATEST,
		text = "The plan is ready. Pick the channel and the checks, then submit.",
		turn_text = "The plan is ready. Pick the channel and the checks, then submit.",
		context = 0.31,
		form_html = FORM_HTML,
	})
	return specs
end

-- The baseline with the queue head interrupted before it wrote a word: the
-- card shows your prompt and says the turn was interrupted.
local function interrupted(): { Spec }
	local specs = baseline()
	local head = by_pane(specs)[9001]
	head.text, head.turn_text, head.stop, head.reason, head.prediction = "", "", "aborted", nil, nil
	head.prompt = "Should we fix the misleading proof hint too? And if safe, remove the extra passkey."
	return specs
end

-- busy3's agents beside four that a restart cut off in the middle of their
-- work, one of them after its own turn had ended while two subagents ran.
local function cutoff(): { Spec }
	local specs = busy3()
	local function add(pane: number, title: string, project: string, age: number, text: string, cut: { turn: boolean, subs: number })
		table.insert(specs, {
			pane = pane, state = "idle", title = title, project = project, age = age, model = "Opus 5.5", from = "working",
			session = 2, version = LATEST, text = text, turn_text = text, context = 0.31, cut_off = cut,
			cache = { age = age, ttl = 3600 },
		})
	end
	add(9261, "\u{f0237} INDEX: Rebuild the search index", "ledger-app", 700, "The old index is gone. The new one is at 40 of 96 shards.", { turn = true, subs = 0 })
	add(9262, "\u{f0453} NOTES: Write the release notes", "papyrus", 720, "I have the merged changes and sort them into three groups now.", { turn = true, subs = 3 })
	add(9263, "\u{eafe} AUDIT: Check the licence headers", "courier-kit", 760, "Two subagents read the vendored folders. I report when they are done.", { turn = false, subs = 2 })
	add(9264, "\u{f0237} RELAY: Move the relay to port 8443", "pilot", 780, "The config is ready. The restart of the relay is next.", { turn = true, subs = 0 })
	return specs
end

-- busy3's agents plus one waiting on an omp 19.4 swipe deck of three cards:
-- the second has labels of its own and a line of code, the third two lines.
local function deck(): { Spec }
	local specs = busy3()
	table.insert(specs, {
		pane = 9240, state = "waiting_input", title = "\u{f0453} TRIAGE: Sort the audit findings", project = "papyrus", age = 200,
		model = "Opus 5.5", alert = true, session = 2, version = LATEST,
		text = "Three findings from the audit. Swipe each: fix it now or leave it.",
		turn_text = "Three findings from the audit. Swipe each: fix it now or leave it.",
		context = 0.24,
		deck = {
			intro = "Which findings should I fix?",
			yes = "Fix",
			no = "Ignore",
			cards = {
				{ title = "N+1 queries in /orders", text = "Each order row loads its customer again." },
				{ title = "Badge count lags after logout", code = "badge.count = cache.get(user)", yes = "Clear", no = "Keep" },
				{ title = "Login takes 4 s on a cold start", text = "The session store connects on the first request." },
			},
		},
	})
	return specs
end

-- busy3's needs-you agents, one working agent and two idle ones, all on the
-- newest omp and nothing parked. `pair` keeps only the needs-you and working
-- ones: two lanes show.
local function lean(idle: boolean): { Spec }
	local all = by_pane(baseline())
	local working = table.clone(all[9005])
	working.version = LATEST
	local specs: { Spec } = {}
	for _, spec in busy3() do
		if spec.pane >= 9211 then
			table.insert(specs, spec)
		end
	end
	table.insert(specs, working)
	if idle then
		table.insert(specs, all[9010])
		table.insert(specs, all[9012])
	end
	return specs
end

-- `pair` and two working agents that wait for you to act outside the chat:
-- NAS asked for a security key in its text (the classifier read it), SIGN
-- called needs_you (the action is the need).
local function midturn(): { Spec }
	local specs = lean(false)
	local ask = "A security key prompt should be open on this Mac for the DSM sign-in, so please click \"Use a security key\" and approve with Touch ID. I'll change the recycle bin setting once the page moves on."
	table.insert(specs, {
		pane = 9701, state = "working", title = "\u{f048b} NAS: Turn off the recycle bin on the share", project = "ledger-app", age = 140,
		model = "Opus 5.5", session = 3, version = LATEST, context = 0.31, cache = { age = 20, ttl = 3600 },
		tool = { name = "bash", target = "sleep 5 && agent-browser snapshot" },
		midturn = { source = "classifier", need = ask, short = "Approve the security key prompt with Touch ID", ago = 40 },
		prompt = "Turn off the recycle bin on the media share of the NAS.",
		script = {
			{ k = "text", text = "I will open DSM in the signed-in browser and find the share's settings." },
			{ k = "call", name = "bash", target = "agent-browser open https://nas.local:5001", full = "agent-browser open https://nas.local:5001", out = "Opened DSM: the sign-in page asks for a security key.", secs = 3 },
			{ k = "text", text = ask },
			{ k = "call", name = "bash", target = "sleep 5 && agent-browser snapshot", full = "sleep 5 && agent-browser snapshot", out = "", secs = 5 },
		},
	})
	table.insert(specs, {
		pane = 9702, state = "working", title = "\u{f0306} SIGN: Rotate the deploy token", project = "pixel-forge", age = 90,
		model = "Sonnet 5.5", session = 4, version = LATEST, context = 0.18, cache = { age = 10, ttl = 3600 },
		tool = { name = "needs_you", target = nil },
		midturn = { source = "signal", need = "Approve the Bitwarden sign-in on your phone", ago = 12 },
		prompt = "Rotate the deploy token in the vault and update the CI secret.",
		script = {
			{ k = "text", text = "I will sign in to the vault with the CLI and rotate the token." },
			{ k = "call", name = "bash", target = "bw login --method 1", full = "bw login --method 1", out = "Waiting for the device approval…", secs = 2 },
			{ k = "call", name = "needs_you", target = "Approve the Bitwarden sign-in on your phone", full = "Approve the Bitwarden sign-in on your phone", out = "The user sees your request.", secs = 1 },
			{ k = "call", name = "bash", target = "bw unlock --check", full = "bw unlock --check", out = "", secs = 4 },
		},
	})
	return specs
end

-- Nobody needs you and nothing works: the baseline's idle, parked and exited
-- only (9006 to 9020), so the working lane goes and the needs-you lane is
-- the all-clear panel alone.
local function quiet(): { Spec }
	local specs: { Spec } = {}
	for _, spec in baseline() do
		if spec.pane >= 9006 then
			table.insert(specs, spec)
		end
	end
	return specs
end

-- Agents that waited for hours, as after a night: every cache cold, a session
-- omp resumed (Tern's last message is its notice; the transcript keeps the
-- turn's text), a turn you stopped (no text, an open to-do) and a question.
local function stale(): { Spec }
	local specs: { Spec } = {
		{
			pane = 9216, state = "idle", title = "\u{eafe} LEDGER: Pick a migration path", project = "ledger-app", age = 3 * 3600,
			model = "Opus 5.5", from = "working", looked = true, session = 3, result = "done",
			text = "The ledger has 412 rows in the old schema. I can migrate them now, or keep both readers for a week. Which do you want?",
			context = 0.24, version = LATEST,
			cache = { age = 3 * 3600, ttl = 3600 },
			reason = { kind = "asks", source = "classifier", need = "Which do you want?", confidence = 0.97 },
		},
		-- A turn you stopped: no text, an open to-do.
		{
			pane = 9214, state = "idle", title = "Close the quarter's books", project = "ledger-app", age = 5400,
			model = "Opus 5.5", from = "working", looked = true, session = 3, result = "done",
			context = 0.41, version = LATEST,
			cache = { age = 5400, ttl = 3600 },
			progress = { phase = "reconcile", phase_i = 2, phase_n = 2, done = 2, total = 6, current = "Open the bank site and hand off the sign-in" },
		},
		-- omp resumed the session: Tern's last message is its notice, the
		-- transcript keeps the turn's own text.
		{
			pane = 9215, state = "idle", title = "Tidy the release notes", project = "papyrus", age = 7200,
			model = "Opus 5.5", from = "working", looked = true, session = 2, result = "done",
			text = "Previous OMP process exited before completing the turn.",
			turn_text = "I moved the old entries to the archive and tidied the release notes. The build passes.",
			context = 0.22, version = LATEST,
			cache = { age = 7200, ttl = 3600 },
			-- A report the classifier is certain of: the experimental auto_dismiss setting takes it.
			reason = { kind = "done", source = "classifier", confidence = 1.0 },
		},
		-- A rule check made omp go on after its reply: the turn's last
		-- message only corrects one fact, its first one offers the next step.
		{
			pane = 9217, state = "idle", title = "Speed up the catalog search", project = "atlas-docs", age = 2 * 3600,
			model = "Opus 5.5", from = "working", looked = true, session = 4, result = "done",
			earlier = { {
				text = "The catalog search opens every article to build its results. The sample catalog has 800 articles.\n\n"
					.. "- **With the new index:** the first search takes 1.8 s instead of 9.4 s.\n"
					.. "- **Next step:** read previews only for the current page. The search still opens previews for every match.\n\n"
					.. "Tell me if you want it.",
			} },
			after = { "ttsr-injection" },
			text = "One correction: the first search now takes 2.1 s. The 1.8 s result came from a second search with a warm cache.",
			context = 0.037, version = LATEST, idle_summary = true,
			cache = { age = 70 * 60, ttl = 3600 },
			reason = { kind = "offers", source = "classifier", need = "Tell me if you want it.", confidence = 0.8 },
		},
	}
	for _, spec in filler() do
		table.insert(specs, spec)
	end
	return specs
end

-- omp's idle compaction on the cache line and the snooze (lib/idle.luau,
-- omp_idle): two needs-you cards over the 200K threshold (a tick at
-- 6 min), one under it (no tick), and one whose idle summary was written a
-- minute ago, so its full context stays cached for 5 more minutes.
local function idle_compact(): { Spec }
	local specs: { Spec } = {
		{
			pane = 9231, state = "idle", title = "Wire the payment retries", project = "ledger-app", age = 600,
			model = "Opus 5.5", from = "working", alert = true, session = 3, result = "done", feed = true,
			text = "Retries now back off for up to five minutes. Should a retry that still fails page someone, or only log it?",
			context = 0.31, version = LATEST, cache = { age = 1500, ttl = 3600 },
			reason = { kind = "asks", source = "classifier", need = "Should a retry that still fails page someone, or only log it?", confidence = 0.95 },
		},
		{
			pane = 9232, state = "idle", title = "Split the importer", project = "papyrus", age = 300,
			model = "Opus 5.5", from = "working", alert = true, session = 2, result = "done", feed = true,
			text = "The importer is split into a reader and a writer. The tests pass. Do you want the old entry point kept for a release?",
			context = 0.42, version = LATEST, cache = { age = 2700, ttl = 3600 },
			reason = { kind = "asks", source = "classifier", need = "Do you want the old entry point kept for a release?", confidence = 0.9 },
		},
		{
			pane = 9233, state = "idle", title = "Rename the flags", project = "raven-kit", age = 420,
			model = "Opus 5.5", from = "working", alert = true, session = 5, result = "done", feed = true,
			text = "The flags are renamed. The docs still use the old names in two places; shall I fix them?",
			context = 0.12, version = LATEST, cache = { age = 2400, ttl = 3600 },
			reason = { kind = "offers", source = "classifier", need = "shall I fix them?", confidence = 0.85 },
		},
		{
			pane = 9234, state = "idle", title = "Speed up the catalog search", project = "atlas-docs", age = 3300,
			model = "Opus 5.5", from = "working", looked = true, session = 4, result = "done", feed = true,
			text = "The index speeds up searches. The next step is to load previews for the current page only. Tell me if you want it.",
			context = 0.037, version = LATEST, idle_summary = true, summary_age = 60,
			cache = { age = 3300, ttl = 3600, reset = "compaction" },
			reason = { kind = "offers", source = "classifier", need = "Tell me if you want it.", confidence = 0.8 },
		},
	}
	for _, spec in filler() do
		table.insert(specs, spec)
	end
	return specs
end

-- idle-compact's cards, the one omp compacted while idle marked done: it
-- leaves the queue for the idle lane with its full context still cached.
local function idle_compact_done(): { Spec }
	local specs = idle_compact()
	for _, spec in specs do
		if spec.pane == 9234 then
			spec.dismissed = true
		end
	end
	return specs
end

-- Two agents Tern no longer draws: one still works and one has finished.
-- Tern lists both with no model and no message; their transcripts still
-- have their text. Then come busy3's needs-you agents and the filler.
local function undrawn(): { Spec }
	local specs: { Spec } = {
		{
			pane = 9221, state = "working", title = "\u{f0237} TOUCH: Coordinate the preview trials", project = "courier-kit", age = 2400,
			model = "Opus 5.5", session = 5, version = OLD, context = 0.54, undrawn = true,
			text = "The next trial needs approval. Approve the preview request so I can run it.",
			progress = { phase = "trials", phase_i = 1, phase_n = 3, done = 4, total = 9, current = "Wait for preview approval" },
		},
		{
			pane = 9222, state = "idle", title = "\u{f0453} SHIP: Publish the release", project = "papyrus", age = 900,
			model = "Sonnet 5.5", from = "working", alert = true, session = 2, result = "done", version = LATEST, undrawn = true,
			text = "The release is tagged and the notes are published.", context = 0.31,
			cache = { age = 900, ttl = 3600 },
			reason = { kind = "done", source = "classifier", confidence = 0.9 },
		},
	}
	for _, spec in busy3() do
		table.insert(specs, spec)
	end
	return specs
end

-- Six independent needs with every cache tone and the handoff failure.
local function busy6(): { Spec }
	local specs: { Spec } = {
		{
			pane = 9201, state = "idle", title = "\u{eafe} LEDGER: Pick a migration path", project = "ledger-app", age = 180,
			model = "Opus 5.5", from = "working", alert = true, session = 3, result = "done",
			text = "The ledger has 412 rows in the old schema. I can migrate them now (about 2 minutes), or keep both readers for a week and migrate later. Which do you want?",
			context = 0.24, version = LATEST,
			cache = { age = 900, ttl = 3600 },
			progress = { phase = "migrate", phase_i = 1, phase_n = 2, done = 2, total = 6, current = "Wait for the migration choice" },
			reason = { kind = "asks", source = "classifier", need = "Which do you want?", confidence = 0.97, open_todos = 4 },
		},
		{
			pane = 9202, state = "idle", title = "\u{f0453} ATLAS: Clean up the old docs", project = "atlas-docs", age = 420,
			model = "Opus 5.5", from = "working", looked = true, session = 6, result = "done",
			text = "The docs build passes. I can remove the 14 unused pages now; say go-ahead and I will.",
			context = 0.31, version = LATEST,
			cache = { age = 235, ttl = 300 },
			reason = { kind = "offers", source = "classifier", need = "I can remove the 14 unused pages now; say go-ahead and I will.", confidence = 0.81 },
		},
		{
			pane = 9203, state = "idle", title = "Test the phone layout", project = "raven-kit", age = 1500,
			model = "Sonnet 5.5", from = "working", alert = true, session = 5, result = "done", nocache = true,
			text = "The store review is still pending, so I cannot test the phone layout yet. Alex Kim has to approve the build first.",
			context = 0.33, version = LATEST,
			progress = { phase = "verify", phase_i = 2, phase_n = 2, done = 3, total = 7, current = "Test the phone layout" },
			blocked = 4,
			reason = { kind = "blocked", source = "classifier", need = "The store review is still pending, so I cannot test the phone layout yet.", confidence = 0.88, open_todos = 4 },
		},
		{
			pane = 9204, state = "idle", title = "Update the changelog", project = "papyrus", age = 3000,
			model = "Sonnet 5.5", from = "working", looked = true, session = 2, result = "done",
			text = "All 14 tests pass and the changelog is updated.", context = 0.15, version = LATEST,
			cache = { age = 4000, ttl = 3600 },
			reason = { kind = "done", source = "rules" },
		},
		{
			pane = 9205, state = "waiting_input", title = "\u{f0453} SHIP: Choose the release channel", project = "papyrus", age = 600,
			model = "Opus 5.5", alert = true, session = 2,
			text = "Choose the next task: lint, docs or release.", context = 0.45, version = LATEST,
			-- The message it asked with is long, so the open card's one scroller
			-- (cards.css, `.ar-card-scroll`) has the message and the options to show.
			turn_text = "The release build passed on all three platforms, and the notes draft is in `docs/release-2.5.md`.\n\nTwo things are still open before it can ship:\n\n- The beta testers reported one crash on the login screen. I fixed it in `auth/session.ts` and added a test, but nobody has checked the fix on a real device yet.\n- The stable channel still points at 2.4.1. If it ships to stable first, the fix reaches everyone at once; if it ships to beta first, it gets a day of real use before stable.\n\nI need two answers from you: the channel, and the checks to run before it ships.",
			cache = { age = 300, ttl = 3600 },
			ask = {
				{ name = "channel", question = "Which channel gets the release first?", options = { "Beta", "Stable", "Both at once" } },
				{ name = "checks", question = "Which checks should run before it ships?", options = { "Lint", "Docs build", "Release notes" }, multi = true },
			},
		},
		{
			pane = 9206, state = "idle", title = "\u{f0237} PILOT: Rotate the signing keys", project = "mailroom", age = 1200,
			model = "Opus 5.5", from = "working", alert = true, session = 4, result = "done",
			text = "I handed the key check to VAULT and wait for its answer.", context = 0.35, version = LATEST,
			cache = { age = 5000, ttl = 3600 },
			hands = { { to = 9207, ago = 900 } },
			turn_age = 1500, reason = { kind = "awaits", source = "rules" },
		},
		{
			pane = 9207, state = "idle", title = "\u{eafe} VAULT: Vault migration", project = "mailroom", age = 1300,
			model = "Sonnet 5.5", from = "working", dismissed = true, session = 4, result = "done",
			text = "The vault key is checked. PILOT can go on.", context = 0.29, version = LATEST,
			hands = { { to = 9206, ago = 1200 } },
		},
	}
	for _, spec in filler() do
		table.insert(specs, spec)
	end
	return specs
end

-- Every tone of the palettes in one roster (the rail's pips, the reason pill,
-- the projects glyph): stuck (failed, not drawn, a blocked to-do), your answer
-- (a dialog, a wait, classified asks of each request group), the rest (awaits,
-- done, finished, unsure) and a release crew; some seen (`looked`), some not
-- (`alert`). The classified turns carry the classifier's requests
-- (Contracts.Request); one has three, of different groups.
local function request_reason(need: string, requests: { C.Request }): C.Reason
	return { kind = "asks" :: C.ReasonKind, source = "classifier" :: C.ReasonSource, need = need, confidence = 0.9, requests = requests }
end

-- The `landing` scenario (lib/arrival.luau): agents finish while you look at
-- the needs-you lane. Four cards wait; SHIP leads (open it first), LEDGER
-- under it. Five working agents then end their turns, each
-- with a class (the arrival's colour and flourish) and landing in a place of
-- the queue (Model.lane: rank, then deadline or weight, then wait); the
-- banner sits on the header of the card under SHIP, left for a card above
-- SHIP, right for one below:
--   2 s   PIXEL, omp's ask, warm 5 min cache (fire): its deadline is before
--         SHIP's, so just above SHIP: left, on LEDGER's header
--   12 s  ATLAS, a classified decide, warm 1 h cache (sparkle): deadline
--         after SHIP's, so right under SHIP: right, on its own header
--   27 s  MAILROOM, done, no cache clock (tick): far below: right, on
--         ATLAS's header
--   32 s  together HARBOR, failed, warm 10 min cache (shake), between PIXEL
--         and SHIP: left; and QUILL, an offer, no cache clock (sparkle), far
--         below: right, +1 for MAILROOM (3 or 6 s earlier on the same poll
--         grid, so still in its hold); both on ATLAS's header
-- Each lands at the window's next poll (every 3 s).
local function landing(): { Spec }
	local decide = "Ship the split build now, or wait for the search fix?"
	local specs: { Spec } = {
		{
			pane = 9401, state = "idle", title = "\u{f0453} SHIP: Choose the release channel", project = "papyrus", age = 420,
			model = "Opus 5.5", from = "working", alert = true, session = 2, result = "done", context = 0.41, version = LATEST,
			cache = { age = 2100, ttl = 3600 },
			text = "The release build passed on all three platforms, and the notes draft is in `docs/release-2.5.md`.\n\n"
				.. "Two things are still open before it can ship:\n\n"
				.. "- The beta testers reported one crash on the login screen. I fixed it in `auth/session.ts` and added a test, but nobody has checked the fix on a real device yet.\n"
				.. "- The stable channel still points at 2.4.1. If it ships to stable first, the fix reaches everyone at once; if it ships to beta first, it gets a day of real use before stable.\n\n"
				.. "Which channel gets the release first: beta or stable?",
			reason = request_reason("Which channel gets the release first: beta or stable?", { { quote = "Which channel gets the release first: beta or stable?", kind = "decide" } }),
		},
		{
			pane = 9402, state = "idle", title = "\u{eafe} LEDGER: Pick a migration path", project = "ledger-app", age = 900,
			model = "Opus 5.5", from = "working", alert = true, session = 3, result = "done", nocache = true,
			text = LONG_QUESTION, context = 0.24, version = LATEST,
			reason = { kind = "asks" :: C.ReasonKind, source = "classifier" :: C.ReasonSource, need = LONG_NEED, confidence = 0.97 },
		},
		{
			pane = 9403, state = "idle", title = "Fix the flaky upload test", project = "harbor-ci", age = 1500,
			model = "Sonnet 5.5", from = "working", looked = true, session = 2, result = "done", nocache = true,
			text = "The upload test passes twenty times in a row now.", context = 0.18, version = LATEST,
			reason = { kind = "done", source = "rules" },
		},
		{
			pane = 9404, state = "idle", title = "Rebuild the search index", project = "ledger-app", age = 3600,
			model = "Sonnet 5.5", from = "working", alert = true, session = 3, result = "failed",
			cache = { age = 5000, ttl = 3600 },
			text = "The index build failed: the disk is full.", context = 0.52, version = LATEST,
		},
		{
			pane = 9405, state = "idle", title = "\u{f0237} ATLAS: Split the docs build", project = "atlas-docs", age = 600,
			model = "Opus 5.5", from = "working", alert = true, session = 4, result = "done", context = 0.33, version = LATEST,
			finish_after = 12, cache = { age = 0, ttl = 3600 },
			text = "The docs build is split in two: the pages build in 40 seconds and the search index after them. " .. decide,
			reason = request_reason(decide, { { quote = decide, kind = "decide" } }),
		},
		{
			pane = 9406, state = "idle", title = "Prune the old logs", project = "mailroom", age = 900,
			model = "Sonnet 5.5", from = "working", alert = true, session = 2, result = "done", context = 0.12, version = LATEST,
			finish_after = 27, nocache = true,
			text = "The logs are pruned to the last 30 days; 2.1 GB is free again.",
			reason = { kind = "done", source = "classifier", confidence = 0.9 },
		},
		{
			pane = 9407, state = "waiting_input", title = "\u{f0453} PIXEL: Pick the icon set", project = "pixel-forge", age = 480,
			model = "Opus 5.5", alert = true, session = 3, context = 0.29, version = LATEST,
			finish_after = 2, cache = { age = 0, ttl = 300 },
			text = "Two icon sets fit the new toolbar.",
			ask = { { name = "icons", question = "Which icon set goes in the toolbar?", options = { "Outline, 1.5 px", "Filled, rounded", "Keep the current set" } } },
		},
		{
			pane = 9408, state = "idle", title = "HARBOR: Deploy the staging build", project = "harbor-ci", age = 300,
			model = "Opus 5.5", from = "working", alert = true, session = 2, result = "failed", context = 0.47, version = LATEST,
			finish_after = 32, cache = { age = 0, ttl = 600 },
			text = "The deploy failed: the health check on staging timed out after 90 seconds.",
		},
		{
			pane = 9409, state = "idle", title = "QUILL: Draft the changelog", project = "quill-notes", age = 240,
			model = "Sonnet 5.5", from = "working", alert = true, session = 2, result = "done", context = 0.22, version = LATEST,
			finish_after = 32, nocache = true,
			text = "The changelog draft covers every merged pull request since 2.4. Want me to post it on the release page too?",
			reason = { kind = "offers", source = "classifier", confidence = 0.9 },
		},
	}
	-- One working agent, two idle and a parked one, so the other lanes hold
	-- something (filler's W2 would join the queue as a crew card).
	local all = by_pane(baseline())
	for _, pane in { 9005, 9010, 9012, 9018 } do
		table.insert(specs, all[pane])
	end
	return specs
end

local function palette(): { Spec }
	local base = by_pane(baseline())
	local b3 = by_pane(busy3())
	local b6 = by_pane(busy6())
	local lost = by_pane(undrawn())
	local specs: { Spec } = {}
	for _, spec in { b3[9211], lost[9221], b6[9203], b6[9205] } do
		table.insert(specs, spec)
	end
	table.insert(specs, {
		pane = 9231, state = "waiting_input", title = "Approve the preview build", project = "courier-kit", age = 240,
		model = "Opus 5.5", alert = true, session = 5, text = "Allow the preview build to run on the shared runner?", context = 0.28, version = LATEST,
		cache = { age = 240, ttl = 3600 },
	})
	local decide = "Do you want the old pages removed now or after the release?"
	table.insert(specs, {
		pane = 9241, state = "idle", title = "\u{f0453} ATLAS: Clean up the old docs", project = "atlas-docs", age = 300,
		model = "Opus 5.5", from = "working", alert = true, session = 6, result = "done", context = 0.31, version = LATEST,
		cache = { age = 600, ttl = 3600 },
		text = "The docs build passes and 14 pages are unused. " .. decide,
		reason = request_reason(decide, { { quote = decide, kind = "decide", need = "choose when the old pages go", required = true, only_user = true } }),
	})
	local tell = "Which region does the ledger run in?"
	table.insert(specs, {
		pane = 9242, state = "idle", title = "LEDGER: Tune the import", project = "ledger-app", age = 900,
		model = "Sonnet 5.5", from = "working", looked = true, session = 3, result = "done", context = 0.42, version = LATEST,
		cache = { age = 900, ttl = 3600 },
		text = "The import runs in 40 seconds. " .. tell,
		reason = request_reason(tell, { { quote = tell, kind = "inform", need = "say which region the ledger runs in", required = true, only_user = true } }),
	})
	local sign = "Sign in to the registry so I can publish."
	table.insert(specs, {
		pane = 9243, state = "idle", title = "\u{f0237} PILOT: Publish the package", project = "mailroom", age = 1100,
		model = "Opus 5.5", from = "working", alert = true, session = 4, result = "done", context = 0.36, version = LATEST,
		cache = { age = 1500, ttl = 3600 },
		text = "The package is built and tested. " .. sign,
		reason = request_reason(sign, { { quote = sign, kind = "sign_in" } }),
	})
	local step = "Run `make deploy` on the staging host."
	table.insert(specs, {
		pane = 9244, state = "idle", title = "Deploy the staging build", project = "harbor-ci", age = 1800,
		model = "Sonnet 5.5", from = "working", looked = true, session = 2, result = "done", context = 0.2, version = LATEST,
		cache = { age = 1800, ttl = 3600 },
		text = "The build is ready. " .. step,
		reason = request_reason(step, { { quote = step, kind = "run", need = "run make deploy on staging", required = true, only_user = false } }),
	})
	local wait = "Wait for the nightly job to finish before you merge."
	table.insert(specs, {
		pane = 9245, state = "idle", title = "Merge the vendor update", project = "pixel-forge", age = 2400,
		model = "Sonnet 5.5", from = "working", alert = true, session = 2, result = "done", context = 0.18, version = LATEST,
		cache = { age = 2000, ttl = 3600 },
		text = "The update is ready. " .. wait,
		reason = request_reason(wait, { { quote = wait, kind = "wait" } }),
	})
	-- Three requests of different groups: the main one is the first of the
	-- earliest group (decide), not the first the agent wrote.
	local first = "Restart the mail daemon on the Mac."
	local second = "Tell me the account name the rules should use."
	local third = "Should the new rules replace the old ones or sit beside them?"
	table.insert(specs, {
		pane = 9246, state = "idle", title = "\u{eafe} MAILROOM: Move the inbox rules", project = "mailroom", age = 700,
		model = "Opus 5.5", from = "working", alert = true, session = 4, result = "done", context = 0.47, version = LATEST,
		cache = { age = 300, ttl = 3600 },
		text = "The rules are written and tested on a copy of the inbox.\n\n" .. first .. " " .. second .. " " .. third .. "\n\n- The old rules stay in `rules.bak`.\n- I can also archive last year's rules if you want.",
		reason = request_reason(third, {
			{ quote = first, kind = "use", need = "restart the mail daemon on the Mac", required = true, only_user = true },
			{ quote = second, kind = "inform", need = "give the account name for the rules", required = true, only_user = true },
			{ quote = third, kind = "decide", need = "choose: replace the old rules or keep both", required = true, only_user = true },
			{ quote = "I can also archive last year's rules if you want.", kind = "change", need = "say if it should archive last year's rules", required = false, only_user = false },
		}),
	})
	for _, spec in { b6[9204], b6[9206], b6[9207], b3[9213], b3[9212] } do
		table.insert(specs, spec)
	end
	for _, pane in { 9003, 9004, 9005, 9006, 9007, 9010, 9012, 9018 } do
		table.insert(specs, base[pane])
	end
	return specs
end

-- The `askshape` scenario (0.128.0): invented turns with different requests,
-- options and recommendations. The later cards (0.186.0) include steps
-- beside asks, a tell, a sign-in and a wait.
local function askshape(): { Spec }
	local specs: { Spec } = {}
	local function add(pane: number, title: string, project: string, age: number, text: string, need: string, requests: { C.Request })
		table.insert(specs, {
			pane = pane, state = "idle", title = title, project = project, age = age,
			model = "Opus 5.5", from = "working", alert = true, session = 4, result = "done", context = 0.4, version = LATEST,
			cache = { age = age, ttl = 3600 },
			text = text,
			reason = request_reason(need, requests),
		})
	end
	-- Requests the reply does not quote, so the tray lists them: one optional
	-- decide under a long reply, two requests, one marked and one not.
	add(9520, "MAP: Compare two map changes", "orbit-maps", 9000, "The preview build is still running. I compared the two changes we could make next.\n\n**Legend: leave it alone for now.** The current legend fits the standard and high-contrast palettes. A separate legend for terrain would add another panel at phone widths.\n\n**Tile reader: split it after the release.** The reader both loads tile files and decides which tiles the map needs. Separate functions would let the tests check tile selection without loading files.\n\n- The loader would still take tile coordinates as input.\n- The selector would return the visible coordinates in the current order.\n- The rendering code would keep the existing interface.\n\nThe split touches the cache, so it needs its own test run after the release.", "Say when to start the tile reader split", {
		{ quote = "The tile reader split can start after the release.", kind = "decide", need = "Say when to start the tile reader split", required = false, only_user = true, answer = "open" },
	})
	add(9521, "MAP: Pick the order of two changes", "orbit-maps", 8000, "The map changes are ready to plan. I need two decisions from you before I start.", "Choose the order", {
		{ quote = "Pick which map change goes first.", kind = "decide", need = "Choose which map change goes first", required = true, only_user = true, answer = "choice", options = { "the tile reader split", "the terrain legend" }, recommended = "the tile reader split" },
		{ quote = "Check the draft plan in `notes/`.", kind = "check", need = "Read the draft plan and say if it is complete", required = false, only_user = true, answer = "open" },
	})
	add(9522, "MAP: Start the tile reader split", "orbit-maps", 7000, "The plan is ready. Should I start the tile reader split now?", "Say if the split starts now", {
		{ quote = "Should I start the tile reader split now?", kind = "decide", need = "Say if the split starts now", required = true, only_user = true, answer = "yes_no" },
		{ quote = "Check the draft plan in `notes/`.", kind = "check", need = "Read the draft plan and say if it is complete", required = false, only_user = true, answer = "open" },
	})
	local toasts = "## Options\n\n1. **Show one notice for each upload batch.** Show the number of files when the batch ends.\n2. **Show one notice for each failed file.** Link directly to the file that needs a retry.\n3. **Keep all notices in the upload log.** The log keeps its current retry controls.\n\nI recommend option 1 for batches with many files. Tell me which option to build."
	add(9501, "TOASTS: Show upload notices", "pixel-forge", 240, toasts, "Tell me which option to build.", {
		{ quote = "Tell me which option to build.", kind = "decide", need = "Choose which of the three options to build", required = true, only_user = true, answer = "choice",
			options = { "1. Show one notice for each upload batch", "2. Show one notice for each failed file", "3. Keep all notices in the upload log" }, recommended = "1. Show one notice for each upload batch" },
	})
	local badge = "The upload toolbar can show a badge. I need four choices before I finish it.\n\n1. Should the badge count failed files only, or files still waiting too?\n2. Which icon do you want: a file or an upload arrow?\n3. When the queue is empty, should the badge disappear or show zero?\n4. Optional: should the same badge show on the project page?"
	add(9502, "BADGE: Mark queued uploads", "pixel-forge", 420, badge, "Should the badge count failed files only, or files still waiting too?", {
		{ quote = "Should the badge count failed files only, or files still waiting too?", kind = "decide", need = "Choose what the badge counts", required = true, only_user = true, answer = "choice",
			options = { "failed files only", "files still waiting too" } },
		{ quote = "Which icon do you want: a file or an upload arrow?", kind = "decide", need = "Choose the badge icon", required = true, only_user = true, answer = "choice",
			options = { "a file", "an upload arrow" } },
		{ quote = "When the queue is empty, should the badge disappear or show zero?", kind = "decide", need = "Choose what the badge shows when the queue is empty", required = true, only_user = true, answer = "choice",
			options = { "disappear", "show zero" } },
		{ quote = "should the same badge show on the project page?", kind = "decide", need = "Choose where the badge shows", required = false, only_user = true, answer = "choice",
			options = { "on the project page too", "only in the toolbar" } },
	})
	local disk = "These four folders hold files we can build again:\n- `pixel-forge/.build`: 8.4 GB\n- `courier-kit/target`: 5.7 GB\n- the old preview bundles: 3.2 GB\n- the cached map tiles: 2.1 GB\n\nThat is 19.4 GB. I have not removed any files. Tell me which items to remove."
	add(9503, "DISK: What fills the disk", "demo-app", 900, disk, "Tell me which items to remove.", {
		{ quote = "Tell me which items to remove.", kind = "decide", need = "Choose which items to delete", required = true, only_user = true, answer = "several",
			options = { "pixel-forge/.build", "courier-kit/target", "the old preview bundles", "the cached map tiles" } },
	})
	local release = "The new export works on the sample catalog.\n\n**Your decision:**\n1. Wait for the import tests. Then we can check that the importer reads the new export before we ship it.\n2. Release the exporter now. Keep the old format as the default until the importer tests pass."
	add(9504, "SHIP: Release the exporter", "papyrus", 1300, release, "Your decision:", {
		{ quote = "Your decision:", kind = "decide", need = "Choose between waiting and releasing now", required = true, only_user = true, answer = "choice",
			options = { "1. Wait for the import tests", "2. Release the exporter now" }, recommended = "1. Wait for the import tests" },
	})
	local refresh = "## Decisions for the catalog refresh\n\n1. Should the refresh run in atlas-docs (my recommendation), or in a separate tool?\n2. Do you approve the new section labels?\n3. Which sections should refresh every day? The others can refresh once a week.\n4. Should the config keep a separate file for the daily schedule?\n5. Should updates go through a pull request, or go straight to the preview branch?\n6. Should I add a weekly report for failed refreshes?"
	add(9505, "REFRESH: Update the catalog", "atlas-docs", 2000, refresh, "Should the refresh run in atlas-docs (my recommendation), or in a separate tool?", {
		{ quote = "Should the refresh run in atlas-docs (my recommendation), or in a separate tool?", kind = "decide", need = "Choose where the refresh runs", required = true, only_user = true, answer = "choice",
			options = { "in atlas-docs", "in a separate tool" }, recommended = "in atlas-docs" },
		{ quote = "Do you approve the new section labels?", kind = "decide", need = "Approve the new section labels", required = true, only_user = true, answer = "yes_no" },
		{ quote = "Which sections should refresh every day?", kind = "decide", need = "Choose the sections to refresh every day", required = true, only_user = true, answer = "several",
			options = { "Guides", "Examples", "Reference", "Release notes" } },
		{ quote = "Should the config keep a separate file for the daily schedule?", kind = "decide", need = "Decide whether to split the config", required = true, only_user = true, answer = "yes_no" },
		{ quote = "Should updates go through a pull request, or go straight to the preview branch?", kind = "decide", need = "Choose how to apply updates", required = true, only_user = true, answer = "choice",
			options = { "pull requests", "direct commits to preview" } },
		{ quote = "Should I add a weekly report for failed refreshes?", kind = "decide", need = "Decide whether to add a weekly report", required = true, only_user = true, answer = "yes_no" },
	})
	local fix = "The preview loses its scroll position when a filter changes.\n\n**Fix:** store the position before the list refreshes. Restore it if the old row still appears in the new list.\n\nDo you want me to make the fix? I will check a filter that keeps the row and a filter that removes it."
	add(9506, "SCROLL: Keep the preview position", "papyrus", 2600, fix, "Do you want me to make the fix?", {
		{ quote = "Do you want me to make the fix?", kind = "decide", need = "Approve the fix", required = true, only_user = true, answer = "yes_no", recommended = "yes" },
	})
	local zoom = "The map controls now keep a clear gap from the bottom edge. The preview includes a new sample route and two zoom levels.\n\nTest the zoom controls on a phone. Check that the buttons stay visible when you open the route details."
	add(9507, "MAP: Check the zoom controls", "orbit-maps", 3100, zoom, "Test the zoom controls on a phone.", {
		{ quote = "Test the zoom controls on a phone.", kind = "check", need = "Test the zoom controls on a phone", required = true, only_user = true, answer = "open" },
	})
	local preview = "The preview build passes with the new image sizes.\n\nStill open for you:\n- Look at the new thumbnails in the preview.\n- Decide when to publish the sample gallery. I have left it on the preview branch."
	add(9508, "GALLERY: Review the thumbnails", "pixel-forge", 3600, preview, "Decide when to publish the sample gallery.", {
		{ quote = "Look at the new thumbnails in the preview.", kind = "check", need = "Review the thumbnails", required = false, only_user = true, answer = "open" },
		{ quote = "Decide when to publish the sample gallery.", kind = "decide", need = "Decide when to publish the sample gallery", required = true, only_user = true, answer = "open" },
	})
	-- A reply whose requests sit in a table's cells (0.136.0): the table keeps
	-- its rows and columns, each mark in its own cell. The option labels
	-- include the Markdown stars; the card reads the labels without them.
	local docs = "I compared the three ways to keep the notes in sync.\n\n| Option | Cost | Risk | What I need from you |\n|:--|:--|--:|:--|\n| **A. Plain files** | none | low | Approve the folder layout in `notes/`. |\n| B. SQLite | a day | medium | Say if a binary file in git is fine. |\n| C. Automerge | a week | high | nothing |\n\nI recommend A. Which one should I build?"
	add(9509, "SYNC: Notes sync options", "notes", 4200, docs, "Which one should I build?", {
		{ quote = "Approve the folder layout in `notes/`.", kind = "decide", need = "Approve the notes folder layout", required = true, only_user = true, answer = "yes_no" },
		{ quote = "Say if a binary file in git is fine.", kind = "decide", need = "Say if a binary file in git is fine", required = false, only_user = true, answer = "yes_no" },
		{ quote = "Which one should I build?", kind = "decide", need = "Choose which sync option to build", required = true, only_user = true, answer = "choice",
			options = { "**A. Plain files**", "**B. SQLite**", "**C. Automerge**" }, recommended = "**A. Plain files**" },
	})
	-- Marked lines with Markdown in them (0.138.0): emphasis a mark cuts
	-- through, strike, a nested list with task boxes, and a quote. Each block
	-- that holds a mark draws as Tern's Markdown draws it.
	local plan = "The migration plan, *mostly done*:\n\n- [x] Copy the ~~old~~ tables\n- [ ] Switch the readers\n  - *Approve the cut-over window* before Friday\n    - the window is 02:00 to 04:00\n  - keep the old reader as a fallback\n\n> The vendor wrote: *Please confirm the new endpoint by Monday.* We need this for the SLA."
	add(9510, "PLAN: Migration checklist", "ledger-app", 4800, plan, "Approve the cut-over window", {
		{ quote = "Approve the cut-over window", kind = "decide", need = "Approve the cut-over window", required = true, only_user = true, answer = "yes_no" },
		{ quote = "Please confirm the new endpoint by Monday.", kind = "contact", need = "Confirm the endpoint to the vendor", required = true, only_user = true, answer = "open" },
	})
	-- Links in marked lines (0.363.0): a code span path, a Markdown link, a
	-- path and a URL in prose, inside a mark and beside it. The last paragraph
	-- holds no mark, so Tern's Markdown draws the same links there to compare.
	local links = "The round 2 files are ready.\n\n"
		.. "To see the motion pieces, open `round-2/designer-2/zoom.html` and the [contact sheet](round-2/contact-sheet.jpg). The notes are in round-2/NOTES.md and at https://example.com/logo-notes. I can close the panes, or keep them for a finalist round.\n\n"
		.. "Without a mark: `round-2/designer-2/zoom.html`, the [contact sheet](round-2/contact-sheet.jpg), round-2/NOTES.md and https://example.com/logo-notes."
	add(9511, "LOGO: Round 2 files", "logo-shootout", 5000, links, "I can close the panes, or keep them for a finalist round.", {
		{ quote = "To see the motion pieces, open `round-2/designer-2/zoom.html` and the [contact sheet](round-2/contact-sheet.jpg).", kind = "check", need = "Look at the motion pieces", required = false, only_user = true, answer = "open" },
		{ quote = "I can close the panes, or keep them for a finalist round.", kind = "decide", need = "Close the panes or keep them", required = true, only_user = true, answer = "choice",
			options = { "close them", "keep them" } },
	})
	-- More request shapes (0.186.0):
	-- each card's sentence is its main request's quote, as the host writes it.
	local function bench(pane: number, title: string, project: string, age: number, lines: { string }, requests: { C.Request })
		local main = C.main_request(requests)
		add(pane, title, project, age, table.concat(lines, "\n"), if main ~= nil then main.quote else "", requests)
	end
	bench(9811, "GALLERY: Compare two caption layouts", "pixel-forge", 1500, {
		"The preview shows **A**, with the caption under the image. The preview uses sample photos.",
		"",
		"**I recommend A.** It keeps the full image visible even when a caption takes two lines.",
		"",
		"- Click **Use sample caption** to try a long label. You can change the draft before you save it.",
		"- Use `[` and `]` to compare A and B. In B, click **Show caption**, then **Pin**.",
		"- To try the empty state, click **Reset**, then **Clear caption** in A. Open the next image before you save the draft. Its own caption stays intact.",
	}, {
		{ quote = "Click **Use sample caption** to try a long label.", kind = "check", need = "Try the sample caption in A", required = false, only_user = true, answer = "open" },
		{ quote = "Use `[` and `]` to compare A and B.", kind = "check", need = "Compare A and B", required = false, only_user = true, answer = "open" },
		{ quote = "In B, click **Show caption**, then **Pin**.", kind = "check", need = "Pin the caption in B", required = false, only_user = true, answer = "open" },
		{ quote = "To try the empty state, click **Reset**, then **Clear caption** in A.", kind = "check", need = "Reset and clear the caption in A", required = false, only_user = true, answer = "open" },
		{ quote = "Open the next image before you save the draft.", kind = "check", need = "Open the next image before you save", required = false, only_user = true, answer = "open" },
	})
	bench(9813, "RELEASE: Ship the atlas theme", "atlas-docs", 1300, {
		"The atlas theme builds with the sample site. The new colors pass the contrast checks.",
		"",
		"Before it goes live:",
		"",
		"- Open the trail map on your phone and check that the legend fits the screen.",
		"- Run `make preview` if you want to see the sample site locally.",
		"",
		"Shall I publish the theme now?",
	}, {
		{ quote = "Open the trail map on your phone and check that the legend fits the screen.", kind = "check", need = "Check the legend on your phone", required = false, only_user = true, answer = "open" },
		{ quote = "Run `make preview` if you want to see the sample site locally.", kind = "run", need = "Run the preview build", required = false, only_user = false, answer = "open" },
		{ quote = "Shall I publish the theme now?", kind = "decide", need = "Approve the theme release", required = true, only_user = true, answer = "yes_no", recommended = "yes" },
	})
	local flicker = { "1. Keep the old image until the new one loads.", "2. Show a solid background while the new image loads." }
	bench(9814, "FLICKER: Fix the gallery preview", "pixel-forge", 1100, {
		"The preview flashes when it clears the old image before loading the new one.",
		"",
		"There are two ways to fix it:",
		"",
		flicker[1],
		flicker[2],
		"",
		"I recommend 1 because it keeps a photo on screen. Which fix should I build?",
		"",
		"After the fix, watch the preview while you switch between two large images.",
	}, {
		{ quote = "Which fix should I build?", kind = "decide", need = "Choose the flicker fix", required = true, only_user = true, answer = "choice", options = flicker, recommended = flicker[1] },
		{ quote = "After the fix, watch the preview while you switch between two large images.", kind = "check", need = "Watch the preview when you switch images", required = false, only_user = true, answer = "open" },
	})
	bench(9815, "LEDGER: Move the store to SQLite", "ledger-app", 900, {
		"The SQLite store works. The import of the sample records matched every total.",
		"",
		"Two questions before I switch the app over:",
		"",
		"- Should I keep the JSON files as a backup for a month?",
		"- Which folder holds the remaining sample exports? I found only the first batch in `samples/`.",
		"",
		"When the switch is done, restart the app once so it opens the new store. Please do not edit any records until I say the move has finished.",
	}, {
		{ quote = "Should I keep the JSON files as a backup for a month?", kind = "decide", need = "Decide whether to keep the JSON backup", required = false, only_user = true, answer = "yes_no", recommended = "yes" },
		{ quote = "Which folder holds the remaining sample exports?", kind = "inform", need = "Give the folder for the remaining exports", required = true, only_user = true, answer = "open" },
		{ quote = "restart the app once so it opens the new store", kind = "use", need = "Restart the app after the switch", required = true, only_user = true, answer = "open" },
		{ quote = "Please do not edit any records until I say the move has finished.", kind = "wait", need = "Do not edit records during the move", required = true, only_user = true, answer = "open" },
	})
	bench(9816, "DOCS: Add the theme guide", "atlas-docs", 700, {
		"The guide builds. Its examples use the new color names.",
		"",
		"Do you want me to add a page with sample palettes?",
	}, {
		{ quote = "Do you want me to add a page with sample palettes?", kind = "decide", need = "Decide whether to add sample palettes", required = false, only_user = true, answer = "yes_no" },
	})
	bench(9817, "MAIL: Set up the weekly summary", "mailroom", 500, {
		"The rules now collect unread project updates for a weekly summary.",
		"",
		"Which address should receive the weekly summary?",
	}, {
		{ quote = "Which address should receive the weekly summary?", kind = "inform", need = "Give the address for the weekly summary", required = true, only_user = true, answer = "open" },
	})
	bench(9818, "GH: Publish the theme package", "atlas-docs", 300, {
		"The theme package is ready. GitHub could not accept the upload because the login expired.",
		"",
		"Please sign in again with `gh auth login`, then tell me so I can publish the package.",
	}, {
		{ quote = "Please sign in again with `gh auth login`, then tell me so I can publish the package.", kind = "sign_in", need = "Sign in to GitHub again", required = true, only_user = true, answer = "open" },
	})
	return specs
end

-- A reminder and a one-way message (0.74.0): TILES asked four things, then
-- forwarded a message meant for PREVIEW and pointed back to its questions.
-- PREVIEW works on its own card (no crew: the message is one-way).
local function reminder(): { Spec }
	local base = by_pane(baseline())
	local back = "The orbit-maps decisions in my last message still need your answer."
	local specs: { Spec } = {
		{
			pane = 9251, state = "idle", title = "\u{f0453} TILES: Update the map cache", project = "orbit-maps", age = 120,
			model = "Opus 5.5", from = "working", alert = true, session = 6, result = "done", context = 0.44, version = LATEST,
			cache = { age = 120, ttl = 3600 },
			text = "I sent your gallery request to PREVIEW. " .. back,
			reason = { kind = "asks", source = "classifier", need = back, confidence = 0.9, requests = { { quote = back, kind = "decide" } },
				earlier = { requests = {
					{ quote = "Do you want the tile format documented in `docs/cache.md`?", kind = "decide" },
					{ quote = "Set the cache limit before loading the sample maps.", kind = "decide" },
					{ quote = "Run the large-map trial after the small one passes.", kind = "decide" },
					{ quote = "Open a pull request or share the diff.", kind = "change" },
				} } },
			earlier_ago = 1500,
			hands = { { to = 9252, ago = 130 } },
		},
		{
			pane = 9252, state = "working", title = "\u{eafe} PREVIEW: Fit the gallery thumbnails", project = "pixel-forge", age = 128,
			model = "Opus 5.5", session = 7, version = LATEST, context = 0.22, turn_age = 128, prompt_from = "TILES",
			progress = { phase = "build", phase_i = 1, phase_n = 2, done = 1, total = 4, current = "Set the thumbnail size" },
			tool = { name = "edit", target = "gallery.css" },
		},
	}
	for _, pane in { 9003, 9004, 9005, 9006, 9007 } do
		table.insert(specs, base[pane])
	end
	return specs
end

-- All clear: only the baseline agents that have no open need.
local function calm(): { Spec }
	local specs: { Spec } = {}
	for _, spec in baseline() do
		if spec.pane ~= 9001 and spec.pane ~= 9002 and spec.pane ~= 9003 and spec.pane ~= 9004 and spec.pane ~= 9006 and spec.pane ~= 9007 then
			table.insert(specs, spec)
		end
	end
	return specs
end

-- 20 agents at the field limits of lib/contracts.luau: 6 needs-you (finished
-- turns that ask, offer, are blocked and are done, a dialog and a waiting one),
-- 8 working and 6 idle. The working agents' progress and last tool come from
-- the transcript files the feeder grows; the rest is what the fixture says.
local PERF_PROJECTS = { "ledger-app", "raven-kit", "papyrus", "mailroom", "atlas-docs", "harbor-ci", "quill-notes", "pixel-forge" }
local PERF_TAGS = { "LEDGER", "RAVEN", "SHIP", "MAIL", "ATLAS", "HARBOR", "QUILL", "PIXEL" }
local PERF_KINDS: { C.ReasonKind } = { "asks", "offers", "blocked", "done" }

-- Quick actions (0.91.0, lib/quick.luau): one agent for each state an action
-- shows in, so stepping through the cards shows the row change. With the
-- classifier off (the real setting) the fixture gives each finished turn the
-- phrase rules' reason, as the host does (fixture.turns).
local ACTIONS_LONG = "I read the whole auth flow: the login form, the session middleware, the token refresh job and the three places that check roles. "
	.. "The flow works, but it has two weak points. First, the refresh job renews a token even after the user logs out, because it reads the session "
	.. "from the cache before the logout clears it. Second, the role check in the admin API trusts a header that the proxy also forwards from the client. "
	.. "I wrote both up with the files and lines, a fix for each, and a test that fails today and passes with the fix. I did not change any code yet. "
	.. "The first fix is small: clear the cache entry in the logout handler before it returns. The second needs a decision, because the header is also "
	.. "used by the metrics job."

local function actions(): { Spec }
	local function reason(kind: string, need: string?, requests: { any }?): C.Reason
		return { kind = kind :: C.ReasonKind, source = "classifier" :: C.ReasonSource, need = need, confidence = 0.95, requests = requests }
	end
	-- A request as the classifier answers it: its need, required and only_user.
	local function req(kind: string, quote: string, need: string, required: boolean, only_user: boolean): any
		return { kind = kind, quote = quote, need = need, required = required, only_user = only_user }
	end
	return ({
		{
			pane = 9301, state = "idle", title = "ARCH: Pick the cache layer", project = "ledger-app", age = 300,
			model = "Opus 5.5", from = "working", alert = true, session = 3, result = "done", version = LATEST, context = 0.31,
			text = "I compared Redis and an in-process LRU. Redis adds a service to run; the LRU is enough for one host. Should I go with the in-process LRU and drop Redis from the plan?",
			reason = reason("asks", "Should I go with the in-process LRU and drop Redis from the plan?", {
				req("decide", "Should I go with the in-process LRU and drop Redis from the plan?", "choose the in-process LRU over Redis", true, true),
			}),
			cache = { age = 120, ttl = 3600 },
		},
		{
			pane = 9302, state = "idle", title = "DOCS: Fix the setup guide", project = "papyrus", age = 420,
			model = "Sonnet 5.5", from = "working", alert = true, session = 2, result = "done", version = LATEST, context = 0.22,
			text = "I fixed the setup guide. Three linked pages repeat the old steps. I can update them too if you want.",
			reason = reason("asks", "I can update them too if you want.", {
				req("decide", "I can update them too if you want.", "say if it should update the three linked pages", false, true),
			}),
			cache = { age = 200, ttl = 3600 },
		},
		{
			pane = 9303, state = "idle", title = "SYNC: Import the calendar", project = "ledger-app", age = 600,
			model = "Sonnet 5.5", from = "working", alert = true, session = 3, result = "failed", nocache = true, version = LATEST, context = 0.66,
			text = "The request failed: 529 overloaded. The provider did not answer after three tries.",
			reason = reason("failed"),
		},
		{
			pane = 9304, state = "idle", title = "DEPLOY: Ship the API", project = "raven-kit", age = 900,
			model = "Opus 5.5", from = "working", alert = true, session = 5, result = "done", version = LATEST, context = 0.44,
			text = "I cannot push: the deploy key is not on this host. I stopped here and changed nothing on the server.",
			-- Stuck is a signal (a blocked to-do); the classifier never says it.
			reason = { kind = "blocked", source = "signal", need = "the deploy key is not on this host" },
			cache = { age = 600, ttl = 3600 },
		},
		{
			pane = 9305, state = "idle", title = "AUDIT: Review the auth flow", project = "ledger-app", age = 1200,
			model = "Opus 5.5", from = "working", alert = true, session = 3, result = "done", version = LATEST, context = 0.41,
			text = ACTIONS_LONG .. " Should I apply the first fix now and leave the header for you to decide? Can the metrics job read the user id from the session instead? "
				.. "Please run the staging login test once the fix is in; it needs your SSO. If you want, I can open a ticket for the metrics team.",
			reason = reason("asks", "Should I apply the first fix now", {
				req("decide", "Should I apply the first fix now", "approve the logout cache fix now", true, true),
				req("decide", "leave the header for you to decide", "decide what to do about the forwarded header", true, true),
				req("inform", "Can the metrics job read the user id from the session instead?", "say if the metrics job can read the session", true, true),
				req("check", "Please run the staging login test once the fix is in; it needs your SSO.", "run the staging login test with your SSO", true, true),
				req("contact", "I can open a ticket for the metrics team.", "say if it should open a ticket for metrics", false, false),
			}),
			cache = { age = 900, ttl = 3600 },
		},
		{
			pane = 9306, state = "idle", title = "PORT: Move the parser to Rust", project = "pixel-forge", age = 1500,
			model = "Opus 5.5", from = "working", alert = true, session = 4, result = "done", version = LATEST, context = 0.78,
			text = "The parser compiles in Rust and 212 of 220 tests pass. The 8 that fail all read Unicode escapes. I can fix the escape reader next.",
			reason = reason("asks", "I can fix the escape reader next.", {
				req("change", "I can fix the escape reader next.", "let it fix the Unicode escape reader", false, false),
			}),
			cache = { age = 300, ttl = 3600 },
		},
		-- A finished turn with a rhetorical question. The classifier says
		-- done; the phrase rules (classifier off) say it asks "Why did the
		-- login fail?", so the card shows yes and no.
		{
			pane = 9309, state = "idle", title = "FIX: Patch the login bug", project = "ledger-app", age = 240,
			model = "Sonnet 5.5", from = "working", alert = true, session = 3, result = "done", version = LATEST, context = 0.27,
			text = "Why did the login fail? The session cookie had the wrong domain after the move to the new host. I fixed the domain, added a test for it, and all 212 tests pass.",
			reason = reason("done"),
			cache = { age = 60, ttl = 3600 },
		},
		{
			pane = 9307, state = "working", title = "BUILD: Profile the renderer", project = "pixel-forge", age = 300,
			model = "Opus 5.5", session = 4, version = LATEST, context = 0.33,
			progress = { phase = "measure", phase_i = 1, phase_n = 2, done = 2, total = 5, current = "Profile the scroll path" },
			tool = { name = "bash", target = "cargo bench --bench scroll" },
		},
		{
			pane = 9308, state = "working", title = "MIGRATE: Split the user table", project = "ledger-app", age = 1500,
			model = "Opus 5.5", session = 3, version = LATEST, context = 0.88,
			progress = { phase = "migrate", phase_i = 2, phase_n = 3, done = 7, total = 11, current = "Backfill the profile rows" },
			tool = { name = "bash", target = "psql -f migrate/0042_backfill.sql" },
		},
	} :: any) :: { Spec }
end

local function perf(): { Spec }
	local specs: { Spec } = {}
	for i = 1, 20 do
		local slot = (i - 1) % #PERF_PROJECTS + 1
		local state = if i <= 4 or i >= 15 then "idle" elseif i == 5 or i == 6 then "waiting_input" else "working"
		local spec: Spec = {
			pane = 9000 + i,
			state = state,
			title = PERF_TAGS[slot] .. ": " .. pad("Review the account export and the schema checks", C.LIMIT.title),
			project = PERF_PROJECTS[slot],
			age = 200 + i * 173,
			model = if i % 2 == 0 then "Opus 5.5" else "Sonnet 5.5",
			session = slot,
			version = if i % 4 == 0 then OLD else LATEST,
			context = 0.2 + (i % 8) * 0.1,
			text = pad("The report is written and every check passes.", C.LIMIT.text),
			progress = {
				phase = "build",
				phase_i = 2,
				phase_n = 3,
				done = (i * 3) % 30,
				total = C.LIMIT.todo_items,
				current = pad("Edit the lane styles", C.LIMIT.step),
			},
		}
		if state == "working" then
			spec.tool = { name = "edit", target = pad("src/lib/very/long/path/to/a/file.luau", C.LIMIT.tool) }
		elseif i <= 4 then
			spec.from = "working"
			spec.alert = i % 2 == 1
			spec.looked = i % 2 == 0
			spec.result = "done"
			spec.cache = { age = 100 * i, ttl = 3600 }
			local kind = PERF_KINDS[i]
			spec.reason = {
				kind = kind,
				source = "classifier",
				need = pad("Which do you want: migrate now, or keep both readers?", C.LIMIT.need),
				confidence = 0.9,
				open_todos = if kind == "blocked" then 6 else nil,
			}
		elseif i == 5 then
			spec.alert = true
			-- One option over the limit: the card shows LIMIT.options of them.
			local options: { string } = {}
			for n = 1, C.LIMIT.options + 1 do
				table.insert(options, pad("Option " .. tostring(n) .. " of the dialog", C.LIMIT.option))
			end
			spec.ask = { { name = "release", question = pad("Push the tag to origin and publish the release?", C.LIMIT.question), options = options } }
		elseif i == 6 then
			spec.alert = true
		end
		table.insert(specs, spec)
	end
	return specs
end

-- An HTML form with rich text: the legend, bold text and code, an ordered
-- list, three long radio options, a second question and a Notes field.
local EXPORT_HTML = [=[
<form><fieldset><legend>How should the gallery export work?</legend><p><strong>Current behavior</strong> (see <code>src/gallery/export.ts</code>). The gallery and the export page have separate controls.</p><ol><li><strong>The gallery</strong> saves the image selection. A second visit shows the same selection, but the gallery does not save size or format.</li><li><strong>The export page</strong> sets the size and format, then creates a ZIP file. It opens with the standard size each time, even if the last export used thumbnails.</li></ol><p>People who export a weekly sample have to set the thumbnail size each time. The choice below sets where the app should remember that size.</p><label><input type="radio" name="export" value="gallery" checked> Save the settings with each gallery (recommended). The gallery shows the current size and format beside Export. The export page opens with those settings. An edit on that page applies to the current export only, unless you select Save as defaults.</label><label><input type="radio" name="export" value="project"> Save one set of defaults for the whole project. Every gallery starts with the same size and format. People can still change both on the export page before they create a ZIP file.</label><label><input type="radio" name="export" value="manual"> Keep the current size and format controls. Add a thumbnail preset to the export page so a weekly export takes one extra click.</label></fieldset><fieldset><legend>What should the export do if an image is missing?</legend><label><input type="radio" name="missing" value="stop" checked> Stop and list the missing images.</label><label><input type="radio" name="missing" value="skip"> Export the available images and add a note to the ZIP file.</label></fieldset><fieldset><legend>Notes</legend><label>Anything else <textarea name="notes" placeholder="Optional"></textarea></label></fieldset></form>
]=]

-- A form with two choice groups and long options for phone layout checks.
local GALLERY_HTML = [=[
<form><fieldset><legend>Thumbnail shape</legend><label><input type="radio" name="shape" value="square" checked> Use square thumbnails for all photos.</label><label><input type="radio" name="shape" value="original"> Keep each photo's original shape.</label></fieldset><fieldset><legend>Captions in the gallery</legend><label><input type="radio" name="captions" value="below" checked> Put the caption below each image. Show the file name if the caption is empty.</label><label><input type="radio" name="captions" value="overlay"> Put the caption over the image. Use a solid background to keep it readable.</label><label><input type="radio" name="captions" value="details"> Show the caption only on the details page. Keep the gallery grid clear.</label></fieldset></form>
]=]

-- The EXPORT ask above first in the queue (its cache runs out first), the
-- `form` scenario's release form (checks, a text and a number field),
-- busy6's SHIP form and the GALLERY form, with working and idle cards around
-- them.
local function askdrawer(): { Spec }
	local specs: { Spec } = {}
	for _, spec in filler() do
		-- W2 (a finished turn) would sit in the queue too.
		if spec.pane ~= 9006 then
			table.insert(specs, spec)
		end
	end
	local release = by_pane(form())[9230]
	release.cache = { age = 600, ttl = 3600 }
	table.insert(specs, release)
	table.insert(specs, by_pane(busy6())[9205])
	table.insert(specs, {
		pane = 9231, state = "waiting_input", title = "\u{f0453} EXPORT: Set the gallery export defaults", project = "pixel-forge", age = 220,
		model = "Opus 5.5", alert = true, session = 2, version = LATEST, context = 0.28,
		text = "", turn_text = "",
		cache = { age = 1200, ttl = 3600 },
		form_html = EXPORT_HTML,
		prompt = "The gallery remembers which photos I select, but the export page forgets the size and format. Compare ways to save those settings.",
	})
	table.insert(specs, {
		pane = 9235, state = "waiting_input", title = "\u{f0453} GALLERY: Choose the thumbnail layout", project = "pixel-forge", age = 260,
		model = "Opus 5.5", alert = true, session = 2, version = LATEST, context = 0.15,
		text = "", turn_text = "",
		cache = { age = 300, ttl = 3600 },
		form_html = GALLERY_HTML,
	})
	return specs
end

-- askdrawer's cards, with the asking text of two of them as posts
-- (lib/v_ask_posts.luau): EXPORT's form says enough of its own, so all three
-- of its messages fold; SHIP asks with no html, so its own message stays open
-- under the fold of the one before it.
local function askposts(): { Spec }
	local specs = askdrawer()
	local panes = by_pane(specs)
	panes[9231].posts = {
		{ ago = 1500, text = "I read `src/gallery/export.ts` and `src/gallery/select.ts`. The selection lives in `localStorage`; the size and the format live only in the page state." },
		{ ago = 900, text = "**The export tests pass:** 48 cases, 0 failures.\n\n- The ZIP matches the reference for all three sizes.\n- The format menu keeps PNG, JPEG and WebP." },
		{ ago = 220, own = true, text = "Both places can hold the size. The form compares them.\n\n| Option | Files | Risk |\n| --- | --- | --- |\n| Gallery | 2 | low |\n| Export page | 3 | medium |" },
	}
	local ship = panes[9205]
	ship.posts = {
		{ ago = 1800, text = "The release build is running on all three platforms. I check the beta crash report while it runs." },
		{ ago = 600, own = true, text = ship.turn_text :: string },
	}
	-- What they did before they asked, with those messages in it. SHIP's last one
	-- stays with its question.
	for _, spec in { panes[9231], ship } do
		for _, post in spec.posts :: { any } do post.said = true end
	end
	panes[9231].script = {
		{ k = "call", name = "read", target = "src/gallery/export.ts", full = "src/gallery/export.ts", out = "", secs = 2 },
		{ k = "text", text = panes[9231].posts[1].text },
		{ k = "call", name = "bash", target = "npm test export", full = "npm test export", out = "48 passed", secs = 46 },
		{ k = "text", text = panes[9231].posts[2].text },
		{ k = "think", title = "Comparing the two places", text = "The gallery needs two files, the export page three." },
		{ k = "call", name = "bash", target = "npm run size", full = "npm run size", out = "No script: size", failed = true, secs = 1 },
		{ k = "text", text = panes[9231].posts[3].text },
	}
	ship.script = {
		{ k = "text", text = ship.posts[1].text },
		{ k = "call", name = "bash", target = "npm run crashes", full = "npm run crashes", out = "2 reports", secs = 12 },
		{ k = "text", text = ship.turn_text },
	}
	for _, spec in { panes[9231], ship } do
		local texts: { string } = {}
		for _, post in spec.posts :: { { text: string, ago: number, own: boolean? } } do
			table.insert(texts, post.text)
		end
		spec.turn_text = table.concat(texts, "\n\n")
	end
	panes[9231].text = "Both places can hold the size. The form compares them."
	-- A finished turn you answered in the middle of (PROTO_ANSWERS): its
	-- first reply came before your answer, so it shows above your answers.
	table.insert(specs, {
		pane = 9250, state = "idle", title = "SITE: Pick the logo direction", project = "pixel-forge", age = 120,
		model = "Opus 5.5", from = "working", alert = true, session = 2, result = "done", version = LATEST, context = 0.3,
		earlier = { { text = "The new round is running: 12 variations. The brief is in `logo-round-4/PROMPT.md`.\n\n"
			.. "**What changed from the last round:** the original mark is back, with four ways to treat it.\n\n"
			.. "- o1: a faithful refinement\n- o2: the bars alone make the M\n- o3: rebuilt in maroon and green\n- o4: the bars as a system",
			at = epoch(os.time()) - 2700 } },
		after = { "async-result" },
		text = "All 12 are done. You chose all four logos built on your 2025 mark, and none of the other eight.",
		cache = { age = 600, ttl = 3600 },
		reason = { kind = "offers", source = "classifier", need = "Pick the form and the colour.", confidence = 0.8 },
	})
	-- A turn that runs on after your answer (PROTO_ANSWERS): its work before the
	-- question stands over your answer, what it does since under it.
	table.insert(specs, {
		pane = 9251, state = "working", title = "TITLES: Render the title cards", project = "pixel-forge", age = 200,
		model = "Opus 5.5", session = 2, version = LATEST, context = 0.4, cache = { age = 10, ttl = 3600 },
		tool = { name = "bash", target = "npm run render -- --all" },
		prompt = "Render the title cards and check each one.",
		script = {
			{ k = "text", text = "I will render one card first, then the others." },
			{ k = "call", name = "read", target = "titles/intro.json", full = "titles/intro.json", out = "Font: Montserrat", secs = 2 },
			{ k = "call", name = "bash", target = "npm run render -- intro", full = "npm run render -- intro", out = "Font not found: Montserrat", secs = 30 },
			{ k = "think", title = "Scoping before asking", text = "The fonts are a choice of the user." },
			{ k = "text", text = "The first render stopped: this Mac does not have two of the title fonts." },
			{ k = "think", title = "Planning the fonts", text = "Install both, then render again." },
			{ k = "call", name = "bash", target = "npm run fonts -- install", full = "npm run fonts -- install", out = "Installed 2 fonts", secs = 4 },
			{ k = "text", text = "Both fonts are installed. I render all the cards now." },
			{ k = "call", name = "bash", target = "npm run render -- --all", full = "npm run render -- --all", out = "", secs = 5 },
		},
	})
	return specs
end

-- The `showcase` scenario: what the README shows (tools/shots.sh readme),
-- over the eight projects its spheres file sorts into work (ledger-app,
-- harbor-ci, atlas-docs, pixel-forge), open-source (raven-kit, papyrus) and
-- home (quill-notes, mailroom). Needs you: a question with options whose
-- cache is in its last quarter, a deck of audit findings, a failed turn and a
-- finished report. Working: a crew and three agents, each at its own to-do.
-- Idle: five. All run the newest omp.
local function showcase(): { Spec }
	local ask = "When should I run the migration?"
	local specs: { Spec } = {
		{
			pane = 9801, state = "idle", title = "Move exports to the new schema", project = "ledger-app", age = 420,
			model = "Opus 5.5", from = "working", alert = true, session = 1, result = "done", context = 0.34, version = LATEST,
			cache = { age = 2880, ttl = 3600 },
			prompt = "Move the exports to the new ledger schema. Ask me before you touch production.",
			text = "The dry run on staging moved all 412,000 rows in 1\u{a0}min\u{a0}52\u{a0}s, and the rollback worked.\n\n"
				.. "The switch needs a short read-only window:\n\n"
				.. "- **Tonight at 02:00** (recommended): nobody is at work then.\n"
				.. "- **Now:** it delays the month-end export.\n"
				.. "- **Dual-write:** no pause, but two schemas for a week.\n\n"
				.. ask,
			reason = request_reason(ask, { { quote = ask, kind = "decide", need = "Choose when to run the ledger migration", required = true,
				only_user = true, answer = "choice", options = { "Tonight at 02:00", "Migrate now", "Dual-write" },
				recommended = "Tonight at 02:00" } }),
		},
		{
			pane = 9802, state = "waiting_input", title = "Triage the security audit", project = "papyrus", age = 300,
			model = "Opus 5.5", alert = true, session = 2, context = 0.27, version = LATEST,
			cache = { age = 1800, ttl = 3600 },
			prompt = "Audit the PDF parser before the 3.0 release.",
			text = "The audit found three issues. Swipe each one: fix it now or defer it.",
			turn_text = "The audit found three issues. Swipe each one: fix it now or defer it.",
			deck = {
				intro = "Which findings should I fix before 3.0?",
				yes = "Fix",
				no = "Defer",
				cards = {
					{ title = "Path traversal in the font loader", text = "A font name with ../ reads files outside the font folder." },
					{ title = "Huge images exhaust memory", text = "A 40,000 px image takes 6 GB before the size check runs." },
					{ title = "Debug log prints user paths", text = "Verbose mode writes each full input path to the log." },
				},
			},
		},
		{
			pane = 9803, state = "idle", title = "Cut the nightly build time", project = "harbor-ci", age = 660,
			model = "Sonnet 5.5", from = "working", alert = true, session = 3, result = "failed", context = 0.46, version = LATEST,
			cache = { age = 1500, ttl = 3600 },
			prompt = "Get the nightly build under 20 minutes.",
			text = "I split the test job into four shards. The first shard run stopped before it reported. The pipeline change is not merged yet.",
			stop = "error", error = "529: Overloaded",
		},
		{
			pane = 9804, state = "idle", title = "Import the old notes", project = "quill-notes", age = 900,
			model = "Sonnet 5.5", from = "working", alert = true, session = 4, result = "done", context = 0.18, version = LATEST,
			cache = { age = 900, ttl = 3600 },
			prompt = "Import the notes from the old app and keep the folders.",
			text = "I imported all 1,240 notes and kept their folders. Three had broken image links; `import-report.md` lists them. The old app's copy is unchanged.",
			reason = { kind = "done", source = "rules" },
		},
		-- The crew: its lead waits for three workers.
		{
			pane = 9811, state = "working", title = "LEAD: Add offline mode", project = "raven-kit", age = 1500,
			model = "Opus 5.5", session = 5, version = LATEST, context = 0.38, turn_age = 1500,
			text = "I gave the cache, the sync and the docs to three workers.",
			reason = { kind = "awaits", source = "rules" },
			progress = { phase = "build", phase_i = 2, phase_n = 3, done = 2, total = 6, current = "Review the workers' changes" },
			hands = { { to = 9812, ago = 1300 }, { to = 9813, ago = 1300 }, { to = 9814, ago = 1300 } },
		},
		{
			pane = 9812, state = "working", title = "W1: Build the offline cache", project = "raven-kit", age = 1300,
			model = "Sonnet 5.5", session = 5, version = LATEST, context = 0.31, turn_age = 1300, prompt_from = "LEAD",
			progress = { phase = "build", done = 3, total = 6, current = "Write the eviction tests" },
		},
		{
			pane = 9813, state = "working", title = "W2: Sync queued edits", project = "raven-kit", age = 1280,
			model = "Sonnet 5.5", session = 5, version = LATEST, context = 0.42, turn_age = 1280, prompt_from = "LEAD",
			progress = { phase = "sync", done = 4, total = 5, current = "Replay edits after reconnect" },
		},
		{
			pane = 9814, state = "working", title = "W3: Write the offline guide", project = "raven-kit", age = 1260,
			model = "Sonnet 5.5", session = 5, version = LATEST, context = 0.16, turn_age = 1260, prompt_from = "LEAD",
			progress = { phase = "docs", done = 1, total = 3, current = "Draft the conflict rules" },
		},
		{
			pane = 9815, state = "working", title = "Render the sprite atlas", project = "pixel-forge", age = 960,
			model = "Sonnet 5.5", session = 6, version = LATEST, context = 0.29,
			progress = { phase = "build", phase_i = 2, phase_n = 3, done = 5, total = 8, current = "Pack the sprite sheets" },
			tool = { name = "bash", target = "make atlas" },
		},
		{
			pane = 9816, state = "working", title = "Translate the setup guide", project = "atlas-docs", age = 540,
			model = "Sonnet 5.5", session = 7, version = LATEST, context = 0.22,
			progress = { phase = "translate", phase_i = 1, phase_n = 2, done = 2, total = 7, current = "Check the code samples" },
			tool = { name = "read", target = "docs/setup.md" },
		},
		{
			pane = 9817, state = "working", title = "Filter the newsletter spam", project = "mailroom", age = 240,
			model = "Opus 5.5", session = 8, version = LATEST, context = 0.19,
			progress = { phase = "verify", phase_i = 2, phase_n = 2, done = 3, total = 4, current = "Test the rules on last month's mail" },
			tool = { name = "bash", target = "python -m rules.check" },
		},
	}
	for _, spec in {
		idle_agent(9821, "Fix the rounding in exports", "ledger-app", 7200, "The export totals now match the ledger to the cent."),
		idle_agent(9822, "Tidy the settings screen", "raven-kit", 10800, "The settings screen has two sections now."),
		idle_agent(9823, "Fix the broken anchors", "atlas-docs", 18000, "All anchors resolve; the link check passes."),
		idle_agent(9824, "Pin the runner image", "harbor-ci", 32400, "The runner image is pinned to its digest."),
		idle_agent(9825, "Draft the 3.0 changelog", "papyrus", 86400, "The changelog draft is in CHANGELOG.md."),
	} do
		spec.version = LATEST
		table.insert(specs, spec)
	end
	return specs
end

local memo: { [string]: { Spec } } = {}

-- The `waiting` scenario: cards that work beside cards whose turn only waits.
local function waiting(): { Spec }
	local function waits(more: { [string]: any }): C.Waits
		local out: any = { subagents = {}, jobs = {} }
		for key, value in more do out[key] = value end
		return out
	end
	local function sub(name: string, state: string): C.WaitSub
		return { name = name, state = state, doing = if state == "running" then "Reading storyboard.md" else nil }
	end
	local function working(pane: number, title: string, project: string, age: number, more: { [string]: any }): Spec
		local spec: any = { pane = pane, state = "working", title = title, project = project, age = age, turn_age = age,
			model = "Opus 5.5", session = 2, version = LATEST, context = 0.4, cache = { age = 60, ttl = 3600 } }
		if more.waits ~= nil then spec.tool = { name = "wait" } end
		for key, value in more do spec[key] = value end
		return spec
	end
	local function job(name: string, caption: string?): { C.WaitJob }
		return require("../lib/steps").waits(nil, { { id = "bg_1", kind = "bash", label = name, command = name, status = "running", caption = caption } }).jobs
	end
	local build = job("cargo clean --profile dev 2>&1 | tail -1; export CARGO_BUILD_JOBS=2; cargo build --release --...",
		"Builds the release, then polls its status every 8s up to 2 min")
	return {
		working(9701, "Cut the launch film", "pixel-forge", 1500, {
			progress = { phase = "cut", phase_i = 2, phase_n = 3, done = 6, total = 9, current = "Add captions to the cut" },
			waits = waits({ subagents = { sub("Captions", "done"), sub("Titles", "running"), sub("Music", "running"), sub("Colour", "running") } }) }),
		working(9702, "Redesign the roster", "raven-kit", 720, { tool = { name = "edit", target = "lanes.css" },
			progress = { phase = "build", phase_i = 1, phase_n = 2, done = 3, total = 8, current = "Edit lanes.css" } }),
		working(9706, "Review the film against the base", "ledger-app", 600, {
			progress = { phase = "review", done = 2, total = 4, current = "Have a subagent review the corrected work" },
			waits = waits({ subagents = { sub("ScreenReview", "running") }, jobs = build }) }),
		working(9703, "Ship the desktop build", "harbor-ci", 540, { waits = waits({ jobs = build }) }),
		working(9705, "Check the links", "quill-notes", 200, { waits = waits({ subagents = { sub("Anchors", "failed"), sub("Images", "running") } }) }),
		-- The lead waits for two workers; one of them works.
		working(9710, "SHIP: Ship the release", "papyrus", 840, { waits = waits({ reply = true }), hands = { { to = 9711, ago = 600, id = "fx-notes" }, { to = 9712, ago = 600, id = "fx-tests" } },
			progress = { phase = "release", done = 1, total = 4, current = "Collect the checks" } }),
		working(9711, "NOTES: Check the release notes", "papyrus", 599, { spawned_by = 9710, tool = { name = "read", target = "NOTES.md" } }),
		working(9712, "TESTS: Run the release tests", "papyrus", 580, { spawned_by = 9710, waits = waits({ jobs = job("npm test") }) }),
		-- It asked another lead's worker (after SHIP, whose worker NOTES is).
		working(9704, "Split the importer", "ledger-app", 380, { waits = waits({ reply = true }), hands = { { to = 9711, ago = 60, id = "fx-split" } } }),
		-- The lead's turn is over; its worker works.
		working(9720, "MAPS: Redraw the atlas", "atlas-docs", 700, { state = "idle", from = "working", result = "done",
			text = "I handed the tiles to TILES and wait for its report.", reason = { kind = "awaits", source = "rules" }, hands = { { to = 9721, ago = 500 } } }),
		working(9721, "TILES: Render the tiles", "atlas-docs", 500, { spawned_by = 9720, tool = { name = "bash", target = "make tiles" } }),
		-- Everyone waits.
		working(9730, "KEYS: Move the key store", "keystone", 420, { waits = waits({ reply = true }), hands = { { to = 9731, ago = 300, id = "fx-keys" } } }),
		working(9731, "DOCS: Write the key docs", "keystone", 300, { spawned_by = 9730, waits = waits({ jobs = build }) }),
		-- The lead's turn is over; it asked four workers, each with its own to-dos.
		working(9750, "SITE: Judge the page designs", "atlas-docs", 860, { state = "idle", from = "working", result = "done",
			text = "Four judges look at the pages. I compare their notes next.", reason = { kind = "awaits", source = "rules" },
			hands = { { to = 9751, ago = 400 }, { to = 9752, ago = 400 }, { to = 9753, ago = 400 }, { to = 9754, ago = 400 } } }),
		working(9751, "START: Judge the start page", "atlas-docs", 398, { spawned_by = 9750, tool = { name = "read", target = "start.png" },
			progress = { phase = "judge", done = 8, total = 17, current = "Capture motion frames over 20 seconds for each page" } }),
		working(9752, "PRICE: Judge the price page", "atlas-docs", 397, { spawned_by = 9750, waits = waits({ jobs = job("npm test") }),
			progress = { phase = "judge", done = 11, total = 23, current = "Check the page in dark and light" } }),
		working(9753, "GUIDE: Judge the guide page", "atlas-docs", 396, { spawned_by = 9750, tool = { name = "read", target = "guide.png" },
			progress = { phase = "judge", done = 2, total = 9, current = "Compare the pictures with the brief" } }),
		working(9754, "BLOG: Judge the blog page", "atlas-docs", 395, { spawned_by = 9750, tool = { name = "bash", target = "npm test" } }),
		{
			pane = 9740, state = "idle", title = "LEDGER: Pick a migration path", project = "ledger-app", age = 180,
			model = "Opus 5.5", from = "working", alert = true, session = 2, result = "done", version = LATEST, cache = { age = 600, ttl = 3600 },
			text = "Which do you want: migrate now, or keep both readers for a week?",
			reason = { kind = "asks", source = "classifier", need = "Which do you want: migrate now, or keep both readers for a week?", confidence = 0.97 },
		},
		idle_agent(9741, "Draft the release post", "papyrus", 5000, "The draft is ready."),
	}
end

local function specs_of(name: string): { Spec }
	local found = memo[name]
	if found ~= nil then
		return found
	end
	local built: { Spec }
	if name == "empty" then
		built = {}
	elseif name == "waiting" then
		built = waiting()
	elseif name == "policy" then
		built = baseline()
		for _, spec in built do
			if spec.pane == 9005 or spec.pane == 9001 then
				spec.sphere_policy = { state = "unavailable", reason = "invalid_file" }
			elseif spec.pane == 9004 then
				spec.sphere_policy = { state = "degraded", reason = "needs_restart" }
			end
		end
	elseif name == "context-thresholds" then
		built = {}
		for i, example in {
			{ title = "Context warning", value = 0.42, thresholds = { warn = 0.23, bad = 0.61 } },
			{ title = "Context error", value = 0.72, thresholds = { warn = 0.23, bad = 0.61 } },
			{ title = "Legacy context", value = 1 },
			{ title = "OMP integration", value = 0.46, thresholds = { warn = 0.1, bad = 0.45 } },
		} do
			table.insert(built, {
				pane = 9300 + i, state = "idle", from = "working", age = 60 + i,
				title = example.title, project = "raven-kit", model = "Opus 5.5", session = 1,
				text = if example.thresholds ~= nil then string.format("Fixture: warning at %d%%, error at %d%%.", example.thresholds.warn * 100, example.thresholds.bad * 100)
					else "Fixture: missing omp thresholds stay neutral at 100%.",
				context = example.value, context_thresholds = example.thresholds,
				feed = true, nocache = true, version = LATEST,
			})
		end
	elseif name == "focus" then
		built = require("./focus/cases").specs()
	elseif name == "crew-asks" then
		built = baseline()
		for _, spec in built do
			if spec.pane == 9006 then spec.state, spec.age, spec.from, spec.alert, spec.result = "working", 599, nil, false, nil end
		end
	elseif name == "crew-loose" then
		-- LEAD finished without the work it handed out: its three untagged
		-- workers sit idle and released, and the member list offers Land.
		built = baseline()
		for _, spec in built do
			if spec.pane == 9003 then
				spec.state, spec.from, spec.result, spec.hands, spec.progress = "idle", "working", "done", nil, nil
				spec.reason, spec.text = { kind = "done", source = "rules" }, "Done. I edited files only."
			elseif spec.pane == 9004 or spec.pane == 9006 or spec.pane == 9007 then
				spec.state, spec.title, spec.spawned_by, spec.ask = "idle", "omp", 9003, nil
			end
		end
	elseif name == "crew-states" then
		-- Released workers: the user's keystone crew of 2026-12-12. PERMS
		-- finished and merged; PORT and PROOF reported to it (PROOF's worktree
		-- was removed after the merge, so its folder is gone and its project
		-- falls back to the folder's name); NOTES never sent PERMS a report.
		-- SWEEP's lead closed while it worked. Two cards of their own around
		-- them.
		built = {
			{
				pane = 9601, state = "idle", from = "working", alert = true, result = "done", age = 240,
				title = "\u{f000b} PERMS: Build grants for owner identity sessions", project = "keystone",
				model = "Opus 5.5", session = 1, version = LATEST, context = 0.37,
				cache = { age = 900, ttl = 3600 },
				reason = { kind = "done", source = "rules" },
				text = "The browser task is finished and merged. `main` now has all of today's fixes, and it is pushed.\n\nThe grants work is ready for the vault on the server.",
			},
			{
				pane = 9602, state = "idle", from = "working", age = 2400, turn_age = 5400, spawned_by = 9601, report_to = 9601,
				title = "\u{f17c} PORT: Port keystone to edge Linux node", project = "keystone",
				model = "Sonnet 5.5", session = 1, version = LATEST, nocache = true,
				text = "The node runs the image with the browser fixes. I reported the deploy to PERMS.",
				prediction = "Check the deployment again.",
			},
			{
				pane = 9603, state = "idle", from = "working", age = 3000, turn_age = 6000, spawned_by = 9601, report_to = 9601, cwd_gone = true,
				title = "🔑 PROOF: Prove grants files, renewal and ledger", project = "keystone-grants-proof",
				model = "Sonnet 5.5", session = 1, version = LATEST, nocache = true,
				text = "The grants files, renewal and ledger checks pass. PERMS merged the branch.",
			},
			{
				pane = 9604, state = "idle", age = 7200, spawned_by = 9601,
				title = "NOTES: Draft the grants docs", project = "keystone",
				model = "Sonnet 5.5", session = 1, version = LATEST, nocache = true,
				text = "I read the grants module and waited for the final names.",
			},
			{
				pane = 9605, state = "idle", age = 9000, spawned_by = 9699,
				title = "SWEEP: Remove the old session files", project = "keystone",
				model = "Sonnet 5.5", session = 1, version = LATEST, nocache = true,
				text = "I listed 14 old session files. Nothing is removed yet.",
			},
			idle_agent(9606, "SRVLS: Find serverless omp-phone version", "pixel-forge", 1800, "Two hosts can run it without a server of our own."),
			idle_agent(9607, "STALL: Diagnose papio Downloads access", "ledger-app", 3600, "The Downloads folder needs Full Disk Access for the daemon."),
		}
	elseif name == "cancelled" then
		-- You cancelled two agents' questions (lib/v_cancelled.luau): omp
		-- ended each turn at its question, and each card stays in Needs you
		-- (a wait that ends in idle is a finished turn). MAIL said why it
		-- asks; DEPS put all of it in its form, as most asks do.
		built = baseline()
		for _, spec in built do
			if spec.pane == 9013 then
				spec.title, spec.age, spec.from, spec.model, spec.version = "MAIL: Check the mail rules", 600, "waiting_input", "Opus 5.5", LATEST
				spec.cache = { age = 600, ttl = 3600 }
				spec.text = "Two rules match mail from billing@northwind.example, so each invoice lands in two folders. The fix needs one decision from you."
			elseif spec.pane == 9011 then
				spec.title, spec.age, spec.from, spec.model, spec.version = "DEPS: Update the deps", 120, "waiting_input", "Opus 5.5", LATEST
				spec.cache = { age = 120, ttl = 3600 }
				spec.text = nil
			end
		end
	elseif name == "crew-projects" then
		-- LEAD's workers run from three projects, so each tab shows its project's mark. W1
		-- checks the notes in ledger-app (a logo), W3 runs the tests in
		-- atlas-docs (an initial); LEAD and W2 stay in release.
		built = baseline()
		for _, spec in built do
			if spec.pane == 9004 then spec.project = "ledger-app" end
			if spec.pane == 9007 then spec.project = "atlas-docs" end
		end
	elseif name == "crew-many" then
		-- LEAD's crew grows to nine: a fork of the lead with its title, two
		-- untitled `omp`s, a second W1 and two titles that start the same.
		-- The tab row scrolls on a phone, and each name stays distinct.
		built = baseline()
		local extra = {
			idle_agent(9501, "LEAD: Ship the release", "release", 300, "I forked to try the other tag order."),
			idle_agent(9502, "omp", "release", 280, "Ready."),
			idle_agent(9503, "omp", "release", 260, "Ready."),
			idle_agent(9504, "W1: Check the release tags", "release", 240, "The tags match."),
			idle_agent(9505, "Fix the changelog links", "release", 220, "The links resolve."),
			idle_agent(9506, "Fix the changelog dates", "release", 200, "The dates are in order."),
		}
		for _, spec in extra do
			spec.spawned_by = 9003
			table.insert(built, spec)
		end
	elseif name == "tiers" then
		built = baseline()
		for _, spec in built do
			if spec.pane == 9011 then spec.cache = { age = 600, ttl = 3600 } end
			if spec.pane == 9012 then spec.cache = { age = 2400, ttl = 3600 } end
		end
	elseif name == "code" then
		built = baseline()
		local head = built[1]
		head.title = "LEDGER: Check the export format"
		head.text = "The staging export keeps four decimal places. Compare the old and new formats:\n\n```text\n./compare-exports 12.3456\n```"
		head.prediction, head.reason, head.progress = nil, nil, nil
	elseif name == "calm" then
		built = calm()
	elseif name == "busy3" or name == "background" then
		built = busy3()
	elseif name == "landing" then
		built = landing()
	elseif name == "form" then
		built = form()
	elseif name == "lean" or name == "pair" then
		built = lean(name == "lean")
	elseif name == "quiet" then
		built = quiet()
	elseif name == "busy6" then
		built = busy6()
	elseif name == "palette" then
		built = palette()
	elseif name == "reminder" then
		built = reminder()
	elseif name == "stale" or name == "cold-rule" then
		built = stale()
	elseif name == "undrawn" then
		built = undrawn()
	elseif name == "perf" then
		built = perf()
	elseif name == "actions" then
		built = actions()
	elseif name == "askshape" then
		built = askshape()
	elseif name == "idle-compact" or name == "idle-lapse" then
		built = idle_compact()
	elseif name == "idle-compact-done" then
		built = idle_compact_done()
	elseif name == "askdrawer" then
		built = askdrawer()
	elseif name == "askposts" then
		built = askposts()
	elseif name == "interrupted" then
		built = interrupted()
	elseif name == "cutoff" then
		built = cutoff()
	elseif name == "midturn" then
		built = midturn()
	elseif name == "deck" then
		built = deck()
	elseif name == "showcase" then
		built = showcase()
	else
		built = baseline()
	end
	memo[name] = built
	return built
end

-- Views -------------------------------------------------------------------------

-- A spec as it stands now: what the verbs changed laid over its static state.
type View = {
	spec: Spec,
	state: string,
	since: number,
	from: string?,
	result: string?,
	restarted: boolean,
	turn: boolean,
	version: string?,
	dismissed: boolean,
	auto_dismissed: boolean,
	woke: boolean,
	snoozed: boolean,
	snooze_alert: string?,
	seen: boolean,
	read: boolean,
	session: number?,
	started: boolean,
}

local function basename(path: string): string
	return string.match(path, "([^/]+)/*$") or ""
end

local function views(now: number): { View }
	local t0 = epoch(now)
	local m = mutations()
	local out: { View } = {}
	local function add(spec: Spec)
		local key = tostring(spec.pane)
		local view: View = {
			spec = spec,
			state = spec.state,
			since = t0 - spec.age,
			from = spec.from,
			result = spec.result,
			restarted = false,
			turn = false,
			version = spec.version,
			dismissed = spec.dismissed == true or m.dismissed[key] == true,
			auto_dismissed = spec.dismissed ~= true and m.dismissed[key] == true and m.auto[key] == true,
			woke = m.woke[key] == true,
			snoozed = spec.dismissed ~= true and m.dismissed[key] == true and m.snoozed[key] == true,
			snooze_alert = if spec.dismissed ~= true and m.dismissed[key] == true and m.snoozed[key] == true then m.alerts[key] else nil,
			seen = m.seen[key] == true,
			read = m.read[key] == true,
			session = m.sessions[key] or spec.session,
			started = false,
		}
		local over = m.states[key]
		if over ~= nil then
			view.state = over.state
			view.since = over.at
			view.from = over.from
			view.result = over.result
		end
		-- The `landing` scenario: a turn that ends on the scenario's clock. A
		-- verb's change (a reply, a stop) or a restart takes over.
		local finish = spec.finish_after
		if finish ~= nil and over == nil and m.restarted[key] == nil then
			if now - t0 < finish then
				view.state, view.from, view.result = "working", nil, nil
			else
				view.since = t0 + finish
			end
		end
		local again = m.restarted[key]
		if again ~= nil then
			view.version = LATEST
			view.restarted = true
			view.since = again.at
			view.turn = again.turn
		end
		table.insert(out, view)
	end
	for _, spec in specs_of(fixture.scenario()) do
		add(spec)
	end
	for _, started in m.started do
		-- omp at its idle prompt until `ask` gives it its first message (`start`
		-- asks at once), then working on it; a resumed session is idle under its
		-- own title. Each is listed LISTED_AFTER_S after its start.
		local bare = started.prompt == ""
		if now - started.at >= LISTED_AFTER_S then
			add({
				pane = started.pane,
				state = if bare then "idle" else "working",
				title = started.title or (if bare then "omp" else simul.clip(started.prompt, C.LIMIT.title)),
				project = basename(started.cwd),
				age = t0 - started.at,
				model = if started.options ~= nil and started.options.model ~= nil then StartOptions.short_name(started.options.model) else "Opus 5.5",
				version = LATEST,
				text = nil,
			})
			out[#out].started = true
		end
	end
	return out
end

local function find(pane: number, now: number): View?
	for _, view in views(now) do
		if view.spec.pane == pane then
			return view
		end
	end
	return nil
end

-- The path of an agent's session file: the perf scenario's feeder files, else
-- a path nothing opens.
local function file_of(pane: number): string
	local dir = tern.getenv("SIMUL_FIXTURE_DIR") or DEFAULT_DIR
	return dir .. "/agent-" .. tostring(pane) .. ".jsonl"
end

-- The stand-in session file, so the card finds the side questions (btw)
-- written beside it.
function fixture.session(pane: number): string
	return file_of(pane)
end

function fixture.cold_session(pane: number): string
	return "fixture-" .. tostring(pane)
end

function fixture.cold_feeds(now: number): { any }
	local out = {}
	for _, view in views(now) do
		local pane = view.spec.pane
		local key = if pane == 9215 then "openai-codex/gpt-6.1-terra" elseif pane == 9216 then "commandcode/gpt-6.1-terra" else "anthropic/claude-opus-5-5"
		local changed = mutations().cold[tostring(pane)]
		key = if changed ~= nil and changed.model ~= nil then changed.model else key
		local provider, model = string.match(key, "^([^/]+)/(.+)$")
		table.insert(out, { model = key, usage = { provider = provider, model = model } })
	end
	return out
end

-- The `idle-lapse` scenario's card (prototype/lapse.luau): its cache left
-- now, or nil for every other card and scenario.
local function lapse_left(spec: Spec): number?
	if spec.pane ~= Lapse.PANE or fixture.scenario() ~= "idle-lapse" then return nil end
	local now = os.time()
	return Lapse.left(now - epoch(now))
end

function fixture.cold_compaction(pane: number): any
	local view = find(pane, os.time())
	if view == nil then return nil end
	-- The `idle-lapse` card: omp compacts it once its cache reaches Lapse.AT.
	local left = lapse_left(view.spec)
	if not view.spec.idle_summary and (left == nil or left > Lapse.AT) then return nil end
	local changed = mutations().cold[tostring(pane)] or {}
	if changed.mode == "full" then return nil end
	local snap = changed.mode == "snapcompact"
	local lapse_at = if left ~= nil then epoch(os.time()) + Lapse.compacted() else nil
	-- The summary's time on the card's cache clock (its deadline less
	-- Lapse.AT), where the line's mark stands: that clock runs fast in the
	-- lapse, and at the real pace while the moment plays (prototype/lapse.luau).
	local clock_at = if left ~= nil then os.time() + left - Lapse.AT else nil
	return { id = (if snap then "snap-" else "idle-summary-") .. tostring(pane) .. (if lapse_at ~= nil then "-" .. tostring(math.floor(lapse_at)) else ""),
		method = if snap then "snapcompact" else "remote",
		reason = if snap then "manual" else "idle", at = changed.at or clock_at or epoch(os.time()) - (view.spec.summary_age or 4200),
		before = if left ~= nil then math.floor((view.spec.context or 0.42) * 1e6) else 369000, after = if snap then 184500 else 37000,
		-- As omp writes them (markdown, up to 160 characters; the current task last).
		goals = { "**Done earlier in the session:** added a search index for the sample catalog.", "**Current task.** Load previews for the current page only. Keep results and paging unchanged." },
		cover = 0.22, user_since = if changed.turned then 1 else 0, undo = if changed.turned then "none" else "ok" }
end

local function cache_of(view: View, t0: number): cache.Facts?
	local spec = view.spec
	local c = spec.cache
	-- The `idle-lapse` card's clock, and omp's compaction once it reaches
	-- Lapse.AT; a restore's send read the full context, so its hour starts
	-- again then.
	local left = lapse_left(spec)
	if left ~= nil and view.state == "idle" then
		local changed = mutations().cold[tostring(spec.pane)]
		if changed ~= nil and changed.mode ~= nil and changed.at ~= nil then
			return { last = changed.at, ttl = Lapse.TTL, source = "measured" }
		end
		return { last = os.time() - (Lapse.TTL - left), ttl = Lapse.TTL, reset = if left <= Lapse.AT then "compaction" else nil, source = "measured" }
	end
	-- The `landing` scenario: the clock of a turn that ended on the scenario's
	-- clock starts when it ended (a working agent keeps renewing it).
	if spec.finish_after ~= nil and c ~= nil then
		return { last = if view.state == "working" then t0 - 20 else view.since, ttl = c.ttl, source = "measured" }
	end
	if c == nil then
		if spec.nocache == true or (view.state ~= "idle" and view.state ~= "working" and view.state ~= "waiting_input") then
			return nil
		end
		-- An idle agent's clock began when its turn ended; a working agent keeps
		-- renewing it.
		return { last = if view.state == "working" then t0 - 20 else view.since, ttl = 3600, source = "measured" }
	end
	return { last = t0 - c.age, ttl = c.ttl, reset = c.reset, source = "measured" }
end

local rewound_to: (pane: number) -> any

local function agent_of(view: View, t0: number): simul.Agent
	local spec = view.spec
	local back = rewound_to(spec.pane)
	local cwd = if spec.project == "" then "" else project_dir(spec.project)
	local live = view.state == "idle" or view.state == "working" or view.state == "waiting_input"
	local launch: simul.Launch? = nil
	if live and not spec.nolaunch then
		local built: simul.Launch = {
			pid = (if view.restarted then 141000 else 41000) + spec.pane,
			version = view.version,
			via = "process",
			argv = { "omp" },
			cwd = cwd,
			shell = 40000 + spec.pane,
			shell_cwd = cwd,
			file = file_of(spec.pane),
		}
		launch = built
	end
	local same = view.state == spec.state
	local hands: { C.Hand } = {}
	for _, hand in if same then spec.hands or {} else {} do
		table.insert(hands, hand_of(hand, t0))
	end
	local alert = spec.alert == true and same and view.from == spec.from and not view.seen
	-- Tern lists an agent it no longer draws with no model, no context meter and
	-- no guess at the next message; a restart draws it again.
	local lost = spec.undrawn == true and not view.restarted
	local cut = if same then spec.cut_off else nil
	local cold = mutations().cold[tostring(spec.pane)]
	local context = if cold ~= nil and cold.tokens ~= nil then cold.tokens / 1e6 else spec.context
	-- The `idle-lapse` card's context meter drops to the summary when omp
	-- compacts it.
	local lapse = lapse_left(spec)
	if lapse ~= nil and lapse <= Lapse.AT and (cold == nil or cold.tokens == nil) and view.state == "idle" then context = 0.037 end
	return {
		pane = spec.pane,
		state = view.state,
		name = spec.title,
		project = spec.project,
		cwd = cwd,
		model = if lost then nil else spec.model,
		session = view.session,
		since = view.since,
		from = view.from,
		looked = spec.looked,
		read = if view.read then true else nil,
		-- A finished turn's working spell began five minutes before it ended.
		from_at = if view.from == "working" then view.since - 300 else nil,
		dismissed = view.dismissed,
		auto_dismissed = if view.auto_dismissed then true else nil,
		woke = if view.woke then true else nil,
		snoozed = if view.snoozed then true else nil,
		snooze_alert = view.snooze_alert,
		restarted = if view.restarted then true else nil,
		turn = if view.restarted then view.turn else nil,
		last_message = if spec.pane == 9001 and fixture.scenario() == "huge" then string.sub(huge_message(), 1, 4000) elseif back ~= nil then back.text else spec.text,
		focused = false,
		alert = alert,
		-- omp writes the window as "1M" for a 1M-token model and "200k" for one of 200k.
		context = if context ~= nil and not lost then { value = context, total = if spec.model == "Sonnet 5.5" then "200k" else "1M" } else nil,
		-- omp offers no guess while it works.
		prediction = if view.state == "idle" and not lost and fixture.rewound[tostring(spec.pane)] == nil then spec.prediction else nil,
		guesses = if view.state == "idle" and not lost and fixture.rewound[tostring(spec.pane)] == nil then spec.guesses else nil,
		rewound = fixture.rewound[tostring(spec.pane)],
		rewound_card = fixture.rewound_card[tostring(spec.pane)],
		program = "omp",
		cache = cache_of(view, t0),
		launch = launch,
		latest = if live and not spec.nolaunch then LATEST else nil,
		parked = if view.state == "parked" then true else nil,
		result = view.result,
		hands = hands,
		turn_started = if back ~= nil then back.started elseif same then t0 - (spec.turn_age or spec.age) else view.since,
		reason_kind = if same and spec.reason then spec.reason.kind else nil,
		request_dismissed = fixture.requests[tostring(spec.pane) .. ":request_dismissed"],
		request_read = fixture.requests[tostring(spec.pane) .. ":request_read"],
		prompt_from = spec.prompt_from,
		undrawn = if lost then true else nil,
		sleep = if cut ~= nil then "asleep" else nil,
		cut_off = if cut ~= nil then { at = t0 - spec.age, turn = cut.turn, subs = cut.subs } else nil,
	}
end

-- The scenario's agents with every field the window would fill. The verbs'
-- changes show: a stopped agent is exited, an interrupted one idle, a started
-- one is added.
function fixture.agents(now: number): { simul.Agent }
	local out: { simul.Agent } = {}
	if not fixture.enabled then
		return out
	end
	local t0 = epoch(now)
	for _, view in views(now) do
		local agent = agent_of(view, t0)
		if fixture.scenario() == "focus" then
			local delay = tonumber(tern.getenv("SIMUL_FOCUS_LATE_S") or "")
			require("./focus/cases").adjust(view.spec, agent, t0, now, if delay ~= nil then math.max(0, delay) else nil)
		end
		table.insert(out, agent)
	end
	return out
end

-- The `background` scenario's agents in the sessions of a closed window (key
-- "2", whose pane ids a fresh daemon starts at 2^32 + 2): Tern keeps them
-- running, and only the host half's look (`tern inspect --window 2`) sees them.
-- `needs`: a turn ended after the host half first saw it (lib/background.luau).
type BackgroundSpec = { pane: number, title: string, project: string, working: boolean, age: number, needs: boolean? }
local BACKGROUND: { BackgroundSpec } = {
	{ pane = 4294967298, title = "\u{f0237} PILOT: Rotate the signing keys", project = "pilot", working = true, age = 420 },
	{ pane = 4294967302, title = "\u{eafe} LEDGER: Rebuild the search index", project = "ledger-app", working = false, age = 2400 },
	{ pane = 4294967304, title = "\u{f0453} PAPYRUS: Approve the changelog", project = "papyrus", working = false, age = 300, needs = true },
}

local function background_file(spec: BackgroundSpec): string
	return "/work/" .. spec.project .. "/.omp/sessions/" .. tostring(spec.pane) .. ".jsonl"
end

-- The stand-in for the host half's look, in the shape it stores
-- (`background` in `tern.kv`): the scenario's background agents that no verb
-- brought here or closed.
function fixture.background(now: number): any
	local panes: { [string]: any } = {}
	if fixture.enabled and (fixture.scenario() == "background" or fixture.scenario() == "focus") then
		local t0 = epoch(now)
		local gone = mutations().gone
		-- A row marked done (roster `bg-done`) needs you no more.
		local ok_done, done = pcall(tern.kv.get, "background_done")
		local marked: { [string]: any } = if ok_done and type(done) == "table" then done else {}
		local specs = if fixture.scenario() == "focus" then require("./focus/cases").background() else BACKGROUND
		for _, spec in specs do
			local key = tostring(spec.pane)
			if not gone[key] then
				panes[key] = {
					window = "2",
					title = spec.title,
					cwd = if fixture.scenario() == "focus" then project_dir(spec.project) else "/work/" .. spec.project,
					file = background_file(spec),
					working = spec.working,
					since = t0 - spec.age,
					needs = spec.needs == true and marked[key] == nil,
				}
			end
		end
	end
	return { at = now, panes = panes }
end

-- The transcript's dialog of an agent: its own, else its ask's first question
-- and options, as the host takes them from the ask call.
local function asked(spec: Spec): C.Dialog?
	if spec.dialog ~= nil then
		return spec.dialog
	end
	if spec.ask ~= nil then
		local first = spec.ask[1]
		if first == nil then
			return nil
		end
		return { question = first.question, options = table.clone(first.options) }
	end
	if spec.form_html == nil then
		return nil
	end
	local form = Form.parse(spec.form_html)
	if form == nil then
		return nil
	end
	for _, field in form.fields do
		local question = if field.question ~= "" then field.question else field.label
		if question ~= "" then
			local options: { string } = {}
			for _, option in field.options do
				if #options >= C.LIMIT.options then
					break
				end
				table.insert(options, option.label)
			end
			return { question = simul.clip(question, C.LIMIT.question), options = options }
		end
	end
	return nil
end

-- Three warm cards of `idle-compact` show what the context line says of a
-- session (ModelRole.identity): an omp started with `--model` on opus,
-- `default` on auto, slow after Shift+Tab. A role switch or Shift+Tab from
-- the card's menu moves them too (verbs.keys).
local COMPACT_OWN: { [number]: { model: string, role: string, effort: string, configured: string, overrides: { [string]: string }? } } = {
	[9231] = { model = "anthropic/claude-opus-5-5", role = "default", effort = "xhigh", configured = "auto", overrides = { default = "anthropic/claude-opus-5-5" } },
	[9232] = { model = "anthropic/claude-sonnet-5-5", role = "default", effort = "high", configured = "auto" },
	[9233] = { model = "anthropic/claude-opus-5-5", role = "slow", effort = "off", configured = "off" },
}

-- The transcript facts that match `fixture.agents`. In the perf scenario the
-- host's extractor reads the session files, so the window should take
-- `progress` and `tool` from kv `turns_v2` for those panes and the rest from
-- here: the classifier never runs in the fixture.
function fixture.turns(now: number): C.Turns
	local out: C.Turns = { schema = C.SCHEMA, at = now, panes = {} }
	if not fixture.enabled then
		return out
	end
	local t0 = epoch(now)
	local perf_scenario = fixture.scenario() == "perf"
	-- Who spawned whom: the first agent to hand work to another is its parent
	-- (never one of its own children, so a reply does not make a ring).
	local parents: { [number]: number } = {}
	for _, view in views(now) do
		if view.spec.spawned_by ~= nil then parents[view.spec.pane] = view.spec.spawned_by end
		for _, hand in view.spec.hands or {} do
			if parents[hand.to] == nil and parents[view.spec.pane] ~= hand.to and hand.to ~= view.spec.pane then
				parents[hand.to] = view.spec.pane
			end
		end
	end
	for _, view in views(now) do
		local spec = view.spec
		local same = view.state == spec.state
		local facts: C.TurnFacts = { at = now }
		facts.turn_started = if same then t0 - (spec.turn_age or spec.age) else view.since
		if same then
			facts.progress = if perf_scenario and view.state == "working" then nil else spec.progress
			facts.tool = if perf_scenario and view.state == "working" then nil else spec.tool
			-- The step facts of its stream script, as the host reads them (lib/steps.luau).
			if view.state == "working" and not perf_scenario then
				local stream = fixture.stream(spec.pane)
				facts.step = if spec.waits ~= nil then { since = t0 - 90, waits = spec.waits }
					elseif stream ~= nil then require("../lib/steps").facts(stream.items) else nil
			end
		end
		if view.state == "idle" and (spec.text ~= nil or spec.turn_text ~= nil) and view.from == "working" then
			facts.turn = "turn-" .. tostring(spec.pane)
			facts.turn_at = view.since
			facts.text = spec.turn_text or spec.text
			facts.stop = spec.stop
			facts.error = spec.error
		end
		local open = spec.midturn
		if same and view.state == "working" and open ~= nil then
			local requests: { C.Request }? = if open.source == "classifier"
				then { { quote = open.need, kind = "use", need = open.short, required = true, only_user = true } } else nil
			facts.midturn = { kind = "midturn", source = open.source, need = open.need, requests = requests, at = t0 - open.ago }
		end
		if same then
			facts.reason = spec.reason
			-- With the classifier off (the real setting), the host gives a
			-- finished turn the phrase rules' reason (lib/reasons.luau); a
			-- signal (a blocked to-do) stays. Scenario `actions` only.
			if fixture.scenario() == "actions" and facts.text ~= nil and spec.reason ~= nil and spec.reason.source == "classifier" then
				local ok, raw = pcall(tern.kv.get, "settings")
				if ok and type(raw) == "table" and raw.classify_model == "off" then
					facts.reason = require("../lib/reasons").rules({ { text = facts.text } }, { open_todos = 0, blocked = {} })
				end
			end
			if spec.reason ~= nil and spec.reason.earlier ~= nil and spec.earlier_ago ~= nil then
				local reason = table.clone(spec.reason)
				reason.earlier = { at = t0 - spec.earlier_ago, requests = spec.reason.earlier.requests }
				facts.reason = reason
			end
			local hands: { C.Hand } = {}
			for _, hand in spec.hands or {} do table.insert(hands, hand_of(hand, t0)) end
			-- The lead's request began its last turn, and its report to the
			-- lead was delivered.
			if spec.report_to ~= nil then
				local lead = by_pane(specs_of(fixture.scenario()))[spec.report_to]
				facts.prompt_env = { id = "fx-req-" .. tostring(spec.pane), from_pane = spec.report_to,
					from_title = if lead ~= nil then lead.title else "", expects_reply = true }
				table.insert(hands, { to = spec.report_to, at = t0 - spec.age, id = "fx-rep-" .. tostring(spec.pane),
					reply_to = "fx-req-" .. tostring(spec.pane), delivered = true })
			end
			facts.handoffs = hands
		end
		facts.prompt_from = spec.prompt_from
		-- Every fixture agent has an omp session; an agent another one handed
		-- work to was spawned by it and reports to it (the crews of the lanes).
		facts.omp_session = fixture.cold_session(spec.pane)
		local parent = parents[spec.pane]
		facts.lineage = if parent ~= nil then { parent_session = "fixture-" .. tostring(parent), parent_pane = parent,
			reports_to = "parent", spawn_id = "fixture" .. tostring(spec.pane), at = t0 - 86400 } else nil
		if view.state == "waiting_input" then
			facts.dialog = asked(spec)
		end
		if spec.sphere_policy ~= nil then facts.feed = { updated_at = now, sphere_policy = spec.sphere_policy } end
		if (spec.pane >= 9214 and spec.pane <= 9217) or spec.feed == true then
			local changed = mutations().cold[tostring(spec.pane)] or {}
			local own = COMPACT_OWN[spec.pane]
			local key = changed.model or (if own ~= nil then own.model elseif spec.pane == 9215 then "openai-codex/gpt-6.1-terra" elseif spec.pane == 9216 then "commandcode/gpt-6.1-terra" else "anthropic/claude-opus-5-5")
			local provider, model = string.match(key, "^([^/]+)/(.+)$")
			-- The `idle-lapse` card's context drops to the summary when omp
			-- compacts it, and a restore names that summary.
			local compaction = fixture.cold_compaction(spec.pane)
			local lapse = lapse_left(spec)
			local tokens = changed.tokens or (if lapse ~= nil and compaction ~= nil then compaction.after else (spec.context or 0) * 1e6)
			facts.feed = { updated_at = now, session_id = facts.omp_session, session_file = file_of(spec.pane),
				state = view.state, compacting = false, compaction = compaction,
				model = key, model_role = changed.role or (if own ~= nil then own.role elseif spec.pane == 9214 then "slow" elseif spec.pane == 9215 then "smol" elseif spec.pane == 9216 then "temporary" else nil),
				-- What each session's thinking runs at and is set to, and its own
				-- role selectors (FEED.md): 9217 started with `--model` on opus.
				-- A role switch here sets a role's own level (verbs.keys).
				effort = changed.effort or (if own ~= nil then own.effort elseif spec.pane == 9214 then "max" else "high"),
				effort_configured = changed.configured or (if own ~= nil then own.configured elseif spec.pane == 9214 then "max" elseif spec.pane == 9216 then "high" else "auto"),
				role_overrides = if own ~= nil and own.overrides ~= nil then own.overrides elseif spec.pane == 9217 then { default = "anthropic/claude-opus-5-5" } else {},
				usage = { provider = provider, model = model }, context = { tokens = tokens, window = 1e6, percent = tokens / 10000, thresholds = spec.context_thresholds }, idle_compaction = omp_idle(key),
				-- omp's roles, role cycle and keys (FEED.md §4.9), as the window takes them.
				roles = fixture.model_roles, cycle = fixture.model_cycle, keys = require("../lib/omp_keys").parse(fixture.omp_keybindings), bound_at = now - 86400,
				-- `/simul-uncompact` reports its outcome (omp/FEED.md `restore`).
				restore = if changed.mode ~= nil and changed.at ~= nil and (spec.idle_summary or lapse ~= nil)
					then { from = if lapse ~= nil then changed.from or ("idle-summary-" .. tostring(spec.pane)) else "idle-summary-" .. tostring(spec.pane), outcome = "done", at = changed.at } else nil }
		end
		out.panes[tostring(spec.pane)] = facts
	end
	return out
end

-- Reads -------------------------------------------------------------------------

local function spec_of(pane: number): Spec?
	for _, spec in specs_of(fixture.scenario()) do
		if spec.pane == pane then
			return spec
		end
	end
	return nil
end

-- The agents whose folder the scenario removed
-- (window.luau passes it to WModel.build as `gone`).
function fixture.cwd_gone(pane: number, _cwd: string): boolean
	local spec = spec_of(pane)
	return spec ~= nil and spec.cwd_gone == true
end

-- For WModel.build: the omps without Simul's extension (`no-extension`).
function fixture.bare(agent: any): boolean
	return string.sub(fixture.scenario(), 1, 12) == "no-extension"
		and (agent.pane == 9005 or agent.pane == 9011 or agent.pane == 9012) and mutations().restarted[tostring(agent.pane)] == nil
end

function fixture.no_extension(): boolean
	return fixture.scenario() == "no-extension-yet"
end

-- The phases the fixture's to-dos fall in, three to-dos each.
local PHASES = { "Investigate", "Fix", "Verify", "Ship" }

-- What `Transcript.tasks` gives: the whole to-do list of an agent that has
-- progress, `total` tasks with the first `done` completed.
function fixture.tasks(pane: number): { C.Task }?
	local spec = spec_of(pane)
	local progress = if spec ~= nil then spec.progress else nil
	if not fixture.enabled or spec == nil or progress == nil then
		return nil
	end
	local tasks: { C.Task } = {}
	local at_limits = fixture.scenario() == "perf"
	for i = 1, math.min(progress.total, C.LIMIT.todo_items) do
		local text = TASKS[(i - 1) % #TASKS + 1]
		if i > #TASKS then
			text ..= " (part " .. tostring((i - 1) // #TASKS + 1) .. ")"
		end
		if i == progress.done + 1 and progress.current ~= nil and spec.blocked == nil then
			text = progress.current
		end
		if at_limits then
			text = pad(text, C.LIMIT.todo_text)
		end
		local status = "pending"
		if i <= progress.done then
			status = "completed"
		elseif i == spec.blocked then
			status = "blocked"
		elseif i == progress.done + 1 and spec.state == "working" then
			status = "in_progress"
		end
		table.insert(tasks, { text = text, status = status, phase = PHASES[math.min((i - 1) // 3 + 1, #PHASES)] })
	end
	return tasks
end

-- What a working fixture agent said last in its turn.
function fixture.say(pane: number): string?
	local spec = spec_of(pane)
	if not fixture.enabled or spec == nil or spec.state ~= "working" then
		return nil
	end
	return "The thumbnail reader looks up images by file name. I will include the folder so it can tell duplicate names apart."
end

-- Short tool trails for current working and finished turns; parked have none.
function fixture.tools(pane: number): { C.Tool }?
	local spec = spec_of(pane)
	if not fixture.enabled or spec == nil or (spec.state ~= "working" and spec.state ~= "idle" and spec.state ~= "waiting_input") then
		return nil
	end
	if spec.state ~= "working" then
		return {
			{ name = "read", target = "/work/ledger-app/src/totals.ts", full = "/work/ledger-app/src/totals.ts:40-120" },
			{ name = "grep", target = "roundCents", full = "roundCents" },
			{ name = "bash", target = "npm test -- totals", full = "npm test -- totals", failed = true },
			{ name = "edit", target = "/work/ledger-app/src/totals.ts", full = "[src/totals.ts#3F2A]\nPUT 88.=91:\n+  return Math.round(cents)" },
			{ name = "bash", target = "npm test -- totals", full = "npm test -- totals" },
		}
	end
	return {
		{ name = "read", target = "/work/ledger-app/src/totals.ts", full = "/work/ledger-app/src/totals.ts:40-120" },
		{ name = "search", target = "roundCents", full = "roundCents" },
		{ name = "edit", target = "/work/ledger-app/src/totals.ts", full = "[src/totals.ts#3F2A]\nPUT 88.=91:\n+  return Math.round(cents)" },
		{ name = "bash", target = "cd /work/ledger-app && npm test -- totals", full = "cd /work/ledger-app && npm test -- totals 2>&1 | tail -20", failed = true },
		{ name = "bash", target = "cd ~/@dev/courier-kit && grep -n -E \"load_config|save_config\" gallery.py | head -8", full = "cd ~/@dev/courier-kit && grep -n -E \"load_config|save_config\" gallery.py | head -8; cd ~/@dev/courier-kit && sed -n 1,40p gallery.py", running = true },
	}
end

-- Static copies of the approved stream scripts; the last call remains running.
type ScriptItem = C.StreamItem & { secs: number? }
local function stream_call(name: string, target: string, secs: number, out: string, failed: boolean?, full: string?): ScriptItem
	return { k = "call", name = name, target = target, full = full or target, out = out, failed = failed, secs = secs }
end
local function stream_think(title: string, text: string): ScriptItem
	return { k = "think", title = title, text = text }
end
local function stream_say(text: string): ScriptItem
	return { k = "text", text = text }
end

local RELEASE_PROMPT = "Prepare the release. Give W1 the release notes, W2 the package check, and W3 the tests. Collect their replies before writing the final report."
local RELEASE: { ScriptItem } = {
	stream_think("Divide the release checks", "The notes, package, and tests can run independently. I will collect all three results before the report."),
	stream_call("read", "/work/release/README.md", 1, "Release checks: notes, package integrity, and tests."),
	stream_call("bash", "tern send 9004 text '[LEAD session] Check the release notes'; tern send 9006 text '[LEAD session] Check the package'; tern send 9007 text '[LEAD session] Run the release tests'", 1, "Sent to W1, W2, and W3."),
	stream_say("I handed the checks to W1, W2, and W3 and await their results."),
	stream_think("Collect the results", "W1 is collecting the release notes. W2 has a package result to collect. W3 needs a decision on two intermittent failures."),
	stream_call("read", "/work/release/CHANGELOG.md", 2, "Release notes ready for the final checks."),
}
local REDESIGN_PROMPT = "Redesign the roster lanes: the lane headers should carry the control-room facts, and the cards should breathe on the phone."
local REDESIGN: { ScriptItem } = {
	stream_call("read", "/work/raven-kit/lanes.css", 1, ".lane { display: flex; }\n.lane-head { gap: 8px; }"),
	stream_call("read", "/work/raven-kit/lib/v_lanes.luau", 1, "local Lanes = {}\n…"),
	stream_say("The lane header has room for the counts and the oldest wait. I will add them and tighten the card gaps on the phone."),
	stream_call("edit", "/work/raven-kit/lanes.css", 1, "[lanes.css#A1B2]\nPUT 12.=14:\n+  gap: 6px;"),
	stream_think("At 390 px the cards need 6 px gaps, not 10, or the third card falls below the fold.", "**At 390 px the cards need 6 px gaps, not 10, or the third card falls below the fold.**\n\nThe lane header grows by one line with the counts, so the gap is the only room left. The Mac keeps 10 px."),
	stream_call("edit", "/work/raven-kit/lanes.css", 1, "[lanes.css#C3D4]\nPUT >40:\n+@media (max-width: 640px) { .lane { gap: 6px; } }"),
	stream_call("bash", "bash tests/run.sh", 24, "ok tests/view_lanes.test.luau (88 checks)\nok tests/route.test.luau (140 checks)"),
}

local function working_view(pane: number): View?
	if not fixture.enabled then return nil end
	for _, view in views(os.time()) do
		if view.spec.pane == pane and view.state == "working" then return view end
	end
	return nil
end

-- A finished or asking agent keeps its last turn's
-- prompt, as Transcript.stream does for a real one (no items: those cards
-- show their message).
local PROTO_PROMPTS: { [number]: string } = {
	[9001] = "The ledger has two readers now: the old CSV one and the new streaming one. Look at both, list the ways to move the exports over, and ask me before you change anything.",
	[9002] = "Cut the 2.4 release: bump the version, check the changelog, build, tag. Ask before you push anything.",
	[9004] = "[LEAD session] Check the release notes and reply with the result.",
	[9006] = "[LEAD session] Check the package and reply with the result.",
	[9007] = "[LEAD session] Run the release tests and reply with the result.",
	[9008] = "[W3 session] The search is checked. Japanese finds nothing: its index is empty.",
}
-- The user's answers to the agent's newest `ask` form in that turn (the
-- bubble shows them in place of the prompt), how long ago, and whether
-- omp's timeout submitted them or the user cancelled the question: a single
-- choice, a multi-select, typed "Other" text, a notes textarea and a field
-- left empty. `after`: in a turn that runs, how many of its items came before.
local PROTO_ANSWERS: { [number]: { answers: { C.Answer }, ago: number, after: number?, timed_out: boolean?, cancelled: boolean? } } = {
	[9001] = { ago = 300, timed_out = true, answers = {
		{ question = "Which reader should the exports use?", answer = "Keep both readers for a week" },
	} },
	[9002] = { ago = 90, answers = {
		{ question = "Push tag v2.4.0 to origin?", answer = "Other: yes, but wait for the CI run on main first" },
		{ question = "Publish to", answer = "npm, GitHub release" },
		{ question = "Release notes", answer = "Lead with the CSV export fix.\nSkip the internal refactors." },
		{ question = "Announce in", answer = "" },
	} },
	[9013] = { ago = 600, cancelled = true, answers = {} },
	[9250] = { ago = 300, answers = {
		{ question = "f2 · Abstract symbol: the shared stem", answer = "No" },
		{ question = "f3 · Own choice: the joined initial", answer = "No" },
	} },
	[9251] = { ago = 12, after = 5, answers = {
		{ question = "How should I handle the missing fonts?", answer = "Install them for my account" },
	} },
}

-- The `cancelled` scenario's asks you cancelled (fixture.cancelled): each
-- form, its turn's prompt, and how long ago you cancelled it (the spec's
-- age: its idle spell began then).
local CANCEL_ASKS: { [number]: { ago: number, prompt: string, html: string } } = {
	[9013] = { ago = 600, prompt = "The mail rules file some mail twice. Find out why and fix it.", html = [[<form>
<fieldset><legend>Which rule should win for billing@northwind.example?</legend>
<label><input type="radio" name="rule" value="invoices" checked> Invoices: file it under Finance/Invoices</label>
<label><input type="radio" name="rule" value="vendors"> Vendors: keep it in the inbox with the Vendor label</label>
<label><input type="radio" name="rule" value="both"> Keep both rules and accept the duplicates</label>
</fieldset>
<fieldset><legend>Old mail</legend>
<label><input type="checkbox" name="refile" value="yes"> Re-file the 214 messages of the last 90 days</label>
</fieldset>
</form>]] },
	[9011] = { ago = 120, prompt = "Update the deps to their newest versions and run the tests.", html = [[<form>
<p>Every dependency is on its newest minor version, and the tests pass. Two have a new major version: <code>vite</code> 7 changes the config format, and <code>zod</code> 4 renames three error helpers that <code>src/forms</code> uses.</p>
<fieldset><legend>What should I do with the two majors?</legend>
<label><input type="radio" name="majors" value="both" checked> Upgrade both now and fix what breaks</label>
<label><input type="radio" name="majors" value="vite"> Upgrade vite only, and leave zod on 3</label>
<label><input type="radio" name="majors" value="none"> Stop here and open an issue for each</label>
</fieldset>
<label>Anything to watch for? <textarea name="notes" placeholder="For example: the CI config pins vite"></textarea></label>
</form>]] },
}
local cancel_forms: { [number]: any } = {}

local function cancel_ask(pane: number): { ago: number, prompt: string, html: string }?
	return if fixture.enabled and fixture.scenario() == "cancelled" then CANCEL_ASKS[pane] else nil
end

-- What `Transcript.cancelled_ask` gives: in the `cancelled` scenario, the ask
-- you cancelled at the end of MAIL's and DEPS's turns.
function fixture.cancelled(pane: number): C.CancelledAsk?
	local ask = cancel_ask(pane)
	local spec = spec_of(pane)
	if ask == nil or spec == nil then
		return nil
	end
	cancel_forms[pane] = cancel_forms[pane] or Form.parse_parts(ask.html)
	return { said = spec.text, form = cancel_forms[pane], at = epoch(os.time()) - ask.ago }
end

local function own_stream(pane: number): C.Stream?
	local view = working_view(pane)
	if view == nil then
		local spec = spec_of(pane)
		if not fixture.enabled or spec == nil or spec.state == "parked" or spec.state == "exited" then return nil end
		local answered = PROTO_ANSWERS[pane]
		local cancelled = cancel_ask(pane)
		if cancelled ~= nil then
			answered = { ago = cancelled.ago, cancelled = true, answers = {} }
		end
		-- What an asking agent did before its question (`script`).
		local items: { C.StreamItem } = {}
		local at = epoch(os.time()) - spec.age - 200
		for i, item in if spec.state == "waiting_input" then spec.script or {} else {} do
			local copy: C.StreamItem = { k = item.k, text = item.text, title = item.title, name = item.name, id = "fixture-" .. i, target = item.target, full = item.full, out = item.out, failed = item.failed }
			if item.k == "call" then copy.started, copy.ended = at, at + (item.secs or 1) end
			at += item.secs or 2
			table.insert(items, copy)
		end
		return { items = items, omitted = 0, whole = true, started = epoch(os.time()) - spec.age - 240,
			prompt = if cancelled ~= nil then cancelled.prompt else spec.prompt or PROTO_PROMPTS[pane] or ("Work on: " .. string.gsub(spec.title, "^[^%w]*", "")),
			answers = if answered ~= nil then answered.answers else nil,
			answers_at = if answered ~= nil then epoch(os.time()) - answered.ago else nil,
			answers_timed_out = if answered ~= nil then answered.timed_out else nil,
			answers_cancelled = if answered ~= nil then answered.cancelled else nil }
	end
	local script = if pane == 9003 then RELEASE elseif pane == 9005 then REDESIGN elseif view.spec.script ~= nil then view.spec.script else {
		stream_say("I will read the project notes and check the current change."),
		stream_call("read", project_dir(view.spec.project) .. "/README.md", 2, "Project notes and test commands."),
		stream_think("Checking the change", "The current change needs a focused test before I continue."),
		if view.spec.waits ~= nil then stream_call("wait", "", 3, "") else stream_call("bash", "npm test", 3, ""),
	}
	local duration = 0
	for _, item in script do duration += item.secs or 2 end
	local at = epoch(os.time()) - duration
	local stream: C.Stream = { items = {}, omitted = 0, whole = true, started = at,
		prompt = if pane == 9003 then RELEASE_PROMPT elseif pane == 9005 then REDESIGN_PROMPT else view.spec.prompt or PROTO_PROMPTS[pane] or "Check the current change and run its tests." }
	for i, item in script do
		local copy: C.StreamItem = { k = item.k, text = item.text, title = item.title, name = item.name,
			id = "fixture-" .. tostring(i), target = item.target, full = item.full, out = item.out, failed = item.failed }
		if item.k == "call" then
			copy.started = at
			copy.ended = if i < #script then at + (item.secs or 1) else nil
			if i == #script then copy.out = nil end
		end
		at += item.secs or 2
		table.insert(stream.items, copy)
	end
	local answered = PROTO_ANSWERS[pane]
	if answered ~= nil and answered.after ~= nil then
		stream.answers, stream.answers_at, stream.answers_after = answered.answers, epoch(os.time()) - answered.ago, answered.after
	end
	return stream
end

-- The conversation before an agent's own turn (prototype/history_turns.luau): what
-- lib/history.luau reads of a real session, all of it at hand.
local Conversation = require("./history_turns")
local function whole(pane: number): any
	local spec = spec_of(pane)
	if not fixture.enabled or spec == nil then return nil end
	local stream = own_stream(pane)
	local live: any = nil
	if stream ~= nil then
		live = { prompt = stream.prompt or "", started = stream.started or 0, answers = stream.answers, answers_at = stream.answers_at,
			text = if spec.state == "idle" then spec.turn_text or spec.text else nil }
	end
	return Conversation.source(fixture.cold_session(pane), spec.title, live, epoch(os.time()))
end
local function cut_of(pane: number): number?
	local cuts = get(K.cuts)
	return if type(cuts) == "table" then cuts[tostring(pane)] else nil
end
local function put_cut(pane: number, cut: number?)
	local cuts = get(K.cuts)
	if type(cuts) ~= "table" then cuts = {} end
	cuts[tostring(pane)] = cut
	put(K.cuts, cuts)
end
function fixture.history(pane: number, _session: string?): any
	local source, cut = whole(pane), cut_of(pane)
	if source == nil or cut == nil then return source end
	return Conversation.source(source.session, (spec_of(pane) :: Spec).title, nil, epoch(os.time()), cut)
end
-- The turn that a rewind left as the card's own.
function rewound_to(pane: number): any
	local cut = cut_of(pane)
	return if cut ~= nil then Conversation.newest(whole(pane), cut) else nil
end

function fixture.stream(pane: number): C.Stream?
	local back = rewound_to(pane)
	if back ~= nil then return { items = {}, omitted = 0, whole = true, started = back.started, prompt = back.prompt } end
	return own_stream(pane)
end

type FixtureJob = { id: string, cmd: string, ago: number, state: string, took: number?, out: string, kind: string? }
local JOBS: { [number]: { FixtureJob } } = {
	[9003] = {
		{ id = "bg_3", cmd = "npm run dev -- --port 5173", ago = 780, state = "running", out = "  ➜  Local:   http://localhost:5173/\n  ready in 412 ms\n  page reload src/vault.ts" },
		-- omp lists an async subagent as a `task` job too, named after it (FixTotals).
		{ id = "FixTotals", kind = "task", cmd = "FixTotals", ago = 512, state = "running", out = "" },
		{ id = "bg_5", cmd = "tail -f logs/relay.log", ago = 310, state = "running", out = "23:41:07 relay: signed with m2025\n23:41:09 relay: queued 3\n23:41:12 relay: delivered 3" },
		{ id = "bg_4", cmd = "npm test -- --watch vault", ago = 200, state = "running", out = "PASS test/vault.test.ts\nTests: 12 passed, 12 total\nWatching for file changes…" },
		{ id = "bg_1", cmd = "openssl genrsa -out /tmp/m2026.pem 2048", ago = 600, state = "failed", took = 1, out = "Can't open /tmp/m2026.pem for writing, Permission denied" },
		{ id = "bg_2", cmd = "npm ci", ago = 1500, state = "completed", took = 48, out = "added 812 packages in 48s" },
	},
	[9005] = {
		{ id = "bg_1", cmd = "npx vite --port 4173", ago = 400, state = "running", out = "ready on http://localhost:4173/" },
	},
}

function fixture.jobs(pane: number): { C.Job }?
	if working_view(pane) == nil then return nil end
	local rows: { C.Job } = {}
	local now = epoch(os.time())
	for _, job in JOBS[pane] or {} do
		table.insert(rows, { id = job.id, kind = job.kind or "bash", label = job.cmd, command = if job.kind == "task" then nil else job.cmd, status = job.state,
			caption = if job.out ~= "" then job.out else nil, started = now - job.ago, ended = if job.took ~= nil then now - job.ago + job.took else nil })
	end
	return rows
end

function fixture.work(pane: number): C.Work?
	local spec = spec_of(pane)
	if not fixture.enabled or spec == nil then return nil end
	local at = epoch(os.time()) - spec.age
	if spec.state == "working" and spec.progress ~= nil then
		return {
			kinds = { { name = "read", n = 4 }, { name = "grep", n = 1 }, { name = "find", n = 1 },
				{ name = "bash", n = 3 }, { name = "search", n = 1 }, { name = "edit", n = 1 } },
			calls = 11, failed = 1, thoughts = 3, started = at, whole = true,
		}
	elseif spec.state == "idle" or spec.state == "waiting_input" then
		return {
			kinds = { { name = "read", n = 4 }, { name = "grep", n = 2 }, { name = "bash", n = 3 },
				{ name = "edit", n = 3 }, { name = "task", n = 1 } },
			calls = 13, failed = 1, thoughts = 2, started = at - 360, ended = at, whole = true,
		}
	end
	return nil
end

-- The agents a working fixture agent started: a task subagent, its own
-- subagent, a /tan background agent and a done one.
function fixture.subagents(pane: number): { C.Subagent }?
	local spec = spec_of(pane)
	if working_view(pane) == nil or spec == nil or spec.progress == nil then
		return nil
	end
	local now = epoch(os.time())
	return {
		{ name = "FixTotals", kind = "agent", task = "Change the rounding mode and rerun the suite", state = "running", started = now - 512, tool = { name = "bash", target = "npm test -- totals" } },
		{ name = "tan 1", kind = "tan", state = "running", started = now - 140, tool = { name = "read", target = "/work/ledger-app/README.md" } },
		{ name = "FixTotals › Scout", kind = "nested", state = "running", started = now - 61, tool = { name = "grep", target = "roundCents" } },
		{ name = "MapReader", kind = "agent", task = "Find where the reader drops tool results", state = "done", started = now - 300, ended = now - 205 },
	}
end

-- What `Transcript.earlier` gives: the complete replies of an agent's last
-- turn before its final message, and what made omp write that message.
function fixture.earlier(pane: number): ({ C.Reply }?, { string }?)
	local spec = spec_of(pane)
	if not fixture.enabled or spec == nil then
		return nil, nil
	end
	return spec.earlier, spec.after
end

-- What `Transcript.ask_posts` gives: an asking spec's posts (`askposts`).
function fixture.ask_posts(pane: number): { C.AskPost }?
	local spec = spec_of(pane)
	if not fixture.enabled or spec == nil or spec.posts == nil then
		return nil
	end
	local now = epoch(os.time())
	local out: { C.AskPost } = {}
	for _, post in spec.posts do
		table.insert(out, { text = post.text, at = now - post.ago, said = (post :: any).said, own = post.own })
	end
	return out
end

-- What `Transcript.final_text` gives: the whole final message of an agent's
-- last finished turn. The `noquestion` scenario's head has none; the `huge`
-- scenario's head has one over 64 KiB.
function fixture.final_text(pane: number): string?
	local back = rewound_to(pane)
	if back ~= nil then return back.text or "" end
	local spec = spec_of(pane)
	local text = if spec ~= nil then spec.turn_text or spec.text or (if cancel_ask(pane) ~= nil then "" else nil) else nil
	if not fixture.enabled or spec == nil or text == nil then
		return nil
	end
	local scenario = fixture.scenario()
	if scenario == "noquestion" and spec.head == true then
		return nil
	elseif scenario == "huge" and spec.pane == 9001 then
		return huge_message()
	elseif scenario == "perf" then
		return pad(text, 1800)
	end
	return text
end

-- Other windows' summaries for the note: window 2's is fresh, with one needs-you
-- agent; it holds the export lease, so the bar follows it. Window 3 has one idle
-- agent and nothing that needs you, so it has no line.
function fixture.others(now: number): { C.Other }
	if fixture.enabled and fixture.scenario() == "focus" then
		return {
			{ window = "2", needs = 2, working = 1, idle = 0, bar = false,
				focus_agents = {
					{ spheres = { "dev" }, lane = "needs" },
					{ spheres = { "personal" }, lane = "needs" },
					{ spheres = {}, lane = "working" },
				},
			},
		}
	end
	if fixture.enabled and fixture.scenario() == "otherwindow" then
		return {
			{ window = "2", needs = 1, working = 2, idle = 4, bar = true },
			{ window = "3", needs = 0, working = 0, idle = 1, bar = false },
		}
	end
	return {}
end

-- The `windows` scenario's other window: window 2 publishes its whole list
-- (the `all_windows` setting merges it into the roster): two agents that need
-- you (one with its cache about to go cold, so it takes the queue's head; one
-- in a project the baseline has too), a working one and an idle one. Nothing
-- here acts: a record for these agents needs a real second window.
function fixture.window_lists(now: number): { C.List }
	if not (fixture.enabled and fixture.scenario() == "windows") then
		return {}
	end
	local function agent(pane: number, lane: C.Lane, state: C.State, age: number, title: string, project: string, extra: { [string]: any }): C.Agent
		local out: { [string]: any } = {
			pane = pane,
			lane = lane,
			state = state,
			since = now - age,
			title = title,
			project = project,
			cwd = "/work/" .. project,
			session = 77,
			model = "Opus 5.5",
			context = 0.2,
			context_total = "1M",
			seen = false,
			dismissed = false,
			alert = false,
		}
		for k, v in extra do
			out[k] = v
		end
		return out :: any
	end
	local agents: { C.Agent } = {
		agent(9302, "needs", "idle", 400, "\u{f0453} LEDGER-2: Review the diff", "ledger-app", {
			text = "The diff touches the migration and two readers. I checked both; say go-ahead and I merge it.",
			reason = { kind = "offers", source = "classifier", need = "Say go-ahead and I merge it.", confidence = 0.9 },
			cache = { tone = "expiring", left_s = 200, deadline = now + 200, ttl = 3600 },
			queue = 1,
			alert = true,
		}),
		agent(9301, "needs", "idle", 900, "\u{f0453} DOCS: Publish the guide", "docs-site", {
			text = "The guide is drafted and the build passes; the publish step waits for your go-ahead.",
			reason = { kind = "done", source = "classifier", confidence = 0.8 },
			cache = { tone = "warm", left_s = 1500, deadline = now + 1500, ttl = 3600 },
			queue = 2,
		}),
		agent(9303, "working", "working", 600, "\u{f0237} SEARCH: Rebuild the index", "search-svc", {
			progress = { phase = "build", phase_i = 1, phase_n = 2, done = 2, total = 5, current = "Compile the shards" },
			tool = { name = "bash", target = "cargo build" },
		}),
		agent(9304, "idle", "idle", 5000, "\u{f0453} SCRATCH: notes", "scratch", { seen = true }),
	}
	return {
		{
			schema = C.SCHEMA,
			window = "2",
			gen = "fixture-window-2-gen",
			rev = 1,
			at = now,
			agents = agents,
			facts = {
				counts = { needs = 2, working = 1, idle = 1 },
				next_cold_s = 200,
				context_warm = 0,
				context_hot = 0,
				oldest_idle_s = 5000,
				outdated = 0,
				restartable = 0,
				latest = LATEST,
				projects = 4,
				others = {},
			},
			places = {},
			background = {},
		},
	}
end

-- The gen that holds the export lease: window 2's in `otherwindow`.
function fixture.lease_gen(): string?
	if fixture.enabled and fixture.scenario() == "otherwindow" then
		return WINDOW_2_GEN
	end
	return nil
end

-- The listing error of the `error` scenario: every poll fails with it (one
-- error toast, no banner); the rosters keep the list they had.
function fixture.error(): string?
	if fixture.enabled and fixture.scenario() == "error" then
		return FIXTURE_ERROR
	end
	return nil
end

-- The perf scenario's synthetic transcripts by pane: the files the feeder
-- (`prototype/feed`) grows and the host's extractor reads.
function fixture.files(): { [number]: string }?
	if not fixture.enabled or fixture.scenario() ~= "perf" then
		return nil
	end
	local out: { [number]: string } = {}
	for _, spec in specs_of("perf") do
		out[spec.pane] = file_of(spec.pane)
	end
	return out
end

-- The explicit `delivery_error` of an agent block after `ask`: set in the
-- `not_delivered` outcome for a pane that took a text.
function fixture.delivery_error(pane: number): string?
	if not fixture.enabled or fixture.send_outcome() ~= "not_delivered" then
		return nil
	end
	local raw = get(K.delivered)
	if type(raw) == "table" then
		for _, item in raw do
			if type(item) == "table" and item.pane == pane then
				return "omp needs updating"
			end
		end
	end
	return nil
end

-- Dismisses an agent for the rest of the scenario, as the window's dismiss does;
-- `auto` when the experimental `auto_dismiss` setting did it, `snooze` for a
-- snooze.
function fixture.dismiss(pane: number, auto: boolean?, snooze: boolean?)
	if not fixture.enabled then
		return
	end
	local m = mutations()
	m.dismissed[tostring(pane)] = true
	m.auto[tostring(pane)] = if auto == true then true else nil
	m.snoozed[tostring(pane)] = if snooze == true then true else nil
	m.alerts[tostring(pane)] = nil
	put(K.mut, m)
end

-- A mid-turn request you dismissed or read, by pane and field
-- ("request_dismissed", "request_read"): its `at`, as the window's
-- simul.mark_request keeps it (in this window only).
fixture.requests = {} :: { [string]: number }
function fixture.mark_request(pane: number, field: string, at: number)
	fixture.requests[tostring(pane) .. ":" .. field] = at
end

-- You read the agent's card in Simul, as the window's `mark_read` does: it
-- counts as seen, and Tern's alert for it goes, until its state changes.
function fixture.read(pane: number)
	if not fixture.enabled then
		return
	end
	local m = mutations()
	local read, seen = table.clone(m.read), table.clone(m.seen)
	read[tostring(pane)], seen[tostring(pane)] = true, true
	m.read, m.seen = read, seen
	put(K.mut, m)
end

-- A snoozed agent's own wake time, as the window's does (nil: the setting's).
function fixture.snooze_alert(pane: number, alert: string?)
	if not fixture.enabled then
		return
	end
	local m = mutations()
	m.alerts[tostring(pane)] = alert
	put(K.mut, m)
end

-- Takes a dismissal or a snooze back, as the window's wake does.
function fixture.wake(pane: number)
	if not fixture.enabled then
		return
	end
	local m = mutations()
	m.dismissed[tostring(pane)] = nil
	m.auto[tostring(pane)] = nil
	m.woke[tostring(pane)] = true
	m.snoozed[tostring(pane)] = nil
	m.alerts[tostring(pane)] = nil
	put(K.mut, m)
end

-- Verbs ---------------------------------------------------------------------------

local function change(pane: number, state: string, from: string?, result: string?, now: number)
	local m = mutations()
	m.states[tostring(pane)] = { state = state, at = now, from = from, result = result }
	m.woke[tostring(pane)] = nil
	-- A new state is a new spell: Tern raises the alert again when a turn
	-- ends, and the new spell is unread.
	if m.seen[tostring(pane)] ~= nil then
		local seen = table.clone(m.seen)
		seen[tostring(pane)] = nil
		m.seen = seen
	end
	if m.read[tostring(pane)] ~= nil then
		local read = table.clone(m.read)
		read[tostring(pane)] = nil
		m.read = read
	end
	put(K.mut, m)
end

local function delivered(): { { pane: number, text: string, at: number, held: boolean? } }
	local out: { { pane: number, text: string, at: number } } = {}
	local raw = get(K.delivered)
	if type(raw) == "table" then
		for _, item in raw do
			if type(item) == "table" and type(item.pane) == "number" and type(item.text) == "string" and type(item.at) == "number" then
				table.insert(out, { pane = item.pane, text = item.text, at = item.at, held = item.held })
			end
		end
	end
	return out
end

-- Ask dialogs ------------------------------------------------------------------------

local function span(t: string, s: string?): { [string]: string }
	return if s ~= nil then { t = t, s = s } else { t = t }
end

local function ask_button(root: string, act: string, text: string, accent: boolean?): any
	return { id = root .. "/actions/" .. act, k = "button", p = { role = "omp.btn", text = text, actions = { click = act }, tone = if accent then "accent" else nil } }
end


-- The pane's form state, with the form's own defaults (checked options and
-- text values) for a pane the events have not touched, copied out of kv.
local function form_state(spec: any, m: Mut, pane: number): FormState
	local state: FormState = { open = 1, other = false, picked = {}, own = {}, values = {}, notes = {}, done = false, errors = {}, cursor = {} }
	for index, field in spec.fields do
		local key = tostring(index)
		if field.kind == "text" then
			state.values[key] = field.value
		else
			local picks: { [string]: boolean } = {}
			for i, option in field.options do
				if option.picked and not option.disabled then
					picks[tostring(i)] = true
				end
			end
			if next(picks) ~= nil then
				state.picked[key] = picks
			end
		end
	end
	local held: any = m.forms[tostring(pane)]
	if type(held) ~= "table" then
		return state
	end
	state.open = held.open or 1
	state.other = held.other == true
	state.note = if held.note ~= nil then table.clone(held.note) else nil
	for key, notes in held.notes or {} do
		state.notes[key] = table.clone(notes)
	end
	local picked: { [string]: { [string]: boolean } } = {}
	for key, picks in (if type(held.picked) == "table" then held.picked else {}) :: { [string]: any } do
		local copy: { [string]: boolean } = {}
		for n, on in (if type(picks) == "table" then picks else {}) :: { [string]: any } do
			copy[n] = on == true
		end
		picked[key] = copy
	end
	state.picked = picked
	for key, text in (if type(held.own) == "table" then held.own else {}) :: { [string]: any } do
		if type(text) == "string" then
			state.own[key] = text
		end
	end
	for key, text in (if type(held.values) == "table" then held.values else {}) :: { [string]: any } do
		if type(text) == "string" then
			state.values[key] = text
		end
	end
	for key, row in (if type(held.cursor) == "table" then held.cursor else {}) :: { [string]: any } do
		if type(row) == "string" then
			state.cursor[key] = row
		end
	end
	for key, said in (if type(held.errors) == "table" then held.errors else {}) :: { [string]: any } do
		if type(said) == "string" then
			state.errors[key] = said
		end
	end
	state.done = held.done == true
	return state
end

local function store_form(m: Mut, pane: number, state: FormState)
	local forms = table.clone(m.forms)
	forms[tostring(pane)] = state
	m.forms = forms
	put(K.mut, m)
end

local function html_text(text: string): string
	return (string.gsub(text, "[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" }))
end

local function ask_html(questions: { AskQuestion }): string
	local parts = {}
	for _, question in questions do
		table.insert(parts, "<fieldset><legend>" .. html_text(question.question) .. "</legend>")
		local kind = if question.multi then "checkbox" else "radio"
		for i, label in question.options do
			table.insert(parts, string.format('<label><input type="%s" name="%s" value="%d"> %s</label>', kind, question.name, i, html_text(label)))
		end
		table.insert(parts, "</fieldset>")
	end
	return table.concat(parts)
end

-- The pane's open form: its spec, state and the mutations they came from. Nil
-- while the agent does not wait for input, has no form or sent/skipped it.
local function open_form(pane: number, now: number): (any?, FormState?, Mut?)
	local view = find(pane, now)
	if view == nil or view.state ~= "waiting_input" then
		return nil, nil, nil
	end
	local html = view.spec.form_html
	if html == nil and view.spec.ask ~= nil then
		html = ask_html(view.spec.ask)
	end
	if html == nil then
		return nil, nil, nil
	end
	local spec = Form.parse_parts(html)
	if spec == nil then
		return nil, nil, nil
	end
	local m = mutations()
	local state = form_state(spec, m, pane)
	if state.done then
		return nil, nil, nil
	end
	return spec, state, m
end

local function form_ids(root: string, index: number): any
	local q = tostring(index - 1)
	local group = root .. "/body/g" .. q
	local node = group .. "/q" .. q
	return { group = group, node = node, list = node .. "/f" .. q, editor = node .. "/e.input", other = node .. "/other.input", note = node .. "/note.input" }
end

local function collapse(text: string): string
	local flat = string.gsub(text, "%s+", " ")
	return string.match(flat, "^%s*(.-)%s*$") or flat
end

-- Whether the field has an answer: a pick or typed text for a choice, a
-- non-empty value for a text field.
local function form_answered(field: any, state: FormState, index: number): boolean
	local key = tostring(index)
	if field.kind == "text" then
		return string.find(state.values[key] or field.value or "", "%S") ~= nil
	end
	return next(state.picked[key] or {}) ~= nil or (state.own[key] or "") ~= ""
end

-- What omp's Submit says is wrong with a field (omp's `z_`, the rules the
-- fixture's form uses: required, and a number field's number and bounds).
local function form_error(field: any, state: FormState, index: number): string?
	local key = tostring(index)
	if not form_answered(field, state, index) then
		return if field.required then (if field.kind == "many" and #field.options > 1 then "Select at least one" else "Required") else nil
	end
	if field.kind == "text" and field.type == "number" then
		local n = tonumber((string.match(state.values[key] or field.value or "", "^%s*(.-)%s*$")))
		if n == nil then
			return "Enter a number"
		end
		if field.min ~= nil and n < field.min then
			return string.format("Must be at least %g", field.min)
		end
		if field.max ~= nil and n > field.max then
			return string.format("Must be at most %g", field.max)
		end
	end
	return nil
end

-- The open field of the card. A choice keeps its options when Other's input
-- or the note editor opens.
local function form_field(ids: any, field: any, state: FormState, index: number): any
	local key = tostring(index)
	local kids: { any } = {}
	if field.label ~= "" then
		local label: { any } = { span(field.label) }
		if field.required then
			table.insert(label, span(" *", "error"))
		end
		table.insert(kids, { id = ids.node .. "/0", k = "text", p = { role = "omp.ask.label", spans = label, wrap = "word" } })
	end
	if field.kind == "text" then
		local value = state.values[key] or field.value or ""
		table.insert(kids, { id = ids.editor, k = if field.multiline then "editor" else "input", p = { text = value, sendable = false } })
	else
		local picks = state.picked[key] or {}
		local role = if field.kind == "many" then "omp.ask.check" else "omp.ask.option"
		local items: { any } = {}
		for i, option in field.options do
			local picked = picks[tostring(i)] == true
			table.insert(items, { id = ids.list .. "/o" .. tostring(i - 1), k = "item", p = {
				role = role,
				label = { span(option.label) },
				tone = if picked then "accent" else nil,
				icon = if picked and field.kind == "many" then "check" else nil,
				disabled = if option.disabled then true else nil,
				actions = if option.disabled then nil else { menu = { "note" } },
				detail = if state.notes[key] ~= nil and state.notes[key][tostring(i)] ~= nil
					then { span("  ✎ ", "dim"), span(state.notes[key][tostring(i)], "em") } else nil,
			} })
		end
		if field.other then
			local own = state.own[key] or ""
			local picked = own ~= "" or state.other
			table.insert(items, { id = ids.list .. "/other", k = "item", p = {
				role = role,
				label = if own ~= "" then { span("Other: ", "muted"), span(collapse(own)) } else { span("Other…") },
				tone = if picked then "accent" else nil,
				icon = if picked and field.kind == "many" then "check" else nil,
			} })
		end
		local at = if state.other then "other" else state.cursor[key] or "o0"
		table.insert(kids, { id = ids.list, k = "list", p = { role = "omp.ask.options", selected = ids.list .. "/" .. at }, c = items })
		if state.other then
			-- Other's input, under its field.
			local own = state.own[key] or ""
			table.insert(kids, { id = ids.other, k = "input", p = { text = own, cursor = #own, placeholder = "type your own", sendable = false } })
		end
		if state.note ~= nil then
			local note = state.note
			table.insert(kids, { id = ids.node .. "/note", k = "text", p = { role = "omp.ask.note", text = "Note for " .. field.options[note.n].label } })
			table.insert(kids, { id = ids.note, k = "editor", p = { text = note.text, sendable = false } })
		end
	end
	local said = state.errors[key]
	if said ~= nil then
		table.insert(kids, { id = ids.node .. "/err", k = "text", p = { role = "omp.ask.error", spans = { span(said, "error") } } })
	end
	return { id = ids.node, k = "col", p = { role = "omp.ask.field", motionKey = "q" .. (index - 1), gap = "xs" }, c = kids }
end

local function form_fold(ids: any, field: any, state: FormState, index: number): any
	local key = tostring(index)
	local kids: { any } = {
		{ id = ids.node .. "/label", k = "text", p = { role = "omp.ask.fold.question", spans = { span(field.question) } } },
	}
	if field.kind == "text" then
		local value = collapse(state.values[key] or "")
		if field.password and value ~= "" then
			value = string.rep("•", utf8.len(value) or #value)
		end
		table.insert(kids, { id = ids.node .. "/value", k = "text", p = {
			role = if value == "" then "omp.ask.fold.well" else "omp.ask.fold.answer", spans = { span(value) },
		} })
	else
		local pills: { any } = {}
		local picks = state.picked[key] or {}
		for n = 1, math.min(#field.options, 4) do
			local option = field.options[n]
			table.insert(pills, { id = ids.node .. "/p" .. n, k = "button", p = {
				role = "omp.ask.pill", text = option.label, on = picks[tostring(n)] == true, disabled = option.disabled,
				actions = { click = string.format("pick:%d:%d", index - 1, n - 1) },
			} })
		end
		if #field.options > 4 then
			table.insert(pills, { id = ids.node .. "/more", k = "text", p = { role = "omp.ask.pill.more", text = "+" .. (#field.options - 4) } })
		end
		local own = state.own[key] or ""
		if own ~= "" then
			table.insert(pills, { id = ids.node .. "/other", k = "button", p = {
				role = "omp.ask.pill", on = true, text = "Other: " .. collapse(own), actions = { click = "open:" .. (index - 1) },
			} })
		end
		table.insert(kids, { id = ids.node .. "/pills", k = "row", p = { role = "omp.ask.pills" }, c = pills })
	end
	local said = state.errors[key]
	if said ~= nil then
		table.insert(kids, { id = ids.node .. "/err", k = "text", p = { role = "omp.ask.error", spans = { span(said, "error") } } })
	end
	return { id = ids.node, k = "col", p = { role = "omp.ask.fold", actions = { click = "open:" .. (index - 1) } }, c = kids }
end

-- The slice of main that contains the ask card. Use the parsed intro; the
-- roster reads the full HTML to draw each group's rich content.
local function form_card(pane: number, spec: Form.Spec, state: FormState): any
	local root = "a" .. tostring(pane)
	local body: { any } = {}
	local intro: { any } = {}
	for _, part in spec.tabs[1].parts or {} do
		if part.blocks[1] ~= nil and #part.title > 0 then
			break
		end
		for _, block in part.blocks do
			if block.field ~= nil then
				break
			end
			if block.kind == "text" then
				local spans = {}
				for _, s in block.spans do
					table.insert(spans, span(s.text, s.style))
				end
				table.insert(intro, { id = root .. "/intro/" .. #intro, k = "text", p = {
					role = if block.heading then "omp.ask.heading" else "omp.ask.text", spans = spans,
				} })
			end
		end
	end
	if #intro > 0 then
		table.insert(body, { id = root .. "/intro", k = "col", p = { role = "omp.ask.intro" }, c = intro })
	end
	for i, field in spec.fields do
		local ids = form_ids(root, i)
		if i == state.open then
			local kids: { any } = {}
			if field.section ~= "" then
				table.insert(kids, { id = ids.group .. "/legend", k = "text", p = { role = "omp.ask.legend", spans = { span(field.section) } } })
			end
			table.insert(kids, form_field(ids, field, state, i))
			table.insert(body, { id = ids.group, k = "col", p = { role = "omp.ask.open" }, c = kids })
		else
			table.insert(body, form_fold(ids, field, state, i))
		end
	end
	local buttons = { ask_button(root, "cancel", if state.note ~= nil then "Keep" else "Cancel") }
	if state.note ~= nil then
		table.insert(buttons, ask_button(root, "save-note", "Save", true))
	else
		if spec.fields[state.open].kind ~= "text" then
			table.insert(buttons, ask_button(root, "note", "Note"))
		end
		table.insert(buttons, ask_button(root, "submit", "Submit", true))
	end
	local card = { id = root, k = "col", p = { role = "omp.ask.card" }, c = {
		{ id = root .. "/body", k = "col", p = { role = "omp.ask.card.body" }, c = body },
		{ id = root .. "/actions", k = "row", p = { role = "omp.actions" }, c = buttons },
	} }
	return { main = { id = "main", k = "col", c = { card } }, surface = { id = "s:" .. tostring(pane), role = "omp.session" } }
end

-- Apply the card's events. An edit can only reach the open editor.
local function form_event(pane: number, spec: Form.Spec, state: FormState, m: Mut, ev: any, now: number): (boolean, string?)
	if type(ev) ~= "table" or type(ev.id) ~= "string" then
		return true, nil
	end
	local root = "a" .. tostring(pane)
	local index = state.open
	local key = tostring(index)
	local ids = form_ids(root, index)
	local field = spec.fields[index]
	local function pick(at: number, n: number)
		local target = spec.fields[at]
		local option = target.options[n]
		if option == nil or option.disabled then
			return
		end
		local k, o = tostring(at), tostring(n)
		if target.kind == "many" then
			local picks = state.picked[k] or {}
			picks[o] = if picks[o] then nil else true
			state.picked[k] = picks
		else
			state.picked[k], state.own[k] = { [o] = true }, nil
		end
		state.cursor[k], state.errors[k] = "o" .. (n - 1), nil
	end
	local act = if type(ev.act) == "string" then ev.act else ""
	if ev.ev == "action" then
		if ev.id == root .. "/actions/" .. act then
			if state.note ~= nil then
				if act == "save-note" then
					local note = state.note
					local notes = state.notes[key] or {}
					notes[tostring(note.n)] = if note.text ~= "" then note.text else nil
					state.notes[key] = notes
				end
				if act == "save-note" or act == "cancel" then
					state.note = nil
				end
			elseif act == "cancel" then
				state.done = true
			elseif act == "submit" then
				state.errors = {}
				local first = nil
				for i, f in spec.fields do
					local said = form_error(f, state, i)
					if said ~= nil then
						state.errors[tostring(i)] = said
						first = first or i
					end
				end
				if first ~= nil then
					state.open, state.other = first, false
				else
					state.done = true
				end
			elseif act == "note" and field.kind ~= "text" then
				local n = tonumber(string.match(state.cursor[key] or "o0", "^o(%d+)$"))
				if n ~= nil and field.options[n + 1] ~= nil then
					state.other = false
					state.note = { n = n + 1, text = if state.notes[key] ~= nil then state.notes[key][tostring(n + 1)] or "" else "" }
				end
			end
		elseif state.note == nil then
			local open = tonumber(string.match(act, "^open:(%d+)$"))
			local q, o = string.match(act, "^pick:(%d+):(%d+)$")
			local n = tonumber((string.match(ev.id, "^" .. ids.list .. "/o(%d+)$")))
			if open ~= nil and spec.fields[open + 1] ~= nil then
				local next_ids = form_ids(root, open + 1)
				if ev.id == next_ids.node or ev.id == next_ids.node .. "/other" then
					state.open, state.other = open + 1, false
				end
			elseif q ~= nil and o ~= nil then
				local at, option = (tonumber(q) :: number) + 1, (tonumber(o) :: number) + 1
				if at ~= index and spec.fields[at] ~= nil and ev.id == form_ids(root, at).node .. "/p" .. option then
					pick(at, option)
				end
			elseif act == "note" and n ~= nil and field.options[n + 1] ~= nil then
				state.other = false
				state.note = { n = n + 1, text = if state.notes[key] ~= nil then state.notes[key][tostring(n + 1)] or "" else "" }
			end
		end
	elseif ev.ev == "select" and state.note == nil and ev.id == ids.list and field.kind ~= "text" and type(ev.item) == "string" then
		if ev.item == ids.list .. "/other" and field.other then
			if field.kind == "many" and (state.own[key] or "") ~= "" and not state.other then
				state.own[key] = nil
			else
				state.other, state.cursor[key] = true, "other"
				if field.kind == "one" then
					state.picked[key] = nil
				end
			end
			state.errors[key] = nil
		elseif string.sub(ev.item, 1, #ids.list + 2) == ids.list .. "/o" then
			local n = tonumber(string.sub(ev.item, #ids.list + 3))
			if n ~= nil then
				pick(index, n + 1)
				state.other = false
			end
		end
	elseif ev.ev == "edit" and type(ev.text) == "string" then
		if state.note ~= nil and ev.id == ids.note then
			state.note.text = ev.text
		elseif state.other and ev.id == ids.other then
			state.own[key], state.errors[key] = ev.text, nil
		elseif field.kind == "text" and ev.id == ids.editor then
			state.values[key], state.errors[key] = ev.text, nil
		end
	end
	store_form(m, pane, state)
	if state.done then
		change(pane, "working", "waiting_input", nil, now)
	end
	return true, nil
end

-- omp 19.4 swipe decks -------------------------------------------------------

-- The pane's open deck: its spec, state and mutations. Nil while the agent
-- does not wait for input, has no deck, or sent or cancelled it.
local function open_deck(pane: number, now: number): (DeckSpec?, DeckState?, Mut?)
	local view = find(pane, now)
	local spec = if view ~= nil then view.spec.deck else nil
	if view == nil or view.state ~= "waiting_input" or spec == nil then
		return nil, nil, nil
	end
	local m = mutations()
	local held: any = m.decks[tostring(pane)]
	local state: DeckState = { verdicts = {}, done = false }
	if type(held) == "table" then
		for _, verdict in (if type(held.verdicts) == "table" then held.verdicts else {}) :: { any } do
			if verdict == "yes" or verdict == "no" or verdict == "skip" then
				table.insert(state.verdicts, verdict)
			end
		end
		state.done = held.done == true
	end
	if state.done then
		return nil, nil, nil
	end
	return spec, state, m
end

local DECK_TONE: { [string]: string } = { yes = "success", no = "error", skip = "muted" }

-- One card of the deck as omp 19.4 draws it (tests/samples/decks.luau): its
-- copy (the title, then a line of text or code) and its three stamps; the
-- card on top takes the swipes.
local function deck_card(base: string, spec: DeckSpec, i: number, role: string): any
	local card = spec.cards[i]
	local key = base .. "/k" .. (i - 1)
	local copy: { any } = {
		{ id = key .. "/copy/k" .. (i - 1) .. ".0", k = "text", p = { role = "omp.swipe.title", wrap = "word", spans = { span(card.title) } } },
	}
	if card.text ~= nil then
		table.insert(copy, { id = key .. "/copy/k" .. (i - 1) .. ".1", k = "text", p = { role = "omp.ask.text", wrap = "word", spans = { span(card.text) } } })
	end
	if card.code ~= nil then
		table.insert(copy, { id = key .. "/copy/k" .. (i - 1) .. ".2", k = "code", p = { role = "omp.ask.pre", text = card.code } })
	end
	return {
		id = key, k = "col",
		p = { role = role, actions = if role == "omp.swipe.card" then { swipe = { left = "no", right = "yes", up = "skip" } } else nil },
		c = {
			{ id = key .. "/copy", k = "col", p = { role = "omp.swipe.copy", gap = "xs" }, c = copy },
			{ id = key .. "/yes", k = "text", p = { role = "omp.swipe.stamp", tone = "success", text = card.yes or spec.yes } },
			{ id = key .. "/no", k = "text", p = { role = "omp.swipe.stamp", tone = "error", text = card.no or spec.no } },
			{ id = key .. "/skip", k = "text", p = { role = "omp.swipe.stamp", tone = "muted", text = "Skip" } },
		},
	}
end

-- The deck's card in `main` as omp 19.4 draws it: the progress, the form's
-- text, the card on top over the next one (or omp's tally once every card is
-- decided), a pip per card, the verdict buttons, then Cancel and Submit.
local function deck_surface(pane: number, spec: DeckSpec, state: DeckState): any
	local root = "d" .. tostring(pane)
	local n, at = #spec.cards, #state.verdicts + 1
	local finished = at > n
	local deck_kids: { any } = {}
	if not finished then
		if at + 1 <= n then
			table.insert(deck_kids, deck_card(root .. "/body/deck", spec, at + 1, "omp.swipe.next"))
		end
		table.insert(deck_kids, deck_card(root .. "/body/deck", spec, at, "omp.swipe.card"))
	else
		local tally: { any } = {}
		local counts = { yes = 0, no = 0, skip = 0 }
		for _, verdict in state.verdicts do
			counts[verdict] += 1
		end
		for _, verdict in { "yes", "no", "skip" } do
			if counts[verdict] > 0 then
				if #tally > 0 then
					table.insert(tally, span(" · ", "muted"))
				end
				local label = if verdict == "yes" then "Yes" elseif verdict == "no" then "No" else "skipped"
				table.insert(tally, span(string.format("%d %s", counts[verdict], label), DECK_TONE[verdict]))
			end
		end
		table.insert(deck_kids, { id = root .. "/body/deck/done", k = "col", p = { role = "omp.swipe.done", gap = "sm", align = "center" }, c = {
			{ id = root .. "/body/deck/done/0", k = "text", p = { role = "omp.swipe.done.title", text = "That's every card" } },
			{ id = root .. "/body/deck/done/1", k = "text", p = { role = "omp.swipe.done.tally", spans = tally } },
			{ id = root .. "/body/deck/done/2", k = "col", p = { role = "omp.swipe.done.keys", align = "center" }, c = {
				{ id = root .. "/body/deck/done/2/0", k = "text", p = { role = "omp.ask.text", spans = { span("⏎ sends your answers", "muted") } } },
				{ id = root .. "/body/deck/done/2/1", k = "text", p = { role = "omp.ask.text", spans = { span("↺ changes the last one", "muted") } } },
			} },
		} })
	end
	local pips: { any } = {}
	for i = 1, n do
		if i > 1 then
			table.insert(pips, span(" "))
		end
		local verdict = state.verdicts[i]
		table.insert(pips, span("●", if verdict ~= nil then DECK_TONE[verdict] elseif i == at then "accent" else "dim"))
	end
	local top = spec.cards[at]
	local decided = if finished then "Every card is decided" else nil
	local function btn(id: string, text: string, tone: string, title: string, disabled: string?): any
		return { id = root .. "/body/buttons/" .. id, k = "button", p = { role = "omp.btn", actions = { click = id }, text = text, tone = if disabled ~= nil then "muted" else tone, title = title, disabled = disabled } }
	end
	local function act_btn(id: string, text: string, tone: string?, title: string): any
		return { id = root .. "/actions/" .. id, k = "button", p = { role = "omp.btn", actions = { click = id }, text = text, tone = tone, title = title } }
	end
	local card = {
		id = root, k = "col", p = { role = "omp.ask.card", gap = "md", reveal = "start" },
		c = {
			{ id = root .. "/head", k = "row", p = { role = "omp.ask.card.head", align = "baseline", gap = "sm", justify = "between" }, c = {
				{ id = root .. "/head/0", k = "text", p = { role = "omp.ask.card.tag", spans = { span("ask", "accent") } } },
				{ id = root .. "/head/1", k = "text", p = { role = "omp.ask.card.progress", spans = { span(string.format("%d of %d", math.min(at, n), n), "muted") } } },
			} },
			{ id = root .. "/body", k = "col", p = { role = "omp.ask.card.body", gap = "lg" }, c = {
				{ id = root .. "/body/intro", k = "col", p = { role = "omp.ask.intro", gap = "md" }, c = {
					{ id = root .. "/body/intro/c0.0", k = "text", p = { role = "omp.ask.text", wrap = "word", spans = { span(spec.intro) } } },
				} },
				{ id = root .. "/body/deck", k = "col", p = { role = "omp.swipe.deck" }, c = deck_kids },
				{ id = root .. "/body/pips", k = "text", p = { role = "omp.swipe.pips", spans = pips } },
				{ id = root .. "/body/buttons", k = "row", p = { role = "omp.swipe.buttons", align = "center", gap = "md" }, c = {
					btn("undo", "↺", "warning", "Undo  ⌫", if at == 1 then "Nothing to undo yet" else nil),
					btn("no", "✕", "error", ((if top ~= nil then top.no else nil) or spec.no) .. "  ←", decided),
					btn("skip", "↑", "info", "Skip  ↑", decided),
					btn("yes", "♥", "success", ((if top ~= nil then top.yes else nil) or spec.yes) .. "  →", decided),
				} },
			} },
			{ id = root .. "/actions", k = "row", p = { role = "omp.actions", align = "center", gap = "sm" }, c = {
				{ id = root .. "/actions/0", k = "spacer", p = { grow = 1 } },
				act_btn("cancel", "Cancel", nil, "Cancel"),
				act_btn("submit", "Submit", if finished then "accent" else nil, if finished then "Submit  ⏎" else "Submit the cards so far"),
			} },
		},
	}
	return { main = { id = "main", k = "col", c = { card } }, surface = { id = "s:" .. tostring(pane), role = "omp.session" } }
end

-- An event on the deck, as omp 19.4 takes it: yes, no and skip (a button, or
-- the card on top swiped) decide the card on top, undo takes the last verdict
-- back, submit sends the verdicts so far and cancel drops the deck; both end
-- the ask and the agent works. Only on the node that holds the act: a
-- verdict on a card's node counts only for the card on top (k<i>, as omp's
-- swipe-model.ts checks), and an event on any other node changes nothing.
local function deck_event(pane: number, spec: DeckSpec, state: DeckState, m: Mut, ev: any, now: number): (boolean, string?)
	if type(ev) ~= "table" or ev.ev ~= "action" or type(ev.act) ~= "string" or type(ev.id) ~= "string" then
		return true, nil
	end
	local root = "d" .. tostring(pane)
	local act = ev.act
	local card = tonumber(string.match(ev.id, "^" .. root .. "/body/deck/k(%d+)$"))
	-- Each act has its one row: the verdicts and undo under the card, submit
	-- and cancel in the card's foot.
	local row = if act == "submit" or act == "cancel" then "/actions/" else "/body/buttons/"
	local on_button = ev.id == root .. row .. act
	if card ~= nil and card ~= #state.verdicts then
		return true, nil
	end
	if card == nil and not on_button then
		return true, nil
	end
	if (act == "yes" or act == "no" or act == "skip") and #state.verdicts < #spec.cards then
		table.insert(state.verdicts, act)
	elseif act == "undo" and #state.verdicts > 0 and card == nil then
		table.remove(state.verdicts)
	elseif (act == "submit" or act == "cancel") and card == nil then
		state.done = true
	end
	local decks = table.clone(m.decks)
	decks[tostring(pane)] = state
	m.decks = decks
	put(K.mut, m)
	if state.done then
		change(pane, "working", "waiting_input", nil, now)
	end
	return true, nil
end

-- The HTML form of the pane's open ask, as `Form.parse` reads the spec's html;
-- nil while the agent does not wait for input or its form is submitted.
function fixture.ask_form(pane: number): any?
	if not fixture.enabled then
		return nil
	end
	local spec = open_form(pane, os.time())
	return spec
end

local verbs = {}

-- omp's Edit & resend on the agent's newest message (`text`, as the card
-- shows it): its composer holds the message until a send, and a working
-- turn stops (omp aborts it first).
function verbs.edit_turn(pane: number, text: string, in_pane: boolean?): (boolean, string?)
	record("edit_turn", pane)
	if not fixture.enabled then
		return false, "the fixture is off"
	end
	local now = os.time()
	local view = find(pane, now)
	if view == nil then
		return false, "no such agent"
	elseif view.state ~= "idle" and view.state ~= "working" then
		return false, "the agent is not at its prompt"
	end
	if view.state == "working" then
		change(pane, "idle", "working", nil, now)
	end
	fixture.rewound[tostring(pane)] = (string.gsub(text, " ?…$", ""))
	fixture.rewound_card[tostring(pane)] = if in_pane then nil else true
	return true, nil
end

-- The rewind page (lib/rewind_page.luau): omp's own rewind page for five
-- turns (prototype/rewind_turns.luau), the newest under the agent's prompt.
local function rewind_prompt(pane: number): string?
	local stream = fixture.stream(pane)
	local prompt = if stream ~= nil then stream.prompt else nil
	return if type(prompt) == "string" and prompt ~= "" then prompt else nil
end

function verbs.rewind_read(pane: number, want: number): (any?, string?)
	record("rewind_read", pane)
	if not fixture.enabled then
		return nil, "the fixture is off"
	end
	if find(pane, os.time()) == nil then
		return nil, "no such agent"
	end
	return require("./rewind_turns").read(pane, rewind_prompt(pane), want), nil
end

function verbs.rewind_do(pane: number, op: any): (boolean, string?, string?)
	record("rewind_do", pane)
	if not fixture.enabled then
		return false, "the fixture is off"
	end
	return true, nil, require("./rewind_turns").move(pane, op)
end

-- Rewind here: a message of yours comes back as the card's Edit & resend's does.
function verbs.rewind_to(pane: number, pick: string?): (boolean, string?)
	record("rewind_to", pane)
	local ok, text = require("./rewind_turns").rewind(pane, pick, rewind_prompt(pane))
	if not ok then
		return false, "omp's pick moved: check it, then rewind"
	end
	if text ~= nil then
		return verbs.edit_turn(pane, text, true)
	end
	return true, nil
end

-- The rewind on the card (lib/rewind_card.luau): the extension's outline of the
-- card's conversation, and its rewind: a message of yours comes back to "omp's
-- composer" and the answer carries it; Undo takes it out again.
function verbs.card_outline(pane: number): (any?, string?)
	record("card_outline", pane)
	if not fixture.enabled then
		return nil, "the fixture is off"
	end
	if find(pane, os.time()) == nil then
		return nil, "no such agent"
	end
	local rows = require("../lib/rewind_card").rows(Conversation.outline(fixture.history(pane)))
	local users = 0
	for _, row in rows do
		if row.k == "user" then users += 1 end
	end
	return { card = true, rows = rows, users = users, earlier = 0 }, nil
end

function verbs.card_rewind(pane: number, target: string?, undo: boolean): any
	record("card_rewind", pane)
	local key = tostring(pane)
	if undo then
		if not fixture.card_undo[key] then
			return { ok = false, why = "the session moved on since the rewind" }
		end
		fixture.card_undo[key], fixture.rewound[key], fixture.rewound_card[key] = nil, nil, nil
		put_cut(pane, nil)
		return { ok = true, undo = true }
	end
	local cut, text = nil, nil
	if target ~= nil then cut, text = Conversation.cut(fixture.history(pane), target) end
	if cut == nil then return { ok = false, why = "that point is not on this branch" } end
	fixture.card_undo[key] = true
	if text ~= nil then verbs.edit_turn(pane, text) end
	put_cut(pane, cut)
	return { ok = true, gave = text, leaf = "fx-before-" .. target }
end

-- omp's `/resume` of the session a rewind left (Undo on the card's mark):
-- the message it gave back leaves omp's composer.
function verbs.undo_rewind(pane: number): (boolean, string?)
	record("undo_rewind", pane)
	if fixture.rewound[tostring(pane)] == nil then
		return false, "omp no longer holds that message"
	end
	fixture.rewound[tostring(pane)] = nil
	fixture.rewound_card[tostring(pane)] = nil
	return true, nil
end

-- The new-agent form's message for a session it resumed: "omp's composer"
-- holds it (`fixture.filled`, by pane), unsent.
fixture.filled = {} :: { [string]: string }
function verbs.fill(pane: number, text: string): (boolean, string?)
	record("fill", pane)
	if not fixture.enabled then
		return false, "the fixture is off"
	end
	fixture.filled[tostring(pane)] = text
	return true, nil
end

local function deliver(pane: number, text: string, now: number, held: boolean?)
	local items = delivered()
	table.insert(items, { pane = pane, text = text, at = now, held = held })
	while #items > MAX_DELIVERED do
		table.remove(items, 1)
	end
	put(K.delivered, items)
end

-- The first message of an omp `start` opened (it asks at once): taken
-- before the agent is listed, as Tern holds a prompt until omp can take it;
-- the agent then works on it, under its text. The `changed` outcome refuses
-- it, as Tern refuses an omp without prompt send. Nil when `pane` is not such
-- an omp.
local function first_message(pane: number, text: string, now: number): (boolean?, string?)
	local m = mutations()
	for _, started in m.started do
		if started.pane == pane and started.prompt == "" and started.file == nil then
			if string.match(text, "^%s*$") ~= nil then
				return false, "agent prompt must not be blank"
			elseif fixture.send_outcome() == "changed" then
				return false, "native omp does not support prompt send; update omp to a version advertising the TSP send feature"
			end
			started.prompt = text
			put(K.mut, m)
			deliver(pane, text, now)
			return true, nil
		end
	end
	return nil, nil
end

-- `cx.agents:ask`: the outcome comes from `fixture.send_outcome()`. An agent
-- that waits for input, or is not running, refuses as the roster would.
function verbs.ask(pane: number, text: string): (boolean, string?, boolean?)
	local now = os.time()
	record("ask", pane)
	if not fixture.enabled then
		return false, "the fixture is off"
	end
	fixture.rewound[tostring(pane)] = nil
	fixture.rewound_card[tostring(pane)] = nil
	local first, why = first_message(pane, text, now)
	if first ~= nil then
		return first, why
	end
	local view = find(pane, now)
	if view == nil then
		return false, "no such agent"
	elseif view.state == "waiting_input" then
		return false, "waiting for input"
	elseif view.state ~= "idle" and view.state ~= "working" then
		return false, "the agent is not running"
	elseif string.match(text, "^%s*$") ~= nil then
		return false, "empty prompt"
	end
	local outcome = fixture.send_outcome()
	if outcome == "changed" then
		change(pane, "working", view.state, nil, now)
		return false, "the agent changed"
	end
	local undo = string.match(text, "^/simul%-uncompact (%a+)$")
	local switch = string.match(text, "^/switch (%S+)$")
	if undo ~= nil or switch ~= nil then
		local m = mutations()
		m.cold = table.clone(m.cold)
		local changed = table.clone(m.cold[tostring(pane)] or {})
		if undo ~= nil then
			local compaction = fixture.cold_compaction(pane)
			if compaction == nil or (undo ~= "full" and undo ~= "snapcompact") then return false, "the idle summary can no longer be undone" end
			changed.mode, changed.at = undo, now
			-- The restore names the summary it undid (`idle-lapse` makes a new one each run).
			changed.from = compaction.id
			changed.tokens = if undo == "full" then compaction.before else 184500
		else changed.model = switch end
		m.cold[tostring(pane)] = changed
		put(K.mut, m)
	elseif string.match(text, "^%s*/") == nil then
		local m = mutations()
		m.cold = table.clone(m.cold)
		local changed = table.clone(m.cold[tostring(pane)] or {})
		changed.turned = true
		m.cold[tostring(pane)] = changed
		put(K.mut, m)
	end
	deliver(pane, text, now)
	-- Slash commands do not begin a model turn.
	if view.state == "idle" and (outcome == "sent" or outcome == "unreadable") and string.match(text, "^%s*/") == nil then
		change(pane, "working", view.state, nil, now)
	end
	-- Tern only holds a text that then fails there (`delivery_error`).
	return true, nil, outcome == "not_delivered"
end

-- omp's steer and follow-up, typed into the composer and sent with its ⏎ or
-- ⌃Q: the fixture delivers them as `ask` does (its agents finish no turns of
-- their own).
-- A working agent holds it in its queue (HELD_S); a slash command runs at once
-- and shows no message.
local function queue_up(pane: number, text: string): (boolean, string?)
	local now = os.time()
	local view = if fixture.enabled then find(pane, now) else nil
	if view == nil or view.state ~= "working" then
		return verbs.ask(pane, text)
	end
	if string.match(text, "^%s*/%w") == nil then
		deliver(pane, text, now, true)
	end
	return true, nil
end

-- The native transcript evidence for a side question. Keep the note long
-- enough to submit a second question while the first still runs.
function fixture.btw_surface(pane: number, root: string): any?
	local state = mutations().sides[tostring(pane)]
	local rows = if state then state.rows else {}
	if root == "main" then return { main = { id = "main", k = "col", c = rows } } end
	for _, row in rows do
		if row.id == root then return { main = row } end
	end
	return nil
end

local function side_note(pane: number, question: string, now: number)
	local m = mutations()
	local state = m.sides[tostring(pane)] or { serial = 0, active_until = 0, rows = {} }
	m.sides[tostring(pane)] = state
	state.serial += 1
	local id = "btw." .. state.serial
	local row
	if state.active_until > now then
		row = { id = id, k = "text", p = { role = "omp.toast.status",
			text = "A /btw question is still running. Open /btw to view it or cancel it first." } }
	else
		state.active_until = now + HELD_S
		row = { id = id, k = "col", p = { role = "omp.btw.note.active" }, c = {
			{ k = "row", p = { role = "omp.btw.note.head" }, c = {
				{ k = "md", p = { role = "omp.btw.note.question", text = question } },
			} },
		} }
	end
	table.insert(state.rows, row)
	if #state.rows > 12 then table.remove(state.rows, 1) end
	put(K.mut, m)
end

function verbs.steer(pane: number, text: string): (boolean, string?)
	record("steer", pane)
	local name, question = Commands.parse(text)
	if name == "btw" and question ~= "" and fixture.enabled then
		local now = os.time()
		local view = find(pane, now)
		if view == nil or (view.state ~= "working" and view.state ~= "idle") then return false, "the agent is not ready" end
		if fixture.send_outcome() == "sent" then side_note(pane, question, now) end
		return true, nil
	end
	return queue_up(pane, text)
end

function verbs.follow_up(pane: number, text: string): (boolean, string?)
	record("follow_up", pane)
	return queue_up(pane, text)
end

-- omp's Edit: its newest queued message of the pane, still held, goes.
function verbs.recall(pane: number, text: string): (boolean, string?)
	record("recall", pane)
	local items = delivered()
	local now = os.time()
	for i = #items, 1, -1 do
		local item = items[i]
		if item.pane == pane and item.held and now - item.at < HELD_S then
			if item.text ~= text then
				return false, "it is not omp's newest queued message"
			end
			table.remove(items, i)
			put(K.delivered, items)
			return true, nil
		end
	end
	return false, "omp holds no queued message"
end

-- `cx.agents:transcript`: the user messages (and the last reply) of the pane,
-- the sent texts after 1.5 s. Nil when the read fails: always in `noquestion`,
-- and before the first `ask` in the `unreadable` outcome.
function verbs.transcript(pane: number, opts: { last: number? }?): { Message }?
	local now = os.time()
	if not fixture.enabled then
		return nil
	end
	local scenario = fixture.scenario()
	local outcome = fixture.send_outcome()
	local items = delivered()
	if scenario == "noquestion" or (outcome == "unreadable" and #items == 0) then
		return nil
	end
	local view = find(pane, now)
	if view == nil then
		return {}
	end
	local spec = view.spec
	local messages: { Message } = {}
	table.insert(messages, { role = "user", text = "Work on: " .. spec.title })
	if spec.prompt_from ~= nil then
		table.insert(messages, { role = "user", text = "[" .. spec.prompt_from .. " session] Check the vault key." })
	end
	if spec.turn_text ~= nil or spec.text ~= nil then
		table.insert(messages, { role = "assistant", text = spec.turn_text or spec.text :: string })
	end
	if outcome == "sent" or outcome == "unreadable" then
		for _, item in items do
			if item.pane == pane and os.time() - item.at >= (if item.held then HELD_S else DELIVER_AFTER_S) then
				table.insert(messages, { role = "user", text = item.text })
			end
		end
	end
	local last = if opts ~= nil and opts.last ~= nil then opts.last else 50
	local first = math.max(1, #messages - last + 1)
	local out: { Message } = {}
	for i = first, #messages do
		table.insert(out, messages[i])
	end
	return out
end

-- One look at the wake of a pane that a restart cut off: omp goes on with it
-- after 3 s. RELAY does not wake.
function verbs.wake_omp(pane: number, wake: { [string]: any }, now: number): (string?, string?)
	local view = find(pane, now)
	if view == nil or view.spec.cut_off == nil then return "failed", "no pane of the fixture sleeps" end
	wake.at = wake.at or now
	if now - wake.at < 3 then return nil, nil end
	if pane == 9264 then return "failed", "the agent did not wake: open its pane" end
	record("wake", pane)
	change(pane, "working", "idle", nil, now)
	return "ready", nil
end

-- `cx.agents:interrupt`: a working agent becomes idle, with a turn that ended.
function verbs.interrupt(pane: number)
	local now = os.time()
	record("interrupt", pane)
	local view = find(pane, now)
	if fixture.enabled and view ~= nil and view.state == "working" then
		change(pane, "idle", "working", nil, now)
	end
end

-- The roster's clear of Tern's alert (window.luau `clear_alert`): the agent
-- shows no alert until its state changes.
function verbs.seen(pane: number)
	record("seen", pane)
	if not fixture.enabled then
		return
	end
	local m = mutations()
	local seen = table.clone(m.seen)
	seen[tostring(pane)] = true
	m.seen = seen
	put(K.mut, m)
end

-- `cx.agents:stop`: the agent is exited. An omp `start` opened that never
-- took its first message (`start` closes it when `ask` refuses) closes at
-- once, as Tern closes the pane.
function verbs.stop(pane: number)
	local now = os.time()
	record("stop", pane)
	if not fixture.enabled then
		return
	end
	local m = mutations()
	for i, started in m.started do
		if started.pane == pane and started.prompt == "" and started.file == nil then
			table.remove(m.started, i)
			put(K.mut, m)
			return
		end
	end
	local view = find(pane, now)
	if view ~= nil and view.state ~= "exited" then
		change(pane, "exited", view.state, "closed", now)
	end
end

-- A started agent: omp at its idle prompt, as `start` opens it before it asks
-- (its first message sets `prompt`); a resumed past session gives its `file`
-- and `title`.
local function add_started(cwd: string, verb: string, file: string?, title: string?, options: StartOptions.Options?, command: string?): (number?, string?)
	if not fixture.enabled then
		return nil, "the fixture is off"
	end
	local m = mutations()
	if #m.started >= MAX_STARTED then
		return nil, "the fixture cannot start more agents"
	end
	local pane = m.next_pane
	m.next_pane = pane + 1
	table.insert(m.started, { pane = pane, cwd = cwd, prompt = "", at = os.time(), file = file, title = title, options = options, command = command })
	put(K.mut, m)
	record(verb, pane, options, command)
	return pane, nil
end

-- `cx.layout:new_tab` running omp: an omp at its idle prompt in `opts.cwd`
-- (`start` then gives it its first message); with `opts.file`, omp resumes
-- that past session (one of `fixture.past`; any other file fails, as omp does
-- on a session it cannot find). The fixture's directories are not on disk, so
-- it never refuses one, unlike the window's own `open`.
function verbs.open(opts: { cwd: string, file: string?, options: StartOptions.Options?, command: string? }): (number?, string?)
	local file = opts.file
	if file == nil then
		tern.log.warn("simul: fixture start options", tern.json.encode(opts.options or {}))
		return add_started(opts.cwd, "open", nil, nil, opts.options, opts.command)
	end
	-- A past session, or the stand-in file of an agent the sandbox closed
	-- (the idle lane's closed sessions, lib/recent_closed.luau): its title.
	local title = past_title(file)
	local closed_pane = tonumber(string.match(file, "/agent%-(%d+)%.jsonl$") or "")
	if title == nil and closed_pane ~= nil then
		local view = find(closed_pane, os.time())
		title = if view ~= nil then view.spec.title else nil
	end
	if title == nil then
		record("open", 0)
		return nil, "no session " .. file
	end
	return add_started(opts.cwd, "resume", file, title, nil, opts.command)
end

-- A background agent brought here: its pane in the closed window closes (the
-- fixture's scenario lists it no more) and omp resumes its session in a new
-- tab, an idle agent with that title.
function verbs.bring(pane: number, cwd: string, file: string): (boolean, string?)
	record("bring", pane)
	if not fixture.enabled then
		return false, "the fixture is off"
	end
	local title: string? = nil
	for _, spec in BACKGROUND do
		if spec.pane == pane then
			title = spec.title
		end
	end
	if title == nil then
		return false, "it is gone"
	end
	local m = mutations()
	m.gone[tostring(pane)] = true
	put(K.mut, m)
	local opened, err = add_started(cwd, "resume", file, title)
	return opened ~= nil, err
end

-- A background agent's pane closed in its closed window.
function verbs.close_background(pane: number): (boolean, string?)
	record("close", pane)
	if not fixture.enabled then
		return false, "the fixture is off"
	end
	local m = mutations()
	m.gone[tostring(pane)] = true
	put(K.mut, m)
	return true, nil
end

-- `cx.layout:new_tab({ cwd })`: record the request without opening a tab.
function verbs.shell(_cwd: string): (number?, string?)
	record("shell", 0)
	if not fixture.enabled then
		return nil, "the fixture is off"
	end
	return 5001, nil
end

-- Tern's git block for a fixture folder: recorded with the agent's pane it
-- would open beside (0: a new tab), as nothing is on disk to open.
function verbs.git(cwd: string, beside: number?): (boolean, string?)
	record("git", beside or 0)
	if not fixture.enabled then
		return false, "the fixture is off"
	end
	return true, nil
end

-- Tern's Files pane for a fixture agent: recorded with the pane it would
-- focus, as nothing is on disk to show.
function verbs.files(pane: number): (boolean, string?)
	record("files", pane)
	if not fixture.enabled then
		return false, "the fixture is off"
	end
	return true, nil
end

-- `cx.layout:move_to_new_tab`: the agent's session becomes `session`.
function verbs.move_to_new_tab(pane: number, session: number?, reveal: any?): (number?, string?)
	record("move_to_new_tab", pane)
	if not fixture.enabled then
		return nil, "the fixture is off"
	end
	if session ~= nil then
		local m = mutations()
		m.sessions[tostring(pane)] = session
		put(K.mut, m)
	end
	return 5000 + pane, nil
end

-- `cx.layout:unpark`: a parked agent becomes idle.
function verbs.unpark(pane: number, reveal: any?): (boolean, string?)
	local now = os.time()
	record("unpark", pane)
	local view = find(pane, now)
	if not fixture.enabled or view == nil then
		return false, "no such agent"
	elseif view.state ~= "parked" then
		return false, "the agent is not parked"
	end
	change(pane, "idle", "parked", nil, now)
	return true, nil
end

-- A restart of idle agents on an older omp: each one becomes a fresh idle spell
-- on the newest omp that counts as the finished turn it carried, as the real
-- restart does. One that Tern no longer draws restarts working or waiting too
-- (its turn stops: it comes back idle) and on any omp; then it draws again.
-- Returns the panes it restarted.
function verbs.restart(panes: { number }): { number }
	local now = os.time()
	local done: { number } = {}
	if not fixture.enabled then
		return done
	end
	local m = mutations()
	for _, pane in panes do
		record("restart", pane)
		local view = find(pane, now)
		local live = view ~= nil and (view.state == "idle" or view.state == "working" or view.state == "waiting_input")
		local lost = view ~= nil and view.spec.undrawn == true and not view.restarted
		if view ~= nil and view.spec.nolaunch ~= true and ((view.state == "idle" and (view.version ~= LATEST or fixture.bare(view.spec))) or (lost and live)) then
			local key = tostring(pane)
			m.restarted[key] = { at = now, turn = view.state == "idle" and view.from == "working" and not view.dismissed }
			m.woke[key] = nil
			if view.state ~= "idle" then
				m.states[key] = { state = "idle", at = now, from = view.state }
			end
			table.insert(done, pane)
		end
	end
	put(K.mut, m)
	return done
end

-- The pane's open ask card or deck, if any.
function verbs.dialog(pane: number): any
	if not fixture.enabled then
		return nil
	end
	local now = os.time()
	local deck_spec, deck_state = open_deck(pane, now)
	if deck_spec ~= nil and deck_state ~= nil then
		return deck_surface(pane, deck_spec, deck_state)
	end
	local spec, form = open_form(pane, now)
	return if spec ~= nil and form ~= nil then form_card(pane, spec, form) else nil
end

-- `cx.session:event` on the pane's ask card or deck.
function verbs.event(pane: number, ev: any): (boolean, string?)
	local now = os.time()
	record("event", pane)
	if not fixture.enabled then
		return false, "the fixture is off"
	end
	local deck_spec, deck_state, dm = open_deck(pane, now)
	if deck_spec ~= nil and deck_state ~= nil and dm ~= nil then
		return deck_event(pane, deck_spec, deck_state, dm, ev, now)
	end
	local spec, form, fm = open_form(pane, now)
	if spec ~= nil and form ~= nil and fm ~= nil then
		return form_event(pane, spec, form, fm, ev, now)
	end
	return true, nil
end

-- `cx:run` into the pane: omp's model-cycle chords (Ctrl+P on,
-- Alt+P back, fixture.omp_keybindings) move a cold-return agent (panes
-- 9214 to 9217) or an `idle-compact` warm card (COMPACT_OWN) along
-- fixture.model_cycle, as a role switch from the menu or the cold choices
-- types them, and omp's thinking chord (Shift+Tab, `\27[Z`) moves its level
-- along off, auto, then the model's levels (omp 19.2.1 `cycleThinkingLevel`).
-- Anything else changes nothing.
local THINKING_CYCLE = { "off", "auto", "low", "medium", "high", "xhigh", "max" }
function verbs.keys(pane: number, text: string): (boolean, string?)
	record("keys", pane)
	if not fixture.enabled then
		return false, "the fixture is off"
	end
	local step = if text == "\16" then 1 elseif text == "\27p" then -1 else nil
	local own = COMPACT_OWN[pane]
	if (step ~= nil or text == "\27[Z") and ((pane >= 9214 and pane <= 9217) or own ~= nil) then
		local mut = mutations()
		mut.cold = table.clone(mut.cold)
		local changed = table.clone(mut.cold[tostring(pane)] or {})
		if step == nil then
			local at = table.find(THINKING_CYCLE, changed.configured or (if own ~= nil then own.configured else "auto")) or 0
			local level = THINKING_CYCLE[at % #THINKING_CYCLE + 1]
			changed.configured, changed.effort = level, if level == "auto" then "high" else level
			mut.cold[tostring(pane)] = changed
			put(K.mut, mut)
			return true, nil
		end
		-- 9217 and 9231 started with `--model` on opus: their own `default`
		-- (the feed's role_overrides), as omp cycles it.
		local function model_of(role: string): string
			if (pane == 9217 or pane == 9231) and role == "default" then return "anthropic/claude-opus-5-5" end
			return (string.match(fixture.model_roles[role] or "", "^([^:]+)") or "")
		end
		local current = changed.model or (if own ~= nil then own.model elseif pane == 9215 then "openai-codex/gpt-6.1-terra" elseif pane == 9216 then "commandcode/gpt-6.1-terra" else "anthropic/claude-opus-5-5")
		local from = changed.role or (if own ~= nil then own.role else nil)
		local cycle = fixture.model_cycle
		local at = 1
		for i, role in cycle do
			if role == from or (from == nil and model_of(role) == current) then at = i; break end
		end
		local nxt = cycle[(at - 1 + step) % #cycle + 1]
		changed.role, changed.model = nxt, model_of(nxt)
		-- omp 19.2.1: a role with a level of its own sets it; one with none
		-- keeps the level the session had.
		local level = string.match(fixture.model_roles[nxt] or "", ":(%a+)$")
		if level ~= nil then
			changed.configured, changed.effort = level, if level == "auto" then "high" else level
		end
		mut.cold[tostring(pane)] = changed
		put(K.mut, mut)
		return true, nil
	end
	return true, nil
end

fixture.verbs = verbs

return fixture
