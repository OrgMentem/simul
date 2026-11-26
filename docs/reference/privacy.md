# Privacy and data

Simul can send agent text to a model provider for two features. The settings
for one feature do not control the other.

| Feature | When Simul sends a request | What it sends |
| --- | --- | --- |
| Finished-turn classifier | When it classifies a finished turn. | Up to 20,000 characters of visible agent text, keeping the end, and up to 2,000 characters of the prompt that began the turn. omp sends the request to the provider of the model you choose in [Settings](../guide/settings.md). |
| Cold-return judge | When you send a reply without a plan after an eligible idle summary and the full context is no longer available for the cache-only choice. | Conversation before the summary, the summary, the last reply, and your new message. A TypeSafe decisions model receives the request through OpenRouter. |

## Control the requests

- **Classifier:** In Simul, open **Settings → Replies → Classifier model**
  and choose `off` to use local phrase rules. Simul also uses those rules
  if omp does not run, lacks a credential, or returns no usable result.
  In some cases, the classifier makes a second request to separate requests
  that the model grouped together. It sends the first answer back with a
  note about the items it needs to separate.
- **Cold returns:** To skip the judge for a reply, [choose a plan before you
  send](../guide/cold-returns.md#pick-first-then-send). The **Ask about the
  summary before you send** setting controls when the drawer opens, not
  whether Simul requests a recommendation. If omp has no `judge` role,
  Simul uses `typesafe/jev-1.14`. If the role names a model that does not
  support TypeSafe decisions, Simul uses its local check alone.

For the full rules, see [Why an agent needs you](../decides/index.md)
and [Read the recommendation](../guide/cold-returns.md#read-the-recommendation).

## Forge counts

The optional **forge** layer looks up pull request and issue counts for
project remotes. It sends repository identifiers to GitHub through `gh`,
or to the Forgejo or Gitea host using its configured token. It does not
send agent conversations. See [Layers](../guide/projects-view.md#layers).

## Local files

- The optional [omp feed](../install.md#add-the-omp-feed) writes status files
  to `~/.omp/run/simul/` by default. While an `ask` waits, it also writes the
  ask's whole form there (`<session>.ask`, readable only by you) and removes
  it when the ask ends.
- Find for closed sessions reads local omp session files. See
  [Find and resume sessions](../guide/find-sessions.md) for what it matches
  and [Feature limits](limits.md#find-and-project-history) for index details.
- The [bar export](../guide/bar-and-hotkey.md) includes queue titles, project
  names, and cache state. It defaults to
  `${XDG_STATE_HOME:-~/.local/state}/simul/attention.json`.
- The cold-return log at `~/.local/share/simul/cold-offers.jsonl` records
  `offer` and `choice` events. It contains no message or transcript text.
