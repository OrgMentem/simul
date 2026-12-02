# Settings

Press `,` or choose the sliders icon. Settings opens beside the cards on a
wide pane and below it on a narrow or short pane. On the phone, the tabs sit
in the bottom row beside **Close**. Settings persist across windows.

![Alerts settings](../assets/screenshots/settings-alerts-wide-light.png#only-light)
![Alerts settings](../assets/screenshots/settings-alerts-wide-dark.png#only-dark)

## Alerts

| Setting | Default | What it does |
| --- | --- | --- |
| Arrival sound | Off | Plays a sound when an agent starts waiting for your input or when its turn ends in completion or failure. |
| Simul arrival banner | On | Names each agent as it enters Needs you. With this off, the card still shines, its badge appears and its rail pip pulses. |
| Tern agent banners | Hide | Controls Tern's banners for a finished, failed or waiting agent. **Hide** suppresses them; **Show** lets Tern show them. Bells and failed shell commands still show. |
| Snooze alert | 5 minutes | Wakes a snoozed card before its cache goes cold. Choose 2, 5, 10 or 15 minutes. You can change the alert on each snoozed card. See [The prompt cache](../concepts/prompt-cache.md). |
| Dismissed cards | Stay idle | **Stay idle** leaves dismissed cards in Idle and turns the rail pip and Idle count red at the alert. **Return** puts the card back in Needs you. |

With **Arrival sound** on, you hear a sound on the Mac and Linux:

- The Mac plays Glass.
- Linux plays the freedesktop `message` sound with `pw-play` or, if `pw-play` is missing, with `paplay`.
- Simul plays no sound on other systems.

Simul stays silent for the focused pane, panes Tern already announced and panes outside the areas in view.
Simul usually plays one sound in one window, even when several agents start waiting at once.

The two banner settings control announcements while Simul is the focused pane of the visible tab.

Choose **Fallback** to show Tern's banner only when Simul cannot show its own:

- You are looking at another lane or the Projects view.
- The reply field, Find, a sheet or a project page is open.
- You turned off **Simul arrival banner**.

With this choice, Simul in the unfocused pane of a split shows no banner of its own. Tern shows its banner there.

## Replies

| Setting | Default | What it does |
| --- | --- | --- |
| Return key | Auto | **Auto** sends in a large pane and adds a line on the phone or in a small pane. Choose **Send** or **New line** to use the same action everywhere. |

### Classifier

The classifier reads finished turns for requests. Ask marks and auto dismiss need it.

| Setting | Default | What it does |
| --- | --- | --- |
| Classifier model | `@smol` | Chooses the omp role or model that reads finished turns. Simul sends each turn that ended by itself, with no question open and no blocked to-do, to this model through omp as a request on your omp account's quota. The model thinks at low effort. To choose another effort, end a model with a level, for example `mistral-api/zai-glm-5-3-flash:high`: `off`, `minimal`, `low`, `medium`, `high`, `xhigh` or `max`, as the model allows. A role always uses low. Under the field, a line counts the last 20 calls with the model you chose: their median and slowest time, the most output tokens of the 4,000 allowed, and how many answers Simul dropped. The ⓘ says what makes a good choice. Choose **Off** to send nothing and use phrase rules alone. See [Why an agent needs you](../decides/index.md) and [Privacy](../reference/privacy.md). |
| Ask marks | On | Marks requests on the open card. Tap a mark to draft a reply. See [Reply to an agent](replying.md). |
| Auto-dismiss reports | Off | Moves a finished turn to Idle if the classifier finds no request. This experimental setting can dismiss a turn that needs you. See [Why an agent needs you](../decides/index.md). |

### Cold cache

The ⓘ beside **Ask about the summary** also shows how often Simul asked before a send without a plan, and how often you took its recommendation.

| Setting | Default | What it does |
| --- | --- | --- |
| Cold cache warning | $1 | Warns when the estimated next send reaches $0.50, $1, $2 or $5. **Off** stops the warning. Cards with a summary still show their choices. See [Cold agents and compaction](cold-returns.md). |
| Ask about the summary | When unsure | **Always** asks before sending without a plan. **Never** uses the recommendation unless the model or role changes while Simul prepares it. **When unsure** also asks if the recommendation is uncertain or the full context is still cached. See [Cold agents and compaction](cold-returns.md). |
| Idle compaction | Off in omp | Shows omp's setting. Change it in omp, not in Simul. See [Cold agents and compaction](cold-returns.md). |

### Quick actions

Use this list to change the [quick replies](replying.md) on a card. It starts with
the built-in buttons. The preview shows each state's buttons and their keys.
Tap **Preview by state** to fold or open it; it starts folded on the phone.

1. Tap a button in the preview to edit it, or choose **Add action**.
2. Enter the button text and the message or command to send. If you leave one field empty, Simul uses the other field for both.
3. Tap the state chips to choose when the button appears. For text sent to a working agent, choose **steer** or **after the turn**.
4. Choose **Save**.

To change the order of the buttons, drag a line by the dots at its right end to its new place (on the phone, touch and hold, then drag), or press `⌥↑` and `⌥↓` on the selected line.

A warning identifies duplicate button text, unknown commands and commands omp refuses while working.
Another warning tells you if no action uses the **any turn** state. With the classifier off, phrase rules decide asks and offers.

Simul counts your sends from its cards, on the Mac and on the phone. Under each state, the preview shows how your sends went while that state held:
omp's guess sent as it was, a quick action, one of the agent's options, or text you typed or edited.
One send counts in every state that held, so the rows overlap; **any turn** holds every reply to an idle agent.
Each line in the list also shows how often you sent that action. An edited action starts a new count.
Dialog answers and the commands of a card's menu do not count. Use the counts to find the buttons you never use.

Use the trash or clear both fields to remove a button. **Undo** restores it.
Choose **Restore defaults** to replace the list with the built-in actions. See [Reply to an agent](replying.md) for what each button sends.

## Display

| Setting | Default | What it does |
| --- | --- | --- |
| Palette | Signal | Colours the rail, reason marks, project reason icons and marks in crew cards and the new-agent form. |
| Active card | Desktop: Ring; Phone: Spotlight | Marks the card that has the keys, with one line for the desktop and one for the phone. **Ring** outlines it; **Spotlight** fades the other cards. The cards just above and below the active card fade less, and less again while the active card is folded. A desktop window, even a narrow one, uses the desktop line. See [The Agents view](agents-view.md). |
| Compact other lanes | Off | While a card is open, fades the cards in other lanes and shows only their headers. |
| All windows | Off | Includes agents from open and closed windows in the lanes and counts. A tag names the window. With this off, a note names another window that needs you. |

Choose **Palette** to tell why an agent needs you. **Needs you** totals keep their warning colour.
All palettes use the failure colour for failures, blocked agents and panes marked **not drawn**.

- **Signal** uses the warning colour for requests for your answer. Other reasons stay muted.
- **Multicolour** uses the warning colour for dialogs and waiting agents. It uses separate theme colours for asks and steps, and the theme's success colour for completed work.
- **Mono** mutes the other reasons.

The palette changes pip colours. Unseen **Needs you** pips and the open card's pip stand out in every palette.
An agent's dot shows its lane. A reason icon shows why the agent needs you.

### Keys

| Setting | Default | What it does |
| --- | --- | --- |
| Key hints | Learning | Sets the line of keys under the foot row on the Mac. **Learning** removes a key's hint after you use the key three times (`?` after one use). When you know `h` `l`, `j` `k` and `?`, the card's other keys go too; `?` and the card's menu still show them. A sheet or a field shows its own hints until you learn them. With no hints left, the line folds away. **Always** shows every key that works now. **Off** shows none; the line appears only for a short notice. **Reset hints** shows every hint again. To see the tour again, press `?` and choose **Show the tour**. |

### Phone

| Setting | Default | What it does |
| --- | --- | --- |
| Controls side | Right | Puts the lane toggle and rail on the **Right** or **Left** on a narrow screen. See [Phone](phone.md). |
| Hide Tern top bar | On | Hides the bar on Simul's tab only, upright and on its side. Upright, swipe from the left edge for Tern's menu; on its side, turn the phone upright first. See [Phone](phone.md). |

## Projects

### Start budget

| Setting | Default | What it does |
| --- | --- | --- |
| Start budget | 32k | Sets the most tokens a new agent should start with: **32k**, **16k**, **24k**, **48k** or **Off**. omp's own start is about 20k, so a project over 32k adds about 10k of its own. A project over the budget gets a failing check with a fix, and the Context layer marks the budget on every bar. See [Projects](projects-view.md#health-and-context). |

### Spheres

| Setting | Default | What it does |
| --- | --- | --- |
| Sphere setup | — | **New agent** opens the new-agent form in your home folder. Review the first message before sending it. The message asks omp to propose spheres and wait for your agreement before writing the file or moving folders. |
| Sphere source | List | Enter names and folders in order, or choose **Regex** to match whole folder paths. The info button shows the shared spheres file. |
| Sphere names and folders | Existing spheres, or your configured project roots | Add, rename, reorder or remove a sphere. The first folder is its projects folder. Other folders are folder auto-adds. Drag a sphere by the dots at its right end to reorder it (on the phone, touch and hold, then drag). Removing a sphere leaves its folders in place. |
| Repositories as projects | Off | Include repositories under the sphere's folders that had an omp session or a commit in the last 30 days. Open **N of M repositories included** to leave one out or include an older repository. |
| Regex | Empty | Preview matching folders, then press `Enter` to save them as spheres. Use `~` for your home folder. |

The first change saves the list if there is no spheres file yet.
For remote or marker auto-adds, placements and lists, use [`simul edit`](spheres-in-omp.md#edit-the-spheres-file).
See [Shown spheres and Focus](spheres-and-focus.md) to select spheres for Simul.

### Focus

Each check selects a sphere for a Focus. With no checks for a Focus,
Simul shows everything. On a Mac, Simul reads the Focus from macOS when
Tern has Full Disk Access; elsewhere, from a focus file that your own
script writes. A line above the checks says where the Focus comes from. When
Simul cannot read one, the line says so, and its info button says what to
do. See [Shown spheres and Focus](spheres-and-focus.md) for setup.

To follow or stop following a Focus, select **Find**: the spheres show above its field.

## Use the keyboard

- Choose a tab with `1` (Alerts), `2` (Replies), `3` (Display) or `4` (Projects). Use `Tab` or `Shift+Tab` to move between tabs.
- Use `↑` and `↓` or `j` and `k` to select a row on any tab. On Projects, only **Start budget** takes the cursor. Click or tap the Spheres and Focus controls.
- Press `Enter` or `Space` to toggle a switch, step through a choice or edit a field. Use `←` and `→` or `h` and `l` for choices.
- A **(default)** label marks an unchanged row. On any tab, press `Backspace` outside a field to restore the selected row's default.
- While editing a quick reply, `Tab` switches fields and digits enter text. `Enter` saves; `Esc` cancels the edit. Changing tabs saves the field.
- Press `Esc` outside an editor, choose **Close** or click outside the sheet to return to Simul.
