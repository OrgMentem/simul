# Agent Radar

A window-only Tern plugin that watches every agent block Tern knows about (omp,
Claude Code, Codex or any other command, and shells where `omp` was typed at
the prompt) in every session, and tells you which one needs you.

- **Status line:** `2 working · 1 waiting · 1 idle`, as three segments. The
  waiting count turns amber while any agent waits; a click on it jumps to the
  waiting agent, a click on the other two opens the roster. The segments hide
  when no agent is open. The idle count can be turned off in the settings.
  The counts come from each agent's state alone, so every kind of agent block
  counts, not only omp.
- **Toasts:** "*name* is waiting for input" when an agent starts waiting, with
  its project as the detail. Several in the same second become one toast
  ("2 agents are waiting for input", names in the detail), because Tern shows
  one toast at a time. There is no toast for the pane you have focused.
- **Names:** an agent is called by its pane title (for omp, its session title).
  Without a title it is called by the program in its command (`claude`,
  `codex`), and without a command by its project. A title that only repeats the
  program's path, which Tern shows until the program sets a title, does not
  count.
- **Finished turns:** when Tern says an agent finished a turn (its
  `agent_finished` event, result `done` or `failed`), Agent Radar toasts
  "*name* finished" or "*name* failed" at that moment. Tern itself announces a
  turn that ends out of sight (the "Finished its turn" banner, a check on the
  tab and a ring round the pane), so Agent Radar stays quiet when Tern raised
  that alert for the pane, and for the pane you have focused. A finished turn
  never gets two notices.
- **Reminders:** when an agent has waited for input for 10 minutes (the
  default; 5, 30 or off in the settings) and you are not looking at it, one
  more toast says "*name* is still waiting for input". One reminder per wait.
- **One window speaks:** with several Tern windows open, a wait, a reminder or a
  finished turn is toasted, and its sound played, in one window only: the one
  that claims it first (see [How it works](#how-it-works)).
- **Sound:** optional. With **Sound when an agent needs you** on, each notice
  also plays a system sound: Glass on macOS; on Linux the freedesktop `message`
  sound through the first of `pw-play` and `paplay` that exists. Other systems
  stay silent. It is off by default.
- **Keyboard flow:**

  | Keys (macOS) | Palette command | Action id | Does |
  | --- | --- | --- | --- |
  | ⌥⌘J | Jump to next agent that needs you | `next-attention` | Goes to a waiting agent (longest wait first), then to an agent that finished a turn you have not looked at since (most recent first), and cycles. When nothing needs you it toasts "All agents clear". |
  | ⇧⌥⌘J | Jump back to where the last agent jump started | `back` | Returns to the pane you were on; press again to go forward |
  | none | Jump to next agent waiting for input | `next-waiting` | Cycles through waiting agents only, longest waiting first |
  | none | Jump to next idle agent | `next-idle` | Cycles through idle agents, most recently idle first |
  | none | Show Agent Radar | `open` | Opens the roster |
  | none | Agent Radar settings | `settings` | Opens the roster on its settings |

  Off macOS the keys use Ctrl for ⌘. Every jump switches session when needed,
  and a row click or opening the roster also counts as a jump for ⇧⌥⌘J.

  **Changed in 0.4.0:** ⌥⌘J used to run `next-waiting`. It now runs the new
  `next-attention`, which includes waiting agents first and so replaces the old
  key for most uses. `next-waiting` keeps its meaning (waiting agents only) and
  stays in the palette, but has no default key. If your `settings.json` binds a
  key to `plugin.agent-radar.next-waiting`, it still does what it did.
- **Roster:** a tab with one row per agent, drawn with Tern's own agent rows
  and grouped under labeled rules ("Waiting for input · 2", "Working · 1",
  "Idle · 3"): a pulse while working, an amber ring and a **waiting for
  input** badge while waiting, a grey ring when idle, and a green **finished**
  badge on an idle agent whose last turn you have not looked at yet. Each row
  shows the name, the project, the agent's last message and model when it
  reports them, and the time in the current state. For an omp agent a small
  bar with the context use as a percentage follows the model: grey below 50%,
  amber from 50%, red from 85% (where omp compacts on its own); hover it for
  omp's own tooltip with the token counts. Nothing shows for an agent that
  reports no context. Waiting agents come first (longest waiting first), then
  working ones, then idle ones (most recently finished first). Click a row to
  open that agent; hover it for its directory. The tab title shows the waiting
  count. The footer repeats the counts and the keys, and its **Settings**
  button switches the tab to the settings. In a narrow pane the name is cut
  with "…" before the badges and the time; in a window 760 px wide or less, the
  last message, the model and the context percentage are hidden and the bar
  stays (Tern's `@media` measures the window, not the pane).
- **Settings:** click a row to change it; **Done** returns to the roster.
  Settings are shared by every window and survive reloads (`tern.kv`).

  | Setting | Default |
  | --- | --- |
  | Toast when an agent waits for input | On |
  | Toast when an agent finishes or fails a turn | On |
  | Remind me when an agent keeps waiting | After 10 min (Off, 5, 10, 30) |
  | Show the idle count in the status line | On |
  | Sound when an agent needs you | Off |

- **Errors:** if reading the agents fails, one toast says so, and the roster's
  footer reads "Not updating: …" until a read works again.

The project is the name of the nearest folder at or above the agent's
directory that holds `.git`, else the directory's own name.

## Install

Needs Tern 0.8.3 or later (the `agent_finished` event) on macOS, Linux or
Windows. The plugin has only a window half, so it needs no daemon restart and no
network access.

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
   `agent-radar 0.4.0 Agent Radar … ready`.
2. Turn the status bar on if it is off: palette › **Toggle status bar** (the
   `status_bar` command). The counts show once an agent is open.
3. Optional: change the keys in Tern's `settings.json`. User keybinds win over
   the plugin's:

   ```json
   {
     "keybinds": {
       "cmd+shift+;": "plugin.agent-radar.next-attention",
       "cmd+shift+'": "plugin.agent-radar.back",
       "cmd+shift+i": "plugin.agent-radar.next-idle",
       "cmd+alt+j": "unbind"
     }
   }
   ```

   The action names are `plugin.agent-radar.open`, `.settings`,
   `.next-attention`, `.next-waiting`, `.next-idle` and `.back`. If your keymap
   preset already uses ⌥⌘J or ⇧⌥⌘J, Tern leaves the plugin's key out (a `plugin
   bind left out` line in the log); the palette commands still work, so bind them
   as above.

To remove it: `tern plugin unlink agent-radar` for a linked copy, or
`tern plugin remove agent-radar` for an installed one. Its saved times, claims
and settings stay in Tern's `plugin-data/agent-radar` folder until you delete
it.

## How it works

Two sources feed `window.luau`.

**The event.** Tern sends `agent_finished` when an agent's turn ends. Agent
Radar reads it as it arrives: for `done` and `failed` it looks the pane up in
`cx.agents:list()` and toasts at once. `exited` and `closed` are the pane going
away, which Tern announces itself, so Agent Radar ignores them. Tern raises its
own alert for the pane before it sends the event, so the pane's `alert` flag is
already set when the handler runs; that is how Agent Radar knows not to say it
twice. A turn that ends while a prompt waits for the agent is not reported by
Tern, and Agent Radar does not report it either.

**The poll.** There is no event for an agent that starts waiting, so
`cx.agents:list()` is read once a second in each window. Tern derives the state
from the agent's OSC 9;4 progress reports (paused progress or an ask overlay is
`waiting_input`). The poll drives the counts in the status line, the roster, the
waiting toast and the reminder. The time each agent entered its state, the
state it left and whether any window has had its pane focused since are kept in
the plugin's `tern.kv` (`since`), so all windows and reloads show the same
durations and agree on which finished turns are still unseen (the **finished**
badge and the ⌥⌘J jump). An entry that no window has listed for two minutes is
dropped. The first poll after a window opens or the plugin reloads only records
states, so it never toasts.

**One window speaks.** Every window sees each transition, so each would toast
it. A window claims a notice in `tern.kv` (`claims`) before it shows it, keyed by
the pane, the kind (waiting, reminder, finished or failed) and the time the
transition began. The first window to claim a transition shows the toast and
plays the sound; the others stay quiet. The next transition of the same pane,
for example the next wait, is a new claim. `tern.kv` cannot swap a value only
if it is unchanged, so a claim is read back after it is stored, and a window
that was overwritten at the same instant backs off. Two windows that act within
the same millisecond can still both win.

**The roster.** For omp, the context meter comes from the agent's composer
(`cx.session:surface`, the dock region): the node with the role
`omp.composer.context` carries the fraction used. It is read at most every three
seconds per pane and within a few milliseconds per poll, because Tern disables a
hook for the rest of the session after one call runs over 50 ms. When a pane has
no such node, the row shows no meter.

`radar.luau` holds the pure logic (transitions, claims, ordering, names,
reminders, settings, toast text, context levels, project names) and has no
`tern` calls. `radar.css` (the manifest `styles`) makes roster and settings rows
read as buttons, colors the waiting ring and the context meter, keeps badges and
times whole in narrow panes, and puts the `·` between the status line segments.

## Limits

- A window that is hidden runs its timers only when something wakes it. Agent
  output wakes it, so toasts can come late while the window is out of sight.
- An agent that never reports `done` or `failed` (it clears its progress
  without saying how the turn went) sends no `agent_finished` event, so it gets
  no finished toast. It still counts as idle, shows in the roster and, until you
  look at it, shows the **finished** badge and takes part in ⌥⌘J.
- Tern's alert stands until you look at the pane, and Tern raises no second
  alert while it stands. Agent Radar follows the same rule, so a pane that
  finished twice without you looking at it is announced once.
- For agents on a remote host (a pane that `cx.hosts:list()` does not place
  on the local machine), the project is the directory name: the `.git` check
  reads only this machine.
- Pane ids can differ between windows, and the roster canvas and the claims are
  shared. A row therefore also carries the agent's directory; when the id does
  not match it, the click opens the one agent in that directory, if there is
  just one. Windows that know one remote pane under different ids claim its
  notices separately, so each can toast it.
- The context meter exists for omp only: it reads omp's composer, and shows
  nothing for any other agent.
- `title`, `session`, `focused`, `alert` and `program` in `cx.agents:list()`
  are not in the SDK types yet. Without them the name falls back to the pane
  title, then the command, and every pane can toast.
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

## Trying it without touching your Tern

Run a second Tern with its own configuration and session daemon. Plugins load in
a window, not in `tern serve`, so start a window with a control endpoint:

```sh
D=$HOME/tmp/agent-radar-dev
export TERN_CONFIG_DIR=$D/config TERN_DAEMON_SOCKET=$D/daemon.sock STENCIL_LOG_DIR=$D/logs
tern plugin link ~/@dev/tern-plugins/agent-radar   # writes into $TERN_CONFIG_DIR only
tern --control $D/ctl.sock &
tern ctl --control $D/ctl.sock 'agent-command "/path/to/fake-agent"'
tern ctl --control $D/ctl.sock 'block agent'
tern ctl --control $D/ctl.sock plugins run plugin.agent-radar.open
tern ctl --control $D/ctl.sock shot roster     # PNG in target/shots/tern/live/
```

Set both variables for every command, `tern plugin link` included, or the plugin
lands in your own Tern. A fake agent is a script that prints a line and sleeps,
and reports its state with OSC 9;4 (`printf '\033]9;4;1;40\007'` for working,
`'\033]9;4;4;50\007'` for waiting for input, `'\033]9;4;0;0\007'` for idle,
`'\033]9;4;2;100\007'` for a failed turn). `tern help dev` lists the control
commands. Look in `$STENCIL_LOG_DIR/tern.log` for `exceeded` lines.

## Credits

Ideas borrowed from other Tern plugins; no code was copied.

- The claim that makes one window notify comes from
  [tern-chime](https://github.com/H4vC/tern-chime), which claims each chime in
  `tern.kv` so that one window plays it. Agent Radar keys its claim on the
  transition instead of a time window.
- The jump to the next agent that needs you, and the "All agents clear" toast
  when nothing does, follow the attention jump of
  [workspaces-sidebar](https://github.com/rezhajulio/workspaces-sidebar) (its
  "All tasks clear").
- Reading omp's context meter from its composer, and the 50% and 85% steps of
  its warning and error colors, come from
  [omp Tiles](https://github.com/MrsKugla/omp-tiles-plugin).
