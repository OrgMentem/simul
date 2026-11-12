-- Written by wrap.sh from the JSON files beside it; do not edit.
-- Contract commit: 57d6ddb
return {
	which = [==[
{
  "contract": 1,
  "about": "Cases for which(anchors, registry). CONTRACT.md section 3 defines the rules. Every implementation runs every case.",
  "home": "/Users/u",
  "registry": {
    "version": 1,
    "owner": "tools",
    "domains": [
      { "name": "dev", "paths": ["~/@dev"] },
      { "name": "oss", "paths": ["~/@dev/rumen", "~/@dev/tern-plugins/"], "grants": ["training-routes"] },
      { "name": "research", "paths": ["~/@research", "~/@dev/zotio"] },
      { "name": "open-tools", "paths": ["~/@dev/zotio"], "grants": ["training-routes"] },
      { "name": "clients", "paths": ["~/@clients"], "limits": ["client-data"] },
      { "name": "work", "paths": ["~/@work"], "grants": ["fast-routes"], "limits": ["nda"] },
      { "name": "acme", "paths": ["~/@work/acme"], "grants": ["fast-routes", "training-routes"], "limits": ["acme-only"] },
      { "name": "quiet", "paths": ["~/@work/quiet"], "limits": ["nda"] },
      { "name": "shared-a", "paths": ["~/@shared"], "grants": ["g1", "g2"] },
      { "name": "shared-b", "paths": ["~/@shared"], "grants": ["g2"], "limits": ["l1"] },
      { "name": "my-skills", "paths": ["~/.agents/skills/mine"] },
      { "name": "broken", "paths": ["relative/path", ""] }
    ],
    "grants": { "training-routes": {}, "fast-routes": {}, "g1": {}, "g2": {} },
    "limits": { "client-data": {}, "nda": {}, "acme-only": {}, "l1": {} },
    "neutral": ["/usr", "/opt/homebrew", "~/.agents/skills"]
  },
  "cases": [
    { "name": "a domain folder itself", "anchors": ["~/@dev"],
      "expect": { "domains": ["dev"], "grants": [], "limits": [], "listed": true, "neutral": false } },
    { "name": "a file deep under a domain folder", "anchors": ["~/@dev/orbit-maps/src/a.ts"],
      "expect": { "domains": ["dev"], "grants": [], "limits": [], "listed": true, "neutral": false } },
    { "name": "a sibling whose name starts with a domain folder's name is not in it", "anchors": ["~/@developer/x"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": false } },
    { "name": "the deeper domain comes first and gives the grants", "anchors": ["~/@dev/rumen/src"],
      "expect": { "domains": ["oss", "dev"], "grants": ["training-routes"], "limits": [], "listed": true, "neutral": false } },
    { "name": "a trailing slash in the registry changes nothing", "anchors": ["~/@dev/tern-plugins/agent-radar"],
      "expect": { "domains": ["oss", "dev"], "grants": ["training-routes"], "limits": [], "listed": true, "neutral": false } },
    { "name": "a folder in two domains at the same depth has a grant that either one gives", "anchors": ["~/@dev/zotio/x"],
      "expect": { "domains": ["research", "open-tools", "dev"], "grants": ["training-routes"], "limits": [], "listed": true, "neutral": false } },
    { "name": "a domain's first path", "anchors": ["~/@research/notes"],
      "expect": { "domains": ["research"], "grants": [], "limits": [], "listed": true, "neutral": false } },
    { "name": "a domain with a limit", "anchors": ["~/@clients/ACME101/a.md"],
      "expect": { "domains": ["clients"], "grants": [], "limits": ["client-data"], "listed": true, "neutral": false } },
    { "name": "grants come from the deepest domain; limits unite over every matching domain", "anchors": ["~/@work/acme/repo"],
      "expect": { "domains": ["acme", "work"], "grants": ["fast-routes", "training-routes"], "limits": ["acme-only", "nda"], "listed": true, "neutral": false } },
    { "name": "the deepest domain has no grants, so the path has none; a limit that two matching domains name is listed once", "anchors": ["~/@work/quiet/notes"],
      "expect": { "domains": ["quiet", "work"], "grants": [], "limits": ["nda"], "listed": true, "neutral": false } },
    { "name": "only the broader domain matches", "anchors": ["~/@work/other"],
      "expect": { "domains": ["work"], "grants": ["fast-routes"], "limits": ["nda"], "listed": true, "neutral": false } },
    { "name": "two domains with the same folder: registry order, grants unite, limits unite", "anchors": ["~/@shared/x"],
      "expect": { "domains": ["shared-a", "shared-b"], "grants": ["g1", "g2"], "limits": ["l1"], "listed": true, "neutral": false } },
    { "name": "a home path in no domain is not listed and not neutral", "anchors": ["~/Documents/tax.pdf"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": false } },
    { "name": "the home folder itself", "anchors": ["~"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": false } },
    { "name": "a system path under a neutral root", "anchors": ["/usr/lib/libz.dylib"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": true } },
    { "name": "a skill file under a neutral root", "anchors": ["~/.agents/skills/herdr/SKILL.md"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": true } },
    { "name": "a domain wins over the neutral list", "anchors": ["~/.agents/skills/mine/x"],
      "expect": { "domains": ["my-skills"], "grants": [], "limits": [], "listed": true, "neutral": false } },
    { "name": "/tmp is not neutral unless the registry lists it", "anchors": ["/tmp/scratch.txt"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": false } },
    { "name": "a linked worktree: the second anchor is the same place in the primary checkout", "anchors": ["/tmp/wt/feature/src", "~/@dev/rumen/src"],
      "expect": { "domains": ["oss", "dev"], "grants": ["training-routes"], "limits": [], "listed": true, "neutral": false } },
    { "name": "the same worktree path with no second anchor", "anchors": ["/tmp/wt/feature/src"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": false } },
    { "name": "an anchor with double slashes, dot segments and a trailing slash", "anchors": ["~/@dev//orbit-maps/./src/../"],
      "expect": { "domains": ["dev"], "grants": [], "limits": [], "listed": true, "neutral": false } },
    { "name": "a path whose name starts with a neutral root's name is not neutral", "anchors": ["/usrlocal/x"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": false } },
    { "name": "a domain with no usable path matches nothing", "anchors": ["~/relative/path"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": false } },
    { "name": "an anchor that is not absolute is not valid and matches nothing", "anchors": ["relative/x"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": false } },
    { "name": "neutral is judged on the first anchor only", "anchors": ["/usr/src/wt", "~/Documents/repo"],
      "expect": { "domains": [], "grants": [], "limits": [], "listed": false, "neutral": true } }
  ]
}
]==],
	registry = [==[
{
  "contract": 1,
  "about": "Cases for reading the registry file. CONTRACT.md section 2 defines the rules. `file: null` means the file does not exist; a string is the raw text of a file that is not JSON. `expect.present: false` means the reader behaves as with no registry. `names` lists the domains the reader keeps, in order.",
  "cases": [
    { "name": "no file", "file": null, "expect": { "present": false } },
    { "name": "text that is not JSON", "file": "{ not json", "expect": { "present": false } },
    { "name": "another version is read as absent", "file": { "version": 2, "owner": "tools", "domains": [{ "name": "dev", "paths": ["~/@dev"] }] }, "expect": { "present": false } },
    { "name": "domains that is not an array is read as absent", "file": { "version": 1, "domains": { "dev": { "paths": ["~/@dev"] } } }, "expect": { "present": false } },
    { "name": "no owner key means hand", "file": { "version": 1, "domains": [{ "name": "dev", "paths": ["~/@dev"] }] },
      "expect": { "present": true, "owner": "hand", "names": ["dev"] } },
    { "name": "an owner value that is not known means hand", "file": { "version": 1, "owner": "everyone", "domains": [] },
      "expect": { "present": true, "owner": "hand", "names": [] } },
    { "name": "owner tools", "file": { "version": 1, "owner": "tools", "domains": [{ "name": "dev", "paths": ["~/@dev"] }] },
      "expect": { "present": true, "owner": "tools", "names": ["dev"] } },
    { "name": "a domain with a name that is not valid is skipped", "file": { "version": 1, "owner": "tools", "domains": [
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
    { "name": "a name that an earlier domain has is skipped", "file": { "version": 1, "owner": "tools", "domains": [
        { "name": "dev", "paths": ["~/@dev"] },
        { "name": "dev", "paths": ["~/code"] },
        { "name": "pim", "paths": ["~/@pim"] }
      ] },
      "expect": { "present": true, "owner": "tools", "names": ["dev", "pim"] } },
    { "name": "a domain with no valid path stays in the list; it matches nothing", "file": { "version": 1, "owner": "tools", "domains": [
        { "name": "broken", "paths": ["relative/path"] },
        { "name": "empty", "paths": [] },
        { "name": "none" }
      ] },
      "expect": { "present": true, "owner": "tools", "names": ["broken", "empty", "none"] } },
    { "name": "a domain a program made, and keys the reader does not know", "file": { "version": 1, "owner": "tools", "x-top": 1, "domains": [
        { "name": "a", "paths": ["~/a"], "from": "pattern", "x-note": "kept" },
        { "name": "b", "paths": ["~/b"], "from": "seed" }
      ], "editors": { "some-tool": { "k": 1 } } },
      "expect": { "present": true, "owner": "tools", "names": ["a", "b"] } }
  ]
}
]==],
	focus = [==[
{
  "contract": 1,
  "about": "Cases for the focus view. CONTRACT.md section 4 defines the rules. `file: null` means the focus file does not exist.",
  "registry": {
    "version": 1,
    "domains": [
      { "name": "dev", "paths": ["~/@dev"] },
      { "name": "oss", "paths": ["~/@dev/rumen"] },
      { "name": "pim", "paths": ["~/@pim"] },
      { "name": "research", "paths": ["~/@research"] }
    ]
  },
  "resolve": [
    { "name": "no focus file means everything", "file": null, "expect": null },
    { "name": "null means everything", "file": { "version": 1, "domains": null, "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "an empty list means everything", "file": { "version": 1, "domains": [], "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "two known names", "file": { "version": 1, "domains": ["dev", "research"], "at": 1794450000, "by": "test" }, "expect": ["dev", "research"] },
    { "name": "the view is in registry order", "file": { "version": 1, "domains": ["research", "dev"], "at": 1794450000, "by": "test" }, "expect": ["dev", "research"] },
    { "name": "an unknown name is dropped", "file": { "version": 1, "domains": ["dev", "nope"], "at": 1794450000, "by": "test" }, "expect": ["dev"] },
    { "name": "no known name is left, so everything", "file": { "version": 1, "domains": ["nope"], "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "a repeated name counts once", "file": { "version": 1, "domains": ["pim", "pim"], "at": 1794450000, "by": "test" }, "expect": ["pim"] },
    { "name": "another version is read as no focus", "file": { "version": 2, "domains": ["dev"], "at": 1794450000, "by": "test" }, "expect": null },
    { "name": "a value of the wrong type is read as no focus", "file": { "version": 1, "domains": "dev", "at": 1794450000, "by": "test" }, "expect": null }
  ],
  "matches": [
    { "name": "no focus shows an item in a domain", "view": null, "domains": ["pim"], "expect": true },
    { "name": "no focus shows an item in no domain", "view": null, "domains": [], "expect": true },
    { "name": "one shared name is enough", "view": ["dev"], "domains": ["oss", "dev"], "expect": true },
    { "name": "no shared name", "view": ["dev"], "domains": ["pim"], "expect": false },
    { "name": "an item in no domain does not match a focus; what a consumer does with it is its own choice", "view": ["dev"], "domains": [], "expect": false }
  ]
}
]==],
	seed = [==[
{
  "contract": 1,
  "about": "Cases for seeding the registry from an older store. CONTRACT.md section 6 defines the rules. Each case applies its steps in order to `start` (null = no registry file). `source` is `seed` (a program that knows only folders, such as Agent Radar) or `import` (the CLI import of domains.yml). The order of the `domains` array is not compared; names, paths and keys are.",
  "home": "/Users/u",
  "cases": [
    {
      "name": "a seed, then an import: the import gives the name and removes the mark",
      "start": null,
      "steps": [
        { "source": "seed", "entries": [{ "name": "dev", "paths": ["~/@dev"] }] },
        { "source": "import", "entries": [
          { "name": "development", "paths": ["~/@dev"] },
          { "name": "research", "paths": ["~/@research", "~/@dev/zotio"] }
        ] }
      ],
      "expect": { "version": 1, "owner": "tools", "domains": [
        { "name": "development", "paths": ["~/@dev"] },
        { "name": "research", "paths": ["~/@research", "~/@dev/zotio"] }
      ] }
    },
    {
      "name": "the same two steps in the other order give the same domains",
      "start": null,
      "steps": [
        { "source": "import", "entries": [
          { "name": "development", "paths": ["~/@dev"] },
          { "name": "research", "paths": ["~/@research", "~/@dev/zotio"] }
        ] },
        { "source": "seed", "entries": [{ "name": "dev", "paths": ["~/@dev"] }] }
      ],
      "expect": { "version": 1, "owner": "tools", "domains": [
        { "name": "development", "paths": ["~/@dev"] },
        { "name": "research", "paths": ["~/@research", "~/@dev/zotio"] }
      ] }
    },
    {
      "name": "a seed alone carries the mark",
      "start": null,
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["~/@dev"] }] }],
      "expect": { "version": 1, "owner": "tools", "domains": [
        { "name": "dev", "paths": ["~/@dev"], "from": "seed" }
      ] }
    },
    {
      "name": "a domain that a person named keeps its name; the import adds what it lacks",
      "start": { "version": 1, "owner": "tools", "domains": [{ "name": "code", "paths": ["~/@dev"] }] },
      "steps": [{ "source": "import", "entries": [{ "name": "dev", "paths": ["~/@dev", "~/extra"], "limits": ["x"] }] }],
      "expect": { "version": 1, "owner": "tools", "domains": [
        { "name": "code", "paths": ["~/@dev", "~/extra"], "limits": ["x"] }
      ] }
    },
    {
      "name": "a key that is there is not changed; a missing key is added",
      "start": { "version": 1, "owner": "tools", "domains": [{ "name": "dev", "paths": ["~/@dev"], "grants": ["a"] }] },
      "steps": [{ "source": "import", "entries": [{ "name": "dev", "paths": ["~/@dev"], "grants": ["b"], "remove": ["skill:x"] }] }],
      "expect": { "version": 1, "owner": "tools", "domains": [
        { "name": "dev", "paths": ["~/@dev"], "grants": ["a"], "remove": ["skill:x"] }
      ] }
    },
    {
      "name": "a new first path whose name is taken gets a number",
      "start": { "version": 1, "owner": "tools", "domains": [{ "name": "dev", "paths": ["~/code"] }] },
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["~/@dev"] }] }],
      "expect": { "version": 1, "owner": "tools", "domains": [
        { "name": "dev", "paths": ["~/code"] },
        { "name": "dev-2", "paths": ["~/@dev"], "from": "seed" }
      ] }
    },
    {
      "name": "the number goes up until the name is free",
      "start": { "version": 1, "owner": "tools", "domains": [{ "name": "dev", "paths": ["~/code"] }, { "name": "dev-2", "paths": ["~/x"] }] },
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["~/@dev"] }] }],
      "expect": { "version": 1, "owner": "tools", "domains": [
        { "name": "dev", "paths": ["~/code"] },
        { "name": "dev-2", "paths": ["~/x"] },
        { "name": "dev-3", "paths": ["~/@dev"], "from": "seed" }
      ] }
    },
    {
      "name": "an import cannot give a name that another domain has; the mark still goes",
      "start": { "version": 1, "owner": "tools", "domains": [
        { "name": "dev", "paths": ["~/code"] },
        { "name": "dev-2", "paths": ["~/@dev"], "from": "seed" }
      ] },
      "steps": [{ "source": "import", "entries": [{ "name": "dev", "paths": ["~/@dev"] }] }],
      "expect": { "version": 1, "owner": "tools", "domains": [
        { "name": "dev", "paths": ["~/code"] },
        { "name": "dev-2", "paths": ["~/@dev"] }
      ] }
    },
    {
      "name": "first paths are compared after normalization",
      "start": { "version": 1, "owner": "tools", "domains": [{ "name": "dev", "paths": ["~/@dev/"] }] },
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["/Users/u/@dev"] }] }],
      "expect": { "version": 1, "owner": "tools", "domains": [{ "name": "dev", "paths": ["~/@dev/"] }] }
    },
    {
      "name": "keys the seeder does not know are kept",
      "start": { "version": 1, "owner": "tools", "domains": [{ "name": "pim", "paths": ["~/@pim"], "x-note": 1 }], "neutral": ["/usr"], "editors": { "other-tool": { "k": true } } },
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["~/@dev"] }] }],
      "expect": { "version": 1, "owner": "tools", "domains": [
        { "name": "pim", "paths": ["~/@pim"], "x-note": 1 },
        { "name": "dev", "paths": ["~/@dev"], "from": "seed" }
      ], "neutral": ["/usr"], "editors": { "other-tool": { "k": true } } }
    },
    {
      "name": "owner hand: a program does not write",
      "start": { "version": 1, "owner": "hand", "domains": [{ "name": "pim", "paths": ["~/@pim"] }] },
      "steps": [{ "source": "seed", "entries": [{ "name": "dev", "paths": ["~/@dev"] }] }],
      "refused": true,
      "expect": { "version": 1, "owner": "hand", "domains": [{ "name": "pim", "paths": ["~/@pim"] }] }
    }
  ]
}
]==],
}
