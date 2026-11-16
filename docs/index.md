# Agent Radar

A Tern plugin that watches every agent in Tern (omp, Claude Code, Codex,
Copilot and any agent Tern chats with, and shells where `omp` was typed at the
prompt) in every session, and tells you which one needs you, and how much
waiting costs. A pane that only reports progress is not an agent (see
[The poll](contributing/how-it-works.md)).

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
collaboration"). [What it is for](concepts/purpose.md) explains the purpose and
what the study measured.

## Credits

Ideas borrowed from other projects.

- The cache model, the sourced lifetimes and the rules that go with them (a
  measured lifetime beats a documented one; when unsure take the shorter; nothing
  is shown before it is known; red is the last quarter of the lifetime; a
  compaction or a model switch drops the cache) come from
  [Collie](https://github.com/AltanS/collie) and its ancestor
  [herdr-cache-alert](https://github.com/AltanS/herdr-cache-alert), both MIT,
  by Altan Sarisin. The provider rules in `cache.luau` carry Collie's values,
  quotes and reading dates. The idea that an agent that finished and was not seen
  is "done" and one that needs a real answer is "blocked" is herdr's.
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
- Writing a state file atomically and triggering SketchyBar only on a change
  follows the retired SketchyBar Bridge plugin; its agent snapshot and popup are
  gone, folded into the one item above.

No code was copied from these projects, except the provider rule values and
their quotes, which are data.
