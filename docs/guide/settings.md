# Settings

On the Mac, Linux and Windows, press `,` or choose **Simul settings** from [Tern's palette](../reference/palette.md). In a wide pane, you can also choose the sliders icon.

On the phone, see [how to open Settings](phone.md#settings-that-matter-on-the-phone). Your settings apply across windows.

Choose **Alerts**, **Replies**, **Display** or **Projects**. On the phone, look for the tabs beside **Close**. Choose **Close** to return to Simul.

![Alerts settings](../assets/screenshots/settings-alerts-wide-light.png#only-light)
![Alerts settings](../assets/screenshots/settings-alerts-wide-dark.png#only-dark)

## Alerts

Choose which sounds and banners announce an agent. Set when Simul alerts you about a snoozed or dismissed card, and whether Simul checks for a new version.

| Setting | Default | What it does |
| --- | --- | --- |
| Arrival sound | Off | Plays when an agent starts waiting for input or when its turn finishes or fails. |
| Simul arrival banner | On | Shows the name of an agent that enters **Needs you**. If you turn off the banner, Simul still highlights the card's arrival and pulses its rail pip. |
| Tern agent banners | Hide | **Hide** hides Tern's banners for finished, failed or waiting agents. **Show** lets Tern show them. **Fallback** lets Tern show them when Simul cannot show its own. |
| Snooze alert | 5m | Sets how long before the cache goes cold a snoozed card wakes by default. Choose **2m**, **5m**, **10m** or **15m**. You can change the alert per card. Simul can adjust the wake time before idle compaction or when little cache time remains. See [Snooze before compaction](cold-returns.md#snooze-before-compaction). |
| Dismissed cards | Stay idle | At the snooze alert, **Stay idle** leaves the card in **Idle** and turns its rail pip and the Idle count red. **Return** moves the card back to **Needs you**. |
| Check for updates | On | Asks GitHub once a day for the newest Simul version. See [Update or remove Simul](../install.md#update-or-remove-simul) and [Privacy and data](../reference/privacy.md#update-check). |
| Install patches automatically | Off | Installs patch versions (`x.y.Z`) when **Check for updates** is on. Feature releases (`x.Y.0`) still wait for you to choose **Update**. |

Simul waits while you type a reply, write a prompt for a new agent or have a sheet open. If an automatic install fails, Simul does not try again on its own.

Turn on **Arrival sound** to hear a sound on the Mac or Linux:

- The Mac plays Glass.
- Linux plays the freedesktop `message` sound with `pw-play` or, if `pw-play` is missing, with `paplay`.
- Simul plays no sound on other systems.

Simul stays silent for the focused pane and for panes that Tern already announced. When Simul follows Focus, it also stays silent for panes that the active Focus leaves out. Simul usually plays one sound in one window, even when several agents start waiting at once.

The two banner settings control announcements while Simul is the focused pane of the visible tab. Tern still shows bells and failed shell commands.

With **Fallback**, you can get a Tern banner in these cases:

- You are looking at another lane or the **Projects** view.
- You have the reply field, **Find**, a sheet or a project page open.
- You turn off **Simul arrival banner**.
- Simul is in an unfocused pane of a split.

## Replies

Choose what Return does in a reply or a new agent's first message.

| Setting | Default | What it does |
| --- | --- | --- |
| Return key | Auto | **Auto** sends on the Mac and adds a line on the phone. While a phone is attached to Tern, a small Mac pane also adds a line. **Send** and **New line** use the same action everywhere. |

### Classifier

*Needs omp.*

Choose which model reads finished turns for requests. Use **Ask marks** to show those requests on the open card.

| Setting | Default | What it does |
| --- | --- | --- |
| Classifier model | `@smol` | Selects an omp role or model. **Off** uses local phrase rules without sending a classifier request. It hides ask marks and prevents new turns from qualifying for auto-dismissal. |
| Ask marks | On | Shows marks on requests from the classifier. Select a mark to draft an answer. See [Marks on a reply](reply-actions.md#marks-on-a-reply). |
| Auto-dismiss reports (experimental) | Off | Can dismiss a finished turn when the classifier marks it **done**. See [which reports qualify](../decides/index.md#reports-that-leave-by-themselves). |

Simul can classify an omp turn that ends on its own, without an open dialog or a blocked to-do. omp makes the request on your account quota. See [Privacy and data](../reference/privacy.md#finished-turn-classifier) for what the classifier sends.

The classifier uses low effort for a role or a model with no effort in its name. To change a model's effort, add a suffix such as `:high` to the model name. The model may support `off` (also `none`), `minimal`, `low`, `medium`, `high`, `xhigh` or `max`.

Select the info button beside **Classifier model** for help choosing a model. The line below the field shows the median and slowest times from up to 20 recent calls with your selection. It also shows the highest output token count, when available, and how many answers Simul dropped. The output limit is 4,000 tokens per call.

### Cold cache

*Needs omp.*

Choose when to see a cost warning for an expired [prompt cache](../concepts/prompt-cache.md). Set when Simul asks you to keep a summary or restore more context.

| Setting | Default | What it does |
| --- | --- | --- |
| Cold cache warning | $1 | Sets the estimated cost at which Simul can warn about the next send. Choose **$0.50**, **$1**, **$2** or **$5**. **Off** stops the warning. Cards with a summary still show their choices. |
| Ask about the summary | When unsure | Applies to eligible replies to idle agents with a summary when you send without a plan. **Always** asks. **When unsure** asks when the recommendation is uncertain, the model gives no answer, or Simul can restore the full context from the cache. **Never** follows the recommendation. A model or role change during the check makes Simul ask in any of these modes. |
| Idle compaction | Off in omp | Shows whether omp shortens the context of an idle agent. See [Check whether idle compaction is on](cold-returns.md#check-whether-idle-compaction-is-on) to change it in omp. |

Select the info button beside **Ask about the summary** to see how often Simul asked on sends without a plan. It also shows how often you took its recommendation.

The recommendation uses the model for the global `judge` role in omp. With no global `judge` selector, Simul uses `typesafe/jev-1.14` through OpenRouter.

See [Privacy and data](../reference/privacy.md#cold-return-recommendations) for when Simul sends a model request or uses a local check.

### Quick actions

Use this list to choose the [quick replies](reply-actions.md#quick-replies) on a card. The list starts with the built-in actions. Open **Preview by state** to see which buttons and keys a card offers in each state. The preview starts folded on the phone and in small panes.

1. Select a button in the preview or choose **Add action**. Simul opens the action's fields.
2. Enter a **Button text**. The preview shows it on the button.
3. Enter a **Message or /command**. This sets what the button sends. If you leave one field empty, Simul uses the other for both.
4. Select the states in which the button should appear. Any match can make the card show the button.
5. For a message to a working omp agent, choose **steer** or **after the turn**. See [Send to a working agent](replying.md#send-to-a-working-agent) for what each choice does.
6. Choose **Save** to apply the change.

Cards show matching actions in list order. To move an action:

- On desktop, drag the action by its grip or select it and press `⌥↑` or `⌥↓`.
- On the phone, touch and hold the grip, then drag it.

Simul points out duplicate button text and commands the agents do not list. An agent without the command reads it as text. Simul also tells you if it holds a command until the turn ends. If no action uses **any turn**, a card can have no buttons when the reason is missing or late. The preview marks the states that use local phrase rules when the classifier is off.

The preview counts messages you send from cards, including on the phone. It shows unedited omp guesses, quick actions, the agent's options and text you type or edit. A message counts in each state that applies, so the rows can overlap. **any turn** counts replies to idle agents. The counts omit dialog answers and commands from a card's menu.

An action's row also shows how often you send that action. A change to its button text or message starts a new count.

To remove an action, choose its trash button or save it with both fields empty. Choose **Undo** to restore it. Choose **Restore defaults** to replace the list with the built-in actions.

## Display

Choose how cards stand out and whether to show agents from other windows.

| Setting | Default | What it does |
| --- | --- | --- |
| Palette | Signal | Colours the rail, reason marks, project reason icons and marks in crew cards and the new-agent form. |
| Active card | Desktop: Ring; Phone: Spotlight | **Ring** outlines the card that has the keys. **Spotlight** dims the other cards. A desktop window uses the **Desktop** choice even when it is narrow. |
| Compact other lanes | Off | Folds and dims the cards in other lanes while a card is open. You still see their headers. |
| All windows | Off | Includes agents from open and closed Tern windows in the lanes and counts. A tag names the window. See [See agents in another window](agents-view.md#see-agents-in-another-window) for the note you can see with this setting off. |

Choose **Palette** to tell why an agent needs you. **Needs you** totals keep their warning colour. All palettes use the failure colour for failures, blocked agents and panes marked **not drawn**.

- **Signal** uses the warning colour for requests for your answer. Other reasons stay muted.
- **Multicolour** uses the warning colour for dialogs and waiting agents. It uses separate theme colours for asks and steps, and the theme's success colour for completed work.
- **Mono** mutes the other reasons.

The palette changes pip colours. Unseen **Needs you** pips and the open card's pip stand out in every palette. See [Read the rail](agents-view.md#read-the-rail).

### Keys

Choose which key hints you see under the controls on desktop.

| Setting | Default | What it does |
| --- | --- | --- |
| Key hints | Learning | **Learning** hides hints as you use the keys. **Always** keeps the hints for keys that work now. **Off** hides the hints. The line can still appear for a short notice. |

In **Learning**, a hint goes away after you use its key three times while the hint shows. For `?`, one use is enough. When you learn the lane and card keys (`h`, `l`, `j`, `k` or the arrows) and `?`, the other hints for the views go away too. Sheets and fields show their own hints until you learn them. The line goes away when it has nothing to show.

Choose **Reset hints** to clear what Simul has learnt. The [Keys sheet](../reference/keys.md) and the [card menu](../reference/menus.md) still list shortcuts. See [The first-run tour](agents-view.md#the-first-run-tour) to see the tour again.

### Phone

Use the **Phone** settings to change the controls on a narrow screen. See [Phone](phone.md#settings-that-matter-on-the-phone) for how to reach Tern's menu with the top bar hidden.

| Setting | Default | What it does |
| --- | --- | --- |
| Controls side | Right | Puts the lane toggle and rail on the **Right** or **Left** on the phone or in a small desktop pane. |
| Hide Tern top bar | On | Hides Tern's top bar on the phone while the Simul tab shows, upright or on its side. |

## Projects

### Start budget

*Needs omp.*

Set the token count that flags a project's starting context. When the project exceeds the budget, the **Health** layer shows a failing check with a way to address it. The **Context** layer marks the budget on its bars.

| Setting | Default | What it does |
| --- | --- | --- |
| Start budget | 32k | Sets the budget to **16k**, **24k**, **32k** or **48k** tokens. **Off** removes the budget check and the mark on the bars. |

The total includes omp's own starting context, which can use about 20,000 tokens. See [Health and Context](project-page.md#health-and-context).

### Spheres

Select **Edit spheres** to [move projects and change spheres](spheres-and-focus.md#edit-spheres).
Select the info button beside **Spheres** to see the path to the shared spheres file.
If the file does not exist, your first saved change creates it.

| Setting | Default | What it does |
| --- | --- | --- |
| Discovery | Off, or 30 d if the shared file already enabled repositories for a sphere with a projects folder | **7 d** or **30 d** shows Git repositories with a commit or an omp session within that period. **Off** stops Discovery. |
| Sphere source | List | **List** uses the spheres you set in **Edit spheres**. **Regex** matches whole folder paths. |
| Regex | Empty | Matches the full folder path. Use `~` for your home folder. |
| New project's default sphere | Last sphere used for a new project, or the first available sphere | Shows the sphere Simul normally selects in the new-agent form. If exactly one available sphere is among the spheres shown in Find, the form selects that sphere instead. |

Simul looks for repositories in projects folders, folder auto-adds and folders of recent omp sessions.
See [repository cards in Projects](projects-view.md#see-projects-with-no-agents).

To set spheres from a pattern:

1. Select **Regex** beside **Sphere source**.
2. Enter a pattern in the **Regex** field. Simul previews the matching folders.
3. Choose **Save** or press `⏎`. Simul saves the matches as spheres.

#### Sphere setup

*Needs omp.*

Select the sparkle beside **Edit spheres** to draft a request for help with your spheres:

1. Choose **New agent**. The new-agent form opens in your home folder without changing any file.
2. Review the first message. It asks omp to suggest spheres and wait for your agreement before it writes the file or moves folders.
3. Send the message. omp opens with the request.

### Focus

Select a check to include a sphere when Simul follows that Focus. A Focus with no checks shows everything. Simul follows Focus by default.

Read the line above the checks to see where Simul gets the Focus. If Simul cannot read one, select the info button for help. See [Shown spheres and Focus](spheres-and-focus.md#follow-the-focus) to set up or change the current Focus source.

Use [**Find**](spheres-and-focus.md#stop-following-the-focus) to change whether Simul follows Focus. The checks in **Settings** only change which spheres a Focus shows.

### Folder for new projects

When the [new-agent form](new-agent.md#new-project) offers no sphere, Simul picks the folder for a new project in this order:

1. The saved folder for new projects, if you have one.
2. The first entry in `SIMUL_ROOTS`, if it has one.
3. Your home folder.

Separate entries in `SIMUL_ROOTS` with colons (`:`).

## Use the keyboard

Use the [Settings sheet keys](../reference/keys.md#settings-sheet) to select tabs and change settings on desktop. On **Projects**, only **Start budget** takes the row cursor. Select the **Spheres** and **Focus** controls directly.

A **(default)** label identifies a setting at its default. The keys for the sheet include a shortcut to restore the selected setting.

While you edit a quick action, the digit keys enter text. Use the field-switch key to move between fields. Press `⏎` to save the edit. The close key cancels the edit first. Changing tabs saves the edit.

Choose **Close** or click outside the sheet to return to Simul.
