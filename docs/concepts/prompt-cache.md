# The prompt cache

When Simul knows the cache's lifetime, the cache line shows how much of it remains.
The prompt cache keeps a copy of input the model has already read, such
as earlier messages. Once the cache goes cold, the model reads the input
again and the next reply can cost more. Simul uses the cache state to
[order the queue](../decides/queue.md).

| State | What it means |
| --- | --- |
| Warm | The model can reuse the input. More than a quarter of the cache lifetime remains. |
| Expiring | The model can still reuse the input. The cache is in its last quarter. |
| Cold | The deadline has passed or the model can no longer reuse its earlier input. |
| Unknown | Simul does not know when the model last used the cache or how long it lasts. |

See [The Agents view](../guide/agents-view.md#cache-line-how-much-time-remains)
for how to read the line. See [The bar item](../guide/bar-and-hotkey.md)
for how SketchyBar shows these states.

## How long the cache lasts

Point at the cache line to see the estimated time left. Simul uses the
latest lifetime that omp records for the provider. If a turn reports
five minutes and an hour, Simul uses five minutes. Without a
measurement from omp, Simul uses these estimates:

| Provider or model | Estimated lifetime |
| --- | --- |
| Anthropic | 5 minutes |
| OpenAI, GPT-5.6 and later | 30 minutes |
| OpenAI, other models or an unrecognised model name | 5 minutes |
| Google | 3 minutes |
| Other providers | Unknown |

For OpenRouter, Simul uses the provider in the model name. For example,
`openai/gpt-5.6-sol` uses the OpenAI estimate.

## When the clock starts again

The estimated time left can increase. After the model reads or writes the
cache, Simul counts from when that request began. When omp records a
successful background refresh, Simul counts from that request. A failed
refresh does not extend the deadline. A confirmed cache miss without
a write makes the cache cold.

For agents other than omp without a linked transcript, Simul counts
from when the agent stops or begins to wait. If Simul cannot match an
omp agent to its transcript, it shows an unknown cache state.

## What a compaction changes

The context note can show how much smaller the context is after
compaction. When omp compacts, it can shorten the conversation to a
summary. Your next reply usually uses that summary, which has no cache
of its own until the next send. After idle compaction, the original
conversation keeps its cache deadline. A different model cannot reuse
that cache.

See [Cold agents and compaction](../guide/cold-returns.md) to choose
what context your next reply uses.
