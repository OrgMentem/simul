# Replying

An agent that is idle or working takes a reply from its card;
one in `waiting_input` answers through its dialog, and an exited or parked
one takes none. Press `⇥` (or click the editor) to type;
Return follows the **Return key** setting; `⌘⏎` and the **send** button always send. The quick reply
buttons send their own prompt at once: by default **yes** (`yes`),
**continue** (`.`, which omp reads as "go on") and **explain** (`/btw give a
concise plain language explanation`, a side question). `⌃1` to `⌃4` press
them from the keys, also while you type, and a typed draft stays in the
editor. Each button's text and prompt are set in the settings sheet. There
is one draft per agent, kept while you move between agents; an agent with a
draft shows a draft mark. On the phone the editor shows too (see
[Phone](phone.md)). The **×** at the end of the field empties it.

## omp's guess

(0.34.0; the user: "I want that string pre-filled in the reply
box (ready to send without a tab, but styled differently, and an x icon
in the response field to immediately clear it)"): with omp's
`composer.predictions` on, omp offers its guess at your next message in
its composer after a turn. The window reads it from the composer with the
context meter (every 3 s), while the agent is idle and omp's field is
empty, and it fills the card's empty field: in italics, muted, in a
dashed field (0.37.2: no line under it says so). `⌘⏎` or **send**
sends it as it is. It is text in the field like any other: type to edit
it or add to it (0.34.1; the user: "the user may want to edit or append the
guess and send it"), and the edit makes it your own text, in the normal
style. The **×** empties the field, and so does any key that empties it
(`⌘⌫`, `⌥⌫`, the last `⌫`; 0.126.1; the user: "if i backspace the last
character, it reappears"): the same guess does not come back as text (a
new one does). The empty field shows it as its placeholder instead, as
omp's composer shows its ghost text, and `⇥` puts it back in the field as
the guess. Your own text passes the guess over the same way: emptied, the
field offers it, it does not fill. The guess follows omp while you leave
it alone and goes when the agent works again. A guess longer than 600
characters is left out, never cut.
## A working agent

(0.34.0; the user: "I want to be able to respond to working
agents, and after send present an option with omp's different injection
methods"): its open card has the field too, and no quick replies (they
answer a finished turn). Its send asks **How should omp take it?**:

| Choice | Keys | What omp does |
| --- | --- | --- |
| **steer** | `⌃1`, or `⌘⏎` again | omp's own `⏎` while it works: the text joins its Steering queue and goes in at the next step, after the running tool (`interruptMode: wait`; with `immediate`, omp sends a running command to the background and takes it at once) |
| **After the turn** | `⌃2` | omp's follow-up (`⌃Q`): the text waits under After yield and goes in when the turn ends |
| **Interrupt and send** | `⌃3` | stops the turn as omp's own interrupt does (the running tool is aborted), then sends the text as the next prompt once the agent is idle; the send glyph turns into a breathing `stop` (title `Stopping its turn, then sending`) and then the send glyph, and the × cancels. A turn still running 30 s after the interrupt keeps the text unsent, with `The turn did not stop` |
| back | `esc` | the send button again; the text stays |

Steer and follow-up go through omp's composer as one call: the text goes
into omp's field, omp's own submit or `⌃Q` takes it, and whatever you had
typed in omp's field goes back there, as words only: with an attachment
there (an image, a video, a folded paste), which omp would drop, the send
does not go and says `An attachment waits in omp's field: send or clear it
in the pane first` (0.135.13). They never use `cx.agents:ask`: on
Tern 0.9.10 an `ask` to a working omp is delivered, but Tern then holds a
pending prompt for the pane that refuses every later `ask` and keeps it
listed as working (probed 2026-11-04). The receipt waits while the agent
works (a follow-up shows only after the turn), so `delivery not
confirmed` comes 60 s after the agent stopped working without the text.
An agent that stopped working before the window got to the send takes a
plain prompt. A plain prompt goes through `ask`, which empties omp's own
field first and keeps its text only in omp's recall; so with text typed in
omp's field the prompt goes through the composer instead, and that text
goes back there (0.135.11). Text with an attachment there (an image, a
video, a folded paste) still goes the `ask` way: the composer would put the
words back without it, and omp's recall keeps all of it.

### The queue

(0.42.0; the user: "queued messages should be pinned at the
top of the composer, but leave the composer empty so the user can add new
items to the queue, or edit/recall older ones"): once omp holds a steer or
follow-up, it leaves the field for a row over it, in omp's own order
(steers, then follow-ups, each oldest first), with how omp takes it as an
accent chip (`Next step`, `End of turn`; 0.43.1), and the field empties and
keeps the keys for the next one. A row goes when the transcript shows its
text. One row has a pencil: the one omp's own Edit on its queue
(`queue.edit`, its `⌥↑`) gives back, which is its last steer, else its
last follow-up. The text comes back into the field, before anything typed
there, and omp's composer keeps what was typed in it (0.43.1; 0.42.0
refused then). The other rows come back in turn. The pencil refuses when
omp's next message to give back is another one; that row then says
`Not taken back: …` in place of its chip (0.175.0; a row no longer on
screen leaves it to the notice). A row that did not go through says why,
with a pencil (the text back in the field) and a ×. omp's own esc (and its
`⌥↑`) gives its queued messages back to its composer; a row whose text is
then in omp's field and not in its queue says `Not sent: omp put it back in
its composer` (0.135.11).

### Where a send's outcome shows

Every line about a send sits above the field, never under it (0.175.0):
the held and failed rows of the queue first, then the field's own line (a
state, a failure with its x-circle, or the resend warning), then a gate's
line nearest the field. A send that failed before omp held it and one that
failed after now say so in the same place. The reply sits at the card's
foot, so a line that comes or goes there leaves the field where it was. Under
the field there is only **How should omp take it?** while you pick. A
dialog's own text field and the new-agent form follow the same rule.

### Slash commands

(0.42.0, 0.45.1, 0.88.0): a text that starts with
`/name` (`/btw …`, `/handoff`) runs in omp the moment its composer submits
it, beside a running turn, and never shows as a message (the user: "the
steering message remains in the compose, even though /btw has popped in
the agent pane"). So it skips **How should omp take it?** (the user: "sending
a /btw message is async so the queueing options shouldn't apply") and goes
through omp's composer for an idle agent too (never as a prompt).

On an omp card, `?question` asks the same side question as `/btw question`.
The card waits for omp to show the question before it clears the draft.
If omp refuses the question, the draft stays. A bare `?`, a selected reply
option, and a message for another agent keep their literal text.

*What it did* (0.88.0; the user: "if i use /handoff the card shows a message
about something in the agents pane"). The card says what omp showed, in
omp's own words, above the field (`lib/commands.luau`). Right before the
send the window notes the newest node of omp's transcript in the pane's
surface (`cx.session:surface`); then, about once a second, it reads the
nodes omp added after it, omp's dock and what opened over its composer:

| omp shows | The card says |
| --- | --- |
| a warning or an error notice | omp's words in red; the text stays in the field |
| a compaction (`/handoff`, `/compact`) | `context handed off · 66K → 10K tokens` |
| a status toast | its first sentence (`/switch`: `Session-only model: openai-codex/gpt-6.1-terra.`) |
| a picker or a screen over its composer | `omp opened Models in its pane` (bare `/model`) |
| the text as your message (omp has no such command) | `omp has no /name command: it sent the text to the model` |
| a handoff starts | `Compacting context in the background…`; the card keeps waiting for completion |
| nothing, 3 s after an ordinary command, with the agent at its prompt | `ran in omp` |

Simul waits up to five minutes for a context command and 30 seconds for
other commands. It reports a handoff as unconfirmed if omp shows no result.
The card uses omp's handoff progress and completion notices. An old divider,
another handoff's completion, or the end of the current turn does not confirm
this handoff. A side question (`/btw` or `?question`) keeps its own box below.

*Held and refused.* `/handoff` and `/compact handoff` prepare a summary in
the background, in the same session. The current response continues. For other
compaction modes the card keeps the text with a clock and `After this turn`;
its × cancels the held command. `/model NAME` never goes: omp's `/model`
takes no name, and omp sent `/model haiku` to the model as a message; the
notice names `/switch NAME`, which sets this session's model.

*From the menu* (0.88.0): an omp card's menu (right-click, or touch and
hold), for an agent at its prompt or working, has **Hand off context**
(`/handoff`), **Compact context** (`/compact`) and, in a group of
their own, **Switch to MODEL (ROLE)** for omp's default, smol and slow roles
(`/switch MODEL`; read from omp's config at most every 30 s).
A closed card marks context at 85 % or more with a red percentage;
open the card to hand off through its menu or quick action.
Each command goes as typed in the card's field (an empty one), with what it
did under the field, or, beside text you typed, on its own.

Probed in a Tern 0.9.14 sandbox with a real omp 18.18.8 (2026-11-11):
omp draws a notice as a top-level `row` with role `omp.notice.warning` or
`omp.notice.error`, a status as a `toast` (`omp.toast.status`), a
compaction as a `section` (`omp.compaction`, its head `Handed-off · 66K →
10K tokens`), the handoff's loader as `omp.loader` in the dock, and after
a compaction it draws the transcript again with new ids, so the noted node
is gone: the newest eight nodes are read then. Tern now gives the `layer`
region too: bare `/model` opens omp's role picker (a `picker` node) there,
in the pane only; the card names it and does not answer it (omp 18.16 and
Tern 0.9.11, 2026-11-04, gave no dialog). Simul reads no command list:
omp's extension API (`getCommands`) leaves out omp's built-in commands,
and its RPC list (`get_available_commands`) leaves out the TUI's own
(`/btw`, `/new`), so neither tells whether omp knows a command; the card
says what omp did instead.

### Side questions on the card

(0.46.0; the user: "I'd like to show the btw
answer on the card (dismissible)"): omp keeps each `/btw` question and its
answer in the session's BTW history, a file per question beside the
session file (`<session>/btw-history/entry-<id>.json`). The roster reads
the open card's agent's history every second (a finished answer again
every 5 s, for a follow-up asked in omp's sheet)
and shows the newest question over the reply field: a `btw` tag, the
question, omp's answer as Markdown, growing while omp writes it
(Tern's spinner, no word; `cancelled`, `stopped` and `failed` keep theirs, `failed` with a x-circle that shakes once; `No answer` when omp finished the turn with no text), and a × that closes it for good (kept in the block's
save). A question asked in the pane shows too, and a follow-up (omp 18.19's
`followUps`) shows as its topic's latest turn; one unchanged for an hour
goes. On the phone the answer takes the height it needs and the message gives
way to a few lines (0.46.2), each scrolling on its own under a finger;
on the Mac the answer scrolls past 260 px. On the phone this holds on a
card with an ask button too (0.185.1); while its bubble opens or closes,
the line and the answer move to their new places at once instead of
riding up with it. A phone on its side leaves the answer almost no room
beside the message, the quick row and the field (0.185.1, not fixed).
omp's own BTW panel still opens in the pane. An open dialog does not block the roster: a steer sent while
`/model`'s picker was open joined omp's queue. A word omp does not know as
a command is sent like any text by omp itself.
Under Tern, omp 18.19 draws that panel as a modal sheet ("BTW history"),
and while it is open Tern holds a message to an idle agent and omp takes
no follow-up (⌃Q); the composer's own send still goes through. So every
send from the card first presses the sheet's Close, in the same call
(0.100.3; user, 2026-11-12: "if I check the actual pane the BTW window
is still open and blocking the message"). Close leaves a running answer
running, and the answer stays on the card. Probed in a Tern 0.9.18
sandbox with a real haiku omp: with the sheet open a message to the idle
agent stayed held until the sheet closed, and a follow-up stayed in the
field; with Close first both went, and a reply from the card reached the
agent with its `/btw` answer still on the card.

### What a reply asks, marked on it

(0.90.0; user, 2026-11-11: "draw
the questions onto the actual model response … a little affordance
indicator is placed on highlighted text in the model response. The user
can tap it and that opens a little pop-out to answer"; "build it. gated
in settings, default on (if classifier is on)"): the classifier copies
out each request of a finished turn with the agent's exact words, what
you must do in plain words, whether the agent can go on without it and
whether only you can do it. The open card marks each request where its
reply says it, in its group's palette tone, as the header's pill
(0.186.0): an **ask** (a decision, a question, a sign-in) is a
highlight, with a number when the turn asks two or more things; a
**step** (a check, a command, a change, something to use or send) is a
quiet underline with no number; a **wait** has no mark. A tap on a mark
opens a small card over the card's quick replies and field
(Tern's `overlay` hung from the context line, so it stays put while the
reply scrolls; the open mark is highlighted) with that request's
answers, by what answers it (0.128.0): a yes-or-no decision takes yes,
no or write; a pick between options the agent names takes each option
(one line, cut with …; the title holds every word), a star on the one
the agent recommends, then your call and advise me when it recommends
none, and write; "which of these" takes toggles and write; an open
decision write, your call or later; a question answer or later (and
your call, when the agent could find out itself); a sign-in done or
later. A step takes **Problem…** (which writes `problem: ` and gives the
field the keys) and **You do it**, when the agent could do it itself
(0.186.0: "looks good", "done" and "later" told the agent nothing it
could use). ← n of N → steps through the asks; a step's small card has
none. × or ⎋ closes it. A pick never sends: it
writes one line into the card's reply field, and the field goes when
you send it, so you read and can change every word first:

```
Restart the mail daemon on the Mac: problem: it asks for a password
1. Give the account name for the rules: user@example.com
2. “Should the new rules replace the old ones or sit beside them?”: yes
```

A yes-or-no decision quotes the agent's question, so a yes answers it;
the rest use the classifier's words, which an option answers
(`1. Choose which option to build: 2. Keep the toasts`); the options of
"which of these" go on one line (`smol, vision`). An ask's line has its
mark's number when the turn asks two or more things; a step's line has
none. Write and answer put the caret at the end of the line
and the field takes the keys (on the phone they are field taps, so the
keyboard comes up), and a line with no words yet does not count as an
answer. The field is the answers' only copy: the
card reads them back from its lines, so an edit there is an edit of
the answer, a reload loses nothing, and lines of your own stay after
the answers. After an answer the small card goes on to the next ask
with no answer; after a step's, it closes. An answered mark turns green
and its badge says the answer (`✓ yes`). The requests leave the top of
the open card (the need sentence and its list). With one ask, the
quick-reply bar answers it, whatever steps stand beside it: yes and no,
its options, **Pick some…**, **done** for a sign-in (it sends "Done, I
signed in." at once), or, for an open question, the field, whose
placeholder then says what it asks. With two or more asks, a round
button in the asks' tone over the right end of the quick-reply bar, its
face the count of asks not answered yet (a check once all are), opens
and folds the tray on every screen (0.139.0); the quick replies scroll
under it and fade out before it. Steps never count, and a step never
takes the bar: a turn with steps and no ask shows **keep going**. The
tray is a speech bubble whose tail points
at the button: it grows out of the button and the context line rides up
with it, and the card's text does not move. It holds any ask whose
words the reply does not have word for word (a quote over a line break
or with Markdown inside it, or in a code block), each with its answers,
the first one's group on the bubble's top edge (with its number when it
lists several), then next › (the first marked ask with no answer)
and your call on all at its foot. A tap on a mark opens that mark's own
pop-out and leaves the tray folded. A
block that holds a mark draws as Tern's Markdown draws it, the mark on
its words: bold, italic, strike, code and link text (also where a mark
cuts through them), nested list items with their depth, task boxes and
block quotes (0.138.0); the rest of the reply stays Markdown. A table that holds a
mark keeps its rows, columns and alignment, as Tern draws a table, with
the mark in its cell (0.136.0); a quote across two cells is not marked.
An option the classifier copies with Markdown marks
(`**A. Plain files**`) shows and sends as its words. While a reply has
marks, its text box takes no tap of its own (the marks take them), so
a double tap on that text does not jump. The setting **mark what a
reply asks** turns it off; it needs the classifier, and a turn the
phrase rules read (the classifier off or failed) has no marks, since
their question may be the wrong one. With no ask, two or more, or one
that a plain yes or no does not answer (the classifier's `answer` is
`choice`, `several` or `open`, or a sign-in), the quick actions that
show only when it asks leave the row; a single pick between options
shows **you decide**
and **advise me** in their place (0.96.0). Since 0.128.0 a single pick
with options puts the options first on the row, each sending its own
words at once (user, 2026-11-15: "keep send at once"); a phone shows
only the agent's label of each (`★ 1`, `2`, `3`) when every option has
one, since the reply's list says what each is, and a wider screen its
words too. When the agent recommends one, **you decide** and **advise
me** leave the row (the starred option says the same, by name) and
`⌃1`–`⌃4` go to the buttons left. A single "which of these" gets
**Pick some…**, which opens its toggles. A tap on an option drawn for
another pick (the card now asks another question, or offers other
options) sends nothing.
Checked in a fixture sandbox with the classifier's answers for four
requests (palette scenario's MAILROOM): Mac dark and light, and the
phone client (a touch on answer raised the keyboard and the typed text
landed on its line); not on the iPhone. [Mac](../assets/screenshots/ask-marks.png),
[phone](../assets/screenshots/ask-marks-phone.png). The answers by shape: fixture
scenario `askshape` (eight real requests), phone, phone with the
keyboard up, on its side and Mac, dark and light; not on the iPhone.
[Mac](../assets/screenshots/ask-options.png), [phone](../assets/screenshots/ask-options-phone.png).
The ask bubble (0.139.0): checked in a fixture sandbox (`askshape`, the
CARD, SPLIT and MIXED cards) on the phone client at 402 × 874, with and
without a btw answer, and on the Mac at 1280 × 860; not on the iPhone.
[Mac](../assets/screenshots/ask-bubble.png).

Why the card reads the request's group and not `required` (0.186.0;
user, 2026-11-19, design D of the ask-shape prototype): on 200 of his
turns, two runs of the same model put a request in the same group (ask,
step, wait) 97 to 98 % of the time, but agreed on `required` only at a
kappa of 0.50 to 0.62, and he answered required asks (55 %) little more
often than optional ones (43 %). A card that counts every ask and gives
no step the bar was the same card in three runs for 72 % of the turns,
against 51 % for the 0.185 card, and its bar held his actual reply as
one tap in 18 % of the turns, against 6 %
(`dev/research/card-bench/README.md`). What was not proven: the bench
judged his replies with two models, not his own labels; in 6 % of the
turns he answered something no request covered (mostly a yes to an
offer), and such a turn still shows **keep going**. Checked in a fixture
sandbox (`askshape`, the seven card-bench cards SIMUL to GH) at
1280 × 860 dark and light, 760 × 900 and the phone client at 390 × 844;
not on the iPhone. [One ask beside two steps](../assets/screenshots/ask-steps.png).

## Receipt states

Before each send the window checks the agent's identity (see
[How it works](../contributing/how-it-works.md)). The receipt states:

| State | Means |
| --- | --- |
| `sending` | the window took the send |
| `queued` | `ask` took the text |
| `confirming` | the window waits for the text to show in the transcript |
| `sent` | the transcript shows the text (an agent that is not omp, such as Claude Code: Tern took it); a sent typed text leaves the editor, and a quick reply leaves it as it was |
| `Not sent: the agent changed` | the identity check failed; nothing was sent |
| `Not sent: omp put it back in its composer` | omp gave a queued or held text back to its own field (its esc, or `⌥↑`): it is not sent |
| `not delivered: …` | Tern reported a `delivery_error`, or omp refused the prompt with an error (`Not delivered: No API key found for groq.`) |
| `Delivery not confirmed` | no match after 60 s while omp's dock shows no work; the draft stays and the roster offers no retry |

A plain send shows these states on the field's send glyph, not as a line
(0.46.1; the user: "I'd rather see a quick sending animation or something
other than 'sent' text"): while `sending` or `confirming` the dimmed send
glyph breathes, and at `sent` it rises and fades once as the field empties.
A send that says more keeps its line: omp's mode for a working agent, a
slash command's `ran in omp`, a closed card (it has no send glyph) and the
failures in the last three rows. Reduced motion keeps the send glyph
dimmed, then hides it. A quick
reply shows the same on its chip (0.47.0): it breathes on its way and
flashes once sent; sent with ⌃1–⌃4 from a field that has the keys (its
chips are hidden) it keeps its line.

The roster never sends a reply to an agent in `waiting_input`: its dialog
card answers the dialog instead (see **Answering a dialog**), and a dialog
the roster cannot read in the pane says `Answer in its pane`. Typing the
text of your last send shows `You sent this text before`; sending it then
says `Same as the last send: send again to confirm` in its place, and the
next send goes. After `Delivery not confirmed`, a send says `May have
arrived: send again to confirm` first. A quick reply may repeat
(**continue** again after the next turn).

omp runs a text that starts with `!` as a shell command and one that starts
with `$ ` as Python, in the agent's pane (not a pasted shell prompt such as
`$ git status`, which omp sends as a message). The first send of such a text
says `This runs as a shell command: send again to run it` (or `omp runs
this as Python: send again to run it`; a quick action names its text:
`“!npm test” runs as a shell command: send it again to run it`); the second
runs it, and the card says `ran in omp` once omp shows the run, or omp's
refusal while another one runs. These gate lines sit above the field of the
card on screen, and an edit of the text drops them (0.175.0); a send from a
card that is not on screen says them in the dock's notice instead.

omp takes a lone `c` or `.` as its continue shortcut: it goes on with the
turn under a hidden directive of its own and shows no message of yours. Such
a reply goes through omp's composer like a command, and the card says `omp
continues` once omp works on the turn again (0.135.15). Picked to go after
the turn, it waits in omp's queue as before (at omp's submit the shortcut
would stop the running turn). Another agent (Claude Code) gets it through
`ask` as a plain text.
