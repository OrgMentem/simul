-- agent_radar.lua: global Hyper+A (⌃⌥⌘A) takes you to the agent that needs you.
--
-- Loaded from ~/.hammerspoon/init.lua (the module lives in the plugin repo, so
-- init.lua puts this directory on package.path). `require` has no side effects;
-- call `.start()` to bind the hotkey and the `hammerspoon://agent-radar` URL.
--
-- Outside Tern: read attention.json -> (queue empty or stale: do nothing) ->
-- activate Tern -> wait until it is frontmost -> post the head chord, which the
-- plugin binds to its `attention-head` command.
-- Inside Tern: post the plugin's own `next-attention` chord, which cycles to
-- the next agent that needs you. The hotkey never has to reach Tern itself, so
-- it stays bound in every app.

local M = {}

-- Shared constants: nothing below spells a chord or a path twice.
M.config = {
  hotkey = { mods = { "ctrl", "alt", "cmd" }, key = "a" },
  -- The plugin's own binds (window.luau ATTENTION_KEY and HEAD_KEY).
  next = { mods = { "alt", "cmd" }, key = "j" },
  head = { mods = { "ctrl", "alt", "cmd" }, key = "j" },
  tern_path = "/Applications/Tern.app",
  url_event = "agent-radar",
  schema = 2,
  stale_after = 180, -- seconds; the plugin rewrites the file every 60 s
  poll_interval = 0.05, -- seconds between "is Tern frontmost yet" checks
  poll_timeout = 1.5, -- give up waiting for Tern after this long
  key_delay = 10000, -- microseconds between key down and key up
}

local function state_file()
  local dir = os.getenv("AGENT_RADAR_STATE")
  if not dir or dir == "" then
    local xdg = os.getenv("XDG_STATE_HOME")
    if xdg and xdg ~= "" then
      dir = xdg .. "/agent-radar"
    else
      dir = (os.getenv("HOME") or "") .. "/.local/state/agent-radar"
    end
  end
  return dir .. "/attention.json"
end
M.state_file = state_file

-- Module-level, never chunk locals: Hammerspoon stops hotkeys and timers via
-- __gc, so anything held only by a local can go dead silently.
M.hotkey = nil
M.poll = nil -- active "wait for Tern" timer
M.debug = false
M.log = hs.logger.new("agent-radar", "info")

local function dbg(fmt, ...)
  if M.debug then
    M.log.i(string.format(fmt, ...))
  end
end

local _bundle_id
-- Tern's bundle id, read from its Info.plist (never hard-coded).
local function tern_bundle_id()
  if not _bundle_id then
    local info = hs.application.infoForBundlePath(M.config.tern_path)
    _bundle_id = info and info.CFBundleIdentifier or nil
  end
  return _bundle_id
end

local function tern_app()
  local id = tern_bundle_id()
  if not id then
    return nil
  end
  return hs.application.applicationsForBundleID(id)[1]
end

local function tern_is_frontmost()
  local front = hs.application.frontmostApplication()
  return front ~= nil and front:bundleID() == tern_bundle_id()
end

-- Returns the decoded attention.json, or nil when it is missing, unreadable,
-- unparsable or has another schema. A nil result means "export off": carry on.
local function read_state()
  local f = io.open(state_file(), "r")
  if not f then
    return nil
  end
  local text = f:read("a")
  f:close()
  local ok, data = pcall(hs.json.decode, text)
  if not ok or type(data) ~= "table" or data.schema ~= M.config.schema then
    return nil
  end
  if type(data.live) ~= "boolean" then
    return nil
  end
  return data
end

-- True when the file says there is nothing to jump to: not live, queue empty,
-- or not rewritten for a while (the window that writes it stopped).
local function nothing_to_do(state)
  if not state then
    return false
  end
  if type(state.at) == "number" and os.time() - state.at > M.config.stale_after then
    return true
  end
  return state.live == false or type(state.queue) ~= "table" or state.queue[1] == nil
end

local function post(chord)
  dbg("post %s+%s", table.concat(chord.mods, "+"), chord.key)
  hs.eventtap.keyStroke(chord.mods, chord.key, M.config.key_delay)
end

local function stop_poll()
  if M.poll then
    M.poll:stop()
    M.poll = nil
  end
end

-- The action behind both the hotkey and the URL. `source` is for the log only.
function M.go(source)
  if tern_is_frontmost() then
    -- Tern decides what "next" is, from its live state.
    post(M.config.next)
    return true
  end
  local state = read_state()
  if nothing_to_do(state) then
    dbg("%s: queue empty or stale, nothing to do", tostring(source))
    return false
  end
  local app = tern_app()
  if not app then
    dbg("%s: Tern is not running", tostring(source))
    return false
  end

  stop_poll()
  app:activate()
  local deadline = hs.timer.secondsSinceEpoch() + M.config.poll_timeout
  M.poll = hs.timer.doEvery(M.config.poll_interval, function()
    if tern_is_frontmost() then
      stop_poll()
      post(M.config.head)
    elseif hs.timer.secondsSinceEpoch() >= deadline then
      stop_poll()
      dbg("%s: Tern did not become frontmost in time", tostring(source))
    end
  end)
  return true
end

function M.stop()
  stop_poll()
  if M.hotkey then
    M.hotkey:delete()
    M.hotkey = nil
  end
  hs.urlevent.bind(M.config.url_event, nil)
end

-- Idempotent: tears down any previous binding first.
function M.start()
  M.stop()
  local hk = M.config.hotkey
  M.hotkey = hs.hotkey.bind(hk.mods, hk.key, function()
    M.go("hotkey")
  end)
  hs.urlevent.bind(M.config.url_event, function()
    M.go("url")
  end)
  return M
end

return M
