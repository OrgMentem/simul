# Compatibility

Use Tern 0.9.27 or later for [installation](../install.md), lane animations
and the queue hover card. On older clients, the queue shows a tooltip.

If you use an older Tern client, check the requirement for each feature:

| Feature | Minimum Tern version |
| --- | --- |
| Finished-turn classifier | 0.9.7 |
| Reading part of a file | 0.9.12 |
| Correct placement of the lane rail and reply controls | 0.9.14 |
| Status counts in the **Plugin segments** widget | 0.9.17 |

## omp

Use omp 19 for background handoff, `?` side questions, named `/tan` workers
and cache refresh records. Updating Simul does not interrupt a running turn.
Restart the session when you want it to use the updated feed.

## Platforms

- **macOS:** [SketchyBar and Hammerspoon](../guide/bar-and-hotkey.md) are optional.
- **Linux:** Simul includes Linux support, but host compatibility is uncertain.
- **Windows:** The window half can run without the host cache state.
- **iPhone:** Install Simul in Tern's Plugins folder in Files. A desktop Tern
  window supplies the agent data and carries out its actions. The phone does
  not poll agents or run processes. See [Phone](../guide/phone.md).
