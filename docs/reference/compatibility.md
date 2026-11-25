# Compatibility

Use Tern 0.9.29 or later on each client. Earlier versions cannot restrict
**Run** to complete messages in the agent's folder.

If you use an older Tern client, check the requirement for each feature:

| Feature | Minimum Tern version |
| --- | --- |
| Finished-turn classifier | 0.9.7 |
| Reading part of a file | 0.9.12 |
| Correct placement of the lane rail and reply controls | 0.9.14 |
| Status counts in the **Plugin segments** widget | 0.9.17 |
| Lane animations and the queue hover card | 0.9.27 |
| [Code controls in an agent's folder](../guide/agents-view.md#use-a-code-block) | 0.9.29 |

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
