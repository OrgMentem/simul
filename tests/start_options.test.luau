--!strict
-- Run with: luau tests/start_options.test.luau
local StartOptions = require("../lib/start_options")

local T = require("./helpers/check")
local check = T.check

local function command(name: string, options: StartOptions.Options?, expected: string, overlay: string?)
	local actual = StartOptions.command(options, overlay)
	check(name, actual == expected, actual)
end

command("no options uses omp defaults", nil, "omp")
command("empty options uses omp defaults", {}, "omp")
command("auto thinking without a worktree choice inherits omp defaults", { thinking = "auto" }, "omp", "/tmp/start.yml")
command("default role adds no model flag", { model = "default", thinking = "auto" }, "omp")
command("default role permits explicit thinking", { model = "default", thinking = "low" }, "SIMUL_START_THINKING=low omp")
command("empty model adds no flag", { model = "", thinking = "auto" }, "omp")
-- No `--model` or `--thinking`: the extension sets them in a new session
-- only, so a Tern restore (the command again with `--resume`) keeps the
-- session's own model, and `default` stays the config's (FEED.md §9.1).
command("a role passes by name to the extension", { model = "slow" }, "SIMUL_START_MODEL=slow omp")
command("a model selector passes the same way", { model = "anthropic/claude-fable-5-2" }, "SIMUL_START_MODEL=anthropic/claude-fable-5-2 omp")
command("a role with auto thinking passes no level", { model = "slow", thinking = "auto" }, "SIMUL_START_MODEL=slow omp")
command("explicit thinking goes with the role", { model = "slow", thinking = "low" }, "SIMUL_START_MODEL=slow SIMUL_START_THINKING=low omp")
for _, level in { "off", "low", "medium", "high", "xhigh", "max" } do
	command("thinking choice " .. level, { thinking = level }, "SIMUL_START_THINKING=" .. level .. " omp")
end
command("worktree adds its overlay", { worktree = true }, "omp --config /tmp/start.yml", "/tmp/start.yml")
command("worktree off uses its own overlay", { worktree = false }, "omp --config /tmp/off.yml", "/tmp/off.yml")
command("combined options: the start before omp, the overlay after", { worktree = true, model = "smol", thinking = "low" }, "SIMUL_START_MODEL=smol SIMUL_START_THINKING=low omp --config /tmp/start.yml", "/tmp/start.yml")
command("spaces and single quotes in model and path are shell data", { worktree = true, model = "it's a role", thinking = "auto" }, "SIMUL_START_MODEL='it'\\''s a role' omp --config '/tmp/it'\\''s config.yml'", "/tmp/it's config.yml")
command("shell substitutions in model remain quoted", { model = "$(touch /tmp/nope);model" }, "SIMUL_START_MODEL='$(touch /tmp/nope);model' omp")
command("thinking also uses shell quoting", { thinking = "low; echo nope" }, "SIMUL_START_THINKING='low; echo nope' omp")
check("the program of a start is still omp", require("../lib/simul").program(StartOptions.command({ model = "slow", thinking = "low" })) == "omp")
-- Without Simul's extension (its feed is optional) omp's own flags carry the choice.
check("no extension: a role and a level go as omp's flags",
	StartOptions.command({ worktree = true, model = "smol", thinking = "low" }, "/tmp/start.yml", true) == "omp --model smol --thinking low --config /tmp/start.yml")
local function not_json(_: string): any
	error("invalid JSON")
end
for _, config in {
	"{disabledExtensions: ['extension-module:simul-feed']}",
	"# profile\n---\n{other: true, disabledExtensions: [extension-module:simul-feed]}",
} do
	local flags = StartOptions.disabled(config, not_json)
	check("a YAML flow map can disable the feed: " .. config,
		StartOptions.command({ model = "slow", thinking = "high" }, nil, flags) == "omp --model slow --thinking high")
end
check("a flow map with a longer extension name keeps the feed",
	not StartOptions.disabled("{disabledExtensions: [extension-module:simul-feed-dev]}", not_json))
check("a flow map that only enables the feed keeps it",
	not StartOptions.disabled("{extensions: [extension-module:simul-feed]}", not_json))
check("worktree cannot silently omit a missing overlay", not pcall(StartOptions.command, { worktree = true }))
check("worktree cannot silently omit an empty overlay", not pcall(StartOptions.command, { worktree = true }, ""))
check("worktree off cannot silently inherit create", not pcall(StartOptions.command, { worktree = false }))

check("no cached record exposes default only", table.concat(StartOptions.roles(nil), ",") == "default")
check("a malformed record exposes default only", table.concat(StartOptions.roles(false), ",") == "default")
check("an empty record exposes default only", table.concat(StartOptions.roles({}), ",") == "default")
local roles = { smol = "small", slow = "large:max", plan = "planner:high", default = "own:low", extra = "hidden" }
check("roles follow omp's default cycle order, then plan", table.concat(StartOptions.roles(roles), ",") == "default,smol,slow,plan")
check("a user's own cycle order and roles", table.concat(StartOptions.roles({ fast = "f", deep = "d:max", default = "x" }, { "deep", "fast" }), ",") == "default,deep,fast")
check("empty and invalid roles stay hidden", table.concat(StartOptions.roles({ slow = "", plan = " \n\t", smol = 12 }), ",") == "default")
check("available roles do not need a configured default", table.concat(StartOptions.roles({ plan = "planner" }), ",") == "default,plan")
check("role enumeration leaves model suffixes intact", roles.slow == "large:max" and roles.default == "own:low")

for _, sample in {
	{ "anthropic/claude-opus-5-5:max", "opus 5.5" },
	{ "provider/anthropic/claude-sonnet-5.5:high", "sonnet 5.5" },
	{ "anthropic.claude-haiku-4-5-20251001:low", "haiku 4.5" },
	{ "openai/gpt-6-astra", "gpt 6 astra" },
	{ "local/custom_model:latest", "custom model:latest" },
	{ "Opus 5.5", "opus 5.5" },
	{ "", "" },
	{ "openai-codex/gpt-6.1-terra:auto", "gpt 6.1 terra" },
} do
	local actual = StartOptions.short_name(sample[1])
	check("short name: " .. sample[1], actual == sample[2], actual)
end

T.done()
