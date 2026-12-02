# Right-click menus

Right-click a card or a line to open its menu. On a touch screen, touch
and hold instead. The menu acts on the item you held, even when the cursor
selects a different item. Its dim header names the agent, project or session.

A text field opens Tern's editing menu, including **Paste**. To open the
card menu while a field is open, use the card's header instead.

## Change an agent's state

| Entry | When to use it |
| --- | --- |
| **Snooze** | Return to a needs-you agent later, before its cache expires or omp compacts it. |
| **Dismiss** | Move a needs-you agent to idle without closing its pane. The × on the card closes the agent instead. |
| **Wake: back to needs you** | Put a snoozed agent back in the queue. |
| **Restart on omp** *version*… | Restart an idle agent that runs an older omp on the newest omp. A sheet asks you to confirm first. The entry reads **Restart on newer omp…** when Simul does not know the version. |
| **Restart it (Tern stopped drawing it)** | Restart an undrawn omp after it leaves the needs-you lane. In that lane, use the card's restart button. |
| **Join parent's crew** | Make a child that reports to you report to its parent, which becomes its lead. |
| **Leave crew (reports to you)** | Make a worker report to you instead of its lead. |

Snooze needs more than two minutes of cache and an agent outside a crew.
If idle compaction applies, it also needs enough time to wake before
compaction. See [Cold agents and compaction](../guide/cold-returns.md).

## Open a folder or a new agent

| Entry | What opens |
| --- | --- |
| **New agent here** | The new-agent sheet for this agent's folder. In Projects, press `n`, or place the **Agents** layer's **New agent** button on the project card. |
| **Open terminal here** | A new shell tab in the agent's, project's or past session's folder. Tern focuses it. A missing folder gives an error. |
| **Open in git block** | The repository in Tern's git block, even when the git chip is off or the repository is clean. |
| **Show in Files pane** | The agent's folder in Tern's file tree, even outside a repository. |

These entries need a known folder. The git block and Files pane need an
absolute path. Small panes, including small Mac panes, omit the terminal,
git block and Files pane entries.

**Show in Files pane** focuses the agent's pane first. A pinned root stays
pinned. If the pane belongs to another window, Simul reports
`no Files pane: no pane … in this window`.

## Edit quick actions

Right-click the quick replies row on an open card, or hold it on a phone.
The first entry, **Edit quick actions**, opens [**Settings → Replies**](../guide/settings.md#quick-actions).

## Copy text

| Entry | What goes on the clipboard |
| --- | --- |
| **Copy path** | The folder path, when known. |
| **Copy last message** | The agent's last message. If only the preview is available, the dock says `Message copied (shortened)` and the copy has at most 600 characters. |
| **Copy session file path** | The past session's file path. |
| **Copy resume command** | The command for a past session: `cd -- <folder> && omp --resume <file>`, quoted for POSIX shells and fish. A name with a control character gets no command. Live agents do not offer this entry. |
| **Copy card text** | The whole closed card, including its header and preview or steps. Also applies to a card opened inside a project when it holds no field. |
| **Copy header text** | The header you held on an open card, a crew, a member or a project. |
| **Copy cache line text** | The open card's cache line. |
| **Copy context line text** | The open card's context line. |
| **Copy quick replies text** | The text of the quick replies. |
| **Copy body text** | The body of an open parked card. |
| **Copy line text** | The agent, past session or project line you held, including a work line or a session being resumed. |
| **Copy row text** | The row for an agent in a closed window. |

The last entry in the copy group copies the visible text of the part you
held, including its glyphs and counts. A check appears over the source row.

## Change omp's context or model

These entries appear while omp is at its prompt or working and Tern still draws its pane.

| Entry | What it does |
| --- | --- |
| **Hand off context** | Sends `/handoff`. omp prepares the summary without interrupting the response. |
| **Compact context** | Sends `/compact` after the current turn. |
| **Switch to** *role* | Changes the role for this session using omp's model cycle, or puts back the thinking level of the role it is on. |

Each role in your omp cycle has a line, in your cycle order. The entry names
the role, then the model and thinking level that the session runs at after
the switch. A role with no thinking level of its own keeps the session's
level, for example `default · claude-opus-5-5:auto`. If the switch passes a
role with a level of its own on the way, that level stays.

The role the session runs on is a dim line in its place, with its model and
thinking level, for example **Now on** `default · claude-opus-5-5:high(auto)`.
If you changed the level since the session entered that role, for example
`slow` at `off` after Shift+Tab, the dim line moves above the entries, and the
role's own line puts its level back with omp's thinking shortcut:
**Switch to** `slow · claude-opus-5-5:max`. A model chosen for this session
alone does not count as a role: the dim line then names it above a line for
every role. Switching needs at least two roles.

An omp started with `--model` runs its own `default` role on that model.
The entries and the role on the context line use this session's own roles,
so on such an agent `default` names the model it started with. If omp's
cycle does not match the roles Simul knows, the switch stops as soon as the
session comes back to a role it had. If omp's thinking shortcut does not
reach the role's level for that model, the switch stops when a level comes
back. The card then says why above its reply field, until the session's
role, model or thinking level changes. If another card is open, or the card
shows a dialog instead of its reply field, a short notice says it too.

### Read the context line

*Needs omp.*

The line below an open omp card's message can show the context window
size, the session's role, model and thinking level, or a cache note.

| What you see | Meaning |
| --- | --- |
| `41%` and a fill | The session uses 41% of its context window. The colour follows omp's thresholds. |
| Red percentage on a closed card | The session reached omp's error threshold. |
| Neutral line | omp supplies no colour thresholds. Other agents can show a plain divider. |
| `1M` alone | The context window size. The session can use the configured `default` role, model and thinking level, or Simul may not know the model. |
| `slow · off · 1M` | `slow` is the role. `off` is the session's thinking level and differs from the role's usual level. `1M` is the window size. |
| `xhigh(auto)` | omp chose this thinking level for the last prompt. It can choose a different level for the next prompt. |
| `temporary · claude-fable-5-2:high` | The session uses a model with no role and shows its thinking level. You can see this after `/switch` or a model choice in the new-agent form. |
| `claude-fable-5-2:xhigh(auto)` | The model can come from the session's own `default` role, as with `omp --model`. Simul can also show the model when it cannot tell which role the session uses. |
| `cold 410K` | Sending to a cold cache would use about 410,000 tokens of context. See [Cold agents and compaction](../guide/cold-returns.md). |

## Project, session and dialog entries

| Where | Entries |
| --- | --- |
| Project header or space between lines | **Open terminal here**, **Open in git block**, **Copy path**, **Copy header text**. **Dismiss all that need you** dismisses the project's needs-you agents without closing them; it needs at least two. |
| Past session's line | **Open terminal here**, **Copy session file path**, **Copy path**, **Copy resume command**, **Copy line text**. |
| Closed-window agent's row | **Open terminal here**, **Copy path**, **Copy row text**. |
| Option in omp's dialog | **Add a note** opens a note field for that option. |
| Parked agent in the idle lane | **Close the agent** opens a confirmation sheet. This entry appears last, in red. |

Simul omits a menu when only its header and the visible-text copy entry
would remain. For other ways to act on an agent, see [Simul keys](keys.md).
