# Compatibility

Use Tern 0.9.29 or later on each client. This lets you use **Run** in the
agent's folder only for complete messages.

If you use an older client, use the table to check which features it supports.

| Feature | Minimum Tern version |
| --- | --- |
| Finished-turn classifier | 0.9.7 |
| Reading part of a file | 0.9.12 |
| Correct placement of the lane rail and reply controls | 0.9.14 |
| Hiding the phone's top bar | 0.9.14 |
| Status counts in **Plugin segments** and the **Simul: needs you** widget | 0.9.17 |
| Lane animations and the queue hover card | 0.9.27 |
| Toggle animations | 0.9.27 |
| [Code controls in an agent's folder](../guide/agents-view.md#use-a-code-block) | 0.9.29 |
| Dragging quick actions, spheres and layers | 0.9.32 |
| Closing sheets or the cold-cache panel by clicking or tapping outside | 0.9.38 |

## omp

*Needs omp.*

Use omp 19 or later for background `/handoff`, `?` side questions,
named `/tan` workers and cache refresh records.
You can update Simul during a turn. Restart the omp session to load the updated feed.

## Platforms

Check what Simul can use on the device where you open it.

- On the Mac, you can add [SketchyBar and Hammerspoon](../guide/bar-and-hotkey.md).
- On Linux, Simul can open in Tern, but some host features may not work.
- On Windows, Simul can open even if the host cannot supply cache state.
  Simul does not match drive-letter paths to [spheres](../guide/spheres-and-focus.md#the-shared-spheres-file).
- On the iPhone, [open Simul in Tern](../guide/phone.md#open-simul-on-the-iphone) to use agent data and run actions on the Mac.
