# Phone

*Phone only.*

Use Simul on the iPhone to read messages and reply to agents on the Mac.

## Open Simul on the iPhone

After you [install Simul](../install.md), open it from the iPhone's palette.

1. Keep a Tern window open on the Mac. It supplies the agent list and handles your actions.
2. Choose **Show Simul** from Tern's palette on the iPhone. Simul shows placeholders until it receives the list.

![The Agents view and the bottom bar](../assets/screenshots/phone-needs.png)

## Use the bottom bar

Use the toggles to switch between [Agents](agents-view.md) and [Projects](projects-view.md).

- Tap the projects toggle to return to Projects. In Projects, tap it again to switch between cards by project and cards by layer.
- Tap the lane toggle to switch between **Needs** and **Working**, or to return to **Needs** from **Idle**. From Projects, the toggle returns you to Agents. The numbers count cards. The Working count can also include agents from crews in **Needs you**. See [Read the Working count](crews.md#read-the-working-count).
- Tap **＋** to choose a project for a [new agent](#new-agent).

Touch and hold the lane toggle to open a recent agent or go to Idle. **Idle: warm** and **Idle: cold** open the first card of their kind when those choices appear. The menu offers **Restart older omp** when it has agents to review. See [Troubleshooting](../reference/troubleshooting.md#an-agent-still-uses-an-older-omp).

![The lane menu with recent agents and Idle choices](../assets/screenshots/phone-hold-lanes.png)

A dot on the projects toggle means an agent in another window needs you. Touch and hold the toggle to see which windows have agents that need you. An entry for an open window shows its count and does not switch windows. For an entry for a closed window, see [Troubleshooting](../reference/troubleshooting.md#an-agent-is-in-a-closed-window).

The same menu offers **Show the tour**, **Settings**, and **Left thumb** or **Right thumb**. A narrow Mac window shows the same bar without the hold menus. Use [Simul keys](../reference/keys.md) there.

### Find a card

Use Find to narrow the cards in Agents or Projects.

1. Tap Find's magnifying glass or funnel. Find opens and the keyboard appears.
2. Type in **Find**. Simul narrows the list as you type.
3. Tap the back arrow. Simul keeps the query and closes the keyboard. If the first match is an agent, its card opens in the lane or project.

Return also closes Find and keeps the query. When you close Find with a query, it shows a funnel. Tap **×** to clear the query. If matches include closed sessions, tap the history icon to show them without putting the keyboard away. See [Find and resume sessions](find-sessions.md).

If you use [Shown spheres](spheres-and-focus.md), tap the eye in Find to choose which spheres to show. When Find is closed, a slashed eye with a number counts the agents out of view that need you.

### Open the layers menu

In Projects, tap the layers button beside Find to open [the layers menu](project-layers.md#layers). If a query hides the button, open Find or clear the query. Tap a layer's pen to open its sheet. See [Change the order of layers](project-layers.md#change-the-order-of-layers) for how to drag a layer by its grip.

![A layer's sheet in Projects](../assets/screenshots/phone-layer-sheet.png)

## Browse and open cards

Tap a card to open it and read the message. Scroll inside the message to read it without moving the lane.

- Tap the header above or below the open card to open the previous or next card.
- Tap the open card's own header to fold it.
- Double-tap a header to open the agent's pane on the Mac. On some cards, a tap on the message also opens the pane.

![An open card with the headers of nearby cards](../assets/screenshots/phone-carousel.png)

To dismiss an agent:

1. Touch and hold the **Needs you** card's header. The card menu opens.
2. Choose **Dismiss**. The agent leaves the queue and its pane stays open.

Tap **×** to close the pane, or choose **Stop** on a working card to end only the turn. If the card has an empty reply field, look for **Stop** there. Choose **Bring back** to put a parked agent back in a tab. See [The Agents view](agents-view.md#open-a-card) for close and stop confirmations.

On a [code block](agents-view.md#use-a-code-block), tap **Copy** to copy the code or **Run** to see the output inside the card.

![Output from a command in an open card](../assets/screenshots/code-phone.png)

## Reply or answer a dialog

Use the reply field on an open card to send a message.

1. Tap the reply field. The keyboard opens and the bottom bar and quick replies disappear.
2. Type your reply. The card keeps the field in view.
3. Tap the send button in the field. The card shows the send state.

Tap the card outside the field to put the keyboard away.

Tap a quick reply to send it immediately. Its [shortcut](../reference/keys.md) works while the buttons are out of view. See [Reply to an agent](replying.md).

![A reply field with the keyboard open](../assets/screenshots/phone-keyboard.png)

On an omp dialog card, scroll past the agent's message to the question. See [Choose an answer](dialogs.md#choose-an-answer) for the steps for **Next** and **Submit**. If the card says **Answer in its pane**, double-tap the header to open the pane on the Mac.

![A dialog with answer options](../assets/screenshots/phone-dialog-options.png)

### Paste an image

Use Universal Clipboard to paste an image from the phone. Simul reads the Mac's clipboard.

1. Copy the image on the phone.
2. Tap the reply field or the new agent's message field. The keyboard opens.
3. Touch and hold the field. Tern opens its pane menu.
4. Choose **Paste**. Simul adds a numbered token if it can get the image.

If the dock says `The Mac's clipboard holds no image`, Simul could not get a supported image from the Mac's clipboard.

1. Copy the image again with the Mac awake and near the phone.
2. Paste the image within two minutes.

See [Paste an image](replying.md#paste-an-image) and [Known limits](../reference/limits.md#display-and-alerts).

## New agent

*Needs omp. Phone only.*

Use the new agent form to choose where the agent works and send its first message.

1. Tap **＋**. The keyboard opens at **Find a project**.
2. Tap a project. The message field opens for that project.
3. Enter your message in **What should the agent do?**. The send button becomes available when the message is ready.
4. Tap the send button. Simul opens the agent on the Mac.

![The first message for a new project](../assets/screenshots/phone-new-agent-project.png)

You can also use **Find a project** to choose a project:

1. Type a project name. Simul lists the matches.
2. Press Return. The message field opens for the first match.

To work in a new folder, choose [**New project**](new-agent.md#new-project). The back arrow beside the message returns to the project list if you chose a project there. For a new project, it returns to the name. The back arrow on **Find a project** closes the form. See [Change folders or close the form](new-agent.md#change-folders-or-close-the-form) for other cases.

## Projects on the phone

Tap the projects toggle for [Projects](projects-view.md). Tap a project's header to fold it. Tap an agent's line to open its card in the project. Tap the agent's header to return to its line.

If a project card shows **＋**, tap it to open the message field for a new agent in that project. To reopen a closed session from its project card, see [Find and resume sessions](find-sessions.md).

![An open agent card inside its project card](../assets/screenshots/phone-projects-open.png)

Tap **N repositories** in **Other** to unfold the repository cards that
[Discovery](settings.md#spheres) finds. Tap **Edit spheres** beside the
sort control to move projects between spheres. Touch and hold a card or
a sphere's header to drag it. To move a sphere far up or down, fold the
spheres first. The bar at the bottom changes with your picks:
see [Edit spheres](spheres-and-focus.md#edit-spheres).

![Two picked projects in Edit spheres on the phone](../assets/screenshots/phone-spheres-picks.png)

## Settings that matter on the phone

Open **Settings** to change the controls on the phone:

1. Touch and hold the projects toggle. Its menu opens.
2. Choose **Settings**. The settings sheet opens.

See [the phone settings](settings.md#phone).

- If **Controls side** puts the rail on the left, tap inside the screen edge to select a card. Tern uses the edge for its back gesture.
- If **Hide Tern top bar** is on, swipe in from the left edge to open Tern's menu. Turn the phone upright first if you have it on its side.

Look below the cards for notices such as **Busy, try again**. For when you can tap outside a sheet to close it, see [Known limits](../reference/limits.md#phone-layout-and-motion).

When you use the Mac's Simul from your iPhone, **Settings › Alerts › Updates** shows the Mac's copy. Choose **Update** there to update the Mac's copy. The Mac does the work. To update the iPhone's own copy, use [Files](../install.md#update-or-remove-simul).

## On its side

Turn the phone sideways to give the open lane more room. Scroll inside an open card to read it. Its reply field stays in reach when the header scrolls out of view.

![An open Idle card with the phone on its side](../assets/screenshots/phone-side-idle.png)
