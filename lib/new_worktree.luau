--!strict
-- Whether omp can make a worktree for a new agent in a folder. omp makes one
-- only from a main checkout with a commit; anywhere else it says nothing and
-- the agent works in the folder itself (omp 19.8.14, `canAutoCreateWorktree`).
-- The form asks here when a folder is chosen, for its Worktree pill (`sync`,
-- `cause`), and the window asks again before it opens omp (lib/actions.luau),
-- so a start that asks for a worktree never runs in the folder itself.
local simul = require("./simul")
local require = require("./once")(function(path: string): any return (require(path)) end)

local NewWorktree = {}

-- `ok`; no worktree is possible: `none` (no Git checkout), `empty` (no commit),
-- `linked` (a worktree already); not known: `gone` (no such folder), `error`.
export type Code = "ok" | "none" | "empty" | "linked" | "gone" | "error"

NewWorktree.TIMEOUT_MS = 8000

local LABEL: { [string]: string } = {
	none = "No Git repository", empty = "No commit yet", linked = "Already a worktree",
}

-- Reads refs and paths only: no lock, no fetch, and no program that the
-- repository's own config names (tools/layers.sh says which). `commondir` is in
-- the Git folder of a linked worktree alone. omp's own ovnfs checkouts count as
-- worktrees for omp, and Git cannot tell them: a folder with a name like theirs
-- is looked up in ovnfs's list (`read`).
NewWorktree.SCRIPT = [==[
PATH=${PATH:+$PATH:}/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin
LC_ALL=C
export PATH LC_ALL
[ -d "$1" ] || { echo gone; exit 0; }
command -v git >/dev/null 2>&1 || { echo 'error Git is not installed'; exit 0; }
for v in $(git rev-parse --local-env-vars 2>/dev/null); do unset "$v"; done
rgit() { GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL= git --no-optional-locks -c core.fsmonitor=false -c log.showSignature=false -C "$dir" "$@"; }
dir=$1
if ! store=$(rgit rev-parse --absolute-git-dir 2>/dev/null); then
	why=$(rgit rev-parse --absolute-git-dir 2>&1 | head -n 1)
	case $why in
	*'not a git repository'*) echo none ;;
	*) printf 'error %s\n' "$why" ;;
	esac
	exit 0
fi
[ "$(rgit rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || { echo none; exit 0; }
[ -e "$store/commondir" ] && { echo linked; exit 0; }
rgit rev-parse --verify --quiet HEAD >/dev/null 2>&1 || { echo empty; exit 0; }
top=$(rgit rev-parse --show-toplevel 2>/dev/null)
case $top in
*-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
	if command -v ovnfs >/dev/null 2>&1; then
		printf 'ask %s\n' "$top"
		ovnfs ls --json 2>/dev/null
		exit 0
	fi ;;
esac
echo ok
]==]

-- The answer in the script's output; `why` for `error`.
function NewWorktree.read(json: any, status: number, timed_out: boolean, stdout: string): (Code, string?)
	if timed_out then return "error", "Git did not answer in time" end
	local first, rest = string.match(stdout, "^([^\n]*)\n?(.*)$")
	local word, detail = string.match(first or "", "^(%a+) ?(.*)$")
	if word == "ask" then
		local listed = require("./probe").ovnfs_checkouts(rest or "", json)
		if listed == nil then return "error", "ovnfs did not list its checkouts" end
		for _, checkout in listed do
			if checkout.path == detail then return "linked", nil end
		end
		return "ok", nil
	elseif word == "ok" or LABEL[word or ""] ~= nil or word == "gone" then
		return word :: Code, nil
	elseif word == "error" and detail ~= "" then
		return "error", simul.clip(detail :: string, 160)
	end
	return "error", string.format("the Git check failed (status %d)", status)
end

-- Asks about `cwd` (a full path or `~/…`) in a process; `done` gets the answer,
-- always later than this call.
function NewWorktree.ask(api: any, cwd: string, done: (code: Code, why: string?, cx: any?) -> ())
	local home = api.getenv("HOME")
	local dir = if home ~= nil and (cwd == "~" or string.sub(cwd, 1, 2) == "~/") then home .. string.sub(cwd, 2) else cwd
	local started, err = pcall(require("./deadline").run, api, { "/bin/sh", "-c", NewWorktree.SCRIPT, "simul-worktree", dir },
		{ timeout_ms = NewWorktree.TIMEOUT_MS, cwd = "/" }, function(result: any, cx: any?)
			local code, why = NewWorktree.read(api.json, result.status, result.timed_out, result.stdout or "")
			done(code, why, cx)
		end)
	if not started then
		api.timer(0, function() done("error", "cannot run /bin/sh: " .. tostring(err)) end)
	end
end

-- Why a start that asks for a worktree does not open omp; nil when it may. A
-- folder that is gone is `open`'s to refuse, in its own words.
function NewWorktree.refusal(code: Code, why: string?): string?
	local off = "Turn Worktree off to start in the folder itself"
	if code == "none" then return "omp makes no worktree here: no Git repository. " .. off end
	if code == "empty" then return "omp makes no worktree here: no commit yet. " .. off end
	if code == "linked" then return "omp makes no worktree here: the folder is a worktree already. " .. off end
	if code == "error" then return "Simul cannot tell if omp can make a worktree here: " .. (why or "no answer") .. ". Try again, or turn Worktree off" end
	return nil
end

-- The form's pill --------------------------------------------------------------

-- By roster `ui`: the folder asked about, and the answer once it came. `wants`:
-- a tap on a pill that names a cause turned it on and asks again; a notice says
-- if the cause is still there. Only you turn it off: a send that crosses the
-- answer must not start in the folder itself.
type State = { sheet: any, cwd: string, code: Code?, asking: boolean, wants: boolean?, api: any, say: (text: string) -> () }
local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any

local function target(ui: any): (any, string?)
	local sheet = ui.sheet
	if sheet == nil or sheet.kind ~= "new" or sheet.step ~= 2 or sheet.form == nil then return nil, nil end
	if sheet.form.fresh ~= nil or sheet.form.cwd == "" then return nil, nil end
	return sheet, sheet.form.cwd
end

local function ask(roster: any, state: State)
	if state.asking then return end
	state.asking = true
	NewWorktree.ask(state.api, state.cwd, function(code: Code, why: string?)
		state.asking = false
		if states[roster.ui] ~= state then return end
		state.code = code
		local wants = state.wants
		state.wants = nil
		local sheet, cwd = target(roster.ui)
		if sheet ~= state.sheet or cwd ~= state.cwd then return end
		-- A start that went meanwhile makes its own check.
		if wants and sheet.pending == nil and LABEL[code] ~= nil then
			state.say((string.gsub(NewWorktree.refusal(code, why) :: string, "%. .*$", "")))
		end
		pcall(function() roster.cx:render() end)
	end)
end

-- Each render: a newly chosen folder is asked about once.
function NewWorktree.sync(roster: any, api: any, say: (text: string) -> ())
	local ui = roster.ui
	local sheet, cwd = target(ui)
	if sheet == nil then
		states[ui] = nil
		return
	end
	local state = states[ui]
	if state ~= nil and state.sheet == sheet and state.cwd == cwd then return end
	local made: State = { sheet = sheet, cwd = cwd :: string, code = nil, asking = false, api = api, say = say }
	states[ui] = made
	ask(roster, made)
end

-- A start failed: the next render asks again.
function NewWorktree.forget(ui: any)
	states[ui] = nil
end

local function current(ui: any): (State?, any)
	local state = states[ui]
	local sheet, cwd = target(ui)
	if state == nil or state.sheet ~= sheet or state.cwd ~= cwd then return nil, sheet end
	return state, sheet
end

-- Do not flash a Git control while the first check runs. A choice carried
-- from another folder must stay visible until the user turns it off.
function NewWorktree.visible(ui: any): boolean
	local state, sheet = current(ui)
	if sheet == nil then return false end
	return state == nil or sheet.options.worktree == true or (state.code ~= nil and state.code ~= "none")
end

-- Why the open form's folder can have no worktree, as the pill's label; nil
-- while it can, or when that is not known (the start asks again).
function NewWorktree.cause(ui: any): string?
	local state = current(ui)
	if state == nil or state.code == nil then return nil end
	return LABEL[state.code :: string]
end

-- A tap (or its chord) on the pill that cannot be on asks once more, as a
-- commit can be there now. False: the pill toggles as any other.
function NewWorktree.tap(roster: any): boolean
	local sheet = target(roster.ui)
	if NewWorktree.cause(roster.ui) == nil or sheet.pending ~= nil then return false end
	local state = states[roster.ui]
	if sheet.options.worktree == true then
		state.wants = nil
		return false
	end
	-- On at once, so that a send before the answer still asks for a worktree.
	sheet.options.worktree = true
	state.wants = true
	ask(roster, state)
	return true
end

return NewWorktree
