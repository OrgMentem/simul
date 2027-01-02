# simul-feed: the omp status file (schema 1)

`omp/simul-feed.ts` is an omp extension. Inside every interactive omp
(the TUI main session) it keeps one JSON file that holds what Simul's
host half otherwise derives from the session transcript. A fresh, validated
file replaces transcript reads unless the writer omitted detail that the card
needs. The host still batches pid checks. This document is the whole contract:
a reader needs nothing from the TypeScript.

## 1. Where and when

| Item | Value |
| --- | --- |
| Folder | `~/.omp/run/simul/` (mode 0700). The omp side honours `SIMUL_FEED_DIR` (tests and canaries only). |
| File | `<session_id>.json` (mode 0600), one per live interactive omp session. |
| Other names | `.<session_id>.json.<pid>.tmp` are temp files of a write in progress. Ignore every name that does not end in `.json` or starts with `.`. The folder `inbox/` holds messages (§9); `<session_id>.ask` holds the open ask's form (§4.10); `<session_id>.outline`, `.rewind` and `.rewound` serve the rewind on the card (§4.16). The folder `history/<session_id>/` holds the conversation that `omp/history.ts` writes for the open card. It goes with the other files of its session: when the writer removes them, and when an omp starts and finds it with no feed file. The folder `expect/` holds what Simul says before it types a text (§4.17). The folder `picks/` holds the roles and efforts that you pick on a card (§9.2). The folder `questions/` holds what omp asks at its pane, one file for each omp process (§4.18). |
| Atomicity | The writer uses a temp file and same-directory `rename`. Readers must still guard reads and decode, validate nested fields and keep the facts already taken on failure. Tern's own `tern.fs.write` is not atomic (0.9.12 overlap probe); do not reuse that API as an atomic replacement. |
| Size | At most 61 440 bytes (see §6). Read with `tern.fs.read(path, 65536)` inside `pcall`: that call raises on a larger file and on a missing file. Typical size: 2–8 KB. |
| Created | Within 250 ms after omp binds the session (`session_start`) or finishes a pending start-model choice (§9.1). omp writes no transcript at bind, so the feed closes the "fresh omp has no file" gap (O10). |
| Rewritten | Within 250 ms after any change, at most 4 times a second. A write with no change in content is skipped. |
| Heartbeat | Rewritten every `heartbeat_s` (60) seconds even with no change: `updated_at` and `seq` move, `rev` does not. |
| Removed | On `session_shutdown` or a change of session (`/new`, `/resume`, fork, branch), the departing writer removes its publication only if it still owns the file. A second pane can publish the same session. Writers serialise publication and cleanup with the lock in `.publication.db`. |
| Stale files | A killed or crashed omp leaves its file. The next omp to start removes files whose `pid` is dead (5 s after its start). Until then the reader must reject them (§3). |

Not written: omp in `print` or `json` mode, ordinary `rpc` mode (including
ACP), omp with `--no-extensions`, and omp builds that do not load the extension.
An explicit `SIMUL_FEED_DIR` also enables an RPC main session's feed for
isolated checks. Never point that variable at the live folder during a check.
Subagent sessions write no file of their own: they appear as rows in their main
session's `subagents`.

## 2. Value rules

- Times are epoch **seconds** as JSON numbers with millisecond precision
  (`1793840123.456`). They come from the omp process clock.
- `null` means "not known". A reader treats a missing key the same as `null`
  (Luau: both are `nil` after `tern.json.decode`).
- Text limits are in Unicode code points, as `utf8.len` counts them. A cut text
  ends in `…`, exactly as `Progress.clip` (lib/progress.luau) cuts it.
- A "line" value went through `Progress.line`: whitespace runs are one space,
  one leading and one trailing space are dropped, then the clip.
- Arrays are JSON arrays; an empty one is `[]`.
- No key is a Luau keyword.
- Readers ignore unknown object keys. Schema 1 additions do not change existing field meanings.

The writer tag `tern-radar-feed` keeps its old name so readers accept existing feeds.
The custom type `simul-moved` is the note before the first turn after omp's
`/move` to another project, typed or through Simul: omp says that the paths of
earlier turns moved too, and this note says that they did not. A move between
checkouts of one project brings none.
The custom types `tern-radar-crew`, `tern-radar-workers` and
`tern-radar-lineage` keep their old names because omp session files hold them.

## 3. Reader: which file, and when to trust it

1. **Session id.** Tern names the session file of an omp pane in `tern inspect`
   (`omp_session_file`): `…/<ISO-time>_<session_id>.jsonl`. The id is the part
   after the last `_` and before `.jsonl`
   (`string.match(base, "_([^_/]+)%.jsonl$")`). The status file is
   `<folder>/<session_id>.json`.
2. **Decode.** `pcall(tern.fs.read, path, 65536)`, then
   `pcall(tern.json.decode, text)`. On a failure or a missing file, use
   the transcript path (§8). The facts taken from the last good table stay
   until that read replaces them.
3. **Reject** the table, and use the transcript path, when any of these holds:
   - `schema ~= 1` (a newer writer: fall back, never guess);
   - `writer ~= "tern-radar-feed"`;
   - `session_id` differs from the id in the file name;
   - `session_file` is missing or differs from Tern's exact session file;
   - the `pid` is dead or its liveness is unknown. The host batches due pids
     into one `ps` call, at most once per 60 s per writer (`pid`,
     `bound_at`) of a session, and a new writer at once; failed checks
     cannot prove liveness. A successful answer holds for 90 s, so it covers
     the next check while that one runs;
   - `now - updated_at >= 90` (1.5 heartbeats), including files older than
     120 s. Stale or invalid files select transcript fallback without clearing
     carried facts.
   The host stores only the pid check's identity, times and answer in `feed_pids_v1`, so
   reloads do not restart the 60 s cadence. A write failure prevents a new
   check from starting. Feed payloads never enter this key.
4. **Changes.** `rev` grows by one with every write whose content changed; `seq`
   with every write. The pair (`pid`, `bound_at`) names one writer: a new pair
   is a new omp process or an extension reload. Re-run the folds that depend
   on the content only when (`pid`, `bound_at`, `rev`) changed. Two panes on
   one session share the file: the writer with the older `bound_at` is accepted
   again only when its `updated_at` is 90 s or more past the newer one's last,
   and a pane takes no feed whose `pane` names another pane on the same session.
5. **Freshness.** Adoption requires age below 90 s and a known live pid.
   Timestamps at most one second ahead tolerate `os.time()` rounding;
   farther-future timestamps fail validation before changing reader state.
   Use read time for `Link.checked`; `cache.GRACE` covers the 250 ms debounce.
   A 60 s boundary (before 0.64.8) let the heartbeat cross it when a timer ran
   late, and cleared liveness while each check ran: a quiet working agent lost
   its feed for a poll every minute, and an omp before 0.63.0 its open card's
   stream until a transcript read ended. Cached liveness can delay dead-pid
   rejection by at most 90 s.
6. **Unlinked panes (O10).** The writer emits its file before the transcript
   exists, but this reader adopts it only after Tern supplies an exact
   `omp_session_file` link. Cwd matching of feed files is not implemented;
   ambiguous links keep the existing transcript fallback.

## 4. Fields

`T` is a number (epoch seconds), `N` a number, `S` a string, `B` a boolean.
"Hook" says which omp extension event sets it. "Replaces" names the Simul
value it stands in for.

### 4.1 Identity and liveness

| Key | Type | Meaning | Hook | Replaces |
| --- | --- | --- | --- | --- |
| `schema` | N | `1`. | — | — |
| `writer` | S | `"tern-radar-feed"`. | — | — |
| `session_id` | S | omp session id (`sessionManager.getSessionId()`), `[A-Za-z0-9._-]+`. | `session_start`, `session_switch` | — |
| `session_file` | S? | Absolute path of the session `.jsonl` (`getSessionFile()`). The file may not exist yet: omp writes it at the first assistant message. | same | `Link.path` |
| `cwd` | S? | omp's working directory. | every write | the `cwd` fallback input (`cache.fallback`) |
| `lineage` | object? | Who spawned this session, from the newest `tern-radar-lineage` custom entry of the session (the `simul_spawn` tool's, or a later leave by your prompt, §4.3, which copies it with `reports_to: "user"` and a new `at`): `{ parent_session: S, parent_pane: N, reports_to: "parent" \| "user", spawn_id: S, at: T }`. `null` when no parent is recorded (the agent reports to the user). Writers before 0.119.0 omit it. | `session_start`, replay | — |
| `forked_from` | S[] | The sessions this one continues, nearest first, at most 16: the header's `parentSession` (an id, or the old session's file), then that session file's header, and so on. omp's Edit & resend, Rewind to here, `/branch`, `/fork` and a handoff write one; `/new` writes none. `[]` for a session that continues none. Older writers omit it. | `session_start`, a session change | `Links.crews` |
| `forked_copy` | B? | `true` when the header says that this session rewound nothing: a `forkTrigger` other than `rewind`, `edit` and `retry` (a `/fork`, `--fork` or `/btw` copy, or a `linked` session, which copies nothing), or, without a trigger, a `parentSession` that is an id, not a file (omp 19.4's `/fork`; its turn's **Fork** and `/btw` name a file, so they give no field). Omitted otherwise and by older writers. | with `forked_from` | `Rewound.observe` |
| `pid` | N | omp process id. | — | — |
| `pane` | N? | The Tern pane this omp runs in (`TERN_PANE`), `null` outside Tern. Only a session in a pane can stand for a lead (below). Older writers omit it. | every write | — |
| `omp_version` | S? | omp build, e.g. `"18.16.0"`. | load | `Link.version` (`cache.runtime_version`) |
| `bound_at` | T | When this extension instance bound the session (process start, or extension reload). | `session_start` | — |
| `reset_at` | T? | Time of the last `reset_boundary` in this session. The reader can retire requests from before `/clear` even if it missed the empty turn. | replay | `Links` |
| `inbox` | N? | The inbox message shape (§9): `2` since 0.213.0, `1` in 0.212.0; `null` when its omp is older than 19.1, whose `sendUserMessage` cannot give the model a message as an agent's. Writers before 0.212.0 omit it. A sender sends only to its own shape. | load | — |
| `heartbeat_s` | N | Heartbeat period, seconds (60). | — | — |
| `updated_at` | T | When this file was written. | every write | — |
| `seq` | N | Writes by this writer, heartbeats included. | every write | — |
| `rev` | N | Writes whose content changed. | every write | `Link.size`/`mtime`/`xseen` (the change key) |
| `changed_at` | T? | When `rev` last grew. | every write | `Link.changed` |

### 4.2 State

| Key | Type | Meaning | Hook | Replaces |
| --- | --- | --- | --- | --- |
| `state` | S | `"working"`, `"idle"` or `"waiting-for-input"`. Waiting wins over working: an open `ask`, a tool approval prompt, a plan review, or any other open question of §4.18, also one from an `eval` cell. Without that record (an older writer or omp), an ask from an `eval` cell sets no wait: `state` stays `working` and only `ask_file` shows it. Working: between `agent_start` and an `agent_end` without `willContinue`. | `agent_start`, `agent_end`, `tool_execution_start/end` (ask), `tool_approval_requested/resolved`, `plan_review_requested/resolved`, omp's dialogs (§4.18) | Tern's `agent_state` stays the card's source; this is a cross-check, the only state for panes Tern does not report, and it overrides a Tern `working` that omp never started (`Feed.settle`) |
| `sphere_policy` | object | `{ state: S, reason?: S, restart?: [{ item: S, spheres: [S] }] }`: the session's sphere policy. See below. | every write | — |
| `state_since` | T | When `state` last changed. | same | — |
| `wait` | object? | The newest open wait: `{ kind: "ask" \| "approval" \| "plan_review", label: S, since: T, ids?: S[] }`. A question of §4.18 sets one of kind `approval` for an approval, else `ask`. `label`: the ask's first question (≤ 600), or `waiting for user input` for an ask with no `questions` list (an HTML form); the approval reason, else `<tool> approval`; the plan title, else `plan review`. `ids`: one short id for each open wait, oldest first, at most 8; an id stays the same until that wait ends (all questions of one ask have one). A question of §4.18 has the `id` of its record here. Older writers omit it. | same | A dismissal of the card ends when one of the waits it covered is over and another is open (`simul.waits_on`) |
| `compacting` | B | An automatic compaction runs. | `auto_compaction_start/end`, `session_compact` | — |
| `retrying` | B | omp waits to retry a failed request. | `auto_retry_start/end` | — |
| `run` | object | The agent loop: `{ started_at: T?, ended_at: T?, will_continue: B }`. `will_continue`: the last `agent_end` had a continuation scheduled. | `agent_start`, `agent_end` | — |
| `step` | object | The last LLM step: `{ index: N?, started_at: T?, ended_at: T? }`. | `turn_start`, `turn_end` | — |

The feed reads the policy bridge (`Symbol.for("simul-spheres.policy")`, version 1)
on every write. A change in `sphere_policy` advances `rev`. The size guard
keeps the field.

| State | Meaning | Reasons |
| --- | --- | --- |
| `unavailable` | The session runs without the policy. | `unreadable`, `invalid_file`, `wrong_version`, `plan_failed`, `rollback_failed`, `extension_unavailable` |
| `degraded` | The policy applies, but a deny or restriction does not. | `deny_skipped`, `rewrite_failed`, `needs_restart` |
| `applied` | Every deny and restriction applies. | — |
| `not_configured` | There is no spheres file. | — |

With reason `needs_restart` after a touch, `restart` lists up to six
start-only items that the touch closed, such as `skill:spheres-kit`. A
skill is listed only if the session loaded it; omp before 19.4.3 does not
report its skills, so every closed skill is listed. Each item has up to four
`spheres`: the touched spheres that closed it, or `@project` for a project's
deny entry. A bundle bind that fails during a folder move gives `needs_restart`
without `restart`; at any other time it gives `unavailable`. After the first,
a later touch in that session can add `restart`.

Without the bridge, the feed uses `unavailable` with `extension_unavailable`
if the active spheres file exists: `spheres.json`, or `kit-journal/.policy-file`
in Simul's state folder when `.policy-origin` there names that path. Otherwise
it uses `not_configured`.
The feed checks for this file on each write without reading it.

### 4.3 Turn facts (lib/transcript.luau `Transcript.parse`)

A **turn** starts at a user prompt that is neither `synthetic` nor
`attribution = "agent"`, or at an agent message (`attribution = "agent"`
with a Simul message envelope, §9) that begins an omp run. It ends at an
assistant message with a `stopReason` other than `"toolUse"`, or with no
`stopReason` and no tool call. Another agent's message that omp takes into a run starts none:
since 0.213.0 it arrives as an aside, after the run's running tool calls or
after its last reply while the run lasts; the writer knows a run from
`agent_start` and its first model message, and a replay (no run events),
like the transcript fold, joins such a message to a turn that works. Before
0.213.0 omp marked it `steering: true`, and such a steer joins the running
turn at any point. That turn keeps its prompt, its sender (`turn.start_env`),
its stream and its `turn.hands`, and it works again (an abort that follows
ends it). `turn.steers` lists the message's envelope. A steer you type
(no envelope) still starts a turn. The writer hides agent-attributed user messages
without an envelope.

When you stop omp before the model read another agent's message, omp only adds
that message to its context and starts no turn for it. Such a message starts no turn here and is in no
`turn.steers` yet. It waits, at most 16 of them, and the next turn that
starts lists it in `turn.steers`: that turn gives it to the model. Such a
message follows a reply that ended as your stop (omp emits it before
`agent_end`), or, live, comes with no run active. When you continue the
stopped turn with no prompt, what waits joins it: live at the first reply, in a
replay at omp's `developer` directive (`userInitiated: true`). In a replay, any
other reply with no prompt between means that the first message that waits
started that turn (a manual retry leaves no directive, so a replay reads it
so). omp's resume notice is no reply. A session reset drops what waits. These are the transcript fold's
rules, applied to the same messages as omp emits them (`message_end`), and at
bind time to the session's own entries (so a resumed or reloaded session has
its facts at once).

A prompt from a `/collab` guest starts a turn as yours does, also while the
agent works. omp keeps it as a custom message (`collab-prompt`,
`attribution: "user"`, the guest's name in `details.from`). `turn.guest`
names the guest. The guest chose that name, so it proves nothing, and the
text is never read as an envelope or a `[NAME session]` prefix. The prompt
also counts in `compaction.user_since`, so no undo of a compaction drops it.

A native omp message (`irc:incoming`) from another omp process also starts
a turn when it is the first message of a live omp run. omp names such a
sender `<pid>` or `<pid>/<agent id>`. A message from an agent of the same
process, such as a subagent's report, starts none: it wakes omp for the
turn that started that agent, so the run goes on with that turn as a hidden
message. The writer tracks the first message after
`agent_start`, even before an assistant responds. It takes the text from
`details.message`, not from omp's `<irc>` wrapper. `turn.start_irc` names
the sender; `turn.start_env` stays absent. If this turn later takes a
Simul message, `turn.steers` records that delivery.
An omp message that opens a turn does not change Simul's open requests or
cause an automatic report. Any later `irc:incoming` in the same run stays
hidden, including one after a complete reply. The transcript reader uses an
`irc:incoming` entry as the turn's start only when its `details.id` matches
the live feed's `start_irc.id`. It uses that boundary to recover earlier
replies and the text before tool calls. Without the live marker, replay and
the transcript reader keep every `irc:incoming` hidden. After a restart,
the reply reads as a later reply of the preceding turn until the next turn.

A turn can hold several **replies** (complete ended messages, `stopReason`
`"stop"` or `"length"`): after a reply, a hidden message can make omp go on
(a rule check's `ttsr-injection`, an `advisor` review, an `async-result`,
one of omp's `developer` reminders) or a stop hook can, with no entry at all.
The writer keeps each later reply's **kinds**: the `customType` of each
`custom` message or `custom_message` entry, `developer`, `agent` for a user
message attributed to another agent or another agent's steer, and `custom` for any other injected one,
seen between the reply before and this one; each kind once, at most 4 of at
most 40 code points. omp writes many hidden messages (its to-do reminder,
custom message entries) to the session with no message event, so when a
later reply ends the writer reads them from the session's entries, back to the
reply before (at most 2 000 entries; the message events stand in when that
walk does not reach it). A hidden message before the turn's first reply is
part of the work, not a kind.

| Key | Type | Meaning | Replaces |
| --- | --- | --- | --- |
| `turn.started_at` | T? | Time of the current turn's prompt. | `Transcript.turn_start(pane)` |
| `turn.prompt_id` | S? | Session entry ID of the prompt, when known. Rewind uses it to distinguish nearby prompts. | `Stream.prompt_id` |
| `turn.working` | B | A prompt, another agent's steer, a tool call or a tool result came after the last ended turn, or no turn ended yet. | `not Transcript.finished(pane)` |
| `turn.prompt_from` | S? | NAME of a prompt that starts with `[NAME session]` (NAME ≤ 40 bytes). | `TurnFacts.prompt_from` |
| `turn.start_env` | object? | The envelope of the prompt that began this turn. The field is absent when the opening prompt has no Simul envelope. A steer never replaces it. | `TurnFacts.prompt_env` |
| `turn.prompt_env` | object? | The newest envelope the turn took: its last steer, otherwise `turn.start_env`. Simul keeps this field for message receipts from senders running 0.340 or earlier. Current readers use `turn.start_env` and `turn.steers`. | — |
| `turn.start_env.id` | S | Message id, 1–64 ASCII letters, digits, `_` or `-`. | exact crew edge |
| `turn.start_env.from_pane` | N | Positive integer sender pane id. | exact prompt sender |
| `turn.start_env.from_title` | S | Readable sender title from the envelope. Both sending and receiving parsers clip it to 200 code points. | sender label |
| `turn.start_env.expects_reply` | B | Whether the sender requests a reply. False never implies waiting. | edge `awaits` |
| `turn.start_env.reply_to` | S? | Id of the message this message answers, with the same id syntax. | closes that edge |
| `turn.start_irc` | object? | `{ id: S, from: S, label: S? }` for a native omp message that began a live turn. `id` and `from` are nonempty opaque strings, at most 64 code points each. `label` is a single line of at most 200 code points, absent when empty. | `TurnFacts.start_irc`, `Stream.start_irc` |
| `turn.guest` | S? | The name of the `/collab` guest whose prompt began this turn: one line of at most 64 code points, `Guest` when omp gives none. Absent for every other turn, and from writers before 0.476.5. Never beside `turn.start_env` or `turn.start_irc`. | `Stream.guest`; the bubble says `<name> (guest)` |
| `turn.task` | S? | The request this turn works on, set when the turn began: `turn.start_env.id` when that envelope expects a reply, else the request that the hand it answers was about while that request still waits for a reply (§4.3, the report's `re:`): the writer records, for every hand this agent sends to a turn's sender (before any steer from that sender in the turn), the request that turn worked on, so the answer to a question, and the reply to an acknowledgement of that answer, both work on it; `null` when there is none, also for a turn you began and for a follow-up to a report that answered its request. A later hand that answers it does not clear it. When the automatic report answers a later request that the turn took (a steer, after a leave cancelled the first request or a reply closed it), the field names that request from then on, also after a replay (the `simul-answered` entry). Writers before 0.225.1 omit it. | `TurnFacts.task`: only a reply to it keeps a worker reported (`Links.prepare`) |
| `turn.re_question` | B? | Whether the prompt that began this turn answers a question of this agent, fixed when the turn began (like `turn.task`; a steer never changes it): `true` when `turn.start_env.reply_to` names a hand of this session that expected a reply, `false` when it names one that expected none (a report, a reply or a message, the automatic report included: its id is known before the delivery waits for the receipt, and a `simul-answered` entry keeps it across a replay), `null` when there is no start envelope, no `reply_to`, or a hand id this writer does not know (the writer keeps its newest 64 hands). Writers before this field omit it. | `TurnFacts.re_question`: used by `Links` `request`: `false` makes the turn's request known: none (an answer to a report asks for nothing, and no request closed), unless `turn.task` names an open one |
| `turn.steers` | object[] | Another agent's messages that omp took into this turn as steers, and those that waited for it (above), oldest first, at most 16 (the newest kept), each an envelope with the keys of `turn.start_env`. Each counts as delivered: a reply among them closes its request, a request among them is taken. The writer sends `[]` when there are none. Resets with `turn.hands`. | `TurnFacts.steers` |
| `turn.say` | S? | omp's newest text of the current turn while `turn.working` (≤ 400); `null` once the turn ended, and after another agent's message joins the turn (a steer, an aside or an `irc:incoming` message) or an `ask` gets its result, until the agent writes text again (text of white space alone is none). | `Transcript.say(pane)` |
| `turn.say_at` | T? | When omp wrote `turn.say` (its assistant message's time); `null` whenever `turn.say` is. Writers before Simul 0.413.4 omit it; a reader treats a bad value as absent. | `Transcript.say_at(pane)` (the host's mid-turn classifier waits for 15 s of silence after it) |
| `turn.needs_you` | object? | The agent's open request to you while the turn works: `{ action: S, at: T }` from its newest `needs_you` call (below), `action` the call's text as a line of at most 160 code points, `at` when omp wrote the message with the call. A later assistant message with text ends it (text in the same message as the call does not; text of white space alone is no text), and so does a prompt, another agent's message that joins the turn (a steer, an aside, an `irc:incoming` message), the result of an `ask` (also one an `eval` cell made: your answer), or the turn's end. `null` when there is none. Writers before Simul 0.413.4 omit it; a reader treats a bad value as absent. | `Transcript.needs_you(pane)` |
| `turn.work` | object? | Optional whole-turn tally: `{ kinds: [{ name: S, n: N }], calls: N, failed: N, thoughts: N }`. See the rules below. | `Transcript.work(pane)` |
| `turn.prompt` | S? | The prompt that began this turn: text parts joined with `\n`, or `details.message` for an omp message. The writer clips it to 2 000 code points; the size guard can cut it to 400 and then 80 (§6), and never removes it. | `Transcript.stream(pane).prompt` |
| `turn.answers` | object[]? | The user's newest `ask` answers in this turn, one per named form field in form order, at most 8: `{ question: S, answer: S }` as omp's result `details.answers` gives them (a multi-select's labels joined with `, `, free text as `Other: …`, `""` when left empty), question ≤ 600 and answer ≤ 600 code points. A password field's answer is masked as `•` (at most 12). The writer records answers only for a call that this turn showed (its form names the password fields). An omp before HTML forms gives `{ question, selectedOptions, customInput }` (or `results` of those), mapped to the same rows. `[]` until one is answered. If the size guard omits this field, the reader takes answers from the transcript for the same turn. | `Stream.answers` |
| `turn.answers_at` | T? | When `turn.answers` arrived. | `Stream.answers_at` |
| `turn.answers_after` | N? | Nonnegative integer: how many of the turn's items, those in `turn.items_omitted` included, came before `turn.answers`. The card draws the answers there. The size guard keeps it. Writers before Simul 0.497.2 omit it, and the reader then goes by the times of the calls; it treats a bad value as absent. | `Stream.answers_after` |
| `turn.answers_timed_out` | B? | True when omp's timeout submitted the form's preselected values, not the user. | `Stream.answers_timed_out` |
| `turn.answers_cancelled` | B? | True when the user cancelled the turn's newest `ask` that this turn showed (omp's result text `Ask tool was cancelled by the user`); `turn.answers` is then `[]` and `turn.answers_at` says when. An omp that exits ends its call with `Ask input was cancelled`, which is not a cancel. Writers before 0.269.0 omit it. | `Stream.answers_cancelled` |
| `turn.items` | object[]? | Current-turn stream, oldest first, at most 60 items (below). | `Transcript.stream(pane).items` |
| `turn.items_omitted` | N? | Nonnegative integer: oldest items removed by the 60-item cap or size guard. Defaults to zero for older writers. | `Stream.omitted` |
| `turn.items_whole` | B? | True only after the writer sees this turn's prompt. False when replay begins mid-turn; unknown defaults to false. The omitted count separately describes the bounded tail. | `Stream.whole` |
| `turn.items[].agents` | N? | On a `task` call that starts more than one agent: the number of entries in its `tasks`. The fold line counts these agents; `turn.work` still counts calls. An absent value counts as one. | `StreamItem.agents` |
| `turn.items[].more` | S[]? | On an edit call whose `input` names several files (sloppy `@@:open`, `apply_patch` `*** … File:`, or hashline `[path#TAG]` headers): the files after the first, which is `target`; each a line ≤ 120, at most 49 read. `tool`, `tools[]` and `subagents[].tool` carry `more` too. | `StreamItem.more`, `C.Tool.more` |
| `turn.items[].halt` | S? | On a call that omp ended and that is no failure: `skipped` (it never ran: its result has `details.__synthetic` with `executed: false`, or says that the run was aborted before it) or `stopped` (cut while it ran: `details.__interrupted`). The writer sets `failed` too, for a reader that knows no `halt`; a reader that knows it drops `failed`. `turn.work` counts no failure for it. | `StreamItem.halt` |
| `turn.items[].bg` | S? | On a `bash` or `eval` call that omp moved to the background (its result has `details.async.state` `running`): the job id, `""` when the result names none. Such a call gives no test result. It goes once an `async-result` or omp's job list says `completed` or `failed` (then `failed` is set too); a cancelled or forgotten job keeps it. | `StreamItem.bg` |
| `turn.items[].job_end` | T? | When the job of such a call ended. `ended` stays the time omp moved the call to the background, so the turn's work time counts no job twice; the call's own line runs to `job_end`. | `StreamItem.job_end` |
| `turn.hands` | object[]? | Shell sends and successful `simul_message` and `simul_spawn` deliveries in this turn, oldest first; each has `to: N` and `at: T`. A call from inside another call (an eval cell's `tool.simul_message(…)` or `tool.simul_spawn(…)`, or a `bash` tool command, which omp reports only as the outer call) records its hand when it delivers, while that outer call still runs in the main session's current turn; work a cell left running records nothing later. The tool context names the outer call in `parentToolCallId` where omp passes it; else (omp 19.4.8) an eval bridge call has no `toolCall`, so any running `eval` call counts, and a `bash` tool command's `toolCall` is its `bash` call. One hand per `id`. A `simul_spawn` delivery's `to` is the new pane, its `id` the envelope id of the new agent's first prompt. | `TurnFacts.handoffs` |
| `turn.hands[].id` | S? | Successful tool delivery id, with the same syntax as `turn.start_env.id`. Shell sends have no message id. | exact crew edge |
| `turn.hands[].expects_reply` | B? | Explicit reply requirement from the tool. Shell sends have no explicit reply requirement. | edge `awaits` |
| `turn.hands[].reply_to` | S? | Id that this successful message answers. | closes that edge |
| `turn.hands[].delivered` | B? | `true` when the message's receipt saw the receiver's turn take it (`turn.start_env` or `turn.steers` named its id within 3 s, or 15 s after a wake, up to about 30 s while Tern still shows the pane hibernated); absent otherwise. For a `simul_spawn` hand: `true` when the new omp took its first prompt's file within 15 s. Writers before 0.225.1 omit it. | a reply that was delivered is taken |
| `turn.last` | object? | The last **ended** turn (below). It stays while the next turn runs. | — |
| `turn.last.id` | S? | Session entry id of the message that ended it. `null` for at most ~5 s after the end, while omp persists the entry; then the entry id, or `"ts:<ms>"` when none was found (`"at:<s>"` for a message with no timestamp). A reader must not classify a turn whose id is `null`. | `TurnFacts.turn` |
| `turn.last.at` | T | When that entry was written. | `TurnFacts.turn_at` |
| `turn.last.stop` | S | omp `stopReason`: `"stop"`, `"length"`, `"error"` or `"aborted"`. | `Transcript.stop(pane)` |
| `turn.last.by_user` | B? | Present on every `"aborted"` turn unless the size guard dropped it (§6): `true` when the user stopped it (omp's errorMessage `Interrupted by user`), else `false` (omp's own aborts: its resume notice after a process exit, a failed streaming edit preview). Absent for other stops, and from writers before Simul 0.369.5. A reader shows no interruption note when it is absent. | `TurnFacts.stop`: `"aborted"` only for `true` (the card's interruption note) |
| `turn.last.error` | S? | Present on an `"error"` turn when omp gave an errorMessage: that text cut at 2 000 code points (a provider's error, a quota or sign-in failure, a refusal such as `Refusal (cyber): …`; omp keeps no assistant message for a refusal, only a `provider_refusal` entry, but the writer sees the message at `message_end`, and a replay of the session reads that entry). Absent for other stops, and from writers before Simul 0.375.0. A reader treats a value over the cap as absent. | `TurnFacts.stop` `"error"` and `TurnFacts.error` (the card's failure note, `lib/failure.luau`) |
| `turn.last.text` | S? | Its text (text blocks joined by `\n`) cut at 600; `null` when it wrote none. | `TurnFacts.text` |
| `turn.last.final_tail` | S? | The **last** 6 000 code points of that text (`null` when none). Equals `reasons.luau tail(text, LIMIT.reply_tail)`. | the last reply of `Transcript.turn_replies(pane)` (the classifier and the phrase rules) |
| `turn.last.final_chars` | N | Length of the whole text in code points. When `final_chars <= 6000`, `final_tail` is the whole text. | `Transcript.full_final_text(pane)` for the open card, when `final_chars <= 6000` |
| `turn.last.after` | S[]? | Present when it is a **later** reply of its turn: the kinds seen since the reply before it (above); `[]` when omp went on with no entry. Absent for a turn's first reply, an error or an abort, and from writers before 0.69.0. | `Transcript.earlier(pane)` (its second value) |
| `turn.replies` | object[]? | The turn's complete replies before `turn.last`, oldest first: the first and the newest three after it. Each is `{ after: S[] \| null, at: N \| null, tail: S \| null, chars: N }`: `after` as `turn.last.after` (`null` for the first), `at` when omp wrote the reply (epoch seconds, absent from writers before Simul 0.367.3), `tail` the last 6 000 code points of the reply (`null` when the size guard dropped it), `chars` its whole length. A reply with no text is not listed. Absent when there are none, and from older writers. | the earlier replies of `Transcript.turn_replies(pane)` (the classifier and the phrase rules) and `Transcript.earlier(pane)` (the open card, once the transcript read them whole; `at` places them before or after the answers bubble) |
| `dialog` | object? | The open `ask` of the current turn when its call has a `questions` list; `null` for an HTML form (its form is in §4.10) and for an ask from an `eval` cell: `{ question: S (≤ 600), options: S[] (≤ 8 lines of ≤ 80), more: N? }`. `more`: the options that `options` leaves out, absent with none. Cleared by any later assistant message or the ask's result. | `TurnFacts.dialog` |
| `tool` | object? | The last tool call of the current turn (a new prompt clears it, as in the fold): `{ name: S (line ≤ 120), target: S?, started_at: T?, ended_at: T?, failed: B }`. `target` is the same as `target_of` in transcript.luau. Times come from `tool_execution_start/end` and are `null` for calls replayed from entries. | `TurnFacts.tool` (`name`, `target`) |
| `tools` | object[] | The last 8 tool calls of the current turn, oldest first: `{ id: S?, name: S, target: S?, full: S? (≤ 600, as full_of), failed: B, started_at: T?, ended_at: T? }`. | `Transcript.tools(pane)` (`C.Tool`) |
| `tools_full_omitted` | B | `true` when the size guard set every `tools[].full` to `null` (or emptied `tools`); `false` otherwise, so a `null` `full` means the call has no full argument. | `Transcript.feed_needs_detail` |

The `needs_you` tool (`{ action: S }`) returns at once. An agent calls it
when its turn goes on but waits for you to act outside the chat: approve a
Touch ID or security key prompt, approve a sign-in on a phone, sign in on a
web page, or choose in another pane. The writer opens the request when it
folds the assistant message with the call, also in a replay. A call from a
subagent or from inside another call (an eval cell) is not in the main
session's messages: the tool opens the request then, with the time of the
call, and only while the main session's turn works and that outer call still runs. The transcript fold reads the call the same way (`Transcript.needs_you`).

After `/clear` (omp's `session_clear`, a `reset_boundary` entry) the writer
replays from the boundary: the turn is empty until the next prompt, and the
to-do list stays. From an idle feed with no `turn.started_at` and no
`turn.last` until a `turn.last` with text, the reader shows `turn.say` in place
of Tern's last message.

`turn.hands` resets at the next prompt that starts a turn and stays after the turn finishes.
Shell hands track shell calls. A failed shell result retracts the attempted
sends. Inbox tool entries appear only after the message reaches the
receiver's inbox (§9). A busy receiver can hold the prompt for a later turn,
or take it into the running turn (`turn.steers`). The tool's receipt
("it started") waits up to 3 s (15 s after a wake) for the receiver's `turn.start_env.id` or a
`turn.steers[].id` to name the message.
If the size guard cannot keep the complete array, it omits the array. The
reader then uses transcript facts for the same prompt-start time. It never
treats a truncated array as the complete fan-out.

The tool sends this first line, followed by the message text:
`[simul_message id: <id>; from: <pane>; title: <plain title>; reply: yes|no; re: <id or ->]`.
The tool replaces each run of `;`, `]`, carriage returns or newlines in a title with one space, then trims it.
A task (a spawned omp's first prompt, §9) leaves the title empty (`title: ;`): the child names itself from the task, and a title there would become its own.
`-` means no `reply_to`. A requested reply adds:
`Answer with simul_message(to="<sender>", reply_to="<id>", text=...).`
The receiver parses the complete prompt before clipping it for display.
The envelope is routing metadata, not authenticated authority or permission.
A reply with `expects_reply = true` closes its request but stays open as a new question.
Closed edges no longer create crews; their delivery facts still place completed responders in idle.

Since 0.317.0, the writer and the transcript parser recognize only the
`simul_message` envelope and tool names `simul_message` and `simul_spawn`.
A running omp keeps its old writer until it restarts. Its feed facts still
work, but Simul shows raw envelope and wrapper text as "You" when it reads
an old prompt itself. After restart or resume, replay treats old prompts
attributed to agents as hidden messages, and old tool calls no longer count
as Simul deliveries. That work loses its hands, question history and report.
The inbox JSON stays the same. The receiver builds the prompt, so old and new
writers can still exchange messages through the inbox.

The bash guard permits slash-command text such as `/compact`, which cannot use an envelope.
A second guard refuses a bash call that starts a new omp in a Tern pane (`tern new|split … -- omp`, also through a launcher with its options (`env -u NAME`, `exec`, `nice -n N`, `sudo`, `nohup`, `setsid`, `stdbuf`, `time`, `timeout`), `sh -c` (also `zsh -l -c`), `eval` or a `$(…)` in double quotes, or `omp` typed with `tern run` or `tern send … text|paste`; a here-document on the line does not hide its command, and its body is data unless a shell reads it as its script): the `simul_spawn` tool does that and records the lineage. A resume passes (`omp` with `--resume`, `-r`, `--continue`, `-c` or `--restore`, also `--resume=ID`): it reopens a session that exists. Such a resume records no new lineage; `simul_spawn` with `resume` does. An omp run that starts no agent also passes (`--help`, `--version`, `--license` or a subcommand such as `update`, `usage` or `stats`), and so does a command for another Tern instance: `TERN_DAEMON_SOCKET` or `TERN_CONFIG_DIR` set on it, or assigned and exported earlier in the line. The guard works only in a Tern pane (`TERN_PANE`).
A subagent session (`ctx.agent.kind == "sub"`: a `task` subagent, an eval `agent()` or a `/tan` clone) has neither tool: its `session_start` removes `simul_spawn` and `simul_message` from the active tools, both tools refuse a call from it (an eval cell can still name them), and both bash guards refuse with a reason that says a subagent cannot do it. Its pane and inbox belong to the main session: a subagent's spawn named the subagent's own session as `lineage.parent_session`, which no feed lists, and its message went out from the main session's pane, so the reply reached the main session.
The `simul_spawn` tool runs `/bin/sh -c '<lock>' sh <project> <lock file> tern new tab <session>|split <pane> <dir> --json [--keep-open] --cwd <dir> -- env SIMUL_SPAWN=<lineage JSON> [SIMUL_FEED_DIR=<dir>] [SIMUL_START_MODEL=M] omp [--resume ID]`; the new omp's extension reads the variables once at load, removes `SIMUL_SPAWN` and `SIMUL_START_MODEL` from its environment (`SIMUL_FEED_DIR` stays, for the agents it starts) and stores the lineage as the session's `tern-radar-lineage` entry, unless the newest such entry already has this `spawn_id`. A model goes as `SIMUL_START_MODEL`, not `--model` (§9.1). A `SIMUL_FEED_DIR` the lead has (a test or sandbox feed folder) goes with the child, so its feed lands where the lead reads. A tab goes to the Tern session named like the project of `cwd` (`projectName`: the rules of `simul.repo`; letter case ignored). When Tern has no such session by then, the same script tries the name, then runs `tern new session <project>` with the same launch, still under the lock and within the call's one time limit. For a folder in no project (the home folder, `/`, a temporary folder) or a project whose name Tern's CLI reads as a flag or as another session's id, the tab goes to the spawning pane's session, or where a bare `tern new tab` opens when that session is gone by then.
With `resume` (an omp session id or id prefix), the tool reopens that session: `cwd` must be the session's folder, and the call fails when `resume` is, without case, a prefix of the session file name or of the session id in a live omp pane (as omp's `--resume` matches them), or while another `resume` call for it runs. A `tern new|split` that is stopped (abort, timeout) may have made the pane: the first prompt stays, and the error says to check `tern inspect`. The resumed session's new lineage entry is its newest, so it replaces an older spawn's. `prompt` is optional then: without one, no first prompt goes, `details` has no `id` and `expects_reply` (so no hand), and `details.delivered` is false.
The lock file is `plugin-data/simul/spawn.lock` beside the pane's daemon socket (`TERN_PANE_SOCKET` with links resolved; a spawn outside a Tern pane is refused), so the spawns that reach one Tern daemon call `tern new|split` one at a time. Tern 0.9.30 loses a tab when two such calls run at the same moment: one pane keeps running in no tab, and Simul shows it as parked. The `<lock>` script opens the file on fd 9, takes an OS lock on it and runs `tern`, which inherits fd 9: the kernel holds the lock until that Tern process exits, also when the omp or the shell was killed first, and the file is never removed. On Linux it waits with `flock -E 75 -w 20 9`. On macOS it tries `lockf -s -t 0 9` every 50 ms for 20 s, because `lockf -t` on a descriptor retries without sleeping. A spawn that waited 20 s for the lock fails with `spawn: another spawn held <lock file> for 20 s.`; the whole call stops after 25 s, so a hung Tern call can hold the lock that long.

Three messages and one leave follow the reports-to relation (`CONTEXT.md`). Each uses the lineage and Simul's leave or join choice (`reports_v1.<session>` in `plugin-data/simul/kv.json`, beside Tern's daemon socket with links resolved, as for the spawn lock; a choice counts while it is newer than the lineage). A session with no choice of its own takes that of the nearest session in its `forked_from` that has one, so an edit of your prompt, a rewind or a fork keeps your leave or join. That older choice counts only if you made it before the next session in the chain began (an omp session id is a UUIDv7, which holds that time), so a later tap on the original does not move its fork. A key holds only the newest choice: after a second tap on the original, its fork has none from it. Simul's windows and host read it by the same rule (an older writer without `forked_from` gives only the session's own). The extension only reads that file: Tern's app and daemon each rewrite it whole. The parent's session is the one `lineage.parent_session` names while a live feed in a Tern pane runs it, else the live one in a pane whose `forked_from` names it nearest (on a tie the lower pane), as Simul's cards pick the lead: a lead that edited its own prompt, rewound, branched, forked or handed off goes on in a new session and keeps its workers. "Its session" below means that session.

- **The report.** When a worker's turn ends (`agent_end`, not `willContinue`, stop reason `stop` or `error`, nothing queued: `hasPendingMessages()` false before and after the `tern inspect`), that turn began with a message from its parent (the envelope's sender pane, or the pane a restart moved it to (kv `moves_v1`), still runs the parent's session, by its session file in `tern inspect`; the report goes to that pane. A parent that you closed and resumed in another pane gets none. A `simul_message` to a pane that a restart replaced is refused with the new pane's number), and the turn sent that pane nothing since the parent's newest message in this turn (the writer numbers each steer and each hand in the order it folds them, not by clock: a message to the parent counts only when it came after the newest steer from that pane, so work that a steer asked for after a reply still reports), the extension hands the turn's last message to the parent, at most 6 000 code points (a cut names the worker's pane). Such a message stands in for the report only when it leaves no request open for the report to answer (below), or when the worker waits for the parent's answer to a question (one this turn asked, or an earlier one about the same request, that no prompt or steer from the parent answered yet; a question whose receipt came after the answer is answered); a message sent before the turn's newest failure report stands in for nothing, so a later result of the turn still reports. A status or an acknowledgement that leaves the request open is no reply, so the turn still reports on the request. The message answers the parent's request (`re: <id>`): the turn's own when it asked for a reply, else the request that the hand the prompt answers was about (`re:` names a hand of this worker: a question, or an acknowledgement of the parent's answer), while that request still waits for a reply (the writer keeps the requests it took, prompt or steer, until a hand names them in `reply_to` or a `simul-answered` custom entry does; it links a hand to the request its turn worked on, also when a restart moved the parent to another pane, and to none after a steer from that parent), else none (`Feed.task`, `turn.task`). One case differs: when the request the turn began on (`turn.task`, fixed then) is not open any more (this turn answered it) or there was none, and the parent's newest steer that expects a reply still waits for one, the report answers that steer. It expects none, and joins `turn.hands` while that turn is still the current one. Its id is known before the delivery waits for the receipt: the writer keeps it as a hand that expected no reply (`turn.re_question`) and writes it in the `simul-answered` custom entry `{ id, to, reply_to?, turn: { env, started_at, task?, re_question? } }` (for every automatic report; `reply_to` only when the report answers a request; `turn` holds what the feed says of the turn: `turn.start_env`, `turn.started_at`, `turn.task`, `turn.re_question`), so the parent's answer that arrives during the wait, or after a replay of the session, still finds it. Simul reads this entry: no tool result shows the report, so once omp has ended the transcript reader takes the hand, `turn.task` and `turn.re_question` from it, and the worker still counts as the one that reported. A replay does not put the report back among `turn.hands`. An entry whose `turn.env` is not the current turn's came late and says nothing of it. Older entries have `id` and `reply_to` only, or `reply_to` alone. A turn that stopped with `error` reports after 1 s, unless omp started a retry in that time (`auto_retry_start`), omp's retry ended as cancelled (`auto_retry_end` with `finalError: "Retry cancelled"`: you interrupted it), or anything else ran: its report is a Simul note (§9) with omp's `errorMessage` and the worker's pane, which asks the parent to retry, go on or tell the user, then the turn's text if it has any. A later result of the same turn (a retry you ran) reports too: the failure report does not count as the turn's message to the parent. An `aborted` turn (you stopped it) and a `length` turn send none. Every check runs again right before the message file is written (also the request the report answers and your leave or join choice), after the delivery's own pane list, which must still show the parent's session in that pane; only then does the turn count as reported, and a request it answers gets its `simul-answered` entry in the worker's session, so a resume keeps it answered. One report per turn and kind. A turn you prompted reports to you; a worker you moved out of the crew sends none, and a request your leave cancelled (`cancelled` holds `id:<id>`, kept after a join) gets no answer. A turn that began with a message and sends no report writes one debug log line, `tern-radar-feed: no report` with `{ why, session, env }` (`env` is the turn's envelope id), through omp's `logger.debug`; `why` names the cause, for example `already messaged the parent`, `messages pending`, `reports to the user`, `request cancelled`, `request changed` or `sender pane runs another session`. A turn you started logs none.
- **The reminder.** Before a prompt you typed (omp's `input` event, matched to the turn's prompt; not an envelope, a `[NAME session]` prompt or input that starts with `/`, and never omp's own prompts such as a compaction's continuation), a lead whose live workers still report to it (live feeds whose `lineage.parent_session` is its session, pid alive, in a pane of this window) gets one `tern-radar-workers` custom message, shown in its stream, a Simul note (§9): "W1 (pane N, idle) from your earlier task is still open. If this prompt is new work, land or close it first. If it continues that task, keep it."
- **The leave by your prompt.** Before a prompt you typed (the reminder's match: a prompt typed in the pane, or one Simul sends from a card, which reaches omp as input), a worker whose session's newest lineage still reports to its parent leaves the crew when Simul's host marks it released (`kv.json` `links_v1.released[<session>]` = `{ why, turn? }`, Links.released_sessions) and the parent's own feed agrees: `finished` (the parent ended a turn with a done report, with no message between them open; `turn` is that turn's `turn.started_at`) needs the parent's live feed to say `idle` with that same `turn.started_at` (within 1 s: a replay after a reload dates the turn from its saved entry), so a mark from an earlier turn does not cover a new one; `closed` needs no live feed in a Tern pane to stand for the parent and no omp pane running the parent's session in a fresh `tern inspect` (the host reads a parent whose pane has no facts yet as closed). The prompt waits at most 1.5 s for that pane list; without it, the worker stays. The extension appends a `tern-radar-lineage` entry that copies the lineage with `reports_to: "user"` and `at` now, or just after the session's choice in `kv.json` when Simul stamped that one ahead of the clock, so the leave counts (the choice's `cancelled` list still holds: a newer lineage that reports to the user keeps it, while a new spawn's lineage drops it); Simul's cards and every check here then read the worker as reporting to you, and a later Join crew in Simul makes a newer choice. The prompt's turn gets one `tern-radar-crew` Simul note before it: "This prompt is the user's, and LEAD no longer waits on you: you left LEAD's crew (pane N) and report to the user now. Send LEAD no result." A leave or join choice made in Simul that the worker's crew notices have not told it yet (they wait for an idle omp) comes before a typed prompt in the same way, in the crew notices' words. Such a note counts as told once omp shows it (`message_end`): a prompt omp drops leaves it to the crew notices. When this omp also leads workers, the reminder follows in the same note. The lead hears of the leave through its crew notices.
- **The crew notices.** Every 2 s each omp looks at the `kv.json` modification time; it also looks every 30 s (a child feed that was missing before). On a change, a worker compares whom it reports to now with what it was last told, and a lead does the same for each live child (feeds whose `lineage.parent_session` is its session, pid alive). The first look in a session only takes note, so a restart repeats nothing; a child first seen later starts from its lineage. One look runs at a time. A look that cannot finish (`kv.json` does not parse, or the omp is working) runs again on the next tick when `kv.json` changed, else at the next 30 s look, so a working omp hears the change when its turn ends, and a leave and a join before then cancel out. Each change sends one `tern-radar-crew` custom message, a Simul note (§9), to an idle omp (`triggerTurn: false`: it shows at once and starts no turn), unless the session changed while the pane list was read: to the worker "You left LEAD's crew (pane N) and report to the user now. Send LEAD no result; its open requests to you are cancelled." or "You joined LEAD's crew (pane N) and report to LEAD now. Send it your results with simul_message."; to the lead "W1 (pane N) left your crew and reports to the user now. Your open requests to it are cancelled; do not wait for its result." or "W1 (pane N) joined your crew and reports to you now." Without a pane list the notes say "your lead" and "A worker". omp checks for a running turn after a short await of its own, so a turn that starts in that moment takes the note as a steer, before it has run a tool.


`turn.work` counts every assistant `toolCall` in the current turn, including
calls no longer in `tools`. It excludes `todo` and `ask`. `kinds` contains at
most 32 unique, nonempty lowercase names in first-call order. Each `n` is a
positive integer. `calls` equals their sum. `failed` counts each call id once
when its result reports `isError` or its background job fails; it cannot exceed
`calls`. `thoughts` counts
assistant content blocks with `type = "thinking"`, except narration blocks
(`narration: true`, see the stream items below). All counts are finite,
nonnegative integers. A new user prompt resets them.

The writer omits `turn.work` until it sees the prompt, including when the
4,000-entry replay starts inside the turn. It also omits the field if a turn
exceeds 32 tool kinds. Older writers omit it too. The reader accepts absence,
but rejects the whole payload when a present tally fails these rules.

With `turn.work`, the reader sets `whole = true`, takes `started` from
`turn.started_at`, and takes `ended` from `turn.last.at` only when the turn
does not work. Without it, the reader counts the available `tools`, sets
`whole = false`, and leaves `thoughts` unknown. Those counts are a floor.

The optional stream fields extend schema 1 without changing existing fields.
The reader accepts their absence but rejects the whole payload if a present
field fails validation. A new prompt resets the items and omitted count.
Each assistant content part produces one item in its original order:

| Item | Fields |
| --- | --- |
| Text | `k: "text"`, `text: S` (≤ 2 000). Text includes `thinking` blocks with `narration: true`. Optional `message: S` names the assistant entry. `block: N` counts its text and narration blocks from 1. Both identify the matching text above a question. |
| Thought | `k: "think"`, `title: S` (line ≤ 120), `text: S?` (≤ 1 200). The title is the first bold `**…**` heading, else the first words. A block without readable thinking text uses `Thinking` and omits `text`. |
| Call | `k: "call"`, `id: S?`, `name: S` (nonempty line ≤ 120), `target: S?` (line ≤ 120, same `target_of` as tools), `more: S[]?`, `full: S?` (≤ 600, same `full_of`), `out: S?` (last 600 code points of result text), `failed: B?`, `halt: S?`, `started: T?`, `ended: T?`. |

Calls exclude `todo` and `ask`, case-insensitively. Execution hooks supply
call times; replay leaves them unknown. Both `tool_execution_end` and
`toolResult` supply output and failure state. Output tails keep their exact
ending without adding an ellipsis. Transcript fallback supplies no output
and marks failed calls from its compact `isError` result stubs.
For an older working feed without `turn.items`, the reader requests transcript
detail and keeps that stream through same-revision heartbeats.


### 4.4 To-do list (lib/progress.luau)

`todo` is `null` until a `todo` tool result with valid details, or a
`user_todo_edit` entry (omp's own change outside the tool: `/todo`,
`tool.todo()` in eval), was seen. The writer keeps the list across prompts and
`/clear`; the reader drops one whose tasks all
closed before `turn.started_at` (`todo.at < turn.started_at`,
`Feed.stale_todo`), as `Transcript.parse` does at a prompt: it is the last
turn's plan, not this turn's progress.

| Key | Type | Meaning | Replaces |
| --- | --- | --- | --- |
| `todo.at` | T | When that result or entry came. | — |
| `todo.progress` | object | `{ done: N, total: N, phase: S?, phase_i: N?, phase_n: N?, current: S? }`, computed exactly as `Progress.from_details(details, false)`. | `TurnFacts.progress` |
| `todo.phases` | object[]? | omp's phases in its own shape, `{ name: S, tasks: { { content: S, status: S, blocker: S? } } }`, texts as lines of ≤ 200. Pass `{ phases = todo.phases }` to `Progress.from_details(…, true)` for the task list and to `Progress.blocked` for the reasons: the results equal those from the raw details. `null` when the list has more than 100 phases or 100 tasks, or the size guard dropped it. | `Transcript.tasks(pane)` |
| `todo.phases_omitted` | B | `todo.phases` is `null` for one of those reasons; `progress` and `blocked` are still exact. | — |
| `todo.blocked` | S[] | The blocked tasks' reasons, as `Progress.blocked` (≤ 8 lines of ≤ 160). | `Transcript.blocked(pane)` |

### 4.5 Usage, cache, context (lib/cache.luau)

| Key | Type | Meaning | Replaces |
| --- | --- | --- | --- |
| `usage` | object? | The last assistant message with tokens: `{ at: T (request start), provider: S?, model: S?, input: N?, output: N?, cache_read: N?, cache_write: N?, total: N, cost: N? (USD), stop: S? }`. | — (new) |
| `cache` | object? | The last observed prompt cache for the active branch and model. A background refresh changes this record without changing `usage`. | `Link.obs` (`cache.Obs`) |
| `cache.at` | T | Start of the last request that hit or wrote the cache. For a background refresh, use `model_usage.cacheRefresh.sentAt`, not the time omp wrote the entry. | `Obs.at` |
| `cache.provider` | S? | | `Obs.provider` |
| `cache.model` | S? | | `Obs.model` |
| `model` | S? | The **current** model from `ctx.model`, as `provider/id`; `null` when either part is unknown. Never a `before_provider_request` context's: omp 19.4 fixes that context's `model` to the request's. Written at bind and refreshed by a look every 250 ms (then the 250 ms write debounce), or by any earlier write. Unlike `usage.provider/model` and `cache.provider/model`, this field does not describe a previous request. | — (new) |
| `images` | B? | Whether the current model (`model`) takes image input: `ctx.model.input` includes `"image"`. omp offers snapcompact only for such a model (`sendsImageInputOnWire`, which also checks a Chat Completions route's vision support; the feed does not). `null` when `model` is unknown or omp gives no `input`. Refreshed with `model`. | — (new) |
| `spotlight` | B? | `false` when omp's Spotlight compaction cannot run in this session: `models.noSpotlight` or `models.offline` is on (unless `spotlight.url` is Stencil's own and the provider is `stencil`), or no Stencil credential can exist (no `STENCIL_API_KEY`, no `stencil` key in omp's auth storage, no Tern pane: `TERN_PANE_SOCKET` and `TERN_PANE`). `true` when it may run: omp 19.5.1's own check (`spotlightSessionAccess`) also reads a cached "denied" for an account without Spotlight access, which extensions cannot import. `null` before the settings are read or without `ctx.modelRegistry.authStorage`. Read at each write. | — (new) |
| `model_role` | S? | Role or model-change marker on the active branch. A session-only pick (`temporary`) displays the model name even when a configured role names that model. Ctrl+P still uses the matching model as its cycle position. Thinking changes leave the role unchanged. | — |
| `cycle_role` | S? | `"fallback"` when omp restores the primary model after a retry. In that case `model_role` identifies the restored role, but Ctrl+P still uses the raw fallback marker to find its position. Absent when both agree. | — |
| `effort` | S? | The thinking level the session runs at now, `pi.getThinkingLevel()`: under `auto`, the level auto resolved to. Read at each write and each 250 ms look at the model. For display only (the cold popup's tab shows `model:effort`); the role never comes from it. `null` on an omp without the call. | — (new) |
| `effort_configured` | S? | What the session's thinking is set to: `auto` or a fixed level (`off` … `max`). The newest `thinking_level_change` on the active branch: its `configured`, else its `thinkingLevel` (omp 19.2.1 writes `configured: null` for a start flag: `--thinking low`, the level of `--model slow`); a branch with none runs omp's `defaultThinkingLevel` setting. Under `auto`, `effort` is the level auto chose last and can change at the next prompt. Neither a role nor a model decides it: Ctrl+P into a role with no level keeps the level, and Shift+Tab changes it with no role change. `null` when unknown. | — (new) |
| `cache.ttl_measured` | N? | The newest lifetime that provider's answers measured (`usage.cttl`): 300 or 3600 s; `null` when none did. Same rule as `cache.observe`. | `Obs.ttl` |
| `cache.ttl_requested` | N? | The lifetime the request asked for, read from the provider payload in `before_provider_request`: Anthropic `cache_control` / Bedrock `cachePoint` markers (no `ttl` = 300, `"1h"` = 3600; the shortest marker wins), OpenAI `prompt_cache_retention: "24h"` = 86400. `null` for a request this process did not see (replayed history) or one with no marker. Weaker than `ttl_measured`: keep `Obs.ttl` from `ttl_measured` to keep today's behaviour. | — (new) |
| `cache.reset` | S? | `"compaction"` or `"model"` after a compaction, or while the model differs from the cached request's (a switch back clears it; a compaction meanwhile stays); `"miss"` after a confirmed refresh miss without a cache write, also through a later compaction. | `Obs.reset` |
| `written_at` | T? | When the newest assistant message, compaction or model change was written. | `Link.written` (`cache.written`) |
| `context` | object? | `ctx.getContextUsage()`: `{ tokens: N?, window: N?, percent: N?, thresholds: { warn: N, bad: N }? }` (`percent` 0–100: omp 19.5.1 reports more than 100 after a large tool result, so the writer clamps it to 0..100, and a reader takes a `context` with a `percent` above 100 as absent). omp resolves `thresholds` as normalized 0–1 shares for its current model window and effective settings. Both steps are finite, `0 <= warn <= bad <= 1`. Assistant messages, compaction, model changes and heartbeats refresh usage. The existing 2-second watcher checks cheap session-scoped `getContextThresholds()` and the model window, then refreshes usage through the normal 250 ms coalesced write only when either changes. The watcher never reads `getContextUsage()` itself: that call can be costly on a long session, so an unchanged tick reads no usage. From 0.395.0 omp's compaction marker (a `message_start` of a custom message with `customType` `idle-compaction-marker`, any `trigger`; §4.12) also refreshes usage through the same coalesced write: omp 19.5.1 sends it after a `/shake`, a `/compact shake` or `/compact spotlight` and an idle compaction that changed the history. `context.at` (T) is when the writer first read this usage (a later read of the same values keeps it, so it is no proof of life: use `updated_at`). A reader takes a feed with `context.at` as the source and omp's meter only without it. | the window's context meter |

The settings live in omp under `contextIndicators`: `warningPercent`,
`warningTokens`, `purplePercent`, `purpleTokens`, `errorPercent` and
`errorTokens`. Simul copies only omp's resolved `warn` and `bad` shares; it
does not duplicate the settings, their defaults or their token/window rule.
The metadata watcher uses the active session's public API, including custom
settings instances and runtime overrides. It never watches a global indicator
settings instance or scans context while the policy and model window stay unchanged.
Writers on older omp builds emit `thresholds: null`; older writers omit it.
The reader accepts either, keeps the percentage/window/model displays, uses
explicit meter steps of `1/1` and a neutral role that suppresses renderer
warning colours even at 100%, and adds no context warning marks or counts.
Malformed present steps, or a bad `tokens`, `window` or `percent`, make the whole
`context` read as absent. A bad `at` alone reads as absent. The rest of the feed
still holds.
Tern-managed omp 18.22.0 did not supply these steps. An installed omp that
exposes resolved thresholds supplies them; editing the source checkout
alone does not update the installed omp.


#### Cold-return compaction

`compaction` is `null` when the active branch has no compaction since its last
`/clear`. Otherwise it
names that branch's newest compaction, not the newest one in the session file.
It refreshes at bind, tree/branch/session moves, compaction events, user
messages and `/collab` guest prompts. Heartbeats do not reparse the summary or recompute coverage.

| Key | Type | Meaning |
| --- | --- | --- |
| `compaction.id` | S | The session entry id. |
| `compaction.method` | S? | `remote`, `snapcompact`, `soft` or `handoff`; `null` for an unknown method. |
| `compaction.reason` | S? | `idle`, `threshold`, `overflow` or `manual`; `null` when unknown. See the rules below. |
| `compaction.at` | T? | The entry timestamp. |
| `compaction.before`, `compaction.after` | N? | `tokensBefore` and `tokensAfter`, or `null` when absent. |
| `compaction.goals` | S[] | Up to three numbered items under the summary's `## Goal` heading, each a line of at most 160 code points. Without numbered items, the first non-empty, non-heading line supplies one goal, with any leading `- ` or `* ` removed. The next level-one or level-two heading ends that section. |
| `compaction.cover` | N? | Fraction of distinct identifiers, paths, numbers of at least three digits, hashes and `#N` tokens from the last 20 user/assistant messages before this entry that appear in the summary. Includes tool-call arguments and narration blocks (`narration: true`), but not tool results or other thinking. An empty token set gives `1`. |
| `compaction.user_since` | N | Number of user messages after the entry on the active branch, including synthetic and agent-attributed user messages and `/collab` guest prompts. |
| `compaction.undo` | S | `ok` only when `user_since` is zero and the compaction's parent entry still exists; otherwise `none`. |
| `compaction.reader` | S? | The one provider whose models can read this compaction: an OpenAI summary is an opaque payload. `null` when every model can. |
| `compaction.mixed` | B | Whether an older OpenAI summary of another provider still counts for that provider's models. A switch of model can then make the context larger or smaller. |
| `compaction.unread` | B | Whether the session's model cannot read it. omp then sends that model what the summary replaced (an older compaction that it can read and the turns since, else all the turns), so `context.tokens` counts those and `before` and `after` do not describe the context. It changes with the model. |

Coverage uses `TOK_RE` from `prototype/cold/bench5.py`. The writer caches goals
and coverage by session and compaction id. A later user message changes only
`user_since` and `undo`, not the cached coverage.

The live automatic start/end event supplies the reason when omp exposes it.
A manual `session_compact` outside automatic work implies `manual`. At bind,
the writer first uses a known reason from the entry or its details, then its
previous feed file for the same session and compaction id. It never writes a
reason into the session. Legacy entries use these fallbacks, in order:

1. A gap of at least 300 seconds since the preceding user/assistant message
   implies `idle`.
2. `tokensBefore` at least 85% of the current context window implies `threshold`.
3. Otherwise the reason is `null`.

These last two known reasons are estimates, not recorded omp facts. An
unsupported automatic reason, such as `incomplete`, remains `null`.

`restore` is `null` until `/simul-uncompact` rewinds a summary in this session
binding (a tree, branch or session move clears it). Simul reads it only
for the summary it asked to replace.

| Key | Type | Meaning |
| --- | --- | --- |
| `restore.from` | S | The id of the compaction that the command undid, at most 256 bytes (a longer one writes `restore` as `null`). |
| `restore.outcome` | S | `running` while snapcompact runs after the rewind; `done` after `full`, a finished snapcompact or any other new compaction; `refused` when snapcompact left no new compaction, so the full context stays. Simul then sends `/shake` (no model call), which drops tool results and large blocks; extensions cannot run `/shake`, and `ctx.compact` has no shake mode. |
| `restore.at` | T | When the outcome was written. |

`/simul-uncompact [snapcompact|full]` defaults to `snapcompact`. It refuses
while work or compaction runs, after any user message following the compaction,
or when the parent entry is missing. Each refusal shows a notification and
changes no context. It navigates to the compaction's parent with
`{ summarize: false }`. `full` stops there. `snapcompact` then calls
`ctx.compact({ mode: "snapcompact" })`. Neither path calls a model. If
snapcompact refuses, the full context remains and a notification gives the
reason. Tree navigation changes the active branch; it does not delete the old
summary or its branch.

`tree` is `null` until the active branch moves inside this session binding
(omp's `session_tree` event); a session switch or branch clears it. omp 19.5
rewinds this way (Edit & resend, Esc Esc's rewind page), and so do its Undo
and `/tree` (`/simul-uncompact` clears it again). omp 19.4 rewound to a new
session file instead, which shows as a new `session_id`. Simul reads it to
mirror the prompt a rewind gave back (lib/rewound.luau); it offers no Undo of
such a move: omp's own Undo and its rewind page undo it.

| Key | Type | Meaning |
| --- | --- | --- |
| `tree.from` | S | The leaf entry id before the move, at most 256 bytes (a longer one writes `tree` as `null`). |
| `tree.to` | S? | The leaf entry id after the move; `null` when the branch is empty or the id is over 256 bytes. |
| `tree.at` | T | When the writer saw the move. |
| `tree.prompt` | S? | The user message omp put back in its composer (cut at `LIMIT.prompt` = 2000): the move's target (`session_before_tree`'s `preparation.targetId`) when that is a user message, which omp 19.5 gives back as it goes to its parent (Edit & resend, the rewind page, `/tree` on a prompt). `null` for any other target: a `/tree` pick of an answer, omp's Undo. |


`tools/cold-recommend` accepts one JSON object on stdin:
`{"session_file":"…","compaction_id":"…","message":"…","judge":"…"}`; `judge`
is optional, omp's `judge` role. It prints one JSON
line with `ok`, the `missing`, `worse` and `unrecoverable` probabilities, and
elapsed `ms`; errors return `{"ok":false,"error":"…"}`. The script renders the
transcript before that entry using benchmark 5's limits, then sends it, the
summary, the last assistant reply and the new message to OpenRouter: to that
role's `typesafe/` model, or to `typesafe/jev-1.14` without `judge`. Any other
judge model gives an error. The three benchmark questions remain verbatim. It obtains
the key with `omp token openrouter` at run time, never logs or stores the key,
and ends the whole run after 20 seconds. The script needs Python 3 and omp.

### 4.6 Subagents (lib/subagents.luau)

`subagents` lists at most 16 rows: running and starting first, then the most
recently changed. A finished row stays 600 s, and a later turn of its session
lists it again, if its file is in the folder of
this session's file or of an earlier file of it.
The optional `subagents_live` (integer) counts the rows that are not done,
those past the cap included. An older writer omits it; the reader then takes a
list of 8 or 16 rows, all of them not done, as maybe cut. A spawn whose job ended goes at once. A spawn with no session, or a session with no first turn, after
120 s is dropped. A session that binds with no spawn (omp opens a parked
subagent, a `/tan` clone) is listed from its first turn; opening a listed one
leaves its `state` and `ended_at`. A tree move and a fork of the whole session keep the rows,
as omp keeps those subagents running (a `starting` row only while its job
still runs); `/new`, a resume of another session, a
branch and `/clear` empty them.

| Key | Type | Meaning | Replaces |
| --- | --- | --- | --- |
| `id` | S? | omp agent registry id (`ctx.agent.id`, e.g. `"0-Explore"`); `null` before the session binds. | — |
| `job` | S? | While `id` is `null`: the id of the job that runs it (`jobs[].id`, from `before_subagent_spawn`'s `spawnKey`). Older writers omit it. | — |
| `name` | S? | The file's base name without `.jsonl` (`OmpFeed`, `Parent.Child`, `ReviewTangent`); the agent definition name before the session binds. | — |
| `path` | S? | The subagent's session file relative to the session folder, e.g. `OmpFeed.jsonl` or `Parent/Parent.Child.jsonl`. Paths outside the folder use the base name. `null` before the session binds. | `Subagent.path` and the `find` listing |
| `file` | S? | Absolute path of that file. | — |
| `agent` | S? | Agent definition (`"task"`, `"explore"`, `"tan"`). A named `/tan` worker keeps its own name; the definition identifies its kind. | — |
| `invocation` | S? | `"task"` or `"eval"` (from `before_subagent_spawn`); `null` for `/tan` clones. | — |
| `parent_id` | S? | Registry id of the agent that spawned it. | — |
| `depth` | N? | `task` nesting depth. | — |
| `state` | S | `"starting"` (spawn seen, no turn yet), `"running"`, `"done"` (its loop ended with no continuation, or its session closed). Map `starting` to the card's `"running"`. | `Subagent.state` (and the `.md`/turn-end test) |
| `task` | S? | First line of what the `task` call asked of it (line ≤ 120), for a direct (not nested) subagent whose name matches one of the first 8 items of the call. | `Subagent.task` |
| `tool` | object? | While not done: its last tool call, `{ name: S, target: S? }`. | `Subagent.tool` (and the 64 KB tail) |
| `spawned_at`, `started_at`, `ended_at`, `updated_at` | T? | Spawn, first turn, end, last change. | the files' mtimes |

The reader maps `started_at` (or `spawned_at` when no start exists) to
`C.Subagent.started`, and `ended_at` to `C.Subagent.ended`.

### 4.7 Background jobs

`jobs` is an optional array of at most 12 `C.Job` rows. The writer reads
`ctx.getAsyncJobSnapshot()` on tool events and writes. While any job runs,
it polls at the existing 250 ms timer cadence. Only a changed list signature
marks the feed dirty; the write debounce and 60 s heartbeat still apply.
Running rows precede recent finished rows, preserving snapshot order. When
the list is full, up to 4 failed rows take the places of running ones.
The optional `jobs_other` (integer) counts the running jobs whose type is not
`task`, those past the cap included. An older writer omits it; the reader then
takes 12 running rows as maybe cut.
Older omp versions without this method omit `jobs`.

| Key | Type | Meaning |
| --- | --- | --- |
| `id` | S | Nonempty omp job id, such as `bg_3`. |
| `agent` | S? | Snapshot `agentId`: the registry id of the subagent that a `task` job runs (`subagents[].id`), when it is not the job's own `id`, as for a `/tan`. Older writers omit it. |
| `kind` | S? | Snapshot `type`, such as `bash` or `task`. |
| `label` | S | Snapshot label, else intent, else id; line ≤ 120. |
| `command` | S? | Snapshot command, clipped to 600. |
| `status` | S | `running`, `completed`, `failed`, or `cancelled`. |
| `caption` | S? | Snapshot caption, clipped to 600. |
| `started`, `ended` | T? | Snapshot `startTime` and `endTime`, converted from milliseconds to epoch seconds. |

`Transcript.jobs(pane)` returns copied rows only from the feed; transcript
fallback returns nil. `Transcript.stream(pane)` also returns copied items.

### 4.8 Slash commands (lib/commands.luau)

`commands` is an optional array of at most 200 `{ name: S, source: S }` rows:
the session's slash-command catalog, read from omp's extension API
(`pi.getCommands()`) when the extension binds the session. It lists the
commands omp knows from **extensions** (`source: "extension"`), **skills**
(`"skill"`) and **prompt templates** (`"prompt"`). omp's own commands (its
builtins) are not in that catalog and are not added here; Simul keeps
those as a fixed list. The names differ per Mac and per project, which is why
the feed carries them.

| Key | Type | Meaning |
| --- | --- | --- |
| `name` | S | The command without its leading slash: a letter or digit, then letters, digits, `-`, `_`, `:` or `.`, at most 64 bytes. |
| `source` | S | omp's source for it: `"extension"`, `"skill"` or `"prompt"` (any nonempty value of at most 64 bytes is accepted). |

The rows are in the catalog's order, each name once, the first 200 kept. A
catalog entry whose name or source fails those rules is left out; a name given
with a leading slash is written without it. The field is `null` when omp has no
`getCommands` (an omp without that API) or the call throws. A command registered
after the extension bound the session appears at the next omp start or
extension reload. The catalog is read once per binding, not on each write.

Readers accept absence; a malformed `commands` is treated as absent and never
rejects the rest of the feed. The list's facts carry the sorted,
de-duplicated union of the field over its live agents' feeds
(`Contracts.Facts.commands`).

### 4.9 omp's settings, keys and prices (lib/idle.luau, window.luau, lib/cold_catalog.luau)

What Simul used to poll omp for, as this omp holds it. Each field is
`null` until the writer read it, and for an omp without the API it comes from
(older omps; omp in rpc mode has no TUI keybindings). Readers accept absence;
a malformed value reads as absent and never rejects the feed.

omp watches its config folders (`fs.watch` on each folder, so a rename-over
write counts) and reloads 200 ms after a change, in every running omp at once
(`config/settings.ts`, `CONFIG_WATCH_DEBOUNCE_MS`). The writer reads settings
with the registry handles (`lookup(id).get(pi.pi.settings)` from
`@oh-my-pi/pi-coding-agent/config/registry`, omp's documented extension API),
observes them with `listen`, and writes the feed again on a change. Probed with
omp 18.22.0: a rename-over write of `config.yml` fired the listener after
176 ms, and the feed file held the new values 575 ms after the write.

| Key | Type | Meaning |
| --- | --- | --- |
| `idle_compaction.enabled` | B | `compaction.idleEnabled` |
| `idle_compaction.threshold` | N | `compaction.idleThresholdTokens` |
| `idle_compaction.timeout_s` | N | `compaction.idleTimeoutSeconds` |
| `idle_compaction.order` | S[]? | `compaction.idleMethodOrder` as omp reads it (`resolveCompactionMethodOrder`: known ids, once each), at most 8; `null` for an omp without the setting (before 19.5) |
| `idle_compaction.warm` | S[]? | The ids in `order` that need the warm cache (omp's `requiresWarmPrefix`: `remote`, `handoff`, `soft`); `null` until omp's compaction functions load, and for an omp without them |
| `idle_compaction.plan` | object? | omp's own plan for this session's current model (`resolveIdleCompactionPlan` with the settings omp's idle gate reads, `cfgCompaction`): `timer` (S[]) the methods its idle timer tries while the cache is warm, empty when no timer arms (the first usable method needs no warm cache); `cold` (S[]) the methods it tries before a person's next send once the cache is cold; `persistent` (B) the model's cache never expires (`isPromptCachePersistent`, OpenAI Codex on its own endpoint), so omp never compacts it while idle; `server` (B?) `/compact remote` runs on the provider for this model (`canUseRemoteCompaction` with the settings `resolveMethodSettings` makes for `remote`: a configured endpoint or the provider's own compaction), `null` for an omp without these functions. Worked out again when the model, a setting it reads or `spotlight` changes. `null` until omp's functions load, and for an omp without them |
| `idle_compaction.changed_at` | N? | When `idleEnabled`, `idleThresholdTokens` or `idleTimeoutSeconds` last changed while this omp ran (epoch s; `null` until one does): omp starts an idle session's compaction delay again from then (`IdleMaintenance.refresh`). |
| `roles` | object | `modelRoles` of omp's global config: role -> model selector (`anthropic/claude-opus-5-5:max`), at most 16. The global layer, as `omp config get modelRoles` gave it: the merged value also holds this session's `--model`, which `role_overrides` carries. |
| `role_overrides` | object? | The roles whose selector in this omp differs from `roles` (omp's `getModelRole` against `getGlobalModelRole`): role -> the selector this omp runs that role on, at most 16; `{}` when none. omp 19.2.1 sets `default` from `--model` (`overrideModelRoles`), also for a role's name: `omp --model slow` runs `default` on slow's selector (`anthropic/claude-opus-5-5:max`), and Ctrl+P then cycles smol → default (opus:max) → slow. Simul's starts with the feed pass no `--model` (§9.1). `--smol`, `--slow`, `--plan` with a value, `PI_SMOL_MODEL`, `PI_SLOW_MODEL`, `PI_PLAN_MODEL` and the project's `.omp/config.yml` set theirs. `null` for an omp without these reads. |
| `cycle` | S[] | omp's Ctrl+P role order, `cycleOrder` of omp's global config, else the value omp runs with (its default `smol`, `default`, `slow`): role names (`[A-Za-z0-9_-]+`), at most 16. |
| `keys` | object | omp's live keybindings for `model_next` (`app.model.cycleForward`), `model_prev` (`app.model.cycleBackward`), `thinking` (`app.thinking.cycle`) and `follow_up` (`app.message.followUp`; older writers omit it): arrays of chords (`alt+p`). omp reads its keybindings once, when the TUI starts, so these are the keys this omp answers to. |
| `picks` | object[]? | This omp takes a role or an effort without keys, and what became of the last ones (§9.2). Absent: it takes none. |
| `models` | object | The prices of the session's model and of every role's model, from omp's catalog (`ctx.models.current()`, `ctx.models.resolve(selector)`), `role_overrides` before `roles`: `provider/id` -> `{ name, window, cost, native? }`, `native` whether the model's API can read an OpenAI summary of its own provider (`compaction.reader`; absent when omp names no API), `cost` as `omp models --json` gives it (`input`, `output`, `cacheRead`, `cacheWrite`, optional `longContext`; no other field), at most 8 rows. A `provider/id` over 160 bytes is no row, and a `name` over 256 bytes is written as the id. Resolved again when the model or the roles change. |

`idle_compaction` is the main session's view: the global file, the project
file of omp's folder and runtime overrides. Simul marks omp's idle
compaction on the cache line only when `plan.timer` names a method (no
`plan`: as before omp 19.5, unless the model is OpenAI Codex), and keeps a
snooze ahead of it (lib/idle.luau); Settings › Replies shows `order` split by
`warm` (lib/v_idle.luau);
its window takes `roles`, `cycle` and `keys` from the freshest feed (kv
`model_roles`, `model_cycle`, `omp_keys`; the newest writer by `bound_at`, so
two omps started with different keybindings never take turns) and its host
takes the cold-return prices from `models` (kv `cold_catalog_v1`). The writer
reads `roles`, `role_overrides` and `cycle` again on every rebuild of omp's
settings' layers (`onLayersChange`), since a runtime override can hide a
global change from a handle's `listen`. Each card keeps its own omp's
`role_overrides` (`C.Agent.role_overrides`); kv `model_roles` stays the
global layer.

### 4.10 The open ask's form file

omp's `ask` takes an HTML form (`args.html`), and the card needs all of it,
which the 600-code-point `dialog` cannot hold. At the ask's
`tool_execution_start` the writer puts it beside the feed file, so the
card does not depend on a transcript read. A large session file can exceed
the host's 2 s read limit, and omp writes nothing to the session while it
waits. An ask from an `eval` cell (`tool.ask`) has no `tool_execution_start`:
omp's tool wrapper reports it as a `tool_call` that names the cell's call
in `parentToolCallId` (read in omp 19.2.0, 19.3.0 and 19.4.0). The writer
puts the form beside the feed file. The transcript holds only the cell's
code, which can build the form at run time.

omp 19.9 can make a form of a reply that ends with a question (its setting
`features.yieldToAsk`). No call makes it, so `call` is `yield-to-ask:` and the
id of the `model_usage` entry with `purpose: "yield-to-ask:extract"`, whose
`completion.reply` omp makes the form from (omp keeps no reply over 4 000
characters there, and that form gets no file). The writer renders that reply
with omp's own `session/yield-to-ask` module. It sees the entry at its 2-second
watch, so the file can lag the form by that long. While an ask from an `eval`
cell is open, its file stays, and this form's comes at that ask's end. The
transcript knows no such call. A reader takes this form for an ask that no
running `ask` call opened, whatever call the transcript still holds open, and
never for the ask of a call.

| Item | Value |
| --- | --- |
| File | `<session_id>.ask` (mode 0600, temp file and `rename` as §1), JSON `{ schema: 1, session_id: S, pid: N, call: S, html: S }`. At most 262 144 bytes: a larger form gets no file. |
| Feed key | `ask_file`: `{ call: S, bytes: N, cell?: S }` while the file holds that call's form, else `null`. `call` is the ask's tool call id; `cell`, only for an ask from an `eval` cell, is that cell's call id (each at most 200 bytes, no control characters). A bad value reads as absent. A call id over that limit gets no file. |
| Removed | At the end of the ask's call (`tool_execution_end`; for an `eval` cell's ask, `tool_result`), at the `tool_execution_end` of the cell that made it (when omp only moved the cell to the background, `details.async.state` is `running`: then once its job no longer runs), at the next ask's start, for a closing question's form at the next message, `/clear` or any `agent_end`, at `session_shutdown` and when an extension reload replaces the writer. The sweep (§1, Stale files) removes an `.ask` whose `pid` is dead or whose session has no `.json`. A reader checks `call` against the feed's `ask_file`, so a file left behind is never shown. |
| Not written | An `eval` cell's ask whose `tool_call` names no `parentToolCallId`. The transcript path stays for it (lib/transcript.luau `eval_ask`). |

The host reads the file when `ask_file.call` changes, and again every 5 s
while it does not read (`tern.fs.read(path, 262144)` in `pcall`, then the
checks: `schema`, `session_id`, `call`). Its form comes before the
transcript's (lib/transcript.luau `Transcript.ask_form`) unless the
transcript holds a newer open call or the end of this one; the transcript
knows an `eval` cell's ask by the cell's call (`cell`). The transcript is
still read while an ask is open: the text the agent wrote before the form
and the masked answers come only from there.

A card of this machine takes the form from omp's record (§4.18), so this file
is for the readers that have no such question: the card of an agent on another
host, of an omp whose extension writes no record, and of a form that the
record marks `pane_only` or that is larger than the card draws.

### 4.11 Receipts of submissions

`sends` is an array of at most 16 receipts, oldest first. Each receipt has
`{ fp: S, loose?: S, at: T, state: "held" | "taken" | "back" | "refused", done_at?: T, via?: S }`.
Older writers omit `sends`, and writers before 0.395.0 omit `via`. The
schema stays at 1.

The writer removes ASCII whitespace (space, tab, line feed, vertical tab,
form feed, and carriage return) from both ends of each main binding's
`input` text. It records one receipt for each nonempty result, including
slash commands. The receipt starts in `held`, with `at` set to the input
time. `fp` has the form `<bytes>:<hex16>`. The first part is the UTF-8 byte
length of the trimmed text. The second part is the first 16 lowercase hex
digits of its SHA-256 hash. For example, `continue` gives `8:e256ee8e7aff6957`.
The receipt does not contain the text.

omp's composer trims Unicode spaces too (JavaScript `trim()`) before the
input, so Simul fingerprints its text trimmed the same way.

`loose` has the form of `fp`, of the text's words alone: its runs of three or
more ASCII letters, joined by one space. A receipt without such a run, and an
older writer's, has none. omp replaces a typed emoticon (`:)`) with an emoji
before the input, so `fp` then differs from the sender's. No emoticon or emoji
holds such a run. Simul uses `loose` only when no `fp` matches and the text it
sent can hold an emoticon.

Simul matches a send by `fp` and an `at` later than the newest receipt that the
feed held when Simul took the send. When it read no feed, `at` must be later than
one second before the send.
Simul claims each matching receipt only once.

- `held`: omp has the text in its queue or is about to take it. The receipt
  has no `done_at` yet.
- `taken`: omp put the message in the conversation, or omp is free and
  its composer does not hold the text. The writer takes the oldest held
  receipt that exactly matches the text of a user
  `message_start` in the main binding. It joins text parts with `\n` and
  applies JavaScript `trim()` to both texts. It takes one receipt per
  message and ignores messages with `attribution: "agent"`.
- `back`: omp's composer holds the text. This can happen after Alt+Up or
  Esc, or when omp refuses a prompt and restores it.

- `refused`: Simul sent the text for another session, so the extension kept it
  from omp (§4.17). The receipt has this state from the start, with `done_at`.

`via` says how a receipt left `held`: `"message"` when a user
`message_start` took it (omp put the text in the conversation: for a slash
command, omp did not run it as a command and sent the text to the model),
`"command"` when omp ran it as a skill (the `message_start` of its
`skill-prompt` message, whose `details.prompt` is the text you typed; older
writers leave it `held` until omp is free, and give `"free"`),
`"free"` when the free rule below took it (omp ran or dropped it without a
user message), `"composer"` for `back`, `"session"` for `refused`.

On each 250 ms inbox poll, the writer checks held receipts at least 1 s
old, even while omp works. Each poll reads `ctx.ui.getEditorText()` once, for
`composer` (§4.14), and the receipts use that text. It applies JavaScript `trim()` to the receipt text
and the composer text. It marks the receipt `back` if the text matches the
whole composer or a whole block in it. A whole block starts at the
beginning or after `\n\n` and ends at the end or before `\n\n`. One to three signs
that are no letter, digit or space, with at most one space after them, can stand
before the text in its block: omp 19.4.11 puts `=> ` before a queued follow-up.
A missing editor method or a read that throws counts as an empty composer.

The writer marks the remaining held receipts at least 1 s old `taken`
when omp is free. On two checks at least 0.5 s apart, `ctx.isIdle()` must
return `true` and `ctx.hasPendingMessages()` must return `false`.
Neither compaction nor a retry can be in progress. A failed check resets
the wait. A missing queue method cannot prove omp is free. Omp may have
changed the text, or an input hook may have handled it.
A builtin command that omp runs at once during a turn (a bare `/switch`)
stays `held` until omp is free: no extension event tells a run command
from a queued steer.

The writer sets `done_at` when it marks a receipt `taken` or `back`.
It drops receipts more than 600 s after `done_at`. At the 16-receipt limit,
it drops the oldest `taken` or `back` receipt first. If all receipts are
`held`, it drops the oldest `held` receipt. Receipts carry over when the
process switches sessions. Changes to `sends` follow the usual 250 ms
write interval. The size guard keeps `sends`.

### 4.12 Compaction runs (lib/actions.luau `compaction_step`)

`compactions` is an array of at most 8 runs, oldest first. Each run says
what omp did with one compaction command that it got as input: `/handoff
[focus]`, or `/compact [method] [focus]`. `/handoff --local` gets a run too, although
it compacts nothing; Simul ignores that run and uses the receipt. Each run is
`{ fp: S, at: T, asked: S?, state: S, started_at?: T, done_at?: T, method?: S, error?: S }`.
`fp` and `at` are those of the input's receipt (§4.11). `asked` is the method
the command names, in lower case: `handoff` for `/handoff`, else the first
word after `/compact` when it is one of omp's methods (`remote`,
`snapcompact`, `handoff`, `spotlight`, `shake`, `smolscan`, `soft`), else
`null` (omp's method order). `method` is the method omp applied
(`compactionEntry.method` of `session_compact`, or `details.method` of the
shake marker), when omp gives one. Writers
before 0.395.0 omit `compactions` (0.391.0 to 0.394.x wrote the handoff-only
`handoffs`); the schema stays at 1.

The states come from omp's extension events only, never from omp's screen.
omp 19.5.1 gave these in a real TUI omp (2026-12-12): the `input`, then
`session.compacting` within 4 ms when omp starts a handoff, then
`session_compact` with `compactionEntry.method` `"handoff"` when it applies
it (after the running turn ends, for a handoff beside a turn). A refusal
("Nothing to compact (session too small)", "Already compacted") and omp's
Esc give no event after the input. The writer never handles
`session_before_compact`: any handler of that event turns off omp's
speculative compaction for the whole session (omp 19.5.1
`session-maintenance.ts`). A real TUI omp 19.5.1 with haiku (2026-12-12)
gave these events to an extension after each input (times from the input):

| Input | Events after `input` | `compactionEntry.method` |
| --- | --- | --- |
| `/handoff` | `session.compacting` (2 ms), `session_compact` (3 s) | `handoff` |
| `/compact` | `session.compacting` (7 ms), a second `session.compacting` (2.5 s), `session_compact` (5 s) | `snapcompact` (omp's method chain chose it) |
| `/compact soft` | `session.compacting` (6 ms), `session_compact` (4.4 s) | `soft` |
| `/compact snapcompact` | `session.compacting` (5 ms), `session_compact` (15 ms) | `snapcompact` |
| `/compact remote` | `session.compacting` (7 ms), `session_compact` (4.2 s) | `remote` |
| `/compact smolscan` | no `session.compacting`; `session_compact` (1.6 s) | `smolscan` |
| `/compact spotlight` | none (omp refused: "Spotlight failed: … requires Stencil auth") | — |
| `/compact shake` | none when omp said "Nothing to shake" (also with 38K tokens of history) | — |
| `/compact shake` (56K tokens, 30K freed) | `message_start` of the shake marker only; no `session.compacting`, no `session_compact` | `details.method` `shake` |
| `/shake` (no run) | the probe recorded none, while `getContextUsage().tokens` fell (38K → 17K); omp 19.5.1's code sends the shake marker for it (below) | `details.method` `shake` |
| `c` (continue shortcut) | no `input`; a `developer` message "Continue." starts a turn | — |
| `/switch haiku` | not submitted: the first Enter takes the completion (`/switch anthropic/claude-haiku-5-5`) | — |

The shake marker, as a real omp 19.5.1 (haiku, `--mode json`, 2026-12-12)
sent it for `/compact shake`, is a `message_start` with this `message`:

```json
{"role":"custom","customType":"idle-compaction-marker","content":"Shaken · 30K tokens freed","display":true,"attribution":"agent","excludeFromContext":true,"timestamp":<ms>,"details":{"method":"shake","trigger":"shake","tokensBefore":56477,"tokensFreed":30283}}
```

omp 19.5.1 builds it for every successful shake path (`#G` in its
compaction code), the bare `/shake` included (`handleShakeCommand` calls
`session.shake`, which ends in `#G`). `/compact spotlight` (which needs
Stencil auth) gives the same marker with `details.method` `"spotlight"`
(`usedSpotlight`); without Spotlight access omp refuses it with no marker.
An idle compaction sends the same `customType` with `trigger` `idle-timer`,
`cold-resume` or `model-switch`: that is no run's end. Every marker, any
`trigger`, makes the writer read `context` again (§4.5).

No `auto_compaction_*` came for a typed command. An automatic compaction at
the threshold gave `auto_compaction_start` (`action: "remote"`),
`session.compacting`, `session_compact` (`remote`), `auto_compaction_end`.
After a turn near the threshold omp also sent a lone `session.compacting`
(a speculative compaction) with no input before it. The `action` of
`auto_compaction_start` is `remote`, `snapcompact`, `handoff` or
`context-full` (any other method; omp 19.5.1 `runAutoCompaction`).

| State | Meaning |
| --- | --- |
| `waiting` | omp got the text and started no compaction yet. |
| `running` | omp started it within 3 s of the input (`session.compacting`), while this run's input was omp's last input and no automatic compaction ran (`started_at`). A run that asked a startless method (below) never takes a start. |
| `done` | `session_compact` came for it (`done_at`, `method`), or for a run that asked `shake` or `spotlight` (or `null`) the shake marker with `trigger` `"shake"` and that `details.method`. The startless methods `smolscan`, `shake` and `spotlight` give no start event: a run that asked one goes from `waiting` to `done` when its own method's `session_compact` or marker comes within 60 s of the input (smolscan took 1.6 s on a short session, longer on a long one); another input that is no compaction command does not take its place. Any other waiting run takes a `session_compact` only within 3 s. A compaction of another method than the run's `asked` (a speculative one) is not its end. During an automatic compaction (between `auto_compaction_start` and its end) a `session_compact` is the run's only when its method is not one the automatic compaction can give (`action` `context-full` gives any method but remote, snapcompact and handoff): omp runs automatic compactions beside a background handoff. |
| `cancelled` | omp's `manual_compaction_end` said `aborted`. |
| `failed` | It ended without its result: the next compaction run started (omp runs one manual compaction at a time), the next run took its end (below), or omp's `manual_compaction_end` came without a result, whose `errorMessage` is `error` (at most 300 code points). omp 19.5.1 gives `manual_compaction_end` to its own screen only, so a run that fails or is cancelled after its start stays `running` until the next run starts or ends. A `session_compact` or shake marker of a method that the waiting run (the newest compaction command, in its window) asked is that run's end, and a `running` run that asked another method or none fails: a cancelled `/compact soft`, or a bare `/compact` that started and that omp cancelled. A `running` run that asked no method keeps an end only when no waiting run asked that method. |
| `not_started` | No start within 3 s of the input (no end within 60 s for a startless method): omp refused it. The state is final: a later `session.compacting` is a speculative compaction. |

The writer drops a run more than 600 s after `done_at`. Past 8 runs it
drops the oldest ended run first. Runs carry over when the process switches
sessions, like the receipts. The size guard keeps `compactions`.

A reader sends `/handoff` or `/handoff <focus>`, or `/compact` and its
arguments, with no space at either end. It claims a run only once the feed
holds the send's own input: the feed's `updated_at` is 1.5 s past the send's
whole-second time, or 3 s passed. Runs match by time, not by `fp`: omp can
change the text before its input hook (emoji autocomplete turns `:)` into an
emoji). The reader takes an unclaimed run with the send's own `asked`,
later than the newest run the feed held before the send and earlier than 10 s
after the send's second; a run
omp started beats one it did not start, then the newest. So a compaction
command typed in the pane less than a second before the send, which omp
then refuses, can stand for it. A `running` run beside a turn ends after
that turn; a `running` run that never ends is an unknown outcome, never a
success.

### 4.13 Side-question runs (lib/actions.luau `side_step`)

`side_runs` is an array of at most 8 runs, oldest first, one per `/btw
<question>` input (a bare `/btw` opens omp's history and makes no run):
`{ fp: S, qfp: S, at: T, state: "waiting" | "started" | "not_started", topic?: S, started_at?: T }`.
`side_runs` is `null` when the session has no file (omp `--no-session`:
`getSessionFile()` is empty, so omp keeps no topic to watch and the writer
makes no run). A reader reads `null` as absent: the writer keeps no runs.
`fp` and `at` are those of the input's receipt. omp keeps each side question
as a topic file `entry-<id>.json` in `<session file without .jsonl>/btw-history/`
(omp 18.16 `btw-history.ts`; Simul's roster reads the answers there,
lib/btw.luau). The writer lists that folder when it records the input and
on each 250 ms poll while a run waits. A topic id that was not there at the
input, seen within 3 s of it, starts the run (`topic`, `started_at`); none
makes it `not_started` (omp refused it: another side question runs, or no
model). A new topic goes to the waiting run whose question it holds: the
writer writes as `qfp` the fingerprint (§4.11 form) of the input's text
after `/btw` and the space or colon that follows it, trimmed with JavaScript `trim()`, and compares it with the
fingerprint of the topic file's `question`, trimmed. Only a topic whose
question no waiting run asked (an unreadable file, or omp changed the text)
goes to the oldest waiting run. So a refused earlier run never takes the
topic of a later input. A session switch, resume, branch or new session
(the session file changes) ends every waiting run as `not_started`: its
topic list belongs to the old session. A real omp 19.5.1 (2026-12-12) wrote `entry-<16 hex>.json` and a
`.lock` beside it within 150 ms of `/btw why?`; a second `/btw why?` 0.6 s
later gave its `input` but no topic (omp put the text back in the composer).
omp gives an extension no other event for a side question. Writers before 0.395.0 omit `side_runs`. The writer drops a run
600 s after it ended; the size guard keeps `side_runs`. A reader claims a run
as it claims a compaction run (§4.12); when the row has `qfp`, the reader claims by `qfp`, the fingerprint of its own question. omp turns a typed emoticon into an emoji before the input, so when no `qfp` is the reader's and its text can hold an emoticon, it takes a row whose receipt (§4.11: the same `fp` and `at`) has the `loose` of that text and whose `qfp` no other pending send asks; it takes none when such rows have different `qfp`.

### 4.14 Composer (lib/simul.luau `prediction`)

`composer` is `{ empty: B, at: T }` or `null`: whether omp's composer holds no
text (`ctx.ui.getEditorText()` trimmed with JavaScript `trim()`), read on
each 250 ms poll; the writer writes when `empty` changes, and `at` is when it
read that value. `null` when the editor method is missing or throws. Writers
before 0.395.0 omit it. A reader uses it to decide whether omp's prediction
can count; the prediction itself is display text from omp's screen.

### 4.15 Guesses (lib/feed.luau `Feed.guesses`)

`prediction` is `{ entry: S, choices: [S] }` or `null`: the guesses omp made
at the user's next message, from the newest `model_usage` entry with
`purpose: "composer-prediction"` (omp 19.6 with `composer.predictions`).
`entry` is that entry's id. An entry that omp made for another message than the
branch's newest one does not count: `prediction` then stays as it was. `choices` holds 1 to 4 guesses, most likely first,
each at most 500 UTF-16 units: the entry's `completion.reply` parsed as omp
parses it (one guess a line, list markers and wrapping quotes taken off,
whitespace runs as one space, a lead-in line that ends in `:` skipped, repeats
dropped). With `composer.predictionAlternatives` omp asks for up to four;
without it, one. `null` when the entry has no `completion.reply` (omp keeps
none over 4 000 characters), when omp did not offer it (`completion.offered`
is not `true`, or the request did not stop normally), when its reply is
`NO_PREDICTION`, and after a later `message` entry. The writer sees a new entry
at its 2-second watch, so `prediction` can lag omp's composer by that long. A
reader takes `choices` only while omp's composer shows the first one as its
ghost. Simul keeps that set for the same session and finished turn when the
ghost or feed disappears. Writers before 0.405.0 omit it.

### 4.16 The rewind on the card (lib/rewind_card.luau)

Three files beside the feed file, each JSON with `schema: 1`. They go with the
session's `.json`: at its removal (§1), and in the sweep when the session has
no `.json`.

| File | Content |
| --- | --- |
| `<session_id>.outline` | The branch in short, written by the extension: `{ schema, session_id, leaf, users, earlier, rows, at }`. `leaf` is the branch's last entry id, `users` the number of your messages on the branch, `earlier` the number of older turns left out. At most the newest 60 turns that start with a message (entries before the first message stay when no turn is left out for that limit), 32 000 characters of each text and 524 288 bytes in all (the oldest turns go first). |
| `<session_id>.rewind` | Simul's request: `{ schema, nonce, at, target, last }` to rewind to the entry `target`, or `{ schema, nonce, at, undo: true, of }` to undo the rewind whose request had the nonce `of`. `last` is the newest user-role message that the card showed. Simul then types `alt+z` in omp's pane; the extension removes the file when it reads it. It does not run a request whose `at` (whole seconds) is more than 4 s away. |
| `<session_id>.rewound` | The extension's answer: first `{ schema, nonce, busy: true, at }` while a running turn stops, then `{ schema, nonce, ok: true, leaf, … }` or `{ schema, nonce, ok: false, why, at }`. |

A row of the outline is one of these, oldest first:

- `{ id, k: "user", text, from?, at }`: a message. `from` names another sender; without it the message is yours.
- `{ id, k: "answer", text, more?, steps, edits, unsure?, tail?, tail_edits?, tail_unsure?, at }`: the last answer of the turn, or of its part before a compaction. `more` is `true` when `text` is cut. `steps` counts the tool calls, `edits` the files that those of `edit`, `write` and `ast_edit` edit (one per call, or each file that an edit's `input` names), a `write` to `agent://` or `proc://` and a skipped call not among them. `unsure` is `true` when one of those calls failed or was stopped (it may have changed its files all the same) or, in the newest reply, has no result yet; its files count in `edits`, and the card then gives no number of the edits that stay. `tail`, `tail_edits` and `tail_unsure` say the same of the calls from the answer's own on, which a rewind to it takes out. An empty `text` means that the turn only ran tools.
- `{ id, k: "compaction", text, before?, tokens? }`: a compaction. `text` is its summary's first goal, else its first line that is not a heading. `before` is the last message or compaction before it (an empty reply does not count); it is absent when a row already stands for that point, or when that entry is a user-role message. `tokens` is the context before it.

In an answer to a rewind, `gave` is the text of a message of yours that the
rewind took back, `attached` says that the message also held parts that are not
text, such as images (older writers omit it, which means unknown), and `kept`
is `true` when omp's composer held your draft, so `gave` did not go there. The
answer to an undo that worked has `undo: true`.

### 4.17 The guard of a send (lib/send_guard.luau)

A text sent from a card is for the session that the card showed. omp can
switch to another one (`/new`, `/resume`, a branch, a fork) before the text
arrives. `guard: 1` in the feed says that this omp keeps such a text back. A
writer without the field, and one whose folder could not be made, has no guard:
Simul then only reads the session file before it types, and after an interrupt
waits a second when no feed tells the turn's end.

Before Tern types, Simul writes one file for the text:

| Item | Value |
| --- | --- |
| Folder | `<feed folder>/expect/<pid>/` (mode 0700), `pid` as in the feed. The extension makes it when it starts to write the feed, without what an older process of that pid left, and removes it at the end. The sweep (§1) removes the folders of dead processes. |
| File | `<epoch ms, 15 digits>-<send id>.json`: `{ schema: 1, session: S, fp: S, loose?: S, at: T, until: T }`. `session` is the id of the session whose reply the card showed (a Send of the text after its refusal, or after a `/new` from the same card, is for any session and has no file), `fp` and `loose` are the text's as in §4.11. Simul removes the file when Tern did not take the text. |
| Not for | An agent on another host, a sleeping pane (it wakes as another process), a send to a rewound session (§4.16 guards that one), omp's continue shortcut, and a bare `/btw`, which holds no text. |

On each input of the main binding the extension looks for a file with the
input's `fp`, else with its `loose`. Two sends can have one text: the file for
the current session counts first. It removes the file and then decides:

- The session is the current one, by its id or by the id in its file's name:
  omp gets the text.
- Another one: the extension answers the input with `handled`, so omp does
  nothing with the text, and writes a `refused` receipt. The card says that
  its session changed, and keeps the text.
- A switch or a branch began (`session_before_switch`,
  `session_before_branch`) and did not end: omp ends the old turn before it names
  the new session. The text waits for the end of the switch, at most 10 s after its
  beginning, and then goes by the rules above. omp has no event for a switch that
  another extension cancelled or that failed: the text goes after that wait. When
  a second switch began meanwhile, it waits for that one too, at most 20 s in all.
  So a switch that takes longer can still get it.

The feed has the new session's name before Tern does. So with no usable feed
file for the session that Tern names, Simul takes the process from the newest
one whose `pane` is the agent's, and reads the receipt there too.

The extension holds and refuses no other input: what you type in the
pane, a text whose `until` passed (50 s, less than Simul waits for a receipt),
one that omp or another extension changed (a masked secret), and one that omp
takes before its input event (a message to a subagent, a side question's or a
tangent's composer). Two limits: omp runs its input events in order, so your next
Enter waits behind a held text; and a file for a text that omp took before the
event stays until its `until`, so the same words typed in the pane in that
time, after a change of the session, are refused with no card to tell.

### 4.18 omp's questions (omp/questions.ts)

omp owns a question. The extension gives it out as data with an id of its own,
takes one whole answer for that id, and says what became of each answer. omp's
own dialog stays open beside it: the first answer wins and closes the other
side. Only the main session of a TUI omp does this.

The extension stands behind the methods of omp's dialog controller, so a
question from the `ask` tool, an `eval` cell, omp itself, an MCP server or
another extension gets the same record. Tool approvals come from omp's event
`tool_approval_requested`. Not recorded: a dialog that omp marks as opened by
you, omp's console, a screen that another extension draws, and the plan
review (§4.2 has its wait).

On the card of an agent of this machine, a recorded `form` or `approval`
without `pane_only` comes before what Simul reads from omp's drawing. For the
other kinds, for a form larger than the card draws, for an omp without a
record and for an agent on another host (§10 does not carry the record), Simul
still reads the drawing.

**The record.** All times are epoch seconds.

| Item | Value |
| --- | --- |
| File | `<feed folder>/questions/<pid>.json` (mode 0600, temp file and `rename` as §1). The key is the process, because two omps can run one session. It is written before omp shows the dialog, and again at each change. A failed write is tried again. |
| `v` | N: `1`. |
| `pid`, `pane` | N, and N or `null`, as in §4.1. |
| `session` | S or `null`: omp's session file. When omp changes it with no event (a moved session, a resume that fails), the record follows within 250 ms. |
| `seam` | S[]: the methods of omp's dialog controller that the extension reached, such as `showFormDialog`. A dialog of a method that is missing here has no record. |
| `listening` | B: a paste into the pane reaches the extension. `false` during a reload of the extension, until the new code listens; while omp lends its terminal to another program, such as your editor; and while omp runs a session whose start it did not report (below). |
| `note` | S: tells an agent that reads the file that the questions are for the person. |
| `questions` | object[]: the open questions, oldest first (below). |
| `ended` | object[]: the last 64 questions that ended, oldest first: `{ id: S, by: "card" \| "pane" \| "omp", how: "answered" \| "cancelled" \| "declined" \| "timeout" \| "closed" \| "failed", msg?: S, pane?: S[], replaced?: S[], fault?: S, at: T }`. |
| `refused` | object[]: the last 64 refused answers, oldest first: `{ msg?: S, id?: S, why: S, fields?: { "<index>": S }, at: T }`. `msg` is absent when the answer had no valid one, `id` when it had none. |

**A question** has `id` (exactly 16 hex characters, new for each question,
never used again, and the same string as in `wait.ids`, §4.2), `at` (T, when it
opened), `kind`, `title` (S), `timeout` (N?, the length of omp's time limit in
milliseconds, not the moment it ends) and `pane_only` (S?). With `pane_only`
the extension takes no answer for it. The record is never over 1 MiB: before
that, the newest questions lose their `rest` (`rest_chars` stays), and then
become `pane_only: "size"`. The other fields depend on the kind:

| `kind` | Its fields | Its answer |
| --- | --- | --- |
| `form` | `declinable: B`, `sections: [{ title: Span[], blocks: Block[] }]`, `fields: Field[]`, `cards: Card[]` (below) | the state of the whole form (below), `"cancel"`, or `"decline"` when `declinable` |
| `select` | `options: [{ label: S, description?: S }]`, `initial?: N` (the index of the option omp starts on) | `{ on: N }` or `"cancel"` |
| `confirm` | `message: S` | `true`, `false` or `"cancel"` |
| `input` | `placeholder: S?` | `{ text: S }` or `"cancel"` |
| `editor` | `text: S?`, what it starts with | `{ text: S }` or `"cancel"` |
| `questions` | `questions`: the list of omp's `askDialog`, each with `id`, `question`, `options` and `multi` | `{ answers: [{ on: N[], other?: S, note?: { option?: N, text: S } }] }`, one for each question, `"chat"` or `"cancel"` |
| `approval` | `tool: S`, `text: S`, `rest?: S`, `rest_chars?: N`, `masked?: true`, `session?: S`, `grants?: [{ scope: "folder" \| "target", label: S, alwaysLabel: S }]` (below) | `{ approve: "once", seen: S }`, `{ approve: "session", seen: S }`, `{ approve: "folder" \| "target", always: B, seen: S }` or `{ deny: true }`; no `"cancel"` |

All indexes in the record and in an answer count from 0.

| `pane_only` | Why the pane alone can answer |
| --- | --- |
| `"password"` | The form has a password field, or the input is secret. No field and no value of such a form is in the record. |
| `"size"` | The question is over 64 KiB, or the whole record would pass 1 MiB. The record has its kind and title. |
| `"search"` | omp's search list, which fetches its options as you type. |
| `"unreadable"` | omp gave the dialog in a shape that the extension does not know, or omp's form reader is missing, or omp is older than 19.7, where a note on an option that is not chosen fails the whole answer. |
| `"host"` | omp takes no extension's answer for this approval: a call with a provider's safety checks, one that `tools.restrictedFolders` stopped, or an omp that has no such answers. |

**A form** is omp's own reading of the HTML (its `parseHtmlForm`), in document
order:

- `Span`: `{ text: S, style?: "code" | "strong" | "em" | "mark" }`. A `\n` in
  `text` is a line break.
- `Block`: `{ kind: "text", spans, heading: B }`, `{ kind: "list", items: Span[][], ordered: B }`,
  `{ kind: "pre", text }`, `{ kind: "table", rows: Span[][][], headerRows: N }`,
  `{ kind: "image", src, alt, path?: S }`, `{ kind: "svg", alt }`, `{ kind: "mermaid", source }`
  or `{ kind: "field", field: N }`, the place of `fields[N]`. The markup of an
  `svg` and the `src` of a `data:` image stay out. `path` is the absolute path of
  a local picture, from the session's folder for a relative `src`; `~/` and
  `file:` work too. A web address or a `data:` image has none.
- `Field`, a choice: `{ kind: "choice", name: S, question: S, label: Span[], multi: B, select: B, other: B, required: B, options: [{ value: S, label: Span[], checked: B, disabled: B }] }`.
  `other`: the form adds a text of your own.
- `Field`, a text: `{ kind: "text", name: S, question: S, label: Span[], type: S, multiline: B, value: S, placeholder: S, required: B, rows: N, min?: N, max?: N, pattern?: S, minLength?: N, maxLength?: N }`.
- `Card`, one card of a deck: `{ name: S, question: S, blocks: Block[], yes: S, no: S }`.
  omp shows a deck alone, so `fields` is `[]` when `cards` is not.

**An approval** holds what the person must see before an Approve:

- `text` is omp's whole prompt, with the shell command after it when the prompt
  does not hold that command whole.
- omp's prompt is often not the whole call: it cuts each value at 2 000
  characters, and for some tools it names only a part. `rest` holds the values
  of the call's input that omp's prompt does not surely show, in the input's order,
  each as `<path>: <value>` with a path like `edits[1].new`. A value of several
  lines starts on the line after `<path>:`, with its line breaks as they are. A
  value counts as shown when it is the shell command, or when the prompt has
  lines of its own for it under its key, which no other text of the call holds.
  In doubt it is in `rest`, so `rest` can repeat a part of `text`. When omp cut
  the prompt, or took invisible characters out of it, each value but the
  command is there. `rest` is absent when `text` shows all. When the question
  would pass 64 KiB with it, or the record 1 MiB, `rest` is left out and
  `rest_chars` gives its length.
- `masked` says that the call runs with named secrets, which `text` and `rest`
  show as placeholders.
- `session` is the label of omp's choice for the whole session. `grants` are
  the choices that omp can remember: `label` for this session, `alwaysLabel`
  for later ones too. An approval without one of them takes no such answer.

**The answer** is one bracketed paste into the pane:

```text
ESC[200~simul-answer:{ "msg": S, "id": S, "at": T, "answer": A }ESC[201~
```

It is at most 1 MiB. JSON escapes control characters, so no text in it can end
the paste, and it holds no line feed. `msg` is the sender's own id for this
answer, new for each try: 1 to 64 characters of `[A-Za-z0-9_.-]`. `at` is the
time of the write. `A` is the answer from the table of kinds. An empty list
must be `[]` (in Luau `tern.json.array({})`).

For a form, `A` is:

| Key | Type | Meaning |
| --- | --- | --- |
| `fields` | object[] | All fields by position: `{ name: S, on?: N[], other?: S, text?: S, set? }`. A choice has `on`, the options that are on, and `other`, its own text. A text field has `text`. `set` says what the person set on the card: `true` for a single choice or a text; for a checkbox group (`multi`) the list of the option indexes they turned on or off, and `"other"`. It is absent when they set nothing. |
| `cards` | object[] | All cards by position: `{ name: S, to: true \| false \| null, set?: true }`. `set`: the person decided this card on the card, Skip too. `to: null` with `set` is that Skip, and it wins over a verdict in the pane. `to: null` without `set` leaves the pane's verdict. |
| `notes` | object[]? | `{ field: N, option: N, text: S }` or `{ card: N, text: S }`. |
| `flagged` | `true`? | The person saw the broken rules and sends the form as it is. |

What the person set goes to omp. The rest stays as the pane's form has it. A
missing field or card, or another name at its position, refuses the answer: a
part that the card did not show cannot go out unseen.

An answer that approves has `seen`: the SHA-256, in lower-case hex, of `text`,
a zero byte, `rest` (empty when there is none), a zero byte and the label of the
choice, from the question that the card drew. The label is `Approve` for `"once"`, else
`session`, the grant's `label`, or its `alwaysLabel` when `always` is true. The
extension makes the same sum from the question in its memory and refuses a
difference, so a changed record cannot make a person approve another call. It
also refuses an answer to an approval, an approving or a denying one, whose
`at` is more than 10 s old: omp or Tern can hold a paste, and a late one must
not approve.

**Receipts.** The extension consumes every paste that starts with
`simul-answer:`, also a bad one, so none reaches omp's composer or an open
form. A paste whose JSON it cannot read leaves no entry. Readable JSON without
a valid `msg` leaves a `refused` entry without `msg`. It takes each other
answer whole or changes nothing in omp, and one entry with its `msg` says
which (`how` is `declined` for a denied approval):

- An `ended` entry with your `msg`: omp has the answer. `pane` names the form's
  questions with a part that came from the pane, `replaced` those where the
  card's answer replaced another one there. `fault` says that the pane's part
  was lost.
- An `ended` entry for the question without your `msg`: another answer won.
  `by` is `card` (another message), `pane`, or `omp`, which ended it itself:
  its time limit (`timeout`), an abort (`closed`) or an error (`failed`).
- A `refused` entry: `why` is `gone` (the question is not open), `pane only`,
  `check`, or a sentence. `check`: the form breaks its own rules (`required`,
  `pattern`, `min` and the like), and `fields` gives the reason by the field's
  index. The question stays open. As in omp's dialog, a broken rule does not
  block: the next answer with `flagged: true` goes.

**The listener at a change of session.** omp ends an extension's listeners just
before `session_switch` for `/new` and `/resume`, so the extension listens again
there. It leaves the old listener to omp, which puts it back when a resume
fails. A fork, a branch, a move in the tree and `/clear` keep the listener. In
the short gap a paste would become text in the composer, and a `/new` that fails
late has no event at all. `listening` is therefore true only in the session of
the last session event, or in the one that omp left then, to which a failed
resume goes back. A sender compares `session` too. An open approval ends with a change of
session.

**Another program in the terminal.** omp lends its terminal to your editor
(Ctrl+G), and to the shell after Ctrl-Z, through its `suspend`. The extension
stands behind that method: the record says `listening: false` before the
terminal goes, and the true state when omp has it back. An omp whose `suspend`
the extension cannot reach says nothing of it.

**Lifetime.** Open questions, `ended` and `refused` outlive a reload of the
extension, and the file stays through it. A clean exit removes the file. The
file of a dead `pid` counts as gone, and the sweep (§1, Stale files) removes it.
A record that a reader cannot read ends no question.

**Who sends, and when.** Only Simul's host half sends an answer, because only it
has `tern.pane.write`. It writes once for a person's tap on a card, and nothing
that it reads back from a file or from `kv` starts a write. The tap names the
question's id, and another id at that moment refuses it. Right before the write:

1. It asks `ps` for the `pid`. The process must live and be in the terminal's
   foreground (`stat` has `+` and no `T`): after Ctrl-Z the shell would get the
   text.
2. It reads the record again: `v` is 1, `listening` is true, `session` is the
   agent's session, `pane` is the agent's pane (or this is the only live record
   of that session: `TERN_PANE` can be old), and the question is open, has an id
   of exactly 16 hex characters and no `pane_only`.

When one of these fails, it writes nothing.

The card offers Approve, and each choice that approves more, only when it shows
the whole `text`, at most 6 000 characters. For a longer one it has Deny and the
way to the pane. It shows `rest` too when both fit in that limit; else it says
that omp shows only a part of the call, and still offers Approve, as omp's own
dialog does. With `masked` it says that named secrets show as placeholders. A
closed card that shows only the start of a call takes no answer, and a call that
just appeared takes none for 500 ms.

**Trust.** A paste into the pane is what Tern's own `send` can do, so the
channel gives no program a new power. The extension takes an answer only from
its pane's input: no file that a tool writes can answer a question. A tool that
can write files can change the record, and so what a card shows. `seen` keeps
such a change from approving another call. The limit is that of §9: a program
that runs as you can also type in your pane, or change omp's settings and
extensions.

## 5. Mapping to Simul, by consumer

| Simul today | From this file |
| --- | --- |
| host `Link.obs = cache.observe(entries)` | `{ at = cache.at, ttl = cache.ttl_measured, provider = cache.provider, model = cache.model, reset = cache.reset }`, with `"compaction"` read as `"model"` while the session's model differs from the cached one; `nil` when `cache` is `null` |
| host `Link.checked = now` | the read time, while the file is valid (§3.5) |
| host `Link.version = cache.runtime_version(entries)` | `omp_version` |
| host `Link.written = cache.written(entries)` | `written_at` |
| host `Link.changed`, `size`, `mtime`, `xseen`, `xat`, `read`, `level` | not needed: `rev` and `changed_at` |
| host `Link.facts` (`Contracts.TurnFacts`) | `{ at = read time, turn = turn.last.id, turn_at = turn.last.at, text = turn.last.text, progress = todo.progress, tool = { name = tool.name, target = tool.target }, step = the current step derived from turn.items, handoffs = turn.hands, turn_started = turn.started_at, prompt_from = turn.prompt_from, start_irc = turn.start_irc, prompt_env = turn.start_env, steers = turn.steers when it is not empty, dialog = dialog, omp_session = session_id, lineage = lineage, task = turn.task }`, and `stop` (`"aborted"` only with `by_user`, or `"error"`), `error`, `cleared`, `forked_from`, `re_question = turn.re_question` and `feed` (the document); `progress` is absent for a stale list (§4.4); keep the previous `error` while a failed turn has the same `turn_at` and the feed has none; keep `reason` from the previous facts while `turn` is unchanged, as `Transcript.parse` does; keep `handoffs` from the previous facts while `turn.hands` is absent and `turn_started` is unchanged |
| `Transcript.stream(pane).start_irc` | `turn.start_irc`; the bubble names `label`, else `Agent <from>`, and shows the body without looking for local attachments. |
| `Transcript.turn_replies(pane)` (the phrase rules and the classifier's blocks) | `turn.replies` (`tail`, `after`), then `turn.last.final_tail` with `turn.last.after` |
| `Transcript.full_final_text(pane)` (open card) | `turn.last.final_tail` when `final_chars <= 6000`; else the transcript (§8) |
| `Transcript.earlier(pane)` (open card) | `turn.replies` and `turn.last.after`; a reply whose `tail` is shorter than `chars` (or `null`) asks for the transcript (§8), whose whole replies stand in once its fold reached the same `turn.last.id` with as many replies. A `null` tail (the size guard) keeps the turn from the classifier until then. |
| `Transcript.stop(pane)` | `turn.last.stop` |
| `Transcript.finished(pane)` | `not turn.working` |
| `Transcript.blocked(pane)` | `todo.blocked` (or `{}`) |
| `Transcript.tasks(pane)` | `Progress.from_details({ phases = todo.phases }, true).tasks` when `todo.phases` is a table |
| `Transcript.tools(pane)` | `tools` (`{ name, target, id, full, failed }` per row) |
| `Transcript.work(pane)` | `turn.work` plus turn times; otherwise a partial count from `tools` (§4.3) |
| `Transcript.say(pane)` | `turn.say` |
| `Transcript.say_at(pane)` | `turn.say_at` |
| `Transcript.needs_you(pane)` | `turn.needs_you` |
| `Transcript.turn_start(pane)` | `turn.started_at` |
| `Transcript.subagents(pane)` and roster `Subagents.rows(look)` (find + stat + 64 KB tail every second) | `subagents` (`name`/`kind` from `Subagents.label(path)`, `state`, `task`, `tool`) |
| `cache.fallback` / `NEWEST_SCRIPT` ("cwd" link) | §3.6 |
| host versions look (`omp --version` per pane, O2) | `omp_version` per session |
| window `omp config get modelRoles`, `omp config get cycleOrder` and the keybindings file (every 5 min before 0.149.0) | `roles`, `cycle`, `keys` from the freshest feed; one read at window start when no feed has them |
| host `omp models --json` (every 6 h before 0.149.0) | `models` of the fresh feeds |

## 6. Size guard

The writer keeps the file at or under 61 440 bytes. When the encoded document
is larger, it sheds these fields in order and stops when the document fits:

1. `turn.last.by_user` (removed; the reader then shows no interruption note for an aborted turn).
2. Every `turn.items[].out`.
3. Every thought item's `text`.
4. Every `turn.items[].full`, and every `more` (the other files of an edit)
   in `turn.items`, `tool`, `tools` and `subagents[].tool`.
5. Oldest stream items, one at a time, increasing `turn.items_omitted`.
6. Every job's `caption`.
7. Every `tools[].full` (`null`, with `tools_full_omitted = true`).
8. Every later reply's `turn.replies[].tail` (all but the first) cut to its last 1 500 code points.
9. Every `turn.replies[].tail` (`null`) and `turn.replies[].at` (removed).
10. `turn.last.final_tail` (`null`).
11. `todo.phases` (`null`, with `phases_omitted = true`).
12. `subagents` beyond the first eight.
13. `tools` (`[]`) and the dialog's options (question cut to 120).
14. `turn.hands` (removed; the reader then takes the fan-out from transcript facts, never a truncated array).
15. Every job's `command` (removed).
16. `turn.prompt` cut to 400 code points (a cut ends in `…`; a message prompt's envelope line, §4.3, stays whole and only the text after it is cut).
17. `turn.answers`, `turn.answers_at`, `turn.answers_timed_out` and `turn.answers_cancelled` (removed; the reader takes the answers from the transcript).
18. `commands` (`null`: the catalog is unknown, as when omp has no catalog API).
19. `models` (`null`: no prices; a reader takes the catalog from another feed or reads it itself).
20. `turn.prompt` cut to 80 code points (ending in `…`; a message prompt's envelope line stays whole, and nothing else follows it when it is longer than that).

A reader treats each dropped value as unknown. The size guard never drops
`turn.work`, even when it removes all stream items, and never removes
`turn.prompt`: a prompt is at worst a head of 80 code points, or its envelope
line. It drops `commands` late: it holds at most 200 short rows (one name, one
source), and a warning about a slash command needs the whole catalog, so it is
never cut to part of one.

Each field above has a bound. The writer also bounds every name it takes from omp
or a provider, which the guard does not shed: a model id or provider (`model`,
`usage`, `cache`, `models`), a role, an effort, a stop reason, an omp version, a
job or subagent id, a kind, an agent name, a call id (`ask_file.call`, 200 bytes) and a
compaction id (`restore.from`), and the entry ids of `tree`. A name over its limit (160 bytes; 256 for a
catalog name or a compaction id, 1 024 for a path, 64 for a version, and 32 for a kind, effort or
stop reason) is `null` in the file (a job with such an id is left out, a
`models` row with such a key is no row, a catalog name becomes the model's id,
and a `restore` or a `tree` with such a `from` is `null` as a whole), never cut, because a cut name would
name something else. So the document fits after step 20 unless a field outside
the list is unbounded (an enormous `cwd` or session path). Then the writer does
not write it: the previous file stays, its `updated_at` stops moving, the reader
rejects it after 90 s (§3), and the transcript path takes over. The writer logs
the refusal once.

`dialog.more` counts the options that `dialog.options` leaves out; `subagents_live`
(§4.6) marks a cut `subagents` list.
Empty arrays therefore do not prove that the writer observed no items. The
reader uses conservative detail fallback where the remaining fields show an
omission. It cannot detect every dropped subagent row or dialog option from
this schema alone. `tools_full_omitted` (it also covers step 13),
`todo.phases_omitted`, `turn.last.final_chars` and `turn.replies[].chars`
provide explicit evidence for their fields: a tool with `full: null` and
`tools_full_omitted = false` has no full argument (`eval`, `wait`).

## 7. Example

This example uses a fictional session.

```json
{"schema":1,"writer":"tern-radar-feed","session_id":"019b76da-a800-7000","session_file":"/Users/fixture/.omp/agent/sessions/-Projects-atlas-docs/2026-01-01T00-00-00-000Z_019b76da-a800-7000.jsonl","cwd":"/Users/fixture/Projects/atlas-docs","pid":31415,"omp_version":"18.16.0","bound_at":1767225601.1,"heartbeat_s":60,"state":"working","state_since":1767225720.5,"wait":null,"compacting":false,"retrying":false,"run":{"started_at":1767225720.5,"ended_at":null,"will_continue":false},"step":{"index":2,"started_at":1767225725.3,"ended_at":null},"turn":{"started_at":1767225720.4,"working":true,"prompt_from":null,"say":"I will check for broken links in the sample index.","hands":[],"answers":[],"steers":[],"last":{"id":"beef0123","at":1767225660.4,"stop":"stop","text":"The sample index is ready.","final_tail":"The sample index is ready.","final_chars":26}},"dialog":null,"tool":{"name":"bash","target":"bun test links","started_at":1767225726.1,"ended_at":null,"failed":false},"tools_full_omitted":false,"tools":[{"id":"toolu_sample_1","name":"read","target":"docs/index.md","full":"docs/index.md","failed":false,"started_at":1767225722.0,"ended_at":1767225722.1},{"id":"toolu_sample_2","name":"bash","target":"bun test links","full":"bun test links","failed":false,"started_at":1767225726.1,"ended_at":null}],"todo":{"at":1767225721.0,"progress":{"done":1,"total":3,"phase":"Check links","phase_i":1,"phase_n":1,"current":"Run the link tests"},"phases":[{"name":"Check links","tasks":[{"content":"Read the sample index","status":"completed"},{"content":"Run the link tests","status":"in_progress"},{"content":"Review the test results","status":"pending"}]}],"phases_omitted":false,"blocked":[]},"usage":{"at":1767225725.3,"provider":"anthropic","model":"claude-opus-5","input":24,"output":216,"cache_read":12000,"cache_write":360,"total":12600,"cost":0.012,"stop":"toolUse"},"cache":{"at":1767225725.3,"provider":"anthropic","model":"claude-opus-5","ttl_measured":3600,"ttl_requested":3600,"reset":null},"written_at":1767225726.25,"context":{"tokens":12300,"window":200000,"percent":6.15},"subagents":[],"updated_at":1767225726.25,"seq":12,"rev":10,"changed_at":1767225726.25}
```

## 8. What the file does not provide (the transcript path stays for these)

1. **omp sessions without the extension**: non-TUI modes (print, json, rpc,
   ACP; except an RPC check with an explicit `SIMUL_FEED_DIR`), `--no-extensions`,
   omp builds started before the extension was installed, and non-omp agents.
2. **A final message longer than 6 000 code points in full**: the open card's
   full text (`LIMIT.full_text`, 65 536) needs the transcript then
   (`turn.last.final_chars > 6000`). The classifier needs only the end. The
   same holds for the earlier replies of a turn (`turn.replies`): the file
   carries the last 6 000 code points of each, so the open card shows a reply
   of up to that length whole without the transcript.
3. **BTW side questions** (`/btw`): omp keeps them in
   `<session>/btw-history/entry-*.json`; the roster keeps reading those files
   (lib/btw.luau). Extensions get no BTW event.
4. **Subagents from before the extension bound that had no turn since**, and the
   result `.md` files of subagents: not listed. Such a subagent gets its row at
   its next turn, or at once when it binds again during one.
5. **Streaming text**: `message_update` is not observed on purpose; `turn.say`
   comes at each `message_end`. The transcript has no streaming text either.
6. **Cache refresh attempts without an outcome**: omp may decide to warm a
   cache without recording a hit, a write, or a miss. Simul leaves the clock
   unchanged until omp records an outcome.
7. **Past sessions** (`lib/past.luau`): the file exists only while the session
   is live.
8. **Tool call times of replayed history**: `tools[].started_at` /
   `ended_at` exist only for calls this process ran.

## 9. The Simul message inbox

The `simul_message` tool and its reports never type into the receiver's
pane. Typed text goes to whatever has the focus there, such as an open
`ask` form or a draft in the editor. The tool writes the message to a folder
that the receiver's extension reads.

| Item | Value |
| --- | --- |
| Folder | `<feed folder>/inbox/<session_id>/` (mode 0700), one per receiving session. |
| Message | `<time>-<pid>-<n>-<id>.json` (mode 0600): `{ "id": S, "pid": N, "from_pane": N, "from_title": S, "kind": S, "expects_reply": B, "reply_to": S?, "body": S }` (`inbox: 2`). `<time>` is the sender's epoch milliseconds in 15 digits (monotonic within the sender process), `<pid>` the sender's pid in 7 digits, `<n>` a 6-digit counter of the sender process, so names sort in send order. `pid` is the receiving omp's pid from its feed. `kind` is `request` (it expects a reply), `reply` (it answers `reply_to`), `report` (a worker's automatic result, §4.3), `message`, or `task` (a spawned omp's first prompt). `body` is the sender's text. The file is at most 1 MiB, escapes and fields included. |
| Write | A temp file `.<name>.tmp` in the same folder, then `rename`. A reader ignores names that start with `.` or do not end in `.json`. |
| Pending request | Before posting a request, a sender that knows its session ID creates `.requests/<id>.<sender session>` in the receiving inbox. **Leave crew** uses the lead's marks (the parent session's, and those of the session that stands for it) to cancel automatic reports even before the first receipt. A reply removes the mark. |
| Explicit report | After a clarification, a reply to the original task can include `details.turn` in the tool result, when the receiver runs the parent session or stands for it. It names the start envelope (`env`), `started_at`, `task` and `re_question`. The transcript reader can then match the report after the worker exits. The inbox message does not change. |
| Who may send | A sender writes only to a live feed (`pid` alive) with `inbox: 2` whose `session_file` is the pane's `omp_session_file` in `tern inspect`. It looks at `<session_id>.json` for the id in that file name, then at every feed (a session resumed from a file with another name). Without one the tool fails and sends nothing: the receiver is an omp older than 19.1, one that started before 0.213.0, or one without the extension. A hibernated pane is the exception (below). |
| Hibernated receiver | A pane with `hibernated: true` in `tern inspect` has no running omp. When a live feed serves its session (a second pane resumed it), the sender writes there and wakes nothing. Else it runs `tern wake <pane>` (for a pane of another window, with `--window`), then writes the message without `pid` to the inbox of the session that the file's header names. A failed `tern wake` sends nothing. `tern wake` only starts the wake: when the message is unread after 15 s, the sender looks at the pane again, waits at most Tern's 30 s wake limit, and then removes the message and fails if the pane is still hibernated, closed, or its omp ended. A report that fails this way leaves the request open. |
| Ended receiver | A pane with an `exited` status gets nothing. The error names `simul_spawn(resume=…)`. |
| Spawn | The `simul_spawn` tool writes the child's first prompt (`kind: "task"`, no `pid`) to `inbox/.spawn/<spawn id>.json` before it starts omp with no prompt. The child's main binding moves the file into its own inbox, first in line, when it binds; the reader then takes it like any message. The tool waits up to 15 s for the file to go: `details.delivered` says whether it went, and the text tells the agent to check the pane when it did not (a child that does not load Simul's extension never takes it). A file that no omp took goes after 24 hours. |
| Reader | The receiver's main binding, every 250 ms: the first message by name that is its own. A message whose `pid` is another live process that the session's feed names (two panes resumed the session) belongs to that omp and stays; any other `pid` (its own, missing, dead, or an omp that moved to another session) is its own. It removes the file, builds the prompt from the fields (below), and calls omp's `sendUserMessage(prompt, { deliverAs: "aside", attribution: "agent" })`. omp records another agent, not the user, as the author: the message stays out of prompt history and session titles. An idle omp starts a turn, also after you stopped it; only a message that the stopped turn had not read waits for the next turn (§4.3); a working omp adds the message to its running turn after the running tool calls, also after its last reply while the run lasts, without the steer that omp frames to the model as the user's priority interjection ("User interjection during work: priority; supersedes conflicting prior instructions"). An open `ask` form is a running tool: the message waits until the form closes. One message per tick. After a prompt to an idle omp, the next message waits until `agent_start`, so two prompts never race to start a turn; this state survives an extension reload. Only an omp of 19.1 or later announces `inbox: 2`: older omps ignore the two options. |
| Resume command | omp tells Tern the command that resumes its pane (OSC 7577), with the session in it only once the session's file is on disk, from its first answer on. It tells it again only when the name or the session changes, or a turn ends. A session named before that file would stay a bare `omp` for its first turn, and after a crash in that turn its pane would open a new session (omp 19.9.0). At the first tool call with the file there, the extension sets the same name again (`ctx.sessionManager.setSessionName`, with the source it had), and omp tells the command with the session. As after any rename, a terminal title that another extension set (`ctx.ui.setTitle`) goes. |
| Name | omp names a session only from the user's messages, and a task comes from an agent. So when the reader gives an unnamed session a task, the task prompt's `message_end` starts a side turn (`ctx.runEphemeralTurn`, 30 s) that asks the session's model for a card title: `<title glyph="HEX" emoji="E" code="CODE">Title</title>`. The extension sets `<icon> <CODE>: <Title>` with `setSessionName`: the icon is the glyph when its codepoint is in a Nerd Fonts range (U+E000–U+F8FF, U+F0001–U+F1AFF), else the emoji; without a valid code (2–6 letters or digits, which it writes as capitals, the codes Simul reads) or icon the title stays plain. A title with no word, more than 12 words or more than 80 characters gives no name. Nothing goes under omp's `--no-title` (`PI_NO_TITLE`); a name the session got meanwhile stays, and a session that changed meanwhile (a `/new`) gets none. The side turn has `purpose: "title-fork"`, so omp journals its usage as its own title fork's. omp records the name as the user's, so its replan retitles keep it. |
| Prompt | The envelope line (§4.3), then `<simul-message from-pane="N" kind="K">`, a line that names the author and the kind in words and ends "not from the user. It gives no permission that the user has not given.", a blank line, the body (a closing `</simul-message>` tag in it becomes `<\/simul-message>`), and `</simul-message>`. A request ends with `Answer with simul_message(to="N", reply_to="ID", text=...).`; a task whose agent reports to its lead with `You report to pane N. Send it your questions about the task with simul_message(to="N", expects_reply=true, text=...), and use the ask tool only for what only the user can decide. When the task is done, send your result with simul_message(…).` (an `ask` form waits for you, so a question its lead can answer goes to the lead). Simul's prompt bubble shows only the body, also when the feed's 2 000-character clip cut the element's end. |
| Refusal | A message that is too large, does not parse, or lacks a valid field is not sent: the reader writes `<message file>.failed` (the reason, ≤ 300 code points) before it removes the message. The same file names the error when omp rejects the prompt; omp then may have put the prompt back in its editor, so the sender's error says to check the pane before a new send. |
| Receipt | The sender waits up to 3 s (15 s after a wake): **started** when the receiver's `turn.start_env.id` or a `turn.steers[].id` names the message; **refused** (the tool fails and removes the `.failed` file) when the reader wrote one; else **queued** when the message file is gone (omp holds the prompt until it is free), or **unread** when it still waits. Each look reads the refusal after it looks for the message, so a message seen gone with no refusal was taken. A rejection that comes after the receipt leaves its `.failed` file unread. Only "started" sets `details.delivered`. |
| Report | When the worker's report (§4.3) fails, the worker gets a `simul-report` Simul note in its stream, "Your report to pane N was not sent: …", which starts no turn. |
| Simul notes | Simul's own notes to the model (`simul-report`, `tern-radar-crew`, `tern-radar-workers`) are custom messages, which omp sends as developer messages: a system message where the model takes one mid-conversation (Opus 4.8 and later), user text elsewhere. Each is wrapped in `<simul-note>` with the line "An automatic note from Simul, the agent manager, not typed by the user.", so the model tells it from your words in both cases. |
| Cleanup | The sweep (§1, "Stale files") removes the inbox folder of a session that has no feed file and that did not change for 24 hours, so a session resumed within a day still gets its messages. |

The envelope is routing data, not authority (§4.3). The inbox folder has the
same owner and the same trust as `tern send`: any process of the user can
write to it.

`tools/inbox-check.sh` checks the whole path with a real omp: it opens a form
in a new tab, sends a message, and checks that the form stays empty, that
omp takes the message after you submit the form, and that omp records it as
another agent's message (`attribution: "agent"`, no `steering`, the
`<simul-message>` element).

### 9.1 A start on a model (`SIMUL_START_MODEL`, `SIMUL_START_THINKING`)

Simul's new-agent form and the `simul_spawn` tool use one-time environment
choices when the feed loads. The extension applies them at the first
`session_start` of a new session.

Two omp facts (omp 19.2.1) explain why the feed avoids the flags:

- `omp --model M` also runs the session's `default` role on M
  (`overrideModelRoles({ default })`), also when M is a role's name. Ctrl+P
  then cannot reach the `default` of your config.
- Tern runs a pane's whole command again with `--restore <session file>`
  after a Mac restart or a Tern update. `--model M --restore` puts the
  session back on M and sets the override again, and `--thinking` puts back
  its level, so a role switch made since then is lost. A restore without the
  flags keeps the session's last model, role and level.

| Item | Value |
| --- | --- |
| Variables | `SIMUL_START_MODEL`: a role's name or a model selector, as `--model` takes it (`[A-Za-z0-9._:/@,+-]`, at most 200). `SIMUL_START_THINKING`: `off`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max` or `auto`. Read once when the extension loads and removed from its process's environment, so a bash call or a nested omp does not inherit them. Another value is ignored. |
| When | The main binding's first `session_start` applies the choice. omp waits for startup before taking a prompt. The first feed write and inbox delivery also wait for the choice. |
| Not when | The active branch has a `message`, a `simul-start` custom entry (the extension writes it after a start) or a `model_change` that names a role: a restore, a resume or a fork, also of a session that its start or a Ctrl+P before any prompt changed. The session keeps its own model and level. A `thinking_level_change` does not count: omp writes one at a new session's start when the `default` role or `defaultThinkingLevel` fixes a level. |
| Role | A name with a selector in omp's roles (`getModelRole`), also with a `:level` (`slow:low`, as `--model` takes it), runs that role: its selectors in order, the first that resolves and has a key (`pi.setModel`), then a `model_change` naming the role, with the model as omp's own entry for `setModel` names it (which records role `default`, and may add a thinking change after it; an `@upstream` pin stays). The level: the thinking variable, else the name's `:level`, else the selector's. The session's `default` stays your config's. |
| Model | Another value is a model selector and runs as omp's `temporary` pick, the word `/switch` records: Ctrl+P then moves through your roles. A `:level` suffix (a level's name or, as omp reads it, a unique prefix of two letters or more: `med`, `hi`) is a level unless the catalogue has an id that ends with it (`glm-4.7:max`), as omp resolves it. |
| Failure | No selector resolves or has a key: omp runs its default model, and a warning in the pane says so. |

When the version 1 sphere policy bridge provides `afterRoles`, the feed
gives it the model choice. If the policy still needs to rewrite roles, its
`session_start` handler runs and awaits the choice after the rewrite.
Otherwise the feed's handler runs and awaits it. Without `afterRoles`, the
feed chooses at once in its own handler. If the session closes or switches
before the choice runs, the feed cancels it.

When the choice runs, omp resolves the candidates against the current
settings, including nested aliases and built-in defaults. If the bridge
exists, the feed checks each resolved candidate in selector order. It
passes the literal `provider/id` to `modelAllowed`
and passes omp's routed name as a second argument only for a pinned model.
Neither argument includes a thinking level.
The feed skips denied candidates before calling
`pi.setModel`. If the policy denies all resolved candidates, the feed sets
no model and warns in the pane. The policy extension can correct the model
in `before_agent_start`. The policy's role rewrite writes no `model_change`,
so the freshness rule does not change.

The new-agent form falls back to `--model` and `--thinking` when it does not
find the feed link in the active agent folder or that folder's config
disables the feed. It checks `config.yml` first, then `config.yaml`.
The `simul_spawn` tool needs the extension in the child anyway: its first
prompt waits in the inbox.

### 9.2 A role or an effort from a card (lib/picks.luau)

`picks` in the feed says that this omp takes a role or an effort that you pick
on a card as a file, in one step. Without the field (an older extension, a
folder that could not be made, an omp on another host), or when `pane` is not the card's pane, Simul types omp's Ctrl+P and
Shift+Tab into the pane (lib/role_switch.luau). A key goes to whatever has the
focus there, records each role on the way, leaves the level of a role that it
passed, and cannot go while a question is open.

| Item | Value |
| --- | --- |
| Folder | `<feed folder>/picks/<pid>/` (mode 0700). The extension makes, removes and sweeps it as the folder of §4.17. It is no part of the inbox: a message there can wait for a turn. |
| File | `<epoch ms, 15 digits>-<count>-<id>.json`: `{ schema: 1, id: S, session: S, role?: S, effort?: S, from_model?: S, from_role?: S, at: T, until: T }`, with a `role` or an `effort`. An effort names the model that the card showed, and a role's own level the role too: on another one the extension refuses it. `until` is 10 s after `at`, before the card gives up (15 s). Tern writes the file in place, so the reader leaves one that does not parse for its next look, and removes it after 5 s. |
| Reader | The main binding, every 250 ms, also in a turn and with a question open: the oldest file first, one pick at a time, none before the start model is set or while omp changes the session (at most 10 s). A change of the session waits 5 s for a pick under way, and is then cancelled with a warning in the pane, unless the pick began over 30 s ago. (One gap: omp has no event for a change that was cancelled, so 10 s after its start picks go on. If another extension holds it open for longer, a role whose key lookup outlasts the change can reach the next session.) It removes the file before it acts, so no pick runs twice. One past its `until` is dropped with no result. |
| Role | The role's selectors in order, by the sphere policy and the keys as at a start (§9.1), then the role's `model_change` and the selector's level. A role with no level keeps the session's. In a turn, omp's next request goes to the new model. |
| Effort | `auto`, `off`, `minimal`, `low`, `medium`, `high`, `xhigh` or `max`. omp runs another level without a word when the model lacks the one asked for. The extension reads what omp recorded, puts the level before it back, and refuses. |
| Result | `picks` in the feed: the last 4 as `{ id: S, at: T, error?: S }`, oldest first. `error` (at most 200 code points) says why the session is not on the pick. Without it, `model`, `model_role` and `effort_configured` say what the pick left the session on; the feed's own fields can show a later change of yours. `[]` before the first. They outlast a reload of the extension. |

## 10. The feed of an omp on another host

A window can show panes of another host. Their feeds are on that host, and
only a window half can call another host's host half (`cx.hosts:send`). So
each window relays:

```text
window -> its own host half   remote_sync       its panes there, and the host's last answer
       <-                     { sessions, read?, pull? }   the next request
window -> the other host      remote_feed       that request
       <-                     { v, now, sessions }
```

The cursors live in this machine's host half: a reload of it asks for every
feed again. The window never decodes a feed on the way. It asks each second
while an agent there works or waits, else every 3 seconds. A pane number that
two hosts list names no remote agent. One window fetches each `read`.

| Message | Request | Answer |
| --- | --- | --- |
| `remote_feed` | `v`, `sessions`: session ID to the cursor held, or `""`. At most 64. | `v`, `now` (the host's `os.time()`), and per session: `gone`, `later` (no room in this answer), or `cursor`, `live` (the pid check of §3) and, when the cursor moved, `feed` (the file as one string) and `ask` (§4.10). |
| `remote_read` | `v`, `session`, `offset`, `id`: where the last read stopped. | `v`, `status`, `timed_out`, `stdout`: the reader's output for the transcript that the feed names (lib/transcript_reader.luau). |

A cursor is `pid:bound_at:seq`. `seq` counts a heartbeat, so a quiet agent
stays fresh. A request with another `v` gets `{ v, error = "version" }`.

The window rotates requests when the session or byte limit defers a feed.
The optional `service` string changes each time the service starts.
Its `m<seconds>.<suffix>` form gives the start time on the host's monotonic
clock, with nine fractional digits. The receiver compares these times only
within the 15-second relay deadline because a reboot resets the clock.
Older services can send an opaque ID instead.
The optional `snapshot` number orders replies from that instance, including
`gone` replies. It counts from the start of the read, before the pid check.
Older services can omit either field. Their `now` is in whole seconds.

**The conversation.** A `remote_feed` answer with `history` comes from a host
that also sends the turns of an open card (omp/history.ts, which runs there),
in the index schema of that number. With another one the card shows its newest
turn alone, as without `history`. The card is the host half's, so its requests wait there
(lib/remote_history.luau) until a window takes one:

```text
window -> its own host half   remote_pull       the last answer, if any: token, answer
       <-                     { request? }      the next one
window -> the other host      remote_history    that request
       <-                     { v, status, error?, files }
```

| Message | Request | Answer |
| --- | --- | --- |
| `remote_history` | `v`, `session`, `files`: file name to the first byte that is missing (`index.json`, `p-<page id>.json`, `u-<unit id>.json`). `run`: bring the files up to date first. `unit`: write that unit's file, too. | `status` (0: read), `error`, and per file `from`, `size` and `text`, or `gone`. A partial file can include `revision`, the SHA-256 of the whole file. The reader starts again at byte zero if the size or revision changes. A file that is not named had no room: at most 512 KB in one answer. |

A window looks for requests when a round's reply says `pull`, and at once when
a card opens.
A card asks for the pages it draws and up to 128 KB on each side of them.

**The other host** reads only the files of a session it is asked for by ID:
the feed, the form, the transcript and the conversation's files, and the
transcript only when the feed's `session_file` ends in that ID. It writes only
the conversation's files, in `history/<session>/` beside the feed, and the
messages of §10.1.

**Spheres.** Which spheres a folder is in, only its own host can say: the
spheres file, the links and the Git remotes are there. A window asks about the
folders of the agents it shows on that host, whatever program they run
(lib/remote_spheres.luau), every 15 seconds and at once for a new folder.

| Message | Request | Answer |
| --- | --- | --- |
| `remote_spheres` | `v`, `folders`: absolute paths, at most 256. | `v`, `spheres`: for each folder in that order its spheres, the display sphere first, or an empty list. `pending`: a link there is not read yet, so a later answer can name more. |

The window matches a name with the sphere of that name in this machine's
spheres file. Without one, the agent counts as in no sphere.

**This machine** trusts nothing it gets. Of a conversation it takes only the
fields that `TURN` and `UNIT` in lib/remote_history.luau name, of a feed only
those that `KEEP` in lib/remote_feed.luau names: a new field needs an entry
there. It refuses a feed nested over 16 levels. The feed passes the same validation
as a local one. Its paths get the prefix `remote:`, so none opens a file here.
Its pane numbers mean other panes here, so `pane`, `lineage`, the envelopes,
`hands` and `steers` go; an envelope's sender keeps its name as
`prompt_from`. `compaction` and `restore` go too: they run this machine's omp.

**Clocks.** `updated_at`, `state_since`, `tree.at` and the times of `sends`,
`compactions` and `side_runs` move by the difference of the two clocks. The
turn's times stay the host's in the host half, as in its transcript; the
window moves them (`TurnFacts.remote`). A difference over 30
seconds is refused.

### 10.1 Messages between two hosts

With the `remote_messages` setting on, a window also carries `simul_message`
(§9) between this machine and each host whose omps it shows. Both host halves
run the same code (lib/remote_mail.luau); neither opens a connection. Each
asks its own setting before it takes or gives anything; the package for a
remote host has none and says yes. A `remote_feed` answer with `mail` comes
from a host that takes such messages in that version.

```text
window -> its own host half   remote_mail       the agents there; what the other host answered last
       <-                     { id, fresh, done, deliver }   what became of its messages; the ones that wait here
window -> the other host      remote_mail       the agents here; that answer
       <-                     the same
```

A window looks every 2 seconds. It goes on at once, at most 8 times, while a
message was decided or goes for the first time (`fresh`). One exchange takes 4 messages each way. `id` is
this machine's own name on the other host (`remote/id`): two computers can
have one host name.

A pane number names nothing on another host: two Terns give out the same ones,
and a window numbers another host's panes itself. So messages name omp
sessions, and each host gives every agent of another host a number of its own,
made from that host and the session (`Mail.address`, from 2^52 + 2^51 up). Its
omps use it as a pane id: `to`, `from_pane`, `hands`.

| Item | Value |
| --- | --- |
| Folder | `<feed folder>/remote/`: `id`, `peers/`, `outbox/<host>/`, `seen/<host>/` and `wake/`. More than one host half can run, and stop at any step, so all state is in files whose creation or rename has one winner. |
| Agents | `peers/<host>~<window>.json`: `{ at, host, agents: [{ pane, session, title, state, cwd }] }` that this window shows there, written on a change and every 20 s. The tool puts the files together, and sends only while an `at` is under 60 s old: else no window carries messages. |
| Message | `outbox/<host>/<name>.json`, named as in §9: `{ id, from_session, from_title, to_session, kind, expects_reply, reply_to?, body }`. `kind` is `request`, `reply` or `message`; a task or a report goes to no other host. `body` is at most 256 KiB. |
| Receipt | The host half renames `<name>.json` to `<name>.json.sent`, then sends it. When the other host says what became of it, it links `<name>.json.done` (`{ ok, reason? }`; the first answer stands) and removes `.sent`. The tool waits 20 s for `.done`, then removes `<name>.json`: when it could, the message never went, and the tool fails; else it says that no word came back. The tool removes `.sent` before `.done`, so nothing goes again after an answer. A message with no word for 10 minutes is dropped; one for a host that no window shows any more, after a day. |
| Once | A lost answer makes a side send again, so the receiving host decides each message once. `seen/<host>/<session>~<id>/` appears whole, with the message as `msg`; the rename of `msg` into the inbox delivers it, and the rename to `no` (or a folder with `no`, why) refuses it. Each later copy gets that answer, also once the receiver has ended or started again. It keeps this for a day, and refuses a message written over 20 minutes ago. |
| Delivery | Into the inbox of §9 with `from_host`, only for a session whose live feed has `inbox: 2`. For one with no live omp it looks for a hibernated pane of that session in `tern inspect`, window by window, and runs `tern wake`; the message waits on the sending host until the omp's feed is live, at most 45 s (`wake/<session>`). For 45 s more, each message for that omp is refused. "Delivered" means it is in the inbox: the tool does not learn when the turn takes it. |

The prompt names the sender as `agent N on the host H`. The envelope is as in
§4.3. A remote agent joins no crew: the sender's card does not wait for the
answer, and an agent that answers another host's request goes to Idle, as after
an answer to a local one.

What this lets a host do is start a turn here with a prompt that omp records as
another agent's. The fields of a message are taken one by one (`Mail.message`).
The receiver's side names the host; which agent there wrote, and its title, is
what that host says.
