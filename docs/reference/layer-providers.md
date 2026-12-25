# Layer providers

Open the layers menu in [Projects](../guide/project-layers.md#layers) to see which layers you can turn on.
A layer provider is a program that gives Simul facts about project folders.
Turn on its chip to see those facts on project cards or on the layer's own card.
Open the chip's pen to choose where the facts appear.

To add your first provider:

1. Run the [TODO example](layer-provider-examples.md#example-todo-markers) to see the facts it returns.
2. Read [Provider requests and answers](layer-provider-contract.md) to see what Simul sends and accepts.
3. [Install the script](#install-a-provider) to add its chip to Projects.

To show more than counts, add [values and lists](layer-provider-values.md) or [items and actions](layer-provider-actions.md).
If your program runs on its own schedule, [write its answer to a file](#push-a-layer-through-a-file).
To help update paths during a folder move, see [Folder moves](layer-provider-contract.md#folder-moves).

## Install a provider

Layer providers do not work on Windows.
Install a program in your own configuration folder to add a chip to Projects.
Simul keeps your installation when it updates. You can see the facts on the [phone](../guide/phone.md).

1. Make `$XDG_CONFIG_HOME/simul/layers` if it does not exist. If `XDG_CONFIG_HOME` is unset or empty, use `~/.config/simul/layers`.
2. Put the program or a symbolic link to it in that folder. A script needs a `#!` line.
3. Make the program executable with `chmod +x` so Simul can run it.
4. Open the layers menu after the program answers. Its chip appears in the menu.
5. Select the chip to turn the layer on.

The provider's ID is its file name up to the first dot. For example, `ci.sh` has the ID `ci`.
Use at most 32 characters. Start with a lower-case letter or a digit.
Use lower-case letters, digits, `-` or `_` for the rest.
Simul reserves `agents`, `history`, `git`, `run`, `health`, `context`, `forge` and `repos`.

Simul looks for programs every 30 seconds and ignores folders.
It remembers which chips are on by ID. To take a provider out of Simul, delete its program or link from the layer folder.

## When Simul calls it

Check the chip and its facts in Projects to see whether a provider answers.
Simul calls the program for one of these purposes:

- **Describe.** Simul asks for the chip when it finds the program and again every 10 minutes. If the call fails, Simul tries again every 30 seconds. A describe answer updates the chip and leaves the facts in place. After you change the program, its new label or icon appears after the next describe call or run that succeeds.
- **Run.** Turn on the chip to ask for facts. Simul asks again when the requested folders change or the provider's `every` interval elapses. A provider can also run for missing counts while [**Forge**](layer-provider-contract.md#the-request) is on.
- **Refresh.** Choose a `refresh` action to ask for facts again. The new call waits until the current call for that provider ends and a slot is free. If no pane has the layer on and **Forge** needs no counts from it, Simul does not run it.

If a describe call fails, Simul takes the chip out of the layers menu until another describe call succeeds.
If a run fails, Simul keeps the last facts. Exit with a nonzero status when a read fails.
Simul logs the first failure of each kind in Tern's log under `simul host: layer provider …`.
Calls can also fail if they time out, produce more than 1 MiB, or return an answer that Simul refuses.

## Push a layer through a file

Simul does not read layer files on Windows.
Write a JSON file to show facts from a program that runs on its own schedule.
Simul reads the file without running the program.

1. Make `$XDG_STATE_HOME/simul/layers` if it does not exist. If `XDG_STATE_HOME` is unset or empty, use `~/.local/state/simul/layers`.
2. Write `<id>.json` there to add a chip. Use the same [ID rules](#install-a-provider) as for a program.
3. For an update, write to a temporary file in the same folder.
4. Rename the temporary file over `<id>.json` so Simul reads a complete answer.

The file holds one [answer](layer-provider-contract.md#the-answer) with `simul_layer` set to `1`, `2` or `3`.
Give it facts for each folder you want to show. Simul checks the files every 30 seconds.
A symbolic link works, and the same content leaves the facts unchanged.
To take the chip out of the layers menu, delete the file.
If a program and a file have the same ID, Simul uses the program.

The file gets no request, so it gets no `context` or `options`.
Simul ignores `every` and `wants`. The file cannot fill **Forge**.
Inline drafts and `open` actions work. Simul offers no `refresh` actions or drafts with `prompt_from: "run"`.

If a file exceeds 1 MiB, the read times out after 5 seconds or Simul refuses the answer, it keeps the last facts.
Simul logs each problem once in Tern's log.

This example adds a **CI** chip:

```sh
d="${XDG_STATE_HOME:-$HOME/.local/state}/simul/layers"
mkdir -p "$d"
jq -n '{ simul_layer: 1, label: "CI", icon: "activity",
  dirs: { "/Users/me/code/app": { bits: [{ text: "build red", tone: "bad" }] } } }' >"$d/.ci.tmp"
mv "$d/.ci.tmp" "$d/ci.json"
```

See [Settings › Projects › Spheres](../guide/settings.md#spheres) to choose repositories to show as projects.
Providers add facts to Projects. They cannot add entries to the [Needs you queue](../decides/queue.md).
