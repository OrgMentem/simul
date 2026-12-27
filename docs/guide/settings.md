# Settings

Simul shares your settings across windows. **Alerts** controls notifications
and updates; **Replies** controls sending and the choices on a card.
**Display** changes what you see, and **Projects** controls project
discovery, grouping and where new projects go.

On the Mac, Linux and Windows, press `,` in Simul or use **Simul settings**
in [Tern's palette](../reference/palette.md). Wide panes also have a
sliders icon. See [Settings on the phone](phone.md#settings-that-matter-on-the-phone)
for access there.

![Alerts settings](../assets/screenshots/settings-alerts-wide-light.png#only-light)
![Alerts settings](../assets/screenshots/settings-alerts-wide-dark.png#only-dark)

## Alerts

| Setting | Default | What it does |
| --- | --- | --- |
| Arrival sound | Off | Plays when an agent starts waiting for input, asks you to act while it works, or when its turn finishes or fails. |
| Arrival banner | Everywhere | Shows the name of an agent that enters **Needs you**. **Everywhere** also shows it when **Needs you** is out of sight. **Needs you** shows it only in that lane. If you choose **Off**, Simul still highlights the card's arrival and pulses its rail pip. |
| Snooze alert | 5m | Sets how long before the cache goes cold a snoozed card wakes by default. Choose **2m**, **5m**, **10m** or **15m**. You can change the alert per card. Simul can adjust the wake time before idle compaction or when little cache time remains. See [Snooze before compaction](../decides/prompt-cache.md#snooze-before-compaction). |
| Dismissed cards | Stay idle | At the snooze alert, **Stay idle** leaves the card in **Idle** and turns its rail pip and the Idle count red. **Return** moves the card back to **Needs you**, once. A card that you dismiss after its snooze alert stays in **Idle**, also after it came back. |
| Check for updates | On | Asks GitHub once a day for the newest Simul version. See [Update or remove Simul](../install.md#update-or-remove-simul) and [Privacy and data](../reference/privacy.md#update-check). |
| Install updates automatically | Off | Installs newer minor and patch versions when **Check for updates** is on. |

Under these rows, a line says when omp agents run without Simul's extension.
Their cards show no live to-dos, cache or suggested replies. **Review** lists
them and restarts the idle ones. They load the extension if their omp profile
has it. A restart stops background jobs and subagents, and Simul cannot check
for them without the extension. If a profile lacks the extension or Simul
cannot check it, **Install guide** opens [Add the omp feed](../install.md#add-the-omp-feed).
Simul can show both buttons when agents use different profiles.

Automatic installation requires both versions to have three numeric parts.
The major numbers must match, and the version must be newer.
A version that you skipped does not install. A copy installed from a Git
address, pinned to a version or missing its release clone never updates
automatically. For example, `1.2.3` to `1.2.4` and `1.2.3` to `1.3.0` qualify. `1.2.3` to
`2.0.0` needs **Update**.

An open sheet, an edit on a project page or a typed reply draft in any Simul
window delays installation. So do answers on a card's form that are not sent,
and an open draft, picks or sheet in Edit spheres. A new-agent prompt counts
as an open sheet. A send or another action on its way delays it too.
Simul checks activity about once a second. It reports a change on the next
check or renews an unchanged report once it is 5 seconds old. A busy
report counts for up to 15 seconds after its last renewal.
If an automatic install fails, Simul does not retry that version on its own.
After a day it clears the failure and checks for a newer one.

**Arrival sound** plays Glass on the Mac and the freedesktop `message`
sound on Linux. On Linux, Simul uses `paplay` only if it cannot find
`pw-play`. Other systems make no sound. Simul stays silent for the focused
pane, for panes Tern already announced and, when following Focus, for panes
outside that Focus. It usually plays one sound in one window, even if
several agents start waiting at once.

### Where the arrival banner shows

With **Everywhere**, the banner shows in these places:

- In **Needs you**, on the card under the open one, as before.
- In a wide window with the cursor in another lane, in the **Needs you**
  column.
- Where **Needs you** is out of sight, over the bottom row: in **Arena**,
  **Kit**, on a project page, and in another lane on the phone or in a
  narrow pane. Its point shows the control that opens **Needs you**. A tap
  on the banner opens the card there.

The banner never covers a reply field, **Find**, a sheet or an edit on a
project page. It waits until you close them, for up to 20 seconds. The
oldest banner shows first, and `+N` counts the others. In **Needs you**, two
can show at once: on the left for a card above the open one, on the right for
a card below it.

### Tern

The **Tern** group controls how Tern's announcements show beside Simul.
Simul never changes Tern's settings.

| Setting | Default | What it does |
| --- | --- | --- |
| Agent banners | Hide | **Hide** suppresses Tern's banners for finished, failed or waiting agents, and Tern's needs-you cards for agents that wait on you. **Show** allows them. |
| Keep Needs you awake | On | Stops Tern from hibernating an agent while its card is in **Needs you**. See [Hibernation](#hibernation). |

While Tern's **Bring to the middle** is on, a row says so: Tern moves an
agent that starts to wait over Simul and gives it the keys, so Simul is not
the focused pane and Tern's cards show again. **Open Tern Settings** opens
Tern's Settings; change it under Agents › Notifications. The row goes away
when you turn it off.

Tern's **Needs attention** notification does not affect Simul: Tern posts
it only while Tern is not the front app.

**Agent banners** controls announcements while Simul is the focused pane of the visible tab. Tern still shows bells, failed shell commands and the needs-you cards of plugins.
A hidden needs-you card shows again when you leave Simul, until you answer it.
Simul reads **Bring to the middle** from a Mac window. On the phone alone
the row does not show.

### Hibernation

When **Settings › Agents › Hibernate idle panes** is on in Tern, Tern stops
the program of an idle pane to free memory. An agent that finished its turn
counts as idle, also while its card waits in **Needs you**.

You can use the card as usual. A reply, a slash command, a quick action, **Edit
& resend** and the rewind wake the agent first. The card shows **Waking the
agent** while omp starts. When the agent does not wake, your text stays in the
field, and a red [mark](replying.md#what-the-reply-field-shows) gives the
reason. Cards do not show which agents are hibernated.

**Compact context…**, **Effort** and **Switch to** in the menu wake the agent
too. They show what the session ran on when Tern stopped it. When Simul does not
know that, the entries have no **Now**, and the sheet has no size.

**Keep Needs you awake** prevents that. Simul turns on Tern's **Keep pane
awake** for each agent that needs you, and for the lead of a crew whose card
is in **Needs you**, unless the lead runs in another Tern window. It turns it
off again when the card leaves the lane, when you turn the setting off, and
about a minute after you turn off or remove Simul. Either change can take
about 20 seconds. While **Hibernate idle panes** is off in Tern, the setting
does nothing.

- Each of these agents keeps its memory for as long as its card stays in
  **Needs you**. There is no time limit.
- These agents start at once when Tern restarts.
- An agent that is already hibernated stays so until you use its card or open its pane.
- Your own choice wins. Simul leaves a pane alone when **Keep pane awake** was
  already on. If you turn it off for an agent in **Needs you**, it stays off
  until the card leaves the lane.

## Replies

| Setting | Default | What it does |
| --- | --- | --- |
| Return key | Auto | **Auto** sends on the Mac except in a small pane while a phone is attached. In that case and on the phone it adds a line. **Send** and **New line** act the same everywhere. See [Return in the reply field](replying.md#return-in-the-reply-field). |

### Classifier

With omp, the classifier can read a turn that ends on its own, without an
open dialog or a blocked to-do. It also reads a working agent's newest text
when the agent writes nothing more for 15 seconds. omp uses your account quota. See
[Privacy and data](../reference/privacy.md#finished-turn-classifier) for
what the request includes.

| Setting | Default | What it does |
| --- | --- | --- |
| Classifier model | `@smol` | Selects an omp role or model. **Off** uses local phrase rules without sending a classifier request. It hides ask marks and prevents new turns from qualifying for auto-dismissal. |
| Ask marks | On | Marks requests on the open card. See [Marks on a reply](reply-actions.md#marks-on-a-reply) for drafting answers. |
| Auto-dismiss reports (experimental) | Off | Can dismiss a finished turn when the classifier marks it **done**. See [which reports qualify](../decides/index.md#reports-that-leave-by-themselves). |

The classifier uses low effort unless the model name ends with an effort; a role always
runs at low. Add a suffix such as `:high` to a model name to set its effort.
Supported values depend on the model: `off` (also `none`), `minimal`, `low`,
`medium`, `high`, `xhigh` or `max`.

Below **Classifier model**, the statistics show the median and slowest
times from up to 20 recent calls with your selection, the highest output
token count when available, and how many answers Simul dropped. Each call
limits output to 4,000 tokens.

### Agents

| Setting | Default | What it does |
| --- | --- | --- |
| Messages between hosts | Off | With omp, lets agents on this computer and agents on the other hosts in your windows find and message each other. A message can start a turn. See [Agents that message another host](../install.md#agents-that-message-another-host). |

### Cold cache

With omp, these settings control when a reply shows a cost warning or asks
you to choose between a summary and more context. See
[The prompt cache and cold returns](../decides/prompt-cache.md).

| Setting | Default | What it does |
| --- | --- | --- |
| Cold cache warning | $1 | Sets the estimated cost at which Simul can warn about the next send. Choose **$0.50**, **$1**, **$2** or **$5**. **Off** stops the warning. Cards with a summary still show their choices. |
| Ask about the summary | When unsure | Controls [when Simul asks](../decides/prompt-cache.md#when-simul-asks) on eligible sends without a plan to idle agents with summaries. **Always** asks, **When unsure** checks the recommendation, and **Never** follows it. A model or role change during the check makes every mode ask. |
| Idle compaction | On in omp | Shows whether omp shortens the context of an idle agent and its key to the card's cache line. The key names omp's methods in order: those of the timer at the mark, the rest at cold, where they run before your next send. See [Idle compaction](../decides/prompt-cache.md#idle-compaction) to change it in omp. |

The **Ask about the summary** info button shows how often Simul asked on
sends without a plan and how often you took its recommendation. See
[How Simul recommends](../decides/prompt-cache.md#how-simul-recommends) for
the model and [Privacy and data](../reference/privacy.md#cold-return-recommendations)
for when Simul uses a model request or a local check.

### Quick actions

The list starts with the built-in [quick replies](reply-actions.md#quick-replies).
**Preview by state** shows the buttons and keys for each state. The preview
starts folded on the phone and in small panes.

- If either **Button text** or **Message or /command** is empty, Simul uses
  the other for both. Clearing both fields removes the action, as does
  the trash button. **Undo** restores it. **Restore defaults** replaces the
  list with the built-in actions, and **Undo** puts your list back. The
  button is off while the list is the built-in one.
- A card shows an action if any of its selected states match. If none of
  the actions use **any turn**, a card can have no buttons when the reason
  is missing or late. The preview marks states that use local phrase rules
  when the classifier is off.
- Cards show matching actions in list order. On desktop, drag the grip or
  move the selected action with `⌥↑` or `⌥↓`. On the phone, hold and drag the
  grip.
- Simul flags duplicate button text and commands the agents do not list.
  An agent without the command reads it as text. Simul also flags commands
  it holds until the turn ends. For messages to a working omp agent, see
  [**steer** and **after the turn**](replying.md#send-to-a-working-agent).

The preview counts messages sent from cards, including on the phone:
unedited omp guesses, quick actions, the agent's options and text you type
or edit. It counts a message in every state that applies, so rows can
overlap. **any turn** counts replies to idle agents. Dialog answers and
commands from a card's menu do not count.

Each action's row shows how often you send it. Changing the button text or
message starts a new count.

## Display

| Setting | Default | What it does |
| --- | --- | --- |
| Palette | Signal | Colours the rail, reason marks, project reason icons and marks in crew cards and the new-agent form. |
| Other lanes | Normal | On desktop, **Dim** dims the cards in other lanes while a card is open. **Compact** shows only their dimmed headers. **Normal** leaves them unchanged. |
| All windows | Off | Includes agents from open and closed Tern windows in the lanes and counts. A tag names the window. See [what happens when this is off](agents-view.md#see-agents-in-another-window). |

On desktop, a ring marks the card that takes your keys, even in a narrow
pane. When you fold the card, every lane returns to normal brightness.
New arrivals, failures and cache lines in their last quarter stay bright.

Every palette keeps the warning colour for **Needs you** totals and the
failure colour for failures, blocked agents and **not drawn** panes.

- **Signal** uses the warning colour for requests for an answer and mutes
  the other reasons.
- **Multicolour** uses the warning colour for dialogs and waiting agents,
  separate theme colours for asks and steps, and the success colour for
  completed work.
- **Mono** mutes the other reasons.

Unseen **Needs you** pips and the open card's pip stand out in every palette.
See [Read the rail](agents-view.md#read-the-rail).

### Keys

| Setting | Default | What it does |
| --- | --- | --- |
| Key hints | Learning | **Learning** hides hints as you use the keys. **Always** keeps the hints for keys that work now. **Off** hides the hints. The line can still appear for a short notice. |

In **Learning**, a hint goes away after three uses while it shows, or one
use for `?`. Learning the lane and card keys (`h`, `l`, `j`, `k` or the
arrows) and `?` hides the other hints for the views too. Sheets and fields
keep their own hints until you learn them. An empty hint line goes away.

**Reset hints** clears what Simul has learnt. The
[Keys sheet](../reference/keys.md) still lists every shortcut. To repeat the tour, see
[The first-run tour](agents-view.md#the-first-run-tour).

### Phone

See [Phone](phone.md#settings-that-matter-on-the-phone) for access to Tern's
menu with the top bar hidden.

| Setting | Default | What it does |
| --- | --- | --- |
| Hide Tern top bar | On | Hides Tern's top bar on the phone while the Simul tab shows, upright or on its side. |
| Return after a message | On | Brings the phone [back to Simul](phone.md#open-an-agents-pane) after your first message in a pane that you opened with **Open pane**. |

## Projects

### Start budget

With omp, a project above its budget has a failing **Health** check that
offers a way to address it. The **Context** layer marks the budget on its
bars.

| Setting | Default | What it does |
| --- | --- | --- |
| Start budget | 32k | Sets the budget to **16k**, **24k**, **32k** or **48k** tokens. **Off** removes the budget check and the mark on the bars. |

The total includes omp's own starting context, which can use about 20,000 tokens. See [Health and Context](project-page.md#health-and-context).

### Spheres

**Edit spheres** manages the [shared spheres list](spheres-and-focus.md#edit-spheres).
The **Spheres** info button gives the file path. If the file does not exist,
your first saved change creates it.

| Setting | Default | What it does |
| --- | --- | --- |
| Discovery | Off | **7 d** or **30 d** shows Git repositories with a commit or an omp session within that period, in each sphere set to **Default** or **Git**. A sphere set to **Folders** shows each folder in its projects folder; **None** shows none. **Off** stops Discovery in every sphere. |
| Sphere source | List | **List** uses the spheres you set in **Edit spheres**. **Regex** matches whole folder paths. |
| Regex | Empty | Matches the full folder path. Use `~` for your home folder. |
| New project's default sphere | Last sphere used for a new project, or the first available sphere | The new-agent form uses this default unless exactly one available sphere appears among the spheres shown in Find. Then it selects that sphere. |

Discovery checks projects folders, folder auto-adds and folders of recent
omp sessions. Each sphere chooses in its sheet ([Change a sphere's settings](spheres-and-focus.md#change-a-spheres-settings)).
See [cards for projects with no agents](projects-view.md#see-projects-with-no-agents).

With **Sphere source** set to **Regex**, the **Regex** field previews the
folders that match the pattern. The pattern saves when you leave the field
or press `⏎`. It changes no sphere: **Sync spheres** adds a sphere for each
new match and removes the spheres the pattern made that it no longer
matches, except a sphere with other settings or folders, or one that the
spheres file uses elsewhere. Its label counts both. A pattern that matches no folder, or more
than eight, stays in the field with the reason and is not saved.

#### Sphere setup

With omp, the sparkle beside **Edit spheres** offers to draft a setup
request. Its **New agent** opens the form in your home folder without
changing any file. Sending the draft starts omp with a request to suggest
spheres and wait for your agreement before writing the file or moving
folders.

### Kit

**Kit folder** shows the [Kit folder](kit.md#set-up-a-kit-folder) that the
spheres file names, or **Not set up**. You do not need a Kit folder: Kit
reads the bundles that are on the host already.

- **Set up…** opens Kit with the **Set up Kit folder** form.
- **Use existing…** opens Kit with the **Use existing Kit folder** form. Use it
  to link this host to a Kit folder that you copied from another host.
- **Open** opens the Kit folder. It shows after you set up a Kit folder.

### Focus

The checks include spheres when Simul follows that Focus. A Focus with no
checks shows everything. Simul follows Focus by default. The line above the
checks names the source, and the info button offers help if Simul cannot
read one. See [Shown spheres and Focus](spheres-and-focus.md#follow-the-focus)
to set up or change the source.

The checks change only which spheres a Focus shows. **Find** controls
[whether Simul follows Focus](spheres-and-focus.md#stop-following-the-focus).

### Folder for new projects

When the [new-agent form](new-agent.md#new-project) offers no sphere, Simul picks the folder for a new project in this order:

1. The saved folder for new projects, if you have one.
2. The first entry in `SIMUL_ROOTS`, if it has one.
3. Your home folder.

Separate entries in `SIMUL_ROOTS` with colons (`:`).

## Use the keyboard

On desktop, the [Settings sheet keys](../reference/keys.md#settings-sheet)
select tabs, change settings and restore the selected setting to its
default. **(default)** marks a setting at its default. On **Projects**,
only **Start budget** and **Discovery** take the row cursor. The **Spheres**, **Kit** and
**Focus** controls, and the **Cold cache** rows on **Replies**, need direct
selection and show no **(default)**.

While you edit a quick action, digit keys enter text and the field-switch
key moves between fields. The sheet has no **Save**, **Close** or **Cancel**
button. A field saves when you leave it: with `⏎`, a tap on another field or
tab, and when the sheet closes. On the Mac, `esc`, `,` or a click outside
the sheet closes it. On the phone, pull the sheet down or tap outside it.

In the **Classifier model** field, leaving saves only one of these:

- a row that you chose with the arrow keys;
- text that is exactly a listed role or model.

Other text does not save, even when the first row is highlighted. Simul
keeps it as a draft that comes back when you open the field again, and a
notice says **choose a row**. For text that cannot be a role or model name,
the notice gives that reason instead. To save the text as you typed it,
choose its **omp resolves it** row, below the model rows. `⏎` saves the
highlighted row.
Leaving an empty search that you did not move through changes nothing.

A value that Simul cannot save stays in its field with the reason, and a
notice names it if the sheet closed. Open the field again to correct it. A
reload of Simul drops a value that was not saved, except in a quick action.

If a quick action has more than one unsaved draft, its editor opens with the
newest. **Next draft** shows another one and keeps the draft you leave. It
does not save either draft.

If another window moved the quick action that you edit, your edit saves to
it. If another window changed its button text or message, or removed it,
your text waits in **Add action**. If it changed only the states or how the
action goes, your text waits on that action.

Simul does not write over a list of quick actions, pinned projects or
primary folders that another window or Simul tab saved first. It says that
the list changed; make the change again. A typed quick action stays in its
field.
