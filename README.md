# Agent Radar

A Tern plugin that watches every agent in Tern (omp, Claude Code, Codex,
Copilot and any agent Tern chats with, and shells where `omp` was typed at the
prompt) in every session, and tells you which one needs you, and how much
waiting costs. A pane that only reports progress is not an agent (see
[The poll](docs/contributing/how-it-works.md)).

Waiting costs something because of the agent's prompt cache. While it is warm,
going back to an agent is cheap. Once it is cold, the next turn pays for the
whole conversation again. So Agent Radar reads each agent's cache state, puts
the agents that need you in one queue, and shows the head of that queue where you
can always see it: in the roster, with a hotkey that works from any app, and in
one SketchyBar item.

Both answers (which agent needs you, and what waiting costs) serve one purpose:
to spend your attention well while many agents work for you. You are the human
on the loop: the agents work alone until one needs something that only you can
give (user, 2026-11-08: "the human on the loop part of agent-human
collaboration"). [What it is for](docs/concepts/purpose.md) explains the purpose and
what the study measured.

## Documentation

The user documentation is in [`docs/`](docs/index.md), built as a site with
[Zensical](https://zensical.org):

- [Install](docs/install.md)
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
