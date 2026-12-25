---
name: spheres-kit
description: "Use when a task asks which skills, rules, agents, MCP servers or extensions an omp session gets, or asks to add, move, turn off or remove one: Simul spheres, bundles, Learned, lists and denies, and the `simul which`, `simul why` and `simul kit` commands. Also use before you write a new skill or rule file, to pick the folder that gives it the right reach."
---

# Spheres and Kit: what agents get

The Spheres extension of Simul decides what each omp session gets. It reads the spheres file at session start. Kit (the Kit page in Simul, and `simul kit`) shows the result and makes the changes.

Never keep a list of skills or their paths in a file. Such a list goes out of date. Ask the commands below each time.

## Words

- **Sphere:** a named group of project folders, for example `life` or `dev`. A folder can be in more than one sphere. A folder in no sphere is in **Other**.
- **Bundle:** a folder with `skills/`, `rules/`, `agents/`, `commands/` and MCP files. A sphere gets the `.agents` folder of its projects folder, its extra `bundles`, and the bundles of the spheres in its **Also use**.
- **Global:** the omp agent folder (`~/.omp/agent`). Every session gets it.
- **Learned:** `~/.omp/agent/managed-skills`. `learn` and `manage_skill` write there. Every session gets it. Kit can move a learned skill out of this folder or delete it.
- **Shelf:** a bundle that no sphere gets. **Move to… › Shelf** puts an item there. **Delete** sends an item directly to the Trash.
- **Spheres:** this skill's own bundle. Spheres ships it and a release updates it. Do not edit it.
- **Lists:** named groups of items such as `skill:NAME`, `rule:NAME`, `mcp:NAME`, `agent:NAME`, `tool:NAME` or `model:PROVIDER/ID`. A sphere's `deny` closes the items of a list; `allow` opens items of a restricted list.

## Read before you change

| Question | Command |
| --- | --- |
| Which spheres hold this folder, and which lists apply? | `simul which PATH`, `simul explain PATH` |
| Which spheres exist? | `simul list` |
| What does this session get? | `/why` in the session (the user types it) |
| What does a new session in a folder get? | `simul why DIR` (starts and stops its own omp; slow) |
| Every bundle and item, with owners and notices | `simul kit scan --json` |
| What omp loads for one sphere or project | `simul kit discover --sphere NAME [--project DIR] --json` |

Useful filters on `simul kit scan --json`:

```sh
simul kit scan --json | jq -c '.bundles[] | {kind, path, spheres}'
simul kit scan --json | jq -c '.items[] | select(.kind == "skill") | {name, path, bundle, owner: .owner.kind, writable: .owner.writable}'
simul kit scan --json | jq -r '.notices[] | select(.kind) | "\(.kind)\t\(.message)"'
simul kit scan --json | jq -r '.policyFile'
```

## Pick the folder for a new item

Put each item where only the projects that need it get it.

| Who needs it | Folder |
| --- | --- |
| One project | `.agents/skills/` (or `rules/`, `agents/`) in that project |
| Every project in one sphere | `.agents/` in the sphere's projects folder (from `simul list`) |
| Some spheres | a bundle that those spheres name in `bundles` or reach through **Also use** |
| Every session | Global, through its owner (often chezmoi) |

`learn` and `manage_skill` always write to Learned. Kit then offers to move a learned skill to the sphere where omp learned it (`Learned in projects in NAME`).

Before you write a new file in a bundle by hand, read the bundle's `owner` in `simul kit scan --json`:

- `git`: edit the file, then commit in that repository.
- `chezmoi`: edit the chezmoi source, not the target.
- `kit` or `consented`: Kit writes there; write the file, or move an existing item with `simul kit plan`.
- `writable: false`: do not edit. Tell the user who owns it (the `reason` field).

## Change through Kit

Kit previews every change, writes it with a journal and can undo it. Use it for moves, removals, denies and new bundles. A change alters what many sessions get: show the preview to the user and get a yes before you apply it.

1. Write the request as JSON and plan it: `echo '{"op": "move", "path": "/abs/skills/x/SKILL.md", "destination": "/abs/@life/.agents"}' | simul kit plan -`
2. Read the reply: `before`, `after`, `reach`, `lostReach`, `loses`, `shadowing` and `warnings`. For a move, a remove or a delete, `loses` names each sphere that loses items. For a deny, read `reach`. Tell the user what changes.
3. Apply only after the user agrees: `simul kit apply ID EFFECT --yes`, with the `id` and `effect` from the plan.
4. To reverse it: `simul kit undo ID --yes`.

`simul kit --help` lists every `op` and its fields. Common ones:

| Change | Request |
| --- | --- |
| Move an item to a bundle | `{"op": "move", "path": FILE, "destination": BUNDLE}`; add `"name"` when the file holds more than one item |
| Move a learned skill to a sphere | `simul kit move-learned --skill NAME --sphere NAME --json` |
| Put an item on the Shelf | `{"op": "remove", "path": FILE}` |
| Send an item to the Trash | `{"op": "delete", "path": FILE, "name": NAME}` |
| Deny an item in one sphere | `{"op": "deny", "path": FILE, "spheres": [NAME]}` (`lift` reverses it) |
| Deny an item in one project | `{"op": "deny", "path": FILE, "inProjects": [DIR]}` (`lift` with the same field reverses it) |
| Make a bundle | `{"op": "new-bundle", "destination": FOLDER, "spheres": [NAME]}`; with a Kit folder, `"name"` instead of `"destination"` |

Paths are absolute. For `move`, `destination` is a bundle `path` from the scan, of kind `sphere` or `global`.

If the plan refuses, read its message. Kit refuses a source it cannot write, and asks for consent the first time it writes a plain folder (`simul kit consent`). Do not work around a refusal by hand.

## Change the spheres file

Prefer Kit requests. A new allow has the request `allow`, and a bundle for a sphere has `attach-bundle`. For a change that Kit has no request for, such as a sphere's `also_use`, use `simul edit`. It checks the text and writes only when the file `owner` is `"tools"`. From a script, set `VISUAL=` and set `EDITOR` to a program that rewrites the file named by its first argument. `docs/reference/spheres-file.md` in the Simul repository is the format.

## When a change takes effect

A new session gets the change. A running session keeps what it started with. Tell the user to restart sessions that need it. Check the result with `simul why DIR` or `/why`.
