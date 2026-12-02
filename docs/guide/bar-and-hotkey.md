# The bar item and the hotkey

Use the SketchyBar item to see who needs you outside Tern. Click the item
or press the hotkey to go to an agent.

## Set up SketchyBar

1. Install `jq`.
2. Open the `connectors/sketchybar` folder in the Simul package.
3. Copy `items/simul.sh` and `plugins/simul.sh` into the matching folders in your SketchyBar configuration.
4. On stock SketchyBar, change the item position from `q` to `left` or `right`.
   The `q` position works on forks that support a slot left of the notch.
5. Source the item script from `sketchybarrc`.
6. Load the Hammerspoon module below to enable clicks and the hotkey.

After you update Simul, copy `plugins/simul.sh` again as in step 3.
The old script rejects attention schema 3 and hides the item.

The first marker sits closest to the notch. The bar shows up to six lines and
three dots in queue order. A crew has one marker, for its member that is first
in the queue, as its card in the Agents view. `+n` counts the agents without a marker.

| Marker | Meaning |
| --- | --- |
| Amber line | The cache is warm or its lifetime is unknown. A line shrinks as a known lifetime runs out. |
| Red line | The cache has reached the last quarter of its lifetime. |
| Grey dot | The cache is cold. |
| Dim marker | You have seen the agent. It keeps its place in the queue. |
| White outline | You are on this agent. |

The shortcuts ⌃⌥⌘1 to ⌃⌥⌘5 and the kanata marker keys go to the agent a
marker shows, even when another Tern window supplies the queue or a cache has
gone cold since the bar last drew. When the agent is in another window, that
window comes forward. When the bar is hidden or not installed, the shortcuts
count the queue of the window you press them in.

In Tern, the label names the outlined agent. In another app, or on a pane
outside the queue, it names the first agent. The label shows the project
name, up to 16 characters. It uses the session title when another agent
in the same project needs you and its cache is not cold. Minutes appear in
the last quarter of the named agent's cache lifetime. A grey name means cold.
The item hides when the queue is empty or the attention file is stale or missing.

## Use the hotkey

| Where you press Hyper+A (⌃⌥⌘A) | What happens |
| --- | --- |
| Outside Tern | Bring Tern forward and go to the first agent (⌃⌥⌘J). An empty queue does nothing. When the attention file is stale or missing, Tern still comes forward and decides. An alert says when Tern is not running or does not come forward. |
| Inside Tern | Go to the next agent (⌥⌘J). Press again to cycle through the queue. |

Clicking the item opens `hammerspoon://simul` and performs the same action.

## Load the Hammerspoon module

The module is a template for the hotkey, the bar clicks and the kanata
layer. Simul does not need it, and you can change or drop any binding.
It does not read the Focus: Simul does that itself (see
[Shown spheres and Focus](spheres-and-focus.md)).

For `tern plugin install`, add this to `~/.hammerspoon/init.lua` on macOS:

```lua
local home = assert(os.getenv("HOME"))
local file = home .. "/Library/Application Support/Tern/plugins/simul/connectors/hammerspoon/simul.lua"
local simul = assert(loadfile(file))()
simul.start()
```

For `tern plugin link DIR`, load `DIR/connectors/hammerspoon/simul.lua` instead. If the
module's folder is on `package.path`, you can use `require("simul")`.
For an installation under `~/.local/share/tern-plugins`, load
`~/.local/share/tern-plugins/simul/current/connectors/hammerspoon/simul.lua`.
After installing or replacing the module, choose **Reload Config** in
Hammerspoon or run `open -g hammerspoon://reload`.

## Use the kanata agent layer

If you use kanata, enable its TCP server at `127.0.0.1:5829` and map these
`push-msg` messages on the agent layer. Run kanata as root, for example from
a launchd daemon. The module connects only while every listener on that port
is a root process named `kanata`, because any local user can listen on a free
port and send commands. Hold `a` and press a key:

| Key | Message | Command |
| --- | --- | --- |
| `p` `o` `i` `u` `y` | `agent:marker:1` through `agent:marker:5` | Go to marker 1 through 5, right to left. |
| `j` / `k` | `agent:next` / `agent:prev` | Go to the next or previous agent in the queue. |
| `h` | `agent:back` | Return to the agent you were on. |
| `n` | `agent:dismiss` | Dismiss the current agent and go to the next. |
| `m` | `agent:roster` | Open Simul. |

## Read the attention file

Simul writes `${XDG_STATE_HOME:-~/.local/state}/simul/attention.json`.
One Tern window supplies the queue. Here is a schema 3 example:

```json
{"schema":3,"live":true,"at":1760500000,"window":"main",
 "queue":[{"pane":123,"project":"simul","title":"Fix the cache drain","state":"expiring","deadline":1760500060,"ttl":300,"since":1760499900,"seen":false,"spheres":["tools"]},
          {"pane":124,"project":"web","title":null,"state":"cold","deadline":1760499000,"ttl":300,"since":1760498000,"seen":true,"spheres":[]}],
 "active":124}
```

| Field | Meaning |
| --- | --- |
| `schema` | File format version. |
| `live` | `false` when no Tern window remains. |
| `at` | Time of the last update, in Unix seconds. Treat the file as stale after three minutes. |
| `window` | Name of the Tern window that supplies the queue (`main`, `2`, and so on). Missing when `live` is `false`. |
| `queue` | Agents that need you, in [queue order](../decides/queue.md), with one entry for each crew (its first member in the queue). An empty list means no agent needs you. |
| `active` | Focused pane in the window that supplies the queue, or `null` if that pane is outside the queue. |
| `focus` | The Focus Simul follows: `mode` (its name, or `null`) and `view` (the spheres it shows, or `null` for all). The queue holds only agents in view. |
| `elsewhere` | How many agents that need you are out of view. |
| `pane`, `project` | Tern pane number and project name for a queue entry. |
| `title` | Session title, or `null` if the name repeats the project or program. |
| `state` | Cache state at the time of the update: `warm`, `expiring`, `cold`, or `unknown`. |
| `deadline`, `ttl` | Cache expiry in Unix seconds and cache lifetime in seconds. Both are `null` when the lifetime is unknown. |
| `since` | Time the agent began waiting or finished its turn, in Unix seconds. |
| `seen` | Whether you have seen the agent since then. Treat a missing field as `false`. |
| `queue[].spheres` | An array with the entry's [display sphere](../reference/spheres-file.md#3-which-spheres-hold-a-folder). The array is empty for Other, including Other by hand. |

A focused pane can remain unseen if its turn ended behind another app.
Tern clears its alert when you look. Simul replaces the file atomically
when the queue, an agent's title or cache, a seen marker, or the active
pane changes. It also refreshes the file at least once a minute.
The bar item also writes `bar-markers` beside the file, with mode 600: one
line with the time of the file, the window, and the panes in marker order.
Simul reads it for the marker shortcuts, and the bar removes it when it hides.
Readers can listen for the `simul_changed` SketchyBar event and use
`deadline` to update their own markers between writes.

