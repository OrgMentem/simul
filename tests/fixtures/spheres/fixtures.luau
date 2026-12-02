-- Written by wrap.sh from the JSON files beside it; do not edit.
return {
	["spheres-file"] = [==[
{
  "about": "Read the v2 spheres file. A file with errors in individual entries still supplies valid entries.",
  "cases": [
    {
      "name": "No file",
      "home": "/home/user",
      "file": null,
      "expect": {
        "state": "missing",
        "parsed": null,
        "problems": []
      }
    },
    {
      "name": "The file exists but cannot be read",
      "home": "/home/user",
      "file": null,
      "read_error": "unreadable",
      "expect": {
        "state": "unavailable",
        "parsed": null,
        "problems": [
          {
            "code": "unreadable",
            "at": ""
          }
        ]
      }
    },
    {
      "name": "The text is not JSON",
      "home": "/home/user",
      "file": "{ not json",
      "expect": {
        "state": "unavailable",
        "parsed": null,
        "problems": [
          {
            "code": "invalid_file",
            "at": ""
          }
        ]
      }
    },
    {
      "name": "JSON null is not an object",
      "home": "/home/user",
      "file": "null",
      "expect": {
        "state": "unavailable",
        "parsed": null,
        "problems": [
          {
            "code": "invalid_file",
            "at": ""
          }
        ]
      }
    },
    {
      "name": "A JSON array is not an object",
      "home": "/home/user",
      "file": [],
      "expect": {
        "state": "unavailable",
        "parsed": null,
        "problems": [
          {
            "code": "invalid_file",
            "at": ""
          }
        ]
      }
    },
    {
      "name": "Another version is unavailable",
      "home": "/home/user",
      "file": {
        "version": 1,
        "areas": []
      },
      "expect": {
        "state": "unavailable",
        "parsed": null,
        "problems": [
          {
            "code": "wrong_version",
            "at": "/version"
          }
        ]
      }
    },
    {
      "name": "The version must be numeric",
      "home": "/home/user",
      "file": {
        "version": "2",
        "spheres": []
      },
      "expect": {
        "state": "unavailable",
        "parsed": null,
        "problems": [
          {
            "code": "wrong_version",
            "at": "/version"
          }
        ]
      }
    },
    {
      "name": "A missing version is unavailable",
      "home": "/home/user",
      "file": {
        "spheres": []
      },
      "expect": {
        "state": "unavailable",
        "parsed": null,
        "problems": [
          {
            "code": "wrong_version",
            "at": "/version"
          }
        ]
      }
    },
    {
      "name": "The spheres key must hold an array",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": {
          "source": {}
        }
      },
      "expect": {
        "state": "unavailable",
        "parsed": null,
        "problems": [
          {
            "code": "invalid_file",
            "at": "/spheres"
          }
        ]
      }
    },
    {
      "name": "An old key does not replace spheres",
      "home": "/home/user",
      "file": {
        "version": 2,
        "areas": []
      },
      "expect": {
        "state": "unavailable",
        "parsed": null,
        "problems": [
          {
            "code": "invalid_file",
            "at": "/spheres"
          }
        ]
      }
    },
    {
      "name": "An empty array is valid and no owner means hand",
      "home": "/home/user",
      "file": "{\"version\":2,\"spheres\":[]}",
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "hand",
          "spheres": [],
          "placements": {},
          "lists": {}
        },
        "problems": []
      }
    },
    {
      "name": "An unknown owner means hand",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [],
        "owner": "everyone"
      },
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "hand",
          "spheres": [],
          "placements": {},
          "lists": {}
        },
        "problems": []
      }
    },
    {
      "name": "Names start with ASCII letters or digits and contain one to 32 characters",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "Source"
          },
          {
            "name": "has space"
          },
          {
            "name": ""
          },
          {
            "name": "-start"
          },
          {
            "name": "_start"
          },
          {
            "name": "abcdefghijklmnopqrstuvwxyz0123456"
          },
          {},
          {
            "name": "a"
          },
          {
            "name": "0_a-b"
          },
          {
            "name": "abcdefghijklmnopqrstuvwxyz012345"
          },
          {
            "name": "réseau"
          },
          7
        ]
      },
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "hand",
          "spheres": [
            {
              "name": "a",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            },
            {
              "name": "0_a-b",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            },
            {
              "name": "abcdefghijklmnopqrstuvwxyz012345",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            }
          ],
          "placements": {},
          "lists": {}
        },
        "problems": [
          {
            "code": "invalid_sphere_name",
            "at": "/spheres/0/name"
          },
          {
            "code": "invalid_sphere_name",
            "at": "/spheres/1/name"
          },
          {
            "code": "invalid_sphere_name",
            "at": "/spheres/2/name"
          },
          {
            "code": "invalid_sphere_name",
            "at": "/spheres/3/name"
          },
          {
            "code": "invalid_sphere_name",
            "at": "/spheres/4/name"
          },
          {
            "code": "invalid_sphere_name",
            "at": "/spheres/5/name"
          },
          {
            "code": "invalid_sphere_name",
            "at": "/spheres/6/name"
          },
          {
            "code": "invalid_sphere_name",
            "at": "/spheres/10/name"
          },
          {
            "code": "invalid_sphere_name",
            "at": "/spheres/11/name"
          }
        ]
      }
    },
    {
      "name": "The first occurrence of a sphere name wins",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source"
          },
          {
            "name": "source",
            "projects_folder": "~/code"
          },
          {
            "name": "papers"
          }
        ],
        "owner": "tools"
      },
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "tools",
          "spheres": [
            {
              "name": "source",
              "projects_folder": "/home/user/source",
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            },
            {
              "name": "papers",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            }
          ],
          "placements": {},
          "lists": {}
        },
        "problems": [
          {
            "code": "duplicate_sphere_name",
            "at": "/spheres/1/name"
          }
        ]
      }
    },
    {
      "name": "Invalid paths do not remove a sphere",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "relative/path",
            "bundles": ["~/kits/review", "relative/kit", 7],
            "auto_adds": [
              {
                "kind": "folder",
                "value": "relative/path"
              }
            ]
          },
          {
            "name": "papers",
            "projects_folder": null
          }
        ]
      },
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "hand",
          "spheres": [
            {
              "name": "source",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": ["/home/user/kits/review"],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            },
            {
              "name": "papers",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            }
          ],
          "placements": {},
          "lists": {}
        },
        "problems": [
          {
            "code": "invalid_projects_folder",
            "at": "/spheres/0/projects_folder"
          },
          {
            "code": "invalid_bundle",
            "at": "/spheres/0/bundles/1"
          },
          {
            "code": "invalid_bundle",
            "at": "/spheres/0/bundles/2"
          },
          {
            "code": "invalid_auto_add",
            "at": "/spheres/0/auto_adds/0"
          }
        ]
      }
    },
    {
      "name": "Auto-adds keep valid entries in their original order",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source//editor/./..//",
            "auto_adds": [
              {
                "kind": "folder",
                "value": "/srv/clients/shared/"
              },
              {
                "kind": "remote",
                "value": "github.com/acme/*"
              },
              {
                "kind": "marker",
                "value": "docs/mkdocs.yml"
              },
              {
                "kind": "marker",
                "value": "kata:tools"
              },
              {
                "kind": "tag",
                "value": "tools"
              },
              {
                "kind": "remote",
                "value": "https://github.com/acme/editor"
              },
              {
                "kind": "marker",
                "value": "/docs/mkdocs.yml"
              },
              {
                "kind": "marker",
                "value": "../mkdocs.yml"
              },
              {
                "kind": "marker",
                "value": "kata:"
              },
              {
                "kind": "folder",
                "value": 7
              },
              false
            ]
          }
        ]
      },
      "note": "spec ambiguity: marker paths stay inside the project root; a parent segment that escapes it is invalid.",
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "hand",
          "spheres": [
            {
              "name": "source",
              "projects_folder": "/home/user/source",
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "/srv/clients/shared"
                },
                {
                  "kind": "remote",
                  "value": "github.com/acme/*"
                },
                {
                  "kind": "marker",
                  "value": "docs/mkdocs.yml"
                },
                {
                  "kind": "marker",
                  "value": "kata:tools"
                }
              ],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            }
          ],
          "placements": {},
          "lists": {}
        },
        "problems": [
          {
            "code": "invalid_auto_add",
            "at": "/spheres/0/auto_adds/4"
          },
          {
            "code": "invalid_auto_add",
            "at": "/spheres/0/auto_adds/5"
          },
          {
            "code": "invalid_auto_add",
            "at": "/spheres/0/auto_adds/6"
          },
          {
            "code": "invalid_auto_add",
            "at": "/spheres/0/auto_adds/7"
          },
          {
            "code": "invalid_auto_add",
            "at": "/spheres/0/auto_adds/8"
          },
          {
            "code": "invalid_auto_add",
            "at": "/spheres/0/auto_adds/9"
          },
          {
            "code": "invalid_auto_add",
            "at": "/spheres/0/auto_adds/10"
          }
        ]
      }
    },
    {
      "name": "Modes are exact and unique, and provenance only has two values",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "modes": ["Work", "Work", "work", " Work", "", 7],
            "from": "seed"
          },
          {
            "name": "papers",
            "modes": "Work",
            "from": "pattern"
          },
          {
            "name": "clients",
            "from": "other"
          }
        ]
      },
      "note": "spec ambiguity: malformed modes and provenance use v1 defaults without a problem.",
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "hand",
          "spheres": [
            {
              "name": "source",
              "projects_folder": null,
              "auto_adds": [],
              "modes": ["Work", "work", " Work"],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": "seed"
            },
            {
              "name": "papers",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": "pattern"
            },
            {
              "name": "clients",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            }
          ],
          "placements": {},
          "lists": {}
        },
        "problems": []
      }
    },
    {
      "name": "List names, kinds and restrictions have boundaries",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [],
        "lists": {
          "": {
            "items": []
          },
          "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa": {
            "items": []
          },
          "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa": {
            "items": []
          },
          "frontier": {
            "restricted": true,
            "items": ["model:*/frontier-*", "provider:example", "tool:read", "mcp:notes", "skill:review-*", "agent:editor", "extension:runner", "other:read", "model:", "tool", 7]
          },
          "ordinary": {
            "items": ["tool:write"]
          },
          "empty": {
            "restricted": false,
            "items": []
          }
        }
      },
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "hand",
          "spheres": [],
          "placements": {},
          "lists": {
            "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa": {
              "restricted": false,
              "items": []
            },
            "frontier": {
              "restricted": true,
              "items": ["model:*/frontier-*", "provider:example", "tool:read", "mcp:notes", "skill:review-*", "agent:editor", "extension:runner"]
            },
            "ordinary": {
              "restricted": false,
              "items": ["tool:write"]
            },
            "empty": {
              "restricted": false,
              "items": []
            }
          }
        },
        "problems": [
          {
            "code": "invalid_list_name",
            "at": "/lists/"
          },
          {
            "code": "invalid_list_name",
            "at": "/lists/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
          },
          {
            "code": "invalid_list_item",
            "at": "/lists/frontier/items/7"
          },
          {
            "code": "invalid_list_item",
            "at": "/lists/frontier/items/8"
          },
          {
            "code": "invalid_list_item",
            "at": "/lists/frontier/items/9"
          },
          {
            "code": "invalid_list_item",
            "at": "/lists/frontier/items/10"
          }
        ]
      }
    },
    {
      "name": "Unknown references do not enter the parsed file",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "also_use": ["papers", "missing"],
            "allow": ["frontier", "missing", "ordinary"],
            "deny": ["ordinary", "frontier", "missing"]
          },
          {
            "name": "papers"
          }
        ],
        "placements": {
          "~/source/editor": "papers",
          "~/source/runner": null,
          "~/source/missing": "missing",
          "relative/path": "papers"
        },
        "lists": {
          "frontier": {
            "restricted": true,
            "items": []
          },
          "ordinary": {
            "items": []
          }
        }
      },
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "hand",
          "spheres": [
            {
              "name": "source",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": ["papers"],
              "bundles": [],
              "allow": ["frontier"],
              "deny": ["ordinary", "frontier"],
              "settings": {},
              "from": null
            },
            {
              "name": "papers",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            }
          ],
          "placements": {
            "/home/user/source/editor": "papers",
            "/home/user/source/runner": null
          },
          "lists": {
            "frontier": {
              "restricted": true,
              "items": []
            },
            "ordinary": {
              "restricted": false,
              "items": []
            }
          }
        },
        "problems": [
          {
            "code": "unknown_sphere",
            "at": "/spheres/0/also_use/1"
          },
          {
            "code": "unknown_list",
            "at": "/spheres/0/allow/1"
          },
          {
            "code": "allow_open_list",
            "at": "/spheres/0/allow/2"
          },
          {
            "code": "unknown_list",
            "at": "/spheres/0/deny/2"
          },
          {
            "code": "unknown_sphere",
            "at": "/placements/~0~1source~1missing"
          },
          {
            "code": "invalid_placement_path",
            "at": "/placements/relative~1path"
          }
        ]
      }
    },
    {
      "name": "An editor changes its own key and keeps all other data",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "from": "seed",
            "x-note": "keep"
          }
        ],
        "owner": "tools",
        "editors": {
          "simul": {
            "seeded": true
          },
          "runner": {
            "note": "keep"
          }
        },
        "x-extra": [
          1,
          {
            "keep": true
          }
        ]
      },
      "editor_patch": {
        "id": "simul",
        "values": {
          "mode": "pattern"
        }
      },
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "tools",
          "spheres": [
            {
              "name": "source",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": "seed"
            }
          ],
          "placements": {},
          "lists": {}
        },
        "problems": [],
        "write": {
          "result": "written",
          "file": {
            "version": 2,
            "spheres": [
              {
                "name": "source",
                "from": "seed",
                "x-note": "keep"
              }
            ],
            "owner": "tools",
            "editors": {
              "simul": {
                "seeded": true,
                "mode": "pattern"
              },
              "runner": {
                "note": "keep"
              }
            },
            "x-extra": [
              1,
              {
                "keep": true
              }
            ]
          }
        }
      }
    },
    {
      "name": "A program cannot patch an editor key in a hand file",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "papers"
          }
        ],
        "owner": "hand"
      },
      "editor_patch": {
        "id": "simul",
        "values": {
          "seeded": true
        }
      },
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "hand",
          "spheres": [
            {
              "name": "papers",
              "projects_folder": null,
              "auto_adds": [],
              "modes": [],
              "also_use": [],
              "bundles": [],
              "allow": [],
              "deny": [],
              "settings": {},
              "from": null
            }
          ],
          "placements": {},
          "lists": {}
        },
        "problems": [],
        "write": {
          "result": "owner_hand",
          "file": {
            "version": 2,
            "spheres": [
              {
                "name": "papers"
              }
            ],
            "owner": "hand"
          }
        }
      }
    },
    {
      "name": "The editor creates a tools file when no file exists",
      "home": "/home/user",
      "file": null,
      "editor_patch": {
        "id": "simul",
        "values": {
          "seeded": true
        }
      },
      "expect": {
        "state": "missing",
        "parsed": null,
        "problems": [],
        "write": {
          "result": "written",
          "file": {
            "version": 2,
            "spheres": [],
            "owner": "tools",
            "editors": {
              "simul": {
                "seeded": true
              }
            }
          }
        }
      }
    },
    {
      "name": "An asterisk is invalid for each exact-only kind",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [],
        "lists": {
          "data": {
            "restricted": true,
            "items": ["mcp:notes*", "agent:editor*", "extension:runner*", "mcp:notes", "agent:editor", "extension:runner"]
          }
        }
      },
      "expect": {
        "state": "read",
        "parsed": {
          "owner": "hand",
          "spheres": [],
          "placements": {},
          "lists": {
            "data": {
              "restricted": true,
              "items": ["mcp:notes", "agent:editor", "extension:runner"]
            }
          }
        },
        "problems": [
          {
            "code": "exact_item_wildcard",
            "at": "/lists/data/items/0"
          },
          {
            "code": "exact_item_wildcard",
            "at": "/lists/data/items/1"
          },
          {
            "code": "exact_item_wildcard",
            "at": "/lists/data/items/2"
          }
        ]
      }
    }
  ]
}
]==],
	["membership"] = [==[
{
  "about": "Find the holding spheres and the display sphere from path, Git and marker facts.",
  "cases": [
    {
      "name": "Folders and anchors",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source/"
          },
          {
            "name": "runner",
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/source/runner//"
              }
            ],
            "projects_folder": "~/papers"
          },
          {
            "name": "clients",
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/source/runner"
              },
              {
                "kind": "folder",
                "value": "~/clients/shared"
              }
            ]
          },
          {
            "name": "editor",
            "projects_folder": "relative/path"
          },
          {
            "name": "archive",
            "projects_folder": "~/archive",
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/source/runner/deep"
              }
            ]
          }
        ]
      },
      "queries": [
        {
          "name": "The folder itself matches",
          "project": {
            "folder": "~/source",
            "anchors": ["~/source"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": "source"
          }
        },
        {
          "name": "A descendant matches",
          "project": {
            "folder": "~/source/editor/src",
            "anchors": ["~/source/editor/src"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor/src"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": "source"
          }
        },
        {
          "name": "A prefix without a separator does not match",
          "project": {
            "folder": "~/sourcebase/editor",
            "anchors": ["~/sourcebase/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/sourcebase/editor"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        },
        {
          "name": "Normalize anchors before the folder comparison",
          "project": {
            "folder": "~/source//editor/./src/../",
            "anchors": ["~/source//editor/./src/../"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source//editor/./src/../"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": "source"
          }
        },
        {
          "name": "The deepest matching folder wins, then file order",
          "project": {
            "folder": "~/source/runner/x",
            "anchors": ["~/source/runner/x"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner/x"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "runner",
                "rank": 3
              },
              {
                "sphere": "clients",
                "rank": 3
              },
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": "runner"
          }
        },
        {
          "name": "The deepest auto-add can beat earlier spheres",
          "project": {
            "folder": "~/source/runner/deep/x",
            "anchors": ["~/source/runner/deep/x"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner/deep/x"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "archive",
                "rank": 3
              },
              {
                "sphere": "runner",
                "rank": 3
              },
              {
                "sphere": "clients",
                "rank": 3
              },
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": "archive"
          }
        },
        {
          "name": "A projects folder is also a folder match",
          "project": {
            "folder": "~/papers/notes",
            "anchors": ["~/papers/notes"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/papers/notes"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "runner",
                "rank": 3
              }
            ],
            "display": "runner"
          }
        },
        {
          "name": "The home anchor can use bare tilde",
          "project": {
            "folder": "/home/user",
            "anchors": ["~"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/home/user"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        },
        {
          "name": "An invalid sphere path does not match",
          "project": {
            "folder": "~/relative/path",
            "anchors": ["~/relative/path"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/relative/path"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        },
        {
          "name": "An invalid anchor does not match",
          "project": {
            "folder": "relative/path",
            "anchors": ["relative/path"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["relative/path"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        },
        {
          "name": "The real path can be different from the incoming path",
          "project": {
            "folder": "/tmp/link",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/link"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": "source"
          }
        },
        {
          "name": "A Git subfolder still supplies its independent project root key",
          "project": {
            "folder": "~/clients/shared/runner/src",
            "anchors": ["~/clients/shared/runner/src"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/clients/shared/runner"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "clients",
                "rank": 3
              }
            ],
            "display": "clients"
          }
        },
        {
          "name": "A linked worktree can match its primary checkout",
          "project": {
            "folder": "/tmp/wt/runner/src",
            "anchors": ["/tmp/wt/runner/src", "~/source/runner/src"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/wt/runner", "~/source/runner"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "runner",
                "rank": 3
              },
              {
                "sphere": "clients",
                "rank": 3
              },
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": "runner"
          }
        },
        {
          "name": "The worktree does not match without the primary checkout anchor",
          "project": {
            "folder": "/tmp/wt/runner/src",
            "anchors": ["/tmp/wt/runner/src"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/wt/runner"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        }
      ]
    },
    {
      "name": "Remote normal form and globs",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "editor",
            "auto_adds": [
              {
                "kind": "remote",
                "value": "GITHUB.COM/acme/Editor"
              }
            ]
          },
          {
            "name": "acme",
            "auto_adds": [
              {
                "kind": "remote",
                "value": "github.com/acme/*"
              }
            ]
          },
          {
            "name": "runner",
            "auto_adds": [
              {
                "kind": "remote",
                "value": "github.com/*/runner"
              }
            ]
          },
          {
            "name": "plain",
            "auto_adds": [
              {
                "kind": "remote",
                "value": "github.com/acme/*editor*"
              }
            ]
          }
        ]
      },
      "queries": [
        {
          "name": "SCP URL loses its user and .git suffix",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": ["git@github.com:acme/Editor.git"],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "editor",
                "rank": 2
              },
              {
                "sphere": "acme",
                "rank": 2
              }
            ],
            "display": "editor"
          }
        },
        {
          "name": "SSH URL loses its user, port, trailing slash and suffix",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": ["ssh://git@GitHub.COM:2222/acme/Editor.git/"],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "editor",
                "rank": 2
              },
              {
                "sphere": "acme",
                "rank": 2
              }
            ],
            "display": "editor"
          }
        },
        {
          "name": "HTTPS URL loses its scheme and port and folds the host",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": ["https://GitHub.COM:443/acme/Editor.git"],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "editor",
                "rank": 2
              },
              {
                "sphere": "acme",
                "rank": 2
              }
            ],
            "display": "editor"
          }
        },
        {
          "name": "User and password in a URL do not become part of the match",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": ["https://bot:example@github.com/acme/Editor/"],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "editor",
                "rank": 2
              },
              {
                "sphere": "acme",
                "rank": 2
              }
            ],
            "display": "editor"
          }
        },
        {
          "name": "The path compares with case, including glob literals",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": ["https://github.com/acme/editor"],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "acme",
                "rank": 2
              },
              {
                "sphere": "plain",
                "rank": 2
              }
            ],
            "display": "acme"
          }
        },
        {
          "name": "A star matches zero or many characters, including separators",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": ["https://github.com/acme/editor", "https://github.com/acme/team/deep/runner.git"],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "acme",
                "rank": 2
              },
              {
                "sphere": "runner",
                "rank": 2
              },
              {
                "sphere": "plain",
                "rank": 2
              }
            ],
            "display": "acme"
          }
        },
        {
          "name": "The match checks all URLs and keeps a sphere once",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": ["https://other.example/acme/editor", "git@github.com:acme/Editor.git", "https://github.com/acme/Editor.git", "https://github.com/acme/runner.git"],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "editor",
                "rank": 2
              },
              {
                "sphere": "acme",
                "rank": 2
              },
              {
                "sphere": "runner",
                "rank": 2
              }
            ],
            "display": "editor"
          }
        },
        {
          "name": "A different host and path case do not match",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": ["https://git.example/acme/Editor", "https://github.com/Acme/Editor"],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        }
      ]
    },
    {
      "name": "Markers and rank",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "docs",
            "auto_adds": [
              {
                "kind": "marker",
                "value": "docs/mkdocs.yml"
              }
            ]
          },
          {
            "name": "notes",
            "auto_adds": [
              {
                "kind": "marker",
                "value": ".obsidian"
              }
            ]
          },
          {
            "name": "kata",
            "auto_adds": [
              {
                "kind": "marker",
                "value": "kata:tools"
              }
            ]
          },
          {
            "name": "remote",
            "auto_adds": [
              {
                "kind": "remote",
                "value": "github.com/acme/*"
              }
            ]
          },
          {
            "name": "source",
            "projects_folder": "~/source"
          },
          {
            "name": "multi",
            "auto_adds": [
              {
                "kind": "marker",
                "value": ".obsidian"
              },
              {
                "kind": "remote",
                "value": "github.com/acme/*"
              },
              {
                "kind": "folder",
                "value": "~/source/editor"
              }
            ]
          }
        ]
      },
      "queries": [
        {
          "name": "A nested marker is relative to the Git root",
          "project": {
            "folder": "/tmp/editor/src",
            "anchors": ["/tmp/editor/src"],
            "remotes": [],
            "root_entries": ["docs", "docs/mkdocs.yml"],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "docs",
                "rank": 1
              }
            ],
            "display": "docs"
          }
        },
        {
          "name": "A directory name alone and a similar marker do not match",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": [],
            "root_entries": ["docs", ".obsidian-old", "src/docs/mkdocs.yml", "docs/MkDocs.yml"],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        },
        {
          "name": "The .kata.toml project name matches independently of the folder name",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": [],
            "root_entries": [".kata.toml"],
            "kata_project": "tools",
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "kata",
                "rank": 1
              }
            ],
            "display": "kata"
          }
        },
        {
          "name": "The .kata.toml project name compares exactly",
          "project": {
            "folder": "/tmp/tools",
            "anchors": ["/tmp/tools"],
            "remotes": [],
            "root_entries": [".kata.toml"],
            "kata_project": "Tools",
            "project_keys": ["/tmp/tools"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        },
        {
          "name": "A .kata.toml without a project name does not match",
          "project": {
            "folder": "/tmp/tools",
            "anchors": ["/tmp/tools"],
            "remotes": [],
            "root_entries": [".kata.toml"],
            "kata_project": null,
            "project_keys": ["/tmp/tools"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        },
        {
          "name": "The first sphere wins a marker tie",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": [],
            "root_entries": [".obsidian", "docs/mkdocs.yml"],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "docs",
                "rank": 1
              },
              {
                "sphere": "notes",
                "rank": 1
              },
              {
                "sphere": "multi",
                "rank": 1
              }
            ],
            "display": "docs"
          }
        },
        {
          "name": "Remote beats marker, with file order on a remote tie",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": ["https://github.com/acme/editor"],
            "root_entries": [".obsidian", "docs/mkdocs.yml"],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "remote",
                "rank": 2
              },
              {
                "sphere": "multi",
                "rank": 2
              },
              {
                "sphere": "docs",
                "rank": 1
              },
              {
                "sphere": "notes",
                "rank": 1
              }
            ],
            "display": "remote"
          }
        },
        {
          "name": "Folder beats remote and each sphere keeps only its best match",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": ["https://github.com/acme/editor"],
            "root_entries": [".obsidian", "docs/mkdocs.yml", ".kata.toml"],
            "kata_project": "tools",
            "project_keys": ["~/source/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "multi",
                "rank": 3
              },
              {
                "sphere": "source",
                "rank": 3
              },
              {
                "sphere": "remote",
                "rank": 2
              },
              {
                "sphere": "docs",
                "rank": 1
              },
              {
                "sphere": "notes",
                "rank": 1
              },
              {
                "sphere": "kata",
                "rank": 1
              }
            ],
            "display": "multi"
          }
        }
      ]
    },
    {
      "name": "Placement and Other",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source"
          },
          {
            "name": "papers",
            "projects_folder": "~/papers"
          },
          {
            "name": "remote",
            "auto_adds": [
              {
                "kind": "remote",
                "value": "github.com/acme/*"
              }
            ]
          }
        ],
        "placements": {
          "~/source//editor/": "papers",
          "~/source/runner": null,
          "~/source/broken": "no-sphere",
          "~/papers/notes": "papers",
          "~/clients/project": "papers"
        }
      },
      "queries": [
        {
          "name": "A named placement wins over automatic matches",
          "project": {
            "folder": "/home/user/source/editor",
            "anchors": ["/home/user/source/editor"],
            "remotes": ["https://github.com/acme/editor"],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/home/user/source/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "papers",
                "rank": 4
              },
              {
                "sphere": "source",
                "rank": 3
              },
              {
                "sphere": "remote",
                "rank": 2
              }
            ],
            "display": "papers"
          }
        },
        {
          "name": "Null changes display to Other without erasing automatic matches",
          "project": {
            "folder": "~/source/runner",
            "anchors": ["~/source/runner"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": null
          }
        },
        {
          "name": "An unknown placement falls back to Auto",
          "project": {
            "folder": "~/source/broken",
            "anchors": ["~/source/broken"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/broken"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": "source"
          }
        },
        {
          "name": "A placement upgrades the rank of an automatic match without duplicating it",
          "project": {
            "folder": "~/papers/notes",
            "anchors": ["~/papers/notes"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/papers/notes"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "papers",
                "rank": 4
              }
            ],
            "display": "papers"
          }
        },
        {
          "name": "A placement can hold a project with no automatic match",
          "project": {
            "folder": "~/clients/project",
            "anchors": ["~/clients/project"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/clients/project"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "papers",
                "rank": 4
              }
            ],
            "display": "papers"
          }
        },
        {
          "name": "A folder inside the same checkout uses the root placement",
          "project": {
            "folder": "~/clients/project/src",
            "anchors": ["~/clients/project/src"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/clients/project"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "papers",
                "rank": 4
              }
            ],
            "display": "papers"
          }
        },
        {
          "name": "A linked worktree can use the primary checkout placement",
          "project": {
            "folder": "/tmp/wt/editor/src",
            "anchors": ["/tmp/wt/editor/src", "~/source/editor/src"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/wt/editor", "~/source/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "papers",
                "rank": 4
              },
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": "papers"
          }
        },
        {
          "name": "The project key does not follow a mere folder anchor",
          "project": {
            "folder": "/tmp/wt/editor/src",
            "anchors": ["/tmp/wt/editor/src", "~/source/editor/src"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/wt/editor"]
          },
          "expect": {
            "holding": [
              {
                "sphere": "source",
                "rank": 3
              }
            ],
            "display": "source"
          }
        },
        {
          "name": "A placement on an outer folder does not take an independent nested project",
          "project": {
            "folder": "~/clients/project/editor",
            "anchors": ["~/clients/project/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/clients/project/editor"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        },
        {
          "name": "No placement and no match means Other",
          "project": {
            "folder": "/tmp/runner",
            "anchors": ["/tmp/runner"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/runner"]
          },
          "expect": {
            "holding": [],
            "display": null
          }
        }
      ]
    }
  ]
}
]==],
	["policy"] = [==[
{
  "about": "Plan the session, decide items and narrow the policy on a touch without using the host file system.",
  "cases": [
    {
      "name": "Bundles, settings, allowances and denies follow the match order",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "bundles": ["~/kits/shared"],
            "allow": ["source-only"],
            "deny": ["source-deny", "shared-deny"],
            "settings": {
              "extensions": ["~/.agents/base"],
              "keybindings": {
                "run": "source",
                "save": "source"
              },
              "theme": "source"
            }
          },
          {
            "name": "runner",
            "projects_folder": "~/source/runner",
            "bundles": ["~/kits/runner", "~/kits/shared-link", "~/kits/missing"],
            "also_use": ["kit", "papers"],
            "allow": ["runner-only", "common"],
            "deny": ["runner-deny", "shared-deny"],
            "settings": {
              "extensions": ["~/.agents/extra", "~/.agents/base"],
              "keybindings": {
                "run": "runner"
              },
              "theme": "runner"
            }
          },
          {
            "name": "editor",
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/source/runner"
              }
            ],
            "bundles": ["~/kits/editor"],
            "allow": ["editor-only", "common"],
            "deny": ["editor-deny"],
            "settings": {
              "extensions": ["~/.agents/base", "~/.agents/editor"],
              "keybindings": {
                "save": "editor"
              },
              "theme": "editor"
            }
          },
          {
            "name": "remote",
            "auto_adds": [
              {
                "kind": "remote",
                "value": "github.com/acme/*"
              }
            ],
            "bundles": ["~/kits/remote"],
            "allow": ["remote-only"],
            "deny": ["remote-deny"]
          },
          {
            "name": "marker",
            "auto_adds": [
              {
                "kind": "marker",
                "value": ".obsidian"
              }
            ],
            "bundles": ["~/kits/marker"],
            "allow": ["marker-only"],
            "deny": ["marker-deny"]
          },
          {
            "name": "kit",
            "projects_folder": "~/kits",
            "bundles": ["~/kits/shared", "~/kits/kit-extra"],
            "also_use": ["chain", "runner"],
            "allow": ["kit-only"],
            "deny": ["kit-deny"],
            "settings": {
              "theme": "kit"
            }
          },
          {
            "name": "papers",
            "projects_folder": "~/papers",
            "bundles": ["~/kits/papers"],
            "deny": ["papers-deny"]
          },
          {
            "name": "chain",
            "bundles": ["~/kits/chain"],
            "deny": ["chain-deny"]
          }
        ],
        "lists": {
          "source-only": {
            "restricted": true,
            "items": ["tool:source"]
          },
          "runner-only": {
            "restricted": true,
            "items": ["tool:runner"]
          },
          "editor-only": {
            "restricted": true,
            "items": ["tool:editor"]
          },
          "remote-only": {
            "restricted": true,
            "items": ["tool:remote"]
          },
          "marker-only": {
            "restricted": true,
            "items": ["tool:marker"]
          },
          "kit-only": {
            "restricted": true,
            "items": ["tool:kit"]
          },
          "common": {
            "restricted": true,
            "items": ["tool:common"]
          },
          "source-deny": {
            "items": ["tool:source-write"]
          },
          "shared-deny": {
            "items": ["tool:shared-write"]
          },
          "runner-deny": {
            "items": ["tool:runner-write"]
          },
          "editor-deny": {
            "items": ["tool:editor-write"]
          },
          "remote-deny": {
            "items": ["tool:remote-write"]
          },
          "marker-deny": {
            "items": ["tool:marker-write"]
          },
          "kit-deny": {
            "items": ["tool:kit-write"]
          },
          "papers-deny": {
            "items": ["tool:papers-write"]
          },
          "chain-deny": {
            "items": ["tool:chain-write"]
          }
        }
      },
      "bundle_folders": ["/home/user/source/.agents", "/home/user/source/runner/.agents", "/home/user/kits/runner", "/home/user/kits/shared", "/home/user/kits/.agents", "/home/user/kits/kit-extra", "/home/user/kits/papers", "/home/user/kits/editor", "/home/user/kits/remote", "/home/user/kits/marker", "/home/user/kits/chain"],
      "setting_schema": {
        "extensions": "array",
        "keybindings": "record",
        "theme": "string"
      },
      "sessions": [
        {
          "name": "The deepest tie supplies both allows and the outer matches still deny",
          "project": {
            "folder": "~/source/runner/project",
            "anchors": ["~/source/runner/project"],
            "remotes": ["git@github.com:acme/runner.git"],
            "root_entries": [".obsidian"],
            "kata_project": null,
            "project_keys": ["~/source/runner/project"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "runner"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "runner-only"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "editor"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "editor-only"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "source"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "source-only"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "kit"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "kit-only"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "runner-write"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "runner-deny"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "source-write"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "source-deny"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "kit-write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "papers-write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "chain-write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/source/runner/.agents", "/home/user/kits/runner", "/home/user/kits/shared", "/home/user/kits/.agents", "/home/user/kits/kit-extra", "/home/user/kits/papers", "/home/user/kits/editor", "/home/user/source/.agents", "/home/user/kits/remote", "/home/user/kits/marker"],
            "settings": {
              "extensions": ["~/.agents/extra", "~/.agents/base", "~/.agents/editor"],
              "keybindings": {
                "run": "runner",
                "save": "editor"
              },
              "theme": "runner"
            },
            "allow": ["runner-only", "common", "editor-only"],
            "deny": ["runner-deny", "shared-deny", "editor-deny", "source-deny", "remote-deny", "marker-deny"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "bundle_not_folder",
                "at": "/spheres/1/bundles/2"
              }
            ]
          }
        },
        {
          "name": "The outer sphere supplies allows when no deeper sphere holds the project",
          "project": {
            "folder": "~/source/project",
            "anchors": ["~/source/project"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/project"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "source"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "source-only"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "runner"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "runner-only"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/source/.agents", "/home/user/kits/shared"],
            "settings": {
              "extensions": ["~/.agents/base"],
              "keybindings": {
                "run": "source",
                "save": "source"
              },
              "theme": "source"
            },
            "allow": ["source-only"],
            "deny": ["source-deny", "shared-deny"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        },
        {
          "name": "The remote outranks the marker",
          "project": {
            "folder": "/tmp/runner",
            "anchors": ["/tmp/runner"],
            "remotes": ["git@github.com:acme/runner.git"],
            "root_entries": [".obsidian"],
            "kata_project": null,
            "project_keys": ["/tmp/runner"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "marker"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "marker-only"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "remote"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "remote-only"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/kits/remote", "/home/user/kits/marker"],
            "settings": {},
            "allow": ["remote-only"],
            "deny": ["remote-deny", "marker-deny"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        },
        {
          "name": "A marker supplies allowances on its own",
          "project": {
            "folder": "/tmp/runner",
            "anchors": ["/tmp/runner"],
            "remotes": [],
            "root_entries": [".obsidian"],
            "kata_project": null,
            "project_keys": ["/tmp/runner"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "marker"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "marker-only"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/kits/marker"],
            "settings": {},
            "allow": ["marker-only"],
            "deny": ["marker-deny"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        },
        {
          "name": "Dropping a sphere does not drop its bundles if a holding sphere also uses it",
          "project": {
            "folder": "~/source/runner/project",
            "anchors": ["~/source/runner/project"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner/project"]
          },
          "SIMUL_SPHERES": "+kit -kit",
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "kit-write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/source/runner/.agents", "/home/user/kits/runner", "/home/user/kits/shared", "/home/user/kits/.agents", "/home/user/kits/kit-extra", "/home/user/kits/papers", "/home/user/kits/editor", "/home/user/source/.agents"],
            "settings": {
              "extensions": ["~/.agents/extra", "~/.agents/base", "~/.agents/editor"],
              "keybindings": {
                "run": "runner",
                "save": "editor"
              },
              "theme": "runner"
            },
            "allow": ["runner-only", "common", "editor-only"],
            "deny": ["runner-deny", "shared-deny", "editor-deny", "source-deny"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "bundle_not_folder",
                "at": "/spheres/1/bundles/2"
              }
            ]
          }
        }
      ],
      "bundle_aliases": {
        "/home/user/kits/shared-link": "/home/user/kits/shared"
      }
    },
    {
      "name": "Placements change the source of allows, but an automatic deny survives",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "bundles": ["~/kits/source"],
            "allow": ["source-read"],
            "deny": ["source-write"],
            "settings": {
              "theme": "source"
            }
          },
          {
            "name": "papers",
            "bundles": ["~/kits/papers"],
            "allow": ["papers-read"],
            "deny": ["papers-write"],
            "settings": {
              "theme": "papers"
            }
          }
        ],
        "placements": {
          "~/source/editor": "papers",
          "~/source/runner": null,
          "~/source/unknown": "unknown"
        },
        "lists": {
          "source-read": {
            "restricted": true,
            "items": ["tool:read-source"]
          },
          "papers-read": {
            "restricted": true,
            "items": ["tool:read-papers"]
          },
          "source-write": {
            "items": ["tool:write-source"]
          },
          "papers-write": {
            "items": ["tool:write-papers"]
          }
        }
      },
      "bundle_folders": ["/home/user/kits/source", "/home/user/kits/papers"],
      "setting_schema": {
        "theme": "string"
      },
      "sessions": [
        {
          "name": "A named placement adds its bundles and denies and has highest rank",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "read-source"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "source-read"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "read-papers"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "papers-read"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write-papers"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "papers-write"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write-source"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "source-write"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/kits/papers", "/home/user/kits/source"],
            "settings": {
              "theme": "papers"
            },
            "allow": ["papers-read"],
            "deny": ["papers-write", "source-write"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "unknown_sphere",
                "at": "/placements/~0~1source~1unknown"
              }
            ]
          }
        },
        {
          "name": "Other by hand keeps automatic denies only",
          "project": {
            "folder": "~/source/runner",
            "anchors": ["~/source/runner"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "read-source"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "source-read"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write-source"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "source-write"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write-papers"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": ["source-write"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "unknown_sphere",
                "at": "/placements/~0~1source~1unknown"
              }
            ]
          }
        },
        {
          "name": "The environment can add a provider of bundles and denies to Other",
          "project": {
            "folder": "~/source/runner",
            "anchors": ["~/source/runner"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner"]
          },
          "SIMUL_SPHERES": "+papers",
          "items": [],
          "expect": {
            "bundles": ["/home/user/kits/papers"],
            "settings": {
              "theme": "papers"
            },
            "allow": [],
            "deny": ["source-write", "papers-write"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "unknown_sphere",
                "at": "/placements/~0~1source~1unknown"
              }
            ]
          }
        },
        {
          "name": "An unknown placement uses the automatic match",
          "project": {
            "folder": "~/source/unknown",
            "anchors": ["~/source/unknown"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/unknown"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "read-source"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "source-read"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write-source"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "source-write"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/kits/source"],
            "settings": {
              "theme": "source"
            },
            "allow": ["source-read"],
            "deny": ["source-write"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "unknown_sphere",
                "at": "/placements/~0~1source~1unknown"
              }
            ]
          }
        },
        {
          "name": "Other by no match has no automatic denies",
          "project": {
            "folder": "/tmp/runner",
            "anchors": ["/tmp/runner"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/runner"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "read-source"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "source-read"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write-source"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": [],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "unknown_sphere",
                "at": "/placements/~0~1source~1unknown"
              }
            ]
          }
        },
        {
          "name": "Dropping a named placement retains its deny and does not promote another allow",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": "-papers",
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "write-papers"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "papers-write"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "read-source"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "source-read"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/kits/source"],
            "settings": {
              "theme": "source"
            },
            "allow": [],
            "deny": ["papers-write", "source-write"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "unknown_sphere",
                "at": "/placements/~0~1source~1unknown"
              }
            ]
          }
        },
        {
          "name": "None keeps the placement and automatic denies but removes their other effects",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": "none",
          "items": [],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": ["papers-write", "source-write"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "unknown_sphere",
                "at": "/placements/~0~1source~1unknown"
              }
            ]
          }
        },
        {
          "name": "Dropping an automatic match does not remove its Other-by-hand deny",
          "project": {
            "folder": "~/source/runner",
            "anchors": ["~/source/runner"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner"]
          },
          "SIMUL_SPHERES": "-source",
          "items": [],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": ["source-write"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "unknown_sphere",
                "at": "/placements/~0~1source~1unknown"
              }
            ]
          }
        },
        {
          "name": "An env-only addition cannot turn Other-by-hand automatic matches into allows",
          "project": {
            "folder": "~/source/runner",
            "anchors": ["~/source/runner"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner"]
          },
          "SIMUL_SPHERES": "none,+source",
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "read-source"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "source-read"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/kits/source"],
            "settings": {
              "theme": "source"
            },
            "allow": [],
            "deny": ["source-write"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "unknown_sphere",
                "at": "/placements/~0~1source~1unknown"
              }
            ]
          }
        }
      ]
    },
    {
      "name": "The environment only narrows allowances and processes tokens left to right",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "papers",
            "bundles": ["~/kits/papers"],
            "allow": ["papers-read"],
            "deny": ["papers-write"],
            "settings": {
              "theme": "papers"
            }
          },
          {
            "name": "source",
            "projects_folder": "~/source",
            "bundles": ["~/kits/source"],
            "allow": ["source-read"],
            "deny": ["source-write"],
            "settings": {
              "theme": "source"
            }
          },
          {
            "name": "runner",
            "projects_folder": "~/source/runner",
            "bundles": ["~/kits/runner"],
            "allow": ["runner-read"],
            "deny": ["runner-write"],
            "settings": {
              "theme": "runner"
            }
          },
          {
            "name": "clients",
            "bundles": ["~/kits/clients"],
            "deny": ["clients-write"],
            "settings": {
              "theme": "clients"
            }
          }
        ],
        "lists": {
          "papers-read": {
            "restricted": true,
            "items": ["tool:read-papers"]
          },
          "papers-write": {
            "items": ["tool:write-papers"]
          },
          "runner-read": {
            "restricted": true,
            "items": ["tool:read-runner"]
          },
          "runner-write": {
            "items": ["tool:write-runner"]
          },
          "source-read": {
            "restricted": true,
            "items": ["tool:read-source"]
          },
          "source-write": {
            "items": ["tool:write-source"]
          },
          "clients-read": {
            "restricted": true,
            "items": ["tool:read-clients"]
          },
          "clients-write": {
            "items": ["tool:write-clients"]
          }
        }
      },
      "bundle_folders": ["/home/user/kits/runner", "/home/user/kits/source", "/home/user/kits/papers", "/home/user/kits/clients"],
      "setting_schema": {
        "theme": "string"
      },
      "sessions": [
        {
          "name": "Adding a non-match gives no allow and comes after the natural matches",
          "project": {
            "folder": "~/source/runner/project",
            "anchors": ["~/source/runner/project"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner/project"]
          },
          "SIMUL_SPHERES": "+clients, +papers",
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "read-papers"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "papers-read"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write-papers"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "papers-write"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/kits/runner", "/home/user/kits/source", "/home/user/kits/papers", "/home/user/kits/clients"],
            "settings": {
              "theme": "runner"
            },
            "allow": ["runner-read"],
            "deny": ["runner-write", "source-write", "papers-write", "clients-write"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        },
        {
          "name": "Dropping the deepest match does not promote a broader allow",
          "project": {
            "folder": "~/source/runner/project",
            "anchors": ["~/source/runner/project"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner/project"]
          },
          "SIMUL_SPHERES": "-runner",
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "read-source"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "source-read"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write-runner"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "runner-write"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/kits/source"],
            "settings": {
              "theme": "source"
            },
            "allow": [],
            "deny": ["runner-write", "source-write"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        },
        {
          "name": "None removes bundles, settings and allows but keeps natural denies",
          "project": {
            "folder": "~/source/runner/project",
            "anchors": ["~/source/runner/project"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner/project"]
          },
          "SIMUL_SPHERES": "none",
          "items": [],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": ["runner-write", "source-write"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        },
        {
          "name": "Only a final addition gives denies",
          "project": {
            "folder": "~/source/runner/project",
            "anchors": ["~/source/runner/project"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner/project"]
          },
          "SIMUL_SPHERES": "+papers none +runner +papers -papers +clients",
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "read-runner"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "runner-read"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write-papers"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/kits/runner", "/home/user/kits/clients"],
            "settings": {
              "theme": "runner"
            },
            "allow": ["runner-read"],
            "deny": ["runner-write", "source-write", "clients-write"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        },
        {
          "name": "Empty tokens are inert and bad tokens are reported",
          "project": {
            "folder": "~/source/runner/project",
            "anchors": ["~/source/runner/project"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner/project"]
          },
          "SIMUL_SPHERES": " , runner, +unknown , + , -source +source",
          "items": [],
          "expect": {
            "bundles": ["/home/user/kits/runner", "/home/user/kits/source"],
            "settings": {
              "theme": "runner"
            },
            "allow": ["runner-read"],
            "deny": ["runner-write", "source-write"],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "invalid_env_token",
                "at": "/SIMUL_SPHERES/0"
              },
              {
                "code": "unknown_env_sphere",
                "at": "/SIMUL_SPHERES/1"
              },
              {
                "code": "invalid_env_token",
                "at": "/SIMUL_SPHERES/2"
              }
            ]
          }
        },
        {
          "name": "None also clears a prior env-only addition",
          "project": {
            "folder": "~/source/runner/project",
            "anchors": ["~/source/runner/project"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner/project"]
          },
          "SIMUL_SPHERES": "+papers none",
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "write-papers"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "note": "spec ambiguity: none clears prior additions as well as natural matches, as in the v1 left-to-right token parser.",
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": ["runner-write", "source-write"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        }
      ]
    },
    {
      "name": "Settings must be known, writable and of the right shape",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "settings": {
              "theme": 7,
              "extensions": "bundle",
              "keybindings": ["run"],
              "modelRoles": {
                "default": "example/model"
              },
              "search.url": "https://example.invalid",
              "unknown.setting": true
            }
          },
          {
            "name": "editor",
            "projects_folder": "~/source/editor",
            "settings": {
              "theme": "day"
            }
          }
        ]
      },
      "bundle_folders": [],
      "setting_schema": {
        "theme": "string",
        "extensions": "array",
        "keybindings": "record"
      },
      "sessions": [
        {
          "name": "Invalid settings do not affect valid settings or a deny",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [],
          "expect": {
            "bundles": [],
            "settings": {
              "theme": "day"
            },
            "allow": [],
            "deny": [],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "invalid_setting",
                "at": "/spheres/0/settings/theme"
              },
              {
                "code": "invalid_setting",
                "at": "/spheres/0/settings/extensions"
              },
              {
                "code": "invalid_setting",
                "at": "/spheres/0/settings/keybindings"
              },
              {
                "code": "reserved_setting",
                "at": "/spheres/0/settings/modelRoles"
              },
              {
                "code": "reserved_setting",
                "at": "/spheres/0/settings/search.url"
              },
              {
                "code": "unknown_setting",
                "at": "/spheres/0/settings/unknown.setting"
              }
            ]
          }
        }
      ]
    },
    {
      "name": "Each item kind uses its matching rule and a deny wins",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["research-access"],
            "deny": ["client-data", "code-access"]
          }
        ],
        "lists": {
          "research-access": {
            "restricted": true,
            "items": ["model:ExAmPlE/Editor-*:high", "skill:edit-[ab]?", "agent:editor", "extension:runner"]
          },
          "routed-access": {
            "restricted": true,
            "items": ["model:example/runner@fast:low"]
          },
          "team-access": {
            "restricted": true,
            "items": ["tool:client_*", "mcp:notes"]
          },
          "code-access": {
            "restricted": true,
            "items": ["tool:client_build"]
          },
          "client-data": {
            "items": ["provider:studio", "model:example/editor-private", "skill:edit-b?", "mcp:publish", "agent:runner", "extension:upload", "tool:read_secret"]
          },
          "public": {
            "items": ["tool:read"]
          }
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "Allowed lists open their items, but any matching deny still closes them",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "model",
                "id": "example/editor-general:MEDIUM",
                "routed": "example/editor-general@fast:MEDIUM"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "research-access"
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "example/editor-general",
                "routed": "example/editor-general@fast"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "research-access"
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "example/editor-private",
                "routed": "example/editor-private"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "studio/editor",
                "routed": "studio/editor"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "example/runner",
                "routed": "example/runner@fast:MAX"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "routed-access"
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "example/runner",
                "routed": "example/runner@slow"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "example/viewer",
                "routed": "example/viewer"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "provider",
                "id": "studio"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            },
            {
              "item": {
                "kind": "provider",
                "id": "example"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "client_index"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "team-access"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "client_build"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "code-access"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "client_"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "team-access"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "Client_index"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "read_secret"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "read"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "mcp",
                "id": "notes"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "team-access"
              }
            },
            {
              "item": {
                "kind": "mcp",
                "id": "publish"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            },
            {
              "item": {
                "kind": "mcp",
                "id": "publisher"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "skill",
                "id": "edit-a1"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "research-access"
              }
            },
            {
              "item": {
                "kind": "skill",
                "id": "edit-b2"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            },
            {
              "item": {
                "kind": "skill",
                "id": "edit-a"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "skill",
                "id": "edit-c1"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "skill",
                "id": "edit-a12"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "agent",
                "id": "editor"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "research-access"
              }
            },
            {
              "item": {
                "kind": "agent",
                "id": "runner"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            },
            {
              "item": {
                "kind": "agent",
                "id": "Runner"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "agent",
                "id": "runner-next"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "extension",
                "id": "runner"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "research-access"
              }
            },
            {
              "item": {
                "kind": "extension",
                "id": "upload"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            },
            {
              "item": {
                "kind": "extension",
                "id": "upload-preview"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": ["research-access"],
            "deny": ["client-data", "code-access"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        },
        {
          "name": "An unreferenced restricted list closes its items even outside every sphere",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "model",
                "id": "example/editor-general",
                "routed": "example/editor-general"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "research-access"
              }
            },
            {
              "item": {
                "kind": "mcp",
                "id": "notes"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "team-access"
              }
            },
            {
              "item": {
                "kind": "agent",
                "id": "editor"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "research-access"
              }
            },
            {
              "item": {
                "kind": "extension",
                "id": "runner"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "research-access"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "read"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": [],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        }
      ]
    },
    {
      "name": "Any allowed list lifts restriction from another list unless a deny takes the item",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["allowed"]
          }
        ],
        "lists": {
          "restricted": {
            "restricted": true,
            "items": ["provider:example", "tool:edit*"]
          },
          "allowed": {
            "restricted": true,
            "items": ["model:example/editor", "tool:editor"]
          },
          "all-blocked": {
            "items": ["provider:studio-*"]
          }
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "Provider matches can restrict models and a model allowance can lift one",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "model",
                "id": "example/editor",
                "routed": "example/editor"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "allowed"
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "example/runner",
                "routed": "example/runner"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "restricted"
              }
            },
            {
              "item": {
                "kind": "provider",
                "id": "example"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "restricted"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "editor"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "allowed"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "edit"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "restricted"
              }
            },
            {
              "item": {
                "kind": "provider",
                "id": "studio-one"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "studio-one/editor",
                "routed": "studio-one/editor"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": ["allowed"],
            "deny": [],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        }
      ]
    },
    {
      "name": "A partial deny still applies its valid items and reports degraded state",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "deny": ["client-data", "missing-list"]
          }
        ],
        "lists": {
          "client-data": {
            "items": ["mcp:notes*", "agent:runner*", "extension:upload*", "tool:", "wrong:read", "mcp:notes", "tool:write"]
          }
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "Exact-only wildcards and invalid items do not apply",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "mcp",
                "id": "notes"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            },
            {
              "item": {
                "kind": "mcp",
                "id": "notes-next"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "agent",
                "id": "runner"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "agent",
                "id": "runner-next"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "extension",
                "id": "upload-next"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "read"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": ["client-data"],
            "state": "degraded",
            "reason": "deny_skipped",
            "problems": [
              {
                "code": "exact_item_wildcard",
                "at": "/lists/client-data/items/0"
              },
              {
                "code": "exact_item_wildcard",
                "at": "/lists/client-data/items/1"
              },
              {
                "code": "exact_item_wildcard",
                "at": "/lists/client-data/items/2"
              },
              {
                "code": "invalid_list_item",
                "at": "/lists/client-data/items/3"
              },
              {
                "code": "invalid_list_item",
                "at": "/lists/client-data/items/4"
              },
              {
                "code": "unknown_list",
                "at": "/spheres/0/deny/1"
              }
            ]
          }
        },
        {
          "name": "A defect in an unused open list cannot skip a deny for this session",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "note": "spec ambiguity: v1 reports defects even for unused definitions; this case only degrades a session when a defective list must restrict or deny it.",
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": [],
            "state": "applied",
            "reason": null,
            "problems": [
              {
                "code": "exact_item_wildcard",
                "at": "/lists/client-data/items/0"
              },
              {
                "code": "exact_item_wildcard",
                "at": "/lists/client-data/items/1"
              },
              {
                "code": "exact_item_wildcard",
                "at": "/lists/client-data/items/2"
              },
              {
                "code": "invalid_list_item",
                "at": "/lists/client-data/items/3"
              },
              {
                "code": "invalid_list_item",
                "at": "/lists/client-data/items/4"
              },
              {
                "code": "unknown_list",
                "at": "/spheres/0/deny/1"
              }
            ]
          }
        },
        {
          "name": "A skipped deny takes precedence over a rewrite warning",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [],
          "fault": "rewrite_failed",
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": ["client-data"],
            "state": "degraded",
            "reason": "deny_skipped",
            "problems": [
              {
                "code": "exact_item_wildcard",
                "at": "/lists/client-data/items/0"
              },
              {
                "code": "exact_item_wildcard",
                "at": "/lists/client-data/items/1"
              },
              {
                "code": "exact_item_wildcard",
                "at": "/lists/client-data/items/2"
              },
              {
                "code": "invalid_list_item",
                "at": "/lists/client-data/items/3"
              },
              {
                "code": "invalid_list_item",
                "at": "/lists/client-data/items/4"
              },
              {
                "code": "unknown_list",
                "at": "/spheres/0/deny/1"
              }
            ]
          }
        }
      ]
    },
    {
      "name": "No v2 or v1 file is configured",
      "home": "/home/user",
      "file": null,
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "A missing file is not an error",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": [],
            "state": "not_configured",
            "reason": null,
            "problems": []
          }
        }
      ]
    },
    {
      "name": "A file that cannot be read fails open",
      "home": "/home/user",
      "file": null,
      "bundle_folders": [],
      "setting_schema": {},
      "read_error": "unreadable",
      "sessions": [
        {
          "name": "The session starts without sphere rules",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "studio/editor",
                "routed": "studio/editor"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": [],
            "state": "unavailable",
            "reason": "unreadable",
            "problems": [
              {
                "code": "unreadable",
                "at": ""
              }
            ]
          }
        }
      ]
    },
    {
      "name": "An invalid file fails open",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": {}
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "The session starts without sphere rules",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "studio/editor",
                "routed": "studio/editor"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": [],
            "state": "unavailable",
            "reason": "invalid_file",
            "problems": [
              {
                "code": "invalid_file",
                "at": "/spheres"
              }
            ]
          }
        }
      ]
    },
    {
      "name": "An existing v2 path with a wrong version does not fall back to v1",
      "home": "/home/user",
      "file": {
        "version": 3,
        "spheres": []
      },
      "bundle_folders": [],
      "setting_schema": {},
      "legacy_file": {
        "version": 1,
        "areas": [
          {
            "name": "source",
            "paths": ["~/source"],
            "deny": ["routes"]
          }
        ],
        "deny": {
          "routes": {
            "disabledProviders": ["studio"]
          }
        }
      },
      "sessions": [
        {
          "name": "The session starts without sphere rules",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "studio/editor",
                "routed": "studio/editor"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": [],
            "state": "unavailable",
            "reason": "wrong_version",
            "problems": [
              {
                "code": "wrong_version",
                "at": "/version"
              }
            ]
          }
        }
      ]
    },
    {
      "name": "A plan failure and a rollback failure each report unavailable",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["research-access"],
            "deny": ["client-data", "code-access"]
          }
        ],
        "lists": {
          "research-access": {
            "restricted": true,
            "items": ["model:ExAmPlE/Editor-*:high", "skill:edit-[ab]?", "agent:editor", "extension:runner"]
          },
          "routed-access": {
            "restricted": true,
            "items": ["model:example/runner@fast:low"]
          },
          "team-access": {
            "restricted": true,
            "items": ["tool:client_*", "mcp:notes"]
          },
          "code-access": {
            "restricted": true,
            "items": ["tool:client_build"]
          },
          "client-data": {
            "items": ["provider:studio", "model:example/editor-private", "skill:edit-b?", "mcp:publish", "agent:runner", "extension:upload", "tool:read_secret"]
          },
          "public": {
            "items": ["tool:read"]
          }
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "The session starts without sphere rules",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "studio/editor",
                "routed": "studio/editor"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "fault": "plan_failed",
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": [],
            "state": "unavailable",
            "reason": "plan_failed",
            "problems": []
          }
        },
        {
          "name": "The session starts without sphere rules",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "studio/editor",
                "routed": "studio/editor"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "fault": "rollback_failed",
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": [],
            "state": "unavailable",
            "reason": "rollback_failed",
            "problems": []
          }
        }
      ]
    },
    {
      "name": "A role rewrite failure reports degraded",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["research-access"],
            "deny": ["client-data", "code-access"]
          }
        ],
        "lists": {
          "research-access": {
            "restricted": true,
            "items": ["model:ExAmPlE/Editor-*:high", "skill:edit-[ab]?", "agent:editor", "extension:runner"]
          },
          "routed-access": {
            "restricted": true,
            "items": ["model:example/runner@fast:low"]
          },
          "team-access": {
            "restricted": true,
            "items": ["tool:client_*", "mcp:notes"]
          },
          "code-access": {
            "restricted": true,
            "items": ["tool:client_build"]
          },
          "client-data": {
            "items": ["provider:studio", "model:example/editor-private", "skill:edit-b?", "mcp:publish", "agent:runner", "extension:upload", "tool:read_secret"]
          },
          "public": {
            "items": ["tool:read"]
          }
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "Role rewrite failure has its own reason",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "read_secret"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-data"
              }
            }
          ],
          "fault": "rewrite_failed",
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": ["research-access"],
            "deny": ["client-data", "code-access"],
            "state": "degraded",
            "reason": "rewrite_failed",
            "problems": []
          }
        }
      ]
    },
    {
      "name": "Touches narrow policy without changing startup attachments",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["a", "b"],
            "deny": ["home-block"],
            "bundles": ["~/clients/bundle"]
          },
          {
            "name": "client",
            "projects_folder": "~/clients",
            "allow": ["b", "c"],
            "deny": ["client-block"]
          },
          {
            "name": "papers",
            "projects_folder": "~/papers",
            "allow": ["a", "b", "c"],
            "deny": ["papers-block"]
          }
        ],
        "lists": {
          "a": {
            "restricted": true,
            "items": ["model:example/editor"]
          },
          "b": {
            "restricted": true,
            "items": ["model:example/runner"]
          },
          "c": {
            "restricted": true,
            "items": ["model:example/viewer"]
          },
          "home-block": {
            "items": ["tool:upload"]
          },
          "client-block": {
            "items": ["tool:write", "mcp:notes", "agent:editor", "extension:runner", "skill:publish-*", "model:example/review"]
          },
          "papers-block": {
            "items": ["tool:publish"]
          }
        }
      },
      "bundle_folders": ["/home/user/clients/bundle"],
      "setting_schema": {},
      "sessions": [
        {
          "name": "Path facts narrow only a qualifying touch",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "model",
                "id": "example/editor",
                "routed": "example/editor"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "a"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "mcp",
                "id": "notes"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            }
          ],
          "touches": [
            {
              "name": "A missing path inside another sphere does not count",
              "project": {
                "folder": "~/clients/missing",
                "anchors": ["~/clients/missing"],
                "remotes": [],
                "root_entries": [],
                "kata_project": null,
                "project_keys": ["~/clients/missing"]
              },
              "exists": false,
              "expect": {
                "allow": ["a", "b"],
                "deny": ["home-block"],
                "state": "applied",
                "reason": null
              }
            },
            {
              "name": "A path outside every sphere does not count",
              "project": {
                "folder": "/tmp/editor",
                "anchors": ["/tmp/editor"],
                "remotes": [],
                "root_entries": [],
                "kata_project": null,
                "project_keys": ["/tmp/editor"]
              },
              "exists": true,
              "expect": {
                "allow": ["a", "b"],
                "deny": ["home-block"],
                "state": "applied",
                "reason": null
              }
            },
            {
              "name": "A path inside an attached bundle does not count",
              "project": {
                "folder": "~/clients/bundle/README.md",
                "anchors": ["~/clients/bundle/README.md"],
                "remotes": [],
                "root_entries": [],
                "kata_project": null,
                "project_keys": ["~/clients/bundle/README.md"]
              },
              "exists": true,
              "expect": {
                "allow": ["a", "b"],
                "deny": ["home-block"],
                "state": "applied",
                "reason": null
              }
            },
            {
              "name": "An existing path intersects allows and unions denies",
              "project": {
                "folder": "~/clients/project",
                "anchors": ["~/clients/project"],
                "remotes": [],
                "root_entries": [],
                "kata_project": null,
                "project_keys": ["~/clients/project"]
              },
              "exists": true,
              "items": [
                {
                  "item": {
                    "kind": "model",
                    "id": "example/editor",
                    "routed": "example/editor"
                  },
                  "expect": {
                    "open": false,
                    "reason": "restricted",
                    "list": "a"
                  }
                },
                {
                  "item": {
                    "kind": "model",
                    "id": "example/runner",
                    "routed": "example/runner"
                  },
                  "expect": {
                    "open": true,
                    "reason": "allow",
                    "list": "b"
                  }
                },
                {
                  "item": {
                    "kind": "model",
                    "id": "example/viewer",
                    "routed": "example/viewer"
                  },
                  "expect": {
                    "open": false,
                    "reason": "restricted",
                    "list": "c"
                  }
                },
                {
                  "item": {
                    "kind": "tool",
                    "id": "write"
                  },
                  "expect": {
                    "open": false,
                    "reason": "deny",
                    "list": "client-block"
                  }
                },
                {
                  "item": {
                    "kind": "tool",
                    "id": "upload"
                  },
                  "expect": {
                    "open": false,
                    "reason": "deny",
                    "list": "home-block"
                  }
                }
              ],
              "enforcement": {
                "before_tool": {
                  "tool": "read",
                  "model": {
                    "kind": "model",
                    "id": "example/editor",
                    "routed": "example/editor"
                  },
                  "fallbacks": [
                    {
                      "kind": "model",
                      "id": "example/viewer",
                      "routed": "example/viewer"
                    },
                    {
                      "kind": "model",
                      "id": "example/runner",
                      "routed": "example/runner"
                    }
                  ],
                  "expect": {
                    "refused": false,
                    "model": {
                      "kind": "model",
                      "id": "example/runner",
                      "routed": "example/runner"
                    }
                  }
                },
                "active_tools": {
                  "before": ["read", "write", "upload"],
                  "expect": ["read"]
                },
                "startup_only": [
                  {
                    "item": {
                      "kind": "mcp",
                      "id": "notes"
                    },
                    "expect": {
                      "open": true,
                      "reason": "unlisted",
                      "list": null
                    }
                  },
                  {
                    "item": {
                      "kind": "agent",
                      "id": "editor"
                    },
                    "expect": {
                      "open": true,
                      "reason": "unlisted",
                      "list": null
                    }
                  },
                  {
                    "item": {
                      "kind": "extension",
                      "id": "runner"
                    },
                    "expect": {
                      "open": true,
                      "reason": "unlisted",
                      "list": null
                    }
                  },
                  {
                    "item": {
                      "kind": "skill",
                      "id": "publish-news"
                    },
                    "expect": {
                      "open": true,
                      "reason": "unlisted",
                      "list": null
                    }
                  }
                ]
              },
              "expect": {
                "allow": ["b"],
                "deny": ["home-block", "client-block"],
                "state": "degraded",
                "reason": "needs_restart"
              }
            },
            {
              "name": "A later path cannot restore a lost allow or remove a deny",
              "project": {
                "folder": "~/papers/project",
                "anchors": ["~/papers/project"],
                "remotes": [],
                "root_entries": [],
                "kata_project": null,
                "project_keys": ["~/papers/project"]
              },
              "exists": true,
              "enforcement": {
                "before_tool": {
                  "tool": "publish",
                  "model": {
                    "kind": "model",
                    "id": "example/runner",
                    "routed": "example/runner"
                  },
                  "fallbacks": [],
                  "expect": {
                    "refused": true,
                    "list": "papers-block",
                    "model": {
                      "kind": "model",
                      "id": "example/runner",
                      "routed": "example/runner"
                    }
                  }
                }
              },
              "expect": {
                "allow": ["b"],
                "deny": ["home-block", "client-block", "papers-block"],
                "state": "degraded",
                "reason": "needs_restart"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/clients/bundle"],
            "settings": {},
            "allow": ["a", "b"],
            "deny": ["home-block"],
            "state": "applied",
            "reason": null,
            "problems": []
          },
          "children": [
            {
              "kind": "normal",
              "start_project": {
                "folder": "/tmp/child",
                "anchors": ["/tmp/child"],
                "remotes": [],
                "root_entries": [],
                "kata_project": null,
                "project_keys": ["/tmp/child"]
              },
              "after_touch": 3,
              "expect": {
                "allow": ["b"],
                "deny": ["home-block", "client-block"],
                "state": "degraded",
                "reason": "needs_restart"
              },
              "started_before_touches": true
            },
            {
              "kind": "isolated",
              "start_project": {
                "folder": "/tmp/child",
                "anchors": ["/tmp/child"],
                "remotes": [],
                "root_entries": [],
                "kata_project": null,
                "project_keys": ["/tmp/child"]
              },
              "after_touch": 3,
              "expect": {
                "allow": ["a", "b"],
                "deny": ["home-block"],
                "state": "applied",
                "reason": null
              },
              "started_before_touches": true
            }
          ]
        },
        {
          "name": "No allowed replacement model means the next tool cannot run",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [],
          "touches": [
            {
              "name": "Both the current model and its only replacement are closed",
              "project": {
                "folder": "~/clients/project",
                "anchors": ["~/clients/project"],
                "remotes": [],
                "root_entries": [],
                "kata_project": null,
                "project_keys": ["~/clients/project"]
              },
              "exists": true,
              "enforcement": {
                "before_tool": {
                  "tool": "read",
                  "model": {
                    "kind": "model",
                    "id": "example/editor",
                    "routed": "example/editor"
                  },
                  "fallbacks": [
                    {
                      "kind": "model",
                      "id": "example/viewer",
                      "routed": "example/viewer"
                    }
                  ],
                  "expect": {
                    "refused": true,
                    "list": "a",
                    "model": {
                      "kind": "model",
                      "id": "example/editor",
                      "routed": "example/editor"
                    }
                  }
                }
              },
              "expect": {
                "allow": ["b"],
                "deny": ["home-block", "client-block"],
                "state": "degraded",
                "reason": "needs_restart"
              }
            }
          ],
          "expect": {
            "bundles": ["/home/user/clients/bundle"],
            "settings": {},
            "allow": ["a", "b"],
            "deny": ["home-block"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        },
        {
          "name": "A fresh session applies the kinds that did not change on a touch",
          "project": {
            "folder": "~/clients/project",
            "anchors": ["~/clients/project"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/clients/project"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "mcp",
                "id": "notes"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-block"
              }
            },
            {
              "item": {
                "kind": "agent",
                "id": "editor"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-block"
              }
            },
            {
              "item": {
                "kind": "extension",
                "id": "runner"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-block"
              }
            },
            {
              "item": {
                "kind": "skill",
                "id": "publish-news"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "client-block"
              }
            }
          ],
          "enforcement": {
            "startup": {
              "active_tools": {
                "before": ["read", "write", "upload"],
                "expect": ["read", "upload"]
              },
              "expect": {
                "disabled_extensions": ["mcp:notes", "extension-module:runner"],
                "ignored_skills": ["publish-*"],
                "disabled_agents": ["editor"]
              }
            }
          },
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": ["b", "c"],
            "deny": ["client-block"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        }
      ]
    },
    {
      "name": "Startup restrictions remove providers and filter model candidates",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["research-access"],
            "deny": ["client-data", "code-access"]
          }
        ],
        "lists": {
          "research-access": {
            "restricted": true,
            "items": ["model:ExAmPlE/Editor-*:high", "skill:edit-[ab]?", "agent:editor", "extension:runner"]
          },
          "routed-access": {
            "restricted": true,
            "items": ["model:example/runner@fast:low"]
          },
          "team-access": {
            "restricted": true,
            "items": ["tool:client_*", "mcp:notes"]
          },
          "code-access": {
            "restricted": true,
            "items": ["tool:client_build"]
          },
          "client-data": {
            "items": ["provider:studio", "model:example/editor-private", "skill:edit-b?", "mcp:publish", "agent:runner", "extension:upload", "tool:read_secret"]
          },
          "public": {
            "items": ["tool:read"]
          }
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "A blocked provider does not supply the start model or a replacement candidate",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [],
          "enforcement": {
            "startup": {
              "model_roles": {
                "default": [
                  {
                    "kind": "model",
                    "id": "studio/editor",
                    "routed": "studio/editor"
                  },
                  {
                    "kind": "model",
                    "id": "example/runner",
                    "routed": "example/runner@fast"
                  },
                  {
                    "kind": "model",
                    "id": "example/editor-general",
                    "routed": "example/editor-general"
                  },
                  {
                    "kind": "model",
                    "id": "example/viewer",
                    "routed": "example/viewer"
                  }
                ]
              },
              "expect": {
                "disabled_providers": ["existing", "studio"],
                "model_roles": {
                  "default": [
                    {
                      "kind": "model",
                      "id": "example/editor-general",
                      "routed": "example/editor-general"
                    },
                    {
                      "kind": "model",
                      "id": "example/viewer",
                      "routed": "example/viewer"
                    }
                  ]
                },
                "chains": {
                  "example/*": [
                    {
                      "kind": "model",
                      "id": "example/viewer",
                      "routed": "example/viewer"
                    }
                  ]
                },
                "corrected_model": {
                  "kind": "model",
                  "id": "example/editor-general",
                  "routed": "example/editor-general"
                }
              },
              "disabled_providers": ["existing"],
              "chains": {
                "example/*": [
                  {
                    "kind": "model",
                    "id": "example/runner",
                    "routed": "example/runner@fast"
                  },
                  {
                    "kind": "model",
                    "id": "example/viewer",
                    "routed": "example/viewer"
                  }
                ]
              },
              "current_model": {
                "kind": "model",
                "id": "studio/editor",
                "routed": "studio/editor"
              }
            }
          },
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": ["research-access"],
            "deny": ["client-data", "code-access"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        }
      ]
    },
    {
      "name": "Start-only restrictions require the same item text as an exception",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["exception"]
          },
          {
            "name": "papers",
            "projects_folder": "~/papers",
            "allow": ["whole-pattern"]
          }
        ],
        "lists": {
          "restricted": {
            "restricted": true,
            "items": ["skill:publish-*", "mcp:notes", "agent:editor", "extension:runner"]
          },
          "exception": {
            "restricted": true,
            "items": ["skill:publish-safe", "mcp:notes"]
          },
          "whole-pattern": {
            "restricted": true,
            "items": ["skill:publish-*", "mcp:notes", "agent:editor", "extension:runner"]
          }
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "An exact skill allowance cannot express an exception in a denied glob",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "skill",
                "id": "publish-safe"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "exception"
              }
            },
            {
              "item": {
                "kind": "mcp",
                "id": "notes"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "exception"
              }
            }
          ],
          "enforcement": {
            "startup": {
              "expect": {
                "disabled_extensions": ["extension-module:runner"],
                "ignored_skills": ["publish-*"],
                "disabled_agents": ["editor"]
              }
            }
          },
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": ["exception"],
            "deny": [],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        },
        {
          "name": "The same allowed item text lifts the start-only restriction",
          "project": {
            "folder": "~/papers/editor",
            "anchors": ["~/papers/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/papers/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "skill",
                "id": "publish-safe"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "whole-pattern"
              }
            },
            {
              "item": {
                "kind": "agent",
                "id": "editor"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "whole-pattern"
              }
            }
          ],
          "enforcement": {
            "startup": {
              "expect": {
                "disabled_extensions": [],
                "ignored_skills": [],
                "disabled_agents": []
              }
            }
          },
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": ["whole-pattern"],
            "deny": [],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        }
      ]
    },
    {
      "name": "Provider wildcards filter models but cannot write a disabled provider name",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["one-model"],
            "deny": ["provider-block"]
          }
        ],
        "lists": {
          "restricted": {
            "restricted": true,
            "items": ["provider:example"]
          },
          "one-model": {
            "restricted": true,
            "items": ["model:example/editor"]
          },
          "provider-block": {
            "items": [
              "provider:studio-*",
              "provider:st\\*dio",
              "provider:st\\\\dio"
            ]
          }
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "The model allowance keeps one model available from a restricted provider",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "model",
                "id": "example/editor",
                "routed": "example/editor"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "one-model"
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "example/runner",
                "routed": "example/runner"
              },
              "expect": {
                "open": false,
                "reason": "restricted",
                "list": "restricted"
              }
            },
            {
              "item": {
                "kind": "model",
                "id": "studio-fast/editor",
                "routed": "studio-fast/editor"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "provider-block"
              }
            },
            {
              "item": {
                "kind": "provider",
                "id": "studio-fast"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "provider-block"
              }
            },
            {
              "item": {
                "kind": "provider",
                "id": "Studio-fast"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "provider",
                "id": "st*dio"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "provider-block"
              }
            },
            {
              "item": {
                "kind": "provider",
                "id": "stXdio"
              },
              "expect": {
                "open": true,
                "reason": "unlisted",
                "list": null
              }
            },
            {
              "item": {
                "kind": "provider",
                "id": "st\\dio"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "provider-block"
              }
            }
          ],
          "enforcement": {
            "startup": {
              "disabled_providers": ["existing"],
              "model_roles": {
                "default": [
                  {
                    "kind": "model",
                    "id": "example/editor",
                    "routed": "example/editor"
                  },
                  {
                    "kind": "model",
                    "id": "example/runner",
                    "routed": "example/runner"
                  },
                  {
                    "kind": "model",
                    "id": "studio-fast/editor",
                    "routed": "studio-fast/editor"
                  }
                ]
              },
              "expect": {
                "disabled_providers": [
                  "existing",
                  "st*dio",
                  "st\\dio"
                ],
                "model_roles": {
                  "default": [
                    {
                      "kind": "model",
                      "id": "example/editor",
                      "routed": "example/editor"
                    }
                  ]
                }
              }
            }
          },
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": ["one-model"],
            "deny": ["provider-block"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        }
      ]
    },
    {
      "name": "An already loaded extension can prevent full enforcement of a deny",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "deny": ["no-runner"]
          }
        ],
        "lists": {
          "no-runner": {
            "items": ["extension:runner", "skill:review"]
          }
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "The state reports the loaded extension",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "extension",
                "id": "runner"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "no-runner"
              }
            },
            {
              "item": {
                "kind": "skill",
                "id": "review"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "no-runner"
              }
            }
          ],
          "enforcement": {
            "startup": {
              "loaded_extensions": ["runner"],
              "expect": {
                "disabled_extensions": ["extension-module:runner", "skill:review"],
                "ignored_skills": [],
                "disabled_agents": []
              }
            }
          },
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": ["no-runner"],
            "state": "degraded",
            "reason": "deny_skipped",
            "problems": [
              {
                "code": "extension_already_loaded",
                "at": "/lists/no-runner/items/0"
              }
            ]
          }
        },
        {
          "name": "The same deny applies before the extension loads",
          "project": {
            "folder": "~/source/editor",
            "anchors": ["~/source/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [],
          "enforcement": {
            "startup": {
              "loaded_extensions": [],
              "expect": {
                "disabled_extensions": ["extension-module:runner", "skill:review"],
                "ignored_skills": [],
                "disabled_agents": []
              }
            }
          },
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": ["no-runner"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        }
      ]
    },
    {
      "name": "The first effective list of the winning category explains the item decision",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["second-allow", "first-allow"],
            "deny": ["second-deny", "first-deny"]
          }
        ],
        "lists": {
          "first-allow": {
            "restricted": true,
            "items": ["tool:read"]
          },
          "second-allow": {
            "restricted": true,
            "items": ["tool:read"]
          },
          "first-deny": {
            "items": ["tool:write"]
          },
          "second-deny": {
            "items": ["tool:write"]
          }
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "The allow and deny arrays carry the first matching list",
          "project": {
            "folder": "~/source/runner",
            "anchors": ["~/source/runner"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["~/source/runner"]
          },
          "SIMUL_SPHERES": null,
          "items": [
            {
              "item": {
                "kind": "tool",
                "id": "read"
              },
              "expect": {
                "open": true,
                "reason": "allow",
                "list": "second-allow"
              }
            },
            {
              "item": {
                "kind": "tool",
                "id": "write"
              },
              "expect": {
                "open": false,
                "reason": "deny",
                "list": "second-deny"
              }
            }
          ],
          "note": "spec ambiguity: two effective lists can take an item; the first list in policy order supplies the reason.",
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": ["second-allow", "first-allow"],
            "deny": ["second-deny", "first-deny"],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        }
      ]
    },
    {
      "name": "A touch can add a deny without dropping an allow",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["a", "b"],
            "deny": ["home-block"],
            "bundles": ["~/clients/bundle"]
          },
          {
            "name": "client",
            "projects_folder": "~/clients",
            "allow": ["b", "c"],
            "deny": ["client-block"]
          },
          {
            "name": "papers",
            "projects_folder": "~/papers",
            "allow": ["a", "b", "c"],
            "deny": ["papers-block"]
          }
        ],
        "lists": {
          "a": {
            "restricted": true,
            "items": ["model:example/editor"]
          },
          "b": {
            "restricted": true,
            "items": ["model:example/runner"]
          },
          "c": {
            "restricted": true,
            "items": ["model:example/viewer"]
          },
          "home-block": {
            "items": ["tool:upload"]
          },
          "client-block": {
            "items": ["tool:write", "mcp:notes", "agent:editor", "extension:runner", "skill:publish-*", "model:example/review"]
          },
          "papers-block": {
            "items": ["tool:publish"]
          }
        },
        "placements": {
          "~/clients/project": null
        }
      },
      "bundle_folders": [],
      "setting_schema": {},
      "sessions": [
        {
          "name": "Other by hand still contributes a deny on touch",
          "project": {
            "folder": "/tmp/editor",
            "anchors": ["/tmp/editor"],
            "remotes": [],
            "root_entries": [],
            "kata_project": null,
            "project_keys": ["/tmp/editor"]
          },
          "SIMUL_SPHERES": null,
          "items": [],
          "touches": [
            {
              "name": "No allowance can be dropped, but the client deny still joins",
              "project": {
                "folder": "~/clients/project",
                "anchors": ["~/clients/project"],
                "remotes": [],
                "root_entries": [],
                "kata_project": null,
                "project_keys": ["~/clients/project"]
              },
              "exists": true,
              "expect": {
                "allow": [],
                "deny": ["client-block"],
                "state": "degraded",
                "reason": "needs_restart"
              },
              "items": [
                {
                  "item": {
                    "kind": "tool",
                    "id": "write"
                  },
                  "expect": {
                    "open": false,
                    "reason": "deny",
                    "list": "client-block"
                  }
                }
              ]
            }
          ],
          "expect": {
            "bundles": [],
            "settings": {},
            "allow": [],
            "deny": [],
            "state": "applied",
            "reason": null,
            "problems": []
          }
        }
      ]
    }
  ]
}
]==],
	["migrate"] = [==[
{
  "about": "Resolve the legacy sources and compare the migrated file and stable report entries.",
  "cases": [
    {
      "name": "Bare home becomes a valid projects folder",
      "home": "/home/user",
      "spheres_file": null,
      "sources": {
        "simul": {"path": "/home/user/.config/simul/areas.json", "text": "{\"version\":1,\"areas\":[{\"name\":\"home\",\"paths\":[\"~\"]}]}"},
        "agent_areas": null
      },
      "operations": [{"trigger":"reader","effect":"memory"}],
      "expect": {
        "file": {"version":2,"spheres":[{"name":"home","projects_folder":"~/"}]},
        "report": [
          {"code":"version_changed","from":"/version","to":"/version"},
          {"code":"key_renamed","from":"/areas","to":"/spheres"},
          {"code":"path_spelling_changed","from":"/areas/0/paths/0","to":"/spheres/0/projects_folder"},
          {"code":"path_became_projects_folder","from":"/areas/0/paths/0","to":"/spheres/0/projects_folder"}
        ]
      }
    },
    {
      "name": "Drop v2 policy keys from a retained v1 entry",
      "home": "/home/user",
      "spheres_file": null,
      "sources": {
        "simul": {"path": "/home/user/.config/simul/areas.json", "text": "{\"version\":1,\"areas\":[{\"name\":\"source\",\"auto_adds\":[],\"also_use\":[]}]}"},
        "agent_areas": null
      },
      "operations": [{"trigger":"reader","effect":"memory"}],
      "expect": {
        "file": {"version":2,"spheres":[{"name":"source","projects_folder":null}]},
        "report": [
          {"code":"version_changed","from":"/version","to":"/version"},
          {"code":"key_renamed","from":"/areas","to":"/spheres"},
          {"code":"v1_key_dropped","from":"/areas/0/auto_adds","to":null},
          {"code":"v1_key_dropped","from":"/areas/0/also_use","to":null}
        ]
      }
    },
    {
      "name": "Ignore v2 policy keys on skipped invalid and duplicate v1 entries",
      "home": "/home/user",
      "spheres_file": null,
      "sources": {
        "simul": {"path": "/home/user/.config/simul/areas.json", "text": "{\"version\":1,\"areas\":[{\"name\":\"source\"},{\"name\":\"source\",\"also_use\":[]},{\"name\":\"INVALID\",\"also_use\":[]}]}"},
        "agent_areas": null
      },
      "operations": [{"trigger":"reader","effect":"memory"}],
      "expect": {
        "file": {"version":2,"spheres":[{"name":"source","projects_folder":null}]},
        "report": [
          {"code":"version_changed","from":"/version","to":"/version"},
          {"code":"key_renamed","from":"/areas","to":"/spheres"},
          {"code":"duplicate_sphere_name","from":"/areas/1/name","to":null},
          {"code":"invalid_sphere_name","from":"/areas/2/name","to":null}
        ]
      }
    },
    {
      "name": "Accept U+007F in a v1 string",
      "home": "/home/user",
      "spheres_file": null,
      "sources": {
        "simul": {"path": "/home/user/.config/simul/areas.json", "text": "{\"version\":1,\"areas\":[],\"note\":\"before\u007fafter\"}"},
        "agent_areas": null
      },
      "operations": [{"trigger":"reader","effect":"memory"}],
      "expect": {
        "file": {"version":2,"spheres":[],"note":"before\u007fafter"},
        "report": [
          {"code":"version_changed","from":"/version","to":"/version"},
          {"code":"key_renamed","from":"/areas","to":"/spheres"}
        ]
      }
    },
    {
      "name": "Readers convert in memory; migration by host or writing CLI commands creates the file",
      "home": "/home/user",
      "spheres_file": null,
      "operations": [
        {
          "trigger": "reader",
          "effect": "memory"
        },
        {
          "trigger": "host",
          "effect": "written",
          "migrated_from": {
            "path": "/home/user/.config/simul/areas.json",
            "sha256": "692e1ad1a3cac953a3b4b552dc35b87776f83a7d67d6e4e56e0ae2840977131c",
            "at": 1800000000
          }
        },
        {
          "trigger": "edit",
          "effect": "written",
          "migrated_from": {
            "path": "/home/user/.config/simul/areas.json",
            "sha256": "692e1ad1a3cac953a3b4b552dc35b87776f83a7d67d6e4e56e0ae2840977131c",
            "at": 1800000000
          }
        },
        {
          "trigger": "import",
          "effect": "written",
          "migrated_from": {
            "path": "/home/user/.config/simul/areas.json",
            "sha256": "692e1ad1a3cac953a3b4b552dc35b87776f83a7d67d6e4e56e0ae2840977131c",
            "at": 1800000000
          }
        }
      ],
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ],
          "owner": "tools"
        },
        "report": [
          {
            "code": "version_changed",
            "from": "/version",
            "to": "/version"
          },
          {
            "code": "key_renamed",
            "from": "/areas",
            "to": "/spheres"
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/0/paths/0",
            "to": "/spheres/0/projects_folder"
          }
        ]
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        },
        "agent_areas": null
      }
    },
    {
      "name": "A focus write does not migrate spheres",
      "home": "/home/user",
      "spheres_file": null,
      "operations": [
        {
          "trigger": "focus",
          "effect": "none"
        }
      ],
      "expect": {
        "file": null,
        "report": []
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        },
        "agent_areas": null
      }
    },
    {
      "name": "An existing v2 file wins even if the v1 file differs",
      "home": "/home/user",
      "spheres_file": {
        "version": 2,
        "spheres": [
          {
            "name": "papers",
            "projects_folder": "~/papers"
          }
        ],
        "owner": "hand"
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "existing"
        },
        {
          "trigger": "host",
          "effect": "existing"
        },
        {
          "trigger": "edit",
          "effect": "existing"
        },
        {
          "trigger": "import",
          "effect": "existing"
        }
      ],
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "papers",
              "projects_folder": "~/papers"
            }
          ],
          "owner": "hand"
        },
        "report": []
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        },
        "agent_areas": null
      }
    },
    {
      "name": "An existing invalid file also prevents migration",
      "home": "/home/user",
      "spheres_file": "{ broken",
      "operations": [
        {
          "trigger": "reader",
          "effect": "existing"
        },
        {
          "trigger": "host",
          "effect": "existing"
        }
      ],
      "expect": {
        "file": "{ broken",
        "report": []
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        },
        "agent_areas": null
      }
    },
    {
      "name": "No v1 and no v2 file means there is nothing to migrate",
      "home": "/home/user",
      "spheres_file": null,
      "operations": [
        {
          "trigger": "reader",
          "effect": "none"
        },
        {
          "trigger": "host",
          "effect": "none"
        }
      ],
      "expect": {
        "file": null,
        "report": []
      },
      "at": 1800000000,
      "sources": {
        "simul": null,
        "agent_areas": null
      }
    },
    {
      "name": "The first valid path wins and other valid paths become folder auto-adds",
      "home": "/home/user",
      "spheres_file": null,
      "operations": [
        {
          "trigger": "host",
          "effect": "written",
          "migrated_from": {
            "path": "/home/user/.config/simul/areas.json",
            "sha256": "410a5d00bcf06b1bb9ee5b438ebf9fa12501abed57654db9c50c8e26af695467",
            "at": 1800000000
          }
        }
      ],
      "note": "spec ambiguity: migration keeps the spelling of valid paths and unknown sphere keys, as v1 writers do.",
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source/",
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "/srv/clients/shared"
                },
                {
                  "kind": "folder",
                  "value": "~/papers"
                }
              ],
              "modes": ["Work", " Work"],
              "bundles": ["~/kits/review"],
              "settings": {
                "theme": "day"
              },
              "from": "seed",
              "x-note": {
                "text": "keep"
              }
            },
            {
              "name": "papers",
              "projects_folder": null
            }
          ],
          "owner": "hand",
          "editors": {
            "simul": {
              "seeded": true,
              "pattern-kept:source": true,
              "repos:source": true,
              "repo-out:~/source/editor": true
            },
            "editor": {
              "window": "main"
            }
          },
          "x-root": {
            "flag": true
          }
        },
        "report": [
          {
            "code": "version_changed",
            "from": "/version",
            "to": "/version"
          },
          {
            "code": "key_renamed",
            "from": "/areas",
            "to": "/spheres"
          },
          {
            "code": "invalid_sphere_name",
            "from": "/areas/0/name",
            "to": null
          },
          {
            "code": "invalid_path",
            "from": "/areas/1/paths/0",
            "to": null
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/1/paths/1",
            "to": "/spheres/0/projects_folder"
          },
          {
            "code": "path_became_auto_add",
            "from": "/areas/1/paths/2",
            "to": "/spheres/0/auto_adds/0/value"
          },
          {
            "code": "invalid_path",
            "from": "/areas/1/paths/3",
            "to": null
          },
          {
            "code": "path_became_auto_add",
            "from": "/areas/1/paths/4",
            "to": "/spheres/0/auto_adds/1/value"
          },
          {
            "code": "duplicate_sphere_name",
            "from": "/areas/2/name",
            "to": null
          },
          {
            "code": "invalid_path",
            "from": "/areas/3/paths/0",
            "to": null
          }
        ]
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"Invalid name\",\n      \"paths\": [\n        \"~/ignored\"\n      ]\n    },\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"relative/start\",\n        \"~/source/\",\n        \"/srv/clients/shared\",\n        7,\n        \"~/papers\"\n      ],\n      \"modes\": [\n        \"Work\",\n        \" Work\"\n      ],\n      \"bundles\": [\n        \"~/kits/review\"\n      ],\n      \"settings\": {\n        \"theme\": \"day\"\n      },\n      \"from\": \"seed\",\n      \"x-note\": {\n        \"text\": \"keep\"\n      }\n    },\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/ignored\"\n      ]\n    },\n    {\n      \"name\": \"papers\",\n      \"paths\": [\n        \"relative/start\"\n      ]\n    }\n  ],\n  \"owner\": \"hand\",\n  \"editors\": {\n    \"simul\": {\n      \"seeded\": true,\n      \"pattern-kept:source\": true,\n      \"repos:source\": true,\n      \"repo-out:~/source/editor\": true\n    },\n    \"editor\": {\n      \"window\": \"main\"\n    }\n  },\n  \"x-root\": {\n    \"flag\": true\n  }\n}\n"
        },
        "agent_areas": null
      }
    },
    {
      "name": "Only JSON false disables the projects folder",
      "home": "/home/user",
      "spheres_file": null,
      "operations": [
        {
          "trigger": "host",
          "effect": "written",
          "migrated_from": {
            "path": "/home/user/.config/simul/areas.json",
            "sha256": "07c58be8d8145610931db9ca3a307c067fab2f57a8d4e02986631b716c9cbc46",
            "at": 1800000000
          }
        }
      ],
      "note": "spec ambiguity: an absent owner stays absent; v1 and v2 readers both interpret it as hand.",
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "runner",
              "projects_folder": null,
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "~/source/runner"
                },
                {
                  "kind": "folder",
                  "value": "~/papers/runner"
                }
              ]
            },
            {
              "name": "source",
              "projects_folder": "~/source"
            },
            {
              "name": "papers",
              "projects_folder": "~/papers"
            },
            {
              "name": "clients",
              "projects_folder": "~/clients"
            }
          ]
        },
        "report": [
          {
            "code": "version_changed",
            "from": "/version",
            "to": "/version"
          },
          {
            "code": "key_renamed",
            "from": "/areas",
            "to": "/spheres"
          },
          {
            "code": "projects_folder_disabled",
            "from": "/areas/0/projects_folder",
            "to": "/spheres/0/projects_folder"
          },
          {
            "code": "invalid_path",
            "from": "/areas/0/paths/0",
            "to": null
          },
          {
            "code": "path_became_auto_add",
            "from": "/areas/0/paths/1",
            "to": "/spheres/0/auto_adds/0/value"
          },
          {
            "code": "path_became_auto_add",
            "from": "/areas/0/paths/2",
            "to": "/spheres/0/auto_adds/1/value"
          },
          {
            "code": "obsolete_projects_folder",
            "from": "/areas/1/projects_folder",
            "to": null
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/1/paths/0",
            "to": "/spheres/1/projects_folder"
          },
          {
            "code": "obsolete_projects_folder",
            "from": "/areas/2/projects_folder",
            "to": null
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/2/paths/0",
            "to": "/spheres/2/projects_folder"
          },
          {
            "code": "obsolete_projects_folder",
            "from": "/areas/3/projects_folder",
            "to": null
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/3/paths/0",
            "to": "/spheres/3/projects_folder"
          }
        ]
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"runner\",\n      \"paths\": [\n        \"relative/start\",\n        \"~/source/runner\",\n        \"~/papers/runner\"\n      ],\n      \"projects_folder\": false\n    },\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ],\n      \"projects_folder\": true\n    },\n    {\n      \"name\": \"papers\",\n      \"paths\": [\n        \"~/papers\"\n      ],\n      \"projects_folder\": 0\n    },\n    {\n      \"name\": \"clients\",\n      \"paths\": [\n        \"~/clients\"\n      ],\n      \"projects_folder\": \"false\"\n    }\n  ]\n}\n"
        },
        "agent_areas": null
      }
    },
    {
      "name": "List collisions take the next free name and deny references follow it",
      "home": "/home/user",
      "spheres_file": null,
      "operations": [
        {
          "trigger": "reader",
          "effect": "memory"
        }
      ],
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source",
              "allow": ["routes"],
              "deny": ["routes (deny 2)", "local"]
            },
            {
              "name": "papers",
              "projects_folder": "~/papers",
              "deny": ["routes (deny) (deny)"]
            }
          ],
          "owner": "tools",
          "lists": {
            "routes": {
              "restricted": true,
              "items": ["model:*/frontier-*"]
            },
            "routes (deny)": {
              "restricted": true,
              "items": ["model:example/notes"]
            },
            "routes (deny 2)": {
              "restricted": false,
              "items": ["model:example/private", "provider:example-studio"]
            },
            "routes (deny) (deny)": {
              "restricted": false,
              "items": ["model:example/double"]
            },
            "local": {
              "restricted": false,
              "items": ["model:example/local"]
            }
          }
        },
        "report": [
          {
            "code": "version_changed",
            "from": "/version",
            "to": "/version"
          },
          {
            "code": "key_renamed",
            "from": "/areas",
            "to": "/spheres"
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/0/paths/0",
            "to": "/spheres/0/projects_folder"
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/1/paths/0",
            "to": "/spheres/1/projects_folder"
          },
          {
            "code": "list_converted",
            "from": "/restricted/routes",
            "to": "/lists/routes"
          },
          {
            "code": "item_converted",
            "from": "/restricted/routes/models/0",
            "to": "/lists/routes/items/0"
          },
          {
            "code": "list_converted",
            "from": "/restricted/routes (deny)",
            "to": "/lists/routes (deny)"
          },
          {
            "code": "item_converted",
            "from": "/restricted/routes (deny)/models/0",
            "to": "/lists/routes (deny)/items/0"
          },
          {
            "code": "list_renamed",
            "from": "/deny/routes",
            "to": "/lists/routes (deny 2)"
          },
          {
            "code": "item_converted",
            "from": "/deny/routes/models/0",
            "to": "/lists/routes (deny 2)/items/0"
          },
          {
            "code": "item_converted",
            "from": "/deny/routes/disabledProviders/0",
            "to": "/lists/routes (deny 2)/items/1"
          },
          {
            "code": "list_renamed",
            "from": "/deny/routes (deny)",
            "to": "/lists/routes (deny) (deny)"
          },
          {
            "code": "item_converted",
            "from": "/deny/routes (deny)/models/0",
            "to": "/lists/routes (deny) (deny)/items/0"
          },
          {
            "code": "list_converted",
            "from": "/deny/local",
            "to": "/lists/local"
          },
          {
            "code": "item_converted",
            "from": "/deny/local/models/0",
            "to": "/lists/local/items/0"
          },
          {
            "code": "unknown_list",
            "from": "/areas/0/allow/1",
            "to": null
          },
          {
            "code": "unknown_list",
            "from": "/areas/0/deny/1",
            "to": null
          },
          {
            "code": "reference_renamed",
            "from": "/areas/0/deny/0",
            "to": "/spheres/0/deny/0"
          },
          {
            "code": "reference_renamed",
            "from": "/areas/1/deny/0",
            "to": "/spheres/1/deny/0"
          }
        ]
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ],\n      \"allow\": [\n        \"routes\",\n        \"unknown\"\n      ],\n      \"deny\": [\n        \"routes\",\n        \"unknown\",\n        \"local\"\n      ]\n    },\n    {\n      \"name\": \"papers\",\n      \"paths\": [\n        \"~/papers\"\n      ],\n      \"deny\": [\n        \"routes (deny)\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\",\n  \"restricted\": {\n    \"routes\": {\n      \"models\": [\n        \"*/frontier-*\"\n      ]\n    },\n    \"routes (deny)\": {\n      \"models\": [\n        \"example/notes\"\n      ]\n    }\n  },\n  \"deny\": {\n    \"routes\": {\n      \"models\": [\n        \"example/private\"\n      ],\n      \"disabledProviders\": [\n        \"example-studio\"\n      ]\n    },\n    \"routes (deny)\": {\n      \"models\": [\n        \"example/double\"\n      ]\n    },\n    \"local\": {\n      \"models\": [\n        \"example/local\"\n      ]\n    }\n  }\n}\n"
        },
        "agent_areas": null
      }
    },
    {
      "name": "Remove becomes a deny that survives an environment drop of a matching sphere",
      "home": "/home/user",
      "spheres_file": null,
      "operations": [
        {
          "trigger": "host",
          "effect": "written",
          "migrated_from": {
            "path": "/home/user/.config/simul/areas.json",
            "sha256": "6ff6081bbfd0d5f293f34cee13f587e0ee2f39af7bebfa94267380b8e0c97971",
            "at": 1800000000
          }
        }
      ],
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "clients",
              "projects_folder": "~/clients",
              "deny": ["client-models", "clients (remove)"]
            }
          ],
          "owner": "tools",
          "lists": {
            "client-models": {
              "restricted": false,
              "items": ["model:example/private"]
            },
            "clients (remove)": {
              "restricted": false,
              "items": ["skill:publish", "skill:edit-[ab]?", "mcp:notes", "agent:editor", "extension:runner"]
            }
          }
        },
        "report": [
          {
            "code": "version_changed",
            "from": "/version",
            "to": "/version"
          },
          {
            "code": "key_renamed",
            "from": "/areas",
            "to": "/spheres"
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/0/paths/0",
            "to": "/spheres/0/projects_folder"
          },
          {
            "code": "list_converted",
            "from": "/deny/client-models",
            "to": "/lists/client-models"
          },
          {
            "code": "item_converted",
            "from": "/deny/client-models/models/0",
            "to": "/lists/client-models/items/0"
          },
          {
            "code": "remove_became_deny",
            "from": "/areas/0/remove",
            "to": "/spheres/0/deny/1"
          },
          {
            "code": "item_converted",
            "from": "/areas/0/remove/0",
            "to": "/lists/clients (remove)/items/0"
          },
          {
            "code": "item_converted",
            "from": "/areas/0/remove/1",
            "to": "/lists/clients (remove)/items/1"
          },
          {
            "code": "item_converted",
            "from": "/areas/0/remove/2",
            "to": "/lists/clients (remove)/items/2"
          },
          {
            "code": "item_converted",
            "from": "/areas/0/remove/3",
            "to": "/lists/clients (remove)/items/3"
          },
          {
            "code": "item_converted",
            "from": "/areas/0/remove/4",
            "to": "/lists/clients (remove)/items/4"
          },
          {
            "code": "invalid_remove_item",
            "from": "/areas/0/remove/5",
            "to": null
          },
          {
            "code": "invalid_remove_item",
            "from": "/areas/0/remove/6",
            "to": null
          },
          {
            "code": "deny_survives_env_drop",
            "from": "/areas/0/remove",
            "to": "/lists/clients (remove)"
          }
        ]
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"clients\",\n      \"paths\": [\n        \"~/clients\"\n      ],\n      \"deny\": [\n        \"client-models\"\n      ],\n      \"remove\": [\n        \"skill:publish\",\n        \"skill:edit-[ab]?\",\n        \"mcp:notes\",\n        \"agent:editor\",\n        \"extension-module:runner\",\n        \"extension:wrong\",\n        7\n      ]\n    }\n  ],\n  \"owner\": \"tools\",\n  \"deny\": {\n    \"client-models\": {\n      \"models\": [\n        \"example/private\"\n      ]\n    }\n  }\n}\n"
        },
        "agent_areas": null
      }
    },
    {
      "name": "A remove list uses a free name when the preferred name already exists",
      "home": "/home/user",
      "spheres_file": null,
      "operations": [
        {
          "trigger": "reader",
          "effect": "memory"
        }
      ],
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "clients",
              "projects_folder": "~/clients",
              "deny": ["clients (remove)", "clients (remove 2)"]
            }
          ],
          "lists": {
            "clients (remove)": {
              "restricted": false,
              "items": ["model:example/private"]
            },
            "clients (remove 2)": {
              "restricted": false,
              "items": ["skill:publish"]
            }
          }
        },
        "report": [
          {
            "code": "version_changed",
            "from": "/version",
            "to": "/version"
          },
          {
            "code": "key_renamed",
            "from": "/areas",
            "to": "/spheres"
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/0/paths/0",
            "to": "/spheres/0/projects_folder"
          },
          {
            "code": "list_converted",
            "from": "/deny/clients (remove)",
            "to": "/lists/clients (remove)"
          },
          {
            "code": "item_converted",
            "from": "/deny/clients (remove)/models/0",
            "to": "/lists/clients (remove)/items/0"
          },
          {
            "code": "remove_became_deny",
            "from": "/areas/0/remove",
            "to": "/spheres/0/deny/1"
          },
          {
            "code": "item_converted",
            "from": "/areas/0/remove/0",
            "to": "/lists/clients (remove 2)/items/0"
          },
          {
            "code": "deny_survives_env_drop",
            "from": "/areas/0/remove",
            "to": "/lists/clients (remove 2)"
          }
        ]
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"clients\",\n      \"paths\": [\n        \"~/clients\"\n      ],\n      \"deny\": [\n        \"clients (remove)\"\n      ],\n      \"remove\": [\n        \"skill:publish\"\n      ]\n    }\n  ],\n  \"deny\": {\n    \"clients (remove)\": {\n      \"models\": [\n        \"example/private\"\n      ]\n    }\n  }\n}\n"
        },
        "agent_areas": null
      }
    },
    {
      "name": "The old standalone path alone is a source",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": null,
        "agent_areas": {
          "path": "/home/user/.config/agent-areas/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        }
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "memory"
        },
        {
          "trigger": "host",
          "effect": "written",
          "migrated_from": {
            "path": "/home/user/.config/agent-areas/areas.json",
            "sha256": "692e1ad1a3cac953a3b4b552dc35b87776f83a7d67d6e4e56e0ae2840977131c",
            "at": 1800000000
          }
        }
      ],
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ],
          "owner": "tools"
        },
        "report": [
          {
            "code": "version_changed",
            "from": "/version",
            "to": "/version"
          },
          {
            "code": "key_renamed",
            "from": "/areas",
            "to": "/spheres"
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/0/paths/0",
            "to": "/spheres/0/projects_folder"
          }
        ]
      }
    },
    {
      "name": "Links from both legacy paths to the same real file give one source",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        },
        "agent_areas": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        }
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "memory"
        },
        {
          "trigger": "host",
          "effect": "written",
          "migrated_from": {
            "path": "/home/user/.config/simul/areas.json",
            "sha256": "692e1ad1a3cac953a3b4b552dc35b87776f83a7d67d6e4e56e0ae2840977131c",
            "at": 1800000000
          }
        }
      ],
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ],
          "owner": "tools"
        },
        "report": [
          {
            "code": "version_changed",
            "from": "/version",
            "to": "/version"
          },
          {
            "code": "key_renamed",
            "from": "/areas",
            "to": "/spheres"
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/0/paths/0",
            "to": "/spheres/0/projects_folder"
          }
        ]
      }
    },
    {
      "name": "Distinct files with the same bytes give one source",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        },
        "agent_areas": {
          "path": "/home/user/.config/agent-areas/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        }
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "memory"
        },
        {
          "trigger": "host",
          "effect": "written",
          "migrated_from": {
            "path": "/home/user/.config/simul/areas.json",
            "sha256": "692e1ad1a3cac953a3b4b552dc35b87776f83a7d67d6e4e56e0ae2840977131c",
            "at": 1800000000
          }
        }
      ],
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ],
          "owner": "tools"
        },
        "report": [
          {
            "code": "version_changed",
            "from": "/version",
            "to": "/version"
          },
          {
            "code": "key_renamed",
            "from": "/areas",
            "to": "/spheres"
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/0/paths/0",
            "to": "/spheres/0/projects_folder"
          }
        ]
      },
      "note": "spec ambiguity: for byte-identical sources at different paths the Simul path supplies the provenance because Simul was the shared v1 store."
    },
    {
      "name": "Distinct files with unequal bytes conflict even if their JSON is equal",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        },
        "agent_areas": {
          "path": "/home/user/.config/agent-areas/areas.json",
          "text": "{\"version\":1,\"areas\":[{\"name\":\"source\",\"paths\":[\"~/source\"]}],\"owner\":\"tools\"}"
        }
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "refused"
        },
        {
          "trigger": "host",
          "effect": "refused"
        }
      ],
      "expect": {
        "file": null,
        "report": [],
        "state": "unavailable",
        "reason": "v1_conflict",
        "conflict_paths": ["/home/user/.config/simul/areas.json", "/home/user/.config/agent-areas/areas.json"]
      }
    },
    {
      "name": "Malformed JSON refuses migration",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{ broken"
        },
        "agent_areas": null
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "refused"
        },
        {
          "trigger": "host",
          "effect": "refused"
        }
      ],
      "expect": {
        "file": null,
        "report": [],
        "state": "unavailable",
        "reason": "migration_refused",
        "problems": [
          {
            "code": "invalid_json",
            "at": ""
          }
        ]
      }
    },
    {
      "name": "A wrong version refuses migration",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 2,\n  \"spheres\": []\n}\n"
        },
        "agent_areas": null
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "refused"
        },
        {
          "trigger": "host",
          "effect": "refused"
        }
      ],
      "expect": {
        "file": null,
        "report": [],
        "state": "unavailable",
        "reason": "migration_refused",
        "problems": [
          {
            "code": "wrong_version",
            "at": "/version"
          }
        ]
      }
    },
    {
      "name": "A wrong areas envelope refuses migration",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": {\n    \"source\": {}\n  }\n}\n"
        },
        "agent_areas": null
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "refused"
        },
        {
          "trigger": "host",
          "effect": "refused"
        }
      ],
      "expect": {
        "file": null,
        "report": [],
        "state": "unavailable",
        "reason": "migration_refused",
        "problems": [
          {
            "code": "invalid_areas",
            "at": "/areas"
          }
        ]
      }
    },
    {
      "name": "Duplicate JSON keys refuses migration",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\"version\":1,\"areas\":[{\"name\":\"source\",\"name\":\"papers\"}]}"
        },
        "agent_areas": null
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "refused"
        },
        {
          "trigger": "host",
          "effect": "refused"
        }
      ],
      "expect": {
        "file": null,
        "report": [],
        "state": "unavailable",
        "reason": "migration_refused",
        "problems": [
          {
            "code": "duplicate_json_key",
            "at": "/areas/0/name"
          }
        ]
      }
    },
    {
      "name": "An existing v2 spheres key refuses migration",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [],\n  \"spheres\": []\n}\n"
        },
        "agent_areas": null
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "refused"
        },
        {
          "trigger": "host",
          "effect": "refused"
        }
      ],
      "expect": {
        "file": null,
        "report": [],
        "state": "unavailable",
        "reason": "migration_refused",
        "problems": [
          {
            "code": "v2_key_present",
            "at": "/spheres"
          }
        ]
      }
    },
    {
      "name": "An existing v2 placement key refuses migration",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [],\n  \"placements\": {}\n}\n"
        },
        "agent_areas": null
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "refused"
        },
        {
          "trigger": "host",
          "effect": "refused"
        }
      ],
      "expect": {
        "file": null,
        "report": [],
        "state": "unavailable",
        "reason": "migration_refused",
        "problems": [
          {
            "code": "v2_key_present",
            "at": "/placements"
          }
        ]
      }
    },
    {
      "name": "An existing v2 list key refuses migration",
      "home": "/home/user",
      "spheres_file": null,
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [],\n  \"lists\": {}\n}\n"
        },
        "agent_areas": null
      },
      "operations": [
        {
          "trigger": "reader",
          "effect": "refused"
        },
        {
          "trigger": "host",
          "effect": "refused"
        }
      ],
      "expect": {
        "file": null,
        "report": [],
        "state": "unavailable",
        "reason": "migration_refused",
        "problems": [
          {
            "code": "v2_key_present",
            "at": "/lists"
          }
        ]
      }
    },
    {
      "name": "A legacy change after migration warns without merging",
      "home": "/home/user",
      "spheres_file": {
        "version": 2,
        "spheres": [
          {
            "name": "papers",
            "projects_folder": "~/papers"
          }
        ],
        "owner": "tools",
        "editors": {
          "simul": {
            "migrated_from": {
              "path": "/home/user/.config/simul/areas.json",
              "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
              "at": 1800000000
            }
          }
        }
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ]\n    }\n  ],\n  \"owner\": \"tools\"\n}\n"
        },
        "agent_areas": null
      },
      "operations": [
        {
          "trigger": "host",
          "effect": "existing",
          "warnings": ["legacy_changed"]
        },
        {
          "trigger": "reader",
          "effect": "existing",
          "warnings": ["legacy_changed"]
        }
      ],
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "papers",
              "projects_folder": "~/papers"
            }
          ],
          "owner": "tools",
          "editors": {
            "simul": {
              "migrated_from": {
                "path": "/home/user/.config/simul/areas.json",
                "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                "at": 1800000000
              }
            }
          }
        },
        "report": []
      }
    },
    {
      "name": "Generated names fit 64 characters and do not take a reserved original name",
      "home": "/home/user",
      "spheres_file": null,
      "operations": [
        {
          "trigger": "host",
          "effect": "written",
          "migrated_from": {
            "path": "/home/user/.config/simul/areas.json",
            "sha256": "9859e30f886ba51942610662bda96aecd81a2d477e3d36d25f04d599d9a2b41c",
            "at": 1800000000
          }
        }
      ],
      "expect": {
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source",
              "allow": ["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"],
              "deny": ["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny 2)", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny)"]
            }
          ],
          "lists": {
            "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa": {
              "restricted": true,
              "items": []
            },
            "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny 2)": {
              "restricted": false,
              "items": [
                "model:example/private",
                "provider:st\\*dio",
                "provider:st\\\\dio"
              ]
            },
            "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny)": {
              "restricted": false,
              "items": ["model:example/editor"]
            }
          }
        },
        "report": [
          {
            "code": "version_changed",
            "from": "/version",
            "to": "/version"
          },
          {
            "code": "key_renamed",
            "from": "/areas",
            "to": "/spheres"
          },
          {
            "code": "path_became_projects_folder",
            "from": "/areas/0/paths/0",
            "to": "/spheres/0/projects_folder"
          },
          {
            "code": "list_converted",
            "from": "/restricted/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            "to": "/lists/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
          },
          {
            "code": "list_renamed",
            "from": "/deny/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            "to": "/lists/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny 2)"
          },
          {
            "code": "item_converted",
            "from": "/deny/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/models/0",
            "to": "/lists/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny 2)/items/0"
          },
          {
            "code": "item_converted",
            "from": "/deny/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/disabledProviders/0",
            "to": "/lists/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny 2)/items/1"
          },
          {
            "code": "item_converted",
            "from": "/deny/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/disabledProviders/1",
            "to": "/lists/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny 2)/items/2"
          },
          {
            "code": "list_converted",
            "from": "/deny/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny)",
            "to": "/lists/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny)"
          },
          {
            "code": "item_converted",
            "from": "/deny/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny)/models/0",
            "to": "/lists/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny)/items/0"
          },
          {
            "code": "reference_renamed",
            "from": "/areas/0/deny/0",
            "to": "/spheres/0/deny/0"
          }
        ]
      },
      "at": 1800000000,
      "sources": {
        "simul": {
          "path": "/home/user/.config/simul/areas.json",
          "text": "{\n  \"version\": 1,\n  \"areas\": [\n    {\n      \"name\": \"source\",\n      \"paths\": [\n        \"~/source\"\n      ],\n      \"allow\": [\n        \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\"\n      ],\n      \"deny\": [\n        \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\",\n        \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny)\"\n      ]\n    }\n  ],\n  \"restricted\": {\n    \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\": {\n      \"models\": []\n    }\n  },\n  \"deny\": {\n    \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\": {\n      \"models\": [\n        \"example/private\"\n      ],\n      \"disabledProviders\": [\n        \"st*dio\",\n        \"st\\\\dio\"\n      ]\n    },\n    \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (deny)\": {\n      \"models\": [\n        \"example/editor\"\n      ]\n    }\n  }\n}\n"
        },
        "agent_areas": null
      }
    }
  ]
}
]==],
	["seed"] = [==[
{
  "about": "Seed and import v2 spheres with the v1 merge rules.",
  "cases": [
    {
      "name": "A seed followed by an import uses the imported name and clears the seed mark",
      "home": "/home/user",
      "start": null,
      "steps": [
        {
          "source": "seed",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ]
        },
        {
          "source": "import",
          "entries": [
            {
              "name": "development",
              "projects_folder": "~/source"
            },
            {
              "name": "papers",
              "projects_folder": "~/papers",
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "~/source/editor"
                }
              ]
            }
          ]
        }
      ],
      "expect": {
        "result": "written",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "development",
              "projects_folder": "~/source"
            },
            {
              "name": "papers",
              "projects_folder": "~/papers",
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "~/source/editor"
                }
              ]
            }
          ],
          "owner": "tools"
        }
      }
    },
    {
      "name": "Importing before a seed gives the same spheres",
      "home": "/home/user",
      "start": null,
      "steps": [
        {
          "source": "import",
          "entries": [
            {
              "name": "development",
              "projects_folder": "~/source"
            },
            {
              "name": "papers",
              "projects_folder": "~/papers",
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "~/source/editor"
                }
              ]
            }
          ]
        },
        {
          "source": "seed",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ]
        }
      ],
      "expect": {
        "result": "written",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "development",
              "projects_folder": "~/source"
            },
            {
              "name": "papers",
              "projects_folder": "~/papers",
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "~/source/editor"
                }
              ]
            }
          ],
          "owner": "tools"
        }
      }
    },
    {
      "name": "A seed alone sets the seed mark",
      "home": "/home/user",
      "start": null,
      "steps": [
        {
          "source": "seed",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ]
        }
      ],
      "expect": {
        "result": "written",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source",
              "from": "seed"
            }
          ],
          "owner": "tools"
        }
      }
    },
    {
      "name": "An import keeps the name a person chose and adds folders and absent keys",
      "home": "/home/user",
      "start": {
        "version": 2,
        "spheres": [
          {
            "name": "code",
            "projects_folder": "~/source"
          }
        ],
        "owner": "tools"
      },
      "steps": [
        {
          "source": "import",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source",
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "~/extra"
                }
              ],
              "deny": ["local"]
            }
          ]
        }
      ],
      "expect": {
        "result": "written",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "code",
              "projects_folder": "~/source",
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "~/extra"
                }
              ],
              "deny": ["local"]
            }
          ],
          "owner": "tools"
        }
      }
    },
    {
      "name": "An import keeps existing keys and adds only keys that were absent",
      "home": "/home/user",
      "start": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "allow": ["a"]
          }
        ],
        "owner": "tools"
      },
      "steps": [
        {
          "source": "import",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source",
              "allow": ["b"],
              "deny": ["c"]
            }
          ]
        }
      ],
      "expect": {
        "result": "written",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source",
              "allow": ["a"],
              "deny": ["c"]
            }
          ],
          "owner": "tools"
        }
      }
    },
    {
      "name": "A different folder under an existing name takes a number",
      "home": "/home/user",
      "start": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/code"
          }
        ],
        "owner": "tools"
      },
      "steps": [
        {
          "source": "seed",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ]
        }
      ],
      "expect": {
        "result": "written",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/code"
            },
            {
              "name": "source-2",
              "projects_folder": "~/source",
              "from": "seed"
            }
          ],
          "owner": "tools"
        }
      }
    },
    {
      "name": "The number increases until a name is free",
      "home": "/home/user",
      "start": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/code"
          },
          {
            "name": "source-2",
            "projects_folder": "~/papers"
          }
        ],
        "owner": "tools"
      },
      "steps": [
        {
          "source": "seed",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ]
        }
      ],
      "expect": {
        "result": "written",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/code"
            },
            {
              "name": "source-2",
              "projects_folder": "~/papers"
            },
            {
              "name": "source-3",
              "projects_folder": "~/source",
              "from": "seed"
            }
          ],
          "owner": "tools"
        }
      }
    },
    {
      "name": "An import cannot take a name, but still clears the seed mark",
      "home": "/home/user",
      "start": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/code"
          },
          {
            "name": "source-2",
            "projects_folder": "~/source",
            "from": "seed"
          }
        ],
        "owner": "tools"
      },
      "steps": [
        {
          "source": "import",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ]
        }
      ],
      "expect": {
        "result": "written",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/code"
            },
            {
              "name": "source-2",
              "projects_folder": "~/source"
            }
          ],
          "owner": "tools"
        }
      }
    },
    {
      "name": "Merge compares normalized paths but keeps existing path spelling",
      "home": "/home/user",
      "start": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source/"
          }
        ],
        "owner": "tools"
      },
      "steps": [
        {
          "source": "seed",
          "entries": [
            {
              "name": "source",
              "projects_folder": "/home/user/source"
            }
          ]
        }
      ],
      "expect": {
        "result": "unchanged",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source/"
            }
          ],
          "owner": "tools"
        }
      }
    },
    {
      "name": "The seeder preserves keys it does not use",
      "home": "/home/user",
      "start": {
        "version": 2,
        "spheres": [
          {
            "name": "papers",
            "projects_folder": "~/papers",
            "x-note": 1
          }
        ],
        "owner": "tools",
        "x-root": ["/srv/code"],
        "editors": {
          "editor": {
            "note": true
          }
        },
        "placements": {
          "~/papers/review": null
        }
      },
      "steps": [
        {
          "source": "seed",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ]
        }
      ],
      "expect": {
        "result": "written",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "papers",
              "projects_folder": "~/papers",
              "x-note": 1
            },
            {
              "name": "source",
              "projects_folder": "~/source",
              "from": "seed"
            }
          ],
          "owner": "tools",
          "x-root": ["/srv/code"],
          "editors": {
            "editor": {
              "note": true
            }
          },
          "placements": {
            "~/papers/review": null
          }
        }
      }
    },
    {
      "name": "A hand file cannot be seeded",
      "home": "/home/user",
      "start": {
        "version": 2,
        "spheres": [
          {
            "name": "papers",
            "projects_folder": "~/papers",
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/source/editor"
              }
            ]
          }
        ],
        "owner": "hand"
      },
      "steps": [
        {
          "source": "seed",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source"
            }
          ]
        }
      ],
      "expect": {
        "result": "owner_hand",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "papers",
              "projects_folder": "~/papers",
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "~/source/editor"
                }
              ]
            }
          ],
          "owner": "hand"
        }
      }
    },
    {
      "name": "An import adds folder auto-adds without duplicating a folder or removing another kind",
      "home": "/home/user",
      "start": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "auto_adds": [
              {
                "kind": "remote",
                "value": "github.com/acme/*"
              },
              {
                "kind": "folder",
                "value": "~/papers/"
              }
            ]
          }
        ],
        "owner": "tools"
      },
      "steps": [
        {
          "source": "import",
          "entries": [
            {
              "name": "source",
              "projects_folder": "~/source",
              "auto_adds": [
                {
                  "kind": "folder",
                  "value": "/home/user/papers"
                },
                {
                  "kind": "folder",
                  "value": "~/clients"
                }
              ]
            }
          ]
        }
      ],
      "expect": {
        "result": "written",
        "file": {
          "version": 2,
          "spheres": [
            {
              "name": "source",
              "projects_folder": "~/source",
              "auto_adds": [
                {
                  "kind": "remote",
                  "value": "github.com/acme/*"
                },
                {
                  "kind": "folder",
                  "value": "~/papers/"
                },
                {
                  "kind": "folder",
                  "value": "~/clients"
                }
              ]
            }
          ],
          "owner": "tools"
        }
      }
    }
  ]
}
]==],
	["focus"] = [==[
{
  "about": "Resolve Focus, metadata and card membership, then check explicit focus writes.",
  "cases": [
    {
      "name": "Read errors and supported versions",
      "home": "/home/user",
      "spheres_file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "modes": ["Work"]
          },
          {
            "name": "runner",
            "modes": ["Work", "Personal"],
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/source/runner"
              }
            ]
          },
          {
            "name": "personal",
            "modes": ["Personal", "", 7, "Sleep"]
          },
          {
            "name": "papers",
            "modes": ["Work", "Work"]
          },
          {
            "name": "clients",
            "modes": "Work"
          },
          {
            "name": "quiet",
            "modes": ["Do Not Disturb"]
          },
          {
            "name": "Invalid",
            "modes": ["Work"]
          },
          {
            "name": "source",
            "modes": ["Personal"]
          },
          {
            "name": "night",
            "modes": ["Night"]
          }
        ]
      },
      "queries": [
        {
          "name": "No focus file shows everything",
          "file": null,
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "Invalid JSON shows everything",
          "file": "{ broken",
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A non-object shows everything",
          "file": [
            {
              "version": 2,
              "mode": "Work"
            }
          ],
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A file without a supported version shows everything",
          "file": {
            "mode": "Work"
          },
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A future version shows everything",
          "file": {
            "version": 3,
            "mode": "Work",
            "modes": ["Work"],
            "looks": {
              "Work": {
                "symbol": "briefcase.fill"
              }
            }
          },
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        }
      ]
    },
    {
      "name": "Modes and direct choices",
      "home": "/home/user",
      "spheres_file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "modes": ["Work"]
          },
          {
            "name": "runner",
            "modes": ["Work", "Personal"],
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/source/runner"
              }
            ]
          },
          {
            "name": "personal",
            "modes": ["Personal", "", 7, "Sleep"]
          },
          {
            "name": "papers",
            "modes": ["Work", "Work"]
          },
          {
            "name": "clients",
            "modes": "Work"
          },
          {
            "name": "quiet",
            "modes": ["Do Not Disturb"]
          },
          {
            "name": "Invalid",
            "modes": ["Work"]
          },
          {
            "name": "source",
            "modes": ["Personal"]
          },
          {
            "name": "night",
            "modes": ["Night"]
          }
        ]
      },
      "queries": [
        {
          "name": "A mode selects spheres in file order, once each",
          "file": {
            "version": 2,
            "mode": "Work"
          },
          "expect": {
            "view": ["source", "runner", "papers"],
            "mode": "Work",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "An invalid or repeated sphere entry contributes no modes",
          "file": {
            "version": 2,
            "mode": "Personal"
          },
          "expect": {
            "view": ["runner", "personal"],
            "mode": "Personal",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A mode on a sphere without a projects folder still applies",
          "file": {
            "version": 2,
            "mode": "Night"
          },
          "expect": {
            "view": ["night"],
            "mode": "Night",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "Invalid entries in a sphere mode list are ignored",
          "file": {
            "version": 2,
            "mode": "Sleep"
          },
          "expect": {
            "view": ["personal"],
            "mode": "Sleep",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A mode can contain spaces",
          "file": {
            "version": 2,
            "mode": "Do Not Disturb"
          },
          "expect": {
            "view": ["quiet"],
            "mode": "Do Not Disturb",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A nonmatching mode shows everything: \"Driving\"",
          "file": {
            "version": 2,
            "mode": "Driving"
          },
          "expect": {
            "view": null,
            "mode": "Driving",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A nonmatching mode shows everything: \"work\"",
          "file": {
            "version": 2,
            "mode": "work"
          },
          "expect": {
            "view": null,
            "mode": "work",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A nonmatching mode shows everything: \" Work\"",
          "file": {
            "version": 2,
            "mode": " Work"
          },
          "expect": {
            "view": null,
            "mode": " Work",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "An empty, invalid or null mode is absent: \"\"",
          "file": {
            "version": 2,
            "mode": ""
          },
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "An empty, invalid or null mode is absent: 7",
          "file": {
            "version": 2,
            "mode": 7
          },
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "An empty, invalid or null mode is absent: null",
          "file": {
            "version": 2,
            "mode": null
          },
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A direct choice wins and the spheres file gives the order",
          "file": {
            "version": 2,
            "spheres": ["papers", "source", "missing", "source", 7],
            "mode": "Personal"
          },
          "expect": {
            "view": ["source", "papers"],
            "mode": "Personal",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "An empty direct choice does not fall back to the mode",
          "file": {
            "version": 2,
            "spheres": [],
            "mode": "Work"
          },
          "expect": {
            "view": null,
            "mode": "Work",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "Unknown names in a direct choice do not fall back to the mode",
          "file": {
            "version": 2,
            "spheres": ["missing"],
            "mode": "Work"
          },
          "expect": {
            "view": null,
            "mode": "Work",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "Wrong case in a direct choice does not match",
          "file": {
            "version": 2,
            "spheres": ["Source"]
          },
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A null direct choice leaves the mode to decide",
          "file": {
            "version": 2,
            "spheres": null,
            "mode": "Work"
          },
          "expect": {
            "view": ["source", "runner", "papers"],
            "mode": "Work",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A direct choice of the wrong type leaves the mode to decide",
          "file": {
            "version": 2,
            "spheres": "papers",
            "mode": "Work"
          },
          "expect": {
            "view": ["source", "runner", "papers"],
            "mode": "Work",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "Legacy keys do not select spheres in a v2 file",
          "file": {
            "version": 2,
            "areas": ["source"],
            "domains": ["papers"]
          },
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        }
      ]
    },
    {
      "name": "Metadata and legacy Focus",
      "home": "/home/user",
      "spheres_file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "modes": ["Work"]
          },
          {
            "name": "runner",
            "modes": ["Work", "Personal"],
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/source/runner"
              }
            ]
          },
          {
            "name": "personal",
            "modes": ["Personal", "", 7, "Sleep"]
          },
          {
            "name": "papers",
            "modes": ["Work", "Work"]
          },
          {
            "name": "clients",
            "modes": "Work"
          },
          {
            "name": "quiet",
            "modes": ["Do Not Disturb"]
          },
          {
            "name": "Invalid",
            "modes": ["Work"]
          },
          {
            "name": "source",
            "modes": ["Personal"]
          },
          {
            "name": "night",
            "modes": ["Night"]
          }
        ]
      },
      "queries": [
        {
          "name": "Known modes keep writer order and do not change the view",
          "file": {
            "version": 2,
            "mode": "Personal",
            "modes": ["Work", " Work", "Work", "", 7, "Sleep"],
            "at": 1800000000,
            "by": "runner"
          },
          "expect": {
            "view": ["runner", "personal"],
            "mode": "Personal",
            "modes": ["Work", " Work", "Sleep"],
            "looks": {},
            "at": 1800000000,
            "by": "runner"
          }
        },
        {
          "name": "Known modes and looks alone do not set focus",
          "file": {
            "version": 2,
            "modes": ["Work"],
            "looks": {
              "Work": {
                "symbol": "briefcase.fill",
                "tint": "systemBlueColor"
              }
            }
          },
          "expect": {
            "view": null,
            "mode": null,
            "modes": ["Work"],
            "looks": {
              "Work": {
                "symbol": "briefcase.fill",
                "tint": "systemBlueColor"
              }
            },
            "at": null,
            "by": null
          }
        },
        {
          "name": "Only nonempty exact look names with valid fields remain",
          "file": {
            "version": 2,
            "mode": "Work",
            "looks": {
              "Work": {
                "symbol": "briefcase.fill",
                "tint": "",
                "style": "extra"
              },
              "work": {
                "tint": "systemTealColor",
                "symbol": 7
              },
              " Work": {
                "symbol": "book.fill"
              },
              "Gone": {
                "tint": "systemIndigoColor"
              },
              "": {
                "symbol": "ignore"
              },
              "Bad": "not an object",
              "Wrong": ["briefcase.fill"],
              "Null": null,
              "Empty": {},
              "BothBad": {
                "symbol": "",
                "tint": 7
              }
            }
          },
          "expect": {
            "view": ["source", "runner", "papers"],
            "mode": "Work",
            "modes": [],
            "looks": {
              "Work": {
                "symbol": "briefcase.fill"
              },
              "work": {
                "tint": "systemTealColor"
              },
              " Work": {
                "symbol": "book.fill"
              },
              "Gone": {
                "tint": "systemIndigoColor"
              }
            },
            "at": null,
            "by": null
          }
        },
        {
          "name": "A non-array modes value and non-object looks value are empty",
          "file": {
            "version": 2,
            "modes": "Work",
            "looks": [
              {
                "symbol": "briefcase.fill"
              }
            ]
          },
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A v1 file keeps metadata but not either direct choice key",
          "file": {
            "version": 1,
            "areas": ["personal"],
            "spheres": ["quiet"],
            "mode": "Work",
            "modes": ["Work", "Personal"],
            "looks": {
              "Work": {
                "symbol": "briefcase.fill"
              }
            },
            "at": 1800000000,
            "by": "editor"
          },
          "expect": {
            "view": ["source", "runner", "papers"],
            "mode": "Work",
            "modes": ["Work", "Personal"],
            "looks": {
              "Work": {
                "symbol": "briefcase.fill"
              }
            },
            "at": 1800000000,
            "by": "editor"
          }
        },
        {
          "name": "A v1 direct choice without a mode shows everything",
          "file": {
            "version": 1,
            "areas": ["source"]
          },
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        }
      ]
    },
    {
      "name": "Card filtering and writes",
      "home": "/home/user",
      "spheres_file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "modes": ["Work"]
          },
          {
            "name": "runner",
            "modes": ["Work", "Personal"],
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/source/runner"
              }
            ]
          },
          {
            "name": "personal",
            "modes": ["Personal", "", 7, "Sleep"]
          },
          {
            "name": "papers",
            "modes": ["Work", "Work"]
          },
          {
            "name": "clients",
            "modes": "Work"
          },
          {
            "name": "quiet",
            "modes": ["Do Not Disturb"]
          },
          {
            "name": "Invalid",
            "modes": ["Work"]
          },
          {
            "name": "source",
            "modes": ["Personal"]
          },
          {
            "name": "night",
            "modes": ["Night"]
          }
        ]
      },
      "queries": [
        {
          "name": "A card uses its display sphere rather than all of its holding spheres",
          "file": {
            "version": 2,
            "spheres": ["source"]
          },
          "cards": [
            {
              "display": "runner",
              "holding": ["runner", "source"],
              "expect": false
            },
            {
              "display": "source",
              "holding": ["source"],
              "expect": true
            },
            {
              "display": null,
              "holding": ["source"],
              "expect": false
            },
            {
              "display": null,
              "holding": [],
              "expect": false
            }
          ],
          "expect": {
            "view": ["source"],
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "All matches cards with or without a display sphere",
          "file": null,
          "cards": [
            {
              "display": "source",
              "holding": ["source"],
              "expect": true
            },
            {
              "display": null,
              "holding": [],
              "expect": true
            }
          ],
          "expect": {
            "view": null,
            "mode": null,
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        },
        {
          "name": "A mode write uses version 2 and ends the direct choice",
          "file": {
            "version": 2,
            "spheres": ["papers"],
            "mode": "Personal",
            "modes": ["Work", "Personal"],
            "looks": {
              "Work": {
                "symbol": "briefcase.fill"
              }
            }
          },
          "write": {
            "kind": "mode",
            "value": "Work",
            "at": 1800000000,
            "by": "runner",
            "expect": {
              "version": 2,
              "mode": "Work",
              "modes": ["Work", "Personal"],
              "looks": {
                "Work": {
                  "symbol": "briefcase.fill"
                }
              },
              "at": 1800000000,
              "by": "runner"
            }
          },
          "expect": {
            "view": ["papers"],
            "mode": "Personal",
            "modes": ["Work", "Personal"],
            "looks": {
              "Work": {
                "symbol": "briefcase.fill"
              }
            },
            "at": null,
            "by": null
          }
        },
        {
          "name": "A direct write converts v1 to v2 and keeps the mode and looks",
          "file": {
            "version": 1,
            "areas": ["source"],
            "mode": "Work",
            "modes": ["Work"],
            "looks": {
              "Work": {
                "symbol": "briefcase.fill"
              }
            }
          },
          "write": {
            "kind": "spheres",
            "value": ["papers"],
            "at": 1800000000,
            "by": "runner",
            "expect": {
              "version": 2,
              "spheres": ["papers"],
              "mode": "Work",
              "modes": ["Work"],
              "looks": {
                "Work": {
                  "symbol": "briefcase.fill"
                }
              },
              "at": 1800000000,
              "by": "runner"
            }
          },
          "expect": {
            "view": ["source", "runner", "papers"],
            "mode": "Work",
            "modes": ["Work"],
            "looks": {
              "Work": {
                "symbol": "briefcase.fill"
              }
            },
            "at": null,
            "by": null
          }
        },
        {
          "name": "Clearing a direct choice preserves the current mode",
          "file": {
            "version": 2,
            "spheres": ["papers"],
            "mode": "Personal"
          },
          "write": {
            "kind": "spheres",
            "value": null,
            "at": 1800000000,
            "by": "runner",
            "expect": {
              "version": 2,
              "spheres": null,
              "mode": "Personal",
              "at": 1800000000,
              "by": "runner"
            }
          },
          "expect": {
            "view": ["papers"],
            "mode": "Personal",
            "modes": [],
            "looks": {},
            "at": null,
            "by": null
          }
        }
      ]
    }
  ]
}
]==],
	["projects-folder"] = [==[
{
  "about": "Find the folder for a new project, with no fallback to auto-adds.",
  "cases": [
    {
      "name": "Explicit projects folder holds new projects",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source",
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/extra"
              }
            ]
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": "/home/user/source"
      }
    },
    {
      "name": "Tilde and dot segments normalize",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~/source//editor/../x/"
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": "/home/user/source/x"
      }
    },
    {
      "name": "An absolute projects folder does not depend on home",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "/srv/code/"
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": "/srv/code"
      }
    },
    {
      "name": "A folder auto-add does not provide the projects folder",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "auto_adds": [
              {
                "kind": "folder",
                "value": "/srv/code"
              }
            ]
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": null
      }
    },
    {
      "name": "A remote or marker auto-add does not provide the projects folder",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "auto_adds": [
              {
                "kind": "remote",
                "value": "github.com/acme/*"
              },
              {
                "kind": "marker",
                "value": ".obsidian"
              }
            ]
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": null
      }
    },
    {
      "name": "Null means no projects folder",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": null,
            "auto_adds": [
              {
                "kind": "folder",
                "value": "~/source"
              }
            ]
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": null
      }
    },
    {
      "name": "A relative projects folder is not valid",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "relative/path",
            "auto_adds": [
              {
                "kind": "folder",
                "value": "/srv/code"
              }
            ]
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": null
      }
    },
    {
      "name": "A tilde for another home does not expand",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "~other/source"
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": null
      }
    },
    {
      "name": "A v1 false flag is not a v2 path",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": false,
            "paths": ["~/source"]
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": null
      }
    },
    {
      "name": "A v1 true flag is not a v2 path",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": true,
            "paths": ["~/source"]
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": null
      }
    },
    {
      "name": "The root is a valid absolute projects folder",
      "home": "/home/user",
      "file": {
        "version": 2,
        "spheres": [
          {
            "name": "source",
            "projects_folder": "/"
          }
        ]
      },
      "sphere": "source",
      "expect": {
        "projects_folder": "/"
      }
    }
  ]
}
]==],
	["access"] = [==[
{
  "home": "/home/test",
  "cases": [
    {
      "name": "a lower match keeps a deny in force",
      "projects": [{ "key": "~/work/client/app" }],
      "before": {
        "version": 2,
        "spheres": [
          { "name": "client", "projects_folder": "~/work/client", "deny": ["client"] },
          { "name": "work", "projects_folder": "~/work", "deny": ["work"] }
        ],
        "lists": {
          "client": { "items": ["tool:web_search", "tool:publish"] },
          "work": { "items": ["tool:web_*"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [
          { "name": "client", "projects_folder": "~/work/client" },
          { "name": "work", "projects_folder": "~/work", "deny": ["work"] }
        ],
        "lists": {
          "client": { "items": ["tool:web_search", "tool:publish"] },
          "work": { "items": ["tool:web_*"] }
        }
      },
      "expect": [["client", "tool:publish", "opened", "~/work/client/app"]]
    },
    {
      "name": "lifting a deny does not lift a restriction without an allow",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["private"] }],
        "lists": { "private": { "restricted": true, "items": ["model:*/review", "mcp:notion"] } }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work" }],
        "lists": { "private": { "restricted": true, "items": ["model:*/review", "mcp:notion"] } }
      },
      "expect": []
    },
    {
      "name": "a narrower allow takes effect after a wider deny goes",
      "projects": [{ "key": "~/work/app" }, { "key": "~/personal/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["wide"], "allow": ["narrow"] }],
        "lists": {
          "wide": { "restricted": true, "items": ["model:ACME/*:LOW", "tool:send*"] },
          "narrow": { "restricted": true, "items": ["model:acme/Foo:high", "tool:send:mail"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "allow": ["narrow"] }],
        "lists": {
          "wide": { "restricted": true, "items": ["model:ACME/*:LOW", "tool:send*"] },
          "narrow": { "restricted": true, "items": ["model:acme/Foo:high", "tool:send:mail"] }
        }
      },
      "expect": [
        ["wide", "model:ACME/*:LOW", "uncertain", "~/work/app"],
        ["wide", "model:acme/Foo:high", "opened", "~/work/app"],
        ["wide", "tool:send*", "uncertain", "~/work/app"],
        ["wide", "tool:send:mail", "opened", "~/work/app"]
      ]
    },
    {
      "name": "every top tie gives allows but a shallower match does not",
      "projects": [{ "key": "~/work/deep/app" }],
      "before": {
        "version": 2,
        "spheres": [
          { "name": "deep", "projects_folder": "~/work/deep/app", "deny": ["one", "two", "three"] },
          { "name": "first", "projects_folder": "~/work/deep", "allow": ["one"] },
          { "name": "second", "auto_adds": [{ "kind": "folder", "value": "~/work/deep" }], "allow": ["two"] },
          { "name": "shallow", "projects_folder": "~/work", "allow": ["three"] }
        ],
        "lists": {
          "one": { "restricted": true, "items": ["mcp:notes"] },
          "two": { "restricted": true, "items": ["agent:review"] },
          "three": { "restricted": true, "items": ["extension:tracing"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [
          { "name": "first", "projects_folder": "~/work/deep", "allow": ["one"] },
          { "name": "second", "auto_adds": [{ "kind": "folder", "value": "~/work/deep" }], "allow": ["two"] },
          { "name": "shallow", "projects_folder": "~/work", "allow": ["three"] }
        ],
        "lists": {
          "one": { "restricted": true, "items": ["mcp:notes"] },
          "two": { "restricted": true, "items": ["agent:review"] },
          "three": { "restricted": true, "items": ["extension:tracing"] }
        }
      },
      "expect": [
        ["one", "mcp:notes", "opened", "~/work/deep/app"],
        ["two", "agent:review", "opened", "~/work/deep/app"]
      ]
    },
    {
      "name": "Other by hand keeps automatic denies and loses all allows",
      "projects": [{ "key": "~/work/app", "remotes": ["git@github.com:acme/app.git"] }],
      "before": {
        "version": 2,
        "placements": { "~/work/app": "manual" },
        "spheres": [
          { "name": "manual", "deny": ["wide"] },
          { "name": "work", "projects_folder": "~/work", "allow": ["private"], "deny": ["folder"] },
          { "name": "remote", "auto_adds": [{ "kind": "remote", "value": "github.com/acme/*" }], "deny": ["git"] }
        ],
        "lists": {
          "wide": { "items": ["agent:private", "tool:write", "tool:read", "mcp:wiki"] },
          "private": { "restricted": true, "items": ["agent:private"] },
          "folder": { "items": ["tool:write"] },
          "git": { "items": ["mcp:wiki"] }
        }
      },
      "after": {
        "version": 2,
        "placements": { "~/work/app": null },
        "spheres": [
          { "name": "manual", "deny": ["wide"] },
          { "name": "work", "projects_folder": "~/work", "allow": ["private"], "deny": ["folder"] },
          { "name": "remote", "auto_adds": [{ "kind": "remote", "value": "github.com/acme/*" }], "deny": ["git"] }
        ],
        "lists": {
          "wide": { "items": ["agent:private", "tool:write", "tool:read", "mcp:wiki"] },
          "private": { "restricted": true, "items": ["agent:private"] },
          "folder": { "items": ["tool:write"] },
          "git": { "items": ["mcp:wiki"] }
        }
      },
      "expect": [["wide", "tool:read", "opened", "~/work/app"]]
    },
    {
      "name": "wildcards depend on kind and provider matches can take models",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "allow": ["named"], "deny": ["patterns"] }],
        "lists": {
          "patterns": { "restricted": true, "items": [
            "model:other/*", "provider:ac*", "tool:pub*", "tool:read\\*",
            "skill:send-*", "skill:ship-[ab]?", "mcp:notion", "agent:review", "extension:trace",
            "mcp:notio?", "agent:re[xy]", "extension:tra?e"
          ] },
          "named": { "restricted": true, "items": [
            "model:other/chat", "model:acme/chat", "provider:acme", "provider:Acme", "tool:publish", "tool:readme",
            "skill:send-*", "skill:ship-[ab]?",
            "tool:read\\*", "skill:send-it", "skill:ship-a1", "skill:ship-c1", "mcp:notion", "mcp:notiox",
            "agent:review", "agent:rex", "extension:trace", "extension:traXe"
          ] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "allow": ["named"] }],
        "lists": {
          "patterns": { "restricted": true, "items": [
            "model:other/*", "provider:ac*", "tool:pub*", "tool:read\\*",
            "skill:send-*", "skill:ship-[ab]?", "mcp:notion", "agent:review", "extension:trace",
            "mcp:notio?", "agent:re[xy]", "extension:tra?e"
          ] },
          "named": { "restricted": true, "items": [
            "model:other/chat", "model:acme/chat", "provider:acme", "provider:Acme", "tool:publish", "tool:readme",
            "skill:send-*", "skill:ship-[ab]?",
            "tool:read\\*", "skill:send-it", "skill:ship-a1", "skill:ship-c1", "mcp:notion", "mcp:notiox",
            "agent:review", "agent:rex", "extension:trace", "extension:traXe"
          ] }
        }
      },
      "expect": [
        ["patterns", "agent:review", "opened", "~/work/app"],
        ["patterns", "extension:trace", "opened", "~/work/app"],
        ["patterns", "mcp:notion", "opened", "~/work/app"],
        ["patterns", "model:acme/chat", "opened", "~/work/app"],
        ["patterns", "model:other/*", "uncertain", "~/work/app"],
        ["patterns", "model:other/chat", "opened", "~/work/app"],
        ["patterns", "provider:ac*", "uncertain", "~/work/app"],
        ["patterns", "provider:acme", "opened", "~/work/app"],
        ["patterns", "skill:send-*", "uncertain", "~/work/app"],
        ["patterns", "skill:send-it", "opened", "~/work/app"],
        ["patterns", "skill:ship-[ab]?", "uncertain", "~/work/app"],
        ["patterns", "tool:pub*", "uncertain", "~/work/app"],
        ["patterns", "tool:publish", "opened", "~/work/app"],
        ["patterns", "tool:read\\*", "opened", "~/work/app"]
      ]
    },
    {
      "name": "only a skill glob needs the same text in an allowed list",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["narrow"] }],
        "lists": {
          "narrow": { "restricted": true, "items": ["tool:read-*", "skill:ship-[ab]?"] },
          "wide": { "restricted": true, "items": ["tool:*", "skill:*"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "allow": ["wide"] }],
        "lists": {
          "narrow": { "restricted": true, "items": ["tool:read-*", "skill:ship-[ab]?"] },
          "wide": { "restricted": true, "items": ["tool:*", "skill:*"] }
        }
      },
      "expect": [
        ["narrow", "tool:read-*", "uncertain", "~/work/app"]
      ],
      "probes": [
        { "key": "~/work/app", "item": "skill:ship-a1", "was": "deny", "now": "restricted" },
        { "key": "~/work/app", "item": "tool:read-log", "was": "deny", "now": "allow" }
      ]
    },
    {
      "name": "a routed model allow can overlap a provider deny",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["deny"], "allow": ["route"] }],
        "lists": {
          "deny": { "items": ["provider:ac*", "provider:z*"] },
          "providers": { "restricted": true, "items": ["provider:*"] },
          "route": { "restricted": true, "items": ["model:acme/*@mirror"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "allow": ["route"] }],
        "lists": {
          "deny": { "items": ["provider:ac*", "provider:z*"] },
          "providers": { "restricted": true, "items": ["provider:*"] },
          "route": { "restricted": true, "items": ["model:acme/*@mirror"] }
        }
      },
      "expect": [["deny", "provider:ac*", "uncertain", "~/work/app"]],
      "probes": [
        { "key": "~/work/app", "item": "model:acme/chat@mirror", "was": "deny", "now": "allow" },
        { "key": "~/work/app", "item": "model:zeta/chat@mirror", "was": "deny", "now": "restricted" }
      ]
    },
    {
      "name": "each item keeps only the keys of projects where it opens",
      "projects": [{ "key": "~/left/app" }, { "key": "~/right/app" }],
      "before": {
        "version": 2,
        "spheres": [
          { "name": "left", "projects_folder": "~/left", "deny": ["both"] },
          { "name": "right", "projects_folder": "~/right", "deny": ["both"] }
        ],
        "lists": {
          "both": { "items": ["tool:one", "tool:two"] },
          "one": { "items": ["tool:one"] },
          "two": { "items": ["tool:two"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [
          { "name": "left", "projects_folder": "~/left", "deny": ["two"] },
          { "name": "right", "projects_folder": "~/right", "deny": ["one"] }
        ],
        "lists": {
          "both": { "items": ["tool:one", "tool:two"] },
          "one": { "items": ["tool:one"] },
          "two": { "items": ["tool:two"] }
        }
      },
      "expect": [
        ["both", "tool:one", "opened", "~/left/app"],
        ["both", "tool:two", "opened", "~/right/app"]
      ]
    },
    {
      "name": "allowing the same glob does not name a concrete item",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["kept"] }],
        "lists": {
          "kept": { "restricted": true, "items": ["model:acme/*", "provider:ex*", "skill:ship-[ab]?", "tool:read-*"] },
          "opens": { "restricted": true, "items": ["model:acme/*", "provider:ex*", "skill:ship-[ab]?", "tool:read-*"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "allow": ["opens"] }],
        "lists": {
          "kept": { "restricted": true, "items": ["model:acme/*", "provider:ex*", "skill:ship-[ab]?", "tool:read-*"] },
          "opens": { "restricted": true, "items": ["model:acme/*", "provider:ex*", "skill:ship-[ab]?", "tool:read-*"] }
        }
      },
      "expect": [
        ["kept", "model:acme/*", "uncertain", "~/work/app"],
        ["kept", "provider:ex*", "uncertain", "~/work/app"],
        ["kept", "skill:ship-[ab]?", "uncertain", "~/work/app"],
        ["kept", "tool:read-*", "uncertain", "~/work/app"]
      ],
      "probes": [
        { "key": "~/work/app", "item": "model:acme/chat", "was": "deny", "now": "allow" },
        { "key": "~/work/app", "item": "provider:example", "was": "deny", "now": "allow" },
        { "key": "~/work/app", "item": "skill:ship-b1", "was": "deny", "now": "allow" },
        { "key": "~/work/app", "item": "tool:read-log", "was": "deny", "now": "allow" }
      ]
    },
    {
      "name": "the check includes new item text and groups projects by the old deny",
      "projects": [{ "key": "~/work/z" }, { "key": "~/outside" }, { "key": "~/work/a" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["old"] }],
        "lists": { "old": { "items": ["tool:pub*"] } }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work" }],
        "lists": { "new": { "items": ["tool:publish"] } }
      },
      "expect": [
        ["old", "tool:pub*", "uncertain", "~/work/a", "~/work/z"],
        ["old", "tool:publish", "opened", "~/work/a", "~/work/z"]
      ]
    },
    {
      "name": "overlapping globs can open an item that no list names",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["build"], "allow": ["prod"] }],
        "lists": {
          "build": { "items": ["tool:build-*"] },
          "tools": { "restricted": true, "items": ["tool:*"] },
          "prod": { "restricted": true, "items": ["tool:*-prod"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "allow": ["prod"] }],
        "lists": {
          "build": { "items": ["tool:build-*"] },
          "tools": { "restricted": true, "items": ["tool:*"] },
          "prod": { "restricted": true, "items": ["tool:*-prod"] }
        }
      },
      "expect": [["build", "tool:build-*", "uncertain", "~/work/app"]],
      "probes": [
        { "key": "~/work/app", "item": "tool:build-prod", "was": "deny", "now": "allow" },
        { "key": "~/work/app", "item": "tool:build-debug", "was": "deny", "now": "restricted" }
      ]
    },
    {
      "name": "conflicting fixed ends prove globs cannot overlap",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["dev"], "allow": ["prod"] }],
        "lists": {
          "dev": { "items": ["tool:build-dev-*", "tool:push-*-stage", "tool:build\\*-debug*"] },
          "tools": { "restricted": true, "items": ["tool:*"] },
          "prod": { "restricted": true, "items": ["tool:build-prod-*", "tool:push-*-prod", "tool:buildX-debug*"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "allow": ["prod"] }],
        "lists": {
          "dev": { "items": ["tool:build-dev-*", "tool:push-*-stage", "tool:build\\*-debug*"] },
          "tools": { "restricted": true, "items": ["tool:*"] },
          "prod": { "restricted": true, "items": ["tool:build-prod-*", "tool:push-*-prod", "tool:buildX-debug*"] }
        }
      },
      "expect": [],
      "probes": [
        { "key": "~/work/app", "item": "tool:build-dev-x", "was": "deny", "now": "restricted" },
        { "key": "~/work/app", "item": "tool:push-x-stage", "was": "deny", "now": "restricted" },
        { "key": "~/work/app", "item": "tool:build\\*-debug-x", "was": "deny", "now": "restricted" }
      ]
    },
    {
      "name": "a wider deny proves a lifted glob still closed",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["narrow", "wide"] }],
        "lists": { "narrow": { "items": ["tool:build-prod-*"] }, "wide": { "items": ["tool:build-*"] } }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["wide"] }],
        "lists": { "narrow": { "items": ["tool:build-prod-*"] }, "wide": { "items": ["tool:build-*"] } }
      },
      "expect": [],
      "probes": [{ "key": "~/work/app", "item": "tool:build-prod-arm", "was": "deny", "now": "deny" }]
    },
    {
      "name": "a model deny matches the plain name of a routed model",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["deny"], "allow": ["route"] }],
        "lists": {
          "deny": { "items": ["model:orchid/chat"] },
          "models": { "restricted": true, "items": ["model:orchid/*"] },
          "route": { "restricted": true, "items": ["model:orchid/chat@mirror"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "allow": ["route"] }],
        "lists": {
          "deny": { "items": ["model:orchid/chat"] },
          "models": { "restricted": true, "items": ["model:orchid/*"] },
          "route": { "restricted": true, "items": ["model:orchid/chat@mirror"] }
        }
      },
      "expect": [
        ["deny", "model:orchid/chat", "uncertain", "~/work/app"],
        ["deny", "model:orchid/chat@mirror", "opened", "~/work/app"]
      ]
    },
    {
      "name": "skill backspace escape is not an escaped literal b",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["plain", "escaped"] }],
        "lists": {
          "plain": { "items": ["skill:foobar*"] },
          "escaped": { "items": ["skill:foo\\bar*"] },
          "named": { "items": ["skill:foobar-prod"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["escaped"] }],
        "lists": {
          "plain": { "items": ["skill:foobar*"] },
          "escaped": { "items": ["skill:foo\\bar*"] },
          "named": { "items": ["skill:foobar-prod"] }
        }
      },
      "expect": [
        ["plain", "skill:foobar*", "uncertain", "~/work/app"]
      ],
      "probes": [{ "key": "~/work/app", "item": "skill:foo\u0008ar-prod", "was": "deny", "now": "deny" }]
    },
    {
      "name": "a negated star does not cover a negated question mark",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["question", "star"] }],
        "lists": {
          "question": { "items": ["skill:!private?"] },
          "star": { "items": ["skill:!private*"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["star"] }],
        "lists": {
          "question": { "items": ["skill:!private?"] },
          "star": { "items": ["skill:!private*"] }
        }
      },
      "expect": [["question", "skill:!private?", "uncertain", "~/work/app"]],
      "probes": [
        { "key": "~/work/app", "item": "skill:privateab", "was": "deny", "now": "unlisted" },
        { "key": "~/work/app", "item": "skill:public", "was": "deny", "now": "deny" }
      ]
    },
    {
      "name": "an escaped skill name stays literal in disabledExtensions",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["plain", "escaped"] }],
        "lists": {
          "plain": { "items": ["skill:release-notes"] },
          "escaped": { "items": ["skill:release\\-notes"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["escaped"] }],
        "lists": {
          "plain": { "items": ["skill:release-notes"] },
          "escaped": { "items": ["skill:release\\-notes"] }
        }
      },
      "expect": [["plain", "skill:release-notes", "uncertain", "~/work/app"]],
      "probes": [{ "key": "~/work/app", "item": "skill:release-notes", "was": "deny", "now": "unlisted" }]
    },
    {
      "name": "a three-star skill glob does not cover a globstar",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["recursive", "flat"] }],
        "lists": {
          "recursive": { "items": ["skill:flow/**"] },
          "flat": { "items": ["skill:flow/***"] },
          "named": { "items": ["skill:flow/team/send"] }
        }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "deny": ["flat"] }],
        "lists": {
          "recursive": { "items": ["skill:flow/**"] },
          "flat": { "items": ["skill:flow/***"] },
          "named": { "items": ["skill:flow/team/send"] }
        }
      },
      "expect": [
        ["recursive", "skill:flow/**", "uncertain", "~/work/app"],
        ["recursive", "skill:flow/team/send", "opened", "~/work/app"]
      ],
      "probes": [{ "key": "~/work/app", "item": "skill:flow/send", "was": "deny", "now": "deny" }]
    },
    {
      "name": "unknown remotes name the possibly lifted deny for each checkout",
      "projects": [
        { "root": "~/checkouts/b", "key": "~/work/app", "incomplete": true },
        { "root": "~/checkouts/a", "key": "~/work/app", "incomplete": true }
      ],
      "before": {
        "version": 2,
        "spheres": [
          { "name": "remote", "auto_adds": [{ "kind": "remote", "value": "github.com/acme/*" }], "deny": ["gate"] },
          { "name": "retains", "auto_adds": [{ "kind": "remote", "value": "github.com/acme/*" }], "deny": ["keep"] }
        ],
        "lists": { "gate": { "items": ["tool:publish"] }, "keep": { "items": ["tool:keep"] } }
      },
      "after": {
        "version": 2,
        "spheres": [
          { "name": "remote", "deny": ["gate"] },
          { "name": "retains", "auto_adds": [{ "kind": "remote", "value": "github.com/acme/*" }], "deny": ["keep"] }
        ],
        "lists": { "gate": { "items": ["tool:publish"] }, "keep": { "items": ["tool:keep"] } }
      },
      "expect": [],
      "unknown": [
        { "root": "~/checkouts/a", "lists": [{ "list": "gate", "patterns": ["tool:publish"] }] },
        { "root": "~/checkouts/b", "lists": [{ "list": "gate", "patterns": ["tool:publish"] }] }
      ],
      "probes": [
        { "root": "~/checkouts/a", "key": "~/work/app", "item": "tool:publish", "remotes": ["git@github.com:acme/app.git"], "was": "deny", "now": "unlisted" },
        { "root": "~/checkouts/b", "key": "~/work/app", "item": "tool:publish", "remotes": ["git@github.com:acme/app.git"], "was": "deny", "now": "unlisted" },
        { "root": "~/checkouts/a", "key": "~/work/app", "item": "tool:publish", "remotes": [], "was": "unlisted", "now": "unlisted" },
        { "root": "~/checkouts/a", "key": "~/work/app", "item": "tool:keep", "remotes": ["git@github.com:acme/app.git"], "was": "deny", "now": "deny" }
      ]
    },
    {
      "name": "a retry with a new deny item changes the unknown checkout results",
      "projects": [
        { "root": "~/checkouts/b", "key": "~/work/app", "incomplete": true },
        { "root": "~/checkouts/a", "key": "~/work/app", "incomplete": true }
      ],
      "before": {
        "version": 2,
        "spheres": [
          { "name": "remote", "auto_adds": [{ "kind": "remote", "value": "github.com/acme/*" }], "deny": ["gate"] },
          { "name": "retains", "auto_adds": [{ "kind": "remote", "value": "github.com/acme/*" }], "deny": ["keep"] }
        ],
        "lists": { "gate": { "items": ["tool:upload", "tool:publish"] }, "keep": { "items": ["tool:keep"] } }
      },
      "after": {
        "version": 2,
        "spheres": [
          { "name": "remote", "deny": ["gate"] },
          { "name": "retains", "auto_adds": [{ "kind": "remote", "value": "github.com/acme/*" }], "deny": ["keep"] }
        ],
        "lists": { "gate": { "items": ["tool:upload", "tool:publish"] }, "keep": { "items": ["tool:keep"] } }
      },
      "expect": [],
      "unknown": [
        { "root": "~/checkouts/a", "lists": [{ "list": "gate", "patterns": ["tool:publish", "tool:upload"] }] },
        { "root": "~/checkouts/b", "lists": [{ "list": "gate", "patterns": ["tool:publish", "tool:upload"] }] }
      ],
      "probes": [
        { "root": "~/checkouts/a", "key": "~/work/app", "item": "tool:publish", "remotes": ["git@github.com:acme/app.git"], "was": "deny", "now": "unlisted" },
        { "root": "~/checkouts/b", "key": "~/work/app", "item": "tool:publish", "remotes": ["git@github.com:acme/app.git"], "was": "deny", "now": "unlisted" },
        { "root": "~/checkouts/a", "key": "~/work/app", "item": "tool:upload", "remotes": ["git@github.com:acme/app.git"], "was": "deny", "now": "unlisted" },
        { "root": "~/checkouts/b", "key": "~/work/app", "item": "tool:upload", "remotes": ["git@github.com:acme/app.git"], "was": "deny", "now": "unlisted" },
        { "root": "~/checkouts/a", "key": "~/work/app", "item": "tool:upload", "remotes": [], "was": "unlisted", "now": "unlisted" }
      ]
    },
    {
      "name": "deleting a placement sphere names the deny of an unresolved primary",
      "projects": [{ "root": "~/checkouts/app", "key": "~/checkouts/app", "identity_incomplete": true, "remotes": [] }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "placed", "deny": ["gate"] }],
        "placements": { "~/primary/app": "placed" },
        "lists": { "gate": { "items": ["tool:publish"] } }
      },
      "after": {
        "version": 2,
        "spheres": [],
        "lists": { "gate": { "items": ["tool:publish"] } }
      },
      "expect": [],
      "unknown": [{ "root": "~/checkouts/app", "lists": [{ "list": "gate", "patterns": ["tool:publish"] }] }],
      "probes": [
        { "root": "~/checkouts/app", "key": "~/primary/app", "item": "tool:publish", "was": "deny", "now": "unlisted" }
      ]
    },
    {
      "name": "a retry with an added placement deny names the new pattern",
      "projects": [{ "root": "~/checkouts/app", "key": "~/checkouts/app", "identity_incomplete": true, "remotes": [] }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "placed", "deny": ["gate"] }],
        "placements": { "~/primary/app": "placed" },
        "lists": { "gate": { "items": ["tool:upload", "tool:publish"] } }
      },
      "after": {
        "version": 2,
        "spheres": [],
        "lists": { "gate": { "items": ["tool:upload", "tool:publish"] } }
      },
      "expect": [],
      "unknown": [{ "root": "~/checkouts/app", "lists": [{ "list": "gate", "patterns": ["tool:publish", "tool:upload"] }] }],
      "probes": [
        { "root": "~/checkouts/app", "key": "~/primary/app", "item": "tool:publish", "was": "deny", "now": "unlisted" },
        { "root": "~/checkouts/app", "key": "~/primary/app", "item": "tool:upload", "was": "deny", "now": "unlisted" }
      ]
    },
    {
      "name": "unresolved identity can reach projects folders and folder auto-adds",
      "projects": [{ "root": "~/checkouts/app", "key": "~/checkouts/app", "identity_incomplete": true, "remotes": [] }],
      "before": {
        "version": 2,
        "spheres": [
          { "name": "folder", "projects_folder": "~/primary", "deny": ["publish"] },
          { "name": "auto", "auto_adds": [{ "kind": "folder", "value": "~/primary" }], "deny": ["upload"] },
          { "name": "keep", "projects_folder": "~/primary", "deny": ["keep"] }
        ],
        "lists": { "publish": { "items": ["tool:publish"] }, "upload": { "items": ["tool:upload"] }, "keep": { "items": ["tool:keep"] } }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "keep", "projects_folder": "~/primary", "deny": ["keep"] }],
        "lists": { "publish": { "items": ["tool:publish"] }, "upload": { "items": ["tool:upload"] }, "keep": { "items": ["tool:keep"] } }
      },
      "expect": [],
      "unknown": [
        { "root": "~/checkouts/app", "lists": [
          { "list": "publish", "patterns": ["tool:publish"] },
          { "list": "upload", "patterns": ["tool:upload"] }
        ] }
      ],
      "probes": [
        { "root": "~/checkouts/app", "key": "~/primary/app", "item": "tool:publish", "was": "deny", "now": "unlisted" },
        { "root": "~/checkouts/app", "key": "~/primary/app", "item": "tool:upload", "was": "deny", "now": "unlisted" },
        { "root": "~/checkouts/app", "key": "~/primary/app", "item": "tool:keep", "was": "deny", "now": "deny" }
      ]
    },
    {
      "name": "a new active placement can shadow a retained unresolved primary placement",
      "projects": [{ "root": "~/checkouts/app", "key": "~/checkouts/app", "identity_incomplete": true, "remotes": [] }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "placed", "deny": ["gate"] }],
        "placements": { "~/primary/app": "placed" },
        "lists": { "gate": { "items": ["tool:publish"] } }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "placed", "deny": ["gate"] }],
        "placements": { "~/primary/app": "placed", "~/checkouts/app": null },
        "lists": { "gate": { "items": ["tool:publish"] } }
      },
      "expect": [],
      "unknown": [{ "root": "~/checkouts/app", "lists": [{ "list": "gate", "patterns": ["tool:publish"] }] }],
      "probes": [
        { "root": "~/checkouts/app", "key": "~/primary/app", "item": "tool:publish", "was": "deny", "now": "unlisted" }
      ]
    },
    {
      "name": "unknown remotes cannot lift a deny in an unrelated folder or placement",
      "projects": [{ "key": "~/work/app", "incomplete": true }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "other", "projects_folder": "~/elsewhere", "deny": ["gate"] }],
        "placements": { "~/different/app": "other" },
        "lists": { "gate": { "items": ["tool:publish"] } }
      },
      "after": {
        "version": 2,
        "spheres": [],
        "lists": { "gate": { "items": ["tool:publish"] } }
      },
      "expect": [],
      "probes": [{ "key": "~/work/app", "item": "tool:publish", "was": "unlisted", "now": "unlisted" }]
    },
    {
      "name": "an incomplete record is safe when no sphere denies any item",
      "projects": [{ "key": "~/work/app", "identity_incomplete": true, "incomplete": true }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work" }]
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work" }],
        "placements": { "~/work/app": "work" }
      },
      "expect": [],
      "probes": [{ "key": "~/work/app", "item": "tool:publish", "was": "unlisted", "now": "unlisted" }]
    },
    {
      "name": "an unresolved policy folder can hold a checkout with known facts",
      "policy_paths_unknown": true,
      "projects": [{ "key": "~/work/app", "remotes": [] }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work-link", "deny": ["gate"] }],
        "lists": { "gate": { "items": ["tool:publish"] } }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work-link" }],
        "lists": { "gate": { "items": ["tool:publish"] } }
      },
      "expect": [],
      "unknown": [{ "root": "~/work/app", "lists": [{ "list": "gate", "patterns": ["tool:publish"] }] }],
      "probes": [
        { "root": "~/work/app", "key": "~/work-link/app", "item": "tool:publish", "was": "deny", "now": "unlisted" }
      ]
    },
    {
      "name": "an allow without a deny does not ask",
      "projects": [{ "key": "~/work/app" }],
      "before": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work" }],
        "lists": { "private": { "restricted": true, "items": ["mcp:notion"] } }
      },
      "after": {
        "version": 2,
        "spheres": [{ "name": "work", "projects_folder": "~/work", "allow": ["private"] }],
        "lists": { "private": { "restricted": true, "items": ["mcp:notion"] } }
      },
      "expect": [],
      "probes": [{ "key": "~/work/app", "item": "mcp:notion", "was": "restricted", "now": "allow" }]
    }
  ]
}
]==],
}
