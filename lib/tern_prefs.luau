--!strict
-- Tern settings that change how Simul behaves. Simul reads them and explains
-- them; it never writes them (user, 2026-12-12: changing Tern's settings
-- from Simul "could be confusing UX"). Tern's settings apply to every
-- window and plugin, and a change made from Simul would outlive Simul with
-- nothing to say where it came from. So Settings › Alerts shows one row
-- while such a setting is on, names where to change it in Tern, and offers
-- Open Tern Settings (`tern-simul-tern://settings`, which runs Tern's
-- `preferences` command; Tern has no command for one settings page).
--
-- Only settings that conflict with Simul are here. `agents.notify_needs_
-- attention` is not: Tern posts it only while Tern is not the active app,
-- where Simul's banner does not show (Tern 0.9.53 `AgentSettings` docs).
--
-- `cx.settings` exists in the window half only (tern.d.luau `SettingsCx`),
-- so the window reads the values (`P.publish`, from its poll) into kv
-- `tern_prefs_v1`, which the roster reads while its settings sheet is open.
-- A failed read (a key Tern renamed) stores nothing, and the row stays
-- hidden.

local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local P = {}

P.KEY = "tern_prefs_v1"
P.ROUTE = "tern-simul-tern://"
P.OPEN = P.ROUTE .. "settings"

export type Pref = { key: string, label: string, hint: string }

-- Probed on Tern 0.9.53 (2026-12-12, `cx.settings:describe`; default off).
-- Bring to the middle moves a waiting agent's pane over Simul and takes the
-- keys, so Simul is no longer the focused pane and Tern's cards come back.
P.PREFS = {
	{ key = "agents.summon_needs_attention", label = "Tern brings waiting agents to the middle",
		hint = "They cover Simul and take the keys. Change it in Tern › Settings › Agents › Notifications › Bring to the middle" },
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
-- once in 10 seconds.
function P.publish(cx: any, api: any, now: number)
	if now - last_at < 10 then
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

-- The window's link handler: Open Tern Settings. Writes nothing.
function P.route(link: any, cx: any): any?
	local url = link.url
	if type(url) ~= "string" or string.sub(url, 1, #P.ROUTE) ~= P.ROUTE then
		return nil
	end
	if url == P.OPEN then
		pcall(function() cx:command("preferences") end)
	end
	return { handled = true }
end

-- The rows of Settings › Alerts under `tern_banners` (lib/v_sheets.luau):
-- one for each known setting that is on, none otherwise.
function P.rows(values: { [string]: boolean }?): { any }
	local out: { any } = {}
	if values == nil then
		return out
	end
	for _, pref in P.PREFS do
		if values[pref.key] == true then
			local open = U.button("tern-open", "Open Tern Settings", "tern-settings", { class = "ar-choice" })
			table.insert(out, U.div("ar-set ar-choice-setting", {
				U.div("ar-set-b", { U.text("ar-set-l", pref.label, "l"), U.text("ar-set-h", pref.hint, "h") }, "b"),
				U.div("ar-set-r", { U.div("ar-choice-segments", { open }, "segments") }, "r"),
			}, "tern-" .. (string.gsub(pref.key, "%.", "-"))))
		end
	end
	return out
end

return P
