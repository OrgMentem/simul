--!strict
-- Tern's own settings that decide how agent alerts reach you beside Simul
-- (0.387.0; user, 2026-12-12: "may want to recommend best tern settings for
-- users", then "settings check in alerts sounds good"). Settings › Alerts ›
-- Tern shows each one with the value Simul recommends, and a tap there
-- changes it in Tern; nothing changes without that tap.
--
-- `cx.settings` exists in the window half only (tern.d.luau `SettingsCx`),
-- so the window reads the values (`P.publish`, from its poll) into kv
-- `tern_prefs_v1`, which the roster reads while its settings sheet is open,
-- and a tap sends `tern-simul-tern://set?key=…&on=…` to the window
-- (`P.route`), which writes the setting and publishes again.

local U = require("./ui")

local P = {}

P.KEY = "tern_prefs_v1"
P.ROUTE = "tern-simul-tern://"

export type Pref = { key: string, label: string, hint: string, want: boolean }

-- Probed on Tern 0.9.53 (2026-12-12, `cx.settings:describe`). Bring to the
-- middle moves a waiting agent's pane over Simul and takes the keys, so
-- Simul is no longer the focused pane and Tern's cards come back. The
-- notification reaches you while Tern is not the front app, where Simul
-- cannot.
P.PREFS = {
	{ key = "agents.summon_needs_attention", label = "Bring to the middle",
		hint = "Moves a waiting agent over Simul and takes the keys", want = false },
	{ key = "agents.notify_needs_attention", label = "Needs attention notification",
		hint = "Notifies you while Tern is in the background, where Simul cannot", want = true },
} :: { Pref }

local known: { [string]: boolean } = {}
for _, pref in P.PREFS do
	known[pref.key] = true
end

-- The stored values: a boolean for each known key, else nil.
function P.read(raw: any): { [string]: boolean }?
	if type(raw) ~= "table" then
		return nil
	end
	local out: { [string]: boolean } = {}
	for key in known do
		if type(raw[key]) == "boolean" then
			out[key] = raw[key]
		end
	end
	return out
end

-- The window's last publish (window half only).
local last_at = -math.huge
local last_text: string? = nil

-- Reads the values from Tern and stores them when they changed; at most
-- once in `every` seconds unless `force`.
function P.publish(cx: any, api: any, now: number, force: boolean?)
	if not force and now - last_at < 10 then
		return
	end
	last_at = now
	local values: { [string]: boolean } = {}
	for _, pref in P.PREFS do
		local ok, value = pcall(function() return cx.settings:get(pref.key) end)
		if ok and value == nil then
			ok, value = pcall(function() return cx.settings:describe(pref.key).default end)
		end
		if ok and type(value) == "boolean" then
			values[pref.key] = value
		end
	end
	local encoded, text = pcall(api.json.encode, values)
	if not encoded or text == last_text then
		return
	end
	local stored, why = pcall(require("./kv").shared, api, P.KEY, values)
	if stored then
		last_text = text
	else
		api.log.warn("simul: cannot store Tern's alert settings", tostring(why))
	end
end

function P.url(key: string, on: boolean): string
	return P.ROUTE .. "set?key=" .. key .. "&on=" .. (if on then "1" else "0")
end

-- The window's link handler: sets one known key and publishes again.
function P.route(link: any, cx: any, api: any): any?
	local url = link.url
	if type(url) ~= "string" or string.sub(url, 1, #P.ROUTE) ~= P.ROUTE then
		return nil
	end
	local key, on = string.match(string.sub(url, #P.ROUTE + 1), "^set%?key=([%w_%.]+)&on=([01])$")
	if key ~= nil and known[key] then
		local ok, err = pcall(function() cx.settings:set(key, on == "1") end)
		if not ok then
			cx:toast("error", "Simul cannot change Tern's setting", tostring(err))
		end
		P.publish(cx, api, os.time(), true)
	end
	return { handled = true }
end

-- The rows of Settings › Alerts › Tern, under `tern_banners`
-- (lib/v_sheets.luau): On and Off segments, the recommended one marked; a
-- tap sends `tern-pref=<key>:on|off` (roster.luau).
function P.rows(values: { [string]: boolean }?): { any }
	local out: { any } = {}
	for _, pref in P.PREFS do
		local value = if values ~= nil then values[pref.key] else nil
		local segments: { any } = {}
		for _, option in { { true, "on", "On" }, { false, "off", "Off" } } do
			local is = option[1] :: boolean
			local button = U.button(option[2] :: string, option[3] :: string, "tern-pref=" .. pref.key .. ":" .. (option[2] :: string), {
				class = "ar-choice" .. (if value == is then " is-on" else ""),
			})
			table.insert(segments, U.div("ar-set-sw", if is == pref.want
				then { button, U.text("ar-set-d", "(recommended)", "d") }
				else { button }))
		end
		local hint = if value == nil then "Simul has no value from Tern yet" else pref.hint
		table.insert(out, U.div("ar-set ar-choice-setting", {
			U.div("ar-set-b", { U.text("ar-set-l", pref.label, "l"), U.text("ar-set-h", hint, "h") }, "b"),
			U.div("ar-set-r", { U.div("ar-choice-segments", segments, "segments") }, "r"),
		}, "tern-" .. (string.gsub(pref.key, "%.", "-"))))
	end
	return out
end

return P
