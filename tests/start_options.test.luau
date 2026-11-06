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
command("configured model passes through", { model = "anthropic/claude-opus-5-5" }, "omp --model anthropic/claude-opus-5-5")
command("auto preserves the role thinking suffix", { model = "anthropic/claude-opus-5-5:max", thinking = "auto" }, "omp --model anthropic/claude-opus-5-5 --thinking max")
command("absent thinking also preserves the role suffix", { model = "anthropic/claude-opus-5-5:max" }, "omp --model anthropic/claude-opus-5-5 --thinking max")
command("explicit thinking wins over the suffix", { model = "anthropic/claude-opus-5-5:max", thinking = "low" }, "omp --model anthropic/claude-opus-5-5 --thinking low")
command("auto suffix adds no explicit thinking flag", { model = "openai-codex/gpt-6.1-terra:auto", thinking = "auto" }, "omp --model openai-codex/gpt-6.1-terra")
command("absent thinking strips the auto suffix", { model = "openai-codex/gpt-6.1-terra:auto" }, "omp --model openai-codex/gpt-6.1-terra")
command("explicit thinking overrides the auto suffix", { model = "openai-codex/gpt-6.1-terra:auto", thinking = "low" }, "omp --model openai-codex/gpt-6.1-terra --thinking low")
command("explicit off wins over the suffix", { model = "model:high", thinking = "off" }, "omp --model model --thinking off")
command("an unrelated colon suffix stays part of the model", { model = "local/model:latest", thinking = "auto" }, "omp --model local/model:latest")
command("only the last thinking suffix is removed", { model = "local/model:tag:max" }, "omp --model local/model:tag --thinking max")
for _, level in { "off", "low", "medium", "high", "xhigh", "max" } do
	command("thinking choice " .. level, { thinking = level }, "omp --thinking " .. level)
	command("role suffix " .. level, { model = "model:" .. level, thinking = "auto" }, "omp --model model --thinking " .. level)
end
command("worktree adds its overlay", { worktree = true }, "omp --config /tmp/start.yml", "/tmp/start.yml")
command("worktree off ignores an overlay path", { worktree = false }, "omp", "/tmp/start.yml")
command("combined options use model, thinking, config order", { worktree = true, model = "anthropic/claude-haiku-4-5", thinking = "low" }, "omp --model anthropic/claude-haiku-4-5 --thinking low --config /tmp/start.yml", "/tmp/start.yml")
command("spaces and single quotes in model and path are shell data", { worktree = true, model = "provider/it's a model:max", thinking = "auto" }, "omp --model 'provider/it'\\''s a model' --thinking max --config '/tmp/it'\\''s config.yml'", "/tmp/it's config.yml")
command("shell substitutions in model remain quoted", { model = "$(touch /tmp/nope);model" }, "omp --model '$(touch /tmp/nope);model'")
command("thinking also uses shell quoting", { thinking = "low; echo nope" }, "omp --thinking 'low; echo nope'")
check("worktree cannot silently omit a missing overlay", not pcall(StartOptions.command, { worktree = true }))
check("worktree cannot silently omit an empty overlay", not pcall(StartOptions.command, { worktree = true }, ""))

check("no cached record exposes default only", table.concat(StartOptions.roles(nil), ",") == "default")
check("a malformed record exposes default only", table.concat(StartOptions.roles(false), ",") == "default")
check("an empty record exposes default only", table.concat(StartOptions.roles({}), ",") == "default")
local roles = { smol = "small", slow = "large:max", plan = "planner:high", default = "own:low", extra = "hidden" }
check("available roles follow the fixed order", table.concat(StartOptions.roles(roles), ",") == "default,slow,plan,smol")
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
