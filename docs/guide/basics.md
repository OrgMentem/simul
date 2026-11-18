# Status, queue and jumps

## Jump to an agent

1. [Install Simul](../install.md) and open two coding agents in Tern.
2. Give one agent a short task. While it works, choose **Show Simul** from
   Tern's palette.
3. Wait for the agent to finish. Its card moves from **Working** to **Needs
   you**.
4. Choose **Jump to next agent that needs you** from the palette. Tern
   focuses the agent's pane. Choose **Jump back to where the last agent jump
   started** to return to the roster.

If more than one agent needs you, the jump cycles through [the queue](#the-queue).
Use **Jump to the agent that needs you most** to go directly to the first card.

## Status line

The **Plugin segments** widget shows `2 needs you · 1 working`. Select the
first count to jump to the first agent in the queue. Select **working** to
open the roster. The counts hide when no agent is open. The
[queue widget](widget.md) is a separate option.

See [widget setup](../install.md#show-the-queue-in-the-bar).

## No toast for a wait or a finished turn

(0.124.0): Tern already announces
an agent you are not looking at (its banner with the question or "Finished
its turn", a mark on the tab and an entry in its Needs-you bell), and the
roster's arrival banner shows each card that comes into the needs-you lane
(see [Changes in 0.99.0](../changelog.md#changes-in-0990)). Simul shows no other
notice: there is no reminder toast, and nothing in the macOS menu bar.

## Ages

They follow Tern 0.9.14's own format (`now`, `3m`, `2h`, `3d`,
`2w`, `5mo`, `1y`), with `3m ago` where a line says how long ago.

## Names

An agent is called by its pane title (for omp, its session title).
Without a title it is called by the program in its command (`claude`,
`codex`), and without a command by its project. A title that only repeats the
program's path, which Tern shows until the program sets a title, does not
count.

## Finished turns

Simul reads Tern's `agent_finished` event (result
`done` or `failed`) at once for the queue, the **finished** badge and the
sound. A turn that ends out of sight gets Tern's own alert (the "Finished
its turn" banner, a check on the tab and a ring round the pane).

## Banners on Simul

Two settings in **Settings → General** choose which banners announce an
agent while the roster is the focused pane of the tab shown:

- **Simul's arrival banner** (on by default): the banner on the needs-you
  lane that names each card that comes into it. Off, the card's sheen, its
  badge and the pulse on its rail pip still show.
- **Tern's agent banners on Simul**: Tern's banners for a finished, failed
  or waiting agent. **Hide** (default) hides them. **When Simul's can't**
  shows them only when Simul's banner cannot show: another lane or the
  projects view in view, a reply, search, sheet or project page open, or
  Simul's banner off. In this mode a roster that is not the focused pane
  (the other pane of its split) shows no banner of its own, because Tern's
  shows there. **Show** shows them.

| Simul's arrival banner | Tern's agent banners | Result |
| --- | --- | --- |
| on | Hide | Simul announces; while its banner cannot show, no banner at all |
| on | When Simul's can't | one banner each time |
| on | Show | both |
| off | Show (or When Simul's can't) | Tern announces |
| off | Hide | no banners: the lanes, the rail and the navbar only |

The inbox entry, the mark on the tab and the ring stay in every mode. A bell
and a shell command that fails out of sight always get Tern's banner. Away
from the roster, Tern's banners are never touched. See
[Display and alerts](../reference/limits.md#display-and-alerts).

## Sound

Optional. With **Sound when an agent needs you** on, Simul
plays a system sound when an agent starts waiting or ends a turn, but not
for the pane you have focused nor for a pane Tern has alerted: Glass on
macOS; on Linux the freedesktop `message` sound through the first of
`pw-play` and `paplay` that exists. Other systems stay silent. It is off by
default. With several Tern windows open, one window plays it: the one that
claims the wait or the finished turn first (see [How it works](../contributing/how-it-works.md)).

## The queue

The agents that need you are those that wait for input, plus
those that finished a turn and were not prompted again, plus those Tern no
longer draws (see **Agents Tern stops drawing**). A finished agent
stays in the queue while you look at it and after, through a restart on
a newer omp, and through a Tern update or restart (0.132.4); it leaves when it
works again, exits or its pane closes. A
failed command is not one of them. On the bar, the marker of an agent you
have seen is dimmed. The queue is ordered by what waiting costs you now, and
the first agent is its head:

| Order | Agent | Colour |
| --- | --- | --- |
| 1 | Cache in the **last quarter** of its lifetime, earliest deadline first | red, with the minutes left |
| 2 | Cache warm, earliest deadline first | amber |
| 3 | Lifetime unknown, by importance | amber |
| 4 | Cache already **cold**, by importance | grey |

Where the cache does not decide (3 and 4), the reason on the card does, most
important first: `Not drawn`, a dialog or another wait for input, then
`asks`, `offers`, `blocked` or `failed`, an unanswered handoff or `unsure`, then
`done` or a plain finished turn. A classified `asks` (0.71.0) weighs as `asks`
when its main request is to decide, to tell or to sign in, and as `offers`
when it is to do something or to wait (see **Why an agent needs you**).
Within one of these the longest wait comes first.

An unknown lifetime is never red: Simul does not warn about a clock it
cannot read. Grey means there is nothing to hurry for any more. The roster's
needs you lane follows the queue order; working and idle have their own
order. Parked agents stay in their activity lane.
Closed-window rows follow their activity, but stay out of the jump queue.
The hotkey, the jump and the bar follow the queue.

## Cache state

See [The prompt cache](../concepts/prompt-cache.md).

## Keyboard flow

| Keys (macOS) | Palette command | Action id | Does |
| --- | --- | --- | --- |
| ⌥⌘j | Jump to next agent that needs you | `next-attention` | Goes to the next agent in the queue after the pane you are on, and cycles. When nothing needs you it toasts "All agents clear". |
| ⌃⌥⌘j | Jump to the agent that needs you most | `attention-head` | Goes to the head of the queue. The Hammerspoon hotkey sends this chord. |
| ⌥⌘J | Jump back to where the last agent jump started | `back` | Returns to the pane you were on; press again to go forward |
| none | Jump to next agent waiting for input | `next-waiting` | Cycles through waiting agents only, longest waiting first |
| none | Jump to next idle agent | `next-idle` | Cycles through idle agents, most recently idle first |
| ⌃⌥⌘k | Jump to previous agent that needs you | `prev-attention` | One place back in the queue, and cycles; from a pane outside the queue, its last agent |
| ⌃⌥⌘h | Jump to the agent you were on before | `previous-agent` | The agent focused before this one, however you got to it; press again to go back, like ⌘tab |
| ⌃⌥⌘n | Dismiss this agent until it changes | `dismiss` | Takes the agent you are on out of the queue until its state changes (a new prompt, a new wait), then jumps to the next |
| ⌃⌥⌘1 to ⌃⌥⌘5 | Jump to the agent at bar marker N | `marker-1` … `marker-5` | Marker 1 is the head, against the notch |
| ⌃⌥⌘m | Show Simul | `open` | The roster |
| none | Simul settings | `settings` | Opens the roster on its settings |
| none | Restart idle agents that run an older omp | `restart-outdated` | Restarts every idle omp agent that runs an older omp than the newest installed (see **omp versions**) |
| none | Restart this omp agent on the newest omp | `restart-agent` | Restarts the omp agent you are on, older or not: a restart also reads its configuration and extensions again |

Off macOS the keys use Ctrl for ⌘, and `attention-head` has no key. Every jump
switches session when needed, and a row click or opening the roster also counts
as a jump for ⌥⌘J. An uppercase letter means Shift plus that letter; it has no separate ⇧ cap.

**Changed in 0.5.0:** the order of ⌥⌘j is now the queue above (it was: waiting
agents, longest wait first, then finished ones, newest first). **The reminder
toast and its setting are gone.** If your `settings.json` binds a key to
`plugin.simul.next-waiting`, it still does what it did.
