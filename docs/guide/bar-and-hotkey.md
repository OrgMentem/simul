# The bar item and the hotkey

One window (the one that holds a lease in `tern.kv`; the others stay quiet)
always writes
`${XDG_STATE_HOME:-~/.local/state}/simul/attention.json` (kv `export_dir`
overrides it), schema 2:

```json
{"schema":2,"live":true,"at":1760500000,
 "queue":[{"pane":123,"project":"simul","title":"Fix the cache drain","state":"expiring","deadline":1760500060,"ttl":300,"since":1760499900,"seen":false},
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
`sketchybar --trigger simul_changed`, when an agent joins or leaves the
queue, its title, state or deadline changes, you see it, or `active` changes,
and at least once a minute as a heartbeat: readers compute colours from
`deadline`, and treat a file whose `at` is over 3 minutes old as stale (its
window stopped polling). A change of `active` is written the moment the focus
moves (a jump, or Tern's `focus` event), not at the next poll. When no window
is left the host half writes `"live":false` so the bar hides.

- **SketchyBar item** (`sketchybar/items/simul.sh` and
  `sketchybar/plugins/simul.sh`): one pill left of the notch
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
  `simul_changed`, on wake, on `front_app_switched` (the name depends on
  the front app; other runs ask `lsappinfo`), and on a timer that it sets
  itself: each run sets `update_freq` to the seconds until the next change you
  can see (a line losing a whole point, a cache turning red or cold, the named
  agent's minutes, the file going stale), and to 0 while the pill is hidden. A
  warm 1-hour cache wakes it every 4 minutes; a queue of cold or unknown agents
  only on the writer's heartbeat. Each run sets every marker in one `sketchybar`
  call. Heights are whole points and the minutes have a fixed width, so a run
  redraws at most a few 3-point lines without a new layout. Only an agent that
  joins or leaves the queue, or a new name, moves the other items.
- **Hotkey** (`hammerspoon/simul.lua`): Hyper+a (⌃⌥⌘a) in every app.
  Outside Tern, if the file says the queue is empty or stale, it does nothing.
  Otherwise it brings Tern forward and sends ⌃⌥⌘j, which Simul binds to
  `attention-head`: the first agent in the queue. Inside Tern it sends ⌥⌘j,
  Simul's `next-attention` key, so pressing it again cycles. The bar item
  opens `hammerspoon://simul` to do the same thing.
  The chords are in `M.config`. The hotkey and kanata layer ignore Tern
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

## Load the Hammerspoon module

The module stays self-contained: load it with `require("simul")` with its
folder on `package.path`, or with `loadfile` on its full path. The path depends
on how Tern got the plugin:

| Install | `simul.lua` is at |
| --- | --- |
| `tern plugin install SRC` | `<tern plugin dir>/simul/hammerspoon/simul.lua`; on macOS `tern plugin dir` is `~/Library/Application Support/Tern/plugins` |
| `tern plugin link DIR` | `DIR/hammerspoon/simul.lua` |
| `tools/tern-release` (the author's release tool) | `~/.local/share/tern-plugins/simul/current/hammerspoon/simul.lua` |

For example, in `~/.hammerspoon/init.lua` after `tern plugin install`:

```lua
local home = assert(os.getenv("HOME"))
local file = home .. "/Library/Application Support/Tern/plugins/simul/hammerspoon/simul.lua"
local simul = assert(loadfile(file))()
simul.config.focus = "auto"
simul.start()
```

Hammerspoon reads the file when it loads its config: after a new install of
the plugin, reload Hammerspoon (`open -g hammerspoon://reload`, or its menu).

## Hammerspoon writes the focus file

For Focus setup and troubleshooting, see [Follow the Mac's Focus](areas-and-focus.md#follow-the-macs-focus).

