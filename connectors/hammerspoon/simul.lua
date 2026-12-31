-- simul.lua: global Hyper+A (⌃⌥⌘A) opens Simul at the agent that needs you,
-- and the kanata agent layer (hold `a`) reaches the other Simul commands.
--
-- In ~/.hammerspoon/init.lua, use require("simul") if this folder is on
-- package.path. Otherwise use loadfile with the full path:
-- ~/.local/share/simul-release/connectors/hammerspoon/simul.lua
-- If you installed or linked Simul from another folder, use its
-- connectors/hammerspoon/simul.lua instead.
-- Call `.start()` to bind the hotkey, the URL and the kanata listener.
--
-- A template, not a requirement: Simul works without Hammerspoon, and the
-- hotkeys are yours to change or drop. Simul reads the Mac's Focus itself
-- since 0.232.0 (lib/mac_focus.luau); this module no longer writes it.
--
-- Hyper+A outside Tern: read attention.json -> (queue empty: do nothing; stale
-- or missing: carry on) -> activate Tern -> wait until it is frontmost -> post
-- the queue chord, which the plugin binds to its `queue-head` command: Simul
-- with the head card of Needs you open. When Tern is not running, or does not
-- come forward, an alert says so.
-- Hyper+A inside Tern: post the same chord at once; the plugin says when
-- nothing needs you. The hotkey never has to reach Tern itself, so it stays
-- bound in every app.
-- A bar click instead posts a private chord: Tern routes it to the window
-- that exported the queue, not necessarily the window macOS brought forward.
--
-- The kanata layer sends `push-msg` messages ("agent:prev", ...) to the TCP
-- clients of kanata's server. This module is one of them: it brings Tern
-- forward and posts the plugin chord for the message. kanata restarts drop
-- the connection; a timer connects again, but only when root runs every
-- listener on the port: kanata's server has no login, and any local user can
-- bind the port while kanata is down.

local M = {}

local hyper = { "ctrl", "alt", "cmd" }
local bar_queue = { mods = { "ctrl", "alt", "cmd", "shift" }, key = "f12" }

-- Shared constants: nothing below spells a chord or a path twice.
M.config = {
  hotkey = { mods = hyper, key = "a" },
  -- The plugin's own binds (window.luau's `queue-head` command and the
  -- agent-layer chords).
  queue = { mods = hyper, key = "i" },
  -- kanata push-msg -> plugin chord. "agent:next" is Hyper+A's own action.
  messages = {
    ["agent:prev"] = { mods = hyper, key = "u" },
    ["agent:back"] = { mods = hyper, key = "h" },
    ["agent:dismiss"] = { mods = hyper, key = "n" },
    ["agent:roster"] = { mods = hyper, key = "s" },
    ["agent:marker:1"] = { mods = hyper, key = "1" },
    ["agent:marker:2"] = { mods = hyper, key = "2" },
    ["agent:marker:3"] = { mods = hyper, key = "3" },
    ["agent:marker:4"] = { mods = hyper, key = "4" },
    ["agent:marker:5"] = { mods = hyper, key = "5" },
  },
  kanata_host = "127.0.0.1",
  kanata_port = 5829, -- com.jtroo.kanata runs with -p 5829
  -- What `ps -o comm=` calls the root process that listens there (a name or a
  -- path: only its last part counts); see M.kanata_listening.
  kanata_name = "kanata",
  reconnect_every = 5, -- seconds between "is the kanata link up" checks
  tern_path = "/Applications/Tern.app",
  url_event = "simul",
  schema = 3,
  stale_after = 180, -- seconds; the plugin rewrites the file every 60 s
  poll_interval = 0.05, -- seconds between "is Tern frontmost yet" checks
  poll_timeout = 1.5, -- give up waiting for Tern after this long
  key_delay = 10000, -- microseconds between key down and key up
}

local function state_dir()
  local dir = os.getenv("SIMUL_STATE")
  if not dir or dir == "" then
    local xdg = os.getenv("XDG_STATE_HOME")
    if xdg and xdg ~= "" then
      dir = xdg .. "/simul"
    else
      dir = (os.getenv("HOME") or "") .. "/.local/state/simul"
    end
  end
  return dir
end

local function state_file()
  return state_dir() .. "/attention.json"
end
M.state_file = state_file

-- Module-level, never chunk locals: Hammerspoon stops hotkeys and timers via
-- __gc, so anything held only by a local can go dead silently.
M.hotkey = nil
M.poll = nil -- active "wait for Tern" timer
M.kanata = nil -- hs.socket to kanata's TCP server
M.kanata_timer = nil -- reconnects it
M.debug = false
M.log = hs.logger.new("simul", "info")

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

-- Sandboxes share Tern's bundle id. Classify each process once; an unreadable
-- command line is not a safe target for global hotkeys.
local sandbox_pids = {}
local function tern_is_sandbox(app)
  local pid = app:pid()
  if sandbox_pids[pid] == nil then
    local args, ok = hs.execute("/bin/ps -o args= -p " .. pid)
    if not ok or not args:find("%S") then return true end
    sandbox_pids[pid] = args:find("--control /tmp/tern-sandbox/", 1, true) ~= nil
  end
  return sandbox_pids[pid]
end

local function tern_app()
  local id = tern_bundle_id()
  if not id then
    return nil
  end
  for _, app in ipairs(hs.application.applicationsForBundleID(id)) do
    if not tern_is_sandbox(app) then
      return app
    end
  end
  return nil
end

local function tern_is_frontmost()
  local front = hs.application.frontmostApplication()
  local id = tern_bundle_id()
  return id ~= nil and front ~= nil and front:bundleID() == id and not tern_is_sandbox(front)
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

-- True when the file says there is nothing to jump to: live and its queue
-- empty, or not live. A file not rewritten for a while (the window that writes
-- it stopped, or sleeps hidden) says nothing about the queue: it counts as
-- unknown, like no file, and Tern's own state decides.
local function nothing_to_do(state)
  if not state then
    return false
  end
  if type(state.at) ~= "number" or math.abs(os.time() - state.at) > M.config.stale_after then
    return false
  end
  return state.live == false or (type(state.queue) == "table" and next(state.queue) == nil)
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

-- Something the operator must know: Tern is not there to take the jump. Not
-- the same as an empty queue, which is quiet. `source` names the trigger in
-- the log.
local function failed(source, text)
  M.log.w(string.format("%s: %s", tostring(source), text))
  hs.alert.show("Simul: " .. text)
end

-- A rejected hide leaves the previous draw clickable even with an empty export.
local function bar_drawn()
  local dir = state_dir()
  local f = io.open(dir .. "/bar-markers", "r")
  if f then
    f:close()
    return true
  end
  -- An unconfirmed first draw has no marker map. Match Tern's handoff lease.
  f = io.open(dir .. "/bar-click", "r")
  if not f then return false end
  local text = f:read(513) or ""
  f:close()
  if #text > 512 then return false end
  local stamp, owner = text:match("^(%d+) ([%w_-]+) [%d-]+%s*$")
  return stamp ~= nil and owner ~= "-" and math.abs(os.time() - tonumber(stamp)) <= 15
end

-- Only the bar URL follows the exported window. The hotkey and agent:next
-- always use the queue of the window that receives the chord.
function M.go(source)
  -- Inside Tern, Tern decides from its live state; no file is read.
  if not tern_is_frontmost() and nothing_to_do(read_state()) and not (source == "url" and bar_drawn()) then
    dbg("%s: queue empty, nothing to do", tostring(source))
    return false
  end
  -- A stale or missing file is unknown, not empty: Tern is brought forward and
  -- its live state decides what the queue chord does.
  return M.send(source == "url" and bar_queue or M.config.queue, source)
end

-- Posts `chord` to Tern, bringing Tern forward first when another app is in
-- front. The plugin decides what the chord means from its live state.
function M.send(chord, source)
  -- A second command supersedes a pending one even if Tern came to
  -- the front between the two commands, before the next timer tick.
  stop_poll()
  if tern_is_frontmost() then
    post(chord)
    return true
  end
  local app = tern_app()
  if not app then
    failed(source, "Tern is not running")
    return false
  end
  app:activate()
  local deadline = hs.timer.secondsSinceEpoch() + M.config.poll_timeout
  local poll
  poll = hs.timer.doEvery(M.config.poll_interval, function()
    if M.poll ~= poll then return end
    if hs.timer.secondsSinceEpoch() >= deadline then
      stop_poll()
      failed(source, "Tern did not come to the front")
    elseif tern_is_frontmost() then
      stop_poll()
      post(chord)
    end
  end)
  M.poll = poll
  return true
end

-- One kanata message: `agent:next` is Hyper+A's action, the others post their
-- chord; anything else (layer changes, other configs' messages) is ignored.
function M.on_message(message)
  if message == "agent:next" then
    return M.go("kanata")
  end
  local chord = M.config.messages[message]
  if chord then
    return M.send(chord, "kanata " .. message)
  end
  return false
end

-- kanata writes one JSON object per line; push-msg arrives as
-- {"MessagePush":{"message":["..."]}}.
local function on_kanata_line(data)
  for line in string.gmatch(data or "", "[^\n]+") do
    local ok, decoded = pcall(hs.json.decode, line)
    if ok and type(decoded) == "table" and type(decoded.MessagePush) == "table" then
      -- kanata 1.12 sends the push-msg arguments as an array of strings.
      local message = decoded.MessagePush.message
      if type(message) == "table" then
        message = message[1]
      end
      dbg("kanata: %s", tostring(message))
      if type(message) == "string" then
        M.on_message(message)
      end
    end
  end
end

-- The pids that listen on 127.0.0.1:`port` in `netstat -anv -p tcp` output
-- (`netstat` names the pid of every user's socket, which `lsof` does not for
-- another user's): on that address or on a wildcard, which takes a connection
-- to 127.0.0.1 too when nothing more specific listens.
function M.listener_pids(text, port)
  local pids = {}
  local specific, wildcard = "127.0.0.1." .. port, "*." .. port
  for line in string.gmatch(text or "", "[^\n]+") do
    local addr = line:match("^%S+%s+%d+%s+%d+%s+(%S+)")
    if (addr == specific or addr == wildcard) and line:find("LISTEN", 1, true) then
      -- The "process:pid" column, followed by two hex columns. A listener
      -- whose pid cannot be read cannot be shown to be kanata.
      pids[#pids + 1] = line:match(":(%d+)%s+%x+%s+%x+%s") or "?"
    end
  end
  return pids
end

-- Whether the process behind the TCP port is kanata and nothing else: every
-- listener on the port runs as root (uid 0) and is named `kanata_name`. The
-- uid is what matters: kanata runs as root, no other account can own a root
-- process, and any local user can bind a free port above 1023, where what
-- listens sends the keystrokes this module posts. `ps` prints `0 kanata` on
-- macOS, not the program's path, so the name is only a second check.
-- Returns true, or false and the reason; no listener is false with no reason
-- (kanata is down or restarting).
local function listening(netstat)
  local pids = M.listener_pids(netstat, M.config.kanata_port)
  if #pids == 0 then
    return false, nil
  end
  for _, pid in ipairs(pids) do
    local ps = pid:match("^%d+$") and hs.execute("/bin/ps -o uid=,comm= -p " .. pid) or ""
    local uid, comm = ps:match("^%s*(%d+)%s+(.-)%s*$")
    if uid ~= "0" or (comm or ""):match("[^/]*$") ~= M.config.kanata_name then
      return false, string.format("pid %s on port %d is not %s run by root", pid, M.config.kanata_port, M.config.kanata_name)
    end
  end
  return true, nil
end

local netstat = "/usr/sbin/netstat"
local netstat_args = { "-anv", "-p", "tcp" }

-- Check synchronously once the socket opens, before reading from it.
function M.kanata_listening()
  local text, ok = hs.execute(netstat .. " " .. table.concat(netstat_args, " "))
  return listening(ok and text or "")
end

M.kanata_refused = nil -- the reason last said, so the timer says it once
local function open_kanata(ok, reason)
  if not ok then
    -- Said once per reason: the timer asks every few seconds.
    if reason and reason ~= M.kanata_refused then
      M.log.w("kanata: not connecting, " .. reason)
    end
    M.kanata_refused = reason
    return
  end
  M.kanata_refused = nil
  local socket
  socket = hs.socket.new(function(data)
    if M.kanata ~= socket then return end
    on_kanata_line(data)
    socket:read("\n")
  end)
  M.kanata = socket
  socket:connect(M.config.kanata_host, M.config.kanata_port, function()
    if M.kanata ~= socket then return end
    -- What answered the connect is checked again before a byte is read: a
    -- process that took the port after the first check never gets to send.
    local still, why = M.kanata_listening()
    if not still then
      M.log.w("kanata: dropping the connection, " .. tostring(why or "the listener went away"))
      M.kanata = nil
      socket:disconnect()
      return
    end
    dbg("kanata: connected")
    socket:read("\n")
  end)
end

-- Keep the same retry interval without blocking hotkeys on netstat while
-- kanata is down. Never overlap checks, or use a result from before sleep.
local function cancel_probe()
  local task = M.kanata_probe
  if task then
    M.kanata_probe = nil
    task:terminate()
  end
end

local function connect_kanata()
  if M.kanata_probe or (M.kanata and M.kanata:connected()) then return end
  if M.kanata then
    M.kanata:disconnect()
    M.kanata = nil
  end
  local task
  task = hs.task.new(netstat, function(status, text)
    if M.kanata_probe ~= task then return end
    M.kanata_probe = nil
    if status == 0 then open_kanata(listening(text)) end
  end, netstat_args)
  M.kanata_probe = task
  if task and not task:start() then M.kanata_probe = nil end
end

function M.stop()
  stop_poll()
  cancel_probe()
  if M.kanata_wake then
    M.kanata_wake:stop()
    M.kanata_wake = nil
  end
  if M.hotkey then
    M.hotkey:delete()
    M.hotkey = nil
  end
  if M.kanata_timer then
    M.kanata_timer:stop()
    M.kanata_timer = nil
  end
  if M.kanata then
    M.kanata:disconnect()
    M.kanata = nil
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
  connect_kanata()
  M.kanata_timer = hs.timer.doEvery(M.config.reconnect_every, connect_kanata)
  M.kanata_wake = hs.caffeinate.watcher.new(function(event)
    if event == hs.caffeinate.watcher.systemDidWake then
      cancel_probe()
      connect_kanata()
    end
  end)
  M.kanata_wake:start()
  return M
end

return M
