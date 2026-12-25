# The bar item and the hotkey

On the Mac, the SketchyBar item shows Simul's [queue](../decides/queue.md)
outside Tern. The item and the Hammerspoon hotkey open Simul at the agent
that needs you most. SketchyBar reads the attention file. The hotkey checks
it only when Tern is not in front.

## Set up SketchyBar

1. Install `jq`. SketchyBar looks for it at `/opt/homebrew/bin/jq` or `/usr/bin/jq`.
2. Link `items/simul.sh` and `plugins/simul.sh` from `connectors/sketchybar`
   in the [release folder](../install.md#install-a-packaged-release) into the
   matching folders under `~/.config/sketchybar/`:

    ```sh
    simul="$HOME/.local/share/simul-release/connectors/sketchybar"
    mkdir -p ~/.config/sketchybar/items ~/.config/sketchybar/plugins
    ln -sf "$simul/items/simul.sh" ~/.config/sketchybar/items/simul.sh
    ln -sf "$simul/plugins/simul.sh" ~/.config/sketchybar/plugins/simul.sh
    ```

   If you installed or linked Simul from another folder, use
   `connectors/sketchybar` under that folder. A link follows each Simul
   update. A copy stops working when Simul changes the attention file.
3. If your SketchyBar has no `q` notch slot, delete the link `items/simul.sh`,
   copy the file there instead, and change each `q` to `left` or `right`.
4. Add this line to `~/.config/sketchybar/sketchybarrc`:

    ```sh
    source "$HOME/.config/sketchybar/items/simul.sh"
    ```

5. Reload SketchyBar with `sketchybar --reload`.
6. [Load the Hammerspoon module](#load-the-hammerspoon-module) for clicks and
   the hotkey.

If you copied the plugin script, copy it again from the same package when you
update Simul.

## Read the markers

Each [crew](crews.md) has one marker for its first agent in the queue.

| Marker | Meaning |
| --- | --- |
| Amber line | The [prompt cache](../decides/prompt-cache.md) is warm or its lifetime is unknown. A shorter line means less time remains when Simul knows the lifetime. |
| Red line | The cache is in the last quarter of its lifetime. |
| Grey dot | The cache is cold. |
| Dim marker | You have seen the agent: you read its card in Simul, acted on it or focused its pane (see [Read the rail](agents-view.md#read-the-rail)). It keeps its place in the queue. |
| White outline | The marker belongs to the focused agent. |

The item shows up to six lines, then up to three dots, in queue order within
each set. `+n` counts entries with no marker. With the supplied `q` placement,
count from right to left, starting at the notch.

The [marker shortcuts](../reference/keys.md#global) follow markers 1 to 5 as
drawn, even if a cache has since gone cold. Tern can bring the agent's window
forward. Without the bar, the shortcuts use the queue in your current window.

When Tern is in front, the item names the focused agent if it is in the queue,
or the agent at the first marker otherwise. The label usually shows the
project name. It can show the session title if another agent from the same
project needs you and neither cache is cold. A grey name means the cache is
cold. In the last quarter of the cache lifetime, the number shows minutes left.

The item hides when the queue is empty or the attention file is stale or missing.

## Use the hotkey

Hyper+A (`⌃⌥⌘A`) and a click on the item (via `hammerspoon://simul`) open
Simul with the first card of **Needs you** open. Read the card, then answer
it, dismiss it or press `⏎` to go to the agent's pane.

- Outside Tern, they bring Tern forward and run `⌃⌥⌘i`. They do nothing if
  a fresh attention file has an empty queue or `live: false`. If the file is
  stale or missing, Tern comes forward and checks its own queue.
- Inside Tern, they run `⌃⌥⌘i` at once, also from Simul. When nothing needs
  you, Tern says **All agents clear** and you stay where you are.

When Simul cannot show the card, for example while **Edit spheres** is open
or your Focus choice in Simul hides the agent, they go to the agent's pane.
To go straight to the agent's pane instead, use `⌃⌥⌘j` or the layer's `p`.

If Tern does not come forward, the hotkey reports **Simul: Tern is not running**
or **Simul: Tern did not come to the front**.

## Load the Hammerspoon module

The optional module handles clicks and the hotkey, and lets you change its
bindings. Simul follows [Focus](spheres-and-focus.md) without it.

Hammerspoon needs [Accessibility access](https://www.hammerspoon.org/go/#setup).

1. Add this to `~/.hammerspoon/init.lua` to load the module from the
   [release folder](../install.md#install-a-packaged-release):

    ```lua
    local home = assert(os.getenv("HOME"))
    local file = home .. "/.local/share/simul-release/connectors/hammerspoon/simul.lua"
    local simul = assert(loadfile(file))()
    simul.start()
    ```

    If you installed or linked Simul from another folder, use
    `connectors/hammerspoon/simul.lua` under that folder. If the module's folder
    is on `package.path`, use `require("simul")`.

2. Use **Reload Config** in Hammerspoon.

## Use the kanata agent layer

With the Hammerspoon module and a kanata agent layer, hold `a` and press a
mapped key to act from another app.

1. Run kanata as root, for example from a launchd daemon. The module checks
   that every listener on the port runs as root and has the name `kanata`.
2. Turn on kanata's TCP server at `127.0.0.1:5829`.
3. Map the `push-msg` messages on your agent layer:

| Key | Message | Result |
| --- | --- | --- |
| `p` `o` `i` `u` `y` | `agent:marker:1` through `agent:marker:5` | Go to marker 1 through 5. |
| `j` | `agent:next` | Do the same as the hotkey. |
| `k` | `agent:prev` | Go to the previous agent in the queue. |
| `h` | `agent:back` | Return to the agent you were on. |
| `n` | `agent:dismiss` | In an agent's pane: dismiss the agent, then open Simul at the next card. In Simul: dismiss the open card that needs you. |
| `m` | `agent:roster` | Open Simul. |

## Read the attention file

Simul exports the queue to `${XDG_STATE_HOME:-~/.local/state}/simul/attention.json`.
If you set `XDG_STATE_HOME` for Tern only, set `SIMUL_STATE` to that `simul`
folder for SketchyBar and Hammerspoon.

One Tern window writes the live queue. The rules for choosing that window
are:

- While the writer's claim is valid, another window can replace it only with
  a queue strictly longer than the writer's last reported queue.
- On an export check, the writer renews its claim if at least 10 seconds have
  passed since renewal or if its queue count has changed.
- After more than 30 seconds without renewal, or if there is no writer, a
  window can claim the export if it lists at least one of its own agents.
  Its queue can be empty.
- If the claim expires and Tern confirms that no window is attached, Simul
  can mark the file inactive (`live: false`).

The 30-second rule determines which window writes the file. Readers use the
file's separate three-minute age limit.

Schema 3 example:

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

A focused pane can still be unseen if its turn ended behind another app.
Tern clears the alert when you look. A card that you read in Simul counts as
seen even if Tern's alert stays.

Simul replaces the file when the queue, a title or cache, a seen marker or
the active pane changes. It normally refreshes the file about once a minute.
Readers can listen for the `simul_changed` SketchyBar event and update
markers from `deadline` between writes.

SketchyBar writes `bar-markers` beside the attention file with mode 600. Its
one line contains `<at> <window> <pane> <pane> ...`. It uses the attention
file's `at`, `-` if no window name is usable, and pane numbers in drawn marker
order. Simul uses the file for marker shortcuts. SketchyBar deletes it when
the item hides.

