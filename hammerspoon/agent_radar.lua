-- agent_radar.lua: global ⌥⌘J takes you to the Agent Radar queue head in Tern.
--
-- Loaded from ~/.hammerspoon/init.lua (the module lives in the plugin repo, so
-- init.lua puts this directory on package.path). `require` has no side effects;
-- call `.start()` to bind the hotkey and the `hammerspoon://agent-radar` URL.
--
-- Flow: read attention.json -> (queue empty or stale: do nothing) -> activate
-- Tern -> wait until it is frontmost -> post the head chord, which the plugin
-- binds to its `attention-head` command. Inside Tern, ⌥⌘J must reach Tern
-- itself (it cycles to the next agent), so the hotkey is disabled while Tern
-- is frontmost.

local M = {}

-- Shared constants: nothing below spells a chord or a path twice.
M.config = {
  hotkey = { mods = { "alt", "cmd" }, key = "j" },
  head = { mods = { "ctrl", "alt", "cmd" }, key = "j" },
  tern_path = "/Applications/Tern.app",
  url_event = "agent-radar",
  schema = 1,
  poll_interval = 0.05, -- seconds between "is Tern frontmost yet" checks
  poll_timeout = 1.5, -- give up waiting for Tern after this long
  key_delay = 10000, -- microseconds between key down and key up
  passthrough_rearm = 0.15, -- seconds before the hotkey is re-enabled after a pass-through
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

-- Module-level, never chunk locals: Hammerspoon stops watchers, hotkeys and
-- timers via __gc, so anything held only by a local can go dead silently.
M.hotkey = nil
M.watcher = nil
M.poll = nil -- active "wait for Tern" timer
M.rearm = nil -- active pass-through re-enable timer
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

-- True when the file says there is nothing to jump to: stale, or queue empty.
local function nothing_to_do(state)
  if not state then
    return false
  end
  return state.live == false or state.head == nil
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
  if tern_is_frontmost() then
    dbg("%s: Tern already frontmost, nothing to do", tostring(source))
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

-- Fired while Tern is frontmost (the watcher normally keeps the hotkey off):
-- hand the chord to Tern and never swallow it.
local function pass_through()
  dbg("hotkey fired inside Tern: passing through")
  M.hotkey:disable()
  hs.eventtap.keyStroke(M.config.hotkey.mods, M.config.hotkey.key, M.config.key_delay)
  if M.rearm then
    M.rearm:stop()
  end
  M.rearm = hs.timer.doAfter(M.config.passthrough_rearm, function()
    M.rearm = nil
    if M.hotkey and not tern_is_frontmost() then
      M.hotkey:enable()
    end
  end)
end

local function on_hotkey()
  if tern_is_frontmost() then
    pass_through()
  else
    M.go("hotkey")
  end
end

-- Hotkey on while another app is frontmost, off while Tern is.
local function sync_hotkey()
  if not M.hotkey then
    return
  end
  if tern_is_frontmost() then
    M.hotkey:disable()
  else
    M.hotkey:enable()
  end
end
M.sync = sync_hotkey

local function on_app_event(_, event, app)
  local w = hs.application.watcher
  local is_tern = app ~= nil and app:bundleID() == tern_bundle_id()
  if event == w.activated then
    if is_tern then
      M.hotkey:disable()
    else
      M.hotkey:enable()
    end
  elseif is_tern and (event == w.deactivated or event == w.terminated) then
    M.hotkey:enable()
  end
end

function M.stop()
  stop_poll()
  if M.rearm then
    M.rearm:stop()
    M.rearm = nil
  end
  if M.watcher then
    M.watcher:stop()
    M.watcher = nil
  end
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
  M.hotkey = hs.hotkey.new(hk.mods, hk.key, on_hotkey)
  M.watcher = hs.application.watcher.new(on_app_event)
  M.watcher:start()
  hs.urlevent.bind(M.config.url_event, function()
    M.go("url")
  end)
  sync_hotkey()
  return M
end

return M
