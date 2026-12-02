# Agent areas in omp

Use the agent areas extension to give omp the tools and settings for the
folder where a session starts. You can use the same areas to
[choose what Simul shows](areas-and-focus.md).

## Install

You need Bun and omp on `PATH`. Set `release_dir` as in
[Install a packaged release](../install.md#install-a-packaged-release).

1. Run `sh "$release_dir/agent-areas/install.sh"`.
2. Run `agent-areas doctor` and check for `ok`.
3. Restart your omp sessions to load the extension.

The installer links `agent-areas.ts` into `~/.omp/agent/extensions`, or
into `extensions` under `PI_CODING_AGENT_DIR` if you set it. For a named
omp profile, set `OMP_EXTENSIONS_DIR` to that profile's folder, such as
`~/.omp/profiles/work/agent/extensions`, when you run the installer.
The installer puts the `agent-areas` command in `~/.local/bin`. Set
`AGENT_AREAS_BIN_DIR` to choose another folder. Add that folder to `PATH`
if your shell cannot find the command.

To remove both links, run `sh "$release_dir/agent-areas/install.sh" --remove`
with the same folder settings. Then restart omp.

## Use one areas file

By default, the extension and the command read
`~/.config/agent-areas/areas.json`. Simul uses `~/.config/simul/areas.json`.
Both use [the same format](../reference/areas-file.md).

To share Simul's file, make the `agent-areas` path a symbolic link to it.
If a file already exists at the `agent-areas` path, keep any entries you
want in Simul's file and move the original out of the way first.

```sh
config_dir=${XDG_CONFIG_HOME:-$HOME/.config}
mkdir -p "$config_dir/agent-areas"
ln -s "$config_dir/simul/areas.json" "$config_dir/agent-areas/areas.json"
```

This shares the areas file only. To write a focus file for Simul, see
[Use another tool](areas-and-focus.md#use-another-tool).

## What a session gets

At the start of an omp session, every area that matches the folder can
supply a bundle and settings. A bundle can hold skills, agents, commands,
rules, prompts, and MCP servers. omp uses `.agents` in the area's projects
folder if it exists. Use `bundles` to add other bundle folders. An area
without a projects folder has no default bundle.

An area's `settings` keys are omp setting names. When several areas match,
array settings combine without duplicates. Record settings combine by key,
and for a key named by several areas, the first area wins. For any other
setting, the first area that sets it wins. The deepest areas come first,
and ties use areas file order. omp skips unknown settings and settings
that can select a model, change credentials, or send text to another service.

Use `remove` to disable items by name. Use `skill:NAME`, `agent:NAME`,
`mcp:NAME` or `extension-module:NAME`. A wildcard in a skill name can match
more than one skill. An extension module that omp already loaded stays active.

To limit where omp uses a model, name a list in `restricted` and give that
list a `models` array. A pattern matches `provider/model`, and `*` matches
any text. An area's `allow` names restricted lists it can use. Only the
deepest matching areas supply allowances. An area's `deny` names entries
in the top-level `deny` map, which can match `models` or name
`disabledProviders`. A deny from any matching area wins over an allowance.
See [the areas file example](../reference/areas-file.md#2-the-areas-file).

The extension is a guard rail for an honest agent. It does not isolate
the session. See [Known limits](../reference/limits.md#agent-areas-in-omp).

### What changes during a session

When a tool names an existing path in another area, omp checks the rules
before the tool runs. This check is a **touch**. The session keeps only the
allowances that the path also has and adds the path's denials. A touch never
adds an allowance or removes a denial. A path outside all areas, a missing
path, and a path in an attached bundle do not change the policy.

omp switches a blocked model before the tool runs. If omp cannot switch
to an allowed model, it refuses the tool call. Use `/why` in omp to see the
areas, bundles, settings and model restrictions in force for that session.

An omp subagent inherits the main session's bundles, settings, rules and
current model restrictions. Its own folder cannot broaden them. If its
requested model is blocked, omp tries an allowed model for its role. If
that fails, omp refuses to open the subagent.

### Change the areas for one launch

Set `AGENT_AREAS` on the command line to change which areas supply bundles,
settings and `remove` for that omp launch. For example:

```sh
AGENT_AREAS='+papers,-source' omp
```

Use `+NAME` to add an area, `-NAME` to drop it, or `none` to clear the list.
Separate the entries with commas or spaces. omp applies them from left to
right. omp keeps denials from every area that matches the start folder,
even if you drop the area. An area that does not match the start folder
adds denials only if it remains in the final list. Adding an area cannot
add allowances. Dropping an area can remove its allowances. An area at a
shallower depth cannot supply allowances in their place.

## The `agent-areas` command

| Command | What it does |
| --- | --- |
| `agent-areas which PATH` | Lists the matching areas and the `allow` and `deny` names for that path. |
| `agent-areas explain PATH` | Shows which paths matched, their depth, and why each allowance and denial applies. |
| `agent-areas list` | Lists every area and its folders. |
| `agent-areas focus get` | Shows the current view, mode and known mode names from the command's focus file. |
| `agent-areas focus set NAME...` | Selects the named areas directly. It refuses names that the areas file does not have. |
| `agent-areas focus clear` | Clears the direct choice so the current mode decides again. |
| `agent-areas focus mode NAME` | Sets the mode and ends a direct choice. Use `focus mode --clear` to clear the mode too. |
| `agent-areas edit` | Opens a copy of the areas file for you to edit. See [Edit the areas file](#edit-the-areas-file). |
| `agent-areas import` | Merges entries from omp's `domains.yml`. Use `--from FILE` for a different source or `--dry-run` to see the proposed result without writing. |
| `agent-areas why [DIR]` | Starts a fresh omp session in `DIR` (the current folder if omitted), prints its `/why` report, then closes it. Use `--models` to include model names. |
| `agent-areas doctor` | Checks that the extension loads in a temporary omp configuration. It makes no model call and uses neither your areas nor your omp settings. |

Use `--json` with `which`, `list`, `focus get` or `why` for JSON output.
For a focus mode, use repeated `--known NAME` options to set the list of
known names and repeated `--look NAME=SYMBOL,TINT` options to set their
looks. Use `--by TEXT` with `focus set`, `focus clear` or `focus mode` to
name the writer.

For the focus file fields, see [The focus](../reference/areas-file.md#4-the-focus).

### Edit the areas file

`agent-areas edit` uses `VISUAL` when it is set and nonempty. Otherwise it
uses `EDITOR`. To edit from a script, set `VISUAL=` and set `EDITOR` to a
program that rewrites the file it receives as its first argument.

The command checks the text and writes only to a file with `owner: "tools"`.
If no file exists, it starts with an empty areas file in the editor. An
unchanged edit does not create a file. Warnings do not stop a write.

| Exit code | Meaning |
| --- | --- |
| `0` | The command wrote the change, or there was no change to write. |
| `1` | The command refused the edit. If the editor ran, the last line on standard error names the copy with your text. |
| `2` | No editor was set, the editor failed, or the command could not complete. |
| `3` | The areas file lock stayed busy for two seconds. Try again later. |

Exit codes `1`, `2` and `3` leave the areas file unchanged. If another tool
writes the file while you edit, the command refuses your write and keeps
your text. See [Writing the areas file](../reference/areas-file.md#5-writing-the-areas-file).

## After an omp update

1. Run `agent-areas doctor`. Check for `ok`.
2. Run `agent-areas why DIR` in place of starting omp in a folder with an
   allowance. Replace `DIR` with that folder. Check the report for the
   areas and model restrictions you expect.

If either check fails, do not rely on the extension in that omp version.
