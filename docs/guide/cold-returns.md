# Cold returns

A cold cache makes the next message read the context again at the model's cold-input price.
The cold returns feature in 0.137.0 lets you compare a summary with other ways to resume before you send.

## Read the summary line

An eligible card shows `summary before → after`, with the context sizes before and after compaction.
The line appears only when all these conditions hold:

- The omp agent is idle.
- Its cache is cold.
- Its newest compaction on the active branch uses the remote method for idle compaction.
- omp can undo that compaction.

The popup shows the current task from the summary's goal, and for each choice its price and the context the next send carries (`37K after`; `≈` marks an estimate).
The snapcompact size estimate uses half the context size before compaction.
Neither estimate guarantees the final size or the model's context limit.

Open the line to compare the choices:

| Choice | What it does |
| --- | --- |
| Keep the summary | Continue with the current summary. The row shows the share of recent names and paths that the summary keeps. |
| Replace the summary: Snapcompact | Restore the context, then run snapcompact. It retains most detail and makes no model call. |
| Replace the summary: Full context | Restore the context from before the compaction. It retains everything. |

The popup offers no handoff after a summary: a handoff would summarize the summary.
When snapcompact refuses, Radar sends `/shake` to the restored context before anything else.
Shake makes no model call; it drops tool results and large blocks.
An omp started before 0.141.0 has the older feed writer; there a refused snapcompact leaves the full context.

The model tabs show the agent's model and its next cheaper role.
A step on the cheaper tab sends `/switch` first.
Radar waits for the command receipt and the current model before it sends the step.
After ten seconds without confirmation, Radar sends nothing more and shows the unconfirmed result on the card.

## Send or cancel

A send can wait up to 8 seconds for a recommendation that costs about $0.004.
The full backend run has a 20-second limit; the send does not wait that long.
The offer holds your message and names its default choice.

Press Return or the send control again to choose the held default and send the message.
Outside a held offer, Return follows the **Return key** setting; `⌘⏎` always sends.
Press `esc` or edit the draft to cancel the held send without sending.

### The recommendation rule

The context before compaction must contain fewer than 450,000 tokens.
Then either condition can recommend snapcompact:

- Jev reports `unrecoverable >= 0.40`.
- The feed reports `cover < 0.30`, the message has at least 40 characters, and neither cue matches.

Only the coverage condition requires the character count and cue checks.
Character counts use `utf8.len`, not byte length.
Both cue patterns ignore case:

```python
STATUS_RE = re.compile(r"\b(status|where are we|what remains|progress|summar|recap|done\?|what'?s left|update me)\b", re.I)
GO_RE = re.compile(r"^\s*(yes|yep|ok|okay|go|go ahead|do it|proceed|continue|merge|push|ship|land|commit|sure|please do)\b", re.I)
```

Otherwise, the rule keeps the summary.
Jev's scores are model judgments, not proof that a summary preserves every detail.

One in five offers uses a deterministic flip arm that reverses the rule's choice.
The flip can offer snapcompact when the rule says keep.
When the rule says snapcompact and the flip says keep, keeping the summary becomes the held default.
Read the held default before you send again.

## A cold agent without a summary

The cold popup offers shake, snapcompact, compact, and handoff when no summary is available.
It also shows the warning rule and its settings.
These choices do not provide the restore action of an undoable summary.

The warning settings control when the context line shows the cold warning:

| Setting | Choices |
| --- | --- |
| Size | Off, 50K, 100K, or 200K tokens; default 100K. |
| Cost | Off, $0.50, $1, $2, or $5; default $1. |
| At reply | While you write, or always. |
| Learns | Keep the threshold, double it, or stop this card's warnings after you send while it warns. |

The steps settings enable shake, snapcompact, compact, handoff, and a cheaper model role.
These settings never disable the summary's undo actions or the recommender's send choice.
The learning choice applies to this card only during the current roster run.

## Prices and the catalog

The host reads `omp models --json` at startup and every six hours.
The catalog can therefore lag changes in omp's model rates.
Radar reads the current model from omp's feed, not the model of the previous request.
An older feed has no current model; Radar checks Tern's model id before a second command.

| Price | Rate for a cold return |
| --- | --- |
| Anthropic, one-hour cache write | Twice the input rate. |
| Anthropic, five-minute cache write | The catalog's `cacheWrite` rate. |
| OpenAI | The input rate. |
| Long context | The applicable long-context tier, when the catalog supplies one. |
| Zero or missing price | Show tokens instead of a dollar estimate. |

The prices and size projections are estimates, not bill quotes.

## Data and counters

A recommendation sends your message and transcript to OpenRouter's `typesafe/jev-1.14`.
This request leaves your machine.
The log appends `offer`, `choice`, and `popup` events to:

```text
~/.local/share/agent-radar/cold-offers.jsonl
```

No message or transcript text enters this log.
Every sandbox writes this log to its own plugin data folder, even with fixtures off.

Settings → General shows the counters.

Cold-return testing uses a fixture sandbox.
It does not prove touch, keyboard behavior, or delivery on a physical iPhone.

![Summary choices in the dark theme](../assets/screenshots/cold-popup-wide-dark.png)

![Held recommendation on the phone](../assets/screenshots/cold-held-rule-phone.png)
See [Limits](../reference/limits.md) for the other cache and platform limits.
