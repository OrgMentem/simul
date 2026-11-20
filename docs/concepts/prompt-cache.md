# The prompt cache

A model can reuse earlier context while its prompt cache is warm. When the
cache goes cold, the model has to read that context again. Simul estimates
the deadline and uses it to [order the queue](../decides/queue.md).

| State | Meaning | What you see |
| --- | --- | --- |
| Warm | More than a quarter of the cache lifetime remains. | An amber bar item and a cache line on the card. |
| Expiring | The cache is in the last quarter of its lifetime. | Red, with the time left. |
| Cold | The deadline passed, or the model can no longer use the cache. | A grey bar item and no cache line. |
| Unknown | Simul cannot tell when the model last used the cache or how long it lasts. | An amber bar item and no cache line. |

## How long the cache lasts

If omp records a lifetime, Simul uses the newest measurement for that
provider. If one turn reports both five minutes and an hour, Simul uses
five minutes. Without a measurement, Simul estimates the lifetime:

| Provider or model | Estimated lifetime |
| --- | --- |
| Anthropic | 5 minutes |
| OpenAI, GPT-5.6 and later | 30 minutes |
| OpenAI, earlier models or an unrecognized model name | 5 minutes |
| Google | 3 minutes |
| Other providers without a measurement | Unknown |

For OpenRouter, the provider in the model name determines the estimate.
For example, `openai/gpt-5.6-sol` uses the OpenAI estimate.

## When the clock starts again

The clock starts at the last request that read or wrote the cache.
If omp records a successful background refresh, the clock starts again
at the time omp sent that request. A confirmed cache miss without a write
makes the cache cold. A failed refresh does not extend the deadline.

For agents other than omp, Simul starts the estimate when the agent stops
or begins to wait. If Simul cannot tell which transcript belongs to an
omp agent, its cache can show **unknown**.

## What a compaction changes

A switch to another model or a compaction drops the current cache.
After omp compacts an idle session, its summary has no cache of its own
until the next send. The context from before compaction keeps its original
deadline; the summary does not extend it.

After idle compaction, you can [choose what context your next reply uses](../guide/cold-returns.md).
