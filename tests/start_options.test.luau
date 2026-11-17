--!strict
-- Run with: luau tests/start_options.test.luau
local StartOptions = require("../lib/start_options")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function command(name: string, options: StartOptions.Options?, expected: string, overlay: string?)
	local actual = StartOptions.command(options, overlay)
	check(name, actual == expected, actual)
end

command("no options uses omp defaults", nil, "omp")
command("empty options uses omp defaults", {}, "omp")
command("form defaults add no flags", { worktree = false, thinking = "auto" }, "omp")
command("default role adds no model flag", { model = "default", thinking = "auto" }, "omp")
command("default role permits explicit thinking", { model = "default", thinking = "low" }, "omp --thinking low")
command("empty model adds no flag", { model = "", thinking = "auto" }, "omp")
-- omp resolves a role's name, applies its suffix and records the role.
command("a role passes by name", { model = "slow" }, "omp --model slow")
command("a role with auto thinking adds no thinking flag", { model = "slow", thinking = "auto" }, "omp --model slow")
command("explicit thinking goes with the role", { model = "slow", thinking = "low" }, "omp --model slow --thinking low")
for _, level in { "off", "low", "medium", "high", "xhigh", "max" } do
	command("thinking choice " .. level, { thinking = level }, "omp --thinking " .. level)
end
command("worktree adds its overlay", { worktree = true }, "omp --config /tmp/start.yml", "/tmp/start.yml")
command("worktree off ignores an overlay path", { worktree = false }, "omp", "/tmp/start.yml")
command("combined options use model, thinking, config order", { worktree = true, model = "smol", thinking = "low" }, "omp --model smol --thinking low --config /tmp/start.yml", "/tmp/start.yml")
command("spaces and single quotes in model and path are shell data", { worktree = true, model = "it's a role", thinking = "auto" }, "omp --model 'it'\\''s a role' --config '/tmp/it'\\''s config.yml'", "/tmp/it's config.yml")
command("shell substitutions in model remain quoted", { model = "$(touch /tmp/nope);model" }, "omp --model '$(touch /tmp/nope);model'")
command("thinking also uses shell quoting", { thinking = "low; echo nope" }, "omp --thinking 'low; echo nope'")
check("worktree cannot silently omit a missing overlay", not pcall(StartOptions.command, { worktree = true }))
check("worktree cannot silently omit an empty overlay", not pcall(StartOptions.command, { worktree = true }, ""))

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

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
