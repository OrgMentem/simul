# Agent Radar

A window-only Tern plugin that watches every agent Tern knows about (omp agent
blocks, and shells where `omp` was typed at the prompt) in every session.

- **Status line:** `2 working · 1 waiting · 1 idle`, as three segments. The
  waiting count turns amber while any agent waits; a click on it jumps to the
  waiting agent, a click on the other two opens the roster. The segments hide
  when no agent is open. The idle count can be turned off in the settings.
- **Toasts:** "*name* is waiting for input" when an agent starts waiting, with
  its project as the detail. Several in the same second become one toast
  ("2 agents are waiting for input", names in the detail), because Tern shows
  one toast at a time. The name is the pane title (omp's session title).
  There is no toast for the pane you have focused.
- **Finished turns:** Tern itself announces a turn that ends out of sight (the
  "Finished its turn" banner, a check on the tab and a ring round the pane).
  Agent Radar toasts "*name* finished" only when Tern raised no such alert, so
  a finished turn never gets two notices.
- **Reminders:** when an agent has waited for input for 10 minutes (the
  default; 5, 30 or off in the settings) and you are not looking at it, one
  more toast says "*name* is still waiting for input". One reminder per wait.
- **Keyboard flow:**

  | Keys (macOS) | Palette command | Does |
  | --- | --- | --- |
  | ⌥⌘J | Jump to next agent waiting for input | Goes to the agent that has waited longest, then cycles through the others |
  | ⇧⌥⌘J | Jump back to where the last agent jump started | Returns to the pane you were on; press again to go forward |
  | none | Jump to next idle agent | Cycles through finished agents, most recently finished first |
  | none | Show Agent Radar | Opens the roster |
  | none | Agent Radar settings | Opens the roster on its settings |

  Off macOS the keys use Ctrl for ⌘. Every jump switches session when needed,
  and a row click or opening the roster also counts as a jump for ⇧⌥⌘J.
- **Roster:** a tab with one row per agent, drawn with Tern's own agent rows
  and grouped under labeled rules ("Waiting for input · 2", "Working · 1",
  "Idle · 3"): a pulse while working, an amber ring and a **waiting for
  input** badge while waiting, a grey ring when idle. Each row shows the
  title, the project, omp's last message and model when it reports them, and
  the time in the current state. Waiting agents come first (longest waiting
  first), then working ones, then idle ones (most recently finished first).
  Click a row to open that agent; hover it for its directory. The tab title
  shows the waiting count. The footer repeats the counts and the keys, and
  its **Settings** button switches the tab to the settings. In a narrow pane
  the name is cut with "…" before the badges and the time; in a window 760 px
  wide or less, the last message and the model are hidden (Tern's `@media`
  measures the window, not the pane).
- **Settings:** click a row to change it; **Done** returns to the roster.
  Settings are shared by every window and survive reloads (`tern.kv`).

  | Setting | Default |
  | --- | --- |
  | Toast when an agent waits for input | On |
  | Toast when an agent finishes a turn | On |
  | Remind me when an agent keeps waiting | After 10 min (Off, 5, 10, 30) |
  | Show the idle count in the status line | On |

- **Errors:** if reading the agents fails, one toast says so, and the roster's
  footer reads "Not updating: …" until a read works again.

The project is the name of the nearest folder at or above the agent's
directory that holds `.git`, else the directory's own name.

## Install

Needs Tern 0.6.0 or later on macOS, Linux or Windows. The plugin has only a
window half, so it needs no daemon restart and no network access.

1. Add the plugin. Either link this folder, so edits here load on the next
   reload:

   ```sh
   tern plugin link ~/@dev/tern-plugins/agent-radar
   ```

   or copy it into Tern's plugins folder (`tern plugin dir`):

   ```sh
   tern plugin install ~/@dev/tern-plugins/agent-radar
   # later, to take a new version:
   tern plugin install ~/@dev/tern-plugins/agent-radar --force
   ```

   Both reload Tern's plugins at once. `tern plugin list` should show
   `agent-radar 0.3.0 Agent Radar … ready`.
2. Turn the status bar on if it is off: palette › **Toggle status bar** (the
   `status_bar` command). The counts show once an agent is open.
3. Optional: change the keys in Tern's `settings.json`. User keybinds win over
   the plugin's:

   ```json
   {
     "keybinds": {
       "cmd+shift+;": "plugin.agent-radar.next-waiting",
       "cmd+shift+'": "plugin.agent-radar.back",
       "cmd+shift+i": "plugin.agent-radar.next-idle",
       "cmd+alt+j": "unbind"
     }
   }
   ```

   The action names are `plugin.agent-radar.open`, `.settings`,
   `.next-waiting`, `.next-idle` and `.back`. If your keymap preset already
   uses ⌥⌘J or ⇧⌥⌘J, Tern leaves the plugin's key out (a `plugin bind left
   out` line in the log); the palette commands still work, so bind them as
   above.

To remove it: `tern plugin unlink agent-radar` for a linked copy, or
`tern plugin remove agent-radar` for an installed one. Its saved times and
settings stay in Tern's `plugin-data/agent-radar` folder until you delete it.

## How it works

`window.luau` polls `cx.agents:list()` once a second in each window. Tern
derives the state from the agent's OSC 9;4 progress reports (paused progress
or an ask overlay is `waiting_input`). The time each agent entered its state
is kept in the plugin's `tern.kv` (`since`), so all windows and reloads show
the same durations. An entry that no window has listed for two minutes is
dropped. The first poll after a window opens or the plugin reloads only
records states, so it never toasts. A finished turn is toasted one poll
later, and only when the agent's `alert` flag (Tern's own attention alert) is
off at both polls.

`radar.luau` holds the pure logic (transitions, reminders, settings, toast
text, ordering, project names) and has no `tern` calls. `radar.css` (the
manifest `styles`) makes roster and settings rows read as buttons, colors the
waiting ring, keeps badges and times whole in narrow panes, and puts the `·`
between the status line segments.

## Limits

- Each window toasts in that window. Two open windows show the toast twice.
- A window that is hidden runs its timers only when something wakes it. Agent
  output wakes it, so toasts can come late while the window is out of sight.
- For agents on a remote host (a pane that `cx.hosts:list()` does not place
  on the local machine), the project is the directory name: the `.git` check
  reads only this machine.
- Pane ids can differ between windows, and the roster canvas is shared. A row
  therefore also carries the agent's directory; when the id does not match
  it, the click opens the one agent in that directory, if there is just one.
- `title`, `session`, `focused` and `alert` in `cx.agents:list()` are not in
  the SDK types yet. Without them the name falls back to the pane title, every
  pane can toast, and every finished turn toasts.
- Tern turns off a hook for the rest of the session after one call runs over
  its time budget. The radar therefore polls from two drivers (`tern.timer`
  and `tern.sleep`). If the status segments stop changing, run **Reload
  plugins**.

## Tests

```sh
brew install luau
luau tests/radar.test.luau
luau-analyze --mode=strict radar.luau
```

For editor type checks of `window.luau`, run `tern plugin types .` and point
luau-lsp at the generated `tern.d.luau`.
