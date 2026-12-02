-- Written by wrap.sh from the JSON files beside it; do not edit.
return {
	["which"] = [==[
{
  "contract": 1,
  "about": "Cases for which(anchors, areas file). docs/reference/areas-file.md section 3 defines the rules. Every implementation runs every case.",
  "home": "/Users/u",
  "areas_file": {
    "version": 1,
    "owner": "tools",
    "areas": [
      { "name": "dev", "paths": ["~/source"] },
      { "name": "oss", "paths": ["~/source/runner", "~/source/plugins/"], "allow": ["training-routes"] },
      { "name": "research", "paths": ["~/papers", "~/source/citer"] },
      { "name": "open-tools", "paths": ["~/source/citer"], "allow": ["training-routes"] },
      { "name": "clients", "paths": ["~/clients"], "deny": ["client-data"] },
      { "name": "work", "paths": ["~/work"], "allow": ["fast-routes"], "deny": ["nda"] },
      { "name": "acme", "paths": ["~/work/acme"], "allow": ["fast-routes", "training-routes"], "deny": ["acme-only"] },
      { "name": "quiet", "paths": ["~/work/quiet"], "deny": ["nda"] },
      { "name": "shared-a", "paths": ["~/shared"], "allow": ["g1", "g2"] },
      { "name": "shared-b", "paths": ["~/shared"], "allow": ["g2"], "deny": ["l1"] },
      { "name": "my-skills", "paths": ["~/.agents/skills/mine"] },
      { "name": "old-keys", "paths": ["~/old"], "grants": ["g1"], "limits": ["l1"] },
      { "name": "broken", "paths": ["relative/path", ""] }
    ],
    "restricted": { "training-routes": {}, "fast-routes": {}, "g1": {}, "g2": {} },
    "deny": { "client-data": {}, "nda": {}, "acme-only": {}, "l1": {} }
  },
  "cases": [
    { "name": "an area folder itself", "anchors": ["~/source"],
      "expect": { "areas": ["dev"], "allow": [], "deny": [], "in_area": true } },
    { "name": "a file deep under an area folder", "anchors": ["~/source/editor/src/a.ts"],
      "expect": { "areas": ["dev"], "allow": [], "deny": [], "in_area": true } },
    { "name": "a sibling whose name starts with an area folder's name is not in it", "anchors": ["~/sourcebase/x"],
      "expect": { "areas": [], "allow": [], "deny": [], "in_area": false } },
    { "name": "the deeper area comes first and gives the allow", "anchors": ["~/source/runner/src"],
      "expect": { "areas": ["oss", "dev"], "allow": ["training-routes"], "deny": [], "in_area": true } },
    { "name": "a trailing slash in the areas file changes nothing", "anchors": ["~/source/plugins/radar"],
      "expect": { "areas": ["oss", "dev"], "allow": ["training-routes"], "deny": [], "in_area": true } },
    { "name": "a folder in two areas at the same depth has an allow that either one gives", "anchors": ["~/source/citer/x"],
      "expect": { "areas": ["research", "open-tools", "dev"], "allow": ["training-routes"], "deny": [], "in_area": true } },
    { "name": "an area's first path", "anchors": ["~/papers/notes"],
      "expect": { "areas": ["research"], "allow": [], "deny": [], "in_area": true } },
    { "name": "an area with a deny", "anchors": ["~/clients/project-a/a.md"],
      "expect": { "areas": ["clients"], "allow": [], "deny": ["client-data"], "in_area": true } },
    { "name": "allow comes from the deepest area; deny unites over every matching area", "anchors": ["~/work/acme/repo"],
      "expect": { "areas": ["acme", "work"], "allow": ["fast-routes", "training-routes"], "deny": ["acme-only", "nda"], "in_area": true } },
    { "name": "the deepest area allows nothing, so the path has no allow; a deny that two matching areas name is given once", "anchors": ["~/work/quiet/notes"],
      "expect": { "areas": ["quiet", "work"], "allow": [], "deny": ["nda"], "in_area": true } },
    { "name": "only the broader area matches", "anchors": ["~/work/other"],
      "expect": { "areas": ["work"], "allow": ["fast-routes"], "deny": ["nda"], "in_area": true } },
    { "name": "two areas with the same folder: areas-file order, allow unites, deny unites", "anchors": ["~/shared/x"],
      "expect": { "areas": ["shared-a", "shared-b"], "allow": ["g1", "g2"], "deny": ["l1"], "in_area": true } },
    { "name": "a home path in no area is not in an area", "anchors": ["~/Documents/tax.pdf"],
      "expect": { "areas": [], "allow": [], "deny": [], "in_area": false } },
    { "name": "the home folder itself", "anchors": ["~"],
      "expect": { "areas": [], "allow": [], "deny": [], "in_area": false } },
    { "name": "a linked worktree: the second anchor is the same place in the primary checkout", "anchors": ["/tmp/wt/feature/src", "~/source/runner/src"],
      "expect": { "areas": ["oss", "dev"], "allow": ["training-routes"], "deny": [], "in_area": true } },
    { "name": "the same worktree path with no second anchor", "anchors": ["/tmp/wt/feature/src"],
      "expect": { "areas": [], "allow": [], "deny": [], "in_area": false } },
    { "name": "an anchor with double slashes, dot segments and a trailing slash", "anchors": ["~/source//editor/./src/../"],
      "expect": { "areas": ["dev"], "allow": [], "deny": [], "in_area": true } },
    { "name": "an area with no usable path matches nothing", "anchors": ["~/relative/path"],
      "expect": { "areas": [], "allow": [], "deny": [], "in_area": false } },
    { "name": "an anchor that is not absolute is not valid and matches nothing", "anchors": ["relative/x"],
      "expect": { "areas": [], "allow": [], "deny": [], "in_area": false } },
    { "name": "the old keys grants and limits on an area have no meaning", "anchors": ["~/old/x"],
      "expect": { "areas": ["old-keys"], "allow": [], "deny": [], "in_area": true } }
  ]
}
]==],
	["areas-file"] = [==[
{
  "contract": 1,
  "about": "Cases for reading the areas file. docs/reference/areas-file.md section 2 defines the rules. `file: null` means the file does not exist; a string is the raw text of a file that is not JSON. `expect.present: false` means the reader behaves as with no areas file. `names` lists the areas the reader keeps, in order.",
  "cases": [
    { "name": "no file", "file": null, "expect": { "present": false } },
    { "name": "text that is not JSON", "file": "{ not json", "expect": { "present": false } },
    { "name": "another version is read as absent", "file": { "version": 2, "owner": "tools", "areas": [{ "name": "dev", "paths": ["~/source"] }] }, "expect": { "present": false } },
    { "name": "areas that is not an array is read as absent", "file": { "version": 1, "areas": { "dev": { "paths": ["~/source"] } } }, "expect": { "present": false } },
    { "name": "the old key domains has no meaning: a file with domains and no areas is read as absent", "file": { "version": 1, "owner": "tools", "domains": [{ "name": "dev", "paths": ["~/source"] }] }, "expect": { "present": false } },
    { "name": "no owner key means hand", "file": { "version": 1, "areas": [{ "name": "dev", "paths": ["~/source"] }] },
      "expect": { "present": true, "owner": "hand", "names": ["dev"] } },
    { "name": "an owner value that is not known means hand", "file": { "version": 1, "owner": "everyone", "areas": [] },
      "expect": { "present": true, "owner": "hand", "names": [] } },
    { "name": "owner tools", "file": { "version": 1, "owner": "tools", "areas": [{ "name": "dev", "paths": ["~/source"] }] },
      "expect": { "present": true, "owner": "tools", "names": ["dev"] } },
    { "name": "an area with a name that is not valid is skipped", "file": { "version": 1, "owner": "tools", "areas": [
        { "name": "Dev", "paths": ["~/a"] },
        { "name": "has space", "paths": ["~/b"] },
        { "name": "", "paths": ["~/c"] },
        { "name": "-x", "paths": ["~/d"] },
        { "name": "abcdefghijklmnopqrstuvwxyz0123456", "paths": ["~/e"] },
        { "paths": ["~/f"] },
        { "name": "ok_1-a", "paths": ["~/g"] },
        { "name": "abcdefghijklmnopqrstuvwxyz012345", "paths": ["~/h"] }
      ] },
      "expect": { "present": true, "owner": "tools", "names": ["ok_1-a", "abcdefghijklmnopqrstuvwxyz012345"] } },
    { "name": "a name that an earlier area has is skipped", "file": { "version": 1, "owner": "tools", "areas": [
        { "name": "dev", "paths": ["~/source"] },
        { "name": "dev", "paths": ["~/code"] },
        { "name": "personal", "paths": ["~/personal"] }
      ] },
      "expect": { "present": true, "owner": "tools", "names": ["dev", "personal"] } },
    { "name": "an area with no valid path stays in the list; it matches nothing", "file": { "version": 1, "owner": "tools", "areas": [
        { "name": "broken", "paths": ["relative/path"] },
        { "name": "empty", "paths": [] },
        { "name": "none" }
      ] },
      "expect": { "present": true, "owner": "tools", "names": ["broken", "empty", "none"] } },
    { "name": "an area a program made, and keys the reader does not know", "file": { "version": 1, "owner": "tools", "x-top": 1, "areas": [
        { "name": "a", "paths": ["~/a"], "from": "pattern", "x-note": "kept" },
        { "name": "b", "paths": ["~/b"], "from": "seed" }
      ], "editors": { "some-tool": { "k": 1 } } },
      "expect": { "present": true, "owner": "tools", "names": ["a", "b"] } }
  ]
}
]==],
	["focus"] = [==[
{
  "contract": 1,
  "about": "Cases for the focus view. docs/reference/areas-file.md section 4 defines the rules. `file: null` means the focus file does not exist.",
  "areas_file": {
    "version": 1,
    "areas": [
      { "name": "dev", "paths": ["~/source"] },
      { "name": "oss", "paths": ["~/source/runner"] },
      { "name": "personal", "paths": ["~/personal"] },
      { "name": "research", "paths": ["~/papers"] }
    ]
  },
  "resolve": [
    { "name": "no focus file means everything", "file": null, "expect": null },
    { "name": "null means everything", "file": { "version": 1, "areas": null, "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "an empty list means everything", "file": { "version": 1, "areas": [], "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "two known names", "file": { "version": 1, "areas": ["dev", "research"], "at": 1794450000, "by": "test" }, "expect": ["dev", "research"] },
    { "name": "the view is in areas-file order", "file": { "version": 1, "areas": ["research", "dev"], "at": 1794450000, "by": "test" }, "expect": ["dev", "research"] },
    { "name": "an unknown name is dropped", "file": { "version": 1, "areas": ["dev", "nope"], "at": 1794450000, "by": "test" }, "expect": ["dev"] },
    { "name": "no known name is left, so everything", "file": { "version": 1, "areas": ["nope"], "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "a repeated name counts once", "file": { "version": 1, "areas": ["personal", "personal"], "at": 1794450000, "by": "test" }, "expect": ["personal"] },
    { "name": "another version is read as no focus", "file": { "version": 2, "areas": ["dev"], "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "a value of the wrong type is read as no focus", "file": { "version": 1, "areas": "dev", "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "the old key domains has no meaning: with no areas and no mode the view is everything", "file": { "version": 1, "domains": ["dev"], "at": 1794450000, "by": "test" }, "expect": null }
  ],
  "matches": [
    { "name": "no focus shows an item in an area", "view": null, "areas": ["personal"], "expect": true },
    { "name": "no focus shows an item in no area", "view": null, "areas": [], "expect": true },
    { "name": "one shared name is enough", "view": ["dev"], "areas": ["oss", "dev"], "expect": true },
    { "name": "no shared name", "view": ["dev"], "areas": ["personal"], "expect": false },
    { "name": "an item in no area does not match a focus; what a consumer does with it is its own choice", "view": ["dev"], "areas": [], "expect": false }
  ]
}
]==],
	["focus-modes"] = [==[
{
  "contract": 1,
  "about": "Cases for the focus file when it names a mode. docs/reference/areas-file.md section 4 defines the rules, and section 2 defines `modes` on an area. In `resolve`, `expect` is the view; null means everything. In `known`, `expect` is the list of modes that the writer knows, for an editor; `file: null` means the focus file does not exist. The cases of focus.json hold too.",
  "areas_file": {
    "version": 1,
    "areas": [
      { "name": "dev", "paths": ["~/source"], "modes": ["Work"] },
      { "name": "oss", "paths": ["~/source/runner"], "projects_folder": false, "modes": ["Work", "Personal"] },
      { "name": "personal", "paths": ["~/personal"], "modes": ["Personal", "", 7, "Sleep"] },
      { "name": "research", "paths": ["~/papers"], "modes": ["Work", "Work"] },
      { "name": "clients", "paths": ["~/clients"], "modes": "Work" },
      { "name": "media", "paths": ["~/media"], "modes": ["Do Not Disturb"] },
      { "name": "quiet", "paths": ["~/quiet"] },
      { "name": "Not Valid", "paths": ["~/x"], "modes": ["Work"] },
      { "name": "dev", "paths": ["~/other"], "modes": ["Personal"] },
      { "name": "nopath", "paths": ["relative/x"], "modes": ["Night"] }
    ]
  },
  "resolve": [
    { "name": "a mode gives the areas that list it, in areas-file order, each once", "file": { "version": 1, "mode": "Work", "at": 1794450000, "by": "test" }, "expect": ["dev", "oss", "research"] },
    { "name": "a second mode; an area that the reader skips gives nothing", "file": { "version": 1, "mode": "Personal", "at": 1794450000, "by": "test" }, "expect": ["oss", "personal"] },
    { "name": "entries of an area's list that are not names are ignored", "file": { "version": 1, "mode": "Sleep", "at": 1794450000, "by": "test" }, "expect": ["personal"] },
    { "name": "a mode name may hold spaces", "file": { "version": 1, "mode": "Do Not Disturb", "at": 1794450000, "by": "test" }, "expect": ["media"] },
    { "name": "an area with no valid path is still a name", "file": { "version": 1, "mode": "Night", "at": 1794450000, "by": "test" }, "expect": ["nopath"] },
    { "name": "a mode that no area lists means everything", "file": { "version": 1, "mode": "Driving", "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "names compare exactly: another letter case is another mode", "file": { "version": 1, "mode": "work", "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "names compare exactly: a space at the start is not removed", "file": { "version": 1, "mode": " Work", "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "an empty mode is no mode, also when an area lists an empty string", "file": { "version": 1, "mode": "", "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "a mode that is not a string is no mode, also when an area lists that value", "file": { "version": 1, "mode": 7, "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "a null mode means everything", "file": { "version": 1, "mode": null, "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "a list of areas wins over the mode", "file": { "version": 1, "mode": "Work", "areas": ["personal"], "at": 1794450000, "by": "test" }, "expect": ["personal"] },
    { "name": "a list with no known name does not fall back to the mode", "file": { "version": 1, "mode": "Work", "areas": ["nope"], "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "an empty list is a direct focus on everything, also with a mode", "file": { "version": 1, "mode": "Work", "areas": [], "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "a null list leaves the mode to decide", "file": { "version": 1, "mode": "Work", "areas": null, "at": 1794450000, "by": "test" }, "expect": ["dev", "oss", "research"] },
    { "name": "a list of the wrong type leaves the mode to decide", "file": { "version": 1, "mode": "Personal", "areas": "personal", "at": 1794450000, "by": "test" }, "expect": ["oss", "personal"] },
    { "name": "another version is read as no focus", "file": { "version": 2, "mode": "Work", "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "no version is read as no focus", "file": { "mode": "Work", "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "the list of known modes does not change the view", "file": { "version": 1, "mode": "Personal", "modes": ["Work"], "at": 1794450000, "by": "test" }, "expect": ["oss", "personal"] },
    { "name": "a list of known modes with no mode means everything", "file": { "version": 1, "modes": ["Work"], "at": 1794450000, "by": "test" }, "expect": null }
  ],
  "known": [
    { "name": "the list of the writer, in its order", "file": { "version": 1, "mode": "Work", "modes": ["Work", "Personal", "Do Not Disturb", "Sleep"], "at": 1794450000, "by": "test" }, "expect": ["Work", "Personal", "Do Not Disturb", "Sleep"] },
    { "name": "entries that are not names are ignored, and a name counts once", "file": { "version": 1, "mode": "Work", "modes": ["Work", "", 7, "Work", "Sleep"], "at": 1794450000, "by": "test" }, "expect": ["Work", "Sleep"] },
    { "name": "the list does not need a mode", "file": { "version": 1, "mode": null, "modes": ["Work"], "at": 1794450000, "by": "test" }, "expect": ["Work"] },
    { "name": "the mode now is not added to the list", "file": { "version": 1, "mode": "Reading", "modes": ["Work"], "at": 1794450000, "by": "test" }, "expect": ["Work"] },
    { "name": "a value that is not a list means none", "file": { "version": 1, "mode": "Work", "modes": "Work", "at": 1794450000, "by": "test" }, "expect": [] },
    { "name": "no key means none", "file": { "version": 1, "mode": "Work", "at": 1794450000, "by": "test" }, "expect": [] },
    { "name": "another version is read as no focus, so none", "file": { "version": 2, "mode": "Work", "modes": ["Work"], "at": 1794450000, "by": "test" }, "expect": [] },
    { "name": "no file means none", "file": null, "expect": [] }
  ]
}
]==],
	["focus-looks"] = [==[
{
  "contract": 1,
  "about": "Cases for `looks` in the focus file. docs/reference/areas-file.md section 4 defines the rules. In `looks`, `expect` is the map from a mode name to its look, with only the keys that count; `file: null` means the focus file does not exist. In `resolve`, `expect` is the view; null means everything. The cases of focus.json and focus-modes.json hold too.",
  "areas_file": {
    "version": 1,
    "areas": [
      { "name": "dev", "paths": ["~/source"], "modes": ["Work"] },
      { "name": "personal", "paths": ["~/personal"], "modes": ["Personal"] }
    ]
  },
  "looks": [
    { "name": "a look for each mode, as the writer gives it",
      "file": { "version": 1, "mode": "Work", "modes": ["Work", "Personal"], "looks": { "Work": { "symbol": "person.lanyardcard.fill", "tint": "systemTealColor" }, "Personal": { "symbol": "person.fill", "tint": "systemPurpleColor" } }, "at": 1794450000, "by": "test" },
      "expect": { "Work": { "symbol": "person.lanyardcard.fill", "tint": "systemTealColor" }, "Personal": { "symbol": "person.fill", "tint": "systemPurpleColor" } } },
    { "name": "a symbol alone, and a tint alone",
      "file": { "version": 1, "mode": "Work", "looks": { "Work": { "symbol": "briefcase.fill" }, "Sleep": { "tint": "systemIndigoColor" } }, "at": 1794450000, "by": "test" },
      "expect": { "Work": { "symbol": "briefcase.fill" }, "Sleep": { "tint": "systemIndigoColor" } } },
    { "name": "an entry that is not a map is ignored",
      "file": { "version": 1, "mode": "Work", "looks": { "Work": "briefcase.fill", "Personal": ["person.fill"], "Sleep": null, "Study": 7, "Reading": { "symbol": "book.fill" } }, "at": 1794450000, "by": "test" },
      "expect": { "Reading": { "symbol": "book.fill" } } },
    { "name": "a value that is not a string, or that is empty, is absent; an entry with neither is ignored",
      "file": { "version": 1, "mode": "Work", "looks": { "Work": { "symbol": 7, "tint": "systemTealColor" }, "Personal": { "symbol": "", "tint": "" }, "Sleep": { "symbol": "bed.double.fill", "tint": null }, "Study": {} }, "at": 1794450000, "by": "test" },
      "expect": { "Work": { "tint": "systemTealColor" }, "Sleep": { "symbol": "bed.double.fill" } } },
    { "name": "other keys of an entry are ignored",
      "file": { "version": 1, "mode": "Work", "looks": { "Work": { "symbol": "briefcase.fill", "tint": "systemTealColor", "style": "hierarchical", "name": "Job" } }, "at": 1794450000, "by": "test" },
      "expect": { "Work": { "symbol": "briefcase.fill", "tint": "systemTealColor" } } },
    { "name": "names are exact strings: no change of letter case, no trimming",
      "file": { "version": 1, "mode": "Work", "looks": { "work": { "symbol": "a" }, "Work": { "symbol": "b" }, " Work": { "symbol": "c" } }, "at": 1794450000, "by": "test" },
      "expect": { "work": { "symbol": "a" }, "Work": { "symbol": "b" }, " Work": { "symbol": "c" } } },
    { "name": "an empty name is ignored",
      "file": { "version": 1, "mode": "Work", "looks": { "": { "symbol": "a" }, "Work": { "symbol": "b" } }, "at": 1794450000, "by": "test" },
      "expect": { "Work": { "symbol": "b" } } },
    { "name": "a look needs its name neither in `modes` nor as the `mode`",
      "file": { "version": 1, "mode": "Work", "modes": ["Work"], "looks": { "Gone": { "symbol": "moon.fill", "tint": "systemIndigoColor" } }, "at": 1794450000, "by": "test" },
      "expect": { "Gone": { "symbol": "moon.fill", "tint": "systemIndigoColor" } } },
    { "name": "a list is not a map: none",
      "file": { "version": 1, "mode": "Work", "looks": [{ "symbol": "briefcase.fill" }], "at": 1794450000, "by": "test" },
      "expect": {} },
    { "name": "a string is not a map: none",
      "file": { "version": 1, "mode": "Work", "looks": "briefcase.fill", "at": 1794450000, "by": "test" },
      "expect": {} },
    { "name": "no `looks` key means none",
      "file": { "version": 1, "mode": "Work", "modes": ["Work"], "at": 1794450000, "by": "test" },
      "expect": {} },
    { "name": "another version is read as no focus, so none",
      "file": { "version": 2, "mode": "Work", "looks": { "Work": { "symbol": "briefcase.fill" } }, "at": 1794450000, "by": "test" },
      "expect": {} },
    { "name": "a file that is not a map means none",
      "file": [{ "looks": { "Work": { "symbol": "briefcase.fill" } } }],
      "expect": {} },
    { "name": "no file means none",
      "file": null,
      "expect": {} }
  ],
  "resolve": [
    { "name": "a look does not change the view: the mode decides",
      "file": { "version": 1, "mode": "Work", "looks": { "Personal": { "symbol": "person.fill" } }, "at": 1794450000, "by": "test" },
      "expect": ["dev"] },
    { "name": "a look is not a focus: with no mode and no areas the view is everything",
      "file": { "version": 1, "looks": { "Work": { "symbol": "briefcase.fill" } }, "at": 1794450000, "by": "test" },
      "expect": null },
    { "name": "a direct focus decides alone, also beside looks",
      "file": { "version": 1, "areas": ["personal"], "mode": "Work", "looks": { "Work": { "symbol": "briefcase.fill" } }, "at": 1794450000, "by": "test" },
      "expect": ["personal"] }
  ]
}
]==],
	["seed"] = [==[
{
  "contract": 1,
  "about": "Cases for seeding the areas file from an older store. docs/reference/areas-file.md section 6 defines the rules. Each case applies its steps in order to `start` (null = no areas file). `source` is `seed` (a program that knows only folders, such as Simul) or `import` (the CLI import of domains.yml). The order of the `areas` array is not compared; names, paths and keys are.",
  "home": "/Users/u",
  "cases": [
    {
      "name": "a seed, then an import: the import gives the name and removes the mark",
      "start": null,
      "steps": [
        { "source": "seed", "entries": [{ "name": "dev", "paths": ["~/source"] }] },
        { "source": "import", "entries": [
          { "name": "development", "paths": ["~/source"] },
          { "name": "research", "paths": ["~/papers", "~/source/citer"] }
        ] }
      ],
      "expect": { "version": 1, "owner": "tools", "areas": [
        { "name": "development", "paths": ["~/source"] },
        { "name": "research", "paths": ["~/papers", "~/source/citer"] }
      ] }
    },
    {
      "name": "the same two steps in the other order give the same areas",
      "start": null,
      "steps": [
        { "source": "import", "entries": [
          { "name": "development", "paths": ["~/source"] },
          { "name": "research", "paths": ["~/papers", "~/source/citer"] }
        ] },
        { "source": "seed", "entries": [{ "name": "dev", "paths": ["~/source"] }] }
      ],
      "expect": { "version": 1, "owner": "tools", "areas": [
        { "name": "development", "paths": ["~/source"] },
        { "name": "research", "paths": ["~/papers", "~/source/citer"] }
      ] }
    },
    {
      "name": "a seed alone carries the mark",
      "start": null,
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["~/source"] }] }],
      "expect": { "version": 1, "owner": "tools", "areas": [
        { "name": "dev", "paths": ["~/source"], "from": "seed" }
      ] }
    },
    {
      "name": "an area that a person named keeps its name; the import adds what it lacks",
      "start": { "version": 1, "owner": "tools", "areas": [{ "name": "code", "paths": ["~/source"] }] },
      "steps": [{ "source": "import", "entries": [{ "name": "dev", "paths": ["~/source", "~/extra"], "deny": ["x"] }] }],
      "expect": { "version": 1, "owner": "tools", "areas": [
        { "name": "code", "paths": ["~/source", "~/extra"], "deny": ["x"] }
      ] }
    },
    {
      "name": "a key that is there is not changed; a missing key is added",
      "start": { "version": 1, "owner": "tools", "areas": [{ "name": "dev", "paths": ["~/source"], "allow": ["a"] }] },
      "steps": [{ "source": "import", "entries": [{ "name": "dev", "paths": ["~/source"], "allow": ["b"], "remove": ["skill:x"] }] }],
      "expect": { "version": 1, "owner": "tools", "areas": [
        { "name": "dev", "paths": ["~/source"], "allow": ["a"], "remove": ["skill:x"] }
      ] }
    },
    {
      "name": "a new first path whose name is taken gets a number",
      "start": { "version": 1, "owner": "tools", "areas": [{ "name": "dev", "paths": ["~/code"] }] },
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["~/source"] }] }],
      "expect": { "version": 1, "owner": "tools", "areas": [
        { "name": "dev", "paths": ["~/code"] },
        { "name": "dev-2", "paths": ["~/source"], "from": "seed" }
      ] }
    },
    {
      "name": "the number goes up until the name is free",
      "start": { "version": 1, "owner": "tools", "areas": [{ "name": "dev", "paths": ["~/code"] }, { "name": "dev-2", "paths": ["~/x"] }] },
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["~/source"] }] }],
      "expect": { "version": 1, "owner": "tools", "areas": [
        { "name": "dev", "paths": ["~/code"] },
        { "name": "dev-2", "paths": ["~/x"] },
        { "name": "dev-3", "paths": ["~/source"], "from": "seed" }
      ] }
    },
    {
      "name": "an import cannot give a name that another area has; the mark still goes",
      "start": { "version": 1, "owner": "tools", "areas": [
        { "name": "dev", "paths": ["~/code"] },
        { "name": "dev-2", "paths": ["~/source"], "from": "seed" }
      ] },
      "steps": [{ "source": "import", "entries": [{ "name": "dev", "paths": ["~/source"] }] }],
      "expect": { "version": 1, "owner": "tools", "areas": [
        { "name": "dev", "paths": ["~/code"] },
        { "name": "dev-2", "paths": ["~/source"] }
      ] }
    },
    {
      "name": "first paths are compared after normalization",
      "start": { "version": 1, "owner": "tools", "areas": [{ "name": "dev", "paths": ["~/source/"] }] },
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["/Users/u/source"] }] }],
      "expect": { "version": 1, "owner": "tools", "areas": [{ "name": "dev", "paths": ["~/source/"] }] }
    },
    {
      "name": "keys the seeder does not know are kept",
      "start": { "version": 1, "owner": "tools", "areas": [{ "name": "personal", "paths": ["~/personal"], "x-note": 1 }], "x-old": ["/usr"], "editors": { "other-tool": { "k": true } } },
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["~/source"] }] }],
      "expect": { "version": 1, "owner": "tools", "areas": [
        { "name": "personal", "paths": ["~/personal"], "x-note": 1 },
        { "name": "dev", "paths": ["~/source"], "from": "seed" }
      ], "x-old": ["/usr"], "editors": { "other-tool": { "k": true } } }
    },
    {
      "name": "owner hand: a program does not write",
      "start": { "version": 1, "owner": "hand", "areas": [{ "name": "personal", "paths": ["~/personal"] }] },
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["~/source"] }] }],
      "refused": true,
      "expect": { "version": 1, "owner": "hand", "areas": [{ "name": "personal", "paths": ["~/personal"] }] }
    }
  ]
}
]==],
	["projects-folder"] = [==[
{
  "contract": 1,
  "about": "Cases for the projects folder of an area. docs/reference/areas-file.md section 2 defines the rules. `expect.projects_folder` is the projects folder in normal form, or null when the area has none.",
  "home": "/Users/u",
  "cases": [
    { "name": "the first path is the projects folder", "area": { "name": "dev", "paths": ["~/source", "~/extra"] }, "expect": { "projects_folder": "/Users/u/source" } },
    { "name": "the projects folder is in normal form", "area": { "name": "dev", "paths": ["~/source//x/"] }, "expect": { "projects_folder": "/Users/u/source/x" } },
    { "name": "a first path that is not valid is skipped", "area": { "name": "dev", "paths": ["relative/x", "/srv/code"] }, "expect": { "projects_folder": "/srv/code" } },
    { "name": "projects_folder false: no projects folder", "area": { "name": "oss", "paths": ["~/source/citer", "~/source/reader"], "projects_folder": false }, "expect": { "projects_folder": null } },
    { "name": "projects_folder true changes nothing", "area": { "name": "dev", "paths": ["~/source"], "projects_folder": true }, "expect": { "projects_folder": "/Users/u/source" } },
    { "name": "only the value false removes the projects folder", "area": { "name": "dev", "paths": ["~/source"], "projects_folder": 0 }, "expect": { "projects_folder": "/Users/u/source" } },
    { "name": "a text value changes nothing", "area": { "name": "dev", "paths": ["~/source"], "projects_folder": "false" }, "expect": { "projects_folder": "/Users/u/source" } },
    { "name": "no valid path: no projects folder", "area": { "name": "broken", "paths": ["relative/x"] }, "expect": { "projects_folder": null } }
  ]
}
]==],
}
