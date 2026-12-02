# The bar item and the hotkey

On the Mac, use the SketchyBar item to see who needs you outside Tern. Click the item or press the Hammerspoon hotkey to go to an agent.

## Set up SketchyBar

*Mac only.*

Add the Simul item to SketchyBar to see the [queue](../decides/queue.md) in your menu bar.

1. Install `jq`. SketchyBar looks for it at `/opt/homebrew/bin/jq` or `/usr/bin/jq`.
2. Copy `items/simul.sh` and `plugins/simul.sh` from `connectors/sketchybar` into the matching folders under `~/.config/sketchybar/`. SketchyBar can then load the scripts.
3. If you use standard SketchyBar, change each item position from `q` to `left` or `right` in `items/simul.sh`. Keep `q` if your SketchyBar supports that notch slot.
4. Add this line to `~/.config/sketchybar/sketchybarrc`. It loads the item script.

    ```sh
    source "$HOME/.config/sketchybar/items/simul.sh"
    ```

5. Reload SketchyBar with `sketchybar --reload`. The item appears when an agent needs you.
6. [Load the Hammerspoon module](#load-the-hammerspoon-module). It handles clicks and the hotkey.

When you update Simul, copy the plugin script from the same package so that it can read the attention file.

## Read the markers

*Mac only.*

Read the lines and dots to see which agents need you. Each [crew](crews.md) has one marker for its first agent in the queue.

| Marker | Meaning |
| --- | --- |
| Amber line | The [prompt cache](../concepts/prompt-cache.md) is warm or its lifetime is unknown. A shorter line means less time remains when Simul knows the lifetime. |
| Red line | The cache is in the last quarter of its lifetime. |
| Grey dot | The cache is cold. |
| Dim marker | You have seen the agent. It keeps its place in the queue. |
| White outline | The marker belongs to the focused agent. |

The item shows up to six lines, then up to three dots, in queue order within each set. `+n` counts entries with no marker. With the supplied `q` placement, count from right to left, starting at the notch.

Use the [marker shortcuts](../reference/keys.md#global) to open agents at markers 1 to 5. The shortcuts follow the markers you see, even if a cache has gone cold since the last draw. If another window holds the agent, Tern can bring that window forward. Without the bar, the shortcuts use the queue of the window where you press them.

When Tern is in front, the item names the focused agent if it is in the queue. Otherwise, it names the agent at the first marker. The label usually shows the project name. It can show the session title if another agent from the same project needs you and neither cache is cold. A grey name means the cache is cold. A number shows the minutes left in the last quarter of the cache lifetime.

The item hides when the queue is empty or the attention file is stale or missing.

## Use the hotkey

*Mac only.*

Press Hyper+A (`⌃⌥⌘A`) to go to an agent. Clicking the SketchyBar item opens `hammerspoon://simul` and does the same thing.

- Outside Tern, the hotkey brings Tern forward and goes to the first agent (`⌃⌥⌘j`). It does nothing if a fresh attention file has an empty queue or `live: false`. If the file is stale or missing, Tern comes forward and checks its own queue.
- Inside Tern, the hotkey goes to the next agent (`⌥⌘j`). Press it again to go through the queue.

If the hotkey cannot bring Tern forward, it says **Simul: Tern is not running** or **Simul: Tern did not come to the front**.

## Load the Hammerspoon module

*Mac only.*

Load the optional module for clicks and the hotkey. You can change its bindings. Simul follows [Focus](spheres-and-focus.md) without it.

Hammerspoon must run with Accessibility access. See [Hammerspoon setup](https://www.hammerspoon.org/go/#setup).

1. For `tern plugin install`, add this to `~/.hammerspoon/init.lua`. It loads the module from the installed package.

    ```lua
    local home = assert(os.getenv("HOME"))
    local file = home .. "/Library/Application Support/Tern/plugins/simul/connectors/hammerspoon/simul.lua"
    local simul = assert(loadfile(file))()
    simul.start()
    ```

    For `tern plugin link DIR`, load `DIR/connectors/hammerspoon/simul.lua` instead. If the module's folder is on `package.path`, use `require("simul")`. For an installation under `~/.local/share/tern-plugins`, load `~/.local/share/tern-plugins/simul/current/connectors/hammerspoon/simul.lua`.

2. Choose **Reload Config** in Hammerspoon, or run `open -g hammerspoon://reload`. Hammerspoon loads the changes.
3. With an agent in **Needs you**, press Hyper+A from another app. Tern opens the first agent's pane.

## Use the kanata agent layer

*Mac only.*

Hold `a` and press a mapped key to go to an agent or take an action from another app.

1. Run kanata as root, for example from a launchd daemon. The Hammerspoon module requires all listeners on the port to run as root and have the name `kanata`.
2. Turn on kanata's TCP server at `127.0.0.1:5829`. The module connects to this address.
3. Map `push-msg` messages to the keys on your agent layer. The module uses these messages:

| Key | Message | Result |
| --- | --- | --- |
| `p` `o` `i` `u` `y` | `agent:marker:1` through `agent:marker:5` | Go to marker 1 through 5. |
| `j` | `agent:next` | Do the same as the hotkey. |
| `k` | `agent:prev` | Go to the previous agent in the queue. |
| `h` | `agent:back` | Return to the agent you were on. |
| `n` | `agent:dismiss` | Dismiss the current agent and go to the next if one remains. |
| `m` | `agent:roster` | Open Simul. |

## Read the attention file

Read `attention.json` to use Simul's queue in another program. Simul writes it to `${XDG_STATE_HOME:-~/.local/state}/simul/attention.json` unless you set a different export folder. If you use a different folder, set `SIMUL_STATE` to that folder for SketchyBar and Hammerspoon.

One Tern window supplies the queue. Here is a schema 3 example:

```json
{"schema":3,"live":true,"at":1760500000,"window":"main",
 "queue":[{"pane":123,"project":"simul","title":"Fix the cache drain","state":"expiring","deadline":1760500060,"ttl":300,"since":1760499900,"seen":false,"spheres":["tools"]},
          {"pane":124,"project":"web","title":null,"state":"cold","deadline":1760499000,"ttl":300,"since":1760498000,"seen":true,"spheres":[]}],
 "active":124,"focus":{"mode":"Work","view":["tools"]},"elsewhere":0}
```

| Field | Meaning |
| --- | --- |
| `schema` | File format version: `3`. |
| `live` | `false` when no Tern window supplies the queue. |
| `at` | Time of the last update, in Unix seconds. Treat the file as stale after three minutes. |
| `window` | Name of the Tern window that supplies the queue (`main`, `2` and so on). Simul omits it when `live` is `false`. |
| `queue` | Agents that need you, in [queue order](../decides/queue.md). Each crew contributes its first agent in the queue. An empty array means no agent needs you. |
| `active` | Focused pane in the window that supplies the queue, or `null` if the pane is outside the queue. |
| `focus` | The Focus name in `mode` (`null` for no name), and the spheres it shows in `view` (`null` for all). The queue includes only agents that the Focus shows when Simul follows it. |
| `elsewhere` | Count of Needs you cards outside the spheres that Focus shows. |
| `pane`, `project` | Tern pane number and project name. If Simul does not know the project, `project` holds the agent's name. |
| `title` | Session title, or `null` if the name repeats the project or program. |
| `state` | Cache state at the time of the update: `warm`, `expiring`, `cold` or `unknown`. |
| `deadline`, `ttl` | Cache expiry in Unix seconds and cache lifetime in seconds. Both are `null` when the lifetime is unknown. After a cache reset, `deadline` can be `null` even if `ttl` is known. |
| `since` | Time the agent began waiting or finished its turn, in Unix seconds. |
| `seen` | Whether you have seen the agent since then. Treat a missing field as `false`. |
| `queue[].spheres` | Array with the entry's [display sphere](../reference/spheres-file.md#3-which-spheres-hold-a-folder). The array is empty for Other, including Other by hand. |

When `live` is `false`, ignore the queue fields. Simul includes `focus` and `elsewhere` only when it has Focus data for the live queue.

A pane can have focus in Tern and still be unseen if its turn ended behind another app. Tern clears the alert when you look.

Simul replaces the whole file when the queue, a title or cache, a seen marker or the active pane changes. Simul normally refreshes the file about once a minute. Readers can listen for the `simul_changed` SketchyBar event and use `deadline` to update markers between writes.

SketchyBar writes `bar-markers` beside the attention file with mode 600. It contains one line: `<at> <window> <pane> <pane> ...`. The time is the attention file's `at`. The window is `-` if SketchyBar has no usable name. The pane numbers follow the drawn marker order.

Simul reads this file for marker shortcuts. SketchyBar deletes it when the item hides.

