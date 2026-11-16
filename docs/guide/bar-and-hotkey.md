# The bar item and the hotkey

One window (the one that holds a lease in `tern.kv`; the others stay quiet)
always writes
`${XDG_STATE_HOME:-~/.local/state}/agent-radar/attention.json` (kv `export_dir`
overrides it), schema 2:

```json
{"schema":2,"live":true,"at":1760500000,
 "queue":[{"pane":123,"project":"agent-radar","title":"Fix the cache drain","state":"expiring","deadline":1760500060,"ttl":300,"since":1760499900,"seen":false},
          {"pane":124,"project":"web","title":null,"state":"cold","deadline":1760499000,"ttl":300,"since":1760498000,"seen":true}],
 "active":124}
```

`queue` lists every agent that needs you, in queue order; the first entry is
the head. It is empty when nothing needs you. `title` is the session title, null
when the agent's name only repeats its project or program. `deadline` and `ttl`
are null while the lifetime is unknown. `seen` is true once you have seen the
agent since it began to wait or finished its turn: a window has its pane
focused, or had it focused since then, and Tern's own alert for it is gone.
Tern keeps that alert on a turn that ended behind another app, even in the
focused pane, until you look; a file without `seen` reads as not seen.
`active` is the pane of the queued agent you are on (the focused pane of the
window that writes the file), null when that pane is not in the queue. The
file is replaced atomically, followed by
`sketchybar --trigger agent_radar_changed`, when an agent joins or leaves the
queue, its title, state or deadline changes, you see it, or `active` changes,
and at least once a minute as a heartbeat: readers compute colours from
`deadline`, and treat a file whose `at` is over 3 minutes old as stale (its
window stopped polling). A change of `active` is written the moment the focus
moves (a jump, or Tern's `focus` event), not at the next poll. When no window
is left the host half writes `"live":false` so the bar hides.

- **SketchyBar item** (`sketchybar/items/agent_radar.sh` and
  `sketchybar/plugins/agent_radar.sh`): one pill left of the notch
  (`position=q`, the left-of-notch slot of the fork this was built on; use
  `left` or `right` on stock SketchyBar). From the notch outwards: one marker
  per agent in the queue, the head hard against the notch, then `+n` for the
  agents left out, then a name. A marker is a vertical line that
  **drains** with the remaining fraction of its agent's lifetime: amber while
  the cache is warm or unknown, red in the last quarter. A cold agent is a grey
  dot. A marker you have seen is dimmed (the line at 35 % opacity, the dot at
  50 %), so the agents you have not seen yet stand out; it keeps its place in
  the queue. At most 6 lines and 3 dots show; the gaps between markers are equal.
  The marker of the agent you are on has a 1-point white outline.
  The name follows the outline while Tern is the front app: it names the agent
  you are on, so moving between agents renames the pill at once. In another app,
  or on a pane that is not in the queue, it names the head, which is where
  Hyper+A goes from another app. It is the project, cut to 16 characters, or the
  session title when another agent that is not cold needs you in the same
  project. The named agent's minutes left follow its name in the last quarter of
  its lifetime; a cold named agent greys the name. It hides only when the queue
  is empty or the file is stale or missing; it does not hide while Tern is the
  front app. A click does what the hotkey does. Copy both scripts next to your
  other items and plugins, source the item script from `sketchybarrc`, and have
  `jq` installed. The item uses `updates=on`, because a hidden `when_shown` item
  never runs again. It tells showy-quota to re-plan its notch layout
  (`showy_quota_layout`) only when the pill appears, disappears or changes
  width; a new name can change the width.

  **Redraw cost.** Each marker is its own small window. The script runs on
  `agent_radar_changed`, on wake, on `front_app_switched` (the name depends on
  the front app; other runs ask `lsappinfo`), and on a timer that it sets
  itself: each run sets `update_freq` to the seconds until the next change you
  can see (a line losing a whole point, a cache turning red or cold, the named
  agent's minutes, the file going stale), and to 0 while the pill is hidden. A
  warm 1-hour cache wakes it every 4 minutes; a queue of cold or unknown agents
  only on the writer's heartbeat. Each run sets every marker in one `sketchybar`
  call. Heights are whole points and the minutes have a fixed width, so a run
  redraws at most a few 3-point lines without a new layout. Only an agent that
  joins or leaves the queue, or a new name, moves the other items.
- **Hotkey** (`hammerspoon/agent_radar.lua`): Hyper+a (⌃⌥⌘a) in every app.
  Outside Tern, if the file says the queue is empty or stale, it does nothing.
  Otherwise it brings Tern forward and sends ⌃⌥⌘j, which Agent Radar binds to
  `attention-head`: the head of the queue. Inside Tern it sends ⌥⌘j, Agent
  Radar's own `next-attention` key, so pressing it again cycles. `hammerspoon://agent-radar` does what the hotkey does (the
  bar item's click uses it). Put the folder on `package.path` and call
  `require("agent_radar").start()` from `~/.hammerspoon/init.lua`. The chords sit
  in one `M.config` table at the top. The hotkey and kanata layer ignore Tern
  sandbox processes, even when a sandbox is frontmost. They check each pid's
  command line once with `ps`; `--control /tmp/tern-sandbox/` marks a sandbox.
  An unreadable command line also excludes that process from hotkey targets.
- **kanata agent layer** (optional): hold `a` and press a right-hand key.
  Each key sends a kanata `push-msg`; the Hammerspoon module is a client of
  kanata's TCP server (`127.0.0.1:5829`, `M.config.kanata_port`), brings Tern
  forward and posts the chord above. It connects again every 5 seconds after
  kanata restarts.

  | Key | Message | Command |
  | --- | --- | --- |
  | `p` `o` `i` `u` `y` | `agent:marker:1` … `5` | Marker 1 to 5, right to left as on the bar |
  | `j` / `k` | `agent:next` / `agent:prev` | Next (what Hyper+a does) / previous in the queue |
  | `h` | `agent:back` | The agent you were on before |
  | `n` | `agent:dismiss` | Dismiss this agent, go to the next |
  | `m` | `agent:roster` | The roster |

## Hammerspoon writes the focus file

The same module can report the Mac's Focus name, known Focus names and their looks.
It never changes the Mac's Focus or writes the areas file.
Radar still reads only the agent-areas files.

Set `radar.config.focus` before `radar.start()`:

| Value | Behaviour |
| --- | --- |
| `"auto"` (default) | Follow the fresh, live export's `focus` key. The export is always on; **Show areas (experimental)** must be on. |
| `true` | Read macOS without waiting for the export's `focus` key. |
| `false` | Do not read macOS, start focus watchers or timers, or write the focus file. Use this with another writer. |

The original kanata reconnect timer still runs with `false`.
With `"auto"` and the row off, only the export watcher and gate timer remain.
The watcher waits if the export folder does not exist.
The timer checks every five seconds and starts the watcher when the folder appears.
It can open the gate from `attention.json` without a watcher event.
Neither reads a macOS file while the gate is closed.
Once per start, a missing export folder prints:

```text
Focus: waiting for the export folder; checking every 5 seconds
```

The closed line follows it. The timer keeps running while the folder is absent.

**Missing-folder decision (brief 3b).** Hammerspoon's
[`new`, lines 122–153](https://github.com/Hammerspoon/hammerspoon/blob/b03d628f792eb88188962643c32a490f1174c10d/extensions/pathwatcher/libpathwatcher.m#L122-L153)
returns a watcher object without an existence check or a check of `FSEventStreamCreate`.
Its [`start`, lines 165–175](https://github.com/Hammerspoon/hammerspoon/blob/b03d628f792eb88188962643c32a490f1174c10d/extensions/pathwatcher/libpathwatcher.m#L165-L175)
returns that object and ignores `FSEventStreamStart`'s result.
Neither wrapper turns a missing path into a Lua error or `nil`.
This does not prove that the native stream watches a missing folder.
Apple's [`FSEventStreamCreate` documentation](https://developer.apple.com/documentation/coreservices/1443980-fseventstreamcreate)
and SDK `FSEvents.h:747–775` describe directory roots and allow a `NULL` result.
[`FSEventStreamStart`](https://developer.apple.com/documentation/coreservices/1448000-fseventstreamstart),
SDK lines 1263–1282, can return false and recommends a scan fallback.
Neither specifies event delivery for a root that does not yet exist.
Apple's [guide, “Handling Events”](https://developer.apple.com/library/archive/documentation/Darwin/Conceptual/FSEvents_ProgGuide/UsingtheFSEventsFramework/UsingtheFSEventsFramework.html)
requires a rescan when a watched root disappears; `WatchRoot` is not a promise about a missing initial root.
A native FSEvents probe on this Mac, using only a temporary folder and Hammerspoon's flags,
returned a non-NULL stream and true from Start with the folder absent and present.
It did not test event delivery or run Hammerspoon.
The hook therefore waits before constructing the watcher and keeps the gate timer independent of events.
The lifecycle fake returns a watcher from both calls, as Hammerspoon does.
Its missing-folder case creates the folder and export without delivering any event.

If Radar uses a custom export folder, set `AGENT_RADAR_STATE` for Hammerspoon
to that folder too.

The module stays self-contained: load it with `require("agent_radar")` with its
folder on `package.path`, or with `loadfile` on its full path. The path depends
on how Tern got the plugin:

| Install | `agent_radar.lua` is at |
| --- | --- |
| `tern plugin install SRC` | `<tern plugin dir>/agent-radar/hammerspoon/agent_radar.lua`; on macOS `tern plugin dir` is `~/Library/Application Support/Tern/plugins` |
| `tern plugin link DIR` | `DIR/hammerspoon/agent_radar.lua` |
| `tools/tern-release` (the author's release tool) | `~/.local/share/tern-plugins/agent-radar/current/hammerspoon/agent_radar.lua` |

For example, in `~/.hammerspoon/init.lua` after `tern plugin install`:

```lua
local home = assert(os.getenv("HOME"))
local file = home .. "/Library/Application Support/Tern/plugins/agent-radar/hammerspoon/agent_radar.lua"
local radar = assert(loadfile(file))()
radar.config.focus = "auto"
radar.start()
```

Hammerspoon reads the file when it loads its config: after a new install of
the plugin, reload Hammerspoon (`open -g hammerspoon://reload`, or its menu).
The installed path was checked on 2026-11-15 with `tern plugin install` into a
scratch Tern config folder.

Hammerspoon needs **Full Disk Access** to read
`~/Library/DoNotDisturb/DB/Assertions.json` and `ModeConfigurations.json`.
The module checks permission only with an open gate.
Its three console lines, each printed once per state change, are:

```text
Focus: gate closed
Focus: gate open; macOS files readable
Focus: gate open; macOS files unreadable; check Hammerspoon Full Disk Access
```

Readable files can still contain unusable data.
A separate `Focus: cannot name the Focus; ...` line identifies the failing file,
invalid JSON, missing store, unknown identifier, missing identifier or missing name.
Each reason prints once until the reason changes or a good read resets it.
The hook retries once after 0.5 seconds before it accepts a source failure.
It then clears a named file only when `by` is `agent-radar-hammerspoon`.
Radar follows that clear as **all**.
If another tool owns the file, that file and Radar's view stay unchanged.
When the source list is unavailable, the clear keeps the file's known Focus names and looks.

The file is `${XDG_STATE_HOME:-$HOME/.local/state}/agent-areas/focus.json`.
The hook creates missing parent folders, writes a temporary file beside it,
and renames the temporary file over it.
It writes only when the source Focus, list or look changes.
A reload first compares the existing file, ignoring `at` and `by`.
After that, another writer's value stays until macOS changes.
A source failure keeps the last good observation.
Recovery restores only a file this hook cleared and still owns.
This includes a failed first look after a reload.
A closed gate leaves the file untouched.

### Use another tool

Set the Hammerspoon hook to `false` before using another writer.
These commands use the agent-areas primitive:

```sh
agent-areas focus mode Work --by my-hook
agent-areas focus mode --clear
```

A tool can also write this format:

```json
{"version":1,"mode":"Work","modes":["Work","Personal"],"looks":{"Work":{"symbol":"briefcase.fill","tint":"systemBlueColor"}},"at":1794450000,"by":"my-hook"}
```

`mode` is the exact Focus name, or `null` or absent for no Focus.
`modes` lists known names; `looks` maps names to optional `symbol` and `tint` strings.
`at` is Unix seconds; `by` identifies the writer.
A writer of `mode` must omit `areas`.
If it cannot supply `modes` or `looks`, it keeps those values from the existing file.
Every writer uses a temporary file in the same folder and a rename.
There is no lock: the last writer wins.

### For the user: check the released hook

These are manual checks, not steps the test suite performs.
With no setup, **Show areas (experimental)** is off and every agent stays visible.
Radar creates neither an areas file nor a focus file just by loading.
Before turning on the two switches below, open settings › Areas.
Add your projects folder in **add an area: ~/… or /…**, then press Return.
Radar creates `~/.config/agent-areas/areas.json`; the first folder is the area's projects folder.
After the hook supplies Focus names, settings › Focus maps each Focus to the areas you want to show.

1. After the release, reload Hammerspoon with **Show areas (experimental)** off.
   The console should show `Focus: gate closed`.
   If the export folder does not exist, the waiting line above appears first.
   Hyper+A, the URL and the kanata layer should work as before.
   Turn on **Show areas (experimental)** in General.
   Expect the readable or unreadable line above.
   Normally the export takes one three-second poll and the watcher reacts in about one second.
   Without watcher delivery, allow five seconds after the export changes, plus 0.5 seconds for a failed-read retry.
3. If the line says unreadable, give Hammerspoon Full Disk Access in System Settings.
   Reload Hammerspoon.
   Confirm the readable line before continuing.
4. Turn a Focus on with the Mac's own controls.
   Check `focus.json` for its exact name, the sorted names, their looks,
   a current Unix `at`, and `"by":"agent-radar-hammerspoon"`.
   The file must have no `areas`.
   Expect about one second after the Mac changes its files, or 60 seconds through the safety timer.
   A failed read adds 0.5 seconds.
5. Open Radar's find field.
   Within its next normal three-second poll, find should show the Focus and its badge.
   With mappings, Radar should show the areas that list the Focus.
   Without a mapping, the Focus shows everything.
   Turn the Focus off and confirm **all** with no Focus name.
6. Repeat the on/off check from the iPhone with Apple's Focus sharing on.
   Count the delay only after the change reaches the Mac; this hook cannot bound Apple's sync.
7. Let a schedule turn a Focus on.
   Repeat with a place or automation if you use one.
   Confirm that the Mac writes an assertion and that the hook reports the same name.
   The hook deliberately does not guess activation from configured triggers.
8. Turn **Show areas (experimental)** off.
   Expect the closed line after the export changes: normally about one second, at most five seconds through the gate check.
   No further macOS read or focus write should occur.
   If the export stops without an off event, the gate closes within five seconds after `at` becomes 180 seconds old.
   To stop even the gate timer and export watcher, set `radar.config.focus = false` before `radar.start()` and reload Hammerspoon.
   The jump bindings still work. The areas file and focus file stay on disk.

These delays assume an awake Mac and a running event loop.
Allow about four seconds from a delivered Mac file change to Radar's next poll,
or about 64 seconds with the safety timer and a failed-read retry.
Sleep, app suspension, disk faults and device sync have no finite bound.

**Not proved on the user's devices:** manual and synced assertions, scheduled,
place-based or automated activation, and precedence with two assertions.
The actual `hs.json.decode` representation of both files, a permission prompt,
Full Disk Access for Hammerspoon, and delivery of native watcher events also
need the manual checks above.
Tests use hand-written documents and fake native APIs; they never read the real DB.

### Focus hook decisions (brief 2b3)

The matching note is in `hammerspoon/agent_radar.lua`.

1. **Source.** Read `Assertions.json` at
   `data[1].storeAssertionRecords[*].assertionDetails.assertionDetailsModeIdentifier`.
   Map identifiers through `ModeConfigurations.json` at
   `data[1].modeConfigurations[id].mode.name`.
   The greatest numeric `assertionStartDateTimestamp` wins.
   Missing dates sort last; ties keep array order.
   This is our deterministic policy, not a proved Apple precedence rule.
   [Automators post 8](https://talk.automators.fm/t/get-current-focus-mode-via-script/12423/8)
   and [its author's script](https://gist.github.com/drewkerr/0f2b61ce34e2b9e3ce0ec6a92ab05c18)
   infer scheduled focus from clock ranges.
   They do not check weekdays, manual overrides, location, or actual activation.
   Therefore the hook does not infer a mode from `triggers`.
   [macos-focus's source](https://github.com/eugenehp/macos-focus/blob/main/src/macos/database.rs)
   documents numeric Apple-epoch start dates and scheduled assertions.
   It does not establish precedence for two records.
   Manual changes, iPhone sync, schedules, places, automations and overlapping
   assertions still need checks on the user's devices.
2. **Changes.** Watch `~/Library/DoNotDisturb/DB/` and read/compare every 60 seconds
   while the gate is open.
   [Hammerspoon's watcher](https://www.hammerspoon.org/docs/hs.pathwatcher.html)
   [currently requests 0.4-second latency](https://github.com/Hammerspoon/hammerspoon/blob/master/extensions/pathwatcher/libpathwatcher.m).
   Expect about one second after a delivered event, or a 60-second fallback.
   One failed read adds a 0.5-second retry.
   While nothing changes, the safety timer reads two files per minute and writes nothing.
   Device sync, sleep and a busy event loop have no finite bound.
3. **Gate.** `"auto"` requires schema 2, `live == true`, a table `focus`, and a
   numeric `at` no older than `stale_after` (180 seconds).
   Watch the export's folder and read `attention.json` every five seconds.
   Check it again before every source read and retry.
   After the export changes, opening or closing takes event delivery or at most
   five seconds through the safety check.
   Staleness closes within five seconds after the 180-second limit.
   Radar first needs to publish its switch change (normally one three-second poll).
   A closed gate keeps no macOS watcher, source timer or retry, reads no macOS file,
   and writes nothing. The export watcher and gate timer read only `attention.json`.
   `false` starts neither; `true` ignores the export.
4. **Permission.** Print each of the three console states above only when it changes.
   A separate line names a parse/shape error, an unknown identifier or a missing name.
   When the hook cannot name the mode, it clears only its own named focus file, once.
   If it cannot read the list, it keeps the file's modes and looks.
   Radar then shows All. Another writer's file stays unchanged.
5. **Tests.** Pure functions and the whole module run under Luau with fake
   `hs`, `io`, `os` and an injected JSON decoder.
   `tests/run.sh` also parses the final source in real Lua 5.4 through
   `uv run --no-project --with lupa python` (`lupa.lua54`).
   Missing `uv` or lupa fails loudly.
   The module stays one file and uses syntax common to Lua 5.4 and Luau.
6. **Other versions and partial writes.** Every wrong type counts as absent,
   including nested values. A failed source read gets one retry after 0.5 seconds.
   Nothing clears before that retry; intervening events cannot shorten the delay.
   Mode names sort lexically. Duplicate names use the lowest configuration
   identifier's look. The module escapes JSON itself and passes UTF-8 through.
