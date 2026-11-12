--!nonstrict
-- Run with: luau tests/palette.test.luau
-- lib/palette.luau: the main request of a classified turn, the tone of every
-- reason kind and every request group in each of the three palettes, the
-- glyphs, and the palette setting's values.
local C = require("../lib/contracts")
local Palette = require("../lib/palette")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

-- The setting -----------------------------------------------------------------------------------
do
	check("the palettes are signal, multicolour and mono, signal first (the default)", table.concat(Palette.NAMES, ",") == "signal,multicolour,mono" and C.CHOICES.palette[1][1] == "signal")
	check("the settings choice lists the same three", #C.CHOICES.palette == 3 and C.CHOICES.palette[2][1] == "multicolour" and C.CHOICES.palette[3][1] == "mono")
	check("read keeps a palette and falls back to signal", Palette.read("mono") == "mono" and Palette.read("multicolour") == "multicolour" and Palette.read("rainbow") == "signal" and Palette.read(nil) == "signal" and Palette.read(7) == "signal")
end

-- The main request ------------------------------------------------------------------------------
do
	local function reason(requests)
		return { kind = "asks", source = "classifier", need = "x", requests = requests }
	end
	local do_first = reason({ { quote = "Run make.", kind = "run" }, { quote = "Which one?", kind = "decide" }, { quote = "Name it.", kind = "inform" } })
	local main, group = Palette.main(do_first)
	check("the main request is the first of the earliest group, not the first written", main ~= nil and main.quote == "Which one?" and group == "decide")
	local tell = reason({ { quote = "Wait.", kind = "wait" }, { quote = "Name it.", kind = "inform" }, { quote = "Spell it.", kind = "inform" } })
	main, group = Palette.main(tell)
	check("tell comes before do and wait; the first of its own group", main ~= nil and main.quote == "Name it." and group == "tell")
	local sign = reason({ { quote = "Run it.", kind = "check" }, { quote = "Sign in.", kind = "sign_in" } })
	main, group = Palette.main(sign)
	check("sign in comes before do", main ~= nil and main.quote == "Sign in." and group == "sign_in")
	main, group = Palette.main(reason({ { quote = "Wait.", kind = "wait" }, { quote = "Open it.", kind = "use" } }))
	check("do comes before wait", main ~= nil and main.quote == "Open it." and group == "step")
	check("every do kind is the do group", Palette.group_of("check") == "step" and Palette.group_of("run") == "step" and Palette.group_of("change") == "step" and Palette.group_of("use") == "step" and Palette.group_of("contact") == "step")
	check("the other kinds are their own groups", Palette.group_of("decide") == "decide" and Palette.group_of("inform") == "tell" and Palette.group_of("sign_in") == "sign_in" and Palette.group_of("wait") == "wait" and Palette.group_of("nope") == nil)
	main, group = Palette.main(reason({}))
	check("no requests: no main request", main == nil and group == nil)
	main, group = Palette.main({ kind = "asks", source = "rules", need = "x" })
	check("a reason from the rules has no requests", main == nil and group == nil and Palette.group({ kind = "asks", source = "rules" }) == nil)
	check("only an asks reason has a group", Palette.group({ kind = "done", source = "classifier", requests = { { quote = "x", kind = "decide" } } }) == nil and Palette.group(do_first) == "decide" and Palette.group(nil) == nil)
end

-- Tones: every reason kind and request group in each palette ---------------------------------------
do
	local KINDS = { "undrawn", "dialog", "waiting", "failed", "blocked", "asks", "offers", "done", "unsure", "finished", "awaits", "not_taken", "unanswered" }
	local GROUPS = { "decide", "tell", "sign_in", "step", "wait" }
	local WANT = {
		signal = {
			undrawn = "stuck", failed = "stuck", blocked = "stuck",
			dialog = "you", waiting = "you", asks = "you", offers = "you",
			done = "mute", unsure = "mute", finished = "mute", awaits = "mute", not_taken = "mute", unanswered = "mute",
			decide = "you", tell = "you", sign_in = "you", step = "mute", wait = "mute",
		},
		multicolour = {
			undrawn = "stuck", failed = "stuck", blocked = "stuck",
			dialog = "now", waiting = "now", asks = "ask", offers = "ask",
			done = "done", unsure = "mute", finished = "mute", awaits = "mute", not_taken = "mute", unanswered = "mute",
			decide = "ask", tell = "ask", sign_in = "ask", step = "do", wait = "mute",
		},
		mono = {
			undrawn = "stuck", failed = "stuck", blocked = "stuck",
			dialog = "mute", waiting = "mute", asks = "mute", offers = "mute",
			done = "mute", unsure = "mute", finished = "mute", awaits = "mute", not_taken = "mute", unanswered = "mute",
			decide = "mute", tell = "mute", sign_in = "mute", step = "mute", wait = "mute",
		},
	}
	for _, palette in Palette.NAMES do
		local bad = ""
		for _, kind in KINDS do
			local got = Palette.tone(palette, kind, nil)
			if got ~= WANT[palette][kind] then
				bad ..= string.format(" %s=%s(want %s)", kind, got, WANT[palette][kind])
			end
		end
		check(palette .. ": the tone of every reason kind", bad == "", bad)
		bad = ""
		for _, group in GROUPS do
			local got = Palette.tone(palette, "asks", group)
			if got ~= WANT[palette][group] then
				bad ..= string.format(" %s=%s(want %s)", group, got, WANT[palette][group])
			end
		end
		check(palette .. ": the tone of every request group", bad == "", bad)
	end
	check("no palette: the signal tones", Palette.tone(nil, "failed", nil) == "stuck" and Palette.tone(nil, "dialog", nil) == "you" and Palette.tone(nil, "done", nil) == "mute")
	check("stuck is the one tone every palette shares", Palette.tone("mono", "blocked", nil) == "stuck" and Palette.tone("multicolour", "undrawn", nil) == "stuck" and Palette.tone("signal", "failed", nil) == "stuck")
	local seen = {}
	for _, palette in Palette.NAMES do
		for _, tone in WANT[palette] do
			seen[tone] = true
		end
	end
	local names = {}
	for tone in seen do
		table.insert(names, tone)
	end
	table.sort(names)
	check("the tones are stuck, you, now, ask, do, done and mute", table.concat(names, ",") == "ask,do,done,mute,now,stuck,you", table.concat(names, ","))
end

-- Marks and icons --------------------------------------------------------------------------------
do
	local classified = { kind = "asks", source = "classifier", need = "Name it.", requests = { { quote = "Run it.", kind = "run" }, { quote = "Name it.", kind = "inform" } } }
	local mark = Palette.mark("signal", classified)
	check("a classified asks takes its main request's group, tone and icon", mark.group == "tell" and mark.tone == "you" and mark.icon == Palette.ICON.tell)
	mark = Palette.mark("multicolour", { kind = "asks", source = "classifier", requests = { { quote = "Run it.", kind = "run" } } })
	check("a do request is the do tone in multicolour, muted in signal", mark.group == "step" and mark.tone == "do" and mark.icon == Palette.ICON.step and Palette.mark("signal", { kind = "asks", source = "classifier", requests = { { quote = "Run it.", kind = "run" } } }).tone == "mute")
	mark = Palette.mark("signal", { kind = "asks", source = "rules", need = "Which?" })
	check("a reason from the rules keeps its kind's icon and tone", mark.group == nil and mark.tone == "you" and mark.icon == "help")
	mark = Palette.mark("signal", nil)
	check("no reason: muted, no icon (a dot)", mark.tone == "mute" and mark.icon == nil and mark.group == nil)
	check("a finished turn is a dot too", Palette.mark("signal", { kind = "finished", source = "signal" }).icon == nil)
	check("failed stays red whatever its requests", Palette.mark("mono", { kind = "failed", source = "signal", requests = { { quote = "x", kind = "decide" } } }).tone == "stuck")
	-- Every group has an icon of its own that no reason kind uses, and
	-- waiting is not the idle lane's pause.
	local kinds = { "undrawn", "dialog", "waiting", "failed", "blocked", "asks", "offers", "done", "unsure", "awaits", "not_taken", "unanswered" }
	local of_kind = {}
	local all = true
	for _, kind in kinds do
		local icon = Palette.ICON[kind]
		all = all and icon ~= nil
		of_kind[icon or ""] = true
	end
	check("every reason kind but finished has an icon", all)
	check("waiting is a hand, not the idle lane's pause", Palette.ICON.waiting == "hand")
	local used = {}
	local distinct = true
	for _, group in C.REQUEST_GROUPS do
		local icon = Palette.ICON[group]
		if icon == nil or used[icon] or of_kind[icon] then
			distinct = false
		end
		used[icon or ""] = true
	end
	check("each group has an icon of its own, none a kind's", distinct)
end

if failures > 0 then
	error(string.format("%d check(s) failed", failures))
end
