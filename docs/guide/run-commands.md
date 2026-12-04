# Run commands

Use the **Run** layer in [Projects](projects-view.md) to run a command in a
project's folder. Turn it on from the [layers menu](project-layers.md#layers)
if it is off. A run is one time Simul starts a command for you. The shell
runs in Tern's deck, so you can stay in Simul.

## Run a command

Choose a command on the Run row. Simul opens a shell in the project card's
folder and runs the command there. A run needs `zsh`, `bash` or `fish`.

To find another command:

1. Select **⋯ N more** or **⋯** to list commands you can run, pin or unpin. The list leaves out commands that already run.
2. Choose **Run** beside the command. Simul runs it once.

Choose **Pin** or **Unpin** to change the pins without running a command.
Choose **Less** to close the list. The row takes up to three pins in
order, then commands you added if there is room. With no pins and room
left, Simul takes `dev`, `start`, `serve`, `docs` and `preview` before
`test`, then `build`, then other commands.

## Run from a header menu

Touch and hold the header of a project card or an agent card on the
phone, or right-click it on the Mac. An agent card uses its project's
folder. On the Mac, open **Run**. On the phone, the entries show in the
menu itself, for example **Run docs**, **Open docs** and **Stop docs**.

- Choose a command to run it. Commands on the Run row come first. On the
  phone, the menu lists only the commands of the Run row. Use **⋯ N more**
  on the Run row for the others.
- Choose **Open** or **Stop** and the command's name for a command that runs.
- Choose **Add command…** to add a command. The Mac shows Tern's prompt,
  so the phone menu does not have this entry.

The menu shows only the runs that this Tern window started. A folder
without commands or runs has no **Run**.

On the phone, a long agent menu can be taller than the screen. Tern can
then cut off its last entries.

## Manage the command list

Open the [project page](project-page.md) and read **Commands** for the
commands Simul finds in the project card's folder. Commands with buttons
on the Run row come first and say **on the row**. Each line shows the
command, where it comes from and other commands with the same name.

- Choose **Pin** to add a command to the pins.
- Select the up arrow to move the pin up one place.
- Choose **Unpin** to take the command out of the pins.
- Choose **Forget** to remove a command you added.

To add a command:

1. Choose **Add** in **Commands** on the project page or select the plus on the Run row. Tern opens a prompt.
2. Enter a single line such as `docs: zensical serve`. If you enter just the command, Simul makes a name from its first words.

Simul also finds commands in these files in the project card's folder:

| File | Commands |
| --- | --- |
| `mkdocs.yml` or `zensical.toml` | `docs` runs `zensical serve` if `zensical.toml` exists or if `docs/requirements.txt`, `requirements.txt`, `requirements-docs.txt` or `pyproject.toml` names Zensical. Otherwise it runs `mkdocs serve`. |
| `package.json` | Scripts through pnpm, Bun, Yarn or npm, according to the lock file. Simul leaves out `pre` and `post` hooks that have a matching script. |
| `justfile`, `Justfile` or `.justfile` | `just` recipes. |

If two commands share a name, Simul uses your own command first. Then it
looks in the site configuration, `package.json` and the justfile, in that order.

## Read and control a run

Read the facts on the Run row for starting, running and failed commands.
For example, `● docs:8000` shows a running command and its port.
`test ✗1` shows a failure with exit code 1. Select the fact to open
its address if it has one, or to see its terminal. Read the run lines
for commands that stopped or ended successfully.

- Choose **Open** on a run with a local address to open it in Tern, on the
  Mac or on the phone. Simul opens the page that the server sends you to.
  For example, `zensical serve` sends `/` to `/simul/`.
- A run shows its address and **Open** only when its page loads. A docs
  server shows its address before it finishes the site. Until then, its
  pages show "404".
- If the docs already run at their address, **Run docs** opens them and
  does not start a second server. A second server would empty the site of
  the first one.
- On the phone, a link in the page that the server redirects can show a
  blank page. Type the address that the Mac shows into the address field.
- Choose **Log** to show a run's terminal. Choose **Hide** to put it back in the deck.
- Select the stop icon to interrupt the command with `⌃C`.
- On a run that ends, select the restart icon to run it again in a new terminal. Select the cross to close its terminal.

A moving play icon marks a run that is starting. A check means the
command ended successfully. A stop icon means you stopped it.
A failure can show an exit code. If you run a command that already runs, Simul shows its
terminal instead of running it again. When you restart an ended run,
Simul can close the old terminal if it is parked, idle and you never
opened it from Simul.

In the [layer's sheet](project-layers.md#place-a-layer-and-shape-its-card),
check **Row** for **Runs** to see runs that have not failed and for
**Failed runs** to see failures. Check **Row** for **Commands** to show
the command buttons. In **By layer**, the Run card can compare projects
with failed or running commands. Use **Stop all** to stop Simul's runs
in this window.

## See runs in Tern's widget bar

Choose **Edit widgets…** from Tern's palette and look for **Simul: runs**.
The widget counts running and failed commands in this window. Its hover
card offers **Open**, **Log**, **Stop** or **Close** as each run allows.
It can still show a run when the project card no longer appears in Simul.

Simul tracks its own runs separately in each Tern window. A server you
open in your own shell does not appear in the list. If it uses the same
port, the run from Simul can fail. Closing a run's terminal also removes
the run from Simul.
