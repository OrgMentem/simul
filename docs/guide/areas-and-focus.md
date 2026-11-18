# Shown areas and Focus

Settings › General has **Show areas (experimental)**, off by default.
Simul keeps the key `domain_focus` because saved settings use it.
With it on, Simul shows areas: follow Focus, all, or choose.
The projects-folder rule stands alone: `"projects_folder": false` removes an area from new-project
places, `+ Folder` targets and repos roots, with either switch value.
When no area gives a projects folder, both the new-project step and the repos layer
use the older roots, as they do with an empty areas file.

Simul and `agent-areas` share the areas file at
`${XDG_CONFIG_HOME:-~/.config}/agent-areas/areas.json`; its lock is that path plus `.lock`.
The focus file is `${XDG_STATE_HOME:-~/.local/state}/agent-areas/focus.json`.
Both use `areas`. The areas file calls restricted definitions `restricted`;
each area uses `allow` and `deny`, and top-level deny definitions use `deny`.
An area's first path is its projects folder unless `projects_folder` is false.
The old paths and keys have no aliases. The obsolete `neutral` key has no meaning.
Use `agent-areas which --json` to inspect an area's membership and rules.
Simul never writes the focus file or changes Apple's Focus.

The decisions for brief 2b1a also live in `lib/focus.luau`:

1. Each real or fixture poll reads the focus file immediately before `agents = list`.
   No safe point separates the snapshot from that assignment.
   Actions during a yielded poll also see that matching pair.
   `WModel.build` carries `focus` on the list and `areas` on each agent row.
   Other publishes and exports reuse that snapshot, including pane-focus changes and dismissals.
   The switch-off call order stays unchanged.
   An off poll clears the snapshot before it commits its agents.
   The keys appear with the first poll after the switch goes on, within one poll.
   Until that poll, exports and lists carry no area or Focus data.
2. Each window reads for itself. Normally the values can differ for one
   3-second poll. An areas-file change can add its 1.5-second cache interval.
   Paused or sleeping windows have no finite bound.
   The lease holder writes its snapshot; merged agents keep their window's areas.
3. The host needs no Focus data. It writes a stale export without a `focus` key.
   Its repos roots need only the independent `projects_folder: false` rule.
4. The window computes `D.which` only with the switch on.
   Its cache uses the cwd and the main-checkout anchor from `project_of`.
   An areas-file change clears the cache. Quiet polls and renders call no `D.which`.
   Polls compare the cached file text without serializing the areas file.
   Remote agents have no areas: areas file paths name folders on this Mac.
5. Live schema 2 adds `focus: {mode: string|null, view: [names]|null}`.
   A null view means everything. Each queue row adds `areas: [names]`,
   deepest first, with `[]` for no match.
   Off and `live: false` add no keys. The keys control writes, not a timer.
   The existing minute heartbeat stays; neither external reader changes.

Tests enable `radar.settings({domain_focus = true})` and inject file IO at the
poll boundary. The sandbox uses fixture-only `SIMUL_AREA_FOCUS=1`
and `SIMUL_FIXTURE_EXPORT=1`, temp `XDG_CONFIG_HOME` and `XDG_STATE_HOME`,
and a `sketchybar` stub first on `PATH`. `prototype/focus/run` supplies the
manual focus-file command. Simul itself never writes that file.

## First use without an areas file or focus file

1. Turn on **Show areas (experimental)** in settings › General.
   With no areas file or focus file, every agent stays visible.
   The scope stays absent until you open find.
2. Open find, then tap its **"all"** scope or press Tab.
   The panel has **"all"**, **"choose"**, `info` and **Edit mapping**.
   It has no area rows. A dim **No area** row appears if agents or
   projects exist. Its tap switches "all" and "Follow Focus".
3. Open settings › Areas and save your first change.
   Areas writes the areas file with your areas. Returning to the panel now
   shows those area rows. With "choose" you pick this roster's areas by hand.
   No named Focus appears until a focus file supplies one; brief 2b3
   adds its writer. Simul never changes the Mac's Focus.
4. Open the projects view (`2`). Area names label the groups that have
   cards, beside them on wide panes and above them on narrow panes.
   Unmatched cards appear under **No area**.
5. To restore the flat projects view while still showing selected areas, change
   `Projects.GROUP_BY_AREA = true` to `Projects.GROUP_BY_AREA = false`
   in `lib/v_projects.luau`.
   This removes the groups, headers, separators and gutter, restores the
   flat order and repos card, and keeps the area filtering and controls.

On the phone the panel spans the block above the foot row. Its rows,
options, info, footer, scrim and gaps keep the find field active.
The list scrolls when the keyboard or landscape height leaves less room.

Find's closed-session matches follow the same areas in view as agents and
projects (0.134.0). Their folder determines their area. In the projects
view, matches with no project card appear on **Other folders** within
their area's group. A unit test covers the closed-session area filter;
the areas/Focus scenario has no sandbox check for this change.

Only a physical iPhone can prove its software keyboard, native selection,
touch timing, safe areas and performance; the sandbox checks layout and
event dispatch with the phone shell.
