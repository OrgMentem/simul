# Provider examples

Turn on the chip in Projects to see the facts from a [layer provider](layer-providers.md). Simul comes with the omp usage, kata and Hindsight providers. Use the TODO script as an example for your own provider.
For the bundled examples, [install Simul with Tern](../install.md).

## Example: TODO markers

On the Mac, run this example to count lines with `TODO` or `FIXME` in tracked text files. It needs `git` and `jq`.

```sh
#!/bin/bash
set -o pipefail
err=$(mktemp) || exit 1
trap 'rm -f "$err"' EXIT

rows=$(jq -j '.dirs[] | . + "\u0000"' | while IFS= read -r -d '' dir; do
    [ "$(git -C "$dir" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || continue
    n=$(git -C "$dir" grep -I -h -E 'TODO|FIXME' -- 2>"$err" | wc -l)
    status=$?
    [[ ! -s $err ]] || { cat "$err" >&2; exit 1; }
    if [ "$status" -eq 0 ]; then
        jq -nc --arg dir "$dir" --argjson n "$n" \
            '{key: $dir, value: {bits: [{text: "\($n) TODO", tone: "warn"}]}}' || exit 1
    elif [ "$status" -ne 1 ]; then
        exit 1
    fi
done) || exit 1

printf '%s\n' "$rows" | jq -s \
    '{simul_layer: 1, label: "TODO", icon: "list-checks", title: "TODO and FIXME lines",
      every: 600, dirs: from_entries}'
```

Run the trial in a Git worktree to see the script's answer:

1. Save it as `todo.sh` in the folder.
2. Make the script executable so the shell can run it.
3. Run this command to see its answer.

    ```sh
    request=$(jq -n --arg dir "$PWD" '{simul_layer: 1, dirs: [$dir], forge: []}') &&
      printf '%s\n' "$request" | ./todo.sh
    ```

Read the [provider contract](layer-provider-contract.md) to see how the script's answer becomes facts.
When the script answers, [install it](layer-providers.md#install-a-provider). Its chip is **TODO**.

## Example: omp usage

If you use omp on the Mac, link the usage provider to see how much you spend on omp in each folder. Turn on **omp 7d**. Choose **Window** in the layer's sheet to switch among **24h**, **7d** and **30d**.

The bars show costs and the row suggests cost and session count. The sheet also offers the share of failed requests, change in cost from the previous window, tokens, requests and last request. A table, a list and the row on a project card also show a small chart of the spend per hour or day. The card shows totals across folders. A session counts in the folder where omp opens it, including a subfolder or linked worktree.

The provider needs `sqlite3` and `jq`. If `omp` and `timeout` are on `PATH`, it gives `omp stats --summary` up to 20 seconds to update the index. The provider reads the index at `~/.omp/stats.db`, or where your omp profile or XDG data folder keeps it. If the index is missing, the run fails.

1. Run these commands to link the provider. If you installed Simul from another folder, use that folder in place of the default.

    ```sh
    d="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layers"
    mkdir -p "$d"
    ln -s "$HOME/.local/share/simul-release/omp/stats-layer.sh" "$d/omp"
    ```

2. Select **omp 7d** when the chip appears.

To take the provider out of Simul, delete the link.

## Example: kata work

On the Mac, link the [kata](https://github.com/kenn-io/kata) provider to see open issues in Projects. Turn on **kata**. **Ready** lists the issues from `kata ready`. **Blocked** lists the other open issues. **Open total** counts all open issues and has no list.

The provider suggests **Ready** for **Header**, **Row** and **Start**. Check **Blocked** under **Row** or **Start** in the layer's sheet to see that list there. Its layer card is a list with a refresh button.

Each list shows up to 64 issues, and its count covers the full list. Issues with lower priority numbers come first. Issues without a priority come last. Each line shows its title and ID, such as `project#abc4`. It also shows the priority and who claims it, when known. The provider uses `bad` for P0 and `warn` for P1.

Select an issue on a card to open the new-agent form for its folder. Select one in the second step of the form to fill the current message. The draft asks the agent to read the issue with `kata show` and to use `kata claim` only if the issue is open and unclaimed. It asks the agent to close the issue with evidence once it verifies the work. Review the draft before you open the agent. The provider does not write to kata.

Kata finds the project from `.kata.toml` in the folder or one above it, or from a Git remote that kata knows. A folder without a project gets no line. This includes folders where Kata suggests a project for an unknown alias or cannot use a local path as a Git remote. The totals count each issue once even when several folders share it. The provider needs `kata` and `jq` and expects `kata_api_version: 1`.

The provider has 25 seconds for the whole refresh. When more folders wait for a slot, each folder gets a shorter limit. If a folder times out or gives an invalid or incomplete list, its row shows a warning instead of issues. Other projects still refresh. The totals show **Partial** and count only the projects that answered. If no project answers and a read failed, Simul keeps the last results. Check Tern's log for the cause.

If the answer exceeds 1 MiB, the provider omits the largest lists first. Those folders keep their counts and show a warning in place of the lists.

1. Run these commands to link the provider. If you installed Simul from another folder, use that folder in place of the default.

    ```sh
    d="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layers"
    mkdir -p "$d"
    ln -s "$HOME/.local/share/simul-release/connectors/kata/layer.sh" "$d/kata"
    ```

2. Select **kata** when the chip appears.

To take the provider out of Simul, delete the link.

If you write a provider for another tracker, use the tracker's stable issue ID as each item key. Do not use the short display ID. Exit with status `1` if a read fails so Simul keeps the last facts.

## Example: Hindsight memory

If you use omp on the Mac, link the [Hindsight](https://github.com/vectorize-io/hindsight) provider to see what memory holds for omp projects. Turn on **Hindsight**. The layer reads tags of the form `project:` plus the lower-case name of the main Git checkout. A linked worktree uses that checkout's name. A folder outside Git uses its own name.

Read these facts for a folder:

- **Memories** counts its memories, and **Last write** shows the most recent write to its tag.
- **Missed** lists sessions that have a prompt from you and that omp has not kept in memory. It checks sessions with activity in the last 7 days that have been idle for at least an hour. A red line gives each session's title and ID.
- **Context models** lists the models omp gives a new agent and their age. Red marks a failed refresh. Amber marks a stale model with newer memories and no refresh in the last day. You can also read the list in the new-agent form.
- **Split tags** lists tags that differ from the folder's tag only in letter case. It shows only tags that no current folder uses and that hold at least one memory with no other tag. Each line counts those memories. Choose **Merge** to draft a request to add the folder's tag.

The layer skips folders with no memories, missed sessions or split tags. If two different checkouts share a tag, the tooltip says so.

Select a folder's row or **Brief** to draft a first message from its memories. The draft lists facts newest first and can give commands to resume past sessions. Add your task to the draft before you open the agent. The provider does not write to Hindsight. Drafts that fix tags ask the agent to show you a plan and wait for your agreement before it writes.

The totals on the layer's card cover the whole bank:

- **Memories** and **Last write** show the bank's count and latest write.
- **Failed, 24h** shows failed operations by type for a 24-hour window. Choose **Failures** in the layer's sheet to use **1h**, **24h**, **7d** or **30d**. A failed retain makes the total red. A `+` marks a count that may be incomplete.
- **Queued** counts waiting operations and turns amber at 50.
- **Lost tags** counts project tags that no current folder uses and that hold memories with no other tag. The provider checks projects in Simul and folders in omp's session store. Choose **Fix lost tags** to draft a request that lists the tags, counts and folders where omp used them.

The provider needs `curl`, `git`, `jq`, `perl` and omp's `per-project-tagged` scoping. Other scoping values prevent the chip from appearing. It takes `HINDSIGHT_API_URL`, `HINDSIGHT_API_TOKEN`, `HINDSIGHT_BANK_ID` and `HINDSIGHT_SCOPING` from the environment, then from the `.env` files that omp loads (`~/.omp/agent/.env`, `~/.omp/.env` and `~/.env`), then from the `hindsight` section in omp's `config.yml`. It does not read a project's `.env`.

The provider checks Hindsight every 10 minutes. A run has 25 seconds. If a project tag fails to answer, the other projects still refresh. **Partial folders** counts folders with incomplete checks. Each affected row shows what Simul could not check. Simul does not count sessions as missed without a complete document list.

A `+` after **Lost tags** means the count is incomplete. **Fix lost tags** returns after a complete check. If the bank fails or no project answers, Simul keeps the last results. Check Tern's log for the reason. If the answer exceeds 1 MiB, the provider keeps the counts and omits the largest lists first.

1. Run these commands to link the provider. If you installed Simul from another folder, use that folder in place of the default.

    ```sh
    d="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layers"
    mkdir -p "$d"
    ln -s "$HOME/.local/share/simul-release/connectors/hindsight/layer.sh" "$d/hindsight"
    ```

2. Select **Hindsight** when the chip appears.

To take the provider out of Simul, delete the link.
