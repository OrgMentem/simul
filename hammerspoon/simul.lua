-- simul.lua: global Hyper+A (⌃⌥⌘A) takes you to the agent that needs you,
-- and the kanata agent layer (hold `a`) reaches the other Simul commands.
--
-- Loaded from ~/.hammerspoon/init.lua, by require with this folder on
-- package.path, or by loadfile on the release's full path:
-- ~/.local/share/tern-plugins/simul/current/hammerspoon/simul.lua
-- Call `.start()` to bind the hotkey, the URL and the kanata listener, then
-- start the focus hook.
--
-- Hyper+A outside Tern: read attention.json -> (queue empty or stale: do
-- nothing) -> activate Tern -> wait until it is frontmost -> post the head
-- chord, which the plugin binds to its `attention-head` command.
-- Hyper+A inside Tern: post the plugin's own `next-attention` chord, which
-- cycles to the next agent that needs you. The hotkey never has to reach Tern
-- itself, so it stays bound in every app.
--
-- The kanata layer sends `push-msg` messages ("agent:prev", ...) to the TCP
-- clients of kanata's server. This module is one of them: it brings Tern
-- forward and posts the plugin chord for the message. kanata restarts drop
-- the connection; a timer connects again.

-- Focus hook decisions (brief 2b3, 2026-11-14; also in docs/guide/bar-and-hotkey.md).
-- 1. Read Assertions.data[1].storeAssertionRecords and map each identifier
--    through ModeConfigurations.data[1].modeConfigurations. Greatest numeric
--    assertionStartDateTimestamp wins; missing dates sort last, ties keep
--    array order. This is a deterministic policy, not a proved Apple rule.
--    Automators post 8 / drewkerr's script infer scheduled focus from clock
--    ranges; they do not establish actual activation, manual overrides,
--    weekdays, location or automation. Do not infer a mode from triggers.
--    Manual, iPhone, scheduled/place/automation and overlapping assertions
--    still need a live device check. Sources:
--    https://talk.automators.fm/t/get-current-focus-mode-via-script/12423/8
--    https://gist.github.com/drewkerr/0f2b61ce34e2b9e3ce0ec6a92ab05c18
--    https://github.com/eugenehp/macos-focus/blob/main/src/macos/database.rs
--    (documents the numeric Apple-epoch start date, not precedence).
-- 2. Watch the DB folder; also read/compare every 60 s while enabled.
--    hs.pathwatcher currently requests 0.4 s event latency. Allow about 1 s
--    after a delivered event, or 60 s fallback, plus 0.5 s for one retry.
--    Quiet cost: two source reads per 60 s, no writes. Sleep/load/sync have
--    no finite bound. https://www.hammerspoon.org/docs/hs.pathwatcher.html
-- 3. Auto requires schema 2, live true, table focus, numeric fresh at.
--    Watch the export folder and check attention.json every 5 s, including
--    before each source read/retry. On/off: event delivery or <=5 s fallback
--    after export changes; staleness: <=5 s after stale_after (180 s).
--    Closed: no macOS reads, source watcher, source timer, retry or writes.
--    The export watcher/timer read only attention.json; false starts neither.
--    If the export folder is absent, wait before creating its watcher. The
--    gate timer retries every 5 s without needing a filesystem event.
--    hs.pathwatcher.new/start return the watcher, not native success (source:
--    Hammerspoon b03d628 extensions/pathwatcher/libpathwatcher.m:122-175).
--    FSEventStreamCreate may return NULL and Start may return false; neither
--    result becomes a Lua error/nil in that wrapper. Apple does not promise
--    creation events for a missing root. See docs/guide/bar-and-hotkey.md for sources and limits.
-- 4. M.text holds the three state lines and every failure line. Log only
--    state changes: gate closed, files readable, files unreadable (check Full
--    Disk Access). A separate case line names parse/shape,
--    missing name or unknown identifier. Clear only our own named file, once;
--    preserve its known modes/looks when the list is unreadable. Simul then
--    shows All; another writer's file stays unchanged.
-- 5. Pure functions and the whole source run under Luau with injected
--    decoder/hs/io/os. tests/run.sh includes a real Lua 5.4 parse using
--    uv run --no-project --with lupa python (lupa.lua54); missing tools fail
--    loudly. One file, common Lua/Luau syntax, no new top-level effects.
-- 6. Wrong types count as absent, including every nested value. A source
--    failure gets one retry after 0.5 s before clearing; events cannot shorten
--    that delay. Names sort lexically; duplicate names use the lowest
--    configuration identifier's look. JSON escaping is ours, UTF-8 unchanged.

local M = {}

local hyper = { "ctrl", "alt", "cmd" }

-- Shared constants: nothing below spells a chord or a path twice.
M.config = {
  hotkey = { mods = hyper, key = "a" },
  -- The plugin's own binds (window.luau ATTENTION_KEY, HEAD_KEY and the
  -- agent-layer chords).
  next = { mods = { "alt", "cmd" }, key = "j" },
  head = { mods = hyper, key = "j" },
  -- kanata push-msg -> plugin chord. "agent:next" is Hyper+A's own action.
  messages = {
    ["agent:prev"] = { mods = hyper, key = "k" },
    ["agent:back"] = { mods = hyper, key = "h" },
    ["agent:dismiss"] = { mods = hyper, key = "n" },
    ["agent:roster"] = { mods = hyper, key = "m" },
    ["agent:marker:1"] = { mods = hyper, key = "1" },
    ["agent:marker:2"] = { mods = hyper, key = "2" },
    ["agent:marker:3"] = { mods = hyper, key = "3" },
    ["agent:marker:4"] = { mods = hyper, key = "4" },
    ["agent:marker:5"] = { mods = hyper, key = "5" },
  },
  kanata_host = "127.0.0.1",
  kanata_port = 5829, -- com.jtroo.kanata runs with -p 5829
  reconnect_every = 5, -- seconds between "is the kanata link up" checks
  tern_path = "/Applications/Tern.app",
  url_event = "simul",
  schema = 2,
  stale_after = 180, -- seconds; the plugin rewrites the file every 60 s
  focus = "auto", -- true: always read macOS; false: another tool owns focus
  focus_gate_every = 5,
  focus_read_every = 60,
  focus_retry_after = 0.5,
  poll_interval = 0.05, -- seconds between "is Tern frontmost yet" checks
  poll_timeout = 1.5, -- give up waiting for Tern after this long
  key_delay = 10000, -- microseconds between key down and key up
}

local function state_file()
  local dir = os.getenv("SIMUL_STATE")
  if not dir or dir == "" then
    local xdg = os.getenv("XDG_STATE_HOME")
    if xdg and xdg ~= "" then
      dir = xdg .. "/simul"
    else
      dir = (os.getenv("HOME") or "") .. "/.local/state/simul"
    end
  end
  return dir .. "/attention.json"
end
M.state_file = state_file

-- All focus console text lives here. Parsers return stable reason keys.
M.text = {
  closed = "Focus: gate closed",
  readable = "Focus: gate open; macOS files readable",
  unreadable = "Focus: gate open; macOS files unreadable; check Hammerspoon Full Disk Access",
  stopped = "Focus: stopped after error; %s",
  assertions_unreadable = "Focus: cannot name the Focus; assertions: unreadable",
  configurations_unreadable = "Focus: cannot name the Focus; configurations: unreadable",
  assertions_json = "Focus: cannot name the Focus; assertions: invalid JSON",
  configurations_json = "Focus: cannot name the Focus; configurations: invalid JSON",
  assertions_shape = "Focus: cannot name the Focus; assertions: missing data store",
  configurations_shape = "Focus: cannot name the Focus; configurations: missing modeConfigurations",
  assertions_identifier = "Focus: cannot name the Focus; assertions: missing Focus identifier",
  assertions_unknown = "Focus: cannot name the Focus; assertions: unknown Focus identifier",
  assertions_name = "Focus: cannot name the Focus; assertions: Focus has no name",
  home_missing = "HOME is missing",
  path_missing = "no output path",
  waiting = "Focus: waiting for the export folder; checking every 5 seconds",
}
local FOCUS_AUTO = M.config.focus

-- Pure focus parsing. JSON nulls (including userdata) and wrong types are
-- absent; do not coerce values from another macOS version into names.
local function object(value)
  if type(value) ~= "table" then return nil end
  for key in pairs(value) do
    if type(key) ~= "string" then return nil end
  end
  return value
end

local function array(value)
  if type(value) ~= "table" then return nil end
  local n = #value
  for key in pairs(value) do
    if type(key) ~= "number" or key < 1 or key > n or key % 1 ~= 0 then return nil end
  end
  return value
end

local function name(value)
  if type(value) == "string" and value ~= "" then return value end
  return nil
end

local function finite(value)
  return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

local function store(value)
  local root = object(value)
  local data = root and array(root.data)
  return data and object(data[1])
end

local function decode(text, decoder)
  if type(text) ~= "string" then return nil, "unreadable" end
  local ok, value = pcall(decoder, text)
  if not ok or value == nil then return nil, "json" end
  return value
end

function M.focus_parse(assertions, configurations)
  local config = store(configurations)
  local modes = config and object(config.modeConfigurations)
  if not modes then return { error = "configurations_shape" } end
  local result = { modes = {}, looks = {} }
  local identifiers, seen = {}, {}
  for id in pairs(modes) do table.insert(identifiers, id) end
  table.sort(identifiers)
  for _, id in ipairs(identifiers) do
    local entry = object(modes[id])
    local mode = entry and object(entry.mode)
    local label = mode and name(mode.name)
    if label and not seen[label] then
      seen[label] = true
      table.insert(result.modes, label)
      -- A mode Apple draws with its own glyph names it in
      -- symbolDescriptorImageName (Reduce Interruptions: "_gm", the Apple
      -- Intelligence mark); symbolImageName then holds a stand-in moon.
      local symbol = name(mode.symbolDescriptorImageName) or name(mode.symbolImageName)
      local tint = name(mode.tintColorName)
      if symbol or tint then result.looks[label] = { symbol = symbol, tint = tint } end
    end
  end
  table.sort(result.modes)
  local assertion = store(assertions)
  if not assertion then
    result.error = "assertions_shape"
    return result
  end
  local records = array(assertion.storeAssertionRecords) or {}
  local latest, timestamp
  for _, value in ipairs(records) do
    local record = object(value)
    if record then
      local date = record.assertionStartDateTimestamp
      if not finite(date) then date = -math.huge end
      if not latest or date > timestamp then
        latest, timestamp = record, date
      end
    end
  end
  if latest then
    local details = object(latest.assertionDetails)
    local id = details and name(details.assertionDetailsModeIdentifier)
    local entry = id and object(modes[id])
    local mode = entry and object(entry.mode)
    if not id then result.error = "assertions_identifier"
    elseif not entry then result.error = "assertions_unknown"
    elseif not mode or not name(mode.name) then result.error = "assertions_name"
    else result.mode = mode.name end
  end
  return result
end

function M.focus_parse_text(assertions, configurations, decoder)
  local a, ae = decode(assertions, decoder)
  local c, ce = decode(configurations, decoder)
  local result = M.focus_parse(a, c)
  if ce then result.error = "configurations_" .. ce
  elseif ae then result.error = "assertions_" .. ae end
  result.unreadable = ae == "unreadable" or ce == "unreadable"
  return result
end

local FOCUS_BY = "simul-hammerspoon"

local function focus_owned(by)
  return by == FOCUS_BY
end

local function quote(value)
  local escaped = value:gsub('[%z\1-\31"\\]', function(char)
    if char == '"' then return '\\"' end
    if char == "\\" then return "\\\\" end
    return string.format("\\u%04x", string.byte(char))
  end)
  return '"' .. escaped .. '"'
end

-- The bytes written on the Mac, independent of hs.json.encode's table rules.
function M.focus_text(value, at)
  local fields = { '"version":1', '"mode":' .. (value.mode and quote(value.mode) or "null") }
  if value.modes then
    local modes = {}
    for _, label in ipairs(value.modes) do table.insert(modes, quote(label)) end
    table.insert(fields, '"modes":[' .. table.concat(modes, ",") .. "]")
  end
  if value.looks then
    local names, looks = {}, {}
    for label in pairs(value.looks) do table.insert(names, label) end
    table.sort(names)
    for _, label in ipairs(names) do
      local look, parts = value.looks[label], {}
      if look.symbol then table.insert(parts, '"symbol":' .. quote(look.symbol)) end
      if look.tint then table.insert(parts, '"tint":' .. quote(look.tint)) end
      table.insert(looks, quote(label) .. ":{" .. table.concat(parts, ",") .. "}")
    end
    table.insert(fields, '"looks":{' .. table.concat(looks, ",") .. "}")
  end
  table.insert(fields, '"at":' .. tostring(at))
  table.insert(fields, '"by":' .. quote(FOCUS_BY))
  return "{" .. table.concat(fields, ",") .. "}\n"
end

-- Read only the contract's usable values; never carry areas into a mode write.
function M.focus_snapshot(raw)
  raw = object(raw)
  if not raw or raw.version ~= 1 then return nil end
  local result = { mode = name(raw.mode) }
  local modes = array(raw.modes)
  if modes then
    result.modes = {}
    local seen = {}
    for _, label in ipairs(modes) do
      if name(label) and not seen[label] then
        seen[label] = true
        table.insert(result.modes, label)
      end
    end
  end
  local looks = object(raw.looks)
  if looks then
    result.looks = {}
    for label, value in pairs(looks) do
      local look = object(value)
      if name(label) and look then
        local symbol, tint = name(look.symbol), name(look.tint)
        if symbol or tint then result.looks[label] = { symbol = symbol, tint = tint } end
      end
    end
  end
  return result
end

function M.focus_path(getenv)
  local dir = getenv("XDG_STATE_HOME")
  if not dir or dir == "" then
    local home = getenv("HOME")
    if not home or home == "" then return nil end
    dir = home .. "/.local/state"
  end
  return dir .. "/agent-areas/focus.json"
end

-- fs is the small native file API, also supplied by the tests.
function M.focus_atomic(path, text, fs)
  local folder = assert(path:match("^(.*)/[^/]+$"), "focus path has no folder")
  local prefix = folder:sub(1, 1) == "/" and "/" or ""
  for part in folder:gmatch("[^/]+") do
    prefix = prefix .. part
    if fs.mode(prefix) ~= "directory" then assert(fs.mkdir(prefix)) end
    prefix = prefix .. "/"
  end
  local temp = folder .. "/.focus-" .. fs.uuid() .. ".tmp"
  local file
  local ok, err = pcall(function()
    file = assert(fs.open(temp, "w"))
    assert(file:write(text))
    assert(file:close())
    file = nil
    assert(fs.rename(temp, path))
  end)
  if not ok then
    if file then pcall(function() file:close() end) end
    pcall(fs.remove, temp)
    error(err, 0)
  end
end

-- last is the last successful macOS observation, not a failure or our last
-- write. A recovery may restore our own clear, never another writer's value.
function M.focus_observe(state, value, api)
  local signature = M.focus_text(value, 0)
  local first, same = state.last == nil, state.last == signature
  if value.error then
    local failure = value.error .. "\n" .. signature
    if state.failure == failure then return false end
    state.failure = failure
    if state.reason ~= value.error then
      state.reason = value.error
      api.log(M.text[value.error])
    end
  else
    state.failure, state.reason = nil, nil
    state.last = signature
    if same and not state.cleared then return false end
  end
  local raw = object(decode(api.read(api.path), api.decode))
  local existing = M.focus_snapshot(raw)
  if value.error then
    if not existing or not existing.mode or not focus_owned(raw.by) then return false end
    local clear = {
      modes = value.modes or existing.modes,
      looks = value.looks or existing.looks,
    }
    api.write(api.path, M.focus_text(clear, api.now()))
    state.cleared = M.focus_text(clear, 0)
    return true
  end
  local cleared = state.cleared
  state.cleared = nil
  if cleared and (same or first) then
    if not existing or not focus_owned(raw.by) or M.focus_text(existing, 0) ~= cleared then return false end
    if signature == cleared then return false end
  elseif first and existing and M.focus_text(existing, 0) == M.focus_text(value, 0) then
    return false
  end
  api.write(api.path, M.focus_text(value, api.now()))
  return true
end

-- A failed read/parse/name lookup is not a new focus until the delayed retry.
-- The lifecycle owns that timer; this function never creates hidden resources.
function M.focus_sample(state, api, confirmed)
  local value = M.focus_parse_text(api.read(api.assertions), api.read(api.configurations), api.decode)
  if value.error and not confirmed then return "retry" end
  api.status(value.unreadable == true)
  return M.focus_observe(state, value, api)
end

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
    sandbox_pids[pid] = not ok or args:find("--control /tmp/tern-sandbox/", 1, true) ~= nil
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
  return front ~= nil and front:bundleID() == tern_bundle_id() and not tern_is_sandbox(front)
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

-- Posts `chord` to Tern, bringing Tern forward first when another app is in
-- front. The plugin decides what the chord means from its live state.
function M.send(chord, source)
  if tern_is_frontmost() then
    post(chord)
    return true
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
      post(chord)
    elseif hs.timer.secondsSinceEpoch() >= deadline then
      stop_poll()
      dbg("%s: Tern did not become frontmost in time", tostring(source))
    end
  end)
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

local function connect_kanata()
  if M.kanata and M.kanata:connected() then
    return
  end
  if M.kanata then
    M.kanata:disconnect()
  end
  M.kanata = hs.socket.new(function(data)
    on_kanata_line(data)
    if M.kanata then
      M.kanata:read("\n")
    end
  end)
  M.kanata:connect(M.config.kanata_host, M.config.kanata_port, function()
    dbg("kanata: connected")
    M.kanata:read("\n")
  end)
end

-- Focus lifecycle. All native resources live on M, including one-shot timers.
local source_resources = { "focus_source_watch", "focus_source_timer", "focus_initial_timer", "focus_retry_timer" }
local gate_resources = { "focus_export_watch", "focus_gate_timer" }

local function focus_stop_resources(fields)
  for _, field in ipairs(fields) do
    local resource = M[field]
    M[field] = nil
    if resource then pcall(function() resource:stop() end) end
  end
end

local function focus_stop_source()
  M.focus_open = false
  M.focus_generation = (M.focus_generation or 0) + 1
  focus_stop_resources(source_resources)
  M.focus_state, M.focus_api = nil, nil
end

function M.focus_stop()
  M.focus_running = false
  focus_stop_source()
  focus_stop_resources(gate_resources)
end

local function focus_safe(fn)
  local ok, err = pcall(fn)
  if not ok then
    M.focus_stop()
    pcall(function() M.log.e(string.format(M.text.stopped, tostring(err))) end)
  end
end

local function focus_status(status)
  if M.focus_status == status then return end
  M.focus_status = status
  M.log.i(M.text[status])
end

function M.focus_gate(setting, state, now, stale_after)
  if setting == true then return true end
  if setting ~= FOCUS_AUTO then return false end
  return type(state) == "table" and state.schema == 2 and state.live == true
    and type(state.focus) == "table" and finite(state.at) and now - state.at <= stale_after
end

local function focus_read_file(path)
  local file
  local ok, text = pcall(function()
    file = io.open(path, "r")
    if not file then return nil end
    return file:read("a")
  end)
  if file then pcall(function() file:close() end) end
  if ok and type(text) == "string" then return text end
  return nil
end

local function focus_api()
  local home = name(os.getenv("HOME"))
  if not home then error(M.text.home_missing, 0) end
  local folder = home .. "/Library/DoNotDisturb/DB"
  local fs = {
    mode = function(path) return hs.fs.attributes(path, "mode") end,
    mkdir = function(path) return hs.fs.mkdir(path) end,
    uuid = function() return hs.host.uuid() end,
    open = function(path, mode) return io.open(path, mode) end,
    rename = function(from, to) return os.rename(from, to) end,
    remove = function(path) return os.remove(path) end,
  }
  local path = M.focus_path(os.getenv)
  if not path then error(M.text.path_missing, 0) end
  return {
    folder = folder, path = path,
    assertions = folder .. "/Assertions.json", configurations = folder .. "/ModeConfigurations.json",
    read = focus_read_file, decode = hs.json.decode, now = os.time,
    write = function(path, text) M.focus_atomic(path, text, fs) end,
    log = function(line) M.log.i(line) end,
    status = function(unreadable) focus_status(unreadable and "unreadable" or "readable") end,
  }
end

local focus_update_gate

local function focus_look(generation, confirmed)
  if not M.focus_running or generation ~= M.focus_generation then return end
  focus_update_gate()
  if not M.focus_open or generation ~= M.focus_generation then return end
  if M.focus_retry_timer then return end -- events cannot shorten the retry
  if M.focus_sample(M.focus_state, M.focus_api, confirmed) == "retry" then
    M.focus_retry_timer = hs.timer.doAfter(M.config.focus_retry_after, function()
      focus_safe(function()
        if generation ~= M.focus_generation then return end
        M.focus_retry_timer = nil
        focus_look(generation, true)
      end)
    end)
  end
end

local function focus_open_source()
  M.focus_api, M.focus_state = focus_api(), {}
  M.focus_open = true
  local generation = M.focus_generation
  local look = function() focus_safe(function() focus_look(generation, false) end) end
  M.focus_source_watch = hs.pathwatcher.new(M.focus_api.folder, look)
  M.focus_source_watch:start()
  M.focus_source_timer = hs.timer.doEvery(M.config.focus_read_every, look)
  -- A gate check reads only attention.json. The next run-loop turn does the
  -- first macOS read, even when the gate timer discovered the open gate.
  M.focus_initial_timer = hs.timer.doAfter(0, function()
    focus_safe(function()
      if generation ~= M.focus_generation then return end
      M.focus_initial_timer = nil
      focus_look(generation, false)
    end)
  end)
end

local function focus_watch_export()
  if M.focus_export_watch then return end
  local folder = state_file():match("^(.*)/[^/]+$")
  if hs.fs.attributes(folder, "mode") ~= "directory" then
    if not M.focus_waiting then
      M.focus_waiting = true
      M.log.i(M.text.waiting)
    end
    return
  end
  M.focus_export_watch = hs.pathwatcher.new(folder, function() focus_safe(focus_update_gate) end)
  M.focus_export_watch:start()
end

focus_update_gate = function()
  if not M.focus_running then return end
  local state
  if M.config.focus == FOCUS_AUTO then
    focus_watch_export()
    state = decode(focus_read_file(state_file()), hs.json.decode)
  else
    focus_stop_resources(gate_resources)
  end
  local open = M.focus_gate(M.config.focus, state, os.time(), M.config.stale_after)
  if open then
    if not M.focus_open then focus_open_source() end
  else
    if M.focus_open then focus_stop_source() end
    focus_status("closed")
  end
end

function M.focus_start()
  M.focus_running, M.focus_status, M.focus_waiting = true, nil, false
  if M.config.focus == FOCUS_AUTO then
    local check = function() focus_safe(focus_update_gate) end
    M.focus_gate_timer = hs.timer.doEvery(M.config.focus_gate_every, check)
  end
  focus_update_gate()
end

function M.stop()
  pcall(M.focus_stop)
  stop_poll()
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
  focus_safe(M.focus_start)
  return M
end

return M
