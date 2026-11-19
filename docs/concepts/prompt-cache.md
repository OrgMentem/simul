# The prompt cache

Each agent gets one of four cache states. They need a clock (when the cache was
last used) and a lifetime (how long it lives after that).

| State | Means | Colour |
| --- | --- | --- |
| warm | The cache lives, with more than a quarter of its lifetime left | amber in the bar; on a card, the plain cache line |
| expiring | The last quarter of its lifetime: `deadline - now <= lifetime / 4` | red, with the minutes left |
| cold | The deadline passed, or something since the last request dropped the cache (a compaction, or a switch to another model) | grey in the bar; a card has no cache line. A drop shows at once: the card no longer counts down to the old deadline |
| unknown | The clock or the lifetime cannot be told | as warm in the bar, never red; a card has no cache line |

## The lifetime

In this order, and the shorter one when unsure:

1. *Measured.* omp's transcript says how long the cache it wrote lives
   (`usage.cttl`: `ephemeral1h` is 3600 s, `ephemeral5m` is 300 s; both in one turn
   take the shorter). The newest measurement for the agent's provider wins; it
   outranks every rule. This is what separates `claude-opus-5-5` (one hour in omp)
   from `claude-opus-5` (five minutes).
2. *A sourced rule* for the provider and model, ported from
   [Collie](https://github.com/AltanS/collie) (see [Credits](../index.md#credits)), with
   the page, quote and date each was read (`cache.luau`, `cache.RULES`):

   | Provider | Lifetime | Source | Confidence |
   | --- | --- | --- | --- |
   | Anthropic | 5 min | Anthropic prompt caching docs: "By default, the cache has a 5-minute lifetime." (read 2026-08-24) | documented |
   | OpenAI, GPT-5.6 and later (`gpt-5.6-sol`, `gpt-6-astra`, …) | 30 min | OpenAI prompt caching guide (read 2026-08-24) | documented |
   | OpenAI, earlier models or a name that does not parse | 5 min, the low end of "5 to 10 minutes" | same page | documented |
   | Google | 3 min, the low end of "3-5 minutes" | OpenRouter's restatement (read 2026-08-24) | reported |

   OpenRouter is a gateway: the vendor in the model id (`openai/gpt-5.6-sol`)
   picks the rule. The dates are Collie's reading dates and were not re-read here.
3. *Unknown.* A provider no rule covers (Muse, Command Code, xAI, …) has no
   lifetime unless the transcript measured one; its agent is `unknown`.

## The clock

Simul starts the clock at the last request that read or wrote cache tokens.
When omp 19 records a background refresh that hit or rewrote the cache,
Simul restarts the clock at the refresh's send time. A confirmed miss with
no write makes the cache cold. A failed refresh supplies no new deadline.
A compaction or a switch to another model also marks the cache cold:
in 118 compactions in a sample of omp transcripts, 110 were followed by a cold
turn; model switches, 7 of 10. Other changes (thinking level, mode) are not
counted: they were followed by a cold turn in 18% of cases or fewer. For an agent
that is not omp there is no transcript here, so only the rule for its `model`
applies, counted from when the agent stopped or began to wait (an estimate, a
little generous by the length of the last answer); a model no rule covers is
`unknown`.

## omp's idle compaction

omp can compact an idle session before its cache goes cold, so the summary call
reads the warm cache. The guide's [omp's idle compaction](../guide/idle-compaction.md)
shows what Simul draws for it and what a reply does; this section has the
rules behind it.

Simul follows omp's own settings. Each omp's feed carries the settings it holds
(`idle_compaction`, omp/FEED.md): omp reloads its config files within 200 ms of
a change, in every running omp, and the feed writer writes them again at once.

| Condition (omp 18.22, `session/idle-maintenance.ts`) | Setting |
| --- | --- |
| Idle compaction is on | `compaction.idleEnabled` (default off) |
| The context has at least the threshold | `compaction.idleThresholdTokens` (default 200K), against the feed's context tokens |
| The agent is idle, not waiting on a question | — |
| The cache can expire | not `openai-codex` (omp's persistent-cache catalog axis) |

When it runs:

- A one-hour cache (a measured `ephemeral1h`): `last + min(0.9 × lifetime, lifetime − 10 s) − 5 s`,
  which is 6 min 5 s before cold, or at once when the turn ends after that point.
- Any other cache: `compaction.idleTimeoutSeconds` (60 to 3600 s, default 300) after the
  turn ends. A 5-minute cache is cold by then at the default, so its line shows no
  compaction; OpenAI's 30-minute cache gets its point 5 minutes after the turn.
- omp starts that delay again when `idleEnabled`, `idleThresholdTokens` or
  `idleTimeoutSeconds` changes while the agent is idle. The feed carries the
  moment (`changed_at`), and Simul counts from it.

Why the cache line keeps one colour scale through the compaction: the cold
deadline is still what a reply costs. After the compaction the context from
before it stays cached until its own deadline and no longer, because the
compaction call does not refresh it, and a reply in Simul restores it first. A
probe on 2026-11-17 (omp 18.22.0, Opus 5.5, one-hour cache) showed both sides. A
remote compaction at 54 min and a rewind at 62 min wrote the messages again
(20,543 tokens); a rewind right after the compaction read 125,951 tokens from
the cache and wrote 60. The summary itself has no cache until a send writes it.
So the line's colour says how close cold is, and its dashes say which context a
reply finds. Simul restores that context only behind omp's idle summary (a
remote compaction with the reason `idle` and no user message since, the cold
return's `Cold.summary`). After any other compaction the window drops the
undo window (`lib/wmodel.luau`), so the card is cold and has no line. After
the idle summary the mark stands at the feed's `compaction.at`, so the dashes
never pass it.

## Which transcript


- *Exact:* Tern itself says which session file an omp agent writes
  (`tern inspect --json`, `omp_session_file`). That is the link.
- *By directory:* when Tern names none for an omp agent, Simul takes the
  newest transcript of the agent's directory (the folder omp names after it under
  `~/.omp/agent/sessions`), but only for an agent that is alone in its directory.
  Two omp agents in one directory that Tern cannot tell apart are *ambiguous*, and
  their cache is `unknown`: it would be a guess. The newest file can also belong
  to an omp that is not in Tern; that failure is not detected. omp's folder naming
  for the system's temporary folder is not followed, so an agent there stays
  `unknown`.
- A transcript is trusted only when it was read at least a second after the agent
  changed state, so the entry that ended the turn is in it. Until then the agent
  is `unknown` (amber).
