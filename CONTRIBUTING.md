# Contributing

Simul is developed in this repository. Send a change as a pull request.

## Send a change

1. Fork the repository and make a branch from `main`.
2. Make the change, with a test where it changes behaviour. If it changes what
   people see, update the page in `docs/` that describes it (see
   [Documentation](#documentation)).
3. Run the test file that covers your change. This one needs only Luau:

   ```sh
   luau tests/model.test.luau
   ```

4. Run every test with `bash tests/run.sh`. [Tests](#tests) lists what it needs.
5. Open a pull request against `main`, and say what people will see change.

Leave the version in the manifests and `CHANGELOG.md` as they are: the
maintainer picks the version, writes the release note and releases. The
maintainer also updates dependencies. Everything in a commit is public, the
message and author line included.

## Documentation

The site in `docs/` is user documentation for people who already use Tern
and omp. It explains how Simul's own features work: why an agent needs you,
the queue, the prompt cache and cold returns, crews, spheres, layers. It does
not walk the reader through actions that the screen already makes clear. The
style follows Tern's own guide (`tern docs guide/index`), and, for exact
rules and settings, omp's user pages (`omp://magic-keywords.md`).

- **Write for the person at Simul.** Name what they see, what it means and
  what Simul does. Leave out how the code does it.
- **Open each page with the model.** One paragraph says what the feature is
  and how it works, before any detail.
- **Explain behaviour, not clicks.** Say what happens, when, and the edge
  cases. Use numbered steps only when the order matters and the screen does
  not show it, such as setup outside Simul.
- **Give exact rules.** For decision logic, give the real thresholds and
  inputs as a list of rules, with examples that match and do not match.
- **No history.** Version and change notes for both plugins go in
  `CHANGELOG.md`. A page describes the current release.
- **No source names.** No `.luau` files, functions, `tern.kv` keys, action
  ids, CSS classes or repository paths.
  A file format that people's own programs read or write (layer providers,
  the attention file, the spheres file) is documented on its feature's page.
- **Reasons in one clause, no proof.** A short "so …" or "because …" is
  fine. Keep design decisions, requests, benchmarks, probes and sandbox
  checks outside the public repository. A known limit gets one plain line in
  `docs/reference/limits.md`.
- **One home for each topic.** Link to the page that owns a topic instead of
  repeating it. Simul's setting defaults live only in `docs/guide/settings.md`;
  an omp setting's default goes beside its `omp config set` line.
- **One screenshot for each state.** When both a light and a dark capture of
  a state exist, show them as a pair with Material's `#only-light` and
  `#only-dark` suffixes. Phone screenshots go on the Phone page only.
- **Write connected prose.** Use plain words, the active voice and the
  present tense, with Simul as the subject and "you" for the reader
  ("Simul keeps your draft"). Sentences may join related ideas. Use the terms
  in `CONTEXT.md` and British spelling.
- **Name commands and paths as Tern does.** A command or button is bold, with
  its key after it: **Jump back** ⌥⇧⌘J, and the Linux and Windows key in
  brackets when it differs and the keys page gives it. Write paths with `›`:
  **Settings › Replies › Return key**. A list of commands is a
  "Command | Does" table.
- **Keep full tables on their own pages.** Keep the full tables for keys, menus
  and settings on Simul keys, Right-click menus and Settings. Link to those
  pages from other pages. Keep the command list on the Install page.
  The test `tests/docs_commands.test.sh` checks that list.
- **Put conditions in the sentence.** Write "With omp, …", "On the Mac, …" or
  "This needs omp" where the condition applies; do not put a requirement line
  under a heading. Do not give minimum Tern versions: Tern updates itself, and
  Simul targets the current release. Keep the minimum omp version on the
  Compatibility page.
- **Name the omp setting.** Where Simul depends on an omp setting, give its
  key and default, and show the `omp config set` line in a code block.
- **Keep pages under about 1,500 words.** Count the words in the page's Markdown
  file with `wc -w`. The lookup pages for keys, menus, settings and limits have no
  word limit.

`tests/docs_style.test.sh` fails on Simul versions, owner quotes, source
names, repository paths and test provenance in `docs/`.
`tests/docs_commands.test.sh` fails when the Install page leaves out a command
or misstates which commands have a key on Linux and Windows or exist on the iPhone.
`tests/terms.test.sh` fails when a page or Simul's own text uses a word that
`CONTEXT.md` avoids for one of its terms, and when a glossary entry avoids a
word that the test has no rule or reason for. Add one of the two with the entry.

## Release notes

Simul and Spheres share one version and one `CHANGELOG.md`, with one
`## Changes in VERSION` heading per release, newest first. Start notes that
concern the Spheres plugin with `Spheres:`. Every note is public, and Simul
shows the newest ones to people who can update.

## Land and release (maintainer only)

These steps need the maintainer's private lists in `dev/publish/` and
tern-plugin-kit.

### Send commits to GitHub

Send the maintainer's commits to public `main` with `tools/push`, never with
`git push`.

1. Before you land, fetch public `main`, integrate it and run
   `tools/push --check HEAD`.
2. Land on `main`, then run `tools/push COMMIT` at once.

`tools/push` checks every commit above public `main`, its message, author,
paths, link targets and new files, against the private lists and Gitleaks.
Then it pushes that one commit to `main`. It stops at a new image or other
binary file until you have opened the file and name it with `--seen PATH`.
`--seen PATH` covers only the version at the tip of the commit. For an older or
deleted version, open the object that the report names
(`git cat-file blob OID >FILE`) and pass `--seen PATH@OID`. It stops without
the private lists. It guards against accidents, not against a deliberate
workaround.

To check each commit message as you write it, link the hook once in the
checkout:

```sh
ln -s ../../tools/commit-msg .git/hooks/commit-msg
```

For a pull request, push landed work first, then merge it on GitHub; the next
fetch brings the merge back. Before you merge, read every change to the release
tools and to the ignore rules. If `tools/push` refuses commits that have
already landed, stop landing and rewrite only the commits that are not public.
Never change a public commit.

### Release

Release only from `main`: `tools/release-branch` names it, and `tern-release`
refuses a commit that is not on it.

1. Before you take a version, have a reviewer who did not write the change,
   such as a task subagent, review it against public `main`. Fix the real
   findings, then have the fixes reviewed, until a review finds nothing to
   fix. If the change differs after its last review, for example after a rebase
   with conflicts, have the difference reviewed too. The version bump and the
   release note need no review. A request to release does not skip this step,
   unless the maintainer says so.
2. Take the next version above both `main` and the live release.
   `tools/publish-release --bump VERSION --dry-run` previews the change to both
   manifests; without `--dry-run` it writes them.
3. Commit both manifests and the release note together.
   `tools/publish-release --preflight REV` builds and checks the package of
   that commit.
4. Land and send the commit, then run `tern-release simul`.

Without a REF, `tern-release` releases HEAD of the recorded source checkout,
which is the primary checkout of the repository. That checkout must be on
`main`; otherwise pass a REF on `main`, as in `tern-release simul REF`. If
another release runs, `tern-release` waits for it. Do not wrap it in a wait
loop.

Each `tern-release` of Simul also publishes it. When the new release is live,
`tern-release` runs `tools/release-publish` from the release folder. The hook
runs `tools/publish-release RELEASE_DIR --push` from the source checkout. That
sends the release commit to `main` if it is not there yet, checks the package,
and pushes the `release` branch and the version tag together. If publishing
fails, `tern-release` prints "release is live but publishing failed" and exits
with status 1. The release stays live. Fix the cause, then run
`tools/publish-release RELEASE_DIR --push` again with the same folder; it skips
what is already public.

## Tests

Install Luau, Bash, Python 3, Git and jq. The feed and spheres tests need
Bun. The Hammerspoon Lua 5.4 tests need uv with lupa.
The kata and Hindsight layer tests need `jq` at `/usr/bin/jq`.
macOS 15 and later ship `jq` at that path.

From the repository root:

```sh
bash tests/run.sh
```

`tests/run.sh --quick` leaves out the slow tests and takes 3 to 4 minutes.
The release gate runs these before a release goes live.

The runner runs `tests/*.test.luau` with Luau and `tests/*.test.sh` with
bash. It exits with status 1 if a test fails.

To run one shell test, run its file: `tests/layers.test.sh`. Do not run
`bash tests/layers.test.sh` from an omp agent. omp runs a bare `bash` in its
own shell, which skips the test's EXIT trap and leaves its temporary files.

- Model and reader tests cover queue order, progress, transcripts, past
  sessions in temporary folders, and the projects that Tern sessions remember.
- Classifier tests cover the prompt, the parser, and the host's omp child
  (`tests/gateway.test.luau`, with a fake Tern process: no omp runs).
- Window tests use a fake agents API. View tests record `tern.ui` nodes.
  They cover replies, settings, folded projects, window reloads, and menus.
  Dialog tests use captured omp 19 cards, decks and selectors in `tests/samples/`.
- `tests/carousel.test.luau` checks card order, lane moves, roll timing,
  and quiet motion. View tests check card classes, counts, and project lines.
- Cache tests check tones in Luau and in the bar script's `jq` output.
  `tests/styles.test.sh` checks the generated `carousel.css` against
  `tools/carousel-css.py`. It checks the style size if `css-strip` is
  available. Set `CSS_STRIP` to the executable if it is outside the
  default tern-plugin-kit location.
- `tests/feed-writer.test.ts` checks the omp extension with synthetic
  events, the Simul message inbox included. `tools/inbox-check.sh` is not in the
  runner: run it in a Tern pane to check the inbox with a real omp and an
  open `ask` form. It opens one tab and makes one short model call.
- `tests/spheres.test.sh` runs the tests in `spheres/` and needs Bun. It
  takes the heavy-test lock (`tools/heavy-tests-lock`), so it waits while a
  release gate or another run of these tests uses the CPUs.
- `tern-release` runs `tools/release-gate` before every Simul release. The
  gate checks the shared fixtures with the Luau tests, starts omp through
  `simul doctor`, and checks that the new release can read the spheres file
  in use. It checks the previous release too if it has `bin/simul`. If
  the release's files, the omp version, or `~/.omp/agent/config.yml`
  (including its absence) differ from the last full pass, the gate also runs
  the Bun tests and the oracle without model calls. The gate records a full
  pass, and `tools/publish-release` then does not run the Bun tests again on
  the same files with the same omp version. The Bun tests run in 6 worker
  processes and give each test 120 seconds, so a full gate takes about 5
  minutes. A test file that fails runs once more, alone, and only a second
  failure stops the gate; a `FLAKY:` line in the output names each test that
  needed the second run. If more than 5 files fail, the gate stops at once.
  `tools/publish-release` does the same with the tests that it runs. Both
  keep the names in `~/.local/state/simul/release-gate.last.flaky.tsv`
  (`tools/flaky-tests`). `FLAKY AGAIN:` names a test that is there more than
  once: repair it, then delete its lines. The Bun tests take the heavy-test lock,
  `~/.local/state/simul/heavy-tests.lock`
  (`SIMUL_HEAVY_TESTS_LOCK` overrides it), so only one such run uses the
  CPUs at a time; a waiting gate prints the lock file. The oracle always runs
  its synthetic cases and runs the real-config cases only when the config
  file exists. The gate does not run the startup probes. `tern-release`
  keeps the output of each gate in
  `~/.local/share/tern-plugins/simul/logs/`.

To generate `tern.d.luau`, run `tern plugin types DIR`, where `DIR` is the
plugin folder. Use `tern plugin types .` from the repository root. Point
luau-lsp at the generated file to check `window.luau`, `host.luau`, and
`lib/publish.luau`.

## Build the documentation

From the repository root, install the pinned version of Zensical and build the site:

```sh
python -m pip install -r docs/requirements.txt
zensical build
```

The build writes `site/`. Run `zensical serve` for a local preview.
Follow the links from the home page to Install, the guide, and Reference.
Check the links in the GitHub README too.

### Capture screenshots (maintainer only)

This step requires the maintainer's tern-plugin-kit and ImageMagick.

`tools/shots.sh` captures the screenshots for the documentation in `docs/assets/screenshots/`.
`tools/shots.sh --help` lists its modes. The script reads its argument first:
an unknown mode starts no sandbox and writes no screenshot.

The README has its own images in `docs/assets/readme/`. The documentation's home
page uses the hero from there too. Capture them again when the views that they
show change:

```sh
tools/shots.sh readme
tools/readme-art
```

The first command captures the `showcase` scenario into a temporary folder. The
second one frames those captures and writes the WebP files. Look at each file,
and keep the README's alt text true to what it shows.

## Try it without touching your Tern (maintainer only)

`prototype/run` and `tern-sandbox` require the maintainer's tern-plugin-kit.

1. From the repository root, run `prototype/run` to open a synthetic roster.
2. To reload edits, run `prototype/run sync` in another terminal.
3. Press Enter in the first terminal to close the sandbox. From another terminal, use `prototype/run stop`.

Look for the window titled `simul/<name>`. Its configuration, daemon, and
plugin copy live under `/tmp/tern-sandbox/simul/`.

The fixture requires `SIMUL_FIXTURE=1` and the isolated configuration path.
Agent actions affect only synthetic agents. The fixture does not launch omp,
read session folders, or write the export. Layer chips use canned facts;
set `SIMUL_LAYERS=real` with `SIMUL_FIXTURE=1` to read real repositories.

New projects and temporary agents create real folders. The fixture allows
resolved new-project paths only under `/tmp/simul-fixture-projects`. A temporary agent's
folder is a new one in `$TMPDIR/omp-scratch`, as outside the fixture.
Set `SIMUL_FIXTURE_NEW_ROOT` to replace the project root. Remove any project
folders (including their `.git`) and scratch folders you created after a run.

To switch the open sandbox, run `prototype/run scenario NAME` or choose
`fixture-NAME` from the palette.

| Scenario | Shows |
| --- | --- |
| `baseline` | The default roster: needs-you, working, and idle agents, including the loop pair PILOT and VAULT. Two parked agents stay in their activity lanes; an exited spec appears in history. |
| `empty` | No agents. |
| `calm` | Agents present, none needs you. |
| `busy3`, `busy6` | Three or six agents need you. SHIP has one dialog question in `baseline` and two in `busy6`; the second allows multiple selections. |
| `lean` | Three agents need you, one works, and two are idle. All use the newest omp; none are parked. |
| `pair` | `lean` without the idle agents. |
| `quiet` | The idle and parked agents from `baseline`. Nothing needs you or works. |
| `stale` | Cold caches, a resumed session showing turn text, a stopped turn showing the current to-do, a question, and a reply followed by a rule check and correction. |
| `undrawn` | TOUCH works and SHIP has finished. Both show `not drawn` and offer restart on their cards, alongside the `busy3` agents. |
| `background` | `busy3` plus three agents in closed window 2: PILOT works, LEDGER is idle, and PAPYRUS needs you. Use `all_windows` or search to show their rows. With the setting off, use `window:2`. Mark PAPYRUS as done to move it to idle; bring it here or close it to remove the closed-window row. |
| `error` | Each refresh fails; one error toast appears over the last good lanes. |
| `noquestion` | Simul cannot read the first agent's message. |
| `otherwindow` | The bar follows a second window's summary. A third window has nothing that needs you and no summary line. |
| `huge` | A final message over 64 KiB. |
| `perf` | Twenty agents at the field limits, growing transcripts, and a dialog with one option over the limit. |
| `actions` | Quick actions for questions, offers, failure, a stuck agent, five marked requests, 78% and 88% context, a working agent, and a rhetorical question. Turn off the classifier to see phrase-rule reasons. |
| `idle-compact` | [Idle compaction](docs/decides/prompt-cache.md#idle-compaction): two needs-you cards above 200K show dashed lines from the compaction point; one below has no dash. One agent compacted a minute ago and keeps its full context cached for five more minutes. |
| `idle-lapse` | `idle-compact` with “Split the importer” going from 17 minutes of cache time through compaction to cold in 45 seconds. Run the scenario again to replay it. |
| `tiers` | `baseline` with two warm idle agents before the cold agents. The rail has a gap before the first cold pip. |
| `midturn` | `pair` and two working agents in Needs you that wait for you to act outside the chat: NAS asked in its text, SIGN called the `needs_you` tool. |
| `showcase` | The README's images: four agents need you, four cards work (one is a crew) and five agents are idle, over eight projects in three spheres. |
| `waiting` | Working cards whose turn is in omp's `wait` call: it works through subagents, or waits for a background job or a reply. Three crews: in SHIP and MAPS a worker works, in KEYS every member waits. |

Use the palette commands `fixture-send-sent`, `fixture-send-not_delivered`,
`fixture-send-unconfirmed`, `fixture-send-changed`, and `fixture-send-unreadable`
to select a delivery receipt. `fixture-send-changed` also makes the new-agent form refuse the message.
`fixture-stall` makes the next poll exceed the hook budget. `fixture-slow` adds
25 ms to each of the two poll parts; run it again to stop.

`prototype/run perf` starts `perf` with a temporary copy of `prototype/transcripts/`
under `SIMUL_FIXTURE_DIR`. It appends a to-do result or tool call every half second
and removes the files on exit.
