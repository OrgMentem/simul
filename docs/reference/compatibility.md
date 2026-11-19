# Compatibility

Use Tern 0.9.27 or later for the [install and first-use steps](../install.md).
The check for those steps uses Tern 0.9.27 on macOS. The table explains
which features depend on specific Tern releases.

| Tern version | What changes |
| --- | --- |
| 0.9.7 | Tern adds the standard input option that the finished-turn classifier uses. |
| 0.9.12 | Tern provides the bounded file reads that Simul targets. Earlier Tern releases did not get a new check with the file store and feed reader. |
| 0.9.14 | The stylesheets use `:has()`. On older clients, the lane rail can lose its position and reply text can run under a control. |
| 0.9.17 | Tern moves status counts to the **Plugin segments** widget. |
| 0.9.27 | Cards can glide between lanes. The queue widget uses a hover card; older clients get the tooltip. |

## omp

Simul targets omp 19 for background handoff, `?` side questions, named
`/tan` workers and cache refresh records. Restart existing omp sessions when
convenient to load the updated feed extension. Updating Simul does not
interrupt a running turn.

## Platforms

- **macOS:** The install and first-use checks cover this platform.
  [SketchyBar and Hammerspoon](../guide/bar-and-hotkey.md) are optional.
- **Linux:** Simul has code for Linux, but the host half has not had a Linux
  run. Do not treat a macOS check as a Linux check.
- **Windows:** The window half can run without the host cache state.
- **iPhone:** Install Simul in Tern's Plugins folder in Files. A desktop Tern
  window supplies the roster and carries out its actions. The phone does
  not poll agents or run processes. See [Phone](../guide/phone.md).

A check in Tern's phone shell covers layout and event dispatch in that shell.
It does not verify the keyboard, touch behavior, safe areas, or performance
on a physical iPhone.
