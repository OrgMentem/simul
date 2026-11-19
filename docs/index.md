# Simul

Simul shows which Tern agents are waiting for you. Use the roster to see what
they need, then reply there or jump to the agent's pane.

## Start here

- [Install Simul](install.md) and open its roster in Tern.
- [Jump to an agent](guide/basics.md#jump-to-an-agent) after it finishes a turn.
- [Reply](guide/replying.md) or [answer a dialog](guide/dialogs.md) from the roster.
- [Find and resume a past omp session](guide/find-sessions.md).
- See [how Simul decides](decides/index.md) which agent comes first, what it marks on a reply and which reply buttons it shows.

## Set up your workspace

- Switch between the [Agents](guide/agents-view.md) and [Projects](guide/projects-view.md) views.
- See the [phone controls](guide/phone.md) or add the [queue widget](guide/widget.md).
- Use a [macOS hotkey](guide/bar-and-hotkey.md) or limit the roster to [selected areas](guide/areas-and-focus.md).
- Look up [keys](reference/keys.md), [compatibility](reference/compatibility.md),
  or [what data Simul sends](reference/privacy.md).

Simul takes its name from a chess player who plays several boards at once.
[Why the name](concepts/name.md) explains the clocks, and
[What it is for](concepts/purpose.md) explains what the study measured.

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
  `tern.kv` so that one window plays it. Simul keys its claim on the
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
