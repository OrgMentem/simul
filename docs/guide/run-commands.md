# Run commands

The [**Run** layer](project-layers.md#layers) in [Projects](projects-view.md)
starts commands in the project card's folder. A run is one start of a command.
It needs `zsh`, `bash` or `fish`. The terminal waits in Tern's deck, so you
can start a command and follow its status without leaving Simul.

## Run a command

The Run row has room for up to three command buttons. Simul fills it in this
order:

- Pins, in the order you set.
- Commands you added, if there is room.
- With no pins, `dev`, `start`, `serve`, `docs`, `preview`, `test` and `build`,
  in that order, then other commands as found.

The list under **⋯ N more** or **⋯** leaves out commands that already run.
**Run** there starts the command once without pinning it. **Pin** and
**Unpin** change the row without starting a run.

## Run from a header menu

The [header menus](../reference/menus.md) use the project card's folder.
An agent card uses its project's folder, which is the main checkout for an
agent in a linked worktree and the source folder for one in an ovnfs
checkout. With no commands or live runs, the folder has no Run entries. Only
live runs from this Tern window appear in the menu.

The full **Run** submenu lists the Run row's commands first, then the rest.
**Add command…** uses a prompt in the Mac window. A pane with 77 columns or
fewer, or 26 rows or fewer, gets the compact menu, on the phone or Mac. It
lists only the Run row's commands and the active runs, and omits
**Add command…**. A single entry, such as **Run docs**, shows directly in the
menu; two or more go under **Run**. The other commands are under **⋯ N more** on the Run row.
The submenu holds at most eight rows. With more runs than fit, it keeps the
newest ones and ends with **All runs…**, which opens the project page.
Tern can cut off the last entries of a long agent menu on the phone if it is
taller than the screen.

## Manage the command list

**Commands** on the [project page](project-page.md) first lists the active
runs from this Tern window in the project's folders, the newest first. Each
has **Stop**, and a run with a URL also has **Open**. The Run row's commands
come next, then the rest. It shows each command's source and alternatives
with the same name. The up arrow moves a pin up one place. **Forget** removes
a command you added.

**Add** on the project page and the plus on the Run row take one line, such
as `docs: zensical serve`. If you supply only the command, Simul uses its
first two words as the name, or one word for a one-word command. It keeps up
to 40 bytes of the name.

Simul also finds commands in the project card's folder:

| File | Commands |
| --- | --- |
| `mkdocs.yml` or `zensical.toml` | `docs` runs `zensical serve` if `zensical.toml` exists or if `docs/requirements.txt`, `requirements.txt`, `requirements-docs.txt` or `pyproject.toml` names Zensical. Otherwise it runs `mkdocs serve`. |
| `package.json` | Scripts through pnpm, Bun, Yarn or npm, according to the lock file. Simul leaves out `pre` and `post` hooks that have a matching script. |
| `justfile`, `Justfile` or `.justfile` | `just` recipes. |

For a shared name, your command wins, then the site configuration, then
`package.json`, then the justfile.

## Read and control a run

The Run row shows starting, running and failed commands. For example,
`● docs:8000` gives the port, and `test ✗1` gives exit code 1. The fact opens
the address if it has one, or the terminal otherwise. Stopped and successful
commands stay in the run lines.

**Open** opens the run's local address in Tern on the Mac or phone. Simul
checks the address before it shows it with **Open**. Zensical can print its
address before it finishes building the site. Until then it returns `404`.

- While a command runs and Simul has not found an address, Simul scans up
  to 80 recent terminal lines at most once a second. When it finds a local
  HTTP or HTTPS address, it checks that address instead of scanning again.
- It accepts `localhost`, IPv4 loopback addresses (`127.x.x.x`), `[::1]`,
  `0.0.0.0` and `[::]`. It treats the last three as `localhost`.
- A reply below HTTP 400 makes **Open** available. Simul follows redirects
  and uses the final address if it is local. For example, `zensical serve`
  can send `/` to `/simul/`.
- An HTTP reply of 400 or higher starts a 30-second wait. An error reply
  after that wait makes **Open** available at the original address.
- If a check gets no reply, the address stays hidden. If Simul cannot
  start the check, it offers the original address at once.

On the phone, a link on a redirected page can show a blank page. Type the
address from the Mac into the address field.

Requesting the same starting or running command in the same folder shows
its terminal instead of starting another run. Before starting `zensical serve`
or `mkdocs serve`, Simul checks the intended address. If the check indicates
the port is in use, Simul opens the address instead of starting the command.
A timeout or a failed redirect can also count as an occupied port. The
server need not be Zensical or MkDocs. Starting a second site server could
empty the first server's site.

A `dev_addr` in `mkdocs.yml` or `zensical.toml` comes from the repository, so
Simul checks it only if it names this machine or a private network:
a name without a dot, a `.localhost` or `.local` name, or a loopback, unspecified, private,
carrier-grade NAT or link-local IP address. For any other host, Simul starts
the command without a check. An address that you give the command with `-a` or
`--dev-addr` is always checked.

The stop control interrupts the command with `⌃C`. Restarting an ended run
uses a new terminal. After Simul sends the command there, it can close the
old terminal if it is still parked and idle and you never opened it from
Simul. Closing a terminal removes its run.
**Hide** puts a terminal back in the deck without stopping the command.

In the [layer sheet](project-layers.md#place-a-layer-and-shape-its-card),
**Row** places **Runs**, **Failed runs** or **Commands** on the project card.
**Runs** includes starting, running, stopped and successful runs.
**Failed runs** includes only failures.
In **By layer**, the Run card compares projects with running or failed
commands. **Stop all** stops Simul's runs in this window.

## See runs in Tern's widget bar

**Simul: runs**, available under Tern's **Edit widgets…**, counts running and
failed commands in this window. Its hover card offers **Open**, **Log**,
**Stop** or **Close** as the run allows, even if its project card no longer
appears in Simul.

Simul tracks its runs separately in each Tern window. A server you start in
your own shell does not appear in the list. If it uses the same port, a run
from Simul can fail.
