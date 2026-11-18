# Simul

In a chess simul, one player walks from board to board, making a move at each.
In a clock simul, the player's clock runs on every board at the same time.
Each coding agent that ends its turn waits for your move, and its prompt
cache can go cold while it waits. Simul shows which agents need you and
takes you to the one whose cache expires first.

Simul is a Tern plugin. It tracks agents in every Tern session, including
omp, Claude Code, Codex, Copilot, other agents Tern chats with, and shells
where you start omp. A pane that only reports progress is not an agent
(see [The poll](docs/contributing/how-it-works.md)).

A warm prompt cache makes a return cheap. Once the cache goes cold, the next
turn pays for the whole conversation again. Simul shows the head of the
queue in the roster and in SketchyBar. A hotkey takes you there from any app.

Both answers (which agent needs you, and what waiting costs) serve one purpose:
to spend your attention well while many agents work for you. You are the human
on the loop: the agents work alone until one needs something that only you can
give (user, 2026-11-08: "the human on the loop part of agent-human
collaboration"). [What it is for](docs/concepts/purpose.md) explains the purpose and
what the study measured.

## The roster

The agents view has three lanes: **needs you**, **working** and **idle**.
Parked agents stay in their activity lane with a **Bring back** icon.
Their open card says what the agent is and where it runs, with **Bring back**
and **Close**. Exited agents leave the lanes; their sessions remain in the
project card's history and the session explorer.

**List the agents of every Tern window** (`all_windows`, off by default)
includes closed windows too. Their agents show in their activity lane with a
window tag, and count in the lanes, tab title and Agents tab.
With the setting off, the Mac note or the phone view switch's hold names a
closed window whose agents need you:
`Window 2 is closed: 1 needs you · find its agents`.
A tap searches for `window:2`; `window:first` finds the first window.
Search shows matching closed-window agents with either setting.

A closed window's agent needs you when it goes quiet after Simul first sees
it or after you mark it done. Simul checks every five minutes because
`tern inspect` gives only its working flag and quiet time.
Its warning lamp and ✓ **Mark as done (until its next turn)** show that need.
A tap on its row offers **Bring here**; its other icon closes it.

A closed card marks context at its omp's configured error step with a red
percentage, such as `88%`; open the card to hand off. The Mac dock's `r Restart review` reviews
older omp agents. The phone view switch's hold has **Restart older omp · N**.
A card's menu keeps **Review the restart**.

See the [keys table](docs/reference/keys.md) and
[settings list](docs/guide/sheets-and-forms.md) for the controls.

## Search

Open find (`/`) in either view to filter agents by title, project or folder.
The chip before × adds every closed omp session, by title, folder and the
first 400 bytes of its first prompt. It shows **+N closed** while off and
**N closed** while on. On a narrow or short screen it uses an icon and count,
with no new row; a tap keeps the keyboard up.

Closed results turn on automatically when closed sessions match but no
agent or existing project history line does. Turning them off keeps them
off until you clear the query. Turning them on yourself keeps them on for
later searches.
Both views respect the areas in view. See [Search](docs/guide/agents-view.md#search).

## Past sessions

With closed results on, the agents view has a **History N** section:
the newest 50 matches, with title, folder and age. A tap resumes the session
in a new tab in its folder. The projects view adds matches to their project
card's history; **Other folders** holds matches with no card.

Without that search, each project card keeps its newest closed session and
an explorer for its ten newest sessions. The explorer keeps that limit;
find searches the full index. See [Past sessions](docs/guide/projects-view.md#past-sessions)
and [Limits](docs/reference/limits.md) for the index, cache and checks.

## Documentation

The user documentation is in [`docs/`](docs/index.md), built as a site with
[Zensical](https://zensical.org):

- [Install](docs/install.md)
- Concepts: [what it is for](docs/concepts/purpose.md) and
  [why the name](docs/concepts/name.md)
- Guide: [status, queue and jumps](docs/guide/basics.md),
  [the agents view](docs/guide/agents-view.md),
  [the projects view](docs/guide/projects-view.md),
  [replying](docs/guide/replying.md), [answering a dialog](docs/guide/dialogs.md),
  [the bar item and the hotkey](docs/guide/bar-and-hotkey.md),
  [phone](docs/guide/phone.md) and more
- Reference: [roster keys](docs/reference/keys.md),
  [right-click menus](docs/reference/menus.md), [limits](docs/reference/limits.md)
- Contributing: [how it works](docs/contributing/how-it-works.md),
  [tests](docs/contributing/tests.md),
  [trying it without touching your Tern](docs/contributing/sandbox.md)

Each release's changes are in [CHANGELOG.md](CHANGELOG.md).

To build the site: `pip install -r docs/requirements.txt`, then `zensical serve`
(live preview) or `zensical build` (into `site/`). `tools/shots.sh` writes the
screenshots into `docs/assets/screenshots/`.

Plans, research and design records are in `dev/`, not on the site.
