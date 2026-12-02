# Simul

Simul is a Tern plugin that shows which coding agents need your attention.
When Simul knows when their warm prompt caches expire, it puts the earliest
deadline first. Jump to that agent before the next turn has to read the
conversation at the cold-input price.

[Install Simul](docs/install.md) · [Read the guide](docs/index.md) ·
[See what changed](CHANGELOG.md)

![The Agents view with a finished turn open in Needs you, one agent in Working, and two in Idle](docs/assets/screenshots/roster-overview.webp)

## What you can do

- **See who needs you.** The Agents view separates agents into **Needs you**,
  **Working**, and **Idle**. It tracks omp, Claude Code, Codex, Copilot,
  and other agents that Tern recognizes.
- **Jump straight to the agent.** Use Tern's palette or Simul. On macOS,
  you can also use the [SketchyBar item or hotkey](docs/guide/bar-and-hotkey.md).
- **Reply without leaving Simul.** Read the agent's last message, send
  a [reply](docs/guide/replying.md), or [answer a dialog](docs/guide/dialogs.md).
- **Pick up earlier work.** Group agents by project and
  [find or resume a closed omp session](docs/guide/find-sessions.md).
  Give each project a [display name and a mark](docs/guide/projects-view.md#the-projects-page) to recognise it in Projects and New Agent.
- **Choose what omp can use in each folder.** Use the optional [spheres extension](docs/guide/spheres-in-omp.md).

Simul takes its name from a chess exhibition. One player makes a move on
each board in turn. In a clock simul, all the clocks run at once.
[Why the name](docs/concepts/name.md) tells the rest of the story.

## Get started

1. Follow [Install](docs/install.md) and check for `simul` in `tern plugin list`.
2. Choose **Show Simul** in Tern's palette.
3. Let an agent finish a turn. Then try **Jump to next agent that needs you**.

The [first-use guide](docs/guide/basics.md#jump-to-an-agent) explains what to expect.
Check [Privacy and data](docs/reference/privacy.md) before using the classifier
or cold-return recommendations.

## Documentation

- [Guide](docs/index.md): the Agents and Projects views, replies, and phone use.
- [Reference](docs/reference/keys.md): keys, menus, troubleshooting, compatibility, and limits.
- [Contributing](CONTRIBUTING.md): documentation rules, tests, and the documentation build.
