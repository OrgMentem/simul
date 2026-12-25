--!strict
-- The checks of a project's page (Simul 0.76.0): problems that need
-- several sources at once, each with fixes. Pure: `Checks.of(probe, cwd)` reads
-- the `Probe` the host published (lib/probe.luau) and returns the checks, the
-- failing ones with their fixes and the passing ones for "show N passing".
-- Check ids are stable (the page keys its rows and its fix state by them).
local Probe = require("./probe")
local U = require("./ui")

local Checks = {}

-- kind "agent" (`brief`: opens the new-agent form with it), "remove-worktree"
-- (`path`), "open-file" (`path`) or "settings" (`tab`: opens that Settings
-- tab, lib/v_sheets.luau `page_named`). A removal that deletes work also has
-- `stamp` (Probe.shown: the page sends it back, and the host removes only what
-- the page showed) and `warn` (what the removal deletes: the page shows it
-- while it asks for the second tap); an ovnfs checkout's has `ovnfs`, its name.
export type Fix = { kind: string, label: string, brief: string?, path: string?, tab: string?, ovnfs: string?, stamp: string?, warn: string? }
export type Check = { id: string, ok: boolean, text: string, sub: string?, fixes: { Fix } }

-- A loaded context file is big over this many tokens, or over this share of the start.
Checks.BIG_TOKENS = 4000
Checks.BIG_SHARE = 0.2
-- Remove buttons per worktree check.
Checks.REMOVE_FIXES = 3

local function basename(path: string): string
	return string.match(path, "([^/]+)/*$") or path
end

local function shadowed_check(entry: Probe.Shadowed, probe: Probe.ProbeValue, cwd: string): Check
	local name = Probe.short(entry.path, cwd)
	local by = if entry.by ~= nil then Probe.short(entry.by, cwd) else nil
	local brief: string
	if by ~= nil then
		brief = name
			.. " in this repo is shadowed by "
			.. by
			.. " (omp loads that file and drops "
			.. name
			.. ", so its rules never reach an agent). Move every rule in "
			.. name
			.. " that "
			.. by
			.. " lacks into "
			.. by
			.. ", in its style, then delete "
			.. name
			.. ". Show me the diff and wait for my go-ahead before you delete anything."
	else
		local loaded: { string } = {}
		if probe.files ~= nil then
			for _, path in probe.files.loaded do
				table.insert(loaded, Probe.short(path, cwd))
			end
		end
		brief = name
			.. " in this repo does not load: omp skips it"
			.. (if #loaded > 0 then " (the context files that load are " .. table.concat(loaded, ", ") .. ")" else "")
			.. ". Read it, decide which of those files should hold its rules, and move every rule they lack into that file, in its style, then delete "
			.. name
			.. ". Show me the diff and wait for my go-ahead before you delete anything."
	end
	return {
		id = "shadowed:" .. entry.path,
		ok = false,
		text = name .. " does not load" .. (if by ~= nil then ": " .. by .. " wins" else ""),
		fixes = {
			{ kind = "agent", label = "Fix with agent", brief = brief },
			{ kind = "open-file", label = "Open", path = entry.path },
		},
	}
end

-- What removing an ovnfs checkout deletes, for the second tap.
local function checkout_warning(checkout: Probe.Checkout): string
	local files = checkout.files
	if #files == 0 then
		if checkout.files_why ~= nil then
			return "Removing it deletes work that Simul could not list: " .. checkout.files_why
		end
		return "Removing it deletes the work its folder lacks"
	end
	return "Removing it deletes its changes to " .. table.concat(files, ", ")
		.. (if checkout.more > 0 then " and " .. U.plural(checkout.more, "more file", "more files") else "")
end

-- The same for the files Git ignores in a worktree or a task clone.
local function ignored_warning(ignored: Probe.Ignored): string
	if ignored.why ~= nil then
		return "Removing it also deletes files that Git ignores. Simul could not list them: " .. ignored.why
	end
	return "Removing it also deletes files that Git ignores: " .. table.concat(ignored.files, ", ")
		.. (if ignored.more > 0 then " and " .. U.plural(ignored.more, "more file", "more files") else "")
end

local function checkout_check(orphan: Probe.Orphan, checkout: Probe.Checkout): Check
	return {
		id = "ovnfs-checkout:" .. orphan.path,
		ok = false,
		text = "Leftover ovnfs checkout " .. checkout.name,
		sub = orphan.reason,
		fixes = {
			{
				kind = "remove-worktree",
				label = "Remove " .. checkout.name,
				path = orphan.path,
				ovnfs = checkout.name,
				stamp = Probe.stamp(checkout),
				warn = checkout_warning(checkout),
			},
		},
	}
end

local function worktree_checks(out: { Check }, orphans: { Probe.Orphan }, cwd: string)
	local count, sub = 0, ""
	local fixes: { Fix } = {}
	for _, orphan in orphans do
		local backend = Probe.managed_by(orphan)
		if orphan.checkout ~= nil then
			table.insert(out, checkout_check(orphan, orphan.checkout))
		elseif backend ~= nil then
			table.insert(out, {
				id = backend .. ":" .. orphan.path,
				ok = false,
				text = "Leftover " .. backend .. " worktree: " .. Probe.short(orphan.path, cwd),
				sub = orphan.reason,
				fixes = {},
			})
		else
			count += 1
			if count == 1 then
				sub = Probe.short(orphan.path, cwd)
			end
			if count <= Checks.REMOVE_FIXES then
				table.insert(fixes, { kind = "remove-worktree", label = "Remove " .. basename(orphan.path), path = orphan.path,
					stamp = Probe.shown(orphan), warn = if orphan.ignored ~= nil then ignored_warning(orphan.ignored) else nil })
			end
		end
	end
	if count > 0 then
		table.insert(out, {
			id = "worktrees",
			ok = false,
			text = U.plural(count, "leftover worktree", "leftover worktrees") .. " of this repo",
			sub = if count == 1 then sub else sub .. " and " .. tostring(count - 1) .. " more",
			fixes = fixes,
		})
	end
end

local function big_file_check(path: string, tokens: number, total: number?, cwd: string): Check
	local name = Probe.short(path, cwd)
	local share = if total ~= nil and total > 0 then math.floor(tokens * 100 / total + 0.5) else nil
	return {
		id = "big-file:" .. path,
		ok = false,
		text = name .. " is " .. Probe.k(tokens) .. " tokens" .. (if share ~= nil then ", " .. tostring(share) .. "% of the start" else ""),
		fixes = {
			{
				kind = "agent",
				label = "Tighten with agent",
				brief = name
					.. " is "
					.. Probe.k(tokens)
					.. " tokens"
					.. (if share ~= nil then " (" .. tostring(share) .. "% of what a new agent starts with)" else "")
					.. ", and every agent in this repo reads all of it at the start. Shorten it without losing a rule: merge duplicates, cut what the repo already shows (file lists, commands a README holds), keep each rule in one line. Show me the diff and wait for my go-ahead before you write anything.",
			},
		},
	}
end

-- The start's three parts in words (Probe.split), for the budget check and
-- its fix.
function Checks.split_text(split: Probe.Split): string
	return "This project adds " .. Probe.k(split.own)
		.. (if split.above > 0 then " · folders above " .. Probe.k(split.above) else "")
		.. " · every project " .. Probe.k(split.shared)
end

-- The start over the budget (Settings.start_budget, 0.198.0): what each part
-- adds, a fix that asks an agent to cut what this project adds, and the way
-- to the budget itself (0.244.0: Settings › Projects, where it moved).
local function budget_check(total: number, budget: number, split: Probe.Split?): Check
	if total <= budget then
		return { id = "budget", ok = true, text = "The start is under the " .. Probe.k(budget) .. " budget", fixes = {} }
	end
	local over = total - budget
	local parts = if split ~= nil then Checks.split_text(split) else nil
	return {
		id = "budget",
		ok = false,
		text = "The start is " .. Probe.k(total) .. ", " .. Probe.k(over) .. " over the " .. Probe.k(budget) .. " budget",
		sub = parts,
		fixes = {
			{
				kind = "agent",
				label = "Tighten with agent",
				brief = "A new agent in this repo starts with " .. Probe.k(total) .. " tokens, " .. Probe.k(over)
					.. " over my budget of " .. Probe.k(budget) .. "."
					.. (if parts ~= nil then " " .. parts .. "." else "")
					.. "Check the repo's context files, skills, MCP servers, and sphere bundles. Suggest cuts that meet the budget without losing a rule. Show me the diff. Wait for my approval before you write anything.",
			},
			{ kind = "settings", label = "Change the budget", tab = "projects" },
		},
	}
end

-- The checks for the folder `cwd`. No probe yet: one failing "not checked yet".
-- `budget`: the start budget in tokens (Contracts.budget), nil when it is off.
function Checks.of(probe: Probe.ProbeValue?, cwd: string, budget: number?): { Check }
	local out: { Check } = {}
	if probe == nil or (probe.total == nil and probe.error == nil) then
		table.insert(out, { id = "probe", ok = false, text = "Not checked yet", fixes = {} })
		return out
	end
	if probe.ok == false then
		table.insert(out, {
			id = "probe",
			ok = false,
			text = "omp could not read this folder",
			sub = probe.error,
			fixes = {},
		})
	end
	local passing: { Check } = {}

	local files = probe.files
	if files ~= nil then
		if #files.shadowed == 0 then
			table.insert(passing, { id = "shadowed", ok = true, text = "Context files load", fixes = {} })
		else
			for _, entry in files.shadowed do
				table.insert(out, shadowed_check(entry, probe, cwd))
			end
		end
	end

	local orphans = probe.orphans
	if orphans ~= nil then
		if #orphans == 0 then
			table.insert(passing, { id = "worktrees", ok = true, text = "No leftover worktrees", fixes = {} })
		else
			worktree_checks(out, orphans, cwd)
		end
		if probe.ovnfs_error ~= nil then
			table.insert(out, { id = "ovnfs", ok = false, text = "Could not read ovnfs checkouts", sub = probe.ovnfs_error, fixes = {} })
		end
	end

	if files ~= nil then
		local big = 0
		for _, path in files.loaded do
			local tokens = files.tokens[path] or 0
			if tokens > Checks.BIG_TOKENS or (probe.total ~= nil and probe.total > 0 and tokens > probe.total * Checks.BIG_SHARE) then
				big += 1
				table.insert(out, big_file_check(path, tokens, probe.total, cwd))
			end
		end
		if big == 0 then
			table.insert(passing, { id = "big-file", ok = true, text = "No context file over 4k tokens or 20% of the start", fixes = {} })
		end
	end

	if budget ~= nil and probe.ok ~= false and probe.total ~= nil then
		local check = budget_check(probe.total, budget, Probe.split(probe, cwd))
		table.insert(if check.ok then passing else out, check)
	end

	for _, check in passing do
		table.insert(out, check)
	end
	return out
end

return Checks
