# Compatibility

## Tern

Simul needs Tern 1.0.1 or later on each device where you install it.
Earlier versions cannot load the plugin.
To show [agents on another host](../install.md#show-agents-on-another-host) with their prompt, to-dos and tools, it needs Tern 1.0.3 or later.

## omp

Use omp 19 or later for background `/handoff`, `?` side questions,
named `/tan` workers, cache refresh records and [ask dialogs](../guide/dialogs.md).
You can update Simul during a turn. Restart the omp session to load the updated feed.
Until then, its questions are
[answered through the pane](../guide/dialogs.md#questions-answered-through-the-pane).

## Platforms

Check what Simul can use on the device where you open it.

- On the Mac, you can add [SketchyBar and Hammerspoon](../guide/bar-and-hotkey.md).
- On Linux, Simul can open in Tern, but some host features may not work.
- On Windows, Simul can open even if the host cannot supply cache state.
  Simul does not match drive-letter paths to [spheres](../guide/spheres-and-focus.md#the-shared-spheres-file).
- On the iPhone, [open Simul in Tern](../guide/phone.md#open-simul-on-the-iphone) to use agent data and run actions on the Mac.
