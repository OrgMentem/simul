# The quota file

Write the quota file to show your own numbers in the
[quota rings](../guide/agents-view.md#quota-rings-what-each-provider-has-left) in place of omp's.
Use `${XDG_STATE_HOME:-$HOME/.local/state}/simul/quota.json`. Simul does not read it on Windows.

Simul reads the file when you open the rings. A file that is up to 15 minutes old replaces omp's
numbers completely, so list every provider you want to see. Simul uses `omp usage` instead if the
file is missing, older, larger than 64 KiB, not valid or has no provider that it can show.

```json
{
  "simul_quota": 1,
  "at": 1800000000,
  "providers": [
    {
      "id": "claude",
      "name": "Claude",
      "provider": "anthropic",
      "left": 28,
      "time_left": 22,
      "window": "Weekly",
      "resets_at": 1800133200,
      "tone": "warn"
    }
  ]
}
```

| Key | Required | Meaning |
| --- | --- | --- |
| `simul_quota` | Yes | The version of the format, `1`. |
| `at` | Yes | When you read the numbers, in Unix seconds. |
| `providers` | Yes | The rings in the order to show them, at most 24. |

Each entry in `providers` is one ring. Simul leaves out an entry without a valid `id`, `name` and
`left`, and an entry whose `id` came before.

| Key | Required | Meaning |
| --- | --- | --- |
| `id` | Yes | A name of your choice, up to 64 bytes. |
| `name` | Yes | The provider's name, up to 40 bytes. |
| `left` | Yes | Percent of the quota that is left, from 0 to 100. |
| `time_left` | No | Percent of the window's time that is left, from 0 to 100. It places the mark on the ring. |
| `window` | No | The window's name, such as `Weekly`, up to 40 bytes. |
| `resets_at` | No | When the window resets, in Unix seconds. |
| `tone` | No | `good`, `warn` or `bad`. Without it, 40 and more is green, 15 and more is amber, and less is red. |
| `provider` | No | omp's ID of the provider, such as `anthropic` or `openai-codex`. Simul highlights the ring in cards of agents that use it. |
| `icon` | No | omp's ID of the provider whose logo to show, if it differs from `provider`. Simul shows two letters of the name if Tern has no such logo. |
| `stale` | No | `true` dims the ring and calls it an old reading. |

Write the whole file to a temporary file in the same folder, then rename it over `quota.json`, so
Simul never reads half a file. Write it again at least every 15 minutes, also when no number changes.
