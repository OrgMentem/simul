# The prompt cache

Each agent gets one of four cache states. They need a clock (when the cache was
last used) and a lifetime (how long it lives after that).

| State | Means | Colour |
| --- | --- | --- |
| warm | The cache lives, with more than a quarter of its lifetime left | amber in the bar; on a card, the plain cache line |
| expiring | The last quarter of its lifetime: `deadline - now <= lifetime / 4` | red, with the minutes left |
| cold | The deadline passed, or something since the last request dropped the cache (a compaction, or a switch to another model) | grey in the bar; a card has no cache line |
| unknown | The clock or the lifetime cannot be told | as warm in the bar, never red; a card has no cache line |

**The lifetime.** In this order, and the shorter one when unsure:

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

**The clock.** For an omp agent, the start of its last request that used the
cache (`message.timestamp` of the last assistant turn that read or wrote cache
tokens; Anthropic counts the lifetime from the start of the request). A compaction
or a switch to a different model after that turn marks the cache cold at once:
in 118 compactions in a sample of omp transcripts, 110 were followed by a cold
turn; model switches, 7 of 10. Other changes (thinking level, mode) are not
counted: they were followed by a cold turn in 18% of cases or fewer. For an agent
that is not omp there is no transcript here, so only the rule for its `model`
applies, counted from when the agent stopped or began to wait (an estimate, a
little generous by the length of the last answer); a model no rule covers is
`unknown`.

**Which transcript.**

- *Exact:* Tern itself says which session file an omp agent writes
  (`tern inspect --json`, `omp_session_file`). That is the link.
- *By directory:* when Tern names none for an omp agent, Agent Radar takes the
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
